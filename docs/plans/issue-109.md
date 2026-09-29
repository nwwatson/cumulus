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
