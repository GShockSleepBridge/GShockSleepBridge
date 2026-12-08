#if DEBUG && targetEnvironment(simulator)
import Foundation

/// Test transport. Only the simulator's Debug build can enable it.
@MainActor
final class SimulatorReplay {
    let watch = WatchBridge.Watch(id: UUID(), name: "DW-H5600 Replay")
    let frames: [(channel: Transfer.Channel, bytes: [UInt8])]
    private var outcomes: [String]

    init?() {
        let environment = ProcessInfo.processInfo.environment
        guard let trace = environment["BRIDGE_REPLAY"] else { return nil }
        outcomes = (environment["BRIDGE_OUTCOMES"] ?? "").split(separator: ",").map(String.init)
        frames = trace.split(whereSeparator: \.isNewline).compactMap { line in
            guard let direction = line.first, direction == "R" || direction == "C" else { return nil }
            let hex = Array(line.dropFirst().utf8)
            guard hex.count.isMultiple(of: 2) else { return nil }
            let bytes = stride(from: 0, to: hex.count, by: 2).compactMap {
                UInt8(String(decoding: hex[$0..<($0 + 2)], as: UTF8.self), radix: 16)
            }
            guard bytes.count * 2 == hex.count else { return nil }
            return (direction == "R" ? .request : .convoy, bytes)
        }
    }

    func nextOutcome() -> String { outcomes.isEmpty ? "success" : outcomes.removeFirst() }
}
#endif
