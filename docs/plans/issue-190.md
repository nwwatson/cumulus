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

**Superseded in part by the Amendment (review round 1) at the end:** a
must-compile probe alone misses names Vapor re-exports by a scoped import.
The enforcing check is now a second generated probe that must report
`cannot find type` for every name beside Foundation and Vapor only.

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

**Review round 1 (see Amendment at the end) changes three of these again:**

- `Tests/CumulusDataTests/PublicTypeNameTests.swift` — add the two
  "cannot find type" probes, widen the scanner pattern, add a count floor.
- `docs/adr/0024-public-type-names-audited.md` — not merged yet, so it is
  edited in place: reword "The pin", "Known gaps", the MongoKitten section's
  opening sentence and "When the test fails".
- `.claude/agent-memory/issue-planner/project_public_type_naming_facts.md`
  — already corrected by the planner; stage it.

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

### Review round 1 steps (start here on a re-run; steps 0–10 are done in 0e67de1)

R0. On branch `issue-190-audit-public-type-names-against-foundation-vapor`
    at 0e67de1 with a built `.build` (`swift build --build-tests`).

R1. **Widen the scanner pattern** (`declarationPattern`) to:

    ```
    ^(?:@\w+(?:\([^)]*\))?\s+)*(?:(?:final|indirect|nonisolated)\s+)*(?:public|open)\s+(?:(?:final|indirect|nonisolated)\s+)*(?:struct|class|enum|protocol|actor|typealias)\s+(?!(?:func|var|let|subscript)\b)(\w+)
    ```

    Two changes: modifiers are accepted before the access level as well as
    after it, and a negative lookahead stops `public class func a()` from
    yielding `func`. Lookahead is supported by Swift `Regex`; lookbehind is
    not. Run over the real tree while planning, this pattern still yields
    the same 48 names. Extend `scannerMatchesDeclarationShapes` with the
    rows in Test Strategy. Verify: `swift test --filter PublicTypeNameTests`.

R2. **Count floor.** In `scannerFindsTheKnownSurface` add
    `#expect(names.count >= 40)` (48 today).

R3. **Refactor the probe helper.** `typecheckProbe` takes the names to
    write (`names: [String]`) instead of scanning internally, and add
    `static func names(in stderr: String, matching pattern: String) -> Set<String>`
    (whole-string `matches(of:)`, capture 1), used by the existing ambiguity
    test and the new ones. The two existing typecheck tests keep their
    behavior.

R4. **The Foundation/Vapor "cannot find" probe — the fix for the blocking
    finding.** New gated test `noPublicTypeNameResolvesInFoundationOrVapor`
    ("no public top-level type name is declared by Foundation or Vapor").
    Probe imports are **only** `Foundation` and `Vapor` (no Cumulus module);
    names are the scanned names plus three controls, `Data`, `Request`,
    `ByteBuffer`; no `-warnings-as-errors`. Collect
    `cannot find type '(\w+)' in scope` from stderr and
    `#expect(found == Set(scannedNames))`. The message lists
    `Set(scannedNames).subtracting(found)` as "declared or re-exported by
    Foundation or Vapor: rename before merging (ADR 0023 Decision 4)", and
    any control that appears in `found` as "has the .build layout moved?".
    Why the controls: they must resolve (Foundation, Vapor's own module, and
    a scoped re-export), so set equality proves both modules loaded. A
    missing module cannot pass either way: swiftc stops at `no such module`
    and reports zero "cannot find type" errors (probed).
    Verify: green; 48 of 48 on macOS while planning.

R5. **The MongoKitten "cannot find" probe** (Should Fix 2). New gated test
    `besideMongoKittenOnlyTheAcceptedNamesResolve`: imports `Foundation`,
    `Vapor`, `MongoKitten` only, same names and controls, and
    `#expect(found == Set(scannedNames).subtracting(["FieldPath", "Group"]))`.
    Probed: 46 cannot-find, exactly `FieldPath` and `Group` resolve. Keep
    the existing `besideMongoKittenOnlyTheAcceptedNamesClash`: it pins that
    the two accepted names are *diagnosed* as ambiguous, which is reason 3
    of the acceptance. Share the accepted set as one `static let`.

R6. **Keep `everyPublicTypeNameIsSpellableBesideFoundationAndVapor`
    unchanged**, but correct the suite's doc comment: the positive probe
    catches whole-module clashes and clashes between two Cumulus modules;
    the "cannot find" probe is the one that enforces Decision 4.

R7. **Mutants** (run each, record in the PR body, `git checkout -- Sources`
    after; each needs `swift build --build-tests`). Add the line to
    `Sources/CumulusView/Slot.swift`:
    - `public struct HTTPVersion {}` — Vapor re-exports it by a scoped
      import (`Exports.swift:25`). Expected: the R4 test goes **red** naming
      `HTTPVersion`; the old positive test stays **green**. That pair is the
      proof of the gap and of the fix; record both outcomes.
    - `public struct TLSConfiguration {}` — same expectation
      (`Exports.swift:28`).
    - `public struct IndexPath {}` — whole-module Foundation name. Both the
      positive test and the R4 test go red.
    - `final public class Zzyzx {}` — both stay green, and
      `publicTopLevelTypeNames()` contains `Zzyzx` (proves R1 on the tree;
      assert it temporarily or print the list).
    Do **not** use `URL` or `ByteBuffer` as real mutants: 51 files in
    `Sources`/`Tests` write `URL` and two write `ByteBuffer`, and any of
    them that imports CumulusView without Vapor becomes ambiguous and breaks
    the build before the test runs. `HTTPVersion` and `TLSConfiguration`
    are written nowhere and go through the same mechanism. `URL` and
    `ByteBuffer` were covered by the planner's scratch-module run (see
    Amendment).

