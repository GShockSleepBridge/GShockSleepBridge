import Foundation

public enum LifeLogError: LocalizedError {
    case invalidFrame, invalidTimeline, incomplete
    public var errorDescription: String? {
        switch self {
        case .invalidFrame: return "Часы передали LifeLog неизвестного формата."
        case .invalidTimeline: return "Последовательность фаз сна повреждена."
        case .incomplete: return "Передача LifeLog не завершена."
        }
    }
}

public struct LifeLog {
    private var blocks: [(tag: UInt8, length: Int)] = []
    private var payload: [UInt8] = []
    private static let limit = 2 * 1024 * 1024

    public init() {}

    public mutating func announce(_ tag: UInt8, length: Int) throws {
        guard length > 0, length <= Self.limit,
              !blocks.contains(where: { $0.tag == tag }) else { throw LifeLogError.invalidFrame }
        if tag == 0 {
            guard blocks.isEmpty, length == 20 else { throw LifeLogError.invalidFrame }
        }
        blocks.append((tag, length))
    }

    public mutating func append(fragment: [UInt8]) throws {
        guard fragment.first == 5, fragment.count > 1,
              fragment.count - 1 <= Self.limit - payload.count else {
            throw LifeLogError.invalidFrame
        }
        payload.append(contentsOf: fragment.dropFirst())
    }

    public func sleep() throws -> [SleepInterval] {
        let allBlocks = blocks.first?.tag == 0 ? blocks : [(tag: 0, length: 20)] + blocks
        var position = 0
        var stages: [UInt8]?
        var nights: [UInt8]?
        for block in allBlocks {
            var remaining = block.length
            var decoded: [UInt8] = []
            while remaining > 0 {
                let count = min(512, remaining)
                guard position + count + 2 <= payload.count else { throw LifeLogError.incomplete }
                // The DW-H5600 capture establishes checksum placement. Its algorithm is unverified.
                decoded.append(contentsOf: payload[position..<(position + count)].map { $0 ^ 0xFF })
                position += count + 2
                remaining -= count
            }
            if block.tag == 0 {
                guard decoded.starts(with: [0, 15, 0, 0, 0]) else { throw LifeLogError.invalidFrame }
                continue
            }
            guard decoded.count >= 5, decoded[0] == block.tag,
                  littleEndian(decoded, at: 1, count: 4) == UInt32(block.length) else {
                throw LifeLogError.invalidFrame
            }
            if block.tag == 0x53 { stages = Array(decoded.dropFirst(5)) }
            if block.tag == 0x5A { nights = Array(decoded.dropFirst(5)) }
        }
        guard position == payload.count else { throw LifeLogError.invalidFrame }
        guard let stages, let nights else { return [] }
        return try SleepDecoder.decode(stages: stages, nights: nights)
    }
}
