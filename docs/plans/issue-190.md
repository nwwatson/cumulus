# Issue #190: Chore: audit public type names against Foundation and Vapor (ADR 0023 Decision 4)

## Understanding

ADR 0023 Decision 4 says no public top-level type in CumulusData, CumulusCore
or CumulusView may reuse the name of a top-level type in Foundation or Vapor.
#139 fixed the two known offenders. This issue asks for three things: check
the rest of the public surface, pin the check so `bin/check` fails on a new
clash, and decide the `CumulusData.FieldPath` / MongoKitten `FieldPath` clash.

**The audit was run while planning (2026-11-17, master 38114e6). Result: no
public top-level type clashes with Foundation or Vapor on either platform.
No rename is needed, so the `/design-api` gate is not triggered.**

What was checked, and how:

- **The name list (48 names).** A column-0 scan of `Sources/CumulusData`,
  `Sources/CumulusCore`, `Sources/CumulusView` for `public`/`open`
  `struct|class|enum|protocol|actor|typealias`. It was cross-checked against
  `swift package dump-symbol-graph --minimum-access-level public` (every
  symbol with one path component and a type kind): identical sets. The only
  other top-level non-function symbols are the macros `Model(_:)` and
  `Embedded()`. A macro is not a type and is outside the rule; both share
  their name with a protocol that is on the list.
  - CumulusData (13): `Condition`, `Database`, `DatabaseConfiguration`,
    `DatabaseError`, `Embedded`, `FieldPath`, `Index`, `InsertFailed`,
    `Model`, `ModelNotFound`, `ObjectID`, `Query`, `SortDirection`.
  - CumulusCore (22): `BeforeFilter`, `Controller`, `Cumulus`, `Get`,
    `Group`, `Inflector`, `ParamConstraint`, `Rendered`, `RenderedText`,
    `RenderedXML`, `RequestLocal`, `RequestScope`, `Resources`, `Root`,
    `RouteBuilder`, `RouteContent`, `RouteDefinition`, `RouteEntry`,
    `RouteError`, `RouteList`, `RoutePath`, `RouteRegistrar`.
  - CumulusView (13): `HTMLBuffer`, `Layout`, `Layouts`, `RenderContext`,
    `SafeCSS`, `SafeHTML`, `Slot`, `Template`, `TextBuffer`, `TextTemplate`,
    `XMLBuffer`, `XMLMediaType`, `XMLTemplate`.
- **Foundation, macOS (Swift 6.4.2) and Linux (`swift:6.2-noble`, Swift
  6.2.4).** A file with `import Foundation` and one `typealias Probe_X = X`
  per name: all 48 report `cannot find type 'X' in scope` on both. Controls
  in the same file: `Predicate` and `SortOrder` resolve (so the probe sees
  Foundation), `Zzyzx` does not. On Linux the same holds with
  `FoundationNetworking`, `FoundationXML` and `Dispatch` also imported.
- **Vapor 4.122.1 (with everything it re-exports), both platforms.** A file
  with `import Vapor` only: all 48 are `cannot find type`; control `Request`
  resolves. Then the real shape: a file importing CumulusCore, CumulusData,
  CumulusView, Foundation and Vapor with a `private typealias _ProbeX = X`
  per name typechecks with `-swift-version 6 -warnings-as-errors`, exit 0, on
  macOS and inside a `swift:6.2-noble` container build of this commit.
- **Extra, outside the rule, also clean (macOS):** the same file with
  `Testing`, `VaporTesting` and `CumulusTesting` added, and with
  `CumulusAssets`, `CumulusQueue`, `CumulusMail` added.

**MongoKitten (7.16.3), both platforms: two clashes, not one.** With
`import MongoKitten` added, exactly two names fail with `'X' is ambiguous for
type lookup in this context`:

| Cumulus type | MongoKitten type |
|---|---|
| `CumulusData.FieldPath` | `MongoKittenCore.FieldPath` (`Sources/MongoKittenCore/FieldPath.swift:1`) |
| `CumulusCore.Group` (routes DSL) | `MongoKitten.Group` (aggregate stage, `Sources/MongoKitten/AggregateStage.swift:145`) |

