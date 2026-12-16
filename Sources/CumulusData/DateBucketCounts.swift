import Foundation

/// The unit `Query.count(groupedBy:per:on:)` buckets by, always in UTC (ADR
/// 0076 §1). Rails analogue: the SQL expression in
/// `group("DATE(created_at)")` (`.day`) or
/// `group("strftime('%Y-%m', created_at)")` (`.month`).
public enum DateBucketUnit: Sendable, Hashable {
    /// A UTC day: key `"2026-12-15"`, start 2026-12-15T00:00:00Z.
    case day
    /// A UTC calendar month: key `"2026-12"`, start 2026-12-01T00:00:00Z.
    case month
}

/// Counts per UTC day or month, oldest first, as
/// `count(groupedBy:per:on:)` returns them (ADR 0076 §2). Rails analogue:
/// the ordered hash `group("DATE(created_at)").order(...).count` returns.
///
/// A random-access collection of ``Bucket``s, ascending by `start`, with no
/// two buckets sharing a start. A bucket no document fell in is absent until
/// ``filled(from:through:)`` adds it with a count of 0. For chart data keyed
/// by string:
///
/// ```swift
/// let chart = Dictionary(uniqueKeysWithValues: byDay.map { ($0.key, $0.count) })
/// ```
public struct DateBucketCounts: Sendable, Hashable, RandomAccessCollection {
    /// One day's or month's count.
    public struct Bucket: Sendable, Hashable {
        /// The bucket's first instant, in UTC: midnight for `.day`, midnight
        /// on the first of the month for `.month`.
        public let start: Date
        /// `start` as a zero-padded UTC string: `"2026-12-15"` (`.day`) or
        /// `"2026-12"` (`.month`) — Prose's SQLite key, so lexical order is
        /// chronological.
        public let key: String
        /// How many matching documents fell in the bucket.
        public let count: Int
    }

    /// The unit every bucket spans; kept on an empty value so
    /// ``filled(from:through:)`` knows what to fill.
    public let unit: DateBucketUnit

    private let buckets: [Bucket]

    /// Buckets for already-ordered `(start, count)` pairs, each `start` a
    /// bucket start of `unit` (the server's `$dateTrunc` output); each
    /// `key` is derived from its `start`.
    init(unit: DateBucketUnit, counts: [(start: Date, count: Int)]) {
        self.init(
            unit: unit,
            buckets: counts.map {
                Bucket(start: $0.start, key: Self.key(for: $0.start, unit), count: $0.count)
            })
    }

    private init(unit: DateBucketUnit, buckets: [Bucket]) {
        self.unit = unit
        self.buckets = buckets
    }

    /// The position of the oldest bucket.
    public var startIndex: Int { buckets.startIndex }

    /// One past the position of the newest bucket.
    public var endIndex: Int { buckets.endIndex }

    /// The bucket at `position`.
    public subscript(position: Int) -> Bucket { buckets[position] }

    /// Every bucket from the one containing `from` to the one containing
    /// `through`, with a count of 0 for those no document fell in (ADR 0076
    /// §3). Buckets already present keep their counts, including any outside
    /// the range; the result stays ascending by `start`. `from > through`
    /// returns the value unchanged. Boundaries are UTC midnights or UTC
    /// first-of-month, exactly those the server truncated to.
    ///
    /// ```swift
    /// let byDay = try await PostView.where(\.createdAt >= since)
    ///     .count(groupedBy: \.createdAt, per: .day, on: db)
    ///     .filled(from: since, through: now)
    /// ```
    ///
    /// For an "all time" range, fill from the first bucket
    /// (`from: counts.first?.start ?? now`), not from 1970. Rails has no
    /// analogue: `group(...).count` never fills (Prose's charts drew the gaps
    /// as if consecutive).
    public func filled(from: Date, through: Date) -> DateBucketCounts {
        guard from <= through else { return self }
        var byStart = Dictionary(buckets.map { ($0.start, $0) }, uniquingKeysWith: { first, _ in first })
        var cursor = Self.start(of: from, unit)
        let last = Self.start(of: through, unit)
        while cursor <= last {
            if byStart[cursor] == nil {
                byStart[cursor] = Bucket(start: cursor, key: Self.key(for: cursor, unit), count: 0)
            }
            cursor = Self.step(cursor, unit)
        }
        return DateBucketCounts(unit: unit, buckets: byStart.values.sorted { $0.start < $1.start })
    }

    // MARK: UTC calendar

    /// The one calendar every bucket boundary and key comes from: Gregorian,
    /// fixed to UTC — never the machine's zone.
    private static let utc: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        // UTC always exists; offset 0 is a valid zone on every platform.
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }()

    /// The first instant of the `unit` bucket containing `date`: its UTC
    /// midnight, or UTC midnight on the first of its month.
    static func start(of date: Date, _ unit: DateBucketUnit) -> Date {
        var components = utc.dateComponents([.year, .month, .day], from: date)
        if unit == .month { components.day = 1 }
        // A year, month and day the calendar just produced always form a date.
        return utc.date(from: components)!
    }

    /// `start` as `yyyy-MM-dd` (`.day`) or `yyyy-MM` (`.month`) in UTC,
    /// zero-padded.
    static func key(for start: Date, _ unit: DateBucketUnit) -> String {
        let components = utc.dateComponents([.year, .month, .day], from: start)
        let month = pad(components.month ?? 0, to: 2)
        let yearMonth = pad(components.year ?? 0, to: 4) + "-" + month
        switch unit {
        case .day: return yearMonth + "-" + pad(components.day ?? 0, to: 2)
        case .month: return yearMonth
        }
    }

    /// The unit's name in the `$dateTrunc` stage.
    static func pipelineUnit(_ unit: DateBucketUnit) -> String {
        switch unit {
        case .day: "day"
        case .month: "month"
        }
    }

    /// The start of the bucket after the one starting at `start`.
    private static func step(_ start: Date, _ unit: DateBucketUnit) -> Date {
        let component: Calendar.Component = unit == .day ? .day : .month
        // Adding one day or month to a valid Gregorian date always succeeds.
        return utc.date(byAdding: component, value: 1, to: start)!
    }

    private static func pad(_ value: Int, to width: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: Swift.max(0, width - digits.count)) + digits
    }
}
