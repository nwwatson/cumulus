# Issue #109: Risk: MongoKitten bus factor — audit what driver types leak through CumulusData's public API

## Understanding

Prove, with dated evidence and a test that keeps proving it, that ADR 0013
§12's driver boundary is what the code actually does — so that the PRD §6
mitigation ("ODM isolates it behind CumulusData") is a fact rather than an
intention, and a forced driver swap is a bounded job.

The issue was written before #103 landed. Planned against `origin/master`
(this branch is 4 commits behind; the drift is docs-only —
`docs/plans/issue-120.md`, `docs/PLAN.md`, the m1 ledger — no `Sources/` or
`Tests/` change, so the inventory below is current on both). Criterion by
criterion, what is already true and what remains:

| Criterion | State on master | Remaining |
|---|---|---|
| 1. Inventory every `public` decl in CumulusData mentioning a driver type against §12 | Done here (table below): exactly two, both on §12's list. The `public typealias Database = MongoDatabase` the issue cites at `Model.swift:5` **no longer exists** — #103 replaced it with `public struct Database` (`Sources/CumulusData/Database.swift:12`). No violations. | Record the inventory in a durable place and pin it with a test. |
| 2. `import MongoKitten` only under `Sources/CumulusData/` and `Sources/CumulusQueue/`; fixtures and `cumulus new` import only `CumulusData` | Already true: eight `import MongoKitten` lines, all in `Sources/CumulusData/`; `CumulusQueue/Job.swift` imports nothing; `CumulusFixtures`, `CumulusTesting` and `Sources/cumulus/AppTemplate` import `CumulusData` only; no `@_exported` anywhere. | The source-scanning test. It can be strict today — nothing needs "tolerating current state". |
| 3. `Tests/CumulusFixturesTests/TestDatabase.swift` is the one place tests connect with MongoKitten directly | **The file no longer exists.** #103 moved the helper to `Sources/CumulusTesting/TestDatabase.swift`, and it connects through `Database.connect(to:logger:)` — it does not import MongoKitten at all. The only remaining direct driver connects in the repo are `Tests/CumulusFixturesTests/FixtureModelTests.swift:24,42` (`MongoDatabase.connect(to: TestDatabase.url)`). | Reinterpreted (flagged): the invariant the criterion wanted is *tests reach Mongo through the framework's connect path, never the driver's*. Fix the two calls in `FixtureModelTests` and pin "no test calls `MongoDatabase.connect`/`MongoCluster(connectingTo:)`". |
| 4. Fallback named with maintenance status checked on the day | Checked 2026-09-29 (evidence below): **`mongodb/mongo-swift-driver` is archived**. PRD §6's fallback does not exist as a maintained project. | Record it honestly (CLAUDE.md prime directive 3) in the ADR and correct the PRD bullet. Do not invent a replacement. |

### Inventory (2026-09-29, `Sources/CumulusData`, 14 files)

Method: every line beginning with `public` (after indentation) in
`Sources/CumulusData/*.swift`, plus requirement lines inside the two
`public protocol` bodies (`Model`, `Embedded`), searched for driver
identifiers (`MongoDatabase`, `MongoCluster`, `MongoCollection`, `Document`,
`ObjectId`, `ConnectionSettings`, `Primitive`, `BSON*`). Result — two hits,
both on §12's list:

| Declaration | File:line | §12 status |
|---|---|---|
| `public typealias ObjectID = ObjectId` | `Macros.swift:7` | **allowed** — BSON is the wire format |
| `public let mongo: MongoDatabase` | `Database.swift:16` | **escape hatch** — the single documented one |

