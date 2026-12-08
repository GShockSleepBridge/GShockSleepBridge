import SwiftUI

@main
@MainActor
struct SleepBridgeApp: App {
    @StateObject private var bridge = WatchBridge.shared
    private let phases: [SleepStage] = [.awake, .core, .deep, .rem]

    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Form {
                    Section("Часы") {
                        Button("Найти часы") { bridge.scan() }
                            .disabled(bridge.searching || bridge.busy)
                        ForEach(bridge.watches) { candidate in
                            Button(candidate.name) { bridge.select(candidate) }
                                .disabled(bridge.busy)
                        }
                        Button("Прочитать LifeLog") { bridge.sync() }
                            .disabled(bridge.selected == nil || bridge.busy || bridge.searching)
                    }
                    Section("Bluetooth") {
                        if bridge.busy || bridge.searching { ProgressView() }
                        Text(bridge.status)
                    }
                    if !bridge.diagnosticIntervals.isEmpty {
                        Section("Получено от часов") {
                            ForEach(phases, id: \.self) { phase in
                                LabeledContent(phase.rawValue.capitalized,
                                               value: "\(bridge.diagnosticIntervals.filter { $0.stage == phase }.count)")
                            }
                        }
                    }
                }
                .navigationTitle("Sleep Bridge BLE Test")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
    }
}
