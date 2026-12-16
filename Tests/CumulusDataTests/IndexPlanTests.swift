import Testing

@testable import CumulusData

// The pure half of `cumulus db prepare` (#106): the diff between declared
// and live indexes, and the report's lines and exit status. Values are built
// by hand; no server, no model.

private func key(_ path: String, _ order: Int32 = 1) -> IndexKey {
    IndexKey(path: path, order: order)
}

private func declared(
    _ name: String, _ keys: [IndexKey], unique: Bool = false, sparse: Bool = false,
    caseInsensitive: Bool = false, collection: String = "posts", text: TextIndexSettings? = nil,
    expireAfterSeconds: Int? = nil
) -> IndexSpecification {
    IndexSpecification(
        collection: collection, name: name, keys: keys, unique: unique, sparse: sparse,
        caseInsensitive: caseInsensitive, text: text, expireAfterSeconds: expireAfterSeconds)
}

private func live(
    _ name: String, _ keys: [IndexKey], unique: Bool = false, sparse: Bool = false,
    caseInsensitive: Bool = false, collection: String = "posts", options: [String] = [],
    text: TextIndexSettings? = nil, expireAfterSeconds: Int? = nil
) -> LiveIndex {
    LiveIndex(
        collection: collection, name: name, keys: keys, unique: unique, sparse: sparse,
        caseInsensitive: caseInsensitive, options: options, text: text, expireAfterSeconds: expireAfterSeconds
    )
}

private let idIndex = live("_id_", [key("_id")])
private let slugUnique = declared("slug_1", [key("slug")], unique: true)

// Text indexes (#108, ADR 0016 §2).
private let textSettings = TextIndexSettings(
    fields: ["title", "body"], weights: ["title": 10, "body": 1], defaultLanguage: "english",
    languageOverride: "language")
private let titleBodyText = declared("title_text_body_text", TextIndexSettings.keys, text: textSettings)

/// A live text index as the server lists it: `fields` alphabetical.
private func liveText(
    name: String = "title_text_body_text", weights: [String: Int] = ["title": 10, "body": 1],
    language: String = "english", override: String = "language", options: [String] = []
) -> LiveIndex {
    live(
        name, TextIndexSettings.keys, options: options,
        text: TextIndexSettings(
            fields: weights.keys.sorted(), weights: weights, defaultLanguage: language,
            languageOverride: override))
}

/// A live compound text index on `body`: `{ a: 1, _fts: "text", _ftsx: 1 }`
/// (prefix) or `{ _fts: "text", _ftsx: 1, a: 1 }` (suffix), as listed.
private func liveCompoundText(name: String, keys: [IndexKey]) -> LiveIndex {
    live(
        name, keys,
        text: TextIndexSettings(
            fields: ["body"], weights: ["body": 1], defaultLanguage: "english", languageOverride: "language"))
}

private let prefixCompoundText = liveCompoundText(
    name: "a_1_body_text", keys: [key("a")] + TextIndexSettings.keys)
private let suffixCompoundText = liveCompoundText(
    name: "body_text_a_1", keys: TextIndexSettings.keys + [key("a")])

@Suite("Index plan")
struct IndexPlanTests {
    @Test("creates what is missing")
    func createsWhatIsMissing() {
        let plan = IndexPlan.diff(declared: [slugUnique], live: [idIndex], prune: false, force: false)
        #expect(plan.creates == [slugUnique])
        #expect(plan.conflicts.isEmpty)
        #expect(plan.undeclared.isEmpty)
        #expect(plan.drops.isEmpty)
        #expect(!plan.isEmpty)
    }