Driver types that appear only at `package` visibility (invisible to an app;
`package` access does not cross the package boundary, so these are not on
the ADR's list and the test ignores them): `Query.predicates: [Document]`,
`Query.sortDocument: Document`, `Query.filter: Document` (`Query.swift:16,
18, 30`), `Predicate.document: Document` + `init(_: Document)`
(`Predicate.swift:22, 24`), `Query.groupPipeline(for:) -> [Document]`
(`Query+Terminals.swift:75`), `DatabaseURL.settings(from:) ->
ConnectionSettings` and `redacted(_: ConnectionSettings)`
(`DatabaseURL.swift:73, 97`), `Database.init(mongo:redactedURL:)`
(`Database.swift:22`). `Document` is therefore absent from the public API,
as §12 says. The macro (`Sources/CumulusDataMacros`) emits no driver type
into the app module (grepped: the only match is a doc-comment word "BSON").
Public generic constraints are `Encodable`/`Comparable`/`Hashable`/
`Decodable` — Swift, not `Primitive`.

### Fallback evidence (2026-09-29T14:34Z)

`gh api` on the `mongodb` org is refused for this token (SAML enforcement,
HTTP 403), so the evidence was taken unauthenticated:

- `curl https://api.github.com/repos/mongodb/mongo-swift-driver` →
  `"archived": true`, `"pushed_at": "2023-08-28T23:54:19Z"`,
  `open_issues_count: 1`.
- `…/releases/latest` → `v1.3.1`, published `2022-05-03T21:50:06Z`;
  `git ls-remote --tags` agrees (`v1.3.1` is the newest tag).
- Last commit `1f62248` (2023-08-28): "Swift halt development announcement
  (#782)". The README opens with "We are announcing our decision to stop
  development of the MongoDB server-side Swift driver … pull requests will no
  longer be accepted" and lists, as remaining options, the archived driver
  as-is, the MongoDB C driver, and "another community Swift driver,
  mongokitten".
- For comparison, `orlandos-nl/MongoKitten`: not archived, `pushed_at
  2026-05-20`, latest release `7.16.3` (2026-05-20) — the version
  `Package.resolved` pins.

So the fallback chain PRD §6 relies on is circular: the official driver's own
shutdown notice points back at MongoKitten. The honest statement of the
mitigation is: *there is no maintained second Swift driver; the realistic
fallbacks are a fork of MongoKitten (MIT) or a thin layer over the MongoDB C
driver, and what makes either bounded is the inventory above — one
re-exported id type and one escape-hatch property.* This plan records that
and chooses neither.

## Milestone

M1 — Public Prose, read-only (PRD §5, epic #18). The Prose need: M1 is the
first milestone whose every page (`Post.live`, `find(\.slug, …)`, the
per-author counts) goes through MongoKitten; PLAN.md "Standing risks" says
the PRD §6 risks get issues when their milestone is expanded, and this is the
bus-factor one. The m1 ledger row is `docs/issues/m1/README.md:96`.

## ADR Coverage

**No new app-developer API.** ADR 0013 §12 (accepted 2026-09-25) is the
boundary and names this issue as the one that "turns this list into the
source-scanning test". The inventory matches §12 exactly, so §12 needs no
amendment.

What §12 does not record, and this issue produces, is the *dated* audit
result and the fallback's status — and accepted records are never edited
(`docs/adr/README.md`). Following the repo's addendum form (a new record
`extends` the earlier one; #71/#92 precedent), the written boundary lives in a
new **ADR 0015** (next free number — `ls docs/adr/` ends at 0014):
`docs/adr/0015-driver-boundary-inventory-and-fallback.md`, status
`accepted · <merge date> · extends 0013 (does not supersede it)`. It records
no syntax, type or signature, so it needs no `/design-api`; the body is
drafted verbatim below and the implementer transcribes it.

Why an ADR and not a loose doc: the fallback finding *changes a settled
mitigation* (PRD §6 named a driver that is now archived), and the inventory
is the thing a future "swap the driver" issue will be scoped against — that
is a decision record, not a note. Why not edit PRD §6 alone: the PRD is the
"what and why" (PLAN.md) and has never been edited since the base commit;
it gets a one-line correction pointing at the ADR so nobody plans against
the dead fallback, but the evidence and reasoning belong in the record.

## Files to Touch

- `Tests/CumulusDataTests/DriverBoundaryTests.swift` — **new.** The
  source-scanning policy suite (four cases, below). Root resolution copies
  `CompileFailTests.packageRoot` (`#filePath` + three
  `deletingLastPathComponent()`, `CompileFailTests.swift:40`) — the existing
  CumulusDataTests idiom for reaching the package tree.
- `Tests/CumulusFixturesTests/FixtureModelTests.swift` — replace the two
  `MongoDatabase.connect(to: TestDatabase.url)` calls (lines 24, 42) with
  the `DatabaseTests` idiom: `try await withApp { app in let db = try await
  app.cumulus.database.connect(to: TestDatabase.url); let collection =
  db.mongo[Note.collection] … }` (needs `import VaporTesting`; the target
  already depends on it). The `import MongoKitten` line stays — the test
  still uses `insertEncoded`/`findOne`/`deleteOne` through `db.mongo`, which
  is exactly what the escape hatch is for.
- `docs/adr/0015-driver-boundary-inventory-and-fallback.md` — **new.**
  Verbatim body below.
- `docs/PRD.md` — the §6 "MongoKitten bus factor" bullet: replace "the
  official mongo-swift-driver is a fallback with a similar BSON surface"
  with "the official mongo-swift-driver was the intended fallback but was
  archived 2023-08-28; see ADR 0015 for the audited boundary and the real
  fallback options". One line; nothing else in the PRD changes.
- `docs/issues/m1/README.md` — tick line 96 (`- [ ] #109 —
  risk-mongokitten-isolation`). Do not add a box.

No `Sources/` change. `Package.swift` does not change (the test uses only
Foundation and Testing; `CumulusDataTests` already links both).

## Order of Operations

0. Rebase onto `origin/master` (4 commits behind, docs-only; no conflicts
   expected in the files above).

1. **Re-run the inventory** and paste the output in the PR body, so the
   ADR's claims are grep-verified on the merge commit, not recalled:

   ```sh
   grep -rnE '^\s*(@testable\s+)?import\s+(MongoKitten|MongoCore|MongoClient|BSON|Meow)\b' Sources/ \
     | grep -v '^Sources/CumulusData/\|^Sources/CumulusQueue/'      # expect: no output
   grep -rn '@_exported' Sources/ Tests/                                 # expect: no output
   grep -nE '^\s*public\b' Sources/CumulusData/*.swift \
     | grep -E '\b(MongoDatabase|MongoCluster|MongoCollection|Document|ObjectId|ConnectionSettings|Primitive|BSON[A-Za-z]*)\b'
     # expect exactly: Database.swift:16 (mongo) and Macros.swift:7 (ObjectID)
   grep -rn 'MongoDatabase.connect\|MongoCluster(' Tests/ Sources/CumulusTesting Sources/CumulusFixtures
     # expect: FixtureModelTests.swift:24,42 before step 3; no output after
   ```

   If the first or third grep differs from the expectation, stop: a
   sibling issue has moved the boundary and §12 must be amended (a further
   `extends` record), not the allowlist quietly widened.

2. **Write `DriverBoundaryTests` red-first.** Suite `@Suite("Driver
   boundary") struct DriverBoundaryTests` with a `packageRoot` static and a
   `swiftFiles(under:)` helper that uses
   `FileManager.default.enumerator(atPath:)` (relative path strings — avoids
   Darwin's realpath'd `enumerator(at:)` entries) filtered to `.swift`. Cases:

   - `driverImportsStayInsideCumulusDataAndQueue` — every `.swift` under
     `Sources/` (this includes `Sources/cumulus/AppTemplate/**`, so the
     `cumulus new` template is covered without a second scan); a line whose
     trimmed form matches `^(@testable\s+)?import\s+(MongoKitten|MongoCore|
     MongoClient|BSON|Meow)\b` is a violation unless the file's relative
     path has prefix `Sources/CumulusData/` or `Sources/CumulusQueue/`.
     Report violations as `path:line` in the `#expect` message. Guard
     against a vacuous pass: `#expect` that the walk visited
     `Sources/CumulusData/Database.swift` and `Sources/cumulus/AppTemplate/
     app/models/Note.swift` (the fixture template model that must import
     only `CumulusData`).
   - `nothingReExportsTheDriver` — no line in `Sources/**/*.swift`
     contains `@_exported`.
   - `publicSurfaceMentionsOnlyTheAllowedDriverTypes` — for each
     `Sources/CumulusData/*.swift`: collect *declarations* = (a) each line
     whose trimmed form starts with `public`, joined with following lines
     while parentheses/angle brackets are unbalanced or the next trimmed
     line starts with `->` or `where` (swift-format wraps
     `count(groupedBy:)`'s return type onto its own line, `Query+Terminals.
     swift:62–63`), stopping at the first `{`; and (b) inside a `public
     protocol … {` body, every non-comment line until the matching `}`
     (brace-depth count). A declaration that matches the driver-identifier
     regex above is a hit. `#expect` the set of hits, normalised to
     `(<file basename>, <whitespace-collapsed declaration>)`, equals the
     allowlist `{("Macros.swift", "public typealias ObjectID = ObjectId"),
     ("Database.swift", "public let mongo: MongoDatabase")}` — compare as a
     set so line numbers do not pin. Failure message: "a public declaration
     mentions a driver type outside ADR 0013 §12's list — amend the ADR
     (new extends record) before widening this allowlist".
   - `testsConnectThroughTheFrameworkPath` — no `.swift` under `Tests/`,
     `Sources/CumulusTesting/` or `Sources/CumulusFixtures/` contains
     `MongoDatabase.connect(` or `MongoCluster(connectingTo`. This is red
     until step 3.

   Skip comment lines (trimmed prefix `//`) in every scan so a doc comment
   mentioning `Document` cannot false-positive.

3. **Fix `FixtureModelTests`** (two calls → `withApp` +
   `app.cumulus.database.connect(to:)`; the `deleteOne` cleanup and the
   shared-collection sole-writer rule are unchanged — the test still inserts
   fresh `ObjectID`s and deletes by `_id`). Case 4 goes green.

4. **Mutant probes** (in the PR body, then reverted — never committed):
   (a) add `public func raw() -> Document { filter }` to `Query.swift` →
   case 3 must fail naming `Query.swift`; (b) add `import MongoKitten` to
   `Sources/CumulusFixtures/CumulusFixtures.swift` → case 1 must fail
   naming that path; (c) add `func raw() -> Document` as a requirement in
   `public protocol Model` → case 3 must fail (proves the protocol-body
   walk). Run with `swift test --filter DriverBoundaryTests`.

5. **Transcribe ADR 0015** (body below, merge date filled in) and make the
   one-line PRD §6 correction.

6. Tick `docs/issues/m1/README.md:96`. Run `bin/check`; state the result in
   the PR body along with the step-1 grep output and the step-4 probe
   results. Optionally confirm the suite on Linux in a `swift:6.2-noble`
   container (`swift test --filter DriverBoundaryTests`) — the scan is pure
   Foundation and case-sensitivity of the prefix compare is the one thing
   that differs by platform.

### ADR 0015 — verbatim body

```markdown
# 0015 — The MongoKitten boundary: audited inventory and the state of the fallback

**Status:** accepted · <YYYY-MM-DD> · extends 0013 (does not supersede it)

ADR 0013 §12 lists which driver types an app may see. This record is the
audit #109 was filed to perform: what `CumulusData`'s public surface actually
exposes on the day, the test that keeps it so, and the maintenance status of
the fallback PRD §6 named. It adds no syntax, type or signature.

## The inventory (2026-09-29)

Every `public` declaration in `Sources/CumulusData` whose signature mentions
a MongoKitten or BSON type:

| Declaration | Where | §12 status |
|---|---|---|
| `public typealias ObjectID = ObjectId` | `Macros.swift` | allowed — BSON is the wire format |
| `public let mongo: MongoDatabase` on `Database` | `Database.swift` | the single escape hatch |

Nothing else. `Document` and `ConnectionSettings` appear only at `package`
visibility (`Query`'s filter/sort documents, `Predicate`'s document,
`DatabaseURL`'s settings), which does not cross the package boundary.
`@Model`/`@Embedded` emit no driver type into the app's module. Nothing in
`Sources/` re-exports the driver (`@_exported` is absent), and `import
MongoKitten` occurs only under `Sources/CumulusData/` (and is permitted
under `Sources/CumulusQueue/`, ADR 0003). `CumulusFixtures`, `CumulusTesting`
and the `cumulus new` template import `CumulusData` only. Tests obtain a
connection through `Database.connect` / `app.cumulus.database.connect`, never
`MongoDatabase.connect`.

Pinned by `DriverBoundaryTests` (`Tests/CumulusDataTests/
DriverBoundaryTests.swift`): the import scan, the `@_exported` scan, the
public-surface allowlist (exactly the two rows above — a new hit fails the
test and requires a further record extending 0013 §12, not an allowlist
edit), and the test-connect scan.

## The fallback

PRD §6 named `mongodb/mongo-swift-driver` as the fallback. Checked
2026-09-29: the repository is **archived** (last push 2023-08-28, commit
"Swift halt development announcement"); its last release is v1.3.1
(2022-05-03); its README states development has stopped and pull requests
are no longer accepted, and lists MongoKitten as the community alternative.
MongoKitten itself: last release 7.16.3 (2026-05-20), not archived.

Consequence: there is no maintained second Swift driver. The realistic
fallbacks if MongoKitten stops are a fork of MongoKitten (MIT) or a thin
layer over the MongoDB C driver, and neither is chosen now — choosing one
would be a speculative dependency (CLAUDE.md prime directive 3). What the
mitigation actually consists of is the inventory above: a driver swap
touches `CumulusData`'s internals, one re-exported id type, and every app
site that reaches through `db.mongo`. Apps keep that last set small by
treating `db.mongo` as the exception it is documented to be.

## Rails analogue

`connection.adapter_name` — with the deliberate divergence 0001 records: one
driver, one datastore, an inventory rather than an abstraction layer.
```

## Test Strategy

- **`DriverBoundaryTests`** (Swift Testing, `Tests/CumulusDataTests/`), four
  cases as specified in step 2; pure Foundation file walks, no Mongo, so it
  runs on every machine and in `bin/check`. It is the "source-scanning unit
  test in `CumulusDataTests`" the issue asks for; the closest existing
  pattern is `CompileFailTests` (same target, same `#filePath` root
  resolution, hands files to a checker rather than compiling them in).
- **Vacuity guard**: case 1 asserts the walk saw two named files, so a
  mis-resolved root cannot pass by scanning nothing (memory rule: gate on
  the relied-on fact).
- **Mutant probes** (step 4) prove each case bites; results go in the PR
  body, not in the tree.
- **`FixtureModelTests`** keeps its two real-Mongo cases (skipping via
  `TestDatabase.isReachable()` when Mongo is absent); only the connect line
  changes. Run `swift test --skip-build --filter FixtureModelTests` in a
  ≥10-run loop as the shared-`notes`-collection rule asks, plus once with
  `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x` to see the skip path.
- No goldens, no generator build, no existing test changes beyond that
  connect line — not a regression: the assertions are identical, only the
  path to a `Database` changes to the framework's.

## Non-Goals

- **Wrapping `ObjectID`**, hiding `db.mongo`, or reducing the `package`-level
  `Document` plumbing — §12 allows the first two by name and the third is
  invisible to apps. The issue lists the first explicitly.
- **Choosing or adding a fallback driver** (a MongoKitten fork, the C
  driver, anything). Recording that the named fallback is dead is the
  deliverable; picking a replacement needs an ADR of its own when — if ever —
  the risk materialises.
- **Extending the scan to `Tests/` imports.** Test files legitimately
  `import MongoKitten` to seed and inspect raw documents through `db.mongo`
  (six of them do). Only the *connect* site is pinned.
- **Editing ADR 0013** (accepted records are never edited) or adding
  "see ADR 0015" cross-references to `Database.swift`/`Macros.swift` doc
  comments — they already cite §12, which is the boundary.
- **A `Package.swift`-level test** that `CumulusFixtures`/`cumulus-cli` do
  not list the MongoKitten product — the import scan already makes such a
  dependency useless, and the manifest is not the app-facing surface.
- **Refactoring `FixtureModelTests`** beyond the connect line (e.g. moving
  its seeding onto a future ODM `insert(on:)`).
- **Touching CLAUDE.md's dependency line** — it is still accurate.

## Risks

- **Scan brittleness vs. swift-format.** The declaration joiner in case 3
  relies on swift-format's wrapping shapes (`->` on a continuation line,
  `{` ending a signature). If a future signature wraps a parameter list
  across lines, the paren-balance rule covers it; if a driver type appears
  on a line the joiner does not reach, the mutant probes (step 4) are the
  evidence the shape is handled — add a probe for any new wrapping shape
  rather than loosening the regex.
- **Sibling issues moving the boundary.** #106 (`cumulus db prepare`,
  `listIndexes`) and #108 (text search) are open and may want to surface a
  driver type publicly. Step 1's grep tells the implementer whether that has
  already happened; if it has, the allowlist is *not* widened here — the ADR
  amendment rule in the failure message applies to them too.
- **`gh api` on the `mongodb` org is SAML-blocked** for this token; use
  unauthenticated `curl`/`git ls-remote` if the evidence is re-taken.
- **PRD edit precedent.** `docs/PRD.md` has not been edited since the base
  commit; the one-line correction is the first. Keep it to that line.

## Complexity Assessment

**low** — agrees with the `complexity:low` label. One new ~120-line
Foundation-only test file, a two-line test fix, a transcribed ADR and a
one-line PRD correction; every finding is already established in this plan,
so the implementer verifies rather than discovers.