`Group` is new information; the issue only knew about `FieldPath`. It is the
same class of clash and gets the same treatment.

**Recommendation for `FieldPath` (and `Group`): accept both in writing, do
not rename.** Reasons, all verified:

1. Apps do not write `FieldPath`. The `@Model`/`@Embedded` expansion already
   emits `CumulusData.FieldPath` module-qualified
   (`Sources/CumulusDataMacros/StoredProperties.swift:317`), so an `@Model`
   declared in a file that imports MongoKitten compiles. That is exercised
   today: `Tests/CumulusDataTests/ModelMacroTests.swift` imports MongoKitten
   and declares `@Model`/`@Embedded` types. Only a hand-written `Model`
   conformance spells the name, and only Cumulus's own tests do that.
2. An app imports MongoKitten only in `db.mongo` escape-hatch code (ADR 0013
   §12; ADR 0015 asks apps to keep that import small). Prose has exactly one
   such file, `prose-swift/app/importer/ImportDatabase.swift`; it writes
   `Model` and `Database`, neither of which clashes. A routes file
   (`Group(before:) { … }`, `prose-swift/app/config/routes.swift:26`) has no
   reason to import the driver.
3. Where the clash does bite, the diagnostic lists both candidates with
   their file paths, and `CumulusData.FieldPath` / `CumulusCore.Group`
   resolves it. Qualifying in a file that already opted into the driver is
   proportionate. The #139 rejection of "document the qualified name"
   applied to names every app file hits; these are hit by none today.
4. A rename is source-breaking, needs an ADR, and touches the macro, about
   15 uses in CumulusData and every macro-expansion expectation, for no
   Prose need.

The acceptance cannot go into ADR 0023 (accepted ADRs are never edited). It
is recorded in a new record, **ADR 0024**, which extends 0023 Decision 4 and
0013 §12. Approving this plan approves that decision. If the user instead
wants `FieldPath` or `Group` renamed, stop: that is `/design-api` and a
different issue.

**Pinning approach chosen: a source-scanning test that generates the
must-compile file, not a hand-kept fixture.** The acceptance criterion
allows either. A committed fixture needs a second test to prove it lists
every public type, and both would rest on the same scanner, so the committed
list adds a file to maintain and no safety. Instead the test scans the three
source directories, writes one probe file to a temp directory, and
typechecks it with the `CompileFailTests` harness. There is no list to keep
in sync: a new public top-level type is probed the next time the test runs.

## Milestone

M1. The Prose need is the one ADR 0023 names: Prose app files import
Foundation and Vapor next to Cumulus (34 and 27 files in `prose-swift`), so
a clashing public name breaks them with a diagnostic that does not mention
Cumulus. The issue is filed as an M1 follow-up from #139 and is on the M1
checklist (`docs/issues/m1/README.md`).

## ADR Coverage

No new API surface. Nothing is renamed and nothing public is added.

