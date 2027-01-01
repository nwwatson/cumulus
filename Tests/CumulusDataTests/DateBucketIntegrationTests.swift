import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// Counts per UTC day or month and distinct counts against a real server
// (#480, ADR 0076): `count(groupedBy:per:on:)` on `Date` and `Date?` fields,
// `countDistinct(_:on:)` and `countDistinct(_:groupedBy:on:)`, over a
// hand-computed fixture. The suite is the only writer of `date_bucket_probe`
// and drops it at the start and the end of every case.

@Model("date_bucket_probe")
private struct View {
    var id: ObjectID
    var postID: ObjectID
    var ipHash: String?
    var createdAt: Date
    var confirmedAt: Date?

    // Never prepared: `text(_:)` only needs a text index declared, and the
    // blank-search case sends no command.
    static var indexes: [Index<View>] { [.text(\.ipHash)] }
}

/// An instant from an ISO 8601 UTC string, e.g. `"2026-12-01T00:01:00Z"`.
private func utc(_ iso: String) -> Date {
    guard let date = ISO8601DateFormatter().date(from: iso) else {
        preconditionFailure("not an ISO 8601 instant: \(iso)")
    }
    return date
}

private let (p1, p2, p3) = (ObjectID(), ObjectID(), ObjectID())

/// The fixture, newest first so ascending output is not insertion order.
/// Row 6 is a raw document: `ipHash` and `createdAt` absent, `confirmedAt`
/// an explicit `null`.
private func insertFixture(on db: Database) async throws {
    let views = [
        View(
            id: ObjectID(), postID: p3, ipHash: nil, createdAt: utc("2026-12-02T08:00:00Z"), confirmedAt: nil),
        View(
            id: ObjectID(), postID: p2, ipHash: "a", createdAt: utc("2026-12-02T00:00:00Z"),
            confirmedAt: utc("2026-12-02T00:00:00Z")),
        View(
            id: ObjectID(), postID: p1, ipHash: "b", createdAt: utc("2026-12-01T12:00:00Z"),
            confirmedAt: utc("2026-12-01T12:00:00Z")),
        View(
            id: ObjectID(), postID: p1, ipHash: "a", createdAt: utc("2026-12-01T00:01:00Z"),
            confirmedAt: utc("2026-12-01T00:01:00Z")),
        View(
            id: ObjectID(), postID: p1, ipHash: "a", createdAt: utc("2026-11-30T23:59:00Z"),
            confirmedAt: utc("2026-11-30T23:59:00Z")),
    ]
    try await View.insert(views, on: db)
    _ = try await db.mongo[View.collection].insert([
        "_id": ObjectID(), "postID": p2, "confirmedAt": Null(),
    ])
}

private func pairs(_ value: DateBucketCounts) -> [String] {
    value.map { "\($0.key)=\($0.count)" }
}

