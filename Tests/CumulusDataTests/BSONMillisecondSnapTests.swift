import Foundation
import MongoKitten
import Testing

@testable import CumulusData

// `Date.snappedToBSONMillisecond` (#203, plan Amendment 2): the instant
// `create(on:)` and `save(on:)` stamp, chosen so it reloads `==` from BSON.
// No database: the real `BSONEncoder`/`BSONDecoder` stand in for the round
// trip through the server.

private struct Box: Codable, Equatable {
    var at: Date
}

/// Whole milliseconds since 1970 that, written as `Double(k) / 1000`, BSON
/// encodes back as `k - 1`: just above 2^31 seconds (2038-01-19), found by
/// the plan's probe.
private let truncatedIn2038 = Date(timeIntervalSince1970: Double(2_147_484_648_003) / 1000)

private let inputs: [Date] = [
    Date(timeIntervalSince1970: 1_700_000_000),
    Date(timeIntervalSince1970: 1_764_620_000.123_456),
    truncatedIn2038,
    Date(timeIntervalSince1970: 0),
]

private func reloaded(_ date: Date) throws -> Date {
    try BSONDecoder().decode(Box.self, from: try BSONEncoder().encode(Box(at: date))).at
}

@Suite("BSON millisecond snap")
struct BSONMillisecondSnapTests {
    @Test("the 2038 probe instant does not round-trip unsnapped")
    func probeInstantFailsUnsnapped() throws {
        #expect(try reloaded(truncatedIn2038) != truncatedIn2038)
    }

    @Test("a snapped instant reloads equal from BSON", arguments: inputs)
    func snappedRoundTrips(_ input: Date) throws {
        let snapped = input.snappedToBSONMillisecond
        #expect(try reloaded(snapped) == snapped)
    }

    @Test("snapping is idempotent", arguments: inputs)
    func idempotent(_ input: Date) {
        let snapped = input.snappedToBSONMillisecond
        #expect(snapped.snappedToBSONMillisecond == snapped)
    }

    @Test("a snapped instant is never later than its input and within 2 ms", arguments: inputs)
    func earlierAndClose(_ input: Date) {
        let snapped = input.snappedToBSONMillisecond
        #expect(snapped <= input)
        #expect(input.timeIntervalSince(snapped) < 0.002)
    }
}
