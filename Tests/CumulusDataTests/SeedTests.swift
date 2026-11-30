import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// The seeds surface that needs no server (#127, ADR 0025): the error
// descriptions `App db seed` prints, the report's lines, and the
// registration property. `SeedIntegrationTests` runs them against MongoDB.

@Model("seed_description_probe")
private struct Article {
    var id: ObjectID
    var slug: String
}

private struct BrokenSeed: Error, CustomStringConvertible {
    var description: String { "BrokenSeed: the fixture file is missing" }
}

@Suite("Seeds")
struct SeedTests {
    @Test("SeedRefused.production names the flag that overrides it")
    func productionDescription() {
        let text = SeedRefused.production.description
        #expect(
            text
                == "refusing to seed: the environment is production and seeds are development data "
                + "(pass --allow-production to seed anyway)")
    }

    @Test("SeedRefused.failed names the underlying error and that its writes stay")
    func failedDescription() {
        let text = SeedRefused.failed(BrokenSeed()).description
        #expect(
            text
                == "the seeds function threw: BrokenSeed: the fixture file is missing "
                + "(documents written before the error stay written; re-running continues from there)")
    }

    @Test("SeedMismatch names the model and the filter, and says the document is written")
    func mismatchDescription() throws {
        let id = try #require(ObjectID("65a1b2c3d4e5f60718293a4b"))
        let error = SeedMismatch(query: Article.where(\.slug == "hello"), id: id)
        #expect(error.filter == #"["slug": "hello"]"#)
        #expect(error.id == id)
        #expect(
            error.description
                == #"firstOrInsert inserted Article _id 65a1b2c3d4e5f60718293a4b, which does not match "#
                + #"["slug": "hello"]; the document is written, and every re-run will insert another. "#
                + "Make the closure build a document the query matches.")
    }

    @Test("a report's lines: unregistered, no models, and one entry per collection")
    func reportLines() {
        #expect(SeedReport.notRegistered.lines == ["no seeds registered in app.cumulus.seeds"])
        #expect(SeedReport.seeded([]).lines == ["seeded: no models registered in app.cumulus.models"])
        #expect(
            SeedReport.seeded([.init(collection: "posts", count: 14), .init(collection: "tags", count: 0)])
                .lines == ["seeded: posts 14, tags 0"])
    }

    @Test("app.cumulus.seeds defaults to nil and keeps what configure assigns")
    func registration() async throws {
        try await withApp { app in
            #expect(app.cumulus.seeds == nil)
            app.cumulus.seeds = { _, _ in }
            #expect(app.cumulus.seeds != nil)
            app.cumulus.seeds = nil
            #expect(app.cumulus.seeds == nil)
        }
    }
}
