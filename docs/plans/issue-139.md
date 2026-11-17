# Issue #139: Gap: Predicate and SortOrder are ambiguous with Foundation in Vapor-importing files

## Understanding

CumulusData's public query types `Predicate<M>` and `SortOrder` share their
names with two top-level Foundation types. Swift looks type names up in one
flat scope across every imported module, so a file that imports
`CumulusData` and Foundation (directly, or through Vapor's
`@_exported import Foundation`) fails with
`'Predicate' is ambiguous for type lookup in this context` as soon as it
writes either name. Code that never writes the names (leading-dot factories,
`.descending`) is unaffected.

The decision is made: ADR 0023 (`docs/adr/0023-query-type-names-avoid-foundation.md`,
accepted 2026-11-17) picks the issue's option 1. This plan implements it:

- `Predicate<M>` becomes `Condition<M>`; `SortOrder` becomes `SortDirection`.
- No deprecated typealiases for the old names (ADR 0023 Decision 3).
- A compile fixture that imports `CumulusData`, `Foundation` and `Vapor`,
  writes both new names in signatures, and must typecheck (Decision 5).

It is a rename with no behaviour change. No filter document, sort document,
trap message or diagnostic wording changes except where the type's name is
printed.

Two things the issue body does not say, which this plan builds in:

1. **The clash does not need Vapor.** `import CumulusData` plus
   `import Foundation` is enough (probed, below). Every Prose model file
   already has both imports. The fixture imports Vapor anyway, because the
   issue's criterion asks for it and ADR 0023 says the fixture is the check
   against Vapor's own exported names.
2. **The word "predicate" goes too.** ADR 0023's table maps "predicates
   passed to `where`" to "conditions". The plan renames parameter names, the
   `package` property `Query.predicates`, test and suite names, the two
   files named after the type, and doc comments, so that no CumulusData
   source or test still calls the thing a predicate.

**House-rule flag (planner rule for `kind:gap` issues):** the issue body
names no Prose source file. It is planned anyway, because the accepted ADR
supplies the named need and its files, and they were read while planning:
`prose-swift/app/models/Post+Discoverable.swift` lines 52-63
(`previous(to:)` and `next(after:)`, the same query with the comparison and
the direction flipped) and `prose-rails/app/models/post/discoverable.rb`
lines 11-17 (`previous_post`, `next_post`). There is no Rails behaviour to
port here; the gap is a Swift name-lookup fact.

### What was probed while planning (2026-11-17)

All against this worktree at `060f24d` (equal to `origin/master`), Swift
6.4.2 on macOS unless a row says otherwise. "Harness arguments" means the
exact `swiftc` argument list `CompileFailTests.typecheckArguments(for:)`
builds, plus `-warnings-as-errors`.