private func withViews(_ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[View.collection].drop() }
        await drop()
        do {
            try await insertFixture(on: db)
            try await body(db)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

@Suite(
    "date bucket integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct DateBucketIntegrationTests {
    @Test("23:59 and 00:01 UTC land on two days, oldest first; a missing date is in no bucket")
    func dayBoundary() async throws {
        try await withViews { db async throws in
            let byDay = try await View.where().count(groupedBy: \.createdAt, per: .day, on: db)
            #expect(byDay.unit == .day)
            #expect(pairs(byDay) == ["2026-11-30=1", "2026-12-01=2", "2026-12-02=2"])
            #expect(
                byDay.map(\.start) == [
                    utc("2026-11-30T00:00:00Z"), utc("2026-12-01T00:00:00Z"), utc("2026-12-02T00:00:00Z"),
                ])
        }
    }

    @Test("a month boundary lands on two months, each starting on the first")
    func monthBoundary() async throws {
        try await withViews { db async throws in
            let byMonth = try await View.where().count(groupedBy: \.createdAt, per: .month, on: db)
            #expect(byMonth.unit == .month)
            #expect(pairs(byMonth) == ["2026-11=1", "2026-12=4"])
            #expect(byMonth.map(\.start) == [utc("2026-11-01T00:00:00Z"), utc("2026-12-01T00:00:00Z")])
        }
    }

    @Test("the where filter is honoured")
    func filterIsHonoured() async throws {
        try await withViews { db async throws in
            let byDay = try await View.where(\.createdAt >= utc("2026-12-01T00:00:00Z"))
                .count(groupedBy: \.createdAt, per: .day, on: db)
            #expect(pairs(byDay) == ["2026-12-01=2", "2026-12-02=2"])
        }
    }

    @Test("an empty match returns an empty result of the requested unit")
    func emptyMatch() async throws {
        try await withViews { db async throws in
            let none = try await View.where(\.postID == ObjectID())
                .count(groupedBy: \.createdAt, per: .month, on: db)
            #expect(none.isEmpty)
            #expect(none.unit == .month)
        }
    }

    @Test("on a Date? field, nil and null are in no bucket")
    func optionalDate() async throws {
        try await withViews { db async throws in
            let byMonth = try await View.where().count(groupedBy: \.confirmedAt, per: .month, on: db)
            #expect(pairs(byMonth) == ["2026-11=1", "2026-12=3"])
        }
    }

    @Test("the terminal's result fills to the requested range")
    func terminalThenFill() async throws {
        try await withViews { db async throws in
            let filled = try await View.where().count(groupedBy: \.createdAt, per: .day, on: db)
                .filled(from: utc("2026-11-29T00:00:00Z"), through: utc("2026-12-03T00:00:00Z"))
            #expect(
                pairs(filled) == [
                    "2026-11-29=0", "2026-11-30=1", "2026-12-01=2", "2026-12-02=2", "2026-12-03=0",
                ])
        }
    }

    @Test("countDistinct counts each value once; nil, null and missing are not values")
    func distinct() async throws {
        try await withViews { db async throws in
            #expect(try await View.where().countDistinct(\.ipHash, on: db) == 2)
            #expect(try await View.where(\.postID == p2).countDistinct(\.ipHash, on: db) == 1)
            #expect(try await View.where(\.postID == p3).countDistinct(\.ipHash, on: db) == 0)
            #expect(try await View.where(\.postID == ObjectID()).countDistinct(\.ipHash, on: db) == 0)
        }
    }

    @Test("grouped countDistinct: duplicates in a group count once, a value in two groups counts in each")
    func distinctGrouped() async throws {
        try await withViews { db async throws in
            #expect(
                try await View.where().countDistinct(\.ipHash, groupedBy: \.postID, on: db) == [p1: 2, p2: 1])
            #expect(
                try await View.where(\.postID == ObjectID())
                    .countDistinct(\.ipHash, groupedBy: \.postID, on: db) == [:])
            #expect(
                try await View.where(\.createdAt >= utc("2026-12-01T00:00:00Z"))
                    .countDistinct(\.ipHash, groupedBy: \.postID, on: db) == [p1: 2, p2: 1])
            #expect(
                try await View.where(\.createdAt >= utc("2026-12-01T06:00:00Z"))
                    .countDistinct(\.ipHash, groupedBy: \.postID, on: db) == [p1: 1, p2: 1])
        }
    }

    @Test("grouped countDistinct: a missing group key is a nil key, or throws under a non-optional key")
    func distinctGroupedWithoutAGroupKey() async throws {
        try await withViews { db async throws in
            // Neither `postID` nor `confirmedAt`, but a value to count.
            _ = try await db.mongo[View.collection].insert(["_id": ObjectID(), "ipHash": "c"])
            let query = View.where(\.ipHash == "c")
            #expect(try await query.countDistinct(\.ipHash, groupedBy: \.confirmedAt, on: db) == [nil: 1])
            await #expect(throws: (any Error).self) {
                try await query.countDistinct(\.ipHash, groupedBy: \.postID, on: db)
            }
        }
    }

    @Test("grouped countDistinct: a missing group key and an explicit null are one nil key")
    func distinctGroupedMissingAndNullKey() async throws {
        try await withViews { db async throws in
            // Cumulus leaves a nil field out; the null is another writer's.
            _ = try await db.mongo[View.collection].insert(["_id": ObjectID(), "ipHash": "c"])
            _ = try await db.mongo[View.collection].insert(
                ["_id": ObjectID(), "ipHash": "c", "confirmedAt": Null()])
            let query = View.where(\.ipHash == "c")
            #expect(try await query.countDistinct(\.ipHash, groupedBy: \.confirmedAt, on: db) == [nil: 1])
        }
    }

    @Test("a blank text search sends nothing")
    func blankSearchIssuesNoCommand() async throws {
        try await withApp { app in
            let db = try await app.cumulus.database.connect(to: TestDatabase.url)
            await db.close()
            // Positive control: the handle demonstrably fails when touched.
            await #expect(throws: (any Error).self) {
                try await View.where().count(groupedBy: \.createdAt, per: .day, on: db)
            }

            let query = View.where().text("")
            let buckets = try await query.count(groupedBy: \.createdAt, per: .day, on: db)
            #expect(buckets.isEmpty)
            #expect(buckets.unit == .day)
            #expect(try await query.count(groupedBy: \.confirmedAt, per: .month, on: db).isEmpty)
            #expect(try await query.countDistinct(\.ipHash, on: db) == 0)
            #expect(try await query.countDistinct(\.ipHash, groupedBy: \.postID, on: db) == [:])
        }
    }
}
