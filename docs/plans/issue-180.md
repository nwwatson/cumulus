# Issue #180: Chore: pin the unresolvable-KeyPath trap with an exit test (follow-up from #134)

## Understanding

`Predicate<M>.path(_:)` (`Sources/CumulusData/Predicate.swift`, lines 31-39)
turns a `nil` from `M.fieldPath(keyPath)` into a `preconditionFailure` whose
message is
`"\(M.self) has no stored field for \(keyPath); paths into array elements and through optionals are not queryable (ADR 0013 §2)"`.
`ModelMacroRuntimeTests.fieldPathTable`
(`Tests/CumulusDataTests/ModelMacroTests.swift`) pins the `nil`; nothing pins
that the `nil` becomes this trap. The issue asks for a Swift Testing exit
test that does, plus corrections to test comments that say "Swift Testing
has no death tests". It is a tests-and-comments chore: no behaviour changes.

Three things the issue body does not say, which this plan builds in:

1. **The message is a debug-build fact.** The owner's comment on the issue
   (from the review of #181) and ADR 0021 both record it: a debug build
   prints `Fatal error: <message>` before stopping, an `-O` build stops at
   the same point and prints no message. So the test has two halves with
   different scope. The exit half (`processExitsWith: .failure`) holds in
   both configurations and stays unconditional. The stderr half is wrapped
   in `#if DEBUG`. `bin/check` runs the debug `swift test`, so the gate
   exercises both halves.
2. **A third stale comment exists.** `Tests/CumulusDataTests/QueryTests.swift`
   lines 33-34 say "documented on `Query.text`, not pinned (no death
   tests)". The issue names only `IndexTests.swift` and `DatabaseTests.swift`.
   This plan corrects all three, because leaving one behind keeps the false
   statement in the same test target. This is a one-line addition to the
   issue's scope; the approval gate can strike it.
3. **The doc comment on `Predicate.path(_:)`** reads "or a trap naming the
   model". The owner's issue comment calls this issue "a natural place to
   qualify it". This plan qualifies it (a `///` wording change only). The
   acceptance criterion "No behaviour change in
   `Sources/CumulusData/Predicate.swift`" still holds: no executable line in
   that file changes.

### What was probed while planning (2026-11-13)

- The exact test file in "Order of Operations" step 2 was written into a
  `git archive HEAD` copy of this repo (HEAD = `18473c4`, equal to
  `origin/master`) and run. Results: on Swift 6.4.2 (macOS)
  `swift build --build-tests` was clean under warnings-as-errors and
  `swift test --skip-build --filter PredicateTrapTests` passed 2 tests; in
  `swift:6.2-noble` (Swift 6.2.4, native filesystem) the same two commands
  built clean and passed 2 tests. Mutating the asserted substring to
  `Pot has no stored fjeld for` on macOS made both tests fail, and the
  failure output showed the captured stderr:
  `CumulusData/Predicate.swift:34: Fatal error: Pot has no stored field for \Pot.glaze?.colour?; paths into array elements and through optionals are not queryable (ADR 0013 §2)`.
  So the private file-scope model prints as the bare name `Pot`, and
  `Predicate<Pot>` needs no module qualification in this file.
- A dependency-free scratch package with the same shape (internal static
  `path` behind `@testable import`, a private model type, an optional-chain
  KeyPath literal inside the exit-test closure) was run in four
  configurations:

  | Toolchain | Configuration | `DEBUG` defined | Exit test passes | stderr contains `Pot has no stored field for` |
  |---|---|---|---|---|
  | Swift 6.4.2, macOS | `swift test` | yes | yes | yes (76 bytes of stderr) |
  | Swift 6.4.2, macOS | `swift test -c release` | no | yes | no (0 bytes) |
  | Swift 6.2.4, `swift:6.2-noble` | `swift test` | yes | yes | yes (1284 bytes, message plus backtrace) |
  | Swift 6.2.4, `swift:6.2-noble` | `swift test -c release` | no | yes | no (56 bytes, banner only) |

  This is what justifies `#if DEBUG` as the gate: SwiftPM defines `DEBUG`
  exactly where the message prints, on both toolchains.
- Not probed: `swift test -c release` on this repo itself. Nothing in the
  gate runs it, and this plan does not claim the whole suite passes in
  release. The `#if DEBUG` gate only ensures the new test is not the reason
  it would fail.

## Milestone

**M1** (ODM + views, the Prose public read path; `docs/PRD.md` §5). The
checklist entry is in `docs/issues/m1/README.md` under "Follow-ups filed
during M1":
`- [ ] #180 — Chore: pin the unresolvable-KeyPath trap with an exit test (follow-up from #134)`.