| Probe | Result |
|---|---|
| The issue's repro (`import CumulusData`, `import Vapor`, `Predicate<Post>` and `SortOrder` in signatures), harness arguments | Both lines fail: `'Predicate' is ambiguous for type lookup in this context`, `'SortOrder' is ambiguous for type lookup in this context`. The issue's claim holds. |
| Same with `import Foundation` instead of `import Vapor` | Same error. Vapor is not required. |
| `Condition<Post>` and `SortDirection` written in a file importing `CumulusData`, `Foundation`, `MongoKitten`, `Vapor` (today's module, which declares neither) | `cannot find type 'Condition' in scope`, `cannot find type 'SortDirection' in scope`. No module in that import closure owns either name. |
| Same two names beside `import Testing` and `import Foundation` | `cannot find type` for both. Swift Testing owns neither name. |
| Same two names beside `import Foundation` in `swift:6.2-noble` (Swift 6.2.4) | `cannot find type` for both. In the same file `let c: SortOrder = .forward` and `let d: Predicate<Int>? = nil` compile, so Linux Foundation declares the old names too. |
| The fixture in "Order of Operations" step 5, typechecked with harness arguments against a scratch copy of `Sources/CumulusData` with the rename applied | Exit 0, no warnings. |
| The same fixture without its `import Foundation` line | Exit 0. Vapor's re-export alone brings Foundation's `SortOrder` and `Predicate` into scope. |
| Mutant: the scratch module plus `@available(*, deprecated, renamed:) public typealias SortOrder = SortDirection` and the same for `Predicate` | The fixture fails: `'SortOrder' is ambiguous for type lookup in this context`, and an error on the `Predicate<Int>` use. The fixture's last line catches a re-added alias. |
| `or-nested-text.swift` (with `Condition` in its comment) and `wrong-root-keypath.swift` against the renamed scratch module | `cannot convert value of type 'Query<Post>' to expected argument type 'Condition<Post>'` at the marked line; `wrong-root-keypath.swift`'s message is unchanged. So the one diagnostic pin that changes is `"Predicate<Post>"` to `"Condition<Post>"`. |
| A `git archive HEAD` copy with the whole rename applied by `sed` (the substitutions in step 2), the fixture and the new test added, `swift format --in-place`, then `swift format lint --strict --recursive Sources Tests Plugins` | Lint clean after formatting. Before formatting, lint reported two things: `Sources/CumulusData/Model+Query.swift` line 15 is over 110 columns once `order: SortOrder` becomes `direction: SortDirection`, and a fixture line over 110 columns. Lint walks `Tests/` recursively, so files under `CompileFail/` must be format-clean even though the target excludes them. |
| The same copy: `swift build --build-tests`, then `swift test --skip-build --filter 'CompileFailTests\|ConditionTrapTests\|ConditionDocumentTests\|QueryCompositionTests'`, macOS 6.4.2 | Build clean under warnings-as-errors; 35 tests in 4 suites passed, including the new test (written inline in the probe, same `swiftc` call as `expectCompiles`), the reworded `or-nested-text` pin, both trap tests and all 28 condition-document cases. |
| The same patched tree built and run natively in `swift:6.2-noble` (Swift 6.2.4), same filter | Build clean (native build system; 1099 s cold, while a macOS build ran beside it); 35 tests in 4 suites passed, including the new test. So the harness finds Vapor on Linux and the new names are unclaimed there too. The implementer's step 11 repeats this on the real diff. |

One finding outside this issue: `CumulusData.FieldPath` is ambiguous with
MongoKitten's `FieldPath` in a file that imports both and writes the name
(`'FieldPath' is ambiguous for type lookup in this context`, seen in the
third probe). Apps do not import MongoKitten (ADR 0015), and ADR 0023
Decision 4 covers Foundation and Vapor only, so this is not fixed here. It
is why the fixture must not import MongoKitten. See Non-Goals.

## Milestone

M1 (docs/PRD.md §5, "Public Prose, read-only"). The Prose need is the one
ADR 0023 names: `Post+Discoverable.swift`'s `previous(to:)` and
`next(after:)` are one query with the comparison and the direction flipped.
Factoring them into a helper means writing
`_ condition: Condition<Post>, _ direction: SortDirection` in a signature,
in a file that imports `CumulusData` and `Foundation`. With today's names
that signature does not compile. The same applies to any controller helper
that takes a condition or parses a sort direction from a query string;
every Prose controller imports Vapor.

## ADR Coverage

**ADR 0023** (`docs/adr/0023-query-type-names-avoid-foundation.md`,
accepted, amends ADR 0013 §3 and §4) covers every app-developer-facing
change here: the two new names (Decisions 1 and 2), no aliases (Decision 3)
and the compile fixture (Decision 5). No API beyond that record is
introduced.

Points for the reviewer:

- **ADR 0023 is an untracked file in this worktree.** It is committed in
  this issue's PR, byte-for-byte as it stands. The implementer does not
  edit it.
- **ADR 0013 is not edited.** `docs/adr/README.md` says records are never
  edited after acceptance. ADR 0023's section "Spellings in earlier ADRs" is a
  substitution table (`Predicate<M>` → `Condition<M>`, "predicates" →
  conditions, `SortOrder` → `SortDirection`). That table is how the issue's
  criterion "ADR 0013's spellings are updated" is met. The PR body must say
  so in one sentence.
- **Three other accepted ADRs also print the old names** and are not edited
  either: ADR 0015 line 21 (`Predicate`'s document), ADR 0016 line 114
  (`Predicate.or(_:)` takes `Predicate`s) and
  `0021-optional-embedded-is-enforced-at-runtime.md` line 13
  (`Predicate<M>.path(_:)`). The owner amended ADR 0023 (before its first
  commit) so its "Spellings in earlier ADRs" section names these three
  lines too. The PR body says so in one sentence.
- **Decision 4** (the naming rule for future public types) is a rule for
  later work and #109's audit. Nothing in this issue enforces it with a
  test. See Non-Goals.

## Files to Touch

Sources (all in `Sources/CumulusData/`):

- `Predicate.swift` → renamed with `git mv` to `Condition.swift` — the type
  becomes `Condition<M>`; every operator and factory return type, the
  `extension`, the `or(_ predicates:)` parameter (becomes `conditions`) and
  the doc comments follow. One sentence is added to the type's `///` saying
  why the name is not `Predicate`.
- `Query.swift` — `SortOrder` becomes `SortDirection` (declaration near
  line 158, plus one sentence in its `///` saying why the name is not
  `SortOrder`); `sort(_:_:)`'s second parameter keeps no label and its
  internal name becomes `direction`; `where(_ predicates: Predicate<M>...)`
  becomes `where(_ conditions: Condition<M>...)`; the `package` stored
  property `predicates` becomes `conditions`; `Predicate<M>.bson`/`.path`
  call sites and the doc comments at lines 15, 33-35, 80 and 115 follow.
- `Model+Query.swift` — the static `where` and `sort` get the same
  parameter and type renames; the `sort` signature must be wrapped by hand
  at the parenthesis (see step 2), because it passes 110 columns.
- `Query+Terminals.swift` — one `Predicate<M>.path(keyPath)` call (line 90).
- `Index.swift` — three `Predicate<M>.path(...)` calls (lines 51, 101, 109).
- `ModelNotFound.swift` — one doc comment (line 13, "the scope's
  predicates").

Tests (all in `Tests/CumulusDataTests/`):

- `QueryTests.swift` — the four `CumulusData.Predicate<Article>`
  workarounds (lines 50, 51, 93, 99) become `Condition<Article>`; the suite
  `"Predicate documents"`/`PredicateDocumentTests` becomes
  `"Condition documents"`/`ConditionDocumentTests`; the `predicate:` test
  parameter, the `query.predicates` reads (lines 151, 188, 211), and the
  test names and display names that say "predicate" follow.
- `PredicateTrapTests.swift` → renamed with `git mv` to
  `ConditionTrapTests.swift` — struct name, the first test's display name
  and the `Predicate<Pot>.path` call. The suite's display name
  (`"Unresolvable KeyPath trap"`) and both asserted substrings stay.
- `DatabaseTests.swift` (line 230) and `IndexTests.swift` (line 174) — a
  comment in each names `PredicateTrapTests`.
- `QueryIntegrationTests.swift` (line 229) — a test display name says
  "predicates".
- `CompileFailTests.swift` — new helper `expectCompiles(fixture:)`, new
  test `queryTypeNamesCompileBesideFoundationAndVapor`, the
  `orNestedTextDoesNotCompile` pin `"Predicate<Post>"` becomes
  `"Condition<Post>"`, the first test's display name says "condition", and
  the suite's doc comment gains a sentence about the must-compile fixture.
- `CompileFail/query-type-names-beside-vapor.swift` — new must-compile
  fixture (text in step 5).
- `CompileFail/or-nested-text.swift` (line 4) and
  `CompileFail/wrong-root-keypath.swift` (line 2) — header comments only.

Docs:

- `docs/adr/0023-query-type-names-avoid-foundation.md` — added to git
  unchanged.
- `docs/issues/m1/README.md` — line 128: tick the #139 box and append
  `→ ADR 0023`.
- `docs/plans/issue-139.md` — this file, committed with the PR.
- `.claude/agent-memory/issue-planner/MEMORY.md` and
  `.claude/agent-memory/issue-planner/project_public_type_naming_facts.md`
  — written by the planner; agent memory is versioned on purpose, so stage
  both by explicit path. Do not edit them.

Not touched, checked: `Package.swift` (the `CompileFail` exclude already
covers the new fixture); `Sources/CumulusDataMacros` (the macros emit
neither name); `Sources/cumulus/AppTemplate` (the generated app names
neither); `Sources/CumulusFixtures`, `CumulusTesting`, `CumulusQueue`,
`CumulusCore`; `.claude/skills`; `CLAUDE.md`; `docs/PRD.md`;
`DriverBoundaryTests.swift` (it lists no file or type by these names); the
Prose port at `~/Projects/full-stack-vapor/prose-swift` (it writes neither
name, and `where`/`sort` argument labels do not change).

## Order of Operations

0. **Start state.** `git fetch origin && git status`. The branch should be
   at or rebased onto `origin/master`, with
   `docs/adr/0023-query-type-names-avoid-foundation.md` untracked and this
   plan present. Check that no open PR touches
   `Sources/CumulusData/Predicate.swift` (`gh pr list`); #187 is an open
   issue that will edit that file's doc comments (see Risks).

1. **Rename the two files with `git mv`** so history follows:
   `Sources/CumulusData/Predicate.swift` → `Sources/CumulusData/Condition.swift`
   and `Tests/CumulusDataTests/PredicateTrapTests.swift` →
   `Tests/CumulusDataTests/ConditionTrapTests.swift`.

2. **Rename in `Sources/CumulusData`.** The substitutions, in this order,
   reproduce the tree that was built and tested while planning:
   `Predicate` → `Condition`; `predicate` → `condition` (this also turns
   `predicates` into `conditions`); `SortOrder` → `SortDirection`;
   `_ order: SortDirection` → `_ direction: SortDirection`;
   `order == .ascending` → `direction == .ascending` (`Query.swift`);
   `sort(keyPath, order)` → `sort(keyPath, direction)` (`Model+Query.swift`).
   Then read every changed doc comment once; the substituted sentences were
   read while planning and scan correctly, but the implementer owns the
   final wording. Two hand edits follow.

   a. `Model+Query.swift`'s static `sort` no longer fits 110 columns.
      `swift format` alone wraps it badly (it splits `Query<Self>` across
      three lines). Break the parameter list instead, which the formatter
      then leaves alone:

      ```swift
      public static func sort<V>(
          _ keyPath: KeyPath<Self, V>, _ direction: SortDirection = .ascending
      ) -> Query<Self> {
      ```

   b. Add one sentence to each type's `///`. On `Condition`: it is named
      for Rails' word for a `where` argument, and not `Predicate`, because
      Foundation declares a top-level `Predicate` (ADR 0023). On
      `SortDirection`: not `SortOrder`, because Foundation declares a
      top-level `SortOrder` (ADR 0023). Keep the old name and the word
      "Foundation" on the same line in both sentences; the step-7 check
      depends on that.

   Verify: `swift build --target CumulusData` succeeds.

3. **Rename in `Tests/CumulusDataTests`.** The same substitutions, plus
   `CumulusData.Condition` → `Condition` (this removes the four
   workarounds). That covers `QueryTests.swift`, `ConditionTrapTests.swift`,
   the two comments in `DatabaseTests.swift` and `IndexTests.swift`, the
   display name in `QueryIntegrationTests.swift`, the pin and display name
   in `CompileFailTests.swift`, and the two fixture header comments.
   `QueryTests.swift` keeps its `import Foundation` and `import Vapor`
   lines: with the qualification gone it is a second, in-target proof that
   `Condition<Article>` compiles unqualified beside Vapor under
   warnings-as-errors.

4. **Add `expectCompiles` to `CompileFailTests`** beside
   `expectCompileFailure`:

   - Signature:
     `static func expectCompiles(fixture: String, sourceLocation: SourceLocation = #_sourceLocation) throws`.
   - It typechecks the fixture file in place with
     `typecheckArguments(for:) + ["-warnings-as-errors"]` and expects exit
     status 0. No temp copy, no marker.
   - The failure message prints the compiler's stderr and names both
     possible causes: a name clash in the fixture, or a moved `.build`
     layout.

   **Why a new assertion and not the existing control.** Reusing
   `expectCompileFailure` would need a line that must fail, and the only
   candidates are lines about the old names. The claim the issue asks for
   ("the new names compile in a file that imports Vapor") would then live
   in the control half, whose failure message asks "has the .build layout
   moved?". A test that fails for the reason it is named after is worth
   the ten lines. The control exists because a negative can pass vacuously
   on a missing-module error; a positive cannot, since a missing module
   fails it. So `expectCompiles` needs no control of its own.

   **How the harness finds Vapor** (checked): `typecheckArguments` passes
   `-I .build/debug` (symlink resolved) and `-I .build/debug/Modules`, plus
   every clang module map. `Vapor.swiftmodule` is in that directory because
   the `CumulusDataTests` target depends on `VaporTesting`, so
   `swift build --build-tests` has always built Vapor before the suite
   runs. The existing `routes-` fixtures already `import Vapor` through
   this path. The planning probes used these exact arguments.

   Update the suite's doc comment: it says every fixture "must fail at its
   marked line". Add that `query-type-names-beside-vapor.swift` is the one
   fixture that must compile, and why it needs no control.

5. **Add the fixture**
   `Tests/CumulusDataTests/CompileFail/query-type-names-beside-vapor.swift`.
   The body below is the text that was typechecked and mutant-tested while
   planning, after `swift format`. The implementer writes the header
   comment in the style of the other fixtures: what it pins (#139, ADR 0023
   Decision 5), that it has no `COMPILE-FAIL` line and must typecheck
   warning-free, that its last line fails if CumulusData ever declares
   `SortOrder` or `Predicate` again (Decision 3), that it must not import
   MongoKitten (its `FieldPath` clashes with CumulusData's), and that it is
   excluded from the target in `Package.swift`.

   ```swift
   import CumulusData
   import Foundation
   import Vapor

   struct Post: Model {
       var id: ObjectID
       var title: String
       var publishedAt: Date?
       static func fieldPath(_ keyPath: PartialKeyPath<Post>) -> FieldPath? {
           keyPath == \Post.id
               ? "_id" : keyPath == \Post.title ? "title" : keyPath == \Post.publishedAt ? "publishedAt" : nil
       }
   }

   func neighbour(
       _ condition: Condition<Post>, _ direction: SortDirection, on req: Request
   ) async throws -> Post? {
       try await Post.where(condition).sort(\.publishedAt, direction).first(on: req.db)
   }

   func direction(_ raw: String) -> SortDirection {
       raw == "desc" ? .descending : .ascending
   }

   func titled(_ title: String) -> Condition<Post> {
       \.title == title
   }

   func foundationNamesStillResolve(_ order: SortOrder = .forward, _ predicate: Predicate<Int>? = nil) {}
   ```

   What each part is for:

   - `neighbour` is ADR 0023's Prose helper with a Vapor `Request` in the
     signature, so the file uses Vapor and not only imports it. Both names
     are in parameter position.
   - `direction(_:)` and `titled(_:)` put both names in return position.
     `direction(_:)` is the issue's "parse a `SortOrder` from a query
     string" case.
   - `foundationNamesStillResolve` writes Foundation's two names
     unqualified. `.forward` exists only on Foundation's `SortOrder`. The
     line compiles only while CumulusData declares neither name, so it
     pins "no deprecated typealiases".

6. **Add the test** to `CompileFailTests`, after
   `orNestedTextDoesNotCompile` (the last query-builder case):

   - Display name: `"Condition and SortDirection are spellable beside Foundation and Vapor"`.
   - Trait: `.enabled(if: swiftcRuns, "swiftc is not available")`, like
     every case in the suite.
   - Function: `queryTypeNamesCompileBesideFoundationAndVapor`.
   - Body: `try Self.expectCompiles(fixture: "query-type-names-beside-vapor.swift")`.

7. **Leftover check.** Both commands must print nothing:

   ```
   grep -rnE "Predicate|SortOrder" Sources Tests | grep -v Foundation \
     | grep -v "CompileFail/query-type-names-beside-vapor.swift"
   grep -rnwE "predicates?" Sources/CumulusData Tests/CumulusDataTests \
     | grep -v "CompileFail/query-type-names-beside-vapor.swift"
   ```

   The first allows only lines that also say "Foundation" (the two doc
   sentences from step 2b, and any line of the new test or suite comment
   that names the old types) and the fixture. If a doc sentence wraps so
   that the old name and "Foundation" land on different lines, rewrap it;
   do not weaken the check. `Sources/CumulusTemplates/Diagnostic.swift`
   and `Tests/CumulusTemplatesTests/MarkupContextTests.swift` use
   "predicate" in its ordinary sense and are outside the second command's
   paths on purpose.

8. **Mutant checks, by hand, reverted afterwards.** Record both results in
   the PR body.

   a. Add `public typealias SortOrder = SortDirection` to
      `Sources/CumulusData/Query.swift`, run
      `swift build --build-tests && swift test --skip-build --filter CompileFailTests`.
      Expected: `queryTypeNamesCompileBesideFoundationAndVapor` fails and
      prints `'SortOrder' is ambiguous for type lookup in this context`.
   b. In the fixture, change one `Condition<Post>` to `Predicate<Post>` and
      run the same filter (no rebuild needed; the fixture is read at test
      time). Expected: the test fails with a conversion error at that line.

9. **Docs.** `git add docs/adr/0023-query-type-names-avoid-foundation.md`
   unchanged. In `docs/issues/m1/README.md` line 128 change `- [ ]` to
   `- [x]` and append ` → ADR 0023` to the line, matching the #134 and
   #149 lines above it. Leave the old type names in that line's title; it
   is the issue's title.

10. **Format and gate.** `swift format --in-place --recursive Sources Tests Plugins`,
    then `bin/check`. State the result in the PR body.

11. **Linux run.** CI is disabled, and the fixture's harness reads a build
    layout that differs on Linux (native build system). Run the suite in
    `swift:6.2-noble` on the container's own filesystem. After
    `git add` of every changed path:

    ```
    git archive --format=tar "$(git write-tree)" -o <scratch>/src.tar
    docker run -d --name issue139 -v <scratch>/src.tar:/src.tar:ro swift:6.2-noble \
      bash -c 'mkdir /w && cd /w && tar -xf /src.tar && swift build --build-tests \
      && CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x swift test --skip-build \
         --filter "CompileFailTests|ConditionTrapTests|ConditionDocumentTests|QueryCompositionTests"; echo PROBE-DONE'
    ```

    Poll `docker logs issue139` for `PROBE-DONE` (a cold build took between
    five and eighteen minutes in earlier runs; a foreground `docker run` can outlive the tool timeout).
    A clean container build may print
    `Internal Error: dataCorrupted … "Corrupted JSON"`; that line is
    harmless (ADR 0017). Record the pass counts in the PR body. If Docker
    is not reachable in the session, say so in the PR body instead of
    skipping silently.

12. **Commit and PR.** Stage explicit paths (the renamed files, the edited
    files, the fixture, the ADR, the ledger, this plan, and the two
    agent-memory files). Imperative subject; the body says it serves M1.
    The PR body contains: `Closes #139`; the `bin/check` result; the Linux
    run result; both mutant results; the sentence that ADR 0013 is not
    edited and ADR 0023's table carries its spellings; the three other ADR
    lines that print the old names (ADR Coverage above); the note that the
    Prose port needs no change; and the `FieldPath`/MongoKitten finding as
    an unfiled observation for the owner.

## Test Strategy

Swift Testing throughout. No golden files change (no template-compiler
behaviour is touched). No new Mongo-backed test; the existing ones are
renamed in place and keep skipping cleanly without Mongo.

New:

- `CompileFailTests.queryTypeNamesCompileBesideFoundationAndVapor`
  (suite `"Compile-fail fixtures"`) — hands
  `CompileFail/query-type-names-beside-vapor.swift` to `swiftc -typecheck`
  against the built `CumulusData` and `Vapor` modules with
  `-warnings-as-errors`; exit status 0 is the pass. This is the issue's
  third criterion and ADR 0023 Decision 5. It skips, like the rest of the
  suite, when no `swiftc` is on `PATH`.
- The two hand mutants in step 8 show the test fails for a re-added alias
  and for a fixture that goes back to an old name. They are probes
  recorded in the PR body, not committed tests.

Existing tests that change, and why none is a regression:

- `CompileFailTests.orNestedTextDoesNotCompile` — its `naming:` pin changes
  from `"Predicate<Post>"` to `"Condition<Post>"`. The compiler prints the
  parameter's type name, and the type was renamed; the probed message is
  `cannot convert value of type 'Query<Post>' to expected argument type 'Condition<Post>'`.
  The error still lands on the marked line and the control still compiles.
- `PredicateDocumentTests` → `ConditionDocumentTests` (`QueryTests.swift`)
  — same 28 parameterised cases and the description test, same expected
  documents; only the element type's spelling changes, and it is now
  unqualified.
- `PredicateTrapTests` → `ConditionTrapTests` — same two exit tests. The
  asserted substring (`Pot has no stored field for`) is unchanged, because
  the trap message never contained the type's name. The file path printed
  before `Fatal error:` changes to `CumulusData/Condition.swift`; nothing
  asserts on it.
- `QueryCompositionTests` and the other suites in `QueryTests.swift` — the
  `query.predicates` reads become `query.conditions`; function and display
  names that say "predicate" are reworded. Assertions are unchanged.
- `QueryIntegrationTests` — one display name reworded.

Anything that filters by the old suite names (`--filter PredicateTrapTests`)
stops matching. No script, doc or `bin/` file in the repo does (checked
with grep outside `docs/plans`, `docs/reviews` and agent memory).

Gate: `bin/check` (lint, `swift build --build-tests`, `swift test`). The
generator did not change, so `CUMULUS_GENERATOR_BUILD=1` is not needed.

## Non-Goals

- **No typealiases, deprecated or otherwise, for `Predicate` or
  `SortOrder`.** ADR 0023 Decision 3. A deprecated alias brings the
  ambiguity back, and the new fixture fails on one.
- **No edit to ADR 0013, 0015, 0016, 0021 or 0023.** Accepted records are
  not edited (ADR 0023 is committed as it now stands in the worktree). The
  PR body carries the note instead.
- **No edits to history:** `docs/plans/issue-*.md` for other issues,
  `docs/reviews/`, `docs/issues/m1/01-*.md`, `04-*.md`, `05-*.md`,
  `08-*.md`, `21-*.md` and the 04 row of the M1 README table keep the old
  names. They record what was planned and filed at the time.
- **No change to the Prose port.** Do not factor `previous(to:)` and
  `next(after:)` into the `neighbour` helper in `prose-swift`; ADR 0023
  uses it as the motivating example, and the port takes it up when it next
  touches that file. App code is also never pasted into framework targets;
  the fixture's `neighbour` is a compile probe with its own stand-in
  `Post`.
- **No fix for the `FieldPath`/MongoKitten ambiguity** found while
  planning. It affects only files that import MongoKitten, which apps do
  not. Report it in the PR body; the owner decides whether it becomes an
  issue.
- **No test enforcing Decision 4** (a scan of public type names against
  Foundation's and Vapor's). The ADR assigns that to #109's audit; a
  symbol-graph scan is its own piece of work.
- **No new fixture directory, no rename of `CompileFail/` or of the suite,
  and no `Package.swift` change.** One must-compile file does not justify
  moving ten fixtures and the hard-coded path.
- **No refactor of `expectCompileFailure`** to share code with
  `expectCompiles`. The new helper is one `swiftc` call and one `#expect`.
- **No behaviour change.** Trap messages, filter and sort documents,
  `description` output and argument labels stay as they are. Do not take
  the chance to fix #187's "traps naming the model" wording in the type's
  doc comment; that issue is open and owns it.
- **No rename of "predicate" outside CumulusData and its tests**
  (`Sources/CumulusTemplates/Diagnostic.swift`, `MarkupContextTests.swift`,
  ADR 0018's "One predicate" use the ordinary word).
- **No edit to `.claude/agent-memory/issue-reviewer/*`**, which mentions
  the old names in notes about earlier reviews.

## Risks

- **Source-breaking for anything outside this repo that writes the names.**
  Checked: the Prose port writes neither (grep of `prose-swift/app` and
  `prose-swift/Tests`). It depends on the main cumulus checkout by path, so
  it picks the rename up when that checkout pulls `master`; nothing there
  needs to change.
- **#187 is open** and will edit doc comments in the file this plan renames
  (`Predicate.swift` → `Condition.swift`). No PR is open for it today. If
  one appears first, rebase onto it before the `git mv`; if this lands
  first, #187's implementer finds the text in `Condition.swift`.
- **The harness depends on SwiftPM's build layout.** A moved layout fails
  the new positive test loudly (missing module), which is the right
  direction, but the failure could be misread as a name clash. The failure
  message in step 4 names both causes for that reason.
- **Foundation's availability on macOS.** `Predicate<Int>` in the fixture's
  last line is a macOS 14+ type. `swiftc -typecheck` with no `-target`
  uses the host OS as the deployment target, so it typechecks on any
  machine that can build this package (`platforms: [.macOS(.v15)]`). If a
  future harness change adds an explicit lower `-target`, that line needs
  an availability annotation.
- **A future Foundation or Vapor release could add `Condition` or
  `SortDirection`.** The fixture then fails with an ambiguity error, which
  is the signal ADR 0023 wants; the fix would be another ADR, not a
  workaround in the fixture.
- **`swift format` and the long signature.** Covered in step 2a; without
  the hand break the formatter's output is legal but ugly, and a reviewer
  would ask for the change.
- **Mechanical substitution can over-reach.** Inside
  `Sources/CumulusData` and `Tests/CumulusDataTests` every hit of the three
  words is CumulusData's own (checked line by line while planning), so the
  substitution is safe there. Do not run it over any other directory.

## Complexity Assessment

low — a behaviour-free rename across six source files and eight test
files, one ten-line harness helper, one fixture and one test, with the
names, the fixture text and the changed diagnostic already probed on both
toolchains; the only judgement calls (the must-compile assertion, the
alias-catching line, the hand-wrapped signature) are settled above. This
matches the issue's `complexity:low` label.

## Review Round 1 Amendments (PR #189, 2026-11-17)

The review (`docs/reviews/issue-139-pr-189.md`) found nothing blocking. The
owner approved fixing both non-blocking items. ADR 0023 has not reached
`master`, so it can still be corrected in this PR. Only these files change:

1. **`docs/adr/0023-query-type-names-avoid-foundation.md`, fix the
   `SortOrder` attribution.** ADR 0013 never writes `SortOrder`; it writes
   only `sort(_:_:)` and `.descending`. The name came from #104's
   implementation.
   - Reword the opening sentence (lines 5–6) to: "ADR 0013 named the query
     builder's condition type `Predicate<M>`, and #104's implementation
     named the direction enum `SortOrder`."
   - Status line: change "amends 0013 §3 and §4" to "amends 0013 §3".
   - Substitution table, row at line 101: drop the "(§4)" reference and
     reword it to `sort(_:_:)`'s direction parameter, e.g. "`SortOrder` (the
     direction `sort(_:_:)` takes; #104, not ADR 0013) | `SortDirection`".
   - Read the rest of the file for any other claim that ADR 0013 itself
     spells `SortOrder`, and fix those the same way.
2. **ADR 0023, point the follow-up at #190, not #109.** #109 was already
   closed, so it can't carry the audit. The owner filed #190, "Chore: audit
   public type names against Foundation and Vapor (ADR 0023 Decision 4)",
   which also covers the `FieldPath`/MongoKitten clash.
   - In Decision 4 (around line 68), replace "#109's public-API audit checks
     existing names against this rule" with "#190 audits existing names
     against this rule".
   - In Consequences (around line 137), change the sentence about #121 and
     #109 so it says #190 inherits the rule and the `FieldPath`/MongoKitten
     observation. Keep #121 if the sentence still reads correctly.
3. **ADR 0023 nit, lines 12–13.** Change "every Prose model file already
   writes `import Foundation`" to "every Prose model declaration file
   already writes `import Foundation`". Extension files such as
   `Post+Discoverable.swift` import only `CumulusData`.
4. **`docs/issues/m1/README.md`, "Follow-ups filed during M1".** Add,
   unticked, in numeric order after the #179 line:
   `- [ ] #190 — Chore: audit public type names against Foundation and Vapor (ADR 0023 Decision 4; follow-up from #139)`

No Swift source or test changes. The review notes file
`docs/reviews/issue-139-pr-189.md` and the
`.claude/agent-memory/issue-reviewer/` files are committed with this round
as they stand. Do not edit them.

## Review Round 2 Amendments (PR #189, 2026-11-17)

The round 2 review (`docs/reviews/issue-139-pr-189-round-2.md`) found
nothing blocking and one non-blocking item, and the owner approved fixing
it. ADR 0023 has not yet reached `master`, so it can still change.

1. **`docs/adr/0023-query-type-names-avoid-foundation.md`, Consequences
   (lines ~137–139): remove #121.** #121 closed on 2026-10-27, before this
   ADR was written, so it can't inherit anything. Replace the bullet with:
   "#190 (the public-type-name audit) inherits the naming rule in Decision
   4 and takes the `FieldPath`/MongoKitten clash observation." Wrap it like
   the surrounding text.
   - Check the rest of the ADR for any other issue named as a *future*
     owner of work, and confirm each one is open (`gh issue view <n> --json
     state`). Historical references (#104, #138, #139) are fine. Report any
     other closed future owner instead of changing it.

No other file changes. `docs/reviews/issue-139-pr-189-round-2.md` and
`.claude/agent-memory/issue-reviewer/` are committed as they stand.
