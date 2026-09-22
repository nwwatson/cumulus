# Issue #36: Golden harness: decide what update mode blesses when a later stage fails

## Understanding

`GoldenRunner.update` (`Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift`)
writes every stage `GoldenCompiler.produce` returns, and `produce` re-runs the
lexer and parser independently of the driver (`try? Lexer(...).tokenize()`,
`try? Parser(...).parse()`). So a fixture the *parser* rejects still yields
`expected.tokens`, and a fixture *codegen* rejects yields `expected.tokens` and
`expected.ast`. The corpus convention — stated in `Goldens/README.md` ("A
rejected fixture has diagnostics and no later stages") — is that a rejected
fixture pins only `expected.diagnostics`, so every predecessor plan (#3, #5,
#7, #8, #35) told its implementer to delete the extra files by hand.

The issue was filed when three parser fixtures were affected. The blast
radius it predicted has arrived: all of #4–#8 have landed, and I measured the
behaviour on this worktree (`CUMULUS_UPDATE_GOLDENS=1 swift test --skip-build
--filter CumulusTemplatesTests.GoldenTests`, then `git status --porcelain`,
then `git clean -fq -- Tests/CumulusTemplatesTests/Goldens`): **one update run
creates 46 untracked files across 33 of the 44 `diagnostic-*` fixtures**. The
11 that stay clean are the ones the lexer itself rejects. Acceptance
criterion 2 ("update run twice leaves `git status` clean") fails today by 46
files, not 3.

The issue asks for a decision among three options, recorded in the README,
implemented in `GoldenRunner`, and pinned by a `GoldenHarnessTests` case.
Check mode is explicitly out of scope and stays byte-for-byte as it is.

### The decision: option 2 — a rejected fixture is diagnostic-only

Precisely: **when the compiler reports any `error:` for a fixture, update
mode writes `expected.diagnostics` and no stage file.** Warnings do not make
a fixture diagnostic-only — `warning-unused-children` compiles, so it pins
every stage *and* `expected.diagnostics`, exactly as #8 left it (this is the
"must read `error:` line" refinement #8's plan handed to this issue, already
recorded in the README's trap paragraph). The test for "any error" is
`Output.hasErrors`, which already exists in `GoldenRunner.compile` and is
already what check mode uses to explain a missing stage.

Why this option, against the code as it stands:

- **It is the contract the corpus already lives by.** 44 `diagnostic-*`
  fixtures, zero of which pin a stage; the README states the rule; every
  plan since #3 has enforced it by hand. Option 2 turns a convention six
  PRs have followed into what the tool does. Nothing in the corpus has to
  change, which is what acceptance criterion 3 demands.
- **Option 1 is the status quo, not a fix.** "Bless up to the first
  failure" is what `produce` already does — the lexer and parser *are* the
  stages before the failure. Choosing it would close the issue with the 46
  stray files still appearing.
- **Option 3 costs a manifest per fixture and buys nothing today.** No
  fixture wants to pin a stage *and* be rejected; the stage set is closed
  (`expected.html` is permanently `nil`, per `GoldenStage.html`'s doc and
  the README table) so there is no downstream issue that would need to
  declare stages per fixture. A manifest would also be a second place
  (beside the file listing itself) that says what a fixture pins, which
  can drift. CLAUDE.md's "no speculative features" applies to test tooling
  too.
- **Cost to downstream stage additions is zero.** A new `GoldenStage` case
  still plugs into `produce` and update mode unchanged; the only new rule
  is a single `guard` keyed on `hasErrors`, which is stage-agnostic.
- **It does not forbid a hand-pinned stage on a rejected fixture.** Check
  mode is untouched, so if a future fixture ever deliberately pins
  `expected.tokens` beside an `error:`, check mode still compares it; update
  mode just will not *create* or refresh it. That fixture would be the
  human's explicit choice, which is precisely the property the issue asks
  for ("no file appears that a human did not choose"). None exists, and the
  README will say the convention is diagnostics-only.

What update mode does **not** do under this decision: it does not delete a
stage file that is already checked in when the fixture becomes rejected.
`update`'s existing rule is "a stage the compiler cannot run is left alone
rather than deleted", and a fixture that starts being rejected after a
compiler change should surface as a check-mode failure on its stale
`expected.swift` ("the compiler reported errors, so the stage produced
nothing") for a human to resolve — the opposite failure (update mode silently
deleting reviewed goldens) is worse than the one this issue fixes.

## Milestone

M0 (PRD §5: "Template compiler handles the locked syntax end-to-end with
golden tests"). The Prose need is indirect but real: the golden corpus is the
contract Prose's templates are compiled against, and the M0 ledger
(`docs/issues/m0/README.md`, "Follow-ups filed during M0") lists #36 as one
of the open items before the M0 demo. The pull is the `/golden` authoring
loop itself — every Prose-driven diagnostic fixture added in M1+ would
otherwise keep re-creating files someone has to delete, and one day someone
will commit them.

## ADR Coverage

**No new API surface.** Nothing here is reachable by an app developer: the
change is inside the test target's harness (`GoldenRunner.update`), a
self-test fixture, and documentation. No ADR is needed and no `/design-api`
run. ADR 0002 (template language) is untouched — no syntax, type, signature
or compiler behaviour changes. The `Output.hasErrors` field the fix keys on
already exists.

## Files to Touch

- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift` — in
  `update`, skip the stage-writing loop when `output.hasErrors`; extend the
  doc comment on `update` with the rule and its reason. *(Amendment: the doc
  comment's "left for check mode to flag" clause overstates check mode —
  reword it; see Amendment step A2. No code change.)*
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/rejected-at-codegen/input.html`
  — new self-test fixture: lexes and parses cleanly, refused by codegen, so
  both `tokens` and `ast` are producible and must be withheld.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/rejected-at-codegen/expected.diagnostics`
  — its one pinned expectation, so the committed fixture passes check mode
  and documents what update mode is allowed to write.
- `Tests/CumulusTemplatesTests/GoldenHarnessTests.swift` — two new cases:
  update mode on the rejected fixture writes only `expected.diagnostics`;
  update mode on `pinned-warning` still blesses every stage (the negative
  control for the `error:`-not-`warning:` distinction). Reword the comment
  in `updateModeBlessesOutput` that says "blesses every stage the compiler
  can run".
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/README.md` — one table
  row for `rejected-at-codegen`; note that `pinned-warning` now also proves
  the update-mode side.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — replace the "One trap
  worth knowing" paragraph (the one that ends "#36 tracks the fix…") with
  the decision; add one sentence to the PENDING section recording that
  `layout-basic` and `component-children` are additionally asserted by hand
  in `ParserFullSyntaxTests` (the issue's Notes item). *(Amendment: the
  "Stage files are never deleted" sentence must distinguish `expected.swift`
  from `expected.tokens`/`expected.ast`, and the PENDING sentence must also
  name `LexerFullSyntaxTests`; see Amendment steps A1 and A3.)*
- `.claude/commands/golden.md` — step 2: one sentence saying a rejected
  fixture gets `expected.diagnostics` and nothing else, so the author is not
  surprised by the absence of `expected.tokens`.
- `docs/issues/m0/README.md` — tick the `#36` box under "Follow-ups filed
  during M0".

No file under `Sources/` changes. No file under `Goldens/*/` other than
`README.md` changes.

## Order of Operations

1. **Add the self-test fixture.** Create
   `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/rejected-at-codegen/input.html`
   containing exactly one line:

   ```
   <div { attrs }>hello</div>
   ```

   No `@template` header (a free identifier is fine — codegen never resolves
   names) and no HTML comment (the trap paragraph in the README explains
   why). Do **not** create `expected.diagnostics` yet.

2. **Write the regression test first, red.** In `GoldenHarnessTests.swift`
   add, following the scratch-copy shape of `updateModeBlessesOutput`:

   ```swift
   /// A rejected fixture pins only its diagnostics. The lexer and parser
   /// accept this input — `produce` could describe both — and update mode
   /// must not bless output for stages nobody chose to pin (#36).
   @Test("update mode on a rejected fixture writes only expected.diagnostics")
   func updateModeIsDiagnosticOnlyWhenRejected() throws
   ```

   Body: copy `fixture("rejected-at-codegen").directory` to a scratch
   directory (same `NSTemporaryDirectory()` + UUID + `defer` removal
   idiom), build `GoldenFixture(name: "rejected-at-codegen", directory:
   scratch)`, then assert:
   - `try GoldenRunner.update(copy) == ["expected.diagnostics"]`
   - the scratch directory's sorted listing is exactly
     `["expected.diagnostics", "input.html"]` (use
     `FileManager.default.contentsOfDirectory(atPath:)`, sorted — this is
     the assertion that catches a stray file, whatever stage it is for)
   - `GoldenRunner.check(copy).isEmpty`
   - `try GoldenRunner.update(copy).isEmpty` (idempotent)
   - the written diagnostics contain `"error: An interpolation inside a tag"`

   Note the first update in this test runs against a copy that has *no*
   `expected.diagnostics` (step 1 did not create one), which is what makes
   `touched == ["expected.diagnostics"]` meaningful. Once step 4 commits the
   file, the copy will already contain it and the first `update` would
   touch nothing — so the test must delete `expected.diagnostics` from the
   scratch copy before the first `update` call
   (`try FileManager.default.removeItem(at: copy.diagnosticsURL)`). Write
   it that way from the start.

   Add the negative control:

   ```swift
   /// A warning is not a rejection: the input compiles, so every stage is
   /// blessed beside the pinned warning — the `error:`-only rule from #8.
   @Test("update mode on a fixture that only warns still blesses every stage")
   func updateModeBlessesStagesBesideWarning() throws
   ```

   Body: scratch-copy `pinned-warning`; assert
   `try GoldenRunner.update(copy) == ["expected.tokens", "expected.ast", "expected.swift"]`
   (its `expected.diagnostics` already matches, so it is not in `touched`),
   then `GoldenRunner.check(copy).isEmpty` and a second `update` is empty.

   Run `swift test --filter CumulusTemplatesTests.GoldenHarnessTests`. The
   first new test must fail on the `touched` assertion (today it returns
   `["expected.tokens", "expected.ast", "expected.diagnostics"]`); the
   second must already pass.

3. **Make it green in `GoldenRunner.update`.** Wrap the stage loop:

   ```swift
   // A rejected fixture pins only its diagnostics. The lexer and parser
   // may have accepted the input — `produce` describes what they made of
   // it — but nobody chose to pin those stages, and blessing output nobody
   // read is what this harness exists to prevent (#36, Goldens/README.md).
   if !output.hasErrors {
       for stage in GoldenStage.allCases { … unchanged … }
   }
   ```

   Keep the diagnostics write/remove block exactly as it is. Update the
   `update` doc comment: after "a lexer-only build must not wipe goldens a
   later stage owns", add "and a rejected fixture gets `expected.diagnostics`
   only — a stage file already beside it is left for check mode to flag,
   never created and never deleted here." Re-run the harness suite: both
   new tests pass, all existing ones unchanged.

4. **Bless the fixture's own diagnostics.** The scratch-copy test never
   writes into the repo, so create
   `GoldenHarnessFixtures/rejected-at-codegen/expected.diagnostics` by
   hand, or by temporarily pointing `GoldenRunner.update` at the fixture
   from a scratch script — either way, read it. It should be:

   ```
   rejected-at-codegen.html:1:6: error: An interpolation inside a tag must be a whole attribute value — write name={ expr } or name="…{ expr }…"; for a conditional attribute use @if
       1 | <div { attrs }>hello</div>
         |      ^
   ```

   (Same message as `Goldens/diagnostic-interpolation-inside-tag`, at
   `1:6` because there is no header line.) Add
   `#expect(GoldenRunner.check(fixture("rejected-at-codegen")).isEmpty)`
   as a one-line case or fold it into the first new test before the copy —
   the committed fixture must pass check mode like `pinned-diagnostics`
   does. Confirm the directory holds exactly `input.html` and
   `expected.diagnostics`.

5. **Prove acceptance criterion 2 on the real corpus.** From a clean tree:

   ```
   CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusTemplatesTests.GoldenTests
   git status --porcelain
   CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusTemplatesTests.GoldenTests
   git status --porcelain
   ```

   Both `git status` outputs must be empty and the test log must contain no
   `golden: rewrote` line. (Before step 3 the same command prints 33
   `rewrote` lines and 46 `??` paths.) Put both outputs in the PR body.
   Note: the filter must be spelled `CumulusTemplatesTests.GoldenTests` —
   `--filter "Golden files"` (the suite's display name, as written in
   `docs/plans/issue-8.md`) matches nothing.

6. **Documentation.**
   - `Goldens/README.md`, section "Working on these": delete the paragraph
     beginning "One trap worth knowing: update mode writes `expected.tokens`
     and `expected.ast` even for a fixture that is rejected *during*
     codegen…" through "…must read 'a fixture whose `expected.diagnostics`
     has an `error:` line is diagnostic-only'." Replace with a paragraph
     stating the contract in the README's voice, e.g.:

     > Update mode writes what a fixture is allowed to pin. A fixture the
     > compiler rejects — any `error:` in its diagnostics — gets
     > `expected.diagnostics` and nothing else, even though the lexer and
     > parser may have accepted the input and could describe it: those
     > stages were never chosen, and output nobody read is not a contract
     > (#36). A fixture that only *warns* compiles, so it pins every stage
     > beside its `expected.diagnostics`. Stage files are never deleted by
     > update mode: a fixture that starts being rejected keeps its stale
     > `expected.swift` until check mode's "the compiler reported errors"
     > failure makes a human decide.

     Keep the following "Another trap worth knowing" (HTML comment) paragraph.
   - Same file, "PENDING fixtures" section, after "No fixture is pending
     today; `component-children` was, until #7 landed it.": add "While
     `layout-basic` and `component-children` were pending, their ASTs were
     pinned in Swift instead; `ParserFullSyntaxTests` still asserts those
     trees by hand beside the goldens, so a golden refresh cannot move them
     silently." (This is the issue's Notes item; the assertions did *not*
     have to move — #6/#7 kept both.)
   - `GoldenHarnessFixtures/README.md`: add the row
     `| rejected-at-codegen | update mode on a fixture the compiler rejects writes expected.diagnostics and nothing else, even though the lexer and parser accept the input (#36) |`
     and extend the `pinned-warning` row with "…and update mode still
     blesses every stage beside it".
   - `.claude/commands/golden.md`, step 2: append "A fixture the compiler
     rejects gets `expected.diagnostics` and nothing else — do not expect
     `expected.tokens` beside it."
   - `docs/issues/m0/README.md`: `- [x] #36 — …`.

7. **Gate.** `swift format --in-place --recursive Sources Tests Plugins`,
   then `bin/check` (which refuses to run if `CUMULUS_UPDATE_GOLDENS` is
   still exported — unset it first). Commit staging explicit paths; the
   commit body names M0.

## Test Strategy

Swift Testing, suite `GoldenHarnessTests` ("Golden harness"), which is where
harness behaviour is already pinned:

- **New:** `updateModeIsDiagnosticOnlyWhenRejected` — the regression test
  the issue asks for. Its load-bearing assertion is the exact directory
  listing after update (`["expected.diagnostics", "input.html"]`), which
  fails for any stage that leaks, present or future. It also asserts
  `touched`, check-mode pass, and idempotence.
- **New:** `updateModeBlessesStagesBesideWarning` — guards the
  `hasErrors`-not-`diagnostics != nil` distinction so a future "simplify" to
  "has diagnostics ⇒ diagnostic-only" would break the warning corpus
  visibly.
- **New (one line):** the committed `rejected-at-codegen` fixture passes
  check mode, like `pinned-diagnostics`.
- **Existing, unchanged and must stay green:** `updateModeBlessesOutput`
  (clean input still blesses tokens/ast/swift in order),
  `updateModeRemovesStaleDiagnostics` (`unexpected-success` compiles
  cleanly, so its path is untouched by the guard), `updateSkipsPending`.
- **Corpus (`GoldenTests`, "Golden files"):** no golden changes. Check mode
  is unchanged in code, so all 84 cases pass as before; the update-mode
  double run in step 5 is the acceptance proof and goes in the PR body
  rather than a test (a test that runs update mode against the real corpus
  would be a test that mutates the source tree).

No goldens under `Goldens/` change and no existing self-test fixture
changes; this is not a regression because check-mode semantics are
untouched and the only behavioural change is what update mode *withholds*.
No Mongo, no generator, no `swiftc` tests are involved.

*(Amendment: the second build pass adds no test and changes no test. It is
wording only — see the Amendment's "Tests" paragraph for why a test would be
the wrong instrument.)*

## Non-Goals

- **Do not change check mode** — not even to add "a rejected fixture must
  not pin a stage" (which would be the natural mirror of this rule). The
  issue fences check mode off. If a reviewer wants the mirror, file a
  follow-up; today no fixture would trip it.
- **Do not make update mode delete stage files** from a fixture that has
  become rejected, and do not remove `expected.tokens`/`.ast` from any
  fixture — none exist to remove. The existing "left alone rather than
  deleted" rule stands.
- **Do not implement option 3** (a manifest / `PINS` file / per-fixture
  stage list), and do not add a `GoldenStage.diagnostics` case or an
  `expected.warnings` file. No fixture needs them.
- **Do not change `GoldenCompiler.produce`** to stop re-running the lexer
  and parser on a rejected fixture. Producing the stages is harmless and
  check mode's "output changed" path for a hand-pinned stage relies on it;
  the fix belongs at the write, not the read.
- **Do not touch the 44 `diagnostic-*` fixtures**, their diagnostics text,
  or the compiled corpus (`Tests/CumulusViewTests/CompiledGoldens/`).
  Acceptance criterion 3 is "keep exactly the files they have today".
- **Do not edit historical plans** (`docs/plans/issue-{3,5,7,8,35}.md`) to
  remove their "delete by hand" instructions; they record what was true
  when they were executed.
- **Do not re-enable CI or edit `.github/workflows/ci.yml`**; the gate is
  `bin/check`.
- **Do not add a `--filter "Golden files"` fix** anywhere; just use the
  type-name filter in the PR body.

## Risks

- **Low mechanical risk; the trap is in the test, not the fix.** The
  scratch copy of `rejected-at-codegen` will contain the committed
  `expected.diagnostics`, so the test must delete it before the first
  `update` or `touched` comes back empty and the test proves nothing.
  Step 2 spells this out.
- **`Output.hasErrors` is derived from `TemplateCompiler.Result.errors`**
  (`Sources/CumulusTemplates/TemplateCompiler.swift`), which is also what
  makes `swift` `nil`. If a future stage reported an error without going
  through the driver's error list, update mode would bless again — but the
  same future change would also break check mode's "produced nothing"
  explanation, so it is caught by the existing tests.
- **The self-test fixture's diagnostic text is a copy of a codegen
  message.** If #5's placement wording ever changes, this fixture's
  `expected.diagnostics` changes with `diagnostic-interpolation-inside-tag`
  — a one-line refresh, and the harness tests only assert the substring
  `"error: An interpolation inside a tag"`, so choose that prefix carefully
  if the message is reworded. Not a regression; it is the same coupling
  `pinned-diagnostics` already has to the lexer's message.
- **`bin/check` and the update probe.** Anyone who exports
  `CUMULUS_UPDATE_GOLDENS=1` in their shell for step 5 and forgets to unset
  it will have `bin/check` refuse to run; that is by design.

## Complexity Assessment

**low** — the code change is one `if !output.hasErrors` guard in a test
helper plus a two-file fixture and two scratch-copy tests modelled on
existing ones; the issue's "medium" label priced in the decision, which the
corpus's 46-stray-file measurement makes unambiguous.

---

## Amendment (2026-09-22) — second build pass after PR #67 review

**Status of the original plan:** implemented in PR #67 (commit `2f8f0f4`,
"Pin only diagnostics when a golden fixture is rejected"). The decision —
option 2, keyed on `Output.hasErrors` — stands and is not revisited here.
The `if !output.hasErrors` guard in `GoldenRunner.update` is correct and
**does not change**. Everything above this line is a historical record; only
this section describes the second pass.

### What review found

Two pieces of prose written by PR #67 claim check mode is the backstop for a
stale stage file beside a fixture that has become rejected:

1. `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift:166-170`,
   the doc comment on `update`: "a stage file already beside it is left for
   check mode to flag, never created and never deleted here."
2. `Tests/CumulusTemplatesTests/Goldens/README.md:244-247`: "Stage files are
   never deleted by update mode: a fixture that starts being rejected keeps
   its stale `expected.swift` until check mode's 'the compiler reported
   errors' failure makes a human decide."

Both are true only for `expected.swift`. I re-read `GoldenRunner.check`
(lines 49-104) to confirm: the "the compiler reported errors, so the stage
produced nothing" branch is reached only when `output.stages[stage]` is
`nil`. `GoldenCompiler.produce` re-runs the lexer and parser independently
of the driver (the very fact the original Understanding section is built
on), so for a codegen-rejected fixture `stages[.tokens]` and `stages[.ast]`
are non-nil and check mode takes the *compare* branch. The reviewer's
scratch-copy measurement on `rejected-at-codegen`:

| State | `check` | `update` touched |
|---|---|---|
| matching stale `expected.tokens` beside rejected fixture | `[]` — passes silently | `[]` |
| that file drifted (`// DRIFT` appended) | `output changed.` | `[]` — cannot repair it; check still fails afterward |
| stale `expected.swift` beside rejected fixture | "the compiler reported errors, so the stage produced nothing." | — |

So a `tokens`/`ast` file beside a rejected fixture is invisible while it
matches, and once it drifts it is a dead end that only `rm` resolves —
update mode will not rewrite it (before #67 it would have). The corpus has
no such file today (all 44 `diagnostic-*` fixtures checked), so nothing is
broken. The exposure is prospective and the README currently tells the
person who will hit it — most likely the #5/escaping author converting a
passing fixture into a rejected one — the wrong thing.

**This is a documentation-accuracy finding, not a code defect.** The
original plan's own "What update mode does not do" paragraph (Understanding,
last paragraph) made the same overstatement; this amendment corrects the
shipped prose, not the plan's history.

### Steps

Three edits, all prose, all in the test target. Do them in this order so the
README (the durable reference) is right before the doc comment that points
at it.

**A1. `Tests/CumulusTemplatesTests/Goldens/README.md`, "Working on these"
section.** Replace the final sentence of the #36 paragraph — from "Stage
files are never deleted by update mode:" through "makes a human decide." —
with exactly:

> Stage files are never deleted by update mode. A fixture that starts being
> rejected keeps its stale `expected.swift` until check mode's "the compiler
> reported errors" failure makes a human decide; a stale `expected.tokens`
> or `expected.ast` is *not* flagged while it still matches what the lexer
> and parser make of the input (check mode compares it like any pinned
> stage), and update mode will not rewrite it once it drifts — delete it by
> hand.

This is the reviewer's wording plus one parenthetical naming *why* the file
is invisible (check mode compares it), so a reader does not have to
rediscover the `produce` re-run to understand the sentence. Keep the rest
of the paragraph and the following "Another trap worth knowing" paragraph
unchanged.

**A2. `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift`, doc
comment on `update` (lines 164-170).** Replace the second sentence — "And a
rejected fixture gets `expected.diagnostics` only — a stage file already
beside it is left for check mode to flag, never created and never deleted
here." — with exactly:

```swift
    /// A stage the compiler cannot run is left alone rather than deleted — a
    /// lexer-only build must not wipe goldens a later stage owns. And a
    /// rejected fixture gets `expected.diagnostics` only: no stage file is
    /// created or rewritten here, and none is deleted. A stale one beside a
    /// rejected fixture is the human's to remove — check mode flags
    /// `expected.swift` but silently compares `expected.tokens`/`.ast`
    /// (Goldens/README.md, "Working on these").
```

The first sentence is unchanged; only the "And a rejected fixture…" sentence
onward is new. Do not touch the inline comment inside the method body
(lines 180-184) — it states the *reason* for the guard and is still
accurate. Do not touch the guard.

**A3. `Tests/CumulusTemplatesTests/Goldens/README.md`, "PENDING fixtures"
section, last sentence (lines 229-231).** The reviewer's nit earns its
place: `LexerFullSyntaxTests` (`Tests/CumulusTemplatesTests/LexerTests.swift`,
`@Suite("Lexer full syntax")`) hand-pins the token kinds of the same four
golden inputs (`layout-basic/input.html`, `layout-basic/layout.html`,
`component-children/input.html`, `component-children/card.html`) that
`ParserFullSyntaxTests` (`ParserTests.swift`, `@Suite("Parser full syntax")`)
hand-pins the trees for, reading them via `GoldenCorpus.goldens` exactly
the same way, and its own doc comment already claims "a golden refresh
cannot silently move them". A refresh that moves `expected.tokens` has a
second reconciliation to do and the README should say so. Replace:

> `ParserFullSyntaxTests` still asserts those trees by hand beside the
> goldens, so a golden refresh cannot move them silently.

with:

> `ParserFullSyntaxTests` still asserts those trees by hand beside the
> goldens, and `LexerFullSyntaxTests` their token kinds, so a golden refresh
> cannot move either silently.

Five words added; no other sentence in that section changes.

**A4. Gate.** `swift format lint --recursive Tests` (A2 is inside a doc
comment, so the formatter should have nothing to say, but run it), then
`bin/check` with `CUMULUS_UPDATE_GOLDENS` unset. Stage the two files
explicitly. The commit body names M0 and says the change is prose only. Do
not touch `docs/issues/m0/README.md` in this pass — the #36 box is already
ticked and stays ticked; the follow-up box below is added *only if* the
follow-up is actually filed.

### Tests

**No test change is needed, and none should be added.** I agree with the
reviewer that this is wording only. Specifically:

- The only observable behaviour the new prose describes — a matching stale
  `expected.tokens` beside a rejected fixture passes check mode, and update
  mode leaves a drifted one alone — is *not a behaviour we want*. Pinning it
  in `GoldenHarnessTests` would be a regression test for a gap, and it would
  have to be deleted the day the follow-up below lands. The right instrument
  for a gap is an issue, not a test that enshrines it.
- The existing cases (`updateModeIsDiagnosticOnlyWhenRejected`,
  `updateModeBlessesStagesBesideWarning`, `rejectedAtCodegenFixtureKind`,
  and the three older update-mode cases) already pin everything the code
  does; this pass changes no code.
- The doc-comment edit does not touch any `@Test` display name or any
  string the harness emits, so no golden, no self-test fixture, and no
  `GoldenHarnessFixtures/README.md` row moves.

`bin/check` passing after A1-A3 is the whole proof.

### Recommendation: file a follow-up for check mode

**Yes — recommend filing an M0 follow-up**, but do not file it from this
pass; the orchestrator asks the user first. The coherent fix is for check
mode to *refuse* a stage file beside an `error:` fixture, the natural mirror
of the update-mode rule and the item the original plan's Non-Goals already
said to "file a follow-up" for. The reviewer's table shows why the gap is
worth an issue rather than a README footnote: the file is invisible until it
drifts, and then the only remedy is one the tool cannot perform. Now that
update mode can no longer refresh such a file, the mirror rule costs nothing
in lost workflow — the file was never a contract anyone chose. It is M0
because it is a property of the golden harness that every M1+ diagnostic
fixture inherits, and it is small (one branch in `GoldenRunner.check`, one
self-test fixture copy, one README sentence).

Sketch of the issue body, for the orchestrator to present:

> **Golden harness: check mode should refuse a stage file beside a rejected
> fixture** (`area:templates`, `kind:gap`; from #36 review)
>
> Since #67, update mode writes only `expected.diagnostics` for a fixture
> whose compile reports an `error:`. Check mode has no mirror rule: because
> `GoldenCompiler.produce` re-runs the lexer and parser independently of
> the driver, a stale `expected.tokens` or `expected.ast` beside a rejected
> fixture is silently *compared* (passes while it matches, "output changed"
> once it drifts), and update mode will not rewrite it, so the only remedy
> is `rm`. Only `expected.swift` gets the "the compiler reported errors, so
> the stage produced nothing" failure. Acceptance: in `GoldenRunner.check`,
> when `output.hasErrors` and any stage file exists, fail with a message
> that names the file and says a rejected fixture pins only
> `expected.diagnostics` (delete the file or fix the input); a
> `GoldenHarnessTests` case proves it on a scratch copy of
> `rejected-at-codegen` with a stale `expected.tokens` added; the 44
> `diagnostic-*` fixtures and `warning-unused-children` are unaffected
> (warnings are not rejection); `Goldens/README.md` "Working on these" and
> the `GoldenRunner.update` doc comment drop the "delete it by hand" caveat
> in favour of "check mode refuses it". Check-mode semantics were out of
> scope for #36, which is why this is separate.

If it is filed, the same commit adds a box under "Follow-ups filed during
M0" in `docs/issues/m0/README.md`, in the existing format:
`- [ ] #<n> — Golden harness: check mode should refuse a stage file beside a rejected fixture (from #36 review)`.
Adding that box is the *filer's* job (CLAUDE.md: "add a box for any
follow-up issue filed against the milestone"), not this build pass's.

### Non-Goals for this pass

- Do not change `GoldenRunner.check` — still out of scope for #36; that is
  what the follow-up is for.
- Do not add a test that pins the silent-compare behaviour (see Tests).
- Do not "fix" `GoldenCompiler.produce` to stop re-running the lexer and
  parser on a rejected fixture; the original Non-Goals still apply, and it
  would also break the deliberate hand-pinned-stage path check mode
  supports.
- Do not rewrite the original plan's Understanding paragraph that contains
  the same overstatement; the plan is a record of what was believed when it
  was executed, and this amendment is the correction.
- Do not run `gh issue create`.

### Complexity Assessment for this pass

**Unchanged: low.** Three prose edits in two files, no code, no tests, no
goldens; the only judgement call (whether the lexer-suite nit earns a
clause) is settled above.

---

## Amendment 2 (2026-09-22) — doc-comment precision

**Status:** PR #67 carries two commits — `2f8f0f4` (the `if !output.hasErrors`
guard, original plan) and `c0a7b5a` (the prose corrections, Amendment 1).
Re-review of `c0a7b5a` accepted the README wording and found one
imprecision in the `GoldenRunner.update` doc comment. This is the third build
pass: **one doc comment, no code, no tests, no README.** Amendment 1's text
above is left as written; where this section disagrees with it, this section
wins.

### What review found, and what I verified

`Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift:170-172`
currently says:

```swift
    /// rejected fixture is the human's to remove — check mode flags
    /// `expected.swift` but silently compares `expected.tokens`/`.ast`
    /// (Goldens/README.md, "Working on these").
```

That states the *codegen*-rejected case as if it were the general one. The
reviewer probed a scratch copy of the parser-rejected
`Goldens/diagnostic-unclosed-component` and found a stale `expected.ast`
beside it **is** flagged — only `expected.tokens` is silently compared there.

I confirmed this by reading the code rather than taking the probe on trust:

- `GoldenStage.swift:58-72` (`GoldenCompiler.produce`): `.tokens` re-runs
  `Lexer(...).tokenize()` alone; `.ast` re-runs the lexer *and*
  `Parser(...).parse()`; `.swift` returns the driver's `compiled.swift`,
  which is `nil` whenever the driver reported an error. Each `try?` turns a
  throw into `nil`.
- `GoldenRunner.swift:68-95` (`check`): a pinned stage with
  `output.stages[stage] == nil` and `output.hasErrors` gets "the compiler
  reported errors, so the stage produced nothing"; a pinned stage with a
  non-nil value goes to the compare branch and fails only on "output
  changed".

So per rejecting stage:

| Rejected by | `expected.tokens` | `expected.ast` | `expected.swift` |
|---|---|---|---|
| lexer | flagged | flagged | flagged |
| parser | **compared** | flagged | flagged |
| codegen | **compared** | **compared** | flagged |

**The true rule: check mode flags the rejecting stage and every stage after
it, and silently compares the stages before it.** My reading of `check`
confirms the reviewer's "flagged iff at or after the rejecting stage"
exactly; there is no fourth case (a warning-only fixture has
`hasErrors == false` and every stage non-nil, so it never reaches either
error branch).

The current wording errs in the safe direction — a reader assumes *less*
protection than exists and deletes by hand, which is right in every row of
the table — so this is precision, not a correctness fix.

**The README needs no change.** I re-read
`Tests/CumulusTemplatesTests/Goldens/README.md:245-251` ("Working on
these"). Its sentence is conditional: a stale `expected.tokens` or
`expected.ast` "is *not* flagged while it still matches what the lexer and
parser make of the input (check mode compares it like any pinned stage)".
Beside a parser-rejected fixture the parser makes nothing of the input, so
an `expected.ast` cannot match and the condition is simply never met — the
sentence stays true in all three rows. It is the durable explanation the
doc comment points at, and it is already correct. Plan no edit to it.

### The one edit

**B1. `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift`, doc
comment on `update`.** Replace the block at lines 164-172 with exactly:

```swift
    /// Rewrites expectations in place. Returns the paths touched.
    ///
    /// A stage the compiler cannot run is left alone rather than deleted — a
    /// lexer-only build must not wipe goldens a later stage owns. And a
    /// rejected fixture gets `expected.diagnostics` only: no stage file is
    /// created or rewritten here, and none is deleted. A stale one beside a
    /// rejected fixture is the human's to remove — check mode flags the
    /// rejecting stage and every stage after it, but silently compares the
    /// stages before it (Goldens/README.md, "Working on these").
```

Only the last three lines differ from what is checked in; the first six are
byte-identical and are shown so the block can be pasted whole. The wrap
stays at the file's existing ~80-column doc-comment width (well inside the
`.swift-format` `lineLength` of 110), and the formatter does not reflow
comments, so `swift format lint` has nothing to say.

This also resolves the review nit: the half-abbreviation
`` `expected.tokens`/`.ast` `` is gone rather than expanded — naming stages
by position ("the rejecting stage and every stage after it") is what makes
the sentence true for all three rows, so no file name belongs in it. The
README, which the comment cites, carries the file names.

**B2. Gate.** `swift format lint --recursive Tests`, then `bin/check` with
`CUMULUS_UPDATE_GOLDENS` unset. Stage `GoldenRunner.swift` explicitly (and
this plan, if it is committed in the same pass). Commit body names M0 and
says the change is a doc comment only. `docs/issues/m0/README.md` is not
touched — the #36 box stays ticked.

### No code change

The `if !output.hasErrors` guard at `GoldenRunner.swift:187` and the inline
comment above it (lines 182-186) are untouched. The inline comment states
the guard's *reason* and makes no claim about check mode, so it is not
affected by this finding. `GoldenRunner.check` is still out of scope for
#36.

### No test change

No test is added or modified. The one-line reason, carried over from
Amendment 1: the contractual half — update mode never creates or rewrites a
stage file beside a rejected fixture — is already pinned by the on-disk
listing assertion (`["expected.diagnostics", "input.html"]`) in
`updateModeIsDiagnosticOnlyWhenRejected`, and pinning check mode's
silent-compare behaviour would enshrine a gap that the follow-up below
exists to close and would then have to un-pin. A doc comment cannot be
tested; `bin/check` passing after B1 is the whole proof.

### Complexity Assessment

Unchanged: **low**. Three doc-comment lines in a test helper; the only work
is confirming the rule, which the table above does.

### Follow-up sketch, revised

The follow-up is **not** filed in this pass (no `gh issue create`); the
orchestrator asks the user first. Amendment 1's sketch described the hole as
"a stale `expected.tokens` or `expected.ast` beside a rejected fixture is
silently compared … only `expected.swift` gets the failure", which is the
codegen row generalised. Now that the rule is known, the sketch should name
the hole precisely so the filer scopes the test correctly. Revised body,
replacing Amendment 1's sketch in full:

> **Golden harness: check mode should refuse a stage file beside a rejected
> fixture** (`area:templates`, `kind:gap`; from #36 review)
>
> Since #67, update mode writes only `expected.diagnostics` for a fixture
> whose compile reports an `error:`. Check mode has no mirror rule. Because
> `GoldenCompiler.produce` re-runs the lexer and parser independently of the
> driver, check mode flags a stale stage file only for the rejecting stage
> and every stage after it ("the compiler reported errors, so the stage
> produced nothing") and silently *compares* the stages before it — passes
> while it matches, "output changed" once it drifts, and update mode will
> not rewrite it, so the only remedy is `rm`. Concretely, the hole is:
> `expected.tokens` beside a parser- or codegen-rejected fixture, and
> `expected.ast` beside a codegen-rejected fixture. Everything beside a
> lexer-rejected fixture, `expected.ast` beside a parser-rejected fixture,
> and `expected.swift` beside any rejected fixture are already flagged.
>
> Acceptance: in `GoldenRunner.check`, when `output.hasErrors` and any stage
> file exists, fail with a message that names the file and says a rejected
> fixture pins only `expected.diagnostics` (delete the file or fix the
> input) — this subsumes the existing "produced nothing" branch for rejected
> fixtures, so the two messages should be reconciled rather than stacked. A
> `GoldenHarnessTests` case proves it on a scratch copy of
> `rejected-at-codegen` with a stale `expected.tokens` *and* `expected.ast`
> added (the two files the codegen row lets through); a second scratch copy
> of a parser-rejected input with a stale `expected.tokens` covers the
> parser row. The 44 `diagnostic-*` fixtures and `warning-unused-children`
> are unaffected (warnings are not rejection). `Goldens/README.md` "Working
> on these" and the `GoldenRunner.update` doc comment drop the "delete it
> by hand" caveat in favour of "check mode refuses it". Check-mode semantics
> were out of scope for #36, which is why this is separate.

Everything else in Amendment 1's "Recommendation" — M0, the `docs/issues/m0/
README.md` box being the filer's job, the box format — stands.

### Non-Goals for this pass

- Do not edit `Tests/CumulusTemplatesTests/Goldens/README.md`; verified
  correct above.
- Do not edit the inline comment inside `update`, the guard, or
  `GoldenRunner.check`.
- Do not add a test pinning the per-stage flag/compare table; it is the
  follow-up's gap, not #36's contract.
- Do not add a `case .html` note to the doc comment — `expected.html` is
  never produced and never pinned (README table), so its row in the
  flag/compare table is moot.
- Do not reword Amendment 1 or the original plan; this section is the
  correction of record.
