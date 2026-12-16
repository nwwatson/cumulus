import Foundation
import Testing

@testable import CumulusData

// `DateBucketCounts` as a value (#480, ADR 0076 §2–3): UTC keys and bucket
// starts, the collection conformance, and `filled(from:through:)`. No
// MongoDB. The helpers never read the machine's zone, so these hold on a
// machine in any zone.

/// An instant from an ISO 8601 UTC string, e.g. `"2026-12-01T00:30:00Z"`.
private func utc(_ iso: String) -> Date {
    guard let date = ISO8601DateFormatter().date(from: iso) else {
        preconditionFailure("not an ISO 8601 instant: \(iso)")
    }
    return date
}

private func counts(_ unit: DateBucketUnit, _ pairs: [(String, Int)]) -> DateBucketCounts {
    DateBucketCounts(unit: unit, counts: pairs.map { (start: utc($0.0), count: $0.1) })
}

private func pairs(_ value: DateBucketCounts) -> [String] {
    value.map { "\($0.key)=\($0.count)" }
}

@Suite("DateBucketCounts")
struct DateBucketCountsTests {
    @Test("keys are zero-padded yyyy-MM-dd and yyyy-MM in UTC")
    func keys() {
        #expect(DateBucketCounts.key(for: utc("2026-12-15T00:00:00Z"), .day) == "2026-12-15")
        #expect(DateBucketCounts.key(for: utc("2026-12-01T00:00:00Z"), .month) == "2026-12")
        #expect(DateBucketCounts.key(for: utc("2026-01-05T00:00:00Z"), .day) == "2026-01-05")
        #expect(DateBucketCounts.key(for: utc("2026-01-01T00:00:00Z"), .month) == "2026-01")
        let value = counts(.day, [("2026-12-15T00:00:00Z", 3)])
        #expect(value.first?.key == "2026-12-15")
    }

    @Test("bucket starts truncate in UTC, whatever the machine's zone")
    func utcEdges() {
        let early = utc("2026-12-01T00:30:00Z")
        #expect(DateBucketCounts.start(of: early, .day) == utc("2026-12-01T00:00:00Z"))
        #expect(DateBucketCounts.key(for: DateBucketCounts.start(of: early, .day), .day) == "2026-12-01")
        let late = utc("2026-11-30T23:59:59Z")
        #expect(DateBucketCounts.start(of: late, .day) == utc("2026-11-30T00:00:00Z"))
        #expect(DateBucketCounts.key(for: DateBucketCounts.start(of: late, .day), .day) == "2026-11-30")
        #expect(DateBucketCounts.start(of: late, .month) == utc("2026-11-01T00:00:00Z"))
        #expect(DateBucketCounts.start(of: early, .month) == utc("2026-12-01T00:00:00Z"))
    }

    @Test("the collection is the stored buckets, in order")
    func collection() {
        let value = counts(.day, [("2026-11-30T00:00:00Z", 1), ("2026-12-01T00:00:00Z", 2)])
        #expect(value.count == 2)
        #expect(value.first?.start == utc("2026-11-30T00:00:00Z"))
        #expect(value.last?.count == 2)
        #expect(pairs(value) == ["2026-11-30=1", "2026-12-01=2"])
        #expect(value.unit == .day)

        let empty = counts(.month, [])
        #expect(empty.isEmpty)
        #expect(empty.unit == .month)
    }

    @Test("filled adds a zero for each missing day, edges truncated to UTC")
    func filledDays() {
        let value = counts(.day, [("2026-12-01T00:00:00Z", 2)])
            .filled(from: utc("2026-11-29T23:59:59Z"), through: utc("2026-12-02T00:00:00Z"))
        #expect(pairs(value) == ["2026-11-29=0", "2026-11-30=0", "2026-12-01=2", "2026-12-02=0"])
        #expect(value[0].start == utc("2026-11-29T00:00:00Z"))
        #expect(value.unit == .day)
    }

    @Test("filled steps months across a year end")
    func filledMonths() {
        let value = counts(.month, [("2026-12-01T00:00:00Z", 4)])
            .filled(from: utc("2026-10-31T23:00:00Z"), through: utc("2027-01-01T00:00:00Z"))
        #expect(pairs(value) == ["2026-10=0", "2026-11=0", "2026-12=4", "2027-01=0"])
        #expect(
            value.map(\.start) == [
                utc("2026-10-01T00:00:00Z"), utc("2026-11-01T00:00:00Z"), utc("2026-12-01T00:00:00Z"),
                utc("2027-01-01T00:00:00Z"),
            ])
    }

    @Test("filled keeps a bucket outside the range, in order")
    func filledKeepsOutsideBuckets() {
        let value = counts(.day, [("2026-01-05T00:00:00Z", 9), ("2026-12-01T00:00:00Z", 2)])
            .filled(from: utc("2026-11-29T00:00:00Z"), through: utc("2026-12-02T00:00:00Z"))
        #expect(
            pairs(value) == ["2026-01-05=9", "2026-11-29=0", "2026-11-30=0", "2026-12-01=2", "2026-12-02=0"])
    }

    @Test("filling an empty value gives zeros of its unit")
    func filledEmpty() {
        let value = counts(.month, [])
            .filled(from: utc("2024-02-29T12:00:00Z"), through: utc("2024-03-01T00:00:00Z"))
        #expect(pairs(value) == ["2024-02=0", "2024-03=0"])
        #expect(value.unit == .month)

        let leap = counts(.day, [])
            .filled(from: utc("2024-02-28T00:00:00Z"), through: utc("2024-03-01T00:00:00Z"))
        #expect(pairs(leap) == ["2024-02-28=0", "2024-02-29=0", "2024-03-01=0"])
    }

    @Test("from after through returns the value unchanged")
    func filledBackwards() {
        let value = counts(.day, [("2026-12-01T00:00:00Z", 2)])
        #expect(
            value.filled(from: utc("2026-12-05T00:00:00Z"), through: utc("2026-11-01T00:00:00Z")) == value)
    }

    @Test("from and through in one bucket give exactly that bucket")
    func filledOneBucket() {
        let value = counts(.day, [])
            .filled(from: utc("2026-12-01T01:00:00Z"), through: utc("2026-12-01T23:00:00Z"))
        #expect(pairs(value) == ["2026-12-01=0"])
        let kept = counts(.month, [("2026-12-01T00:00:00Z", 7)])
            .filled(from: utc("2026-12-03T00:00:00Z"), through: utc("2026-12-30T00:00:00Z"))
        #expect(pairs(kept) == ["2026-12=7"])
    }

    @Test("after filled, starts are strictly ascending and never repeat")
    func filledIsStrictlyAscending() {
        let value = counts(
            .day,
            [("2026-11-01T00:00:00Z", 1), ("2026-11-30T00:00:00Z", 1), ("2026-12-02T00:00:00Z", 5)]
        )
        .filled(from: utc("2026-11-28T00:00:00Z"), through: utc("2026-12-04T00:00:00Z"))
        let starts = value.map(\.start)
        #expect(zip(starts, starts.dropFirst()).allSatisfy { $0 < $1 })
        #expect(Set(starts).count == starts.count)
        #expect(value.count == 1 + 7)
    }
}
