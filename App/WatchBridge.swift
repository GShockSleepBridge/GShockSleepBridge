import Combine
import CoreBluetooth
import Foundation

@MainActor
final class WatchBridge: NSObject, ObservableObject, @preconcurrency CBCentralManagerDelegate,
                         @preconcurrency CBPeripheralDelegate {
    static let shared = WatchBridge()

    struct Watch: Identifiable {
        let id: UUID
        let name: String
    }

    private enum GATT {
        static func uuid(_ value: String) -> CBUUID {
            CBUUID(string: "26eb\(value)-b012-49a8-b1f8-394fb2032b0f")
        }
        static let service = uuid("000d")
        static let get = uuid("002c")
        static let status = uuid("002d")
        static let request = uuid("0023")
        static let convoy = uuid("0024")
        static let characteristics = [get, status, request, convoy]
        static let notifications = [status, request, convoy]
    }

    private enum Setup { case services, kind, ble, name, ready, transfer, saving, closing }

    @Published private(set) var watches: [Watch] = []
    @Published private(set) var status = "Подключите Apple Health, затем найдите часы."
    @Published private(set) var searching = false
    @Published private(set) var busy = false
    @Published private(set) var healthReady = false
    @Published private(set) var selected: Watch?
    @Published private(set) var automatic = false

    private var central: CBCentralManager!
    private let health = HealthWriter()
    private let defaults = UserDefaults.standard
    private var discovered: [UUID: CBPeripheral] = [:]
    private var watch: CBPeripheral?
    private var characteristics: [CBUUID: CBCharacteristic] = [:]
    private var session = Setup.services
    private var transfer = Transfer()
    private var timeout: Task<Void, Never>?
    private var poller: Task<Void, Never>?
    private var scanTimeout: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    private var pendingWrites: [(CBUUID, [UInt8])] = []
    private var waitingForWrite: CBUUID?
    private var manual = false
    private var scheduled: CheckedContinuation<Int, Error>?
    private var restored: CBPeripheral?
    private var sessionStart = Date.distantPast
    #if DEBUG && targetEnvironment(simulator)
    private let replay = SimulatorReplay()
    private var replayTask: Task<Void, Never>?
    @Published private(set) var replayAudit = ""
    var isReplay: Bool { replay != nil }
    #endif

    private var bluetoothReady: Bool {
        #if DEBUG && targetEnvironment(simulator)
        if replay != nil { return true }
        #endif
        return central?.state == .poweredOn
    }

    override init() {
        super.init()
        if let stored = defaults.string(forKey: "watch.id"), let id = UUID(uuidString: stored),
           let name = defaults.string(forKey: "watch.name") {
            selected = Watch(id: id, name: name)
            automatic = defaults.bool(forKey: "watch.automatic")
        }
        refreshHealth()
        #if DEBUG && targetEnvironment(simulator)
        if replay != nil { return }
        #endif
        central = CBCentralManager(delegate: self, queue: nil,
                                   options: [CBCentralManagerOptionRestoreIdentifierKey: "sleep.watch.central"])
    }

    func refreshHealth() { healthReady = health.canWrite }

    func resume() {
        refreshHealth()
        retryHealthWrites()
        arm()
    }

    func connectHealth() async {
        do {
            try await health.authorize()
            refreshHealth()
            status = "Apple Health готов к записи сна."
            retryHealthWrites()
            arm()
        } catch {
            refreshHealth()
            status = error.localizedDescription
        }
    }

    func retryHealthWrites() {
        Task {
            do {
                let count = try await health.drain()
                if count > 0, !busy, !searching {
                    status = "Apple Health принял сохранённые интервалы: \(count)."
                }
            } catch {
                if !busy, !searching {
                    status = "Интервалы ожидают записи в Apple Health. \(error.localizedDescription)"
                }
            }
        }
    }

    func scan() {
        guard !busy, !manual else { return }
        guard bluetoothReady else {
            status = BridgeError.bluetoothUnavailable.localizedDescription
            return
        }
        stopScan()
        watches = []
        searching = true
        status = "Включите режим подключения на часах."
        #if DEBUG && targetEnvironment(simulator)
        if let replay {
            watches = [replay.watch]
            stopScan()
            status = "Выберите найденные часы."
            return
        }
        #endif
        central.scanForPeripherals(withServices: [GATT.service])
        scanTimeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled, let self else { return }
            self.stopScan()
            if self.watches.isEmpty { self.status = "Подходящие часы не найдены." }
            self.arm()
        }
    }

    private func stopScan() {
        scanTimeout?.cancel()
        central?.stopScan()
        searching = false
    }

    func select(_ candidate: Watch) {
        guard !busy, !manual else { return }
        stopScan()
        if let watch, watch.identifier != candidate.id {
            self.watch = nil
            central.cancelPeripheralConnection(watch)
        }
        selected = candidate
        defaults.set(candidate.id.uuidString, forKey: "watch.id")
        defaults.set(candidate.name, forKey: "watch.name")
        sync()
    }

    func setAutomatic(_ enabled: Bool) {
        automatic = enabled
        defaults.set(enabled, forKey: "watch.automatic")
        retry?.cancel()
        if enabled {
            arm()
        } else if let watch, !busy, !manual {
            self.watch = nil
            central.cancelPeripheralConnection(watch)
            status = "Фоновая синхронизация выключена."
        }
    }

    func sync() {
        guard health.canWrite, bluetoothReady, !busy, !searching, !manual, selected != nil else { return }
        manual = true
        arm()
    }

    func syncFromShortcut() async throws -> Int {
        refreshHealth()
        guard healthReady else { throw BridgeError.healthUnavailable }
        guard selected != nil else { throw BridgeError.watchNotSelected }
        guard !busy, !searching, !manual, scheduled == nil else { throw BridgeError.alreadySyncing }
        guard bluetoothReady || central?.state == .unknown || central?.state == .resetting
        else { throw BridgeError.bluetoothUnavailable }
        return try await withCheckedThrowingContinuation { continuation in
            scheduled = continuation
            manual = true
            setTimeout(seconds: 45)
            arm()
        }
    }

    private func completeScheduled(_ result: Result<Int, Error>) {
        let continuation = scheduled
        scheduled = nil
        continuation?.resume(with: result)
    }

    private func arm() {
        guard (automatic || manual), health.canWrite, !searching, !busy,
              bluetoothReady, let selected else { return }
        #if DEBUG && targetEnvironment(simulator)
        if let replay {
            if manual || replay.consumeAutomaticArrival() { startReplay(replay) }
            return
        }
        #endif
        guard let peripheral = watch ?? discovered[selected.id] ??
                central.retrieveConnectedPeripherals(withServices: [GATT.service])
                    .first(where: { $0.identifier == selected.id }) ??
                central.retrievePeripherals(withIdentifiers: [selected.id]).first else {
            completeScheduled(.failure(BridgeError.watchNotSelected))
            timeout?.cancel()
            manual = false
            status = "Найдите часы через поиск Bluetooth."
            return
        }
        watch = peripheral
        if manual {
            setTimeout(seconds: 45)
            status = "Ожидание подключения к часам…"
        } else {
            status = "Ожидание фонового подключения часов."
        }
        if peripheral.state == .connected {
            startSession(peripheral)
        } else if peripheral.state == .disconnected {
            central.connect(peripheral)
        }
    }

    private func startSession(_ peripheral: CBPeripheral) {
        guard !busy else { return }
        prepareSession()
        peripheral.delegate = self
        peripheral.discoverServices([GATT.service])
    }

    private func prepareSession() {
        stopScan()
        sessionStart = Date()
        busy = true
        session = .services
        transfer = Transfer()
        characteristics.removeAll()
        pendingWrites.removeAll()
        waitingForWrite = nil
        status = "Подключено. Подготовка LifeLog…"
        setTimeout(seconds: 45)
    }

    private func setTimeout(seconds: UInt64) {
        timeout?.cancel()
        timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.finish(BridgeError.timeout.localizedDescription)
        }
    }

    private func finish(_ message: String, result: Result<Int, Error>? = nil) {
        #if DEBUG && targetEnvironment(simulator)
        replayTask?.cancel()
        #endif
        completeScheduled(result ?? .failure(BridgeError.syncFailed(message)))
        timeout?.cancel()
        poller?.cancel()
        pendingWrites.removeAll()
        transfer = Transfer()
        waitingForWrite = nil
        manual = false
        status = message
        session = .closing
        if let watch, watch.state != .disconnected {
            central.cancelPeripheralConnection(watch)
        } else {
            busy = false
            scheduleReconnect()
        }
    }

    private func scheduleReconnect() {
        retry?.cancel()
        guard automatic else { return }
        // Keep a pending connection across suspension, with a backoff for fast link failures.
        if Date().timeIntervalSince(sessionStart) > 10 {
            arm()
            return
        }
        retry = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled else { return }
            self?.arm()
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        if central.state == .poweredOn {
            if let restored {
                if automatic, health.canWrite, restored.identifier == selected?.id {
                    watch = restored
                    restored.delegate = self
                } else {
                    central.cancelPeripheralConnection(restored)
                }
                self.restored = nil
            }
            arm()
        } else if central.state != .unknown && central.state != .resetting {
            completeScheduled(.failure(BridgeError.bluetoothUnavailable))
            timeout?.cancel()
            poller?.cancel()
            retry?.cancel()
            busy = false
            searching = false
            manual = false
            status = "Bluetooth недоступен. Проверьте настройки iPhone."
        }
    }

    func centralManager(_ central: CBCentralManager, willRestoreState dict: [String: Any]) {
        restored = (dict[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral])?
            .first { $0.identifier == selected?.id }
        restored?.delegate = self
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral,
                        advertisementData: [String: Any], rssi RSSI: NSNumber) {
        guard searching else { return }
        let name = (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? peripheral.name ?? ""
        guard name.uppercased().contains("GM-H5600") || name.uppercased().contains("DW-H5600")
        else { return }
        discovered[peripheral.identifier] = peripheral
        if !watches.contains(where: { $0.id == peripheral.identifier }) {
            watches.append(Watch(id: peripheral.identifier, name: name))
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        guard watch === peripheral, health.canWrite, automatic || manual else {
            central.cancelPeripheralConnection(peripheral)
            return
        }
        startSession(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        guard watch === peripheral else { return }
        sessionStart = Date()
        disconnected(error)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        guard watch === peripheral else { return }
        if session == .saving { return }
        disconnected(error)
    }

    private func disconnected(_ error: Error?) {
        completeScheduled(.failure(error ?? BridgeError.linkLost))
        timeout?.cancel()
        poller?.cancel()
        pendingWrites.removeAll()
        waitingForWrite = nil
        transfer = Transfer()
        if session != .closing {
            status = error?.localizedDescription ?? BridgeError.linkLost.localizedDescription
        }
        busy = false
        manual = false
        session = .services
        scheduleReconnect()
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard watch === peripheral, session == .services else { return }
        guard error == nil, let service = peripheral.services?.first(where: { $0.uuid == GATT.service }) else {
            finish((error ?? BridgeError.missingCharacteristics).localizedDescription)
            return
        }
        peripheral.discoverCharacteristics(GATT.characteristics, for: service)
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard watch === peripheral, session == .services else { return }
        for characteristic in service.characteristics ?? [] {
            characteristics[characteristic.uuid] = characteristic
        }
        guard error == nil, GATT.characteristics.allSatisfy({ characteristics[$0] != nil }) else {
            finish((error ?? BridgeError.missingCharacteristics).localizedDescription)
            return
        }
        for id in GATT.notifications {
            guard let characteristic = characteristics[id] else { continue }
            if !characteristic.isNotifying { peripheral.setNotifyValue(true, for: characteristic) }
        }
        beginSetupWhenSubscribed()
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic,
                    error: Error?) {
        guard watch === peripheral, session == .services else { return }
        if let error { finish(error.localizedDescription) } else { beginSetupWhenSubscribed() }
    }

    private func beginSetupWhenSubscribed() {
        guard session == .services, GATT.notifications.allSatisfy({ characteristics[$0]?.isNotifying == true })
        else { return }
        session = .kind
        enqueue(GATT.get, [0x10])
    }

    private func handleStatus(_ bytes: [UInt8]) {
        guard session != .closing, session != .saving else { return }
        if bytes.starts(with: [0x49, 0]) {
            enqueue(GATT.status, [0x49, 1])
        } else if bytes.starts(with: [0x47, 1]), session != .transfer {
            startTransfer()
        } else if bytes.first == 0x10, bytes.count >= 9, session == .kind {
            if [9, 10, 13, 14].contains(bytes[8]) {
                session = .name
                enqueue(GATT.get, [0x23])
            } else {
                session = .ble
                enqueue(GATT.get, [0x11])
            }
        } else if bytes.first == 0x11, bytes.count >= 6, session == .ble {
            var reply = bytes
            reply[5] &= 0xFB
            enqueue(GATT.status, reply)
            session = .name
            enqueue(GATT.get, [0x23])
        } else if bytes.first == 0x23, session == .name {
            session = .ready
            enqueue(GATT.status, bytes)
            enqueue(GATT.get, [0x28])
            enqueue(GATT.get, [0x39])
        } else if bytes.starts(with: [0x39, 0]), session == .ready {
            enqueue(GATT.status, [0x39, 5])
        } else if bytes.starts(with: [0x39, 4]), session == .ready {
            enqueue(GATT.status, [0x39, 4])
        }
    }

    private func startTransfer() {
        session = .transfer
        status = "Чтение фаз сна из LifeLog…"
        setTimeout(seconds: 180)
        send(transfer.begin())
        poller = Task { [weak self] in
            for _ in 0..<60 {
                guard !Task.isCancelled, let self, let poll = self.transfer.poll,
                      self.session == .transfer else { return }
                self.send(poll)
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
            guard !Task.isCancelled, let self, self.transfer.poll != nil else { return }
            self.finish(BridgeError.timeout.localizedDescription)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard watch === peripheral, session != .closing, session != .saving else { return }
        if let error { finish(error.localizedDescription); return }
        guard let value = characteristic.value else { return }
        receive(Array(value), on: characteristic.uuid)
    }

    private func receive(_ bytes: [UInt8], on id: CBUUID) {
        if id == GATT.status {
            handleStatus(bytes)
        } else if session == .transfer {
            do {
                let channel: Transfer.Channel = id == GATT.request ? .request : .convoy
                if let response = try transfer.receive(channel, bytes) { send(response) }
            } catch {
                finish(error.localizedDescription)
            }
        }
    }

    private func send(_ write: Transfer.Write) {
        enqueue(write.channel == .request ? GATT.request : GATT.convoy, write.bytes)
    }

    private func enqueue(_ id: CBUUID, _ bytes: [UInt8]) {
        #if DEBUG && targetEnvironment(simulator)
        if let replay {
            if session == .transfer, transfer.finished { save(device: replay.watch.id) }
            return
        }
        #endif
        // Polls can be retried by the timer. Keep at most one queued copy during backpressure.
        if id == GATT.convoy, bytes == [0, 0, 0],
           pendingWrites.contains(where: { $0.0 == id && $0.1 == bytes }) { return }
        pendingWrites.append((id, bytes))
        flush()
    }

    private func flush() {
        guard waitingForWrite == nil, let watch else { return }
        while let (id, bytes) = pendingWrites.first {
            guard let characteristic = characteristics[id] else {
                finish(BridgeError.missingCharacteristics.localizedDescription)
                return
            }
            let unacknowledged = (id == GATT.get || id == GATT.convoy) &&
                characteristic.properties.contains(.writeWithoutResponse)
            if unacknowledged && !watch.canSendWriteWithoutResponse { return }
            guard unacknowledged || characteristic.properties.contains(.write) else {
                finish(BridgeError.missingCharacteristics.localizedDescription)
                return
            }
            pendingWrites.removeFirst()
            let data = Data(bytes)
            if unacknowledged {
                watch.writeValue(data, for: characteristic, type: .withoutResponse)
            } else {
                waitingForWrite = id
                watch.writeValue(data, for: characteristic, type: .withResponse)
                return
            }
        }
        if session == .transfer && transfer.finished { save(device: watch.identifier) }
    }

    func peripheralIsReady(toSendWriteWithoutResponse peripheral: CBPeripheral) {
        if watch === peripheral { flush() }
    }

    func peripheral(_ peripheral: CBPeripheral, didWriteValueFor characteristic: CBCharacteristic, error: Error?) {
        guard watch === peripheral, waitingForWrite == characteristic.uuid else { return }
        waitingForWrite = nil
        if let error { finish(error.localizedDescription) } else { flush() }
    }

    #if DEBUG && targetEnvironment(simulator)
    private func startReplay(_ replay: SimulatorReplay) {
        prepareSession()
        session = .kind
        replayAudit = ""
        let outcome = replay.nextOutcome()
        replayTask = Task { [weak self] in
            guard let self else { return }
            self.receive([0x10, 0, 0, 0, 0, 0, 0, 0, 9], on: GATT.status)
            self.receive([0x23], on: GATT.status)
            self.receive([0x47, 1], on: GATT.status)
            self.setTimeout(seconds: 2)
            guard outcome != "timeout" else { return }
            for frame in replay.frames {
                guard !Task.isCancelled, self.session == .transfer else { return }
                self.receive(frame.bytes, on: frame.channel == .request ? GATT.request : GATT.convoy)
                if outcome == "disconnect", frame.bytes.first == 5 {
                    self.disconnected(nil)
                    return
                }
            }
        }
    }
    #endif

    private func save(device: UUID) {
        session = .saving
        timeout?.cancel()
        poller?.cancel()
        do {
            let intervals = try transfer.sleep()
            transfer = Transfer()
            try health.enqueue(intervals, device: device)
            Task {
                do {
                    let count = try await health.drain()
                    guard session == .saving, selected?.id == device else { return }
                    if count == 0 && !intervals.isEmpty { throw BridgeError.healthWritePending }
                    #if DEBUG && targetEnvironment(simulator)
                    if let replay {
                        replayAudit = try await health.audit(device: replay.watch.id, expected: intervals)
                    }
                    #endif
                    finish(intervals.isEmpty ? "Часы не передали завершённых интервалов сна."
                           : "Интервалов получено: \(intervals.count).", result: .success(count))
                } catch {
                    guard session == .saving, selected?.id == device else { return }
                    finish("Интервалы ожидают записи в Apple Health. \(error.localizedDescription)")
                }
            }
        } catch {
            finish(error.localizedDescription)
        }
    }
}