    @Test("nothing to do when the live index matches")
    func nothingToDoWhenLiveMatches() {
        let plan = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, live("slug_1", [key("slug")], unique: true)],
            prune: false, force: false)
        #expect(plan.isEmpty)
        #expect(plan.undeclared.isEmpty)
    }

    @Test("an absent or false flag reads the same")
    func absentFlagsReadAsFalse() {
        // A server that persisted `sparse: false` lists it; `LiveIndex`
        // carries it as `false`, which a default declaration matches.
        let plan = IndexPlan.diff(
            declared: [declared("authorID_1", [key("authorID")])],
            live: [idIndex, live("authorID_1", [key("authorID")], sparse: false)],
            prune: false, force: false)
        #expect(plan.isEmpty)
    }

    @Test("a flipped unique is a conflict; --force drops and recreates")
    func conflictOnFlippedUnique() {
        let liveSlug = live("slug_1", [key("slug")])
        let plan = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, liveSlug], prune: false, force: false)
        #expect(plan.conflicts == [IndexPlan.Conflict(declared: slugUnique, live: liveSlug)])
        #expect(plan.creates.isEmpty)
        #expect(plan.drops.isEmpty)
        #expect(plan.undeclared.isEmpty)
        #expect(!plan.isEmpty)

        let forced = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, liveSlug], prune: false, force: true)
        #expect(forced.conflicts.isEmpty)
        #expect(forced.drops == [liveSlug])
        #expect(forced.creates == [slugUnique])
    }

    @Test("case-insensitivity must match: a plain live index is a conflict, a matching one is not (ADR 0056)")
    func caseInsensitivityMustMatch() {
        let ciName = declared("name_1", [key("name")], unique: true, caseInsensitive: true)
        let plainLive = live("name_1", [key("name")], unique: true)
        let ciLive = live("name_1", [key("name")], unique: true, caseInsensitive: true)
        #expect(
            IndexPlan.diff(declared: [ciName], live: [idIndex, plainLive], prune: false, force: false)
                .conflicts
                == [IndexPlan.Conflict(declared: ciName, live: plainLive)])
        #expect(
            IndexPlan.diff(declared: [ciName], live: [idIndex, ciLive], prune: false, force: false).isEmpty)
        let plainDeclared = declared("name_1", [key("name")], unique: true)
        #expect(
            !IndexPlan.diff(declared: [plainDeclared], live: [idIndex, ciLive], prune: false, force: false)
                .conflicts.isEmpty)
        #expect(ciLive.definition == "{ name: 1 } unique case-insensitive")
    }

    @Test("the same keys under another name is a conflict")
    func conflictOnSameKeysOtherName() {
        let bySlug = live("by_slug", [key("slug")], unique: true)
        let plan = IndexPlan.diff(declared: [slugUnique], live: [idIndex, bySlug], prune: true, force: false)
        #expect(plan.conflicts == [IndexPlan.Conflict(declared: slugUnique, live: bySlug)])
        #expect(plan.creates.isEmpty)
        // Part of a conflict, so not also undeclared (and not pruned).
        #expect(plan.undeclared.isEmpty)
        #expect(plan.drops.isEmpty)
    }

    @Test("a compound index in another key order is a conflict")
    func conflictOnReorderedCompound() {
        let compound = declared("status_1_publishedAt_1", [key("status"), key("publishedAt")])
        let reordered = live("status_1_publishedAt_1", [key("publishedAt"), key("status")])
        let plan = IndexPlan.diff(
            declared: [compound], live: [idIndex, reordered], prune: false, force: false)
        #expect(plan.conflicts == [IndexPlan.Conflict(declared: compound, live: reordered)])
    }

    @Test("an option the declaration cannot express is a conflict")
    func anOptionTheDeclarationCannotExpressIsAConflict() {
        let partial = live("slug_1", [key("slug")], unique: true, options: ["partialFilterExpression"])
        let plan = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, partial], prune: false, force: false)
        #expect(plan.conflicts == [IndexPlan.Conflict(declared: slugUnique, live: partial)])
        #expect(plan.creates.isEmpty)
        #expect(!plan.isEmpty)

        let forced = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, partial], prune: false, force: true)
        #expect(forced.conflicts.isEmpty)
        #expect(forced.drops == [partial])
        #expect(forced.creates == [slugUnique])

        let createdAt = declared("createdAt_1", [key("createdAt")])
        let ttl = live("createdAt_1", [key("createdAt")], options: ["expireAfterSeconds"])
        let ttlPlan = IndexPlan.diff(declared: [createdAt], live: [idIndex, ttl], prune: false, force: false)
        #expect(ttlPlan.conflicts == [IndexPlan.Conflict(declared: createdAt, live: ttl)])

        // Negative control: the same flags and no option match.
        let plain = live("slug_1", [key("slug")], unique: true, options: [])
        #expect(
            IndexPlan.diff(declared: [slugUnique], live: [idIndex, plain], prune: false, force: false).isEmpty
        )
    }

    @Test("a TTL declaration matches a live TTL index of the same value only (ADR 0070 decision 6)")
    func ttlMatchesByValue() {
        let ttl = declared("expiresAt_1", [key("expiresAt")], expireAfterSeconds: 0)
        let same = live(
            "expiresAt_1", [key("expiresAt")], options: ["expireAfterSeconds"], expireAfterSeconds: 0)
        #expect(IndexPlan.diff(declared: [ttl], live: [idIndex, same], prune: false, force: false).isEmpty)

        let other = live(
            "expiresAt_1", [key("expiresAt")], options: ["expireAfterSeconds"], expireAfterSeconds: 3600)
        #expect(
            IndexPlan.diff(declared: [ttl], live: [idIndex, other], prune: false, force: false).conflicts
                == [IndexPlan.Conflict(declared: ttl, live: other)])

        let plain = live("expiresAt_1", [key("expiresAt")])
        #expect(
            IndexPlan.diff(declared: [ttl], live: [idIndex, plain], prune: false, force: false).conflicts
                == [IndexPlan.Conflict(declared: ttl, live: plain)])

        // A TTL index with another option besides is still a conflict.
        let hidden = live(
            "expiresAt_1", [key("expiresAt")], options: ["expireAfterSeconds", "hidden"],
            expireAfterSeconds: 0)
        #expect(
            IndexPlan.diff(declared: [ttl], live: [idIndex, hidden], prune: false, force: false).conflicts
                == [IndexPlan.Conflict(declared: ttl, live: hidden)])

        #expect(IndexPlan.diff(declared: [ttl], live: [idIndex], prune: false, force: false).creates == [ttl])
        #expect(ttl.definition == "{ expiresAt: 1 } expires after 0s")
        // The live side prints as before: the option's name only.
        #expect(same.definition == "{ expiresAt: 1 } with expireAfterSeconds")
    }

    @Test("a live definition names the options it carries")
    func definitionNamesTheOptions() {
        #expect(
            live("slug_1", [key("slug")], unique: true, options: ["partialFilterExpression"]).definition
                == "{ slug: 1 } unique with partialFilterExpression")
        #expect(
            live("createdAt_1", [key("createdAt")], options: ["expireAfterSeconds", "hidden"]).definition
                == "{ createdAt: 1 } with expireAfterSeconds, hidden")
        #expect(live("slug_1", [key("slug")], unique: true).definition == "{ slug: 1 } unique")
    }

    @Test("a text index matches by weights, not field order")
    func textIndexMatchesByWeightsNotFieldOrder() {
        let listed = liveText()
        #expect(listed.text?.fields == ["body", "title"])
        let plan = IndexPlan.diff(
            declared: [titleBodyText], live: [idIndex, listed], prune: false, force: false)
        #expect(plan.isEmpty)
        #expect(plan.undeclared.isEmpty)
    }

    @Test("a text index with other weights is a conflict; --force drops and recreates")
    func textIndexWithOtherWeightsIsAConflict() {
        let other = liveText(weights: ["title": 1, "body": 1])
        let plan = IndexPlan.diff(
            declared: [titleBodyText], live: [idIndex, other], prune: false, force: false)
        #expect(plan.conflicts == [IndexPlan.Conflict(declared: titleBodyText, live: other)])
        #expect(plan.creates.isEmpty)
        #expect(plan.drops.isEmpty)

        let forced = IndexPlan.diff(
            declared: [titleBodyText], live: [idIndex, other], prune: false, force: true)
        #expect(forced.conflicts.isEmpty)
        #expect(forced.drops == [other])
        #expect(forced.creates == [titleBodyText])
    }

    @Test("a text index with another language or override is a conflict")
    func textIndexWithOtherLanguageIsAConflict() {
        for other in [liveText(language: "spanish"), liveText(override: "lang")] {
            let plan = IndexPlan.diff(
                declared: [titleBodyText], live: [idIndex, other], prune: false, force: false)
            #expect(plan.conflicts == [IndexPlan.Conflict(declared: titleBodyText, live: other)])
            #expect(plan.creates.isEmpty)
        }
    }

    @Test("a live text index under another name is a conflict")
    func liveTextIndexUnderAnotherNameIsAConflict() {
        let bodyText = liveText(name: "body_text", weights: ["body": 1])
        let plan = IndexPlan.diff(
            declared: [titleBodyText], live: [idIndex, bodyText], prune: false, force: false)
        #expect(plan.conflicts == [IndexPlan.Conflict(declared: titleBodyText, live: bodyText)])
        #expect(plan.conflicts.first?.live.name == "body_text")
        #expect(plan.creates.isEmpty)
        // Part of a conflict, so not also undeclared.
        #expect(plan.undeclared.isEmpty)

        let forced = IndexPlan.diff(
            declared: [titleBodyText], live: [idIndex, bodyText], prune: false, force: true)
        #expect(forced.conflicts.isEmpty)
        #expect(forced.drops == [bodyText])
        #expect(forced.creates == [titleBodyText])
    }

    @Test("a live compound text index under another name is a conflict")
    func liveCompoundTextIndexIsAConflict() {
        for compound in [prefixCompoundText, suffixCompoundText] {
            let plan = IndexPlan.diff(
                declared: [titleBodyText], live: [idIndex, compound], prune: false, force: false)
            #expect(plan.conflicts == [IndexPlan.Conflict(declared: titleBodyText, live: compound)])
            #expect(plan.creates.isEmpty)
            #expect(plan.undeclared.isEmpty)

            // --prune does not touch a conflict.
            let pruned = IndexPlan.diff(
                declared: [titleBodyText], live: [idIndex, compound], prune: true, force: false)
            #expect(pruned.conflicts == [IndexPlan.Conflict(declared: titleBodyText, live: compound)])
            #expect(pruned.drops.isEmpty)

            let forced = IndexPlan.diff(
                declared: [titleBodyText], live: [idIndex, compound], prune: false, force: true)
            #expect(forced.conflicts.isEmpty)
            #expect(forced.drops == [compound])
            #expect(forced.creates == [titleBodyText])
        }

        // Negative controls: an ascending declaration never pairs with a
        // text index, and beside no declaration it is undeclared.
        let aAscending = declared("a_1", [key("a")])
        let ascending = IndexPlan.diff(
            declared: [aAscending], live: [idIndex, prefixCompoundText], prune: false, force: false)
        #expect(ascending.creates == [aAscending])
        #expect(ascending.undeclared == [prefixCompoundText])
        #expect(ascending.conflicts.isEmpty)
        let alone = IndexPlan.diff(
            declared: [], live: [idIndex, prefixCompoundText], prune: true, force: false)
        #expect(alone.drops == [prefixCompoundText])
    }

    @Test("an ascending index never matches a text index")
    func anAscendingIndexNeverMatchesATextIndex() {
        let titleAscending = declared("title_1", [key("title")])
        #expect(!liveText(name: "title_1").matches(titleAscending))
        let plan = IndexPlan.diff(
            declared: [titleAscending], live: [idIndex, liveText(name: "title_1")], prune: false, force: false
        )
        #expect(plan.conflicts.count == 1)

        let liveTitle = live("title_1", [key("title")])
        #expect(!liveTitle.matches(titleBodyText))
        let other = IndexPlan.diff(
            declared: [titleBodyText], live: [idIndex, liveTitle], prune: false, force: false)
        #expect(other.creates == [titleBodyText])
        #expect(other.conflicts.isEmpty)
        #expect(other.undeclared == [liveTitle])

        // The text keys without text settings are not a text index.
        #expect(!live("title_text_body_text", TextIndexSettings.keys).matches(titleBodyText))
    }

    @Test("a definition prints the text form")
    func definitionPrintsTheTextForm() {
        #expect(titleBodyText.definition == "text { body: 1, title: 10 } in english")
        #expect(liveText().definition == "text { body: 1, title: 10 } in english")
        #expect(
            liveText(override: "lang").definition
                == "text { body: 1, title: 10 } in english overridden by lang")
        #expect(
            liveText(options: ["partialFilterExpression"]).definition
                == "text { body: 1, title: 10 } in english with partialFilterExpression")
        // A compound text index prints its listed keys first; a wildcard
        // one (keys exactly `TextIndexSettings.keys`) keeps the plain form.
        #expect(prefixCompoundText.definition == "{ a: 1, _fts: text, _ftsx: 1 } text { body: 1 } in english")
        #expect(suffixCompoundText.definition == "{ _fts: text, _ftsx: 1, a: 1 } text { body: 1 } in english")
        #expect(liveText(name: "$**_text", weights: ["$**": 1]).definition == "text { $**: 1 } in english")
    }

    @Test("an undeclared index is reported, and dropped only with --prune")
    func reportsUndeclaredWithoutDropping() {
        let legacy = live("legacy_1", [key("legacy")])
        let plan = IndexPlan.diff(declared: [], live: [idIndex, legacy], prune: false, force: false)
        #expect(plan.undeclared == [legacy])
        #expect(plan.drops.isEmpty)
        #expect(plan.isEmpty)

        let pruned = IndexPlan.diff(declared: [], live: [idIndex, legacy], prune: true, force: false)
        #expect(pruned.drops == [legacy])
        #expect(pruned.undeclared.isEmpty)
        #expect(!pruned.isEmpty)
    }

    @Test("the _id_ index is never undeclared or dropped")
    func neverTouchesTheIDIndex() {
        for (prune, force) in [(false, false), (true, false), (true, true)] {
            let plan = IndexPlan.diff(declared: [], live: [idIndex], prune: prune, force: force)
            #expect(plan.undeclared.isEmpty)
            #expect(plan.drops.isEmpty)
            #expect(plan.isEmpty)
        }
        // A declared `Index(\.id)` is `_id_1` over `_id_`'s keys: a conflict
        // `--force` cannot resolve, because the server never drops `_id_`.
        let byID = declared("_id_1", [key("_id")])
        let forced = IndexPlan.diff(declared: [byID], live: [idIndex], prune: true, force: true)
        #expect(forced.conflicts == [IndexPlan.Conflict(declared: byID, live: idIndex)])
        #expect(forced.drops.isEmpty)
        #expect(forced.creates.isEmpty)
    }

    // MARK: --force replacing an index (#258)

    @Test("--force lists each resolvable conflict as a replacement")
    func forceListsReplacements() {
        let liveSlug = live("slug_1", [key("slug")])
        let plain = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, liveSlug], prune: true, force: false)
        #expect(plain.replacements.isEmpty)

        let forced = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, liveSlug], prune: false, force: true)
        #expect(forced.replacements == [IndexPlan.Conflict(declared: slugUnique, live: liveSlug)])
        // `drops` and `creates` hold what they held before #258.
        #expect(forced.drops == [liveSlug])
        #expect(forced.creates == [slugUnique])

        // A conflict against `_id_` is kept, not a replacement.
        let byID = declared("_id_1", [key("_id")])
        let id = IndexPlan.diff(declared: [byID], live: [idIndex], prune: false, force: true)
        #expect(id.replacements.isEmpty)
        #expect(id.conflicts == [IndexPlan.Conflict(declared: byID, live: idIndex)])

        // Two declarations sharing one live index are two replacements.
        let a = declared("a_1", [key("a")])
        let b = declared("b_1", [key("b")], unique: true, sparse: true)
        let shared = live("b_1", [key("a")])
        let two = IndexPlan.diff(declared: [a, b], live: [idIndex, shared], prune: false, force: true)
        #expect(
            two.replacements == [
                IndexPlan.Conflict(declared: a, live: shared), IndexPlan.Conflict(declared: b, live: shared),
            ])
        #expect(two.drops == [shared])
    }

    @Test("a replacement that takes its live index's name runs after its sibling")
    func byNameReplacementRunsLast() {
        // `b_1` takes the shared live index's name; `a_1` replaces it by
        // keys. If `a_1` is refused, `b_1 { a: 1 }` must go back under its
        // own name, so `b_1` is created last (#258 review, S1).
        let b = declared("b_1", [key("b")])
        let a = declared("a_1", [key("a")], unique: true, sparse: true)
        let shared = live("b_1", [key("a")])
        let named = IndexPlan.diff(declared: [b, a], live: [idIndex, shared], prune: false, force: true)
        #expect(
            named.replacements == [
                IndexPlan.Conflict(declared: a, live: shared), IndexPlan.Conflict(declared: b, live: shared),
            ])
        // `--check` output does not change: declaration order.
        #expect(named.creates == [b, a])
        #expect(named.drops == [shared])

        // An unrelated replacement between them keeps its place; the
        // by-name one moves to directly after its sibling.
        let c = declared("c_1", [key("c")], unique: true)
        let liveC = live("c_1", [key("c")])
        let between = IndexPlan.diff(
            declared: [b, c, a], live: [idIndex, shared, liveC], prune: false, force: true)
        #expect(
            between.replacements == [
                IndexPlan.Conflict(declared: c, live: liveC), IndexPlan.Conflict(declared: a, live: shared),
                IndexPlan.Conflict(declared: b, live: shared),
            ])
        #expect(between.creates == [b, c, a])
    }

    @Test("a replacement's blockers are the other replaced indexes holding its keys")
    func blockersAreTheOtherReplacedIndexesHoldingItsKeys() {
        // Two live indexes named after each other's keys (#269).
        let a = declared("a_1", [key("a")])
        let b = declared("b_1", [key("b")])
        let c = declared("c_1", [key("c")])
        let aOverB = live("a_1", [key("b")])
        let bOverA = live("b_1", [key("a")])
        let swap = IndexPlan.diff(
            declared: [a, b], live: [idIndex, aOverB, bOverA], prune: false, force: true)
        #expect(
            swap.replacements == [
                IndexPlan.Conflict(declared: a, live: aOverB), IndexPlan.Conflict(declared: b, live: bOverA),
            ])
        #expect(swap.blockers(of: swap.replacements[0]) == [bOverA])
        #expect(swap.blockers(of: swap.replacements[1]) == [aOverB])
        // `--check` output does not move.
        #expect(swap.drops == [aOverB, bOverA])
        #expect(swap.creates == [a, b])

        // A cycle of three: each replacement has exactly one blocker.
        let bOverC = live("b_1", [key("c")])
        let cOverA = live("c_1", [key("a")])
        let cycle = IndexPlan.diff(
            declared: [a, b, c], live: [idIndex, aOverB, bOverC, cOverA], prune: false, force: true)
        #expect(
            cycle.replacements == [
                IndexPlan.Conflict(declared: a, live: aOverB), IndexPlan.Conflict(declared: b, live: bOverC),
                IndexPlan.Conflict(declared: c, live: cOverA),
            ])
        #expect(cycle.blockers(of: cycle.replacements[0]) == [cOverA])
        #expect(cycle.blockers(of: cycle.replacements[1]) == [aOverB])
        #expect(cycle.blockers(of: cycle.replacements[2]) == [bOverC])

        // One live index shared by two declarations is each one's own
        // live index, never a blocker.
        let shared = IndexPlan.diff(declared: [a, b], live: [idIndex, bOverA], prune: false, force: true)
        #expect(shared.replacements.count == 2)
        for replacement in shared.replacements {
            #expect(shared.blockers(of: replacement).isEmpty)
        }

        // A kept undeclared index holding the keys is not being replaced,
        // so it is not a blocker.
        let aOverX = live("a_1", [key("x")])
        let other = live("other", [key("a")])
        let kept = IndexPlan.diff(declared: [a], live: [idIndex, aOverX, other], prune: false, force: true)
        #expect(kept.replacements == [IndexPlan.Conflict(declared: a, live: aOverX)])
        #expect(kept.undeclared == [other])
        #expect(kept.blockers(of: kept.replacements[0]).isEmpty)

        // Another signature is still a blocker: the planner cannot tell
        // which ones the server would refuse.
        let bOverAUnique = live("b_1", [key("a")], unique: true)
        let signature = IndexPlan.diff(
            declared: [a, b], live: [idIndex, aOverB, bOverAUnique], prune: false, force: true)
        #expect(signature.blockers(of: signature.replacements[0]) == [bOverAUnique])

        // A text declaration whose name a non-text index holds, with the
        // live text index under a declared ascending index's name.
        let x = declared("x_1", [key("x")])
        let textOverX = live("title_text_body_text", [key("x")])
        let textAsX = liveText(name: "x_1")
        let text = IndexPlan.diff(
            declared: [titleBodyText, x], live: [idIndex, textOverX, textAsX], prune: false, force: true)
        #expect(
            text.replacements == [
                IndexPlan.Conflict(declared: titleBodyText, live: textOverX),
                IndexPlan.Conflict(declared: x, live: textAsX),
            ])
        #expect(text.blockers(of: text.replacements[0]) == [textAsX])
        #expect(text.blockers(of: text.replacements[1]) == [textOverX])
    }

    @Test("a proof name is the prefix and the declared name")
    func proofNames() {
        #expect(IndexPlan.proofPrefix == "cumulus_prepare_")
        #expect(IndexPlan.proofName(for: slugUnique) == "cumulus_prepare_slug_1")
        #expect(IndexPlan.isProofName("cumulus_prepare_slug_1"))
        #expect(!IndexPlan.isProofName("slug_1"))
        #expect(slugUnique.isProvable)
        #expect(!declared("slug_1", [key("slug")], unique: true, sparse: true).isProvable)
        #expect(!titleBodyText.isProvable)
    }

    @Test("a live proof index is never the live side of a conflict")
    func aProofIsNeverAConflict() {
        let proof = live(
            "cumulus_prepare_slug_1", [key("slug")], unique: true, options: ["partialFilterExpression"])
        let plan = IndexPlan.diff(declared: [slugUnique], live: [idIndex, proof], prune: false, force: false)
        #expect(plan.conflicts.isEmpty)
        #expect(plan.creates == [slugUnique])
        #expect(plan.undeclared == [proof])
        #expect(plan.drops.isEmpty)

        let pruned = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, proof], prune: true, force: false)
        #expect(pruned.drops == [proof])
        #expect(pruned.undeclared.isEmpty)

        let forced = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, proof], prune: false, force: true)
        #expect(forced.drops == [proof])
        #expect(forced.undeclared.isEmpty)
        #expect(forced.creates == [slugUnique])
        #expect(forced.replacements.isEmpty)

        // Other undeclared indexes stay kept under `force` alone.
        let legacy = live("legacy_1", [key("legacy")])
        let mixed = IndexPlan.diff(declared: [], live: [idIndex, legacy, proof], prune: false, force: true)
        #expect(mixed.undeclared == [legacy])
        #expect(mixed.drops == [proof])
    }

    @Test("identical declarations merge once")
    func identicalDeclarationsMergeOnce() {
        let slug = declared("slug_1", [key("slug")])
        let merged = IndexPlan.merge([
            IndexDeclaration(model: "DupC", index: slug), IndexDeclaration(model: "DupD", index: slug),
        ])
        #expect(merged.specifications == [slug])
        #expect(merged.conflicts.isEmpty)
    }

    @Test("conflicting declarations name both models")
    func conflictingDeclarationsNameBothModels() {
        let a = IndexDeclaration(model: "DupA", index: declared("slug_1", [key("slug")]))
        let b = IndexDeclaration(model: "DupB", index: declared("slug_1", [key("slug")], unique: true))
        let merged = IndexPlan.merge([a, b])
        // The first declaration is kept; the differing one is not. `prepare`
        // writes nothing when any conflict exists, so this is never planned.
        #expect(merged.specifications == [a.index])
        #expect(merged.conflicts == [IndexPlan.DeclarationConflict(first: a, second: b)])

        let c = IndexDeclaration(model: "DupC", index: declared("slug_1", [key("slug")], sparse: true))
        let three = IndexPlan.merge([a, b, c])
        #expect(
            three.conflicts == [
                IndexPlan.DeclarationConflict(first: a, second: b),
                IndexPlan.DeclarationConflict(first: a, second: c),
            ])

        // The same name on another collection is another index.
        let elsewhere = IndexDeclaration(
            model: "Other", index: declared("slug_1", [key("slug")], unique: true, collection: "pages"))
        let separate = IndexPlan.merge([a, elsewhere])
        #expect(separate.specifications == [a.index, elsewhere.index])
        #expect(separate.conflicts.isEmpty)
    }

    @Test("a second text declaration on a collection is a conflict")
    func secondTextDeclarationOnACollectionIsAConflict() {
        let post = IndexDeclaration(model: "Post", index: titleBodyText)
        let bodyText = declared(
            "body_text", TextIndexSettings.keys,
            text: TextIndexSettings(
                fields: ["body"], weights: ["body": 1], defaultLanguage: "english",
                languageOverride: "language"))
        let draft = IndexDeclaration(model: "Draft", index: bodyText)
        let merged = IndexPlan.merge([post, draft])
        #expect(merged.specifications == [titleBodyText])
        #expect(
            merged.conflicts == [
                IndexPlan.DeclarationConflict(first: post, second: draft, reason: .secondTextIndex)
            ])

        // On different collections, both are kept.
        var elsewhere = bodyText
        elsewhere.collection = "drafts"
        let separate = IndexPlan.merge([post, IndexDeclaration(model: "Draft", index: elsewhere)])
        #expect(separate.specifications == [titleBodyText, elsewhere])
        #expect(separate.conflicts.isEmpty)

        // The same text declaration twice is kept once, as any duplicate.
        let twice = IndexPlan.merge([post, IndexDeclaration(model: "Post", index: titleBodyText)])
        #expect(twice.specifications == [titleBodyText])
        #expect(twice.conflicts.isEmpty)

        // An ascending index beside a text index is fine.
        let mixed = IndexPlan.merge([post, IndexDeclaration(model: "Post", index: slugUnique)])
        #expect(mixed.specifications == [titleBodyText, slugUnique])
        #expect(mixed.conflicts.isEmpty)
    }

    // MARK: Report

    private static func collection(
        _ plan: IndexPlan, created: [IndexSpecification] = [], dropped: [LiveIndex] = []
    ) -> IndexReport.CollectionReport {
        IndexReport.CollectionReport(collection: "posts", plan: plan, created: created, dropped: dropped)
    }

    struct ReportCase: Sendable, CustomTestStringConvertible {
        let label: String
        let report: IndexReport
        let check: Bool
        let contains: [String]
        let excludes: [String]
        let exit: Int32
        var testDescription: String { "\(label) (check: \(check))" }
    }

    static let reportCases: [ReportCase] = {
        let create = IndexPlan.diff(declared: [slugUnique], live: [idIndex], prune: false, force: false)
        let nothing = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, live("slug_1", [key("slug")], unique: true)],
            prune: false, force: false)
        let conflict = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, live("slug_1", [key("slug")])], prune: false, force: false
        )
        let legacy = live("legacy_1", [key("legacy")])
        let undeclared = IndexPlan.diff(declared: [], live: [idIndex, legacy], prune: false, force: false)
        let pruned = IndexPlan.diff(declared: [], live: [idIndex, legacy], prune: true, force: false)
        let authorIndex = declared("authorID_1", [key("authorID")])
        let twoCreates = IndexPlan.diff(
            declared: [authorIndex, slugUnique], live: [idIndex], prune: false, force: false)
        let optionConflict = IndexPlan.diff(
            declared: [slugUnique],
            live: [
                idIndex, live("slug_1", [key("slug")], unique: true, options: ["partialFilterExpression"]),
            ],
            prune: false, force: false)
        let declarationConflict = IndexPlan.DeclarationConflict(
            first: IndexDeclaration(model: "DupA", index: declared("slug_1", [key("slug")])),
            second: IndexDeclaration(model: "DupB", index: slugUnique))
        let secondText = IndexPlan.DeclarationConflict(
            first: IndexDeclaration(model: "Post", index: titleBodyText),
            second: IndexDeclaration(
                model: "Draft",
                index: declared(
                    "body_text", TextIndexSettings.keys,
                    text: TextIndexSettings(
                        fields: ["body"], weights: ["body": 1], defaultLanguage: "english",
                        languageOverride: "language"))),
            reason: .secondTextIndex)
        let textUnderAnotherName = IndexPlan.diff(
            declared: [titleBodyText], live: [idIndex, liveText(name: "body_text", weights: ["body": 1])],
            prune: false, force: false)
        let textUnderCompound = IndexPlan.diff(
            declared: [titleBodyText], live: [idIndex, prefixCompoundText], prune: false, force: false)
        let createText = IndexPlan.diff(
            declared: [titleBodyText], live: [idIndex], prune: false, force: false)
        let refused = IndexPrepareError.serverRefused(
            collection: "posts", index: "slug_1", code: 11000, codeName: "DuplicateKey",
            message: "E11000 duplicate key error")

        let replaced = live("slug_1", [key("slug")], options: ["expireAfterSeconds"])
        let forcedSparse = declared("slug_1", [key("slug")], unique: true, sparse: true)
        let forcedPlan = IndexPlan.diff(
            declared: [forcedSparse], live: [idIndex, replaced], prune: false, force: true)
        let prunedFirst = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, legacy], prune: true, force: false)
        let sharedLive = live("b_1", [key("a")])
        let aIndex = declared("a_1", [key("a")])
        let bRefused = IndexPrepareError.serverRefused(
            collection: "posts", index: "b_1", code: 11000, codeName: "DuplicateKey",
            message: "E11000 duplicate key error")
        let restoreRefused = IndexPrepareError.serverRefused(
            collection: "posts", index: "b_1", code: 85, codeName: "IndexOptionsConflict",
            message: "Index already exists with a different name: a_1")
        let aOverB = live("a_1", [key("b")])
        let bOverA = live("b_1", [key("a")])
        let swapPlan = IndexPlan.diff(
            declared: [aIndex, declared("b_1", [key("b")])], live: [idIndex, aOverB, bOverA], prune: false,
            force: true)
        let aRefused = IndexPrepareError.serverRefused(
            collection: "posts", index: "a_1", code: 11000, codeName: "DuplicateKey",
            message: "E11000 duplicate key error")

        return [
            ReportCase(
                label: "server error, nothing before it",
                report: IndexReport(collections: [collection(create)], error: refused), check: false,
                contains: [
                    "error      posts.slug_1  E11000 duplicate key error (DuplicateKey, code 11000)",
                    "stopped at the error; dropped before it: nothing; created before it: nothing",
                ], excludes: ["nothing to do", "restore", "lost", "dropped 1", "created 1"], exit: 1),
            ReportCase(
                label: "server error after a drop",
                report: IndexReport(
                    collections: [collection(prunedFirst, dropped: [legacy])], error: refused),
                check: false,
                contains: [
                    "drop       posts.legacy_1  { legacy: 1 }",
                    "stopped at the error; dropped before it: posts.legacy_1; created before it: nothing",
                    "dropped 1 index",
                ], excludes: ["restore", "lost"], exit: 1),
            ReportCase(
                label: "server error, the dropped index restored",
                report: IndexReport(
                    collections: [collection(forcedPlan, dropped: [replaced])], error: refused,
                    restores: [.restored(replaced)]),
                check: false,
                contains: [
                    "drop       posts.slug_1  { slug: 1 } with expireAfterSeconds",
                    "restore    posts.slug_1  { slug: 1 } with expireAfterSeconds",
                    "stopped at the error; dropped before it: posts.slug_1 (restored); created before it: nothing",
                    "dropped 1 index",
                    "restored 1 index",
                ], excludes: ["lost", "nothing to do"], exit: 1),
            ReportCase(
                label: "server error, the dropped index lost",
                report: IndexReport(
                    collections: [collection(forcedPlan, created: [aIndex], dropped: [sharedLive])],
                    error: bRefused, restores: [.lost(sharedLive, restoreRefused)]),
                check: false,
                contains: [
                    "error      posts.b_1  E11000 duplicate key error (DuplicateKey, code 11000)",
                    "lost       posts.b_1  { a: 1 }; dropped, and the server refused to put it back: "
                        + "Index already exists with a different name: a_1 (IndexOptionsConflict, code 85)",
                    "stopped at the error; dropped before it: posts.b_1; created before it: posts.a_1",
                ], excludes: ["restore", "(restored)"], exit: 1),
            ReportCase(
                label: "server error, two dropped indexes restored",
                report: IndexReport(
                    collections: [collection(swapPlan, dropped: [aOverB, bOverA])], error: aRefused,
                    restores: [.restored(aOverB), .restored(bOverA)]),
                check: false,
                contains: [
                    "error      posts.a_1  E11000 duplicate key error (DuplicateKey, code 11000)",
                    "restore    posts.a_1  { b: 1 }",
                    "restore    posts.b_1  { a: 1 }",
                    "stopped at the error; dropped before it: posts.a_1 (restored), posts.b_1 (restored); "
                        + "created before it: nothing",
                    "dropped 2 indexes",
                    "restored 2 indexes",
                ], excludes: ["lost", "restored 1 index", "nothing to do"], exit: 1),
            ReportCase(
                label: "server error, one dropped index restored and one lost",
                report: IndexReport(
                    collections: [collection(swapPlan, dropped: [aOverB, bOverA])],
                    error: bRefused, restores: [.restored(aOverB), .lost(bOverA, restoreRefused)]),
                check: false,
                contains: [
                    "restore    posts.a_1  { b: 1 }",
                    "lost       posts.b_1  { a: 1 }; dropped, and the server refused to put it back: "
                        + "Index already exists with a different name: a_1 (IndexOptionsConflict, code 85)",
                    "stopped at the error; dropped before it: posts.a_1 (restored), posts.b_1; "
                        + "created before it: nothing",
                    "restored 1 index",
                ], excludes: ["posts.b_1 (restored)", "restored 2"], exit: 1),
            ReportCase(
                label: "no models", report: IndexReport(collections: []), check: false,
                contains: ["no models registered in app.cumulus.models", "nothing to do"], excludes: [],
                exit: 0),
            ReportCase(
                label: "one create, performed",
                report: IndexReport(collections: [collection(create, created: [slugUnique])]), check: false,
                contains: ["create     posts.slug_1  { slug: 1 } unique", "created 1 index"],
                excludes: ["nothing to do"], exit: 0),
            ReportCase(
                label: "one create", report: IndexReport(collections: [collection(create)]), check: true,
                contains: ["would create  posts.slug_1  { slug: 1 } unique", "--check: 1 change pending"],
                excludes: ["nothing to do", "created"], exit: 1),
            ReportCase(
                label: "nothing", report: IndexReport(collections: [collection(nothing)]), check: true,
                contains: ["nothing to do"], excludes: ["would"], exit: 0),
            ReportCase(
                label: "nothing", report: IndexReport(collections: [collection(nothing)]), check: false,
                contains: ["nothing to do"], excludes: ["create"], exit: 0),
            ReportCase(
                label: "one conflict", report: IndexReport(collections: [collection(conflict)]), check: false,
                contains: [
                    "conflict   posts.slug_1  declared { slug: 1 } unique, live { slug: 1 }",
                    "1 conflict; rerun with --force to drop and recreate (data-affecting)",
                ], excludes: ["nothing to do"], exit: 1),
            ReportCase(
                label: "one conflict", report: IndexReport(collections: [collection(conflict)]), check: true,
                contains: [
                    "conflict   posts.slug_1  declared { slug: 1 } unique, live { slug: 1 }",
                    "1 conflict; rerun with --force to drop and recreate (data-affecting)",
                ], excludes: ["nothing to do"], exit: 1),
            ReportCase(
                label: "one undeclared", report: IndexReport(collections: [collection(undeclared)]),
                check: false,
                contains: [
                    "undeclared posts.legacy_1  { legacy: 1 } (kept; --prune drops it)", "nothing to do",
                ],
                excludes: ["drop "], exit: 0),
            ReportCase(
                label: "one undeclared", report: IndexReport(collections: [collection(undeclared)]),
                check: true,
                contains: [
                    "undeclared posts.legacy_1  { legacy: 1 } (kept; --prune drops it)", "nothing to do",
                ],
                excludes: [], exit: 0),
            ReportCase(
                label: "one undeclared, pruned",
                report: IndexReport(collections: [collection(pruned, dropped: [legacy])]), check: false,
                contains: ["drop       posts.legacy_1  { legacy: 1 }", "dropped 1 index"],
                excludes: ["undeclared"], exit: 0),
            ReportCase(
                label: "one undeclared, pruned", report: IndexReport(collections: [collection(pruned)]),
                check: true,
                contains: ["would drop    posts.legacy_1  { legacy: 1 }", "--check: 1 change pending"],
                excludes: [], exit: 1),
            ReportCase(
                label: "server error",
                report: IndexReport(
                    collections: [collection(twoCreates, created: [authorIndex])], error: refused),
                check: false,
                contains: [
                    "create     posts.authorID_1  { authorID: 1 }",
                    "error      posts.slug_1  E11000 duplicate key error (DuplicateKey, code 11000)",
                    "stopped at the error; dropped before it: nothing; created before it: posts.authorID_1",
                ], excludes: ["nothing to do", "create     posts.slug_1"], exit: 1),
            ReportCase(
                label: "declaration conflict",
                report: IndexReport(collections: [], declarationConflicts: [declarationConflict]),
                check: false,
                contains: [
                    "conflict   posts.slug_1  declared { slug: 1 } by DupA, declared { slug: 1 } unique by DupB",
                    "1 declaration conflict; fix the models (no flag resolves it); nothing was written",
                ], excludes: ["nothing to do", "no models registered", "created", "would"], exit: 1),
            ReportCase(
                label: "declaration conflict",
                report: IndexReport(collections: [], declarationConflicts: [declarationConflict]),
                check: true,
                contains: [
                    "conflict   posts.slug_1  declared { slug: 1 } by DupA, declared { slug: 1 } unique by DupB",
                    "1 declaration conflict; fix the models (no flag resolves it); nothing was written",
                ], excludes: ["nothing to do", "no models registered", "created", "would"], exit: 1),
            ReportCase(
                label: "second text index",
                report: IndexReport(collections: [], declarationConflicts: [secondText]), check: false,
                contains: [
                    "conflict   posts.title_text_body_text  declared text { body: 1, title: 10 } in english by Post, declared body_text text { body: 1 } in english by Draft (a collection has one text index)",
                    "1 declaration conflict; fix the models (no flag resolves it); nothing was written",
                ], excludes: ["nothing to do", "no models registered", "would"], exit: 1),
            ReportCase(
                label: "second text index",
                report: IndexReport(collections: [], declarationConflicts: [secondText]), check: true,
                contains: [
                    "conflict   posts.title_text_body_text  declared text { body: 1, title: 10 } in english by Post, declared body_text text { body: 1 } in english by Draft (a collection has one text index)",
                    "1 declaration conflict; fix the models (no flag resolves it); nothing was written",
                ], excludes: ["nothing to do", "no models registered", "would"], exit: 1),
            ReportCase(
                label: "text conflict under another name",
                report: IndexReport(collections: [collection(textUnderAnotherName)]), check: true,
                contains: [
                    "conflict   posts.title_text_body_text  declared text { body: 1, title: 10 } in english, live body_text text { body: 1 } in english",
                    "1 conflict; rerun with --force to drop and recreate (data-affecting)",
                ], excludes: ["nothing to do"], exit: 1),
            ReportCase(
                label: "text conflict with a compound index",
                report: IndexReport(collections: [collection(textUnderCompound)]), check: true,
                contains: [
                    "conflict   posts.title_text_body_text  declared text { body: 1, title: 10 } in english, live a_1_body_text { a: 1, _fts: text, _ftsx: 1 } text { body: 1 } in english",
                    "1 conflict; rerun with --force to drop and recreate (data-affecting)",
                ], excludes: ["undeclared", "would create", "nothing to do"], exit: 1),
            ReportCase(
                label: "would create a text index",
                report: IndexReport(collections: [collection(createText)]),
                check: true,
                contains: [
                    "would create  posts.title_text_body_text  text { body: 1, title: 10 } in english",
                    "--check: 1 change pending",
                ], excludes: ["nothing to do"], exit: 1),
            ReportCase(
                label: "conflict on an option",
                report: IndexReport(collections: [collection(optionConflict)]),
                check: true,
                contains: [
                    "conflict   posts.slug_1  declared { slug: 1 } unique, live { slug: 1 } unique with partialFilterExpression",
                    "1 conflict; rerun with --force to drop and recreate (data-affecting)",
                ], excludes: ["nothing to do"], exit: 1),
        ]
    }()

    @Test("report lines and exit status", arguments: reportCases)
    func linesAndExitStatus(_ testCase: ReportCase) {
        let lines = testCase.report.lines(check: testCase.check)
        for expected in testCase.contains {
            #expect(lines.contains(expected), "missing \"\(expected)\" in:\n\(lines.joined(separator: "\n"))")
        }
        for excluded in testCase.excludes {
            #expect(
                !lines.contains { $0.contains(excluded) },
                "unexpected \"\(excluded)\" in:\n\(lines.joined(separator: "\n"))")
        }
        #expect(testCase.report.exitStatus(check: testCase.check) == testCase.exit)
    }

    @Test("a conflict under another name names the live index")
    func conflictLineNamesTheOtherIndex() {
        let plan = IndexPlan.diff(
            declared: [slugUnique], live: [idIndex, live("by_slug", [key("slug")])], prune: false,
            force: false)
        let lines = IndexReport(collections: [Self.collection(plan)]).lines(check: false)
        #expect(
            lines.contains("conflict   posts.slug_1  declared { slug: 1 } unique, live by_slug { slug: 1 }"))
    }

    @Test("pluralizes counts")
    func pluralizesCounts() {
        let a = declared("a_1", [key("a")])
        let b = declared("b_1", [key("b")])
        let plan = IndexPlan.diff(declared: [a, b], live: [], prune: false, force: false)
        #expect(
            IndexReport(collections: [Self.collection(plan, created: [a, b])]).lines(check: false)
                .contains("created 2 indexes"))
        #expect(
            IndexReport(collections: [Self.collection(plan)]).lines(check: true).contains(
                "--check: 2 changes pending"))
    }
}
