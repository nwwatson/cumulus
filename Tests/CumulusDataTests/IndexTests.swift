import Foundation
import Testing

@testable import CumulusData

// `Model.indexes` and `Index<M>` (#106, ADR 0013 §8): what a declaration
// resolves to, without a server. Its own model; nothing here touches Mongo.
@Embedded private struct SEO: Equatable {
    var title = ""
}

@Model("index_articles")
private struct Article: Equatable {
    var id: ObjectID
    var slug: String
    var status: String
    var publishedAt: Date?
    var categoryID: ObjectID?
    var seo: SEO = SEO()

    static var indexes: [Index<Article>] {
        [Index(\.slug, unique: true), Index(\.status, \.publishedAt)]
    }
}

@Model("index_plain")
private struct Plain: Equatable {
    var id: ObjectID
    var title: String
}

@Suite("Index declarations")
struct IndexTests {
    @Test("derives Mongo's default names")
    func derivesMongoDefaultNames() {
        #expect(Index<Article>(\.slug).name == "slug_1")
        #expect(Index<Article>(\.status, \.publishedAt).name == "status_1_publishedAt_1")
        #expect(Index<Article>(\.seo.title).name == "seo.title_1")
        // `\.id` resolves to `_id`, so the derived name is `_id_1` — not the
        // server's own `_id_`, which the planner never touches.
        #expect(Index<Article>(\.id).name == "_id_1")
    }

    @Test("preserves key order")
    func preservesKeyOrder() {
        let index = Index<Article>(\.publishedAt, \.status)
        #expect(index.fields.map(\.string) == ["publishedAt", "status"])
        #expect(index.name != Index<Article>(\.status, \.publishedAt).name)
        #expect(index.specification.keys.map(\.path) == ["publishedAt", "status"])
        #expect(index.specification.keys.allSatisfy { $0.order == 1 })
    }

    @Test("encodes its options")
    func encodesOptions() {
        let plain = Index<Article>(\.slug)
        #expect(plain.unique == false)
        #expect(plain.sparse == false)
        #expect(plain.specification.unique == false)
        #expect(plain.specification.sparse == false)
        #expect(plain.specification.collection == "index_articles")

        let both = Index<Article>(\.slug, unique: true, sparse: true)
        #expect(both.specification.unique)
        #expect(both.specification.sparse)
        #expect(both.description == "{ slug: 1 } unique sparse")
        #expect(Index<Article>(\.status, \.publishedAt).description == "{ status: 1, publishedAt: 1 }")
    }

    @Test("a declaration infers its model from the array literal")
    func inferredDeclaration() {
        #expect(Article.indexes.map(\.name) == ["slug_1", "status_1_publishedAt_1"])
        #expect(Article.indexes[0].unique)
    }

    @Test("a model without a declaration has no indexes")
    func defaultsToNoIndexes() {
        #expect(Plain.indexes.isEmpty)
    }

    @Test("a declaration is stable across evaluations")
    func isStableAcrossEvaluations() {
        #expect(Article.indexes == Article.indexes)
        #expect(Index<Article>(\.slug) != Index<Article>(\.slug, unique: true))
    }

    @Test("--prune's help names the drain rule")
    func pruneHelpNamesTheDrainRule() {
        #expect(DatabasePrepareCommand.pruneHelp.contains("fully drained"))
        #expect(DatabasePrepareCommand.forceHelp.contains("Data-affecting"))
    }

    // An empty key list and a repeated path are `preconditionFailure`s
    // naming the model (documented on `Index.init`). Swift Testing has no
    // death tests, so they are not pinned here — the stance
    // `DatabaseTests`' closing comment takes for `req.db`.
}
