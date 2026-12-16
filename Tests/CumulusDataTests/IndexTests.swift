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
    var subtitle: String?
    var bodyPlain: String

    static var indexes: [Index<Article>] {
        [Index(\.slug, unique: true), Index(\.status, \.publishedAt)]
    }
}

// ADR 0016's literal: ascending and text indexes in one array.
@Model("index_searchable")
private struct Searchable {
    var id: ObjectID
    var slug: String
    var status: String
    var publishedAt: Date?
    var subtitle: String?
    var bodyPlain: String

    static var indexes: [Index<Searchable>] {
        [
            Index(\.slug, unique: true), Index(\.status, \.publishedAt),
            .text(\.slug, \.subtitle, \.bodyPlain, weights: [\.slug: 10, \.subtitle: 5]),
        ]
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

    @Test("caseInsensitive keeps Mongo's default name and shows in the definition (ADR 0056)")
    func caseInsensitiveOption() {
        let index = Index<Article>(\.slug, unique: true, caseInsensitive: true)
        #expect(index.caseInsensitive)
        #expect(index.name == "slug_1")
        #expect(index.specification.caseInsensitive)
        #expect(index.description == "{ slug: 1 } unique case-insensitive")
        #expect(!Index<Article>(\.slug).caseInsensitive)
        #expect(
            Index<Article>(\.slug, unique: true, caseInsensitive: true)
                != Index<Article>(\.slug, unique: true))
    }

    @Test("a TTL declaration keeps Mongo's default name and shows its expiry (ADR 0070 decision 6)")
    func expiringOption() {
        let ttl = Index<Article>.expiring(\.publishedAt, afterSeconds: 0)
        #expect(ttl.name == "publishedAt_1")
        #expect(ttl.specification.expireAfterSeconds == 0)
        #expect(ttl.description == "{ publishedAt: 1 } expires after 0s")
        #expect(
            Index<Article>.expiring(\.publishedAt, afterSeconds: 3600).description
                == "{ publishedAt: 1 } expires after 3600s")
        #expect(ttl != Index<Article>(\.publishedAt))
        #expect(Index<Article>(\.publishedAt).specification.expireAfterSeconds == nil)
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
        // A refused rebuild (#258): the proof name, and what --check cannot see.
        #expect(DatabasePrepareCommand.forceHelp.contains("cumulus_prepare_"))
        #expect(DatabasePrepareCommand.forceHelp.contains("--check cannot"))
    }

    // MARK: Text indexes (#108, ADR 0016 §1)

    @Test("a text declaration derives Mongo's default name")
    func textDeclarationDerivesMongoName() {
        let index = Index<Article>.text(\.slug, \.subtitle, \.bodyPlain)
        #expect(index.name == "slug_text_subtitle_text_bodyPlain_text")
        #expect(index.fields.map(\.string) == ["slug", "subtitle", "bodyPlain"])
        #expect(Index<Article>.text(\.slug).name == "slug_text")
    }

    @Test("a text specification carries the server's keys and every field's weight")
    func textSpecificationCarriesTheServerKeysAndWeights() {
        let index = Index<Article>.text(\.slug, \.bodyPlain, weights: [\.slug: 10])
        let specification = index.specification
        #expect(specification.collection == "index_articles")
        #expect(specification.name == "slug_text_bodyPlain_text")
        #expect(specification.keys == TextIndexSettings.keys)
        #expect(specification.unique == false)
        #expect(specification.sparse == false)
        #expect(
            specification.text
                == TextIndexSettings(
                    fields: ["slug", "bodyPlain"], weights: ["slug": 10, "bodyPlain": 1],
                    defaultLanguage: "english", languageOverride: "language"))
        // Unweighted fields are absent from the kind, present in the spec.
        #expect(index.kind == .text(weights: ["slug": 10]))
        #expect(index.unique == false)
        #expect(index.sparse == false)
        #expect(Index<Article>(\.slug).kind == .ascending)
        #expect(Index<Article>(\.slug).specification.text == nil)
    }

    @Test("a text description lists the weights sorted by path")
    func textDescription() {
        #expect(
            Index<Article>.text(\.slug, \.bodyPlain, weights: [\.slug: 10]).description
                == "text { bodyPlain: 1, slug: 10 } in english")
    }

    @Test("a text index is not an ascending one")
    func textAndAscendingAreNotEqual() {
        #expect(Index<Article>.text(\.slug) != Index<Article>(\.slug))
        #expect(Index<Article>.text(\.slug, \.bodyPlain) == Index<Article>.text(\.slug, \.bodyPlain))
        #expect(
            Index<Article>.text(\.slug, \.bodyPlain, weights: [\.slug: 2])
                != Index<Article>.text(\.slug, \.bodyPlain, weights: [\.slug: 3]))
    }

    @Test("ADR 0016's mixed literal infers")
    func mixedLiteralInfers() {
        #expect(
            Searchable.indexes.map(\.name) == [
                "slug_1", "status_1_publishedAt_1", "slug_text_subtitle_text_bodyPlain_text",
            ])
    }

    // An empty key list and a repeated path are `preconditionFailure`s
    // naming the model (documented on `Index.init`), as are a text index's
    // four declaration errors — no field, a field twice, a weight on a field
    // it does not index, a weight below 1 (documented on `Index.text`).
    // These declaration errors are documented there and not pinned here; an
    // exit test (`#expect(processExitsWith:)`) could pin them, as
    // `ConditionTrapTests` does for the unresolvable KeyPath.
}
