public struct Transfer {
    public enum Channel: Equatable { case request, convoy }
    public struct Write: Equatable {
        public let channel: Channel
        public let bytes: [UInt8]
    }

    private enum Phase { case idle, polling, first, second, firstEcho, secondEcho, bulk, done }
    private var phase = Phase.idle
    private var log = LifeLog()
    private static let start = Write(channel: .request, bytes: [0, 0x2E, 255, 255, 255, 255, 255])

    public init() {}
    public var finished: Bool { phase == .done }
    public var poll: Write? { phase == .polling ? Write(channel: .convoy, bytes: [0, 0, 0]) : nil }

    public mutating func begin() -> Write {
        phase = .polling
        return Self.start
    }

    public mutating func receive(_ channel: Channel, _ bytes: [UInt8]) throws -> Write? {
        if channel == .convoy {
            switch phase {
            case .polling where bytes == [0, 0, 0]:
                phase = .first
                return Write(channel: .convoy, bytes: [4] + Array(repeating: 0, count: 9))
            case .first where bytes.starts(with: [4, 0]):
                phase = .second
                return Write(channel: .convoy, bytes: [4, 1, 24, 0, 24, 0, 0, 0, 0xDC, 5])
            case .second where bytes.starts(with: [4, 0]):
                phase = .firstEcho
                return Write(channel: .convoy, bytes: [6] + Array(repeating: 0, count: 13))
            case .firstEcho where bytes.count == 9 && bytes.first == 6:
                phase = .secondEcho
                return Write(channel: .convoy, bytes: bytes)
            case .secondEcho where bytes.count == 9 && bytes.first == 6:
                phase = .bulk
                return Self.start
            case .bulk where bytes.first == 5:
                try log.append(fragment: bytes)
                return Write(channel: .convoy, bytes: [7] + Array(repeating: 0, count: 14))
            default: return nil
            }
        }
        guard phase == .bulk else { return nil }
        if bytes.starts(with: [0, 0x2E]), bytes.count >= 6, bytes[2] != 255 {
            try log.announce(bytes[2], length: Int(littleEndian(bytes, at: 3, count: 3)))
        } else if bytes.starts(with: [4, 0x2E]) {
            phase = .done
        } else if !bytes.starts(with: [7, 0x2E]) {
            return nil
        }
        return Write(channel: .request, bytes: bytes)
    }

    public func sleep() throws -> [SleepInterval] {
        guard finished else { throw LifeLogError.incomplete }
        return try log.sleep()
    }
}
