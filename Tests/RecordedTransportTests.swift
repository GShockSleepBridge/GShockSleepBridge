import Foundation
import XCTest
@testable import GShockSleepCore

final class RecordedTransportTests: XCTestCase {
    func testRecordedDW5600BulkTransportDoesNotInventSleep() throws {
        guard let path = Bundle.module.url(forResource: "real-transport", withExtension: "txt",
                                           subdirectory: "Fixtures") else {
            throw XCTSkip("Run scripts/prepare-simulator-replay.py for the pinned capture")
        }
        let trace = try String(contentsOf: path, encoding: .utf8)
        var transfer = Transfer()
        _ = transfer.begin()
        for packet: [UInt8] in [[0, 0, 0], [4, 0], [4, 0], [6] + Array(repeating: 0, count: 8),
                                [6] + Array(repeating: 0, count: 8)] {
            XCTAssertNotNil(try transfer.receive(.convoy, packet))
        }
        var announcements = 0
        var notifications = 0
        for line in trace.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ")
            if fields.first == "A" {
                let tag = try XCTUnwrap(UInt8(fields[1], radix: 16))
                let count = try XCTUnwrap(UInt32(fields[2]))
                let bytes: [UInt8] = [0, 0x2e, tag, UInt8(truncatingIfNeeded: count),
                                      UInt8(truncatingIfNeeded: count >> 8), UInt8(truncatingIfNeeded: count >> 16)]
                XCTAssertNotNil(try transfer.receive(.request, bytes))
                announcements += 1
            } else if fields.first == "N" {
                let hex = Array(fields[1].utf8)
                let bytes = try stride(from: 0, to: hex.count, by: 2).map {
                    try XCTUnwrap(UInt8(String(decoding: hex[$0..<($0 + 2)], as: UTF8.self), radix: 16))
                }
                XCTAssertNotNil(try transfer.receive(.convoy, bytes))
                notifications += 1
            }
        }
        XCTAssertEqual(announcements, 11)
        XCTAssertGreaterThan(notifications, 10)
        _ = try transfer.receive(.request, [4, 0x2e])
        XCTAssertTrue(try transfer.sleep().isEmpty)
    }
}