R8. **ADR 0024** (edit in place; it is unmerged):
    - "The pin": describe both checks. The enforcing check is the
      "cannot find" probe: a file importing only Foundation and Vapor must
      report `cannot find type 'X' in scope` for every scanned name. Say
      why the positive probe alone is not enough: a name Vapor or a module
      it re-exports brings in by a scoped `@_exported import` (`URL`,
      `ByteBuffer`, `HTTPMethod`, `HTTPHeaders`, …) shadows a Cumulus type
      of the same name silently, with no ambiguity diagnostic; the Cumulus
      type is unreachable unqualified. Delete the sentence "A new clash
      fails `bin/check` with swiftc's `'X' is ambiguous…`" and say instead
      that a new clash fails the "cannot find" test, which names the type.
      The positive probe stays for clashes between Cumulus modules.
    - "Known gaps": drop nothing; add (a) the pin runs on the platform
      `bin/check` runs on, so a clash with a Linux-only Foundation name
      stays green until the suite is run in a `swift:6.2-noble` container;
      (b) an `@_spi` public type is reported as public and would turn the
      positive probe red (none exists). Remove nothing about modifiers:
      after R1 `final public class` is matched, so it is not a gap.
    - MongoKitten section: after "exactly two names are ambiguous", add
      that with the Cumulus modules not imported, exactly those two names
      resolve and the other 46 do not, and that both directions are pinned.
    - "When the test fails": the Foundation/Vapor bullet names the
      "cannot find" test; add that a silent shadow is the case it exists for.
    Re-check afterwards that every sentence in "The pin" is true of the
    test file as written.

R9. `bin/check`; then the step 9 container run, now with six typecheck-or-
    scan tests in the suite. State both results in the PR body, and state
    the R7 mutant outcomes. Commit, staging explicit paths including this
    plan and `.claude/agent-memory/issue-planner/`.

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

**Review round 1 additions** (suite goes from four tests to six):

- `noPublicTypeNameResolvesInFoundationOrVapor` — gated. The enforcing
  pin: beside only Foundation and Vapor, the "cannot find type" set equals
  the scanned set; controls `Data`, `Request`, `ByteBuffer` resolve.
- `besideMongoKittenOnlyTheAcceptedNamesResolve` — gated. Same direction
  with MongoKitten: the set equals scanned minus `FieldPath`, `Group`.
- `scannerMatchesDeclarationShapes` gains rows, all run against the R1
  pattern while planning. Match: `final public class B {` → `B`;
  `nonisolated public struct C {` → `C`; `indirect public enum D {` → `D`;
  `@MainActor final public class H {` → `H`; `public class functional {}`
  → `functional` (the lookahead must not eat a name that starts with
  `func`). No match: `public class func a() {`, `public class var b: Int {`,
  `final class L {}`.
- `scannerFindsTheKnownSurface` gains `names.count >= 40`.
- The four existing tests keep their assertions. Nothing else in the repo
  changes, so no other test or golden is affected.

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

## Amendment (review round 1)

PR #192 (commit 0e67de1) was reviewed; one Blocking finding. This section
records what was verified and what changes. The concrete steps are R0–R9 in
Order of Operations.

**Blocking 1, confirmed by the planner.** The original pin asked "does a
file that writes every name typecheck?". That only fails when a clash is
*ambiguous*. Reproduced with a scratch module that imports Foundation and
Vapor and declares eight types, then a pin-shaped file importing it beside
Foundation and Vapor (same flags, `-warnings-as-errors`, Swift 6.4.2):

| Declared name | Positive probe (0e67de1's pin) | "Cannot find" probe (R4) |
|---|---|---|
| `IndexPath`, `PlaintextRenderer` | red, ambiguous | red |
| `URL`, `ByteBuffer`, `HTTPMethod`, `HTTPHeaders`, `HTTPVersion`, `TLSConfiguration` | **green, silent** | red |

`_PURL(string: "x")` compiled in that file, so the alias was Foundation's
`URL`: the scratch module's type was shadowed without any diagnostic. The
cause is the scoped re-exports in `vapor/Sources/Vapor/Exports.swift`
(22 names) and `websocket-kit/Sources/WebSocketKit/Exports.swift`
(`@_exported import struct Foundation.URL`). The planner's original audit
was not affected: it used the "cannot find" direction. Only the pin, the
plan's mutant list (both whole-module names) and ADR 0024's wording were
wrong. The audit result stands: 48 of 48 cannot-find, no rename, no
`/design-api`.

**Not re-verified on Linux in this round.** The R4/R5 probes were run on
macOS only. The "cannot find type" wording and the 48-of-48 Vapor-only
result were seen on 6.2.4 in the original audit; R9's container run is the
proof for the new tests.

**Should Fix — all three taken.**
1. Scanner misses `final public class` / `nonisolated public struct`:
   widened (R1) rather than recorded as a gap, since it is one regex group.
2. MongoKitten pin has the same blind spot: add the "cannot find" direction
   (R5), keep the ambiguity test.
3. ADR 0024 says the pin runs only on the gate's platform (R8).

**Nits.**
- Count floor on the vacuity guard: **taken** (R2).
- `public class func` at column 0 yields `func`: **taken**, as a lookahead
  in the same pattern edit (R1).
- `@_spi(X) public struct` reported as public: **declined** as code. No
  `@_spi` exists in the package, the failure would be a loud red test on the
  day one is added rather than a silent miss, and handling a shape nobody
  has written is speculative. Recorded under ADR 0024 "Known gaps" (R8).
- Planner memory said "ambiguous = clash": **taken**, corrected by the
  planner in this round.
- MongoKitten pin and `Group` acceptance past the issue's scope: the
  reviewer would keep them; **kept**.