The Prose need that pulls it is the one behind #134 / ADR 0021: Prose's
`Publication` embeds settings structs (ADR 0013 §6), and a port author who
declares one optional and then queries, sorts, groups or indexes through it
gets no compile-time error. ADR 0021 decided the runtime trap is the
enforcement, and says of that trap: "not yet pinned by a test; #180 asks
for the pin". This issue supplies the pin, so the enforcement ADR 0021
relies on cannot be removed silently.

## ADR Coverage

No new API surface. The change is one test file, comment corrections, and
one `///` wording change on an internal function.

ADR 0021 (`docs/adr/0021-optional-embedded-is-enforced-at-runtime.md`)
covers the behaviour being pinned. It is **not amended**: its "Probe only …
#180 asks for the pin" clause stays as written, and the closing PR body
names the pinning test instead (the repo's convention for closing a pin an
ADR asked for; accepted ADRs are never edited in place, per
`docs/adr/README.md`).

## Files to Touch

- `Tests/CumulusDataTests/PredicateTrapTests.swift` — **new**. A private
  `@Embedded` struct, a private `@Model` with one optional property of that
  type, and a suite of two exit tests that pin the trap. A new file rather
  than an addition to `QueryTests.swift` or `ModelMacroTests.swift`: neither
  existing model file has both `@testable import CumulusData` and a model
  with an optional `@Embedded` property, and adding either to an existing
  file touches fixtures other tests depend on. A file that does not import
  Foundation or Vapor can also write `Predicate<Pot>` unqualified (issue
  #139's ambiguity does not arise).
- `Tests/CumulusDataTests/IndexTests.swift` — rewrite the closing comment
  (lines 168-173) so it no longer says "Swift Testing has no death tests".
- `Tests/CumulusDataTests/DatabaseTests.swift` — rewrite the closing comment
  (lines 227-229) the same way.
- `Tests/CumulusDataTests/QueryTests.swift` — rewrite the comment above
  `Plain` (lines 33-34), which carries the same stale claim as "(no death
  tests)". Not named by the issue; see Understanding point 2.
- `Sources/CumulusData/Predicate.swift` — the `///` line above
  `static func path` (line 31) only: say the message prints in debug builds.
  No executable change.
- `docs/issues/m1/README.md` — tick the `#180` box (line 141), in the same
  PR, per CLAUDE.md's progress-tracking rule.

Not touched: `docs/adr/0021-optional-embedded-is-enforced-at-runtime.md`,
`Package.swift` (SwiftPM picks the new test file up by directory),
`Tests/CumulusDataTests/ModelMacroTests.swift`,
`Tests/CumulusCoreTests/RequestLocalTests.swift`.

## Order of Operations

0. **Start from current master.** `git fetch origin master`; confirm the
   branch contains `origin/master` (`18473c4` or later) and rebase if not.
   Confirm the facts this plan relies on still hold:
   `grep -n "has no stored field for" Sources/CumulusData/Predicate.swift`
   prints one line, and
   `grep -rn "death test" Tests/CumulusDataTests` prints exactly three lines
   (`IndexTests.swift`, `DatabaseTests.swift`, `QueryTests.swift`). If
   either differs, stop and report rather than adapt silently.

1. **Read the shape being mirrored.**
   `Tests/CumulusCoreTests/RequestLocalTests.swift`, the test
   `readingOutsideAScopeTraps` (lines 105-112): `async throws`,
   `let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) { … }`,
   then
   `String(decoding: try #require(result).standardErrorContent, as: UTF8.self)`
   and `#expect(stderr.contains(…))`. That file uses no `#if os(...)` guard
   and no trait, and its exit-test closures refer to a file-scope `private`
   declaration; the new tests do the same. The exit-test closure runs in a
   child process and cannot capture local values, so the KeyPath is written
   as a literal inside the closure.