ADR 0023 Decision 4 (accepted) is the rule being audited. This issue adds a
docs-only record, `docs/adr/0024-public-type-names-audited.md`, status
"accepted · extends 0023 Decision 4 and 0013 §12 (supersedes neither)". It
is a record of an audit and of two accepted exceptions, the same kind of
record as ADR 0017 (#149); it does not need `/design-api`.

## Files to Touch

- `Tests/CumulusDataTests/PublicTypeNameTests.swift` — new. Suite "Public
  type names": the scanner, the generated must-compile probe beside
  Foundation and Vapor, and the MongoKitten exception pin.
- `docs/adr/0024-public-type-names-audited.md` — new. Audit method and
  result, the pin and its known gaps, the accepted `FieldPath` and `Group`
  clashes with reasons, and what to do when the test goes red.
- `Sources/CumulusData/FieldPath.swift` — doc comment only: one sentence
  saying a file that also imports MongoKitten must write
  `CumulusData.FieldPath` (ADR 0024).
- `Sources/CumulusCore/Routing/Group.swift` — doc comment only: the same
  sentence for `CumulusCore.Group`.
- `docs/issues/m1/README.md` — tick the `#190` box (line 144).
- `.claude/agent-memory/issue-planner/` — the planner's notes changed while
  planning; stage them with the plan (they are versioned on purpose).

Not touched: `Package.swift` (the new test file sits in the existing
`CumulusDataTests` target; nothing new goes under `CompileFail/`),
`Tests/CumulusDataTests/CompileFailTests.swift` (its `swiftcRuns`,
`typecheckArguments(for:)` and `swiftc(_:)` are already `static` and
internal), `Tests/CumulusDataTests/DriverBoundaryTests.swift` (its
`swiftFiles(under:)`, `strippedSource(_:)` and `regex(_:)` likewise), the
#139 fixture, ADR 0023.

## Order of Operations

0. Branch from current `origin/master`. Run `swift build --build-tests`
   once; a fresh worktree has no `.build`, and the new tests need it.

1. **Scanner.** In `PublicTypeNameTests.swift`, add
   `static func publicTopLevelTypeNames() throws -> [String]` (sorted,
   unique). For each of `Sources/CumulusCore`, `Sources/CumulusData`,
   `Sources/CumulusView`: `DriverBoundaryTests.swiftFiles(under:)`, then
   `DriverBoundaryTests.strippedSource(_:)` split on `"\n"`, and match each
   line against this pattern, taking capture 1:

   ```
   ^(?:@\w+(?:\([^)]*\))?\s+)*(?:public|open)\s+(?:(?:final|indirect|nonisolated)\s+)*(?:struct|class|enum|protocol|actor|typealias)\s+(\w+)
   ```

   Three things that are easy to get wrong:
   - Use `strippedSource`, **not** `strippedLines`. `strippedLines` trims
     leading whitespace, which would turn the nested `public struct Assets`
     (in `extension Application`) and `InsertFailed.Failure` into top-level
     names and fail the probe with `cannot find type`. Column 0 is the
     top-level test; swift-format (enforced by `bin/check`) keeps it true.
   - Build the regex inside the function with
     `DriverBoundaryTests.regex(_:)`. It sets `.wordBoundaryKind(.simple)`,
     and `Regex` is not `Sendable`, so it cannot be a `static let`.
   - Match on a `String`, not on the `Substring` from `split` (indexing the
     substring with a range from a `String(line)` match traps).

   Verify: a pure test (no swiftc) asserts the result contains `Condition`
   (struct), `SortDirection` (enum), `Model` (protocol), `ObjectID`
   (typealias), `RequestLocal` (`public final class`), `RouteBuilder`
   (attribute on the line above), `Rendered` and `Template`; and contains
   neither `Assets` nor `Failure`. A second pure test runs the pattern over
   a table of lines (see Test Strategy).

2. **Probe source.** Add
   `static func probeSource(imports: [String], names: [String]) -> String`:
   one `import X` line per module, a blank line, then
   `private typealias _Probe<Name> = <Name>` per name. This exact form was
   typechecked warning-free on 6.4.2 and 6.2.4; a typealias may name an
   unbound generic type (`Query`) or a protocol (`Model`).

3. **The Foundation/Vapor pin.** `@Test("every public top-level type name
   is spellable beside Foundation and Vapor",
   .enabled(if: CompileFailTests.swiftcRuns, "swiftc is not available"))`.
   Write the probe (imports `CumulusCore`, `CumulusData`, `CumulusView`,
   `Foundation`, `Vapor`) to
   `<temp>/cumulus-public-type-names-<UUID>/public-type-names.swift`
   (create the directory, `defer` its removal, as `expectCompileFailure`
   does for its control). Run
   `CompileFailTests.swiftc(CompileFailTests.typecheckArguments(for: file) + ["-warnings-as-errors"])`
   and `#expect(status == 0, …)`. The failure message must say what to do:
   a public type reuses a Foundation or Vapor name (ADR 0023 Decision 4) —
   rename it before merging — "or has the .build layout moved?", followed by
   swiftc's stderr, which names the type and both candidates.
   Verify: green on master.

4. **The MongoKitten exception pin.** A second gated test: same probe with
   `MongoKitten` added to the imports, no `-warnings-as-errors`. Collect
   every `'(\w+)' is ambiguous for type lookup in this context` from stderr
   into a set and `#expect(set == ["FieldPath", "Group"])`, with a message
   pointing at ADR 0024: a new name means a new record or a rename; a
   missing one means the ADR's list is stale. The wording is identical on
   6.4.2 and 6.2.4. Set equality cannot pass vacuously: a missing module
   yields an empty set.
   Verify: green on master.

5. **Mutants** (run, record in the PR body, revert with
   `git checkout -- Sources`; each needs `swift build --build-tests`):
   - Add `public struct IndexPath {}` to `Sources/CumulusView/Slot.swift`
     (Foundation declares `IndexPath` on both platforms; nothing in the repo
     writes it). Step 3's test must go red naming `'IndexPath' is ambiguous`.
   - Add `public struct PlaintextRenderer {}` there (a Vapor type; nothing
     in the repo writes it). Step 3's test must go red naming it.
   - Add `public struct Zzyzx {}` there. Both tests stay green (negative
     control: a new non-clashing type costs nothing).
   If a mutant breaks the package build instead of the test, pick another
   name nothing writes; do not weaken the test.

6. **ADR 0024.** Write `docs/adr/0024-public-type-names-audited.md`
   (confirm `0024` is still the next free number with `ls docs/adr`).
   Contents: the method and result from Understanding above (the 48 names,
   toolchains, Vapor 4.122.1, MongoKitten 7.16.3, date); the pin
   (`PublicTypeNameTests`, generated probe, why generated rather than
   committed); the accepted `FieldPath` and `Group` clashes with the four
   reasons and the qualified spellings; "when the test fails" (rename before
   merge — a rename of an existing type is `/design-api`; a new MongoKitten
   clash needs a record extending this one before the set in step 4 is
   widened); and the scanner's known gaps, stated up front: a declaration
   not at column 0 (inside `#if`; none exists in the three targets today),
   `public` alone on its own line, a backticked name, and macros (not types;
   out of the rule). Also state that the rule and the pin cover the three
   modules ADR 0023 names, not CumulusAssets/Queue/Mail/Testing, which were
   probed clean once and are not pinned. Do not name any issue as a future
   owner of work without checking it is open with `gh issue view`.

7. **Doc comments.** Add the one-sentence MongoKitten note to `FieldPath`
   and `Group`. No code change.

8. **Checklist.** Tick `#190` in `docs/issues/m1/README.md`.

9. **Gate.** `bin/check` (state the result in the PR body). Then the Linux
   proof, which `bin/check` does not run: with the work staged,

   ```
   git archive --format=tar "$(git write-tree)" > "$TMPDIR/cumulus-190.tar"
   docker run --rm -v "$TMPDIR/cumulus-190.tar":/src.tar:ro swift:6.2-noble bash -c \
     'mkdir -p /work/cumulus && cd /work/cumulus && tar xf /src.tar && swift test --filter "PublicTypeNameTests|CompileFailTests"'
   ```

   Neither suite needs MongoDB. Record the outcome in the PR body. A cold
   container build took about 160 s while planning.

10. Commit (subject imperative; body says M1), staging explicit paths
    including this plan and `.claude/agent-memory/issue-planner/`.

## Test Strategy

New Swift Testing suite `PublicTypeNameTests` ("Public type names") in
`Tests/CumulusDataTests/`. No MongoDB, no mocks.

- `scannerFindsTheKnownSurface` — pure. The anchor names in step 1 are
  present (one per declaration shape and per module) and the nested names
  `Assets` and `Failure` are absent. This is the vacuity guard: an empty or
  mis-rooted scan fails here rather than letting the probe pass on nothing.
- `scannerMatchesDeclarationShapes` — pure, table-driven over the pattern.
  Must match: `public final class A<T>: S {` → `A`; `@resultBuilder public
  enum B {` → `B`; `@available(*, deprecated) public typealias C = D` → `C`;
  `open class E {` → `E`; `public indirect enum F {` → `F`; `public actor I
  {` → `I`. Must not match: `    public struct Nested {` (indented),
  `public func f() {}`, `public var x: Int`, `public macro G() = 1`,
  `package struct H {}`. All eleven were run against the pattern while
  planning with these results.
- `everyPublicTypeNameIsSpellableBesideFoundationAndVapor` — gated on
  `CompileFailTests.swiftcRuns`. The generated probe typechecks,
  warnings as errors. A positive cannot pass vacuously: a missing module
  fails it.
- `besideMongoKittenOnlyTheAcceptedNamesClash` — gated the same way. The
  ambiguous set is exactly `FieldPath`, `Group`.

Planner-run evidence the implementer can rely on: the pattern's output over
the real tree equals the symbol-graph oracle (48 names); the generated probe
exits 0 on macOS 6.4.2 and in a `swift:6.2-noble` build; the typealias form
does report ambiguity (the MongoKitten run). The step 5 mutants are the
end-to-end proof and are the implementer's to run.

No existing test or golden changes. `CompileFailTests`'
`queryTypeNamesCompileBesideFoundationAndVapor` and its fixture stay: they
pin a different thing (a re-added `Predicate`/`SortOrder` alias makes
Foundation's own names ambiguous), which the new probe does not cover.

No generator or template-compiler behavior changes, so no goldens and no
`CUMULUS_GENERATOR_BUILD` run.

## Non-Goals

- Renaming `FieldPath`, `Group`, or anything else. Nothing clashes with
  Foundation or Vapor; the two MongoKitten clashes are accepted.
- Editing ADR 0023, 0013 or 0015. The new record extends them.
- A committed fixture under `CompileFail/` listing the names, or a count
  pin (`== 48`) that makes every new public type fail a test.
- Extending the rule or the pin to CumulusAssets, CumulusQueue, CumulusMail,
  CumulusTesting, or to `Testing`/`VaporTesting`. They were probed clean
  once; the ADR says so and says they are not pinned.
- Probing top-level public functions, operators or macros against
  Foundation. The rule is about type lookup.
- A swift-syntax or symbol-graph based scanner. swift-syntax is confined to
  the macro target (ADR 0013), and `dump-symbol-graph` takes about two
  minutes; it was the planner's oracle, not a gate.
- Refactoring `CompileFailTests` or `DriverBoundaryTests` helpers into a
  shared file. They are reachable as they are.
- Changing the macro's `CumulusData.FieldPath` spelling, or qualifying
  `FieldPath` in tests that do not need it.
- Adding the naming rule to `CLAUDE.md` or the conventions skill. The test
  enforces it; suggest a follow-up only if the user asks.

## Risks

- **The scan is textual.** A public type declared in a shape the pattern
  misses is silently not probed. Today the pattern equals the symbol-graph
  oracle; the gaps are listed in the ADR. The existing #139 fixture does
  not backstop this.
- **Harness coupling.** The new tests reuse `typecheckArguments(for:)`,
  which reads SwiftPM's `.build` layout. If a toolchain bump moves it, the
  Foundation/Vapor test fails (never passes) with a "has the .build layout
  moved?" hint, alongside the existing compile-fail controls.
- **Dependency bumps can turn the gate red.** A Vapor or MongoKitten update
  that adds a top-level type with a Cumulus name fails these tests. That is
  the point, but whoever bumps `Package.resolved` will meet it; the failure
  messages name ADR 0023/0024.
- **Linux is not in `bin/check`.** Foundation differs per platform, so a
  Linux-only clash would be caught only by the step 9 container run. Both
  platforms are clean today.
- **Mutant names.** A mutant type whose name the package itself writes
  breaks the build before the test runs. `IndexPath` and
  `PlaintextRenderer` are written nowhere in `Sources` or `Tests`, and both
  were confirmed to resolve (Foundation on both platforms; Vapor on macOS).
- **`Group` is a finding the issue did not anticipate.** If the user would
  rather rename it than accept it, the plan stops at the ADR gate.

## Complexity Assessment

low — one new test file built from two existing harnesses, one docs-only
ADR, two doc-comment sentences and a checklist tick; the audit itself is
already done and found nothing to rename.
