import AppIntents
import SwiftUI
import UIKit

@main
@MainActor
struct SleepBridgeApp: App {
    @StateObject private var bridge = WatchBridge.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Form {
                    Section("Apple Health") {
                        if bridge.healthReady {
                            Label("Запись сна разрешена", systemImage: "checkmark.circle")
                        } else {
                            Button("Разрешить запись сна") {
                                Task { await bridge.connectHealth() }
                            }
                        }
                    }
                    Section {
                        if let watch = bridge.selected {
                            Label(watch.name, systemImage: "applewatch")
                        }
                        Button(bridge.searching ? "Поиск часов…" : "Найти часы") { bridge.scan() }
                            .disabled(bridge.searching || bridge.busy)
                        ForEach(bridge.watches) { candidate in
                            Button(candidate.name) { bridge.select(candidate) }
                                .disabled(bridge.busy)
                        }
                        Button("Синхронизировать сон") { bridge.sync() }
                            .disabled(bridge.selected == nil || !bridge.healthReady || bridge.busy || bridge.searching)
                        Toggle("Фоновая синхронизация", isOn: Binding(
                            get: { bridge.automatic }, set: { bridge.setAutomatic($0) }
                        ))
                        .disabled(bridge.selected == nil || !bridge.healthReady)
                    } header: {
                        Text("Часы")
                    } footer: {
                        Text("Совместимость GM‑H5600 (3577) проверяется. Для первого сеанса включите режим подключения на часах.")
                    }
                    Section {
                        NavigationLink("Пример фаз сна") {
                            List {
                                Text("Awake · 5 мин")
                                Text("Core · 30 мин")
                                Text("Deep · 20 мин")
                                Text("REM · 15 мин")
                            }
                            .navigationTitle("Синтетический пример")
                        }
                    }
                    Section("Синхронизация") {
                        if bridge.busy || bridge.searching { ProgressView() }
                        Text(bridge.status).accessibilityIdentifier("sync-status")
                        #if DEBUG && targetEnvironment(simulator)
                        if bridge.isReplay {
                            Text(bridge.replayAudit).accessibilityIdentifier("health-audit")
                        }
                        #endif
                    }
                }
                .navigationTitle("G‑Shock Sleep Bridge")
                .navigationBarTitleDisplayMode(.inline)
            }
            .onReceive(NotificationCenter.default.publisher(
                for: UIApplication.protectedDataDidBecomeAvailableNotification
            )) { _ in
                bridge.retryHealthWrites()
            }
            .onChange(of: scenePhase) { phase in
                if phase == .active { bridge.resume() }
            }
        }
    }
}

struct SyncCasioSleepIntent: AppIntent {
    static let title: LocalizedStringResource = "Синхронизировать сон Casio"
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let count = try await WatchBridge.shared.syncFromShortcut()
        return .result(dialog: "Интервалов записано в Apple Health: \(count).")
    }
}
