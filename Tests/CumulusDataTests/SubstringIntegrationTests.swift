import CumulusTesting
import Foundation
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// `Condition.contains(_:_:caseSensitive:)` on string fields against a real
// server (#364, ADR 0059): substring, case folding, literal metacharacters,
// and `nil`/missing optionals. The suite is the only writer of
// `substring_probe` and drops it at the start and the end of every case.

@Model("substring_probe")
private struct Titled: Equatable {
    var id: ObjectID
    var title: String
    var handle: String?
}

private func withTitles(_ titles: [(String, String?)], _ body: (Database) async throws -> Void) async throws {
    try await withApp { app in
        let db = try await app.cumulus.database.connect(to: TestDatabase.url)
        func drop() async { try? await db.mongo[Titled.collection].drop() }
        await drop()
        do {
            for (title, handle) in titles {
                try await Titled(id: ObjectID(), title: title, handle: handle).insert(on: db)
            }
            try await body(db)
        } catch {
            await drop()
            throw error
        }
        await drop()
    }
}

@Suite(
    "substring condition integration", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
)
struct SubstringIntegrationTests {
    @Test("contains matches a substring anywhere, case-sensitively unless told otherwise")
    func matchesSubstrings() async throws {
        try await withTitles([("Newsletter #3", nil), ("The weekly news", nil), ("Digest", nil)]) {
            db async throws in
            func titles(_ condition: Condition<Titled>) async throws -> [String] {
                try await Titled.where(condition).sort(\.title).all(on: db).map(\.title)
            }
            #expect(try await titles(.contains(\.title, "news")) == ["The weekly news"])
            #expect(
                try await titles(.contains(\.title, "news", caseSensitive: false)) == [
                    "Newsletter #3", "The weekly news",
                ])
            #expect(try await titles(.contains(\.title, "#3")) == ["Newsletter #3"])
            #expect(
                try await titles(.contains(\.title, "")) == ["Digest", "Newsletter #3", "The weekly news"])
            #expect(try await titles(.contains(\.title, "zzz")).isEmpty)
        }
    }

    @Test("metacharacters in the substring are literal")
    func metacharactersAreLiteral() async throws {
        let titles = [
            "50% off", "a.b", "axb", "(draft)", "c:\\path", "[x] done", "a+b", "x|y", "^start$", "a\0b",
            "x\u{301}", "*\u{FE0F}\u{20E3}", "#\u{FE0F}\u{20E3}",
        ]
        try await withTitles(titles.map { ($0, nil) }) { db async throws in
            func titles(_ substring: String) async throws -> [String] {
                try await Titled.where(.contains(\.title, substring)).all(on: db).map(\.title)
            }
            #expect(try await titles("%") == ["50% off"])
            #expect(try await titles("a.b") == ["a.b"])
            #expect(try await titles("(draft)") == ["(draft)"])
            #expect(try await titles("c:\\path") == ["c:\\path"])
            #expect(try await titles("[x]") == ["[x] done"])
            #expect(try await titles("a+b") == ["a+b"])
            #expect(try await titles("x|y") == ["x|y"])
            #expect(try await titles("^start$") == ["^start$"])
            #expect(try await titles(".*").isEmpty)
            // A NUL byte is sent as `\x00` (the server refuses it raw) and
            // still matches one.
            #expect(try await titles("a\0b") == ["a\0b"])
            // A metacharacter with a mark attached is still escaped.
            #expect(try await titles(".\u{301}").isEmpty)
            #expect(try await titles("*\u{FE0F}\u{20E3}") == ["*\u{FE0F}\u{20E3}"])
        }
    }

    @Test("case folding covers ASCII and accented letters")
    func foldsAccents() async throws {
        try await withTitles([("ÉCOLE", nil), ("Straße", nil)]) { db async throws in
            let found = try await Titled.where(.contains(\.title, "école", caseSensitive: false)).all(on: db)
            #expect(found.map(\.title) == ["ÉCOLE"])
            #expect(
                try await Titled.where(.contains(\.title, "STRA", caseSensitive: false)).count(on: db) == 1)
        }
    }

    @Test("an optional field that is nil or missing never matches")
    func optionalNilNeverMatches() async throws {
        try await withTitles([("a", "nick"), ("b", nil)]) { db async throws in
            try await db.mongo[Titled.collection].insert(["_id": ObjectID(), "title": "c"])
            #expect(try await Titled.where(.contains(\.handle, "ic")).all(on: db).map(\.title) == ["a"])
            #expect(try await Titled.where(.contains(\.handle, "")).all(on: db).map(\.title) == ["a"])
        }
    }
}
