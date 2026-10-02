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
    collection: String = "posts"
) -> IndexSpecification {
    IndexSpecification(collection: collection, name: name, keys: keys, unique: unique, sparse: sparse)
}

private func live(
    _ name: String, _ keys: [IndexKey], unique: Bool = false, sparse: Bool = false,
    collection: String = "posts"
) -> LiveIndex {
    LiveIndex(collection: collection, name: name, keys: keys, unique: unique, sparse: sparse)
}

private let idIndex = live("_id_", [key("_id")])
private let slugUnique = declared("slug_1", [key("slug")], unique: true)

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
        let refused = IndexPrepareError.serverRefused(
            collection: "posts", index: "slug_1", code: 11000, codeName: "DuplicateKey",
            message: "E11000 duplicate key error")

        return [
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
                    "stopped at the error; created before it: posts.authorID_1",
                ], excludes: ["nothing to do", "create     posts.slug_1"], exit: 1),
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
