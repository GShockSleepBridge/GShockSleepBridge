import Foundation
import XCTest
@testable import GShockSleepCore

final class SleepTests: XCTestCase {
    private func realNight() throws -> (night: [UInt8], stages: [UInt8]) {
        guard let url = Bundle.module.url(forResource: "real-night", withExtension: "txt",
                                          subdirectory: "Fixtures") else {
            throw XCTSkip("Private DW-H5600 capture is not part of this checkout.")
        }
        let lines = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline)
        func bytes(_ line: Substring) throws -> [UInt8] {
            let ascii = Array(line.utf8)
            return try stride(from: 0, to: ascii.count, by: 2).map { index in
                try XCTUnwrap(UInt8(String(decoding: ascii[index..<(index + 2)], as: UTF8.self), radix: 16))
            }
        }
        XCTAssertEqual(lines.count, 2)
        guard lines.count == 2, lines.allSatisfy({ $0.utf8.count.isMultiple(of: 2) }) else {
            throw LifeLogError.invalidFrame
        }
        return try (bytes(lines[0]), bytes(lines[1]))
    }

    private func recordedUTCExpectations() throws -> [String] {
        guard let url = Bundle.module.url(forResource: "real-night-expected-utc", withExtension: "txt",
                                          subdirectory: "Fixtures") else {
            throw XCTSkip("Private UTC reference is not part of this checkout.")
        }
        let values = try String(contentsOf: url, encoding: .utf8).split(whereSeparator: \.isNewline).map(String.init)
        XCTAssertEqual(values.count, 3)
        return try (0..<3).map { try XCTUnwrap(values.indices.contains($0) ? values[$0] : nil) }
    }

    func testRealDW5600NightUsesRecordedBoundariesInUTC() throws {
        let source = try realNight()
        let intervals = try SleepDecoder.decode(stages: source.stages, nights: source.night)
        let first = try XCTUnwrap(intervals.first)
        let last = try XCTUnwrap(intervals.last)
        XCTAssertEqual(intervals.count, 56)
        XCTAssertEqual(Set(intervals.map(\.stage)), Set([.awake, .core, .deep, .rem]))
        let utc = ISO8601DateFormatter()
        let expected = try recordedUTCExpectations()
        XCTAssertTrue(utc.string(from: first.start) == expected[0])
        XCTAssertTrue(utc.string(from: first.end) == expected[1])
        XCTAssertTrue(utc.string(from: last.end) == expected[2])
        XCTAssertEqual(first.stage, .awake)
        XCTAssertEqual(last.stage, .deep)
        XCTAssertEqual(last.end.timeIntervalSince(last.start), 30)
    }

    func testUnknownStageLeavesAGapAndMissingAnchorDropsTheRecord() throws {
        let source = try realNight()
        var stages = source.stages
        stages[20] = 0xF9
        let intervals = try SleepDecoder.decode(stages: stages, nights: source.night)
        XCTAssertEqual(intervals.count, 55)
        XCTAssertLessThan(intervals[0].end, intervals[1].start)
        var night = source.night
        night[48] = 0xFE
        XCTAssertTrue(try SleepDecoder.decode(stages: stages, nights: night).isEmpty)
    }

    func testStableIdentifiersAndRepeatedRecords() throws {
        let source = syntheticNight()
        let intervals = try SleepDecoder.decode(stages: source.stages, nights: source.night)
        let replay = try SleepDecoder.decode(stages: source.stages + source.stages,
                                             nights: source.night + source.night)
        let device = UUID()
        let identifiers = intervals.map { $0.syncIdentifier(device: device) }
        XCTAssertEqual(identifiers, replay.map { $0.syncIdentifier(device: device) })
        XCTAssertEqual(Set(identifiers).count, identifiers.count)
    }

    func testBulkReassemblyAcrossNotificationAndChecksumBoundaries() throws {
        let source = syntheticNight()
        var transfer = Transfer()
        XCTAssertEqual(transfer.begin().channel, .request)
        XCTAssertNotNil(transfer.poll)
        XCTAssertNotNil(try transfer.receive(.convoy, [0, 0, 0]))
        XCTAssertNotNil(try transfer.receive(.convoy, [4, 0]))
        XCTAssertNotNil(try transfer.receive(.convoy, [4, 0]))
        let setup: [UInt8] = [6, 1, 0, 0, 0, 0, 0, 0, 2]
        XCTAssertEqual(try transfer.receive(.convoy, setup)?.bytes, setup)
        XCTAssertEqual(try transfer.receive(.convoy, setup)?.channel, .request)

        func lengthBytes(_ count: Int) -> [UInt8] {
            [UInt8(truncatingIfNeeded: count), UInt8(truncatingIfNeeded: count >> 8), 0]
        }
        func frame(_ tag: UInt8, _ body: [UInt8]) -> [UInt8] {
            [tag] + lengthBytes(body.count + 5) + [0] + body
        }
        let blocks: [(UInt8, [UInt8])] = [
            (0, [0, 15, 0, 0, 0] + Array(repeating: 0, count: 15)),
            (0x53, frame(0x53, source.stages)),
            (0x5A, frame(0x5A, source.night))
        ]
        for (tag, block) in blocks {
            let announcement: [UInt8] = [0, 0x2E, tag] + lengthBytes(block.count)
            XCTAssertEqual(try transfer.receive(.request, announcement)?.bytes, announcement)
        }
        var bulk: [UInt8] = []
        for (_, block) in blocks {
            for offset in stride(from: 0, to: block.count, by: 512) {
                bulk.append(contentsOf: block[offset..<min(offset + 512, block.count)].map { $0 ^ 255 })
                bulk.append(contentsOf: [42, 75])
            }
        }
        for offset in stride(from: 0, to: bulk.count, by: 19) {
            let fragment: [UInt8] = [5] + Array(bulk[offset..<min(offset + 19, bulk.count)])
            XCTAssertEqual(try transfer.receive(.convoy, fragment)?.bytes.first, 7)
        }
        XCTAssertThrowsError(try transfer.sleep())
        XCTAssertEqual(try transfer.receive(.request, [4, 0x2E])?.bytes, [4, 0x2E])
        XCTAssertEqual(try transfer.sleep(),
                       try SleepDecoder.decode(stages: source.stages, nights: source.night))
    }

    private func syntheticNight() -> (night: [UInt8], stages: [UInt8]) {
        var night = [UInt8](repeating: 0xFE, count: 55)
        night.replaceSubrange(0..<3, with: [0x24, 0x01, 0x01])
        night[48] = 23
        night[49] = 59
        var stages = [UInt8](repeating: 0, count: 2016)
        stages.replaceSubrange(0..<6, with: [0x24, 0x01, 0x01, 0x23, 0x59, 0])
        for (index, stage) in [UInt32(0xFFFFFFFE), 0xFFFFFFFB, 0xFFFFFFFA, 0xFFFFFFFD, 0xFFFFFFFE].enumerated() {
            let time = UInt32(index * 30)
            let fields = [time, stage].flatMap { word in
                (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) }
            }
            stages.replaceSubrange((8 + index * 8)..<(16 + index * 8), with: fields)
        }
        return (night, stages)
    }

    func testSyntheticNightCoversAllFourStagesAndUTCBoundary() throws {
        let source = syntheticNight()
        let intervals = try SleepDecoder.decode(stages: source.stages, nights: source.night)
        XCTAssertEqual(intervals.map(\.stage), [.awake, .core, .deep, .rem])
        let utc = ISO8601DateFormatter()
        XCTAssertEqual(utc.string(from: try XCTUnwrap(intervals.first).start), "2024-01-01T23:59:00Z")
        XCTAssertEqual(utc.string(from: try XCTUnwrap(intervals.last).end), "2024-01-02T00:01:00Z")
    }

    func testTruncatedPayloadIsRejected() throws {
        var log = LifeLog()
        try log.announce(0, length: 20)
        try log.append(fragment: [5, 255])
        XCTAssertThrowsError(try log.sleep())
    }
}
