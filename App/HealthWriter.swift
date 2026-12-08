import Foundation
import HealthKit

@MainActor
final class HealthWriter {
    private let store = HKHealthStore()
    private let type = HKObjectType.categoryType(forIdentifier: .sleepAnalysis)!
    private let files = FileManager.default
    private var draining = false

    private struct Batch: Codable {
        let device: UUID
        let intervals: [SleepInterval]
    }

    var canWrite: Bool {
        HKHealthStore.isHealthDataAvailable() && store.authorizationStatus(for: type) == .sharingAuthorized
    }

    func authorize() async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw BridgeError.healthUnavailable }
        #if DEBUG && targetEnvironment(simulator)
        let read: Set<HKObjectType> = ProcessInfo.processInfo.environment["BRIDGE_REPLAY"] == nil ? [] : [type]
        #else
        let read: Set<HKObjectType> = []
        #endif
        try await store.requestAuthorization(toShare: [type], read: read)
        guard canWrite else { throw BridgeError.healthUnavailable }
    }

    func enqueue(_ intervals: [SleepInterval], device: UUID) throws {
        guard !intervals.isEmpty else { return }
        let directory = try queueDirectory()
        let url = directory.appendingPathComponent(UUID().uuidString).appendingPathExtension("json")
        let data = try JSONEncoder().encode(Batch(device: device, intervals: intervals))
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    @discardableResult
    func drain() async throws -> Int {
        guard canWrite, !draining else { return 0 }
        draining = true
        defer { draining = false }
        let directory = try queueDirectory()
        var count = 0
        while let url = try files.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .first(where: { $0.pathExtension == "json" }) {
            let batch = try JSONDecoder().decode(Batch.self, from: Data(contentsOf: url))
            try await save(batch.intervals, device: batch.device)
            try files.removeItem(at: url)
            count += batch.intervals.count
        }
        return count
    }

    private func queueDirectory() throws -> URL {
        let support = try files.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                    appropriateFor: nil, create: true)
        var directory = support.appendingPathComponent("PendingSleep", isDirectory: true)
        try files.createDirectory(at: directory, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }

    private func save(_ intervals: [SleepInterval], device: UUID) async throws {
        guard canWrite else { throw BridgeError.healthUnavailable }
        guard !intervals.isEmpty else { return }
        let samples = intervals.map { interval in
            HKCategorySample(type: type, value: value(for: interval.stage).rawValue,
                             start: interval.start, end: interval.end, metadata: [
                                HKMetadataKeySyncIdentifier: interval.syncIdentifier(device: device),
                                HKMetadataKeySyncVersion: 1
                             ])
        }
        try await store.save(samples)
    }

    #if DEBUG && targetEnvironment(simulator)
    func audit(device: UUID, expected: [SleepInterval]) async throws -> String {
        let ids = expected.map { $0.syncIdentifier(device: device) }
        guard !ids.isEmpty else { return "HealthKit: empty transfer" }
        let predicate = HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier,
                                                     allowedValues: ids)
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: type, predicate: predicate)],
                                            sortDescriptors: [])
        let samples = try await query.result(for: store)
        let expectedByID = Dictionary(uniqueKeysWithValues: zip(ids, expected))
        // HKCategoryValueSleepAnalysis raw values, independent of the write mapping.
        let expectedValues: [SleepStage: Int] = [.awake: 2, .core: 3, .deep: 4, .rem: 5]
        let exact = samples.allSatisfy { sample in
            guard let id = sample.metadata?[HKMetadataKeySyncIdentifier] as? String,
                  let interval = expectedByID[id] else { return false }
            return sample.value == expectedValues[interval.stage] &&
                sample.startDate == interval.start && sample.endDate == interval.end
        }
        let unique = Set(samples.compactMap { $0.metadata?[HKMetadataKeySyncIdentifier] as? String })
        return "HealthKit: \(samples.count)/\(ids.count), unique \(unique.count), phases \(Set(samples.map(\.value)).count), exact \(exact)"
    }
    #endif

    private func value(for stage: SleepStage) -> HKCategoryValueSleepAnalysis {
        switch stage {
        case .awake: return .awake
        case .core: return .asleepCore
        case .deep: return .asleepDeep
        case .rem: return .asleepREM
        }
    }
}

enum BridgeError: LocalizedError {
    case healthUnavailable, missingCharacteristics, timeout, linkLost
    case watchNotSelected, alreadySyncing, bluetoothUnavailable, healthWritePending
    case syncFailed(String)
    var errorDescription: String? {
        switch self {
        case .watchNotSelected: return "Сначала выберите часы в Sleep Bridge."
        case .alreadySyncing: return "Sleep Bridge уже синхронизируется."
        case .bluetoothUnavailable: return "Bluetooth недоступен."
        case .healthWritePending: return "Интервалы сохранены и ожидают записи в Apple Health."
        case .syncFailed(let message): return message
        case .healthUnavailable: return "Разрешите запись сна в Apple Health на iPhone."
        case .missingCharacteristics: return "Часы не предоставили необходимые Bluetooth‑характеристики."
        case .timeout: return "Часы не завершили Bluetooth‑сеанс. Повторите синхронизацию вблизи часов."
        case .linkLost: return "Bluetooth‑соединение с часами прервалось."
        }
    }
}