2. **Add `Tests/CumulusDataTests/PredicateTrapTests.swift`.** The following
   content was compiled and run during planning (see Understanding); it
   passes `swift format lint --strict` as written. Use it as is, adjusting
   only comments:

   ```swift
   import Testing

   @testable import CumulusData

   @Embedded
   private struct Glaze {
       var colour = "clear"
   }

   @Model("pots")
   private struct Pot {
       var id: ObjectID
       var glaze: Glaze?
   }

   @Suite("Unresolvable KeyPath trap")
   struct PredicateTrapTests {
       @Test("Predicate.path traps on a path through an optional @Embedded")
       func pathThroughAnOptionalEmbeddedTraps() async throws {
           let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
               _ = Predicate<Pot>.path(\Pot.glaze?.colour)
           }
           #if DEBUG
               let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
               #expect(stderr.contains("Pot has no stored field for"))
           #else
               _ = result
           #endif
       }

       @Test("the == operator reaches the same trap")
       func operatorThroughAnOptionalEmbeddedTraps() async throws {
           let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
               _ = \Pot.glaze?.colour == "blue"
           }
           #if DEBUG
               let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
               #expect(stderr.contains("Pot has no stored field for"))
           #else
               _ = result
           #endif
       }
   }
   ```

   Requirements on this file, whatever else is adjusted:
   - Add a `//` comment at the top of the suite (or above the `#if DEBUG`)
     stating: the trap fires in every configuration; a `preconditionFailure`
     message prints in debug builds only (ADR 0021), so the stderr assertion
     is a debug-configuration pin. Without it the `#if DEBUG` reads as an
     accident.
   - The `#else _ = result` branch is required: the repo builds with
     warnings as errors, and an unused `result` in a release build would be
     one.
   - The asserted substring is `"Pot has no stored field for"`: the model's
     type name followed by the stable prefix, as one contiguous string. This
     is stricter than two separate `contains` checks and satisfies the
     criterion "contains the model's type name and the substring
     `has no stored field for`". Do not extend the string past `for`: what
     follows is the stdlib's KeyPath rendering.
   - The model is never prepared, inserted or queried; the collection name
     `"pots"` is never sent to MongoDB. No `withApp`, no `TestDatabase`.
   - The first test satisfies the acceptance criterion literally (it calls
     `Predicate<M>.path(_:)`). The second pins that a public entry point an
     app developer writes reaches the same trap. If the second causes any
     difficulty, drop it rather than rework it; the issue requires "at least
     one".

3. **Verify step 2 alone.**
   `swift build --build-tests && swift test --skip-build --filter PredicateTrapTests`
   — expect 2 tests passed. Then prove the test can fail (a pin that cannot
   fail is not a pin): temporarily change the asserted substring to
   `"Pot has no stored fjeld for"`, rerun the filter, see both tests fail on
   the `contains` line, and revert. Do not mutate
   `Sources/CumulusData/Predicate.swift` for this.

4. **Correct the three stale comments.** Each replacement must be true after
   this PR, so none may say the traps it lists are pinned (they are not;
   only the unresolvable-KeyPath trap is). Suggested wording:

   - `IndexTests.swift` (lines 168-173): keep the first sentence listing the
     `preconditionFailure`s documented on `Index.init` and `Index.text`.
     Replace the last sentence with: these declaration errors are documented
     there and not pinned here; an exit test
     (`#expect(processExitsWith:)`) could pin them, as `PredicateTrapTests`
     does for the unresolvable KeyPath.
   - `DatabaseTests.swift` (lines 227-229): `req.db` before `connect()` is a
     `preconditionFailure` (a programmer error, like an unresolvable
     KeyPath, ADR 0013 §2), documented on `Request.db` and not pinned here;
     an exit test could pin it, as `PredicateTrapTests` does for the
     unresolvable KeyPath.
   - `QueryTests.swift` (lines 33-34): `Plain.where(…).text(_:)` traps
     naming the model (ADR 0016 §3) — documented on `Query.text`, not pinned
     by an exit test.

   After editing, `grep -rn "death test" Tests Sources` must print nothing.

5. **Qualify the doc comment in `Sources/CumulusData/Predicate.swift`.**
   Line 31 currently reads
   `/// The dotted BSON path of `keyPath`, or a trap naming the model.`
   Change it to say the trap's message, which names the model, prints in
   debug builds only, and cite ADR 0021. For example:
   "The dotted BSON path of `keyPath`, or a trap. A debug build prints a
   message naming the model first; a release build stops without one
   (ADR 0021)." Change nothing below the `///` lines. `git diff
   Sources/CumulusData/Predicate.swift` must show only comment lines.

6. **Tick the checklist.** In `docs/issues/m1/README.md` change
   `- [ ] #180 — Chore: pin the unresolvable-KeyPath trap …` to `- [x] …`.

7. **Run the gate.** `swift format --in-place --recursive Sources Tests Plugins`
   if lint complains, then `bin/check`. State the result in the PR body.

8. **Linux check.** CI is disabled, so run the new suite once in
   `swift:6.2-noble` on the container's native filesystem (pipe
   `git archive "$(git write-tree)"` or a tar of the tree into the
   container; a bind-mounted worktree is not the native filesystem):
   `swift build --build-tests && swift test --skip-build --filter PredicateTrapTests`.
   Expect 2 tests passed. A `Internal Error: dataCorrupted … "Corrupted
   JSON"` line during the build is harmless (ADR 0017). State the result in
   the PR body.

9. **Open the PR** against `master` with `Closes #180`. The body must:
   - name the pinning test:
     `PredicateTrapTests.pathThroughAnOptionalEmbeddedTraps` in
     `Tests/CumulusDataTests/PredicateTrapTests.swift` (and
     `operatorThroughAnOptionalEmbeddedTraps` if kept), and say it closes
     the pin ADR 0021 asked for without amending the ADR;
   - say the stderr assertion is a debug-configuration pin and why;
   - say `QueryTests.swift`'s comment was corrected although the issue
     named two files;
   - state the `bin/check` and container results.
   Commit message: imperative subject, body says it serves M1.

