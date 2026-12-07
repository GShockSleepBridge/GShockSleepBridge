import Foundation

public enum SleepStage: String, Codable, Sendable {
    case awake, core, deep, rem

    fileprivate init?(wireCode: UInt32) {
        switch wireCode {
        case 0xFFFFFFFE: self = .awake
        case 0xFFFFFFFB: self = .core
        case 0xFFFFFFFA: self = .deep
        case 0xFFFFFFFD: self = .rem
        default: return nil
        }
    }
}

public struct SleepInterval: Codable, Hashable, Sendable {
    public let stage: SleepStage
    public let start: Date
    public let end: Date

    public func syncIdentifier(device: UUID) -> String {
        let startSeconds = Int64(start.timeIntervalSince1970)
        let endSeconds = Int64(end.timeIntervalSince1970)
        return "casio.sleep.\(device.uuidString).\(startSeconds).\(endSeconds).\(stage.rawValue)"
    }
}

func littleEndian(_ bytes: [UInt8], at index: Int, count: Int) -> UInt32 {
    (0..<count).reduce(0) { result, offset in
        result | (UInt32(bytes[index + offset]) << (8 * offset))
    }
}

public enum SleepDecoder {
    public static func decode(stages: [UInt8], nights: [UInt8]) throws -> [SleepInterval] {
        let stageSize = 2016
        let nightSize = 55
        guard stages.count % stageSize == 0, nights.count % nightSize == 0,
              stages.count / stageSize == nights.count / nightSize else {
            throw LifeLogError.invalidFrame
        }
        var result: [SleepInterval] = []
        for record in 0..<(nights.count / nightSize) {
            let night = record * nightSize
            let timeline = record * stageSize
            guard timestamp(stages, at: timeline, clock: nil) != nil,
                  let start = timestamp(nights, at: night, clock: night + 48) else { continue }
            var previous: (seconds: UInt32, stage: SleepStage?)?
            var intervals: [SleepInterval] = []
            for index in 0..<250 {
                let position = timeline + 8 + index * 8
                let seconds = littleEndian(stages, at: position, count: 4)
                let code = littleEndian(stages, at: position + 4, count: 4)
                if seconds >= 0xFFFFFFFE || (seconds == 0 && code == 0) { break }
                guard seconds <= 48 * 3600, previous.map({ seconds > $0.seconds }) ?? true else {
                    throw LifeLogError.invalidTimeline
                }
                if let previous, let stage = previous.stage {
                    intervals.append(SleepInterval(
                        stage: stage,
                        start: start.addingTimeInterval(Double(previous.seconds)),
                        end: start.addingTimeInterval(Double(seconds))
                    ))
                }
                previous = (seconds, SleepStage(wireCode: code))
            }
            result.append(contentsOf: intervals)
        }
        let sorted = Array(Set(result)).sorted { $0.start < $1.start }
        for (first, second) in zip(sorted, sorted.dropFirst()) where first.end > second.start {
            throw LifeLogError.invalidTimeline
        }
        return sorted
    }

    private static func timestamp(_ bytes: [UInt8], at date: Int, clock: Int?) -> Date? {
        func bcd(_ value: UInt8) -> Int? {
            guard value >> 4 < 10, value & 15 < 10 else { return nil }
            return Int(value >> 4) * 10 + Int(value & 15)
        }
        guard let year = bcd(bytes[date]), let month = bcd(bytes[date + 1]),
              let day = bcd(bytes[date + 2]) else { return nil }
        let hour = clock.map { Int(bytes[$0]) } ?? bcd(bytes[date + 3])
        let minute = clock.map { Int(bytes[$0 + 1]) } ?? bcd(bytes[date + 4])
        let second = clock == nil ? bcd(bytes[date + 5]) : 0
        guard let hour, let minute, let second, hour < 24, minute < 60, second < 60 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(year: 2000 + year, month: month, day: day,
                                        hour: hour, minute: minute, second: second)
        guard let value = calendar.date(from: components),
              calendar.component(.day, from: value) == day,
              calendar.component(.month, from: value) == month else { return nil }
        return value
    }
}
