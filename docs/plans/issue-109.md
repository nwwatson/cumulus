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

---

# Amendment (review round 1, PR #145)

The first build round is **committed on this branch** (`1f1ec7b` "Pin
CumulusData's driver boundary and record the dead fallback"): the four-case
`DriverBoundaryTests`, the `FixtureModelTests` connect fix, ADR 0015, the
PRD §6 line and the m1 tick all exist. **Do not redo them.** This amendment
is a delta on that commit, addressing the review's two Should Fix items and
its two ADR nits (`/private/tmp/.../scratchpad/review-pr-145.md`, also at
PR #145's review comment). Everything above this line stays as the record
of round 1; where a section below restates an earlier one, the amendment
wins.

## Understanding (delta)

The review ran nine mutants against the committed public-surface scan and
seven passed silently: **A** single-line `extension X { public func … }`
(disclosed in the PR body); **B** attribute-prefixed `@discardableResult
public …` and `open` declarations; **C** `case raw(Document)` payloads in a
`public enum`; **D** driver types outside the hand-picked identifier list
(`FindQueryBuilder`, `MongoServerError`); **E** files in subdirectories of
`Sources/CumulusData/`; **F** `import struct MongoKitten.Document`;
**G** `MongoDatabase.lazyConnect(` / `MongoCluster(lazyConnectingTo:`;
**I** a wrapped signature whose `async throws -> Document` sits on a
continuation line. The PR body's "swift-format never produces that layout"
is false as a *gate* claim: `.swift-format` sets
`respectsExistingLineBreaks: true`, so `swift format lint` accepts every one
of these and they survive `bin/check`. ADR 0015's "a new hit fails the
test" therefore overstates what the committed scan guarantees.

Planning probes (this round, macOS 6.4) found two more shapes the committed
test misses, which the amendment also closes:

- **M — module-qualified and colon-adjacent mentions.** Swift `Regex`'s
  `\b` is a *Unicode (UAX #29) word boundary* by default, under which `.`
  and `:` between letters do not break a word: `"MongoKitten.Document"`
  and `"x:MongoDatabase"` contain **no** `\b` match for `Document` /
  `MongoDatabase`. The committed `driverIdentifier` and `driverImport`
  regexes both rely on `\b`, so `-> MongoKitten.Document` and `import
  struct MongoKitten.Document` are invisible to them. `Regex
  .wordBoundaryKind(.simple)` restores ASCII `\b` semantics (probed:
  `MongoKitten.Document` → matches `MongoKitten`; `x:MongoDatabase` →
  matches; `ADocument`/`Documents` → no match). Lookbehind is **not**
  supported by Swift Regex on 6.4 ("lookbehind is not currently
  supported"), so `(?<!\w)` is not an alternative.
- **J — `public extension Query { func raw() -> Document }`.** Members of a
  `public extension` are public without their own modifier. Not in the
  review's list; the obvious sibling of A.

### Approach chosen: harden the scanner; derive the driver's type names from the checkout

Three options were weighed:

1. **`swift package dump-symbol-graph`** (the review's suggestion). Exact
   and layout-proof, but measured on this branch's *warm* `.build` it took
   **54 s wall** (`Build complete! (49.01 sec)` — it recompiles every
   target with symbol-graph emission, ~1 120 build steps), has **no
   `--target` flag** (all ten root targets are extracted), writes
   `.build/out/symbolgraph/`, and inside `swift test --skip-build` it would
   be a nested SwiftPM invocation on the same `.build` (lock contention;
   the repo's only nested-build precedent, the `cumulus new` generator
   build, is opt-in via `CUMULUS_GENERATOR_BUILD=1` precisely because of the
   cost). Linux would pay the same. Rejected for the test; **adopted as the
   one-off oracle** the implementer runs once and pastes in the PR body
   (recipe in Test Strategy). On this branch the oracle agrees with the
   hardened scanner exactly: two symbols, `typealias ObjectID = ObjectId`
   and `let mongo: MongoDatabase`.
2. **SwiftParser (swift-syntax) in the test target.** Layout-proof and fast,
   but CLAUDE.md fixes swift-syntax to "only the CumulusDataMacros target,
   ADR 0013", `CumulusDataMacrosTests` is `#if !os(Linux)`, and linking a
   swift-syntax product into `CumulusDataTests` would need an ADR. Rejected.
3. **Harden the line scanner into a stripped-text declaration scanner and
   derive the driver identifier set from `.build/checkouts`.** Pure
   Foundation + Swift Regex, ~0.4 s for the whole scan including reading
   the driver's sources (prototyped this round; numbers below), no new
   dependency, same idiom as the committed suite and as `CompileFailTests`
   (which already reads `.build/debug` and fails loudly when the layout
   moves). **Chosen.** Every shape A–M is caught by the prototype (results
   in Test Strategy); the residual gaps are textual-scan gaps that ADR 0015
   states honestly.

Why derive the identifier list rather than widen it by hand: the linked
driver modules (`MongoKitten`, `MongoClient`, `MongoKittenCore`,
`MongoCore`, `BSON`) declare **157** top-level public nominal types at
7.16.3 after subtracting Cumulus's own names, and most are unprefixed
(`Binary`, `Timestamp`, `Decimal128`, `AggregateBuilderPipeline`,
`ChangeStream`, `QueryCursor`, `Collation`, …). A hand list is stale on the
next driver bump; a prefix family (`Mongo*`/`BSON*`) plus "the named few"
is exactly the hand-picked gap the review flagged. The checkout is present
whenever `swift test` runs from the package root (it is what `swift build`
compiled against), and `CompileFailTests` already makes the same
assumption with a loud failure.

## ADR Coverage (delta)

Unchanged: no new app-developer API. **ADR 0015 is edited in place** —
it is new on this unmerged branch, so the "never edited after acceptance"
rule (`docs/adr/README.md`) does not yet apply; it becomes frozen on merge.
Its status date stays the merge date (the review's third nit).

## Files to Touch (delta)

- `Tests/CumulusDataTests/DriverBoundaryTests.swift` — **rewrite the
  helpers, keep the four `@Test` names and the two-row allowlist.** Add a
  comment/string stripper, a declaration bounder that works on the stripped
  text (not on line prefixes), body walks for `protocol`/`enum`/`public
  extension`, a recursive walk of `Sources/CumulusData`, the
  checkout-derived driver identifier set, `.wordBoundaryKind(.simple)` on
  every regex, and the widened import/connect regexes. Details in Order of
  Operations step A1–A6.
- `docs/adr/0015-driver-boundary-inventory-and-fallback.md` — replace the
  "Pinned by `DriverBoundaryTests`" paragraph (lines 31–35) with the
  qualified guarantee + residual gaps (verbatim text in step A8); fix the
  ADR 0003 citation (line 26) and "import `CumulusData` only" (line 27).
- PR #145 body — delete the "Known blind spot … swift-format never produces
  that layout" bullet; replace with the mutant table and the residual-gap
  sentence (step A9).

**Not touched:** `Sources/**` (still no source change), `Package.swift`
(no new product link — Foundation and Testing only),
`Tests/CumulusFixturesTests/FixtureModelTests.swift` (round 1's fix
stands), `docs/PRD.md`, `docs/issues/m1/README.md` (already ticked), ADR
0013.

## Order of Operations (delta — steps A1–A10 are new; steps 0–6 above are done)

**A1. Stripper.** `static func strip(_ source: String) -> String` returns
the source with every `//` comment, `/* … */` comment (nested), and string
literal (`"…"`, `"""…"""`, raw `#"…"#` with any hash count, escapes inside
non-multiline strings skipped) replaced by spaces, **newlines preserved**
so line numbers survive. Every scan in the file runs on stripped text;
`codeLines` goes away (its `//`-prefix filter was the only comment
handling, and it did not blank trailing or block comments or strings).

**A2. Regex hygiene.** Every regex in the file that uses `\b` gets
`.wordBoundaryKind(.simple)` (shape M). A one-line comment on the
`driverIdentifier` builder records why: default `\b` is UAX #29, under
which `MongoKitten.Document` is one word.

**A3. Declaration bounder** (`publicDeclarations(in stripped: String) ->
[String]`), replacing the `hasPrefix("public")` walk:

- *Start* — every match of
  `\b(public|open)\b(?=\s+(?:@\w+|class|struct|enum|actor|protocol|extension|func|var|let|subscript|init|typealias|associatedtype|static|final|override|convenience|required|dynamic|lazy|weak|unowned|indirect|nonisolated|mutating|nonmutating|prefix|postfix|infix|operator|macro|private|fileprivate|internal|package|distributed|consuming|borrowing)\b)`
  anywhere in the text (not line-leading: catches A, B). The lookahead
  keeps `func open()`, `.open`, `case open` and `f(open: x)` from starting
  a declaration (negative control N below).
- *Extent* — from the keyword to the first `{` at paren/bracket depth 0
  (`(`/`[` vs `)`/`]`; angle brackets are handled by the joiners, not
  counted), further bounded by the *statement rules*: split at `;`, and at
  a newline at depth 0 **unless** the text so far ends with a trailing
  joiner `(,|:|=|->|\(|\[|<|&|\bwhere|\bthrows|\brethrows|\basync|\bsome|\bany)$`
  **or** the next non-empty trimmed line begins with a leading joiner
  `^(->|where\b|throws\b|rethrows\b|async\b|,|:|\)|\]|>|<|&|=|\.|\{)`.
  This catches I (`async throws -> Document` continuation) and I2
  (`public var x:` / `Document` on the next line). Whitespace-collapse the
  result; the two allowlist strings come out unchanged
  (`public typealias ObjectID = ObjectId`, `public let mongo:
  MongoDatabase` — verified on the prototype).
- *Bodies* — when the bounded declaration ran all the way to a `{` and its
  header (after stripping leading attributes and the access keyword) starts
  with `protocol`, `(indirect )?enum`, or `extension`, take the text
  between that `{` and its matching `}` with **every nested brace region
  blanked including its braces** (so `var x: Document { get }` becomes
  `var x: Document`, and a single-line `{ filter }` body does not leave a
  stray `}`), split it into statements by the same statement rules, and
  append: for `protocol`, every non-empty statement (as today); for
  `enum`, statements matching `^(indirect\s+)?case\b` (C); for a
  `public extension`, statements that do not start with
  `^(?:@\w+(?:\([^)]*\))?\s+)*(private|fileprivate|internal|package)\b`
  (J). Members of those bodies that carry their own `public` are also
  found by the start rule; the whitespace-collapsed strings coincide and
  the `Set<Hit>` dedups them.

**A4. Walk every `.swift` under `Sources/CumulusData` recursively** (drop
the `!contains("/")` filter, shape E). `FileManager.enumerator(atPath:)`
is already recursive. Keep the `Database.swift` vacuity guard.

**A5. Derive the driver identifier set.**

```swift
static let driverSourceDirectories = [
    ".build/checkouts/MongoKitten/Sources/MongoKitten",
    ".build/checkouts/MongoKitten/Sources/MongoClient",
    ".build/checkouts/MongoKitten/Sources/MongoKittenCore",
    ".build/checkouts/MongoKitten/Sources/MongoCore",
    ".build/checkouts/BSON/Sources/BSON",
]
```

These are the targets the `MongoKitten` and `MongoCore` products
`Package.swift` links close over (`MongoKitten` re-exports `BSON`,
`MongoKittenCore`, and named `MongoClient`/`MongoCore` symbols via
`Sources/MongoKitten/Exports.swift`; `Meow` is a separate product Cumulus
does not link, so its `Model`/`Reference`/`Field` names are deliberately
excluded; `_MongoKittenCrypto` is underscored and not exported). For each
`.swift` file there, on the stripped text, every line **starting at column
0** matching
`^(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+(?:final\s+|indirect\s+)?(?:struct|class|enum|protocol|typealias|actor)\s+([A-Za-z_][A-Za-z0-9_]*)`
contributes its name (top-level only — nested driver types are always
spelled through their top-level owner, which the set already contains).
Subtract every public nominal name `Sources/CumulusData` itself declares
(same regex, any nesting, plus `macro`; today: `Database`,
`DatabaseConfiguration`, `DatabaseError`, `Embedded`, `FieldPath`, `Model`,
`ModelNotFound`, `ObjectID`, `Predicate`, `Query`, `SortOrder` — `FieldPath`
and `Model` collide with driver names, and inside CumulusData the
unqualified spelling means Cumulus's own type; a qualified
`MongoKitten.FieldPath` is still caught by the `Mongo\w*` family). Build
`driverIdentifier` as `\b(Mongo\w*|BSON\w*|<sorted names joined by |>)\b`
with `.wordBoundaryKind(.simple)`; the two families also make module
qualifiers (`MongoKitten.`, `BSON.`) hits on their own.

*Gate on the relied-on fact* (CompileFailTests idiom): `#require` that
both checkout directories exist, that the set contains `Document`,
`ObjectId`, `MongoDatabase`, `FindQueryBuilder`, and that `count >= 100`
(157 at MongoKitten 7.16.3 / BSON 8.x per `Package.resolved`), with the
message "driver sources not found under .build/checkouts — has the .build
layout moved, or is this running outside `swift test`?". A missing checkout
is a red test, never a skip and never a silent fallback to a hand list.

**A6. Import and connect regexes** (F, G), both with `.simple` boundaries,
both run on stripped text:

- `driverImport`:
  `^(@testable\s+)?import\s+((struct|class|enum|protocol|typealias|func|var|let|actor|macro)\s+)?(MongoKitten|MongoKittenCore|MongoCore|MongoClient|BSON|Meow)\b`
  (adds the `import <kind> Module.Symbol` form and `MongoKittenCore`,
  which the committed list omitted).
- `directConnect`:
  `\b(MongoDatabase|MongoCluster|MongoConnection|MongoSingleConnectionPool)\b\s*(\.\s*(lazyC|c)onnect\b|\()`
  — matches `MongoDatabase.connect(`, `.lazyConnect(`, `MongoCluster(` on
  its own line with `connectingTo:`/`lazyConnectingTo:` wrapped below, and
  the two lower-level entry points. Keep the self-exclusion of
  `DriverBoundaryTests.swift` (its regex literals are not string literals,
  so the stripper does not blank them).

**A7. Run the mutant table** (Test Strategy) with `swift test --skip-build
--filter DriverBoundaryTests` after one `swift build --build-tests`;
revert each with `git checkout -- Sources Tests && rm -rf
Sources/CumulusData/Sub`. Then run the symbol-graph oracle once.

**A8. Edit ADR 0015.** Line 26: replace "(and is permitted under
`Sources/CumulusQueue/`, ADR 0003)" with "(and is permitted under
`Sources/CumulusQueue/` by #109's criterion 2 — ADR 0003 makes the queue
Mongo-backed but does not name the driver)". Line 27: replace "import
`CumulusData` only" with "import no driver module". Replace lines 31–35
verbatim with:

```markdown
Pinned by `DriverBoundaryTests` (`Tests/CumulusDataTests/
DriverBoundaryTests.swift`), a textual scan of the source tree with
comments and string literals blanked: the import scan (any `import`
form, any driver module — `MongoKitten`, `MongoKittenCore`, `MongoCore`,
`MongoClient`, `BSON`, `Meow`), the `@_exported` scan, the test-connect
scan (`connect`/`lazyConnect` on `MongoDatabase`, `MongoCluster`,
`MongoConnection`, `MongoSingleConnectionPool`), and the public-surface
allowlist — exactly the two rows above. The surface scan bounds every
`public`/`open` declaration wherever it starts on a line, joins wrapped
signatures, and walks `public protocol` requirements, `public enum` cases
and `public extension` members; the driver identifiers it looks for are
derived at test time from the top-level public types of the driver
modules checked out under `.build/checkouts` (plus the `Mongo*`/`BSON*`
families), so a driver upgrade cannot stale the list. A new hit fails the
test and requires a further record extending 0013 §12, not an allowlist
edit.

What the scan does not see, stated so nobody relies on it: (1) it is
textual — a declaration wrapped at a point that is neither inside brackets
nor at one of the joiner tokens the test lists is scanned only up to the
wrap; (2) macro-generated members are not source text — `@Model`/
`@Embedded` are covered by the hand inventory of `Sources/CumulusDataMacros`
above and by `CumulusDataMacrosTests`' expansion pins, not by this scan;
(3) types reached through MongoKitten's `@_exported import NIO`
(`EventLoopGroup`, `ByteBuffer`) are not driver types and are not scanned;
(4) it over-approximates — a `public` member of an internal type is
reported although unreachable, and the fix is to drop the modifier.
Laundering a driver type through an alias is closed by the compiler, not
the scan: swiftc refuses a public declaration whose signature uses an
internal or package typealias ("function cannot be declared public because
its result uses an internal type", 6.4), and a `public typealias` of a
driver type is itself a hit.
```

**A9. PR body.** Delete the "Known blind spot" bullet. Add under "What this
does": the review-round table (shape → mutant → red), the sentence
"`.swift-format` has `respectsExistingLineBreaks: true`, so no layout claim
is made; the mutant table is the evidence", the oracle output, and the
step-A7 revert commands. State the `bin/check` result again.

**A10.** Re-run `bin/check`. Optionally re-run `swift test --filter
DriverBoundaryTests` in a `swift:6.2-noble` container (the stripper and
`.wordBoundaryKind(.simple)` are pure `_StringProcessing`; the checkout
path is the same on both platforms) — the one platform difference is
case-sensitive path prefixes, already covered in round 1.

## Test Strategy (delta)

The four `@Test` names are unchanged; `bin/check` runs them as before
(~0.4 s wall for the surface case on the prototype, including reading the
driver's ~150 source files). All probes below were run this round against
a scratch prototype of the A1–A6 rules (planner's probe, not committed);
the implementer re-runs them against the real suite and pastes the table
in the PR body. "Expected" is the *extra* hit beyond the two allowlisted
rows (the assertion is set equality, so any extra row is red).

| Shape | Mutant (append to `Sources/CumulusData/Query.swift` unless noted) | Expected extra hit |
|---|---|---|
| A | `extension Query { public func rawA() -> Document { filter } }` | `Query.swift: public func rawA() -> Document` |
| B1 | `extension Query {`/`    @discardableResult public func rawB() -> Document { filter }`/`}` | `public func rawB() -> Document` |
| B2 | `open class LeakB {`/`    open func doc() -> Document? { nil }`/`}` | `open func doc() -> Document?` |
| C | in `DatabaseError.swift`, after `case unreachable(…)`: `case rawC(Document)` | `DatabaseError.swift: case rawC(Document)` |
| D | `extension Query {`/`    public func builderD() -> FindQueryBuilder { fatalError() }`/`    public var serverErrorD: MongoServerError? { nil }`/`}` | both lines, two hits |
| E | new file `Sources/CumulusData/Sub/Leak.swift`: `import MongoKitten` / `public func leakE() -> Document { [:] }` | `Leak.swift: public func leakE() -> Document` |
| F | in `Sources/CumulusFixtures/CumulusFixtures.swift`: `import struct MongoKitten.Document` | case 1 red naming that path (and a second run with `import MongoKittenCore`) |
| G | in `FixtureModelTests.swift`: `_ = try MongoDatabase.lazyConnect(to: TestDatabase.url)`; second run: `_ = try MongoCluster(` / `    lazyConnectingTo: ConnectionSettings(TestDatabase.url))` | case 4 red naming `FixtureModelTests.swift:<line>` both times |
| I | `extension Query {`/`    public func findI()`/`        async throws -> Document`/`    {`/`        filter`/`    }`/`}` | `public func findI() async throws -> Document` |
| I2 | `extension Query {`/`    public var docI2:`/`        Document { filter }`/`}` | `public var docI2: Document` |
| J | `public extension Query { func rawJ() -> Document { filter } }` | `func rawJ() -> Document` |
| K | in `Model.swift`, first line of `public protocol Model … {`: `func rawK() -> Document` | `Model.swift: func rawK() -> Document` |
| L | `extension Query { public subscript(rawL key: String) -> Primitive? { nil } }` | `public subscript(rawL key: String) -> Primitive?` |
| M | `extension Query { public func qualified() -> MongoKitten.Document { filter } }` | `public func qualified() -> MongoKitten.Document` — **this one is missed if any regex still uses default `\b`** |
| N (negative control — must stay **green**) | `extension Query {`/`    func open() -> Document { filter }`/`    public func bodyOnly() -> Int { let d: Document = [:]; return d.count }`/`    public static let word = "Document"`/`    /// A doc comment mentioning Document and MongoDatabase.`/`    public func commented() -> Int { 1 }`/`    /* block Document */ public func blocked() -> Int { 2 }`/`    enum Inner { case raw(Document) }`/`}` | no extra hit (four new public declarations scanned, zero hits) |

Round 1's three probes (a, b, c) stay in the table as A, F-plain and K.
Also run the vacuity probe once: temporarily rename
`.build/checkouts/MongoKitten` → the surface case must fail with the
"has the .build layout moved" message, not pass; rename it back.

**Oracle (once, PR body):** `swift package dump-symbol-graph
--minimum-access-level public` (≈ 55 s, writes `.build/out/symbolgraph/`),
then list every `CumulusData.symbols.json` symbol whose
`declarationFragments[].preciseIdentifier` starts with `s:11MongoKitten`,
`s:4BSON`, `s:9MongoCore`, `s:11MongoClient` or `s:15MongoKittenCore`
(mangled module names are length-prefixed — `MongoKitten` is 11
characters; a wrong length silently drops `mongo`). Expected: exactly
`typealias ObjectID = ObjectId` and `let mongo: MongoDatabase`, i.e. the
scanner and the compiler agree. Delete `.build/out` afterwards or leave it
— it is untracked.

**Existing tests/goldens:** none change. `FixtureModelTests` is untouched
this round. Not a regression: the four test names and the allowlist are
identical; only the helpers behind them widen.

## Non-Goals (delta)

- **Running `dump-symbol-graph` inside the test or `bin/check`** — 54 s,
  whole-package, no per-target flag (numbers above). It is the oracle, not
  the gate.
- **SwiftParser/swift-syntax in `CumulusDataTests`** — needs an ADR;
  CLAUDE.md pins swift-syntax to the macro target.
- **A hand-maintained identifier list** as the primary mechanism — the
  derived set replaces it; do not add "just these few" names on top.
- **Scanning NIO types** reachable through MongoKitten's re-export — not
  driver types under §12.
- **Skipping (rather than failing) when `.build/checkouts` is absent** —
  a skip is a vacuous pass for a policy test.
- **Extending the connect scan to `Sources/CumulusData`** — that is where
  the framework's own connect lives.
- **Editing ADR 0013** or the PRD line again.
- **Making the scanner a general Swift tokenizer** (backtick identifiers,
  `#if` blocks, interpolations inside strings are blanked wholesale) — the
  mutant table is the contract; new shapes get new mutants, not a parser.

## Risks (delta)

- **`.build/checkouts` layout.** Same assumption `CompileFailTests` makes
  about `.build/debug`; guarded by `#require` with a message. Running the
  suite from Xcode (DerivedData) fails loudly rather than silently, exactly
  as `CompileFailTests` does today.
- **Driver-name collisions with future Cumulus API.** The derived set
  contains generic names (`Sort`, `Count`, `Limit`, `Projection`,
  `Binary`, `Timestamp`, …). Cumulus's *own* public nominals are subtracted
  automatically, so declaring `public struct Projection` is safe; a
  third-party or stdlib type with one of these names in a public CumulusData
  signature would be a false hit that fails loudly and needs a decision
  (there is none today).
- **Regex `\b` semantics** — shape M. Any new regex added later without
  `.wordBoundaryKind(.simple)` reopens it; the comment in A2 is the
  tripwire.
- **swift-format on the new helper code** — the joiner regexes are long;
  keep them as `#/…/#` literals or `try! Regex(String)` built from a
  joined array so the 110-column limit holds without hand-alignment.

## Complexity Assessment (delta)

**medium — disagrees with the `complexity:low` label.** Round 1 was low
and is done. The delta is a ~150-line rewrite of the scanner's helpers
(stripper, declaration bounder with body walks, checkout-derived identifier
set), fifteen mutant runs plus a vacuity probe and an oracle run, and two
ADR paragraphs. Every rule is specified and prototype-verified above, so
the implementer verifies rather than designs, but it is no longer a
one-file, one-afternoon change.

---

# Amendment (review round 2, PR #145)

Round 1's amendment is **committed on this branch** (`48aa636` "Harden the
driver-boundary scan against review round 1's evasions"; reviewer notes in
`88918e3`): the stripper, the declaration bounder with body walks, the
checkout-derived identifier set, `.wordBoundaryKind(.simple)` everywhere,
the widened import/connect regexes, the ADR 0015 paragraphs and the PR-body
mutant table all exist. **Do not redo them.** This amendment is a delta on
`48aa636`, addressing round 2's four Should Fix items and its nits
(`/private/tmp/…/scratchpad/review-pr-145-round2.md`, also PR #145's
second review comment). Everything above this line stays as the record of
rounds 1–2; where a section below restates an earlier one, this amendment
wins.

The user's decision on the findings is settled: **fix** Should Fix 1 and 2;
**document, do not fix** Should Fix 3 and 4 (they become named residual
gaps in ADR 0015 and the PR body); fold in the cheap nits; document the
two scanner-shape nits as residual rather than widening the scanner.

## Understanding (delta)

Four findings, no blocking item, all four acceptance criteria re-verified
by the reviewer as met on the tree. What each one is, and what this plan
does with it:

1. **Import scan is narrower than criterion 2's own grep.** `driverImport`
   is anchored `^(@testable\s+)?import\s+` (`DriverBoundaryTests.swift:172`),
   so `@preconcurrency import MongoKitten`, `public import MongoKitten`
   and `@_spi(Foo) import MongoKitten` in `CumulusFixtures` pass. The
   first is the shape a strict-concurrency codebase is most likely to
   write. **Fixed** by replacing the optional `@testable` group with the
   attribute-or-access-modifier prefix group `restrictedMember` already
   uses (`:220`), repeated zero or more times.

2. **String blanking leaves a trailing `=` joiner — a confirmed false
   positive.** `strip` blanks a whole literal to spaces, so
   `public static let probeName = "x"` becomes `public static let probeName
   =`, which ends in a trailing joiner, so the *next* statement (`static
   let probeDoc: Document = [:]`) is glued on and the set-equality assertion
   goes red on legal, boundary-respecting code. **Fixed** by blanking a
   literal's *contents* only and keeping its delimiters, so the stripped
   line reads `= " "` and the statement ends at the newline. Prototyped
   this round (planner's scratch copy of the committed scanner, same code
   path): the reviewer's pair goes green; the multi-line `"""` and raw
   `#"…"#` / `##"…"##` variants of the same pair also go green (before the
   patch a multi-line literal's opening line ended in `=` too, so it had
   the same defect); an unterminated single-line literal leaves a lone `"`
   that no regex reacts to; every shape A–M plus the reviewer's R10/R17
   still goes red with the identical hit string; the negative control N
   stays green; the real tree still yields exactly the two allowlist rows;
   the import and connect scans are unaffected (`let s = "import
   MongoKitten"` stays green — contents are still blanked). The only
   visible change: a hit whose declaration contains a string literal now
   prints it as `" "` (contents collapsed to one space) instead of the
   text before the literal — cosmetic, and neither allowlist row has one.

3. **Extension headers and conformances are never consulted** (`extension
   Document { public func … }` bounds to `public func …`, which names no
   driver type; `extension Database: Primitive {}` carries no access
   modifier at all). **Documented, not fixed**: neither exists in the tree
   today (grepped: no `extension <driver type>` header and no conformance
   to a `Primitive`/`PrimitiveEncodable`/`Mongo*`/`BSON*` protocol under
   `Sources/CumulusData`), and both are visible to the compiler-backed
   oracle the PR records — probed this round with both mutants appended to
   `Query.swift` (48 s, reverted, tree clean): `dump-symbol-graph` wrote a
   `CumulusData@BSON.symbols.json` that does not exist on the clean tree
   (containing `swift.extension | Document` and `Document.cumulusProbeR4()`
   — `Document` is a BSON type, so the file is `@BSON`, not
   `@MongoKitten`), and `CumulusData.symbols.json` gained the relationship
   `conformsTo: s:11CumulusData8DatabaseV -> s:4BSON18PrimitiveEncodableP`.
   Note the PR body's current oracle recipe (declaration fragments with a
   driver `preciseIdentifier`) sees the extension (`extension Document`
   has a BSON fragment) but would **not** see a conformance to a
   requirement-less protocol such as `Primitive`; the recipe needs the
   relationship query as well (step B7).

4. **`MongoCluster.init(connectingTo:)` evades the connect scan** (`.init(`
   is neither `.connect` nor a bare `(`). **Documented, not fixed**: the
   backstop is a bare-name grep — under `Tests/`, `Sources/CumulusTesting`
   and `Sources/CumulusFixtures` the only mention of `MongoDatabase`,
   `MongoCluster`, `MongoConnection` or `MongoSingleConnectionPool` outside
   the scanner itself is the pool cast at `DatabaseTests.swift:95`
   (`as? MongoCluster`), which is not a connect.

Nits: (a) the PR body says every scan has a vacuity guard, but
`nothingReExportsTheDriver` (`:372–380`) has none — **add the guard** (one
`#expect(files.contains(…))` line, the same idiom the other three cases
use; cheaper and more honest than softening a true-for-three-of-four
sentence, and it is the memory rule "gate on the relied-on fact");
(b) `struct Scanner` shadows `Foundation.Scanner` — **rename to
`DriverScanner`** (three call sites, no behaviour change); (c) R6 (a
nested `enum` inside a `public extension` without its own modifier is
bounded at its header, so its cases are not walked) and R8 (`public` on a
line by itself, `func … -> Document` on the next) — **documented as
residual** in ADR 0015 gap (1); the reviewer's "add `public|open` to
`trailingJoiner`" is not taken (user's decision: do not expand the
scanner for them). The proportionality nit is acknowledged in the PR
body, not acted on: the mutant table stays the contract, and residual
gaps are recorded rather than chased with a fifth pass.

One harness observation worth a line in the test (not a code change): if
the derived name set were ever empty, `\b(Mongo\w*|BSON\w*|)\b` has an
empty alternative and matches *everywhere* — the planner's scratch harness
hit exactly this when its package root was wrong. The committed test is
protected only because the `#require(names.count >= 100)` gate runs
**before** the regex is built (`:398–403`). Keep that order; add the
comment.

## ADR Coverage (delta)

Unchanged: no new app-developer API. ADR 0015 is still new on this
unmerged branch and is edited in place (round 1's reasoning); its status
date stays the merge date. Gaps (5) and (6) below are the only additions
to what it promises, and both narrow the guarantee rather than widen the
API.

## Files to Touch (delta)

- `Tests/CumulusDataTests/DriverBoundaryTests.swift` — four edits, no new
  cases, the four `@Test` names and the two-row allowlist unchanged:
  (1) `strip` keeps string-literal delimiters (new static helper
  `stringDelimiters(_:from:to:)`, one changed `blank` range); (2)
  `driverImport` gains the attribute/access-modifier prefix group; (3)
  `struct Scanner` → `struct DriverScanner` (declaration + the three
  `Scanner()` call sites at `:360`, `:396`, `:432`); (4)
  `nothingReExportsTheDriver` gets the `files.contains` guard. Plus the
  two doc-comment touches (file header line 6 "string literals blanked" →
  "string-literal contents blanked, delimiters kept"; the gate-order
  comment above the `driverIdentifier` build).
- `docs/adr/0015-driver-boundary-inventory-and-fallback.md` — the
  "Pinned by" paragraph (lines 32–47): one clause on import forms; the
  "What the scan does not see" paragraph (lines 49–63): replaced verbatim
  (step B6) to add gaps (5) and (6) and the R6/R8 parenthetical to (1).
- `<scratchpad>/pr-145-body.md` — **new, outside the repo**: the full
  proposed PR body with the edits in step B7 applied, for the orchestrator
  to put on GitHub. The implementer does not touch GitHub.
- `docs/plans/issue-109.md` — this amendment (already written).

**Not touched:** `Sources/**`, `Package.swift`,
`Tests/CumulusFixturesTests/FixtureModelTests.swift`, `docs/PRD.md`,
`docs/issues/m1/README.md` (already ticked, no new box — no follow-up
issue is filed for the residual gaps; they are recorded, not scheduled),
ADR 0013.

## Order of Operations (delta — steps B1–B8 are new; 0–6 and A1–A10 are done in `1f1ec7b`/`48aa636`)

**B1. Keep string delimiters when blanking** (`strip`, `:78–80`). Replace
`blank(index..<end)` in the string-literal branch with

```swift
let (open, close) = Self.stringDelimiters(scalars, from: index, to: end)
blank((index + open)..<(end - close))
```

and add, next to `stringLiteralEnd`:

```swift
/// Lengths of the opening and closing delimiters of the literal that
/// spans `start..<end` — `#`s plus `"` or `"""`. `close` is 0 when the
/// literal ran to a newline or end of input without closing.
static func stringDelimiters(
    _ s: [Unicode.Scalar], from start: Int, to end: Int
) -> (open: Int, close: Int)
```

Logic (prototype-verified): count leading `#`s from `start`; `quotes` is 3
if the next three scalars are `"""`, else 1; `open = hashes + quotes`;
`closing = "\"" × quotes + "#" × hashes`; `close = closing.count` iff
`end - closing.count >= start + open` and the scalars in
`(end - closing.count)..<end` equal `closing`, else 0. Update the `strip`
doc comment (`:57–59`) and the file header (`:6`) to say contents are
blanked and delimiters kept. Do **not** touch `stringLiteralEnd` or
`interpolationEnd` — interpolations are still blanked wholesale as part of
the contents.

**B2. Widen `driverImport`** (`:171–173`):

```swift
let driverImport = DriverBoundaryTests.regex(
    #"^(?:(?:@\w+(?:\([^)]*\))?|public|package|internal|fileprivate|private)\s+)*import\s+"#
        + #"((struct|class|enum|protocol|typealias|func|var|let|actor|macro)\s+)?"#
        + #"(MongoKitten|MongoKittenCore|MongoCore|MongoClient|BSON|Meow)\b"#)
```

`@testable` is covered by `@\w+`; `@_spi(Foo)` by the optional `(…)`
group; `@_exported import` is now also an import-scan hit outside
CumulusData/Queue (the `@_exported` scan still covers it inside). The scan
still runs on trimmed stripped lines, so `^` is the trimmed line start.

**B3. Rename** `struct Scanner` → `struct DriverScanner`; update the doc
comment and the three `Scanner()` call sites. Nothing else refers to it.

**B4. Guard `nothingReExportsTheDriver`**: bind `let files =
Self.swiftFiles(under: "Sources")` and add
`#expect(files.contains("Sources/CumulusData/Database.swift"))` before
the loop, exactly as `driverImportsStayInsideCumulusDataAndQueue` does.
Add the one-line gate-order comment above `let driverIdentifier` in the
surface case ("built after the `#require` above: an empty name set would
make an empty alternative that matches everywhere").

**B5. Run the round-2 mutant table** (Test Strategy) with `swift test
--skip-build --filter DriverBoundaryTests` after one `swift build
--build-tests`; revert each with `git checkout -- Sources Tests`. Then
re-run the full A–N table from round 1 (same commands; expected hits are
unchanged) and paste both tables in the PR body. Then the oracle probe for
R4/R5 (script the planner used is at `<scratchpad>/oracle-probe.sh`:
append the two mutants to `Query.swift`, `rm -rf .build/out/symbolgraph`
(**round-3 correction:** that command is incomplete — SwiftPM copies the
graph from the per-target `.build/out/Products/Debug/*/CumulusData.symbolgraphs/`,
where a stale extension file survives; run `rm -rf .build/out/symbolgraph
.build/out/Products/Debug/*/CumulusData.symbolgraphs` as the PR body's
"Oracle" section records),
`swift package dump-symbol-graph --minimum-access-level public`, revert,
list `CumulusData@*.symbols.json`, then `jq` the `conformsTo`
relationships whose `.target` matches
`^s:(4BSON|11MongoKitten|9MongoCore|11MongoClient|15MongoKittenCore)`).
Expected: `CumulusData@BSON.symbols.json` appears with `extension
Document` / `Document.cumulusProbeR4()`, and the relationship
`s:11CumulusData8DatabaseV -> s:4BSON18PrimitiveEncodableP`. (R5 as the
reviewer wrote it — `extension Database: Primitive {}` — does not compile,
which is fine for the scan mutant but not for the oracle; the oracle
mutant is `extension Database: PrimitiveEncodable { public func
encodePrimitive() throws -> Primitive { "r5" } }`.) `git status --short`
must be clean afterwards; `.build/out` is untracked.

**B6. Edit ADR 0015.** In the "Pinned by" paragraph, replace "the import
scan (any `import` form, any driver module —" with "the import scan (any
`import` form — `import <kind> Module.Symbol`, `@testable`,
`@preconcurrency`, `@_spi(…)`, `public`/`package import` — any driver
module —". Replace the whole "What the scan does not see …" paragraph
(from "What the scan does not see" through "is itself a hit.") verbatim
with:

```markdown
What the scan does not see, stated so nobody relies on it: (1) it is
textual — a declaration wrapped at a point that is neither inside brackets
nor at one of the joiner tokens the test lists (a bare `public` on a line
of its own included) is scanned only up to the wrap, and a type nested in
a `public extension` without its own modifier (`public extension Query {
enum Raw { case d(Document) } }`) is bounded at its header, so its cases
are not walked; (2) macro-generated members are not source text —
`@Model`/`@Embedded` are covered by the hand inventory of
`Sources/CumulusDataMacros` above and by `CumulusDataMacrosTests`'
expansion pins, not by this scan; (3) types reached through MongoKitten's
`@_exported import NIO` (`EventLoopGroup`, `ByteBuffer`) are not driver
types and are not scanned; (4) it over-approximates — a `public` member of
an internal type is reported although unreachable, and the fix is to drop
the modifier; (5) extension headers are not consulted, only the
declarations inside them — a public member added to a driver type
(`extension Document { public func … }`) bounds to `public func …`, which
names no driver type, and a conformance of a Cumulus type to a driver
protocol (`extension Database: Primitive {}`) carries no access modifier
at all, so neither is reported. Neither exists in the tree today, and
both are visible to the compiler-backed oracle #145 records: `swift
package dump-symbol-graph` emits a `CumulusData@BSON` (or `@MongoKitten`)
symbol file for the former and a `conformsTo` relationship whose target
is a mangled driver name (`s:4BSON…`, `s:11MongoKitten…`) for the latter.
The oracle, re-run at the next audit, is the backstop for this gap;
(6) the test-connect scan matches the call spellings — `MongoDatabase
.connect(`, `.lazyConnect(`, `MongoCluster(` and the two lower-level
types — but not the explicit `MongoCluster.init(connectingTo:)` spelling.
Accepted because that spelling is not one anyone writes for a top-level
call, and a bare driver connection-type name in a test file other than
`DatabaseTests`' pool cast is what the audit's grep looks for.
Laundering a driver type through an alias is closed by the compiler, not
the scan: swiftc refuses a public declaration whose signature uses an
internal or package typealias ("function cannot be declared public because
its result uses an internal type", 6.4), and a `public typealias` of a
driver type is itself a hit.
```

**B7. Write the proposed PR body** to `<scratchpad>/pr-145-body.md`
(start from the current body, `gh pr view 145 --json body -q .body`),
applying exactly these edits — the orchestrator applies the file to
GitHub:

1. First "What this does" bullet, the import sentence: after "That covers
   every `import` form (`import struct MongoKitten.Document` included)"
   add ", attributed and access-level imports (`@preconcurrency`,
   `@testable`, `@_spi(…)`, `public`/`package import`) included (round
   2)".
2. Keep "Each scan checks that it actually visited known files …" — it is
   true after B4; append "(round 2: the `@_exported` scan gained its
   guard)".
3. Under "How the scan works", add a bullet: "String literals are blanked
   to their delimiters (`"x"` → `" "`), not to whitespace, so a public
   string constant directly above an internal `Document`-typed member is
   no longer joined onto it by the trailing `=` (round 2; was a false
   positive)."
4. ADR 0015 bullet "lists what it does not see": extend to "… it
   over-reports `public` members of internal types, it does not consult
   extension headers (public members added to a driver type, conformances
   of Cumulus types to driver protocols), and the connect scan does not
   match the `.init(connectingTo:)` spelling."
5. New section `### Mutant table (review round 2)` with the rows from
   Test Strategy below (R1–R3 plus the compound and `package` forms red;
   R7 and its multi-line/raw variants green; the eight import negatives
   green), followed by one line: "A–M and N from the round-1 table were
   re-run unchanged after the string-delimiter change: identical hit
   strings, N still green."
6. New section `### Residual gaps accepted (review round 2)` — a table:
   R4 `extension Document { public func … }` and R5 `extension Database:
   Primitive {}` → not reported; backstop: the symbol-graph oracle (paste
   the B5 probe output: the `@BSON` file and the `conformsTo` line); R6
   nested `enum` in a `public extension` → ADR 0015 gap (1); R8 `public`⏎
   `func` → ADR 0015 gap (1); R9 `MongoCluster.init(connectingTo:)` → ADR
   0015 gap (6), backstop: bare-name grep (paste the grep and its single
   `DatabaseTests.swift:95` hit). One sentence acknowledging the
   proportionality nit: the mutant table is the contract and residual
   gaps are recorded here and in ADR 0015 rather than chased with more
   scanner passes.
7. "### Oracle": extend the recipe with "also list every
   `CumulusData@<driver module>.symbols.json` file (none on the clean tree)
   and every `conformsTo` relationship whose target starts with a driver
   module's mangled prefix (none on the clean tree)". Keep the existing
   two-symbol output.
8. "## Gate": replace the round-2 sentence with the round-3 `bin/check`
   result (and keep the earlier rounds' results in the same sentence).
   Keep the attribution footer.

**B8.** `swift format lint --strict Tests/CumulusDataTests/DriverBoundaryTests.swift`,
then `bin/check`; state the result in the PR body (edit 8). No container
run needed this round: the changes are pure `_StringProcessing`/Foundation
and touch nothing platform-sensitive.

## Test Strategy (delta)

Same four `@Test` cases, same allowlist, same `bin/check` cost (the
delimiter change adds no pass; the prototype's whole-tree scan is
unchanged in speed). Run with `swift test --skip-build --filter
DriverBoundaryTests` after one `swift build --build-tests`; revert each
mutant with `git checkout -- Sources Tests`. All rows below were run this
round against the prototype (planner's scratch copy of the committed
scanner with B1–B3 applied); the implementer re-runs them against the real
suite and pastes the table in the PR body.

| Shape | Mutant (in `Sources/CumulusFixtures/CumulusFixtures.swift` unless noted) | Expected |
|---|---|---|
| R1 | `@preconcurrency import MongoKitten` | import case **red** naming `Sources/CumulusFixtures/CumulusFixtures.swift:<line>` |
| R2 | `public import MongoKitten` | red, same path |
| R2b | `package import MongoKittenCore` | red, same path |
| R3 | `@_spi(Foo) import MongoKitten` | red, same path |
| R3b | `@preconcurrency @_spi(X) import MongoKitten` | red, same path |
| R3c | `public import struct MongoKitten.Document` | red, same path (access-level + kind form together) |
| N-imp (negative control, must stay **green**) | in the same file: `import CumulusData` / `@preconcurrency import Vapor` / `public import Foundation` / `public import struct Foundation.Date` / `let s = "import MongoKitten"` (a string) / `// import MongoKitten` (a comment) | import case green — no violation |
| R7 (negative control, must stay **green**) | append to `Query.swift`: `extension Query {` / `    public static let probeName = "x"` / `    static let probeDoc: Document = [:]` / `}` | surface case green: hits == allowlist (the hit `public static let probeName = static let probeDoc: Document = [:]` from round 2 is gone) |
| R7-multi (green) | same, with `= """` / `  Document \(MongoDatabase.connect(x))` / `  """` as the first member's value | green |
| R7-raw (green) | same, with `= #"Document \#(x) "quoted""#` as the value; second run with `##"a"#b"##` | green both times |
| R7-pub (must be **red**, one hit) | `public extension Query {` / `    static let probeName = "x"` / `    static let probeDoc: Document = [:]` / `}` | exactly one extra hit, `static let probeDoc: Document = [:]` — proves the second member is still seen on its own when it *is* public |
| A–M, R10, R17 (regression) | the round-1 rows, unchanged | identical hit strings to the round-1 table |
| N (regression) | the round-1 negative control | green |
| Vacuity, `@_exported` case | temporarily change its `swiftFiles(under: "Sources")` to `"Source"` | red on the new `#expect(files.contains(…))`, not green |

**Documented-gap probes** (run once, results in the PR body, expected
**green** — these are the gaps ADR 0015 now names, not regressions):
R4 `extension Document { public func cumulusProbe() -> Int { 1 } }`,
R5 `extension Database: Primitive {}`, R6 `public extension Query { enum
RawX { case d(Document) } }`, R8 `public`⏎`func rawR8() -> Document {
filter }` in an extension, R9 `let c = try? MongoCluster.init(connectingTo:
ConnectionSettings(TestDatabase.url))` in `FixtureModelTests.swift`. Then
the B5 oracle probe for R4/R5.

**Existing tests/goldens:** none change; `FixtureModelTests` untouched.
Not a regression: the four names, the allowlist, and every round-1 mutant
result are identical; only the string-blanking shape, one regex prefix, a
type name and one guard line change.

## Non-Goals (delta)

- **Fixing Should Fix 3** (scanning `extension` headers for driver
  receivers or conformances) or **Should Fix 4** (matching
  `.init(connectingTo:)`) — user's decision: both are recorded as residual
  gaps (5) and (6) with the oracle / bare-name grep as backstops. Do not
  add the reviewer's "cheapest fix" header pass or the `|\.\s*init\s*\(`
  alternative.
- **Widening `trailingJoiner` with `public|open`** (R8) or **recursing
  into nested `enum` bodies of a `public extension`** (R6) — documented
  under gap (1) instead.
- **Blanking literals to a placeholder token** (`_`) instead of keeping
  delimiters — the delimiter form was the one prototyped; do not do both.
- **A fifth `@Test`** for string handling — the R7 rows in the mutant
  table are the proof; the suite's four cases are the contract.
- **Making the oracle a gate**, adding swift-syntax, or a hand identifier
  list — round-1 Non-Goals stand.
- **Filing a follow-up issue for the residual gaps** — they are accepted
  and recorded; a future driver-boundary change re-runs the oracle.
- **Editing ADR 0013**, the PRD line, or the m1 ledger again.

## Risks (delta)

- **`stringDelimiters` and the 110-column limit.** The closing-delimiter
  construction is one long expression; split it across `let` bindings
  rather than letting swift-format wrap a ternary. `swift format lint
  --strict` on the file is step B8's first command.
- **Empty-alternation hazard.** If anyone reorders the surface case so
  `driverIdentifier` is built before the `#require` on the name set, an
  empty set makes a regex that matches everything and every declaration
  becomes a hit. The B4 comment is the tripwire.
- **Oracle mutant compiles only in the `PrimitiveEncodable` form.** The
  reviewer's `extension Database: Primitive {}` does not build (that is
  fine for the scan probe, red/green is decided textually), so the B5
  oracle run uses the compiling form spelled out there.
- **`.build/out/symbolgraph` from the mutant run** contains the mutants'
  symbols until the next oracle run; it is untracked and never read by a
  test, but do not paste from a stale file — regenerate before quoting.

## Complexity Assessment (delta)

**low for this delta; the issue-level `complexity:medium` label stays
correct.** The round-2 delta is one ~15-line helper plus a changed blank
range, one regex prefix, a rename, a one-line guard, two ADR paragraph
edits and a PR-body rewrite, with every rule prototype-verified above
(13 red shapes and 4 green shapes re-run). The label describes the whole
issue, and round 1's amendment — the scanner rewrite — is what made it
medium; nothing here changes that verdict, so no relabel.

---

# Amendment (review round 3, PR #145)

Rounds 1 and 2 are **committed on this branch** (`1f1ec7b` round 1's
suite, `48aa636` the hardened scanner, `0fe5528` the round-2 fixes;
reviewer notes in `87bc35a`/`88918e3`/`f9e5498`). **Do not redo them.**
This amendment is a delta on `0fe5528`, addressing round 3's single Should
Fix (`<scratchpad>/review-pr-145-round3.md`, also PR #145's third review
comment; verdict ready-to-merge, nothing blocking). Everything above this
line stays as the record of rounds 1–3; where a section below restates an
earlier one, this amendment wins.

The user's decision is settled: **fix** the Should Fix. The two nits are
acknowledged, not fixed (Non-Goals). No residual gap ADR 0015 already lists
is reopened.

## Understanding (delta)

The test-connect scan (`testsConnectThroughTheFrameworkPath`,
`DriverBoundaryTests.swift:461–475`) runs `directConnect` (`:205–207`)
**per trimmed line** via `strippedLines` (`:470`). The regex already allows
`\s*` around the `.` — the intent to match `MongoDatabase`⏎`.connect(` is
in the pattern — but the receiver and `.connect(` land on different lines,
so the reviewer's mutant C2

```swift
let zzProbe = try? MongoDatabase
    .connect(to: "x")
```

appended to `Tests/CumulusFixturesTests/FixtureModelTests.swift` is
**green**. Its `.lazyConnect(` sibling is green for the same reason. This is
the layout swift-format produces when a long connect chain breaks before
the member, so it is a real evasion, not a curiosity, and it is not one of
ADR 0015's listed gaps (gap (1) is the *surface* bounder, gap (6) is the
`.init(connectingTo:)` spelling).

**Fix chosen: run `directConnect` over the whole stripped file and derive
the line from the match offset** (the reviewer's suggestion), with one
token of the regex tightened so the change alters *only* the `.connect`
form's behaviour:

- The `.connect`/`.lazyConnect` alternative keeps `\s*` on both sides of
  the dot and may now cross newlines — that is the wrap swift-format
  emits and Swift parses as member access.
- The bare-call alternative `\(` gets `[ \t]*` instead of sharing the
  leading `\s*`, so it stays **same-line** exactly as the committed per-line
  scan already required. Reason, probed this round on swiftc 6.4: a `(` on
  the line after a type name is **not** a call — `let a = Cluster`⏎
  `(connectingTo: 1)` fails with "expected member name or initializer call
  after type name" — so letting `\(` cross a newline would add nothing but
  a false positive (`let c: MongoDatabase`⏎`(a, b) = (1, 2)` was red in the
  prototype with a bare `\s*\(`, green with `[ \t]*\(`).

Prototype (`<scratchpad>/r4/proto2.swift`, the committed helpers
`:18–193` extracted verbatim plus the new loop) on the clean tree: 119
files visited, **zero** violations under both the old and the new scan;
C2 and C2-lazy red at the `MongoDatabase` line; G and G2 red at line 27
as before; C1 and C3 red as before; R9 still green (still gap (6)); the
negative shapes (driver name in a string, in a comment, in an `as?` cast,
in a type annotation) green.

What else this changes, checked:

- **G2 (`MongoCluster(`⏎`lazyConnectingTo: …`) is not redundant and does
  not change.** G2 was never a cross-line match: the `(` sits on the
  `MongoCluster` line and only the *arguments* wrap. Same hit, same line
  under the whole-text scan. There is no "split-across-lines handling" in
  the regex to remove; `\s*` was simply never exercised across a newline
  before now.
- **Self-exclusion of `DriverBoundaryTests.swift` still holds and is still
  wanted.** The prototype's whole-text scan of the test file itself finds
  nothing (its regex sources are raw string literals, which the stripper
  blanks — the round-1 A6 rationale "its regex literals are not string
  literals" is stale, the *exclusion* is not). Keep the `where file != …`
  clause unchanged; it costs nothing and protects against a future
  non-literal mention (e.g. a `///` example is blanked, an identifier is
  not).
- **Vacuity guard unchanged.** `#expect(files.contains(
  "Tests/CumulusDataTests/DatabaseTests.swift"))` at `:465` stays; the
  file list is not touched.
- **`strippedLines` stays** — the import scan (`:394`) and the `@_exported`
  scan (`:408`) still use it; only the connect loop moves to
  `strippedSource`, which is what the surface scan already uses (`:446`).
- **Reported line = the line of the type name**, not of `.connect`. That is
  the match start and the more useful of the two (it is the line the
  bare-name grep in ADR 0015 gap (6) finds too). State it in the doc
  comment.

## ADR Coverage (delta)

Unchanged: no new app-developer API. ADR 0015 is still new on this
unmerged branch and is edited in place (round 1's reasoning). One clause
is added to the "Pinned by" paragraph so it describes the whole-text scan;
gap (6) is **not** edited — it never said the scan was per-line and never
listed the wrap as a gap, so it stays accurate as written.

## Files to Touch (delta)

- `Tests/CumulusDataTests/DriverBoundaryTests.swift` — two edits, no new
  cases, the four `@Test` names unchanged: (1) `directConnect` (`:205–207`)
  regroups so `\s*` belongs to the dot alternative and `[ \t]*` to the
  `\(` alternative; (2) `testsConnectThroughTheFrameworkPath` (`:467–473`)
  scans `strippedSource(file)` with `matches(of:)` and computes the line
  from the newline count before `match.range.lowerBound`. Plus the doc
  comment on `directConnect` (new; it has none today).
- `docs/adr/0015-driver-boundary-inventory-and-fallback.md` — "Pinned by"
  paragraph, lines 38–40: one clause (step C3).
- `<scratchpad>/pr-145-body.md` — **outside the repo**: the PR body with
  the step-C4 edits applied, for the orchestrator to put on GitHub. The
  implementer does not touch GitHub.
- `docs/plans/issue-109.md` — this amendment (already written) and the
  round-3 correction note beside the round-2 oracle cleanup command
  (already written).

**Not touched:** `Sources/**`, `Package.swift`,
`Tests/CumulusFixturesTests/FixtureModelTests.swift` (mutants only, always
reverted), `docs/PRD.md`, `docs/issues/m1/README.md` (already ticked; no
follow-up issue is filed), ADR 0013, `stringDelimiters`/`stringLiteralEnd`,
the derived name set.

## Order of Operations (delta — steps C1–C6 are new; 0–6, A1–A10 and B1–B8 are done in `1f1ec7b`/`48aa636`/`0fe5528`)

**C1. Regroup `directConnect`** (`:205–207`) and give it a doc comment:

```swift
/// A driver connect entry point reached directly — `MongoDatabase` /
/// `MongoCluster` / `MongoConnection` / `MongoSingleConnectionPool`
/// followed by `.connect`/`.lazyConnect` (the dot may sit on the next
/// line, as swift-format wraps it) or by a same-line `(` (a `(` on the
/// next line is not a call in Swift). Run over whole-file text.
let directConnect = DriverBoundaryTests.regex(
    #"\b(MongoDatabase|MongoCluster|MongoConnection|MongoSingleConnectionPool)\b"#
        + #"(\s*\.\s*(lazyC|c)onnect\b|[ \t]*\()"#)
```

Only the second line's grouping changes (`\s*(\.\s*…|\()` →
`(\s*\.\s*…|[ \t]*\()`). `.wordBoundaryKind(.simple)` is still applied by
`regex(_:)`; do not add `^`/`$` anchors (the pattern has none today and
whole-text mode would make them line-insensitive).

**C2. Scan whole-file text in `testsConnectThroughTheFrameworkPath`**
(`:467–473`). Replace the inner loop with

```swift
let directConnect = DriverScanner().directConnect
var violations: [String] = []
for file in files where file != "Tests/CumulusDataTests/DriverBoundaryTests.swift" {
    let source = try Self.strippedSource(file)
    for match in source.matches(of: directConnect) {
        // Whole-text scan so a receiver wrapped above `.connect` is seen;
        // the reported line is the type name's.
        let line = source[..<match.range.lowerBound].count(where: { $0 == "\n" }) + 1
        violations.append("\(file):\(line)")
    }
}
#expect(violations.isEmpty, "direct driver connect: \(violations)")
```

`strip` keeps every newline (`blank` skips `\n`, `:67`), so the count is
the source line. `count(where:)` is stdlib since Swift 6.0 (tools-version
6.2 here) and was run in the `swift:6.2-noble` container this round;
`.filter { $0 == "\n" }.count` is an equivalent spelling, not needed. Nothing else in the case
changes: the `files` list, the `DatabaseTests.swift` guard, the
self-exclusion and the message are as committed.

**C3. Edit ADR 0015** "Pinned by" paragraph (`:38–40`). Replace

> the test-connect
> scan (`connect`/`lazyConnect` on `MongoDatabase`, `MongoCluster`,
> `MongoConnection`, `MongoSingleConnectionPool`), and

with

> the test-connect
> scan (`connect`/`lazyConnect` on `MongoDatabase`, `MongoCluster`,
> `MongoConnection`, `MongoSingleConnectionPool`, run over whole-file text
> so a receiver wrapped onto the line above `.connect` is still seen), and

Leave gap (6) (`:75–80`) and every other line as is.

**C4. Write `<scratchpad>/pr-145-body.md`** from the current body
(`gh pr view 145 --json body -q .body`; a copy is at
`<scratchpad>/pr-145-body-current.md`) with exactly these edits:

1. "What this does", the connect bullet (currently "No test connects
   through the driver directly. The scan covers `connect` and
   `lazyConnect` on …"): append "The connect scan runs over whole-file
   text, so a receiver wrapped onto the line above `.connect` (the
   swift-format layout) is caught (round 3)."
2. After the "### Mutant table (review round 2)" block and before
   "### Residual gaps accepted (review round 2)", add:

   ```markdown
   ### Mutant table (review round 3)
   Same procedure. Connect mutants are appended to `Tests/CumulusFixturesTests/FixtureModelTests.swift`.

   | Shape | Mutant | Result |
   |---|---|---|
   | C2: wrapped `.connect` (the reviewer's) | `let zzProbe = try? MongoDatabase` / `    .connect(to: "x")` | red (connect case): `Tests/CumulusFixturesTests/FixtureModelTests.swift:<n>` — the `MongoDatabase` line (before the fix: **green**) |
   | C2-lazy | the same with `.lazyConnect(to: "x")` | red, same line |
   | C2-dot | `MongoDatabase` / `    .` / `    connect(to: "x")` | red, same line |
   | C1, C3 (regression) | `MongoDatabase.lazyConnect(to: "x")`; `MongoSingleConnectionPool(x)` | red as in round 3's review |
   | G, G2 (regression) | the round-1 rows | red: `FixtureModelTests.swift:27` both, unchanged |
   | N-conn: negative control | `let a = "MongoDatabase\n.connect(x)"` (string), `// MongoDatabase` / `// .connect(x)` (comments), `let b = x as? MongoCluster`, `let c: MongoDatabase` / `(a, b) = (1, 2)` | **green** |
   | R9 (still gap (6)) | `MongoCluster.init(connectingTo: …)` | **green**, unchanged |
   | R7, R7-pub, A–M, N (regression) | the round-1 and round-2 rows | identical results |
   ```

   Fill `<n>` with the number the run prints.
3. "Gate" section: "round 3" → "round 4" (or whatever `bin/check` run this
   is), stating the result as before.

Nothing in "Residual gaps accepted" changes; R9's row and backstop stay.

**C5. Run the mutants** (Test Strategy) with `swift build --build-tests`
once, then `swift test --skip-build --filter DriverBoundaryTests` per
mutant, reverting with `git checkout -- Sources Tests`. The reviewer's
`<scratchpad>/mutants.sh` already scripts C1–C3 with the append-and-revert
loop; extend it with the C2-lazy, C2-dot and N-conn rows and re-run its
import/surface sections for the A–M regression. `git status --short` must
be clean afterwards.

**C6. Gate**: `swift format lint --strict
Tests/CumulusDataTests/DriverBoundaryTests.swift`, then `bin/check`;
record the result in the PR body's Gate section. Commit with an
imperative subject ("Scan whole-file text for direct driver connects"),
body naming M1 and the round-3 finding, the attribution trailer from the
session, and stage explicit paths (the plan, the test, the ADR).

## Test Strategy (delta)

Same four `@Test` cases, same allowlist, no measurable cost change (the
connect scan reads the same 119 files; `matches(of:)` over a whole file
replaces 119 per-line loops). Rows below were run this round against the
prototype (`<scratchpad>/r4/proto2.swift`, committed helpers extracted
verbatim); the implementer re-runs them against the real suite and pastes
the round-3 table in the PR body.

| Shape | Mutant (appended to `FixtureModelTests.swift` unless noted) | Expected |
|---|---|---|
| C2 | `let zzProbe = try? MongoDatabase` / `    .connect(to: "x")` | connect case **red**, `…/FixtureModelTests.swift:<line of MongoDatabase>` (63 when appended with a leading blank line) — was green |
| C2-lazy | same with `.lazyConnect(to: "x")` | red, same line — was green |
| C2-dot | `MongoDatabase` / `    .` / `    connect(to: "x")` | red, same line |
| C2-paren (documented, **green**) | `let zzProbe = try? MongoCluster` / `    (lazyConnectingTo: x)` | green — not a Swift call (swiftc 6.4: "expected member name or initializer call after type name"); the `[ \t]*\(` grouping is what keeps it green |
| G (regression) | insert at line 27: `_ = try MongoDatabase.lazyConnect(to: TestDatabase.url)` | red, `FixtureModelTests.swift:27` |
| G2 (regression) | insert at line 27: `_ = try MongoCluster(` / `    lazyConnectingTo: ConnectionSettings(TestDatabase.url))` | red, `FixtureModelTests.swift:27` |
| C1, C3 (regression) | `MongoDatabase.lazyConnect(to: "x")`; `MongoSingleConnectionPool(x)` | red, the appended line |
| N-conn (negative control, must stay **green**) | `let a = "MongoDatabase\n.connect(x)"` / `// MongoDatabase` / `// .connect(x)` / `let b = x as? MongoCluster` / `let c: MongoDatabase` / `(a, b) = (1, 2)` / `let d = 1` | green |
| R9 (gap (6), **green**) | `let c = try? MongoCluster.init(connectingTo: ConnectionSettings(TestDatabase.url))` | green, unchanged |
| R7 / R7-multi / R7-raw (green), R7-pub (red, one hit) | round-2 rows | unchanged |
| A–M (red), N (green) | round-1 rows | identical hit strings |
| Vacuity | change the connect case's `"Tests"` root to `"Test"` | red on `files.contains("Tests/CumulusDataTests/DatabaseTests.swift")` (rebuild needed; revert) |

Clean tree: 4/4 green. **Existing tests/goldens:** none change;
`FixtureModelTests` untouched. Not a regression: the four names, the
allowlist, and every earlier mutant result are identical; only the connect
loop's unit of text (file instead of line) and one regex grouping change.
No Mongo, no goldens, no generator involved.

## Non-Goals (delta)

- **The two round-3 nits — acknowledged, not fixed:** (a) `stringDelimiters`
  (`:151–170`) re-deriving the `#` count and `"""` test that
  `stringLiteralEnd` (`:122–127`) already computed; (b) generic words
  (`Out`, `Count`, `Match`, `Sort`, `Limit`, `Binary`, `Timestamp`, …) in
  the checkout-derived name set. Both are recorded here as accepted; the
  reviewer rated neither worth another round, ADR 0015 gap (4) already
  says the surface scan over-approximates, and the assertion message names
  the offending declaration. Do not refactor the literal helpers or filter
  the name set in this round.
- **Widening `directConnect`** to `.init(connectingTo:)` (gap (6), round-2
  decision stands), to `MongoCluster`⏎`(` (not a call), or to other driver
  entry points.
- **Extending the connect scan** to `Sources/CumulusData` (round-1
  Non-Goal) or dropping the self-exclusion of the test file.
- **Editing ADR 0015 gap (6)**, ADR 0013, the PRD line, or the m1 ledger.
- **Reopening any residual gap** ADR 0015 lists (1)–(6).
- **A fifth `@Test`** for wrapped connects — the mutant rows are the proof.

## Risks (delta)

- **Line numbers are the type name's line.** Round 1's PR-body rows
  reported the line of the whole single-line call, which is the same line;
  for wrapped calls the number points at `MongoDatabase`, not `.connect`.
  The doc comment in C2 says so; the implementer must not "correct" it to
  the dot's line, which would need a capture group and gains nothing.
- **`count(where:)` on Linux 6.2.** Verified this round in the
  `swift:6.2-noble` container (`swift -e` with the same expression prints
  the expected count), so no platform risk; the `filter` spelling in C2 is
  only there if a future toolchain pin drops below 6.0.
- **Regex grouping typo.** The regroup moves the outer `\s*` inside the
  first alternative; leaving it outside *and* adding `[ \t]*` would let
  `\(` cross a newline again (the N-conn2 false positive returns). The
  C2-paren row (must be green) is the tripwire.
- **swift-format on the new loop.** The `count(where:)` line is 85
  columns at its indentation — inside the 110 limit; `swift format lint
  --strict` is C6's first command.

## Complexity Assessment (delta)

**low for this delta; the issue-level `complexity:medium` label stays
correct.** One regex regrouping, a ~7-line loop change, a doc comment, one
ADR clause, a PR-body section and a dozen mutant re-runs, all
prototype-verified above. The label describes the whole issue, and round
1's scanner rewrite is what made it medium; nothing here changes that.