## Test Strategy

- **New suite:** `PredicateTrapTests` ("Unresolvable KeyPath trap") in
  `Tests/CumulusDataTests/PredicateTrapTests.swift`, Swift Testing, two
  cases:
  - `pathThroughAnOptionalEmbeddedTraps` — calls
    `Predicate<Pot>.path(\Pot.glaze?.colour)` inside
    `#expect(processExitsWith: .failure, observing: [\.standardErrorContent])`;
    in debug builds asserts stderr contains `Pot has no stored field for`.
  - `operatorThroughAnOptionalEmbeddedTraps` — the same through the public
    `==` operator.
- **No MongoDB.** Neither case opens a connection; they pass with Mongo
  stopped. They need no skip gate.
- **No platform guard.** `RequestLocalTests` runs its exit tests unguarded
  on macOS and Linux; `CumulusDataTests` is built on both (only
  `CumulusDataMacrosTests` is excluded on Linux).
- **Not asserted, on purpose:** anything after `for` in the message. The
  KeyPath renders as `\Pot.glaze?.colour?` (trailing `?`) today, and a
  computed component renders as an address on Linux; neither is promised.
- **Mutation check** (step 3) shows the assertion can fail.
- **Existing tests and goldens:** none change. The three comment edits and
  the doc-comment edit alter no test behaviour.
  `ModelMacroRuntimeTests.fieldPathTable` continues to pin the `nil`; the
  new suite pins what the `nil` becomes.
- **Gate:** `bin/check` (lint, build with tests, debug `swift test`), plus
  the container run in step 8. The CLI generator is untouched, so
  `CUMULUS_GENERATOR_BUILD=1` is not needed.

## Non-Goals

- **No change to what `Predicate.path(_:)` does.** In particular, do not
  switch `preconditionFailure` to `fatalError` so the message prints in
  release. That is a behaviour change, ADR 0021 describes the current
  behaviour, and the issue forbids it. If it is wanted, it is a new issue.
- **No edit to ADR 0021**, including its "not yet pinned by a test" clause.
- **No exit tests for the other documented traps**: `Index.init`'s empty
  key list and repeated path, `Index.text`'s four declaration errors,
  `Query.text` without a text index, `req.db` before `connect()`,
  `Predicate.bson`'s encoding failure. The comments are corrected to stop
  claiming they cannot be pinned; pinning them is a separate follow-up issue
  if wanted.
- **No array-element case** (`\Pot.tags.count`) and no computed-property
  case. The issue asks for the path through an optional embedded value.
- **No assertion on the KeyPath rendering**, and no assertion on the rest of
  the message ("paths into array elements …").
- **No new field on `Kitchen` or `Article`**, and no move of
  `fieldPathTable`. Existing fixtures stay as they are.
- **No shared exit-test helper** in `CumulusTesting` or elsewhere. Two call
  sites in one file do not justify one.
- **No `-c release` step added to `bin/check`**, and no attempt to make the
  rest of the suite pass in release.
- **No edits to old plans** under `docs/plans/` that repeat the "no death
  tests" phrase; they are records of what was believed then.
- **No doc-comment sweep** of other "traps naming the model" sentences
  (`Index.init`, `Index.text`, `Query.text`, `Request.db`). Only
  `Predicate.path`'s comment is in scope, because the owner's issue comment
  names it. The others carry the same debug-only caveat; suggest a follow-up
  issue in the PR body rather than fixing them here.

## Risks

- **Exit tests spawn a child process running the test binary.** They are
  already in the suite (`RequestLocalTests`, three cases) on both platforms,
  so this is not new machinery; the two new cases add two process spawns.
- **macOS may show a crash report or log a trap** for the child process.
  The existing exit tests behave the same way.
- **`#if DEBUG` depends on SwiftPM defining `DEBUG` in debug builds.**
  Probed true on both toolchains (table above). If a future toolchain or
  build system stops defining it, the stderr half silently stops running
  while the exit half still runs; the mutation check in step 3 is the way to
  notice.
- **The type name in the message is `\(M.self)`, the unqualified name.**
  A `private` file-scope struct prints as `Pot`, with no module or file
  discriminator (probed). Do not nest the model inside the suite struct
  without re-checking the string.

## Complexity Assessment

low — one new test file whose exact content was compiled and run on the
target during planning, three comment corrections, one doc-comment wording
change and a checklist tick; the only subtlety is the debug-only message,
which is handled by a probed `#if DEBUG` gate.
