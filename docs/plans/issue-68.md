# Issue #68: Golden harness: check mode should refuse a stage file beside a rejected fixture

## Understanding

PR #67 (#36) made update mode diagnostic-only for a rejected fixture: when
`GoldenRunner.compile` reports `output.hasErrors`, `update` writes
`expected.diagnostics` and neither creates, rewrites nor deletes any stage
file. Check mode was fenced off from that change and still treats a stage
file beside a rejected fixture positionally, because
`GoldenCompiler.produce` re-runs the lexer (`.tokens`) and lexer+parser
(`.ast`) independently of the driver:

```swift
guard let actual = output.stages[stage] else {
    if output.hasErrors { /* "the compiler reported errors, so the stage produced nothing." */ }
    else                { /* "pinned, but the compiler cannot run the '…' stage yet." */ }
    continue
}
if normalize(expected) != normalize(actual) { /* "output changed." + diff */ }
```

So a stage file at or after the rejecting stage is nil and gets the
"produced nothing" failure, while a stage file *before* the rejecting stage
(`expected.tokens` beside a parser- or codegen-rejected input,
`expected.ast` beside a codegen-rejected input) is compared like a pinned
stage: silent while it matches, "output changed." once it drifts, and since
#67 update mode will not repair it — `rm` is the only remedy.

The issue asks for one uniform rule in `GoldenRunner.check`: **any stage
file beside a rejected fixture is a failure**, with a message that names the
file and says a rejected fixture pins only `expected.diagnostics` (delete
the file, or fix the input). That message *replaces* the `hasErrors` half of
the nil-guard rather than stacking on it; the `!hasErrors` half ("cannot run
the stage yet", exercised by `unavailable-stage` for `.html`) stays. Warnings
are not rejection: `hasErrors` is `!errors.isEmpty`
(`TemplateCompiler.swift:111`), so `warning-unused-children` and
`pinned-warning` — which pin every stage beside a `warning:` — are
unaffected.

Verified against the tree at HEAD (`b6049f4`):

- `GoldenRunner.swift:49-104` is the check loop quoted above;
  `GoldenRunner.swift:164-172` is the `update` doc comment carrying the
  "human's to remove … silently compares the stages before it" caveat.
- `Goldens/README.md:260-265` carries the "delete it by hand" caveat.
- No test pins the string "produced nothing" (grep over `Tests/`), so
  reconciling it into the new message breaks nothing.
- All 44 `diagnostic-*` corpus fixtures hold exactly
  `expected.diagnostics` + `input.html`; `warning-unused-children` holds
  tokens/ast/swift/diagnostics. The rule therefore changes no corpus
  verdict.
- `GoldenHarnessFixtures/` has **no parser-rejected fixture**:
  `pinned-diagnostics` and `unexpected-success` are lexer-rejected
  (`Unterminated '{ … }' interpolation`), `rejected-at-codegen` is
  codegen-rejected. The issue's second test ("a scratch copy of a
  parser-rejected input") needs a new harness fixture, `rejected-at-parser`
  — that is the one addition beyond the issue's literal list.
- `docs/issues/m0/README.md:136` already has an unticked `- [ ] #68 …` box
  under "Follow-ups filed during M0"; it gets ticked in this PR.

There is no `docs/reviews/issue-36-pr-67.md`; the review lives in PR #67's
review comment, whose table (matching stale `tokens` → `[]`; drifted →
"output changed."; stale `swift` → "produced nothing") is what the new test
turns from an observation into a refusal.

## Milestone

M0 (template compiler). The pulling need is the same as #36's: #4/#5-style
work converts fixtures between passing and rejected, and every M1+ Prose
view diagnostic fixture inherits the harness's rules. A stage file that
check mode compares silently and update mode cannot repair is a trap that
the next fixture conversion walks into; both modes must agree on what a
rejected fixture may pin.

## ADR Coverage

No new API surface — test tooling only (`Tests/CumulusTemplatesTests/`).
No ADR needed.

## Files to Touch

- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift` — in
  `check`, add the rejected-fixture refusal before the nil-guard and drop
  the `hasErrors` arm of that guard; reword the `update` doc comment's last
  sentence to say check mode refuses the stale file.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/rejected-at-parser/input.html` —
  new: a lexer-clean, parser-rejected input (dangling `@else`).
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/rejected-at-parser/expected.diagnostics` —
  new: the pinned parser error, in the rendered `file:line:col:` format.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/README.md` — add the
  `rejected-at-parser` row; extend the `rejected-at-codegen` row to say
  check mode refuses stale stage files beside it (#68).
- `Tests/CumulusTemplatesTests/GoldenHarnessTests.swift` — two new
  scratch-copy tests (codegen row, parser row) plus a one-line passing test
  for the new fixture.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — "Working on these":
  replace the "delete it by hand" sentence with the check-mode refusal.
- `.claude/commands/golden.md` — step 2, one clause: check mode refuses a
  stage file beside a rejected fixture.
- `docs/issues/m0/README.md` — tick the existing `#68` box (line 136).

Nothing under `Sources/` changes. No corpus fixture under `Goldens/`
changes.

## Order of Operations

1. **Add the parser-rejected harness fixture.** Create
   `GoldenHarnessFixtures/rejected-at-parser/input.html`:

   ```html
   <p>before</p>
   @else {
     <p>never</p>
   }
   ```

   The lexer accepts this (`@else` is a directive token); the parser throws
   `ParseError.danglingElse` (`Parser.swift:277`), so the driver returns
   `swift: nil` with one error and `produce(.tokens)` is non-nil — exactly
   the parser row of the issue's table. Write `expected.diagnostics` by
   hand, modelled on `Goldens/diagnostic-dangling-else/expected.diagnostics`
   (the position moves from `3:1` to `2:1` because this input has no
   leading comment line):

   ```
   rejected-at-parser.html:2:1: error: '@else' has no matching '@if'
       2 | @else {
         | ^
   ```

   Then confirm it by running the harness against it (step 3's
   `rejectedAtParserFixtureKind`): if the hand-written text is off, check
   mode prints the "diagnostics changed." diff, which is the correction.
   Add the README row (step 6). No `expected.tokens` goes beside it — that
   is the whole point.

2. **Change `GoldenRunner.check`.** Inside the stage loop, immediately after
   `pinnedAny = true`, add the refusal and `continue`; then remove the
   `if output.hasErrors { … } else { … }` split from the nil-guard, leaving
   only the "cannot run the stage yet" message:

   ```swift
   for stage in GoldenStage.allCases {
       let url = fixture.url(for: stage)
       guard let expected = read(url) else { continue }
       pinnedAny = true

       // A rejected fixture pins only its diagnostics — the mirror of the
       // update-mode rule (#36). Whether the lexer or parser could still
       // describe the input is beside the point: nobody chose to pin that
       // stage, and a file update mode will never rewrite must not be
       // compared as if it were a contract (#68).
       if output.hasErrors {
           failures.append(
               """
               \(fixture.name)/\(stage.filename): the compiler rejected the input, and a \
               rejected fixture pins only \(GoldenStage.diagnosticsFilename). Delete the \
               file, or fix the input.
               \(output.diagnostics ?? "")
               """
           )
           continue
       }

       guard let actual = output.stages[stage] else {
           failures.append(
               """
               \(fixture.name)/\(stage.filename): pinned, but the compiler cannot run the \
               '\(stage.rawValue)' stage yet. Remove the expectation or land the stage.
               """
           )
           continue
       }

       if normalize(expected) != normalize(actual) { /* unchanged */ }
   }
   ```

   Keep the trailing `\(output.diagnostics ?? "")` line: the old
   "produced nothing" branch printed the diagnostics so the reader could see
   which stage rejected, and that is still the fastest way to decide between
   "delete the file" and "fix the input". The message must contain the
   literal `pins only expected.diagnostics` — the tests below assert that
   substring, and it is the phrase the issue's acceptance criterion names.
   `expected` becomes unused on the rejected path only; it is still read by
   the compare branch, so no warning-as-error fires (verify with `swift
   build --build-tests` — warnings are errors in this target, #62).

   Ordering note: `checkDiagnostics` runs before the loop and is untouched.
   A rejected fixture with a stale stage file *and* no
   `expected.diagnostics` therefore reports both "no expected.diagnostics is
   checked in" and the refusal — two distinct faults, two messages, as the
   harness already does for compound mistakes. `checkPending` runs first and
   is untouched: a PENDING fixture never reaches this loop.

3. **Reword the `update` doc comment** (`GoldenRunner.swift:164-172`).
   Replace the final sentence — from "A stale one beside a rejected
   fixture is the human's to remove" through `"Working on these").` — with:

   ```swift
   /// A stale one beside a rejected fixture is check mode's to refuse: any
   /// stage file beside a rejected fixture fails the fixture until it is
   /// deleted or the input is fixed (#68; Goldens/README.md, "Working on
   /// these").
   ```

   The first two sentences and the inline comment inside the method body
   (`// A rejected fixture pins only its diagnostics. …`) are unchanged; the
   `if !output.hasErrors` guard is unchanged.

4. **Tests** (`GoldenHarnessTests.swift`, see Test Strategy for bodies):
   `rejectedAtParserFixtureKind`, `checkModeRefusesStaleStagesBesideCodegenRejection`,
   `checkModeRefusesStaleTokensBesideParserRejection`. Place them after
   `updateModeIsDiagnosticOnlyWhenRejected` so the update-mode rule and its
   check-mode mirror read together.

5. **`Goldens/README.md`, "Working on these".** Replace the passage from
   "Stage files are never deleted by update mode." through "delete it by
   hand." (lines 259-265) with:

   > Stage files are never deleted by update mode, and check mode refuses
   > any that sit beside a rejected fixture: any `expected.*` stage file
   > next to an `error:` fails the run with "a rejected fixture pins only
   > `expected.diagnostics`" — whether or not it still matches what the
   > lexer or parser make of the input — until you delete the file or fix
   > the input (#68). So converting a passing fixture into a rejected one
   > is: change the input, run update mode (which writes
   > `expected.diagnostics`), delete the stage files check mode now names.

   *(Amended after PR #89 review: the original text enumerated
   `expected.tokens`, `expected.ast` or `expected.swift`; the rule is "any
   stage file" — it covers `expected.html` and any stage added later — so
   the sentence says that instead of listing today's three.)*

   The preceding sentences of the paragraph ("Update mode writes what a
   fixture is allowed to pin … pins every stage beside its
   `expected.diagnostics`.") and the following "Another trap worth knowing"
   paragraph are unchanged.

6. **`GoldenHarnessFixtures/README.md`.** Append the row:

   > | `rejected-at-parser` | a lexer-clean input the parser rejects (dangling `@else`); `expected.tokens` copied beside it is refused by check mode even though the lexer could still describe the input (#68) |

   and extend the `rejected-at-codegen` row's cell with: "; check mode
   refuses a stale `expected.tokens`/`expected.ast` copied beside it,
   matching or drifted (#68)".

7. **`.claude/commands/golden.md`, step 2.** Change the final sentence
   "A fixture the compiler rejects gets `expected.diagnostics` and nothing
   else — do not expect `expected.tokens` beside it." to "A fixture the
   compiler rejects gets `expected.diagnostics` and nothing else — check
   mode refuses any `expected.tokens`/`.ast`/`.swift` beside it, so delete
   those when an input becomes rejected."

8. **Tick `docs/issues/m0/README.md:136`** (`- [ ] #68 …` → `- [x] #68 …`).

9. **Gate.** `swift format lint --recursive Tests`, then `bin/check` with
   `CUMULUS_UPDATE_GOLDENS` unset. Additionally run the safe update-mode
   probe from memory (`CUMULUS_UPDATE_GOLDENS=1 swift test --skip-build
   --filter CumulusTemplatesTests.GoldenTests` after `swift build
   --build-tests`, then `git status --porcelain`) and confirm it touches
   nothing — this change is check-mode only, so a corpus rewrite proves
   update mode is untouched. Stage explicit paths (the `.claude/agent-memory`
   directory is versioned; never `git add -A` blindly). The commit body names
   M0. State the `bin/check` result in the PR body.

## Test Strategy

All in `@Suite("Golden harness") GoldenHarnessTests`, using the existing
scratch-copy idiom (`NSTemporaryDirectory()/cumulus-golden-<UUID>`, `defer`
removal). No corpus golden changes. No goldens are regenerated.

**`@Test("a fixture rejected at the parser, pinning only diagnostics, passes") func rejectedAtParserFixtureKind()`**
`#expect(GoldenRunner.check(fixture("rejected-at-parser")).isEmpty)` —
the committed fixture is a valid diagnostics-only fixture, and this is also
what validates the hand-written `expected.diagnostics` in step 1.

**`@Test("check mode refuses every stale stage file beside a codegen-rejected fixture") func checkModeRefusesStaleStagesBesideCodegenRejection()`**
*(Amended after PR #89 review — see the Amendment section; the original
version wrote only `tokens` and `ast` and expected two failures.)*
Scratch-copy `rejected-at-codegen`. Take `let output = try
GoldenRunner.compile(copy)` and `#expect(output.hasErrors)`. Write three
stage files, one per row of the table in Understanding:

- `expected.tokens` with *exactly* `output.stages[.tokens]` — the matching
  file, the case that was silent before;
- `expected.ast` with `output.stages[.ast]! + "\n// DRIFT\n"` — the drifted
  file, the case that said "output changed." before;
- `expected.swift` with any stale content (e.g. `"// stale\n"`) —
  `#expect(output.stages[.swift] == nil)` first, because this is the
  nil-stage path the deleted "produced nothing" branch used to handle, and
  it is the only one of the three on which that branch could ever have
  fired.

Then:

- `let failures = GoldenRunner.check(copy)`; `#expect(failures.count == 3)`
  — no "output changed.", no "produced nothing", no "no
  expected.diagnostics" (the copy keeps its committed diagnostics, so
  `checkDiagnostics` is clean).
- Each message contains `pins only expected.diagnostics`; one contains
  `rejected-at-codegen/expected.tokens`, one
  `rejected-at-codegen/expected.ast`, one
  `rejected-at-codegen/expected.swift`; none contains `output changed`;
  none contains `produced nothing`. The count of exactly 3 together with
  the `produced nothing` negative is what proves the two messages were
  *reconciled*, not stacked: on master the `swift` file alone produced the
  old message, so a stacked implementation would yield 4 failures or leak
  the old string.
- `#expect(try GoldenRunner.update(copy).isEmpty)` and all three files
  still exist afterwards — update mode neither repairs nor deletes them
  (#36 contract re-asserted from the check-mode side, so the "only remedy
  is `rm`" statement in the README is proven, not assumed).
- Delete all three files; `#expect(GoldenRunner.check(copy).isEmpty)` —
  the named remedy works.

**`@Test("check mode refuses a stale expected.tokens beside a parser-rejected fixture") func checkModeRefusesStaleTokensBesideParserRejection()`**
Scratch-copy `rejected-at-parser`. `#expect(output.stages[.tokens] != nil)`
and `#expect(output.stages[.ast] == nil)` — pins that this fixture really
is the parser row (lexer describes it, parser does not). Write
`expected.tokens` with the matching `output.stages[.tokens]`. Check: exactly
one failure, containing `rejected-at-parser/expected.tokens` and
`pins only expected.diagnostics`. Delete the file; check is empty.

**Existing tests that must keep passing, and why this is not a regression:**

- `rejectedAtCodegenFixtureKind`, `diagnosticsFixtureKind`,
  `updateModeIsDiagnosticOnlyWhenRejected`: the committed rejected fixtures
  hold no stage file, so the new branch never fires on them.
- `updateModeBlessesStagesBesideWarning`, `pinnedWarning`, and the corpus
  fixture `warning-unused-children` under `GoldenTests`: `hasErrors` is
  false for warning-only output, so all three stage files are compared as
  before (acceptance criterion 4).
- `unavailableStage`: `expected.html` beside a clean input still hits the
  surviving nil-guard arm and its "cannot run" message is unchanged.
- `GoldenTests` over all 44 `diagnostic-*` fixtures: each holds exactly
  `expected.diagnostics` + `input.html`, so no verdict changes. `bin/check`
  green is the proof.

No test asserted the removed "the compiler reported errors, so the stage
produced nothing" string (grep over `Tests/`), so its disappearance breaks
nothing; the new tests assert its absence so it cannot come back stacked.

## Non-Goals

- **Do not change `GoldenRunner.update`** beyond the doc comment. The
  `if !output.hasErrors` guard, "never deletes a stage file", and the
  `touched` shapes are #36's settled contract; this issue adds the reading
  half only. In particular do not make update mode delete stale stage files
  "for symmetry" — the issue's Out of scope names that explicitly.
- **Do not make check mode auto-delete** the offending file. Check mode
  reports; humans delete.
- **Do not touch `GoldenCompiler.produce`** — e.g. making `.tokens`/`.ast`
  return `nil` when the driver reported errors so the old nil-guard would
  catch them. That would also stop `compile` from describing the stages for
  the diagnostic-only tests above, and the issue asks for a rule in `check`,
  not a change to the seam.
- **Do not change the message shape for companion fixtures** (`<name>/expected.tokens` vs
  the on-disk `part.expected.tokens`). Every existing stage message uses
  `stage.filename` the same way; harmonising that is a separate nit.
- **Do not add a `rejected-at-lexer` fixture or test.** The lexer row is
  fully covered already (all stages nil → refused); `pinned-diagnostics` is
  that fixture, and the new branch fires for it identically.
- **Do not rewrite historical plans** (`docs/plans/issue-5.md:81`,
  `issue-7.md:777`, `issue-8.md:265/581`, `issue-36.md`) that tell their
  implementers to "delete by hand" — those are records of what was true
  when they were written. Only the live docs (`Goldens/README.md`,
  `GoldenHarnessFixtures/README.md`, `.claude/commands/golden.md`, the
  `update` doc comment) change.
- **Do not edit any corpus fixture under `Goldens/`** or regenerate any
  golden. Nothing there is in the refused state.
- **Do not add the refusal to `checkPending`** — a PENDING fixture already
  fails on any expectation at all.

## Risks

- **Hand-written `expected.diagnostics` for the new fixture.** Update mode
  is not run over `GoldenHarnessFixtures/` (`GoldenTests` iterates
  `Goldens/` only), so the text is transcribed by hand; a wrong column or
  caret line shows up as "diagnostics changed." in
  `rejectedAtParserFixtureKind` with a diff — cheap to correct, but the
  implementer must not "fix" it by copying whatever check prints without
  reading it against `diagnostic-dangling-else`.
- **Message-substring coupling.** Three tests assert `pins only
  expected.diagnostics`. The implementer must build the string from
  `GoldenStage.diagnosticsFilename` and keep the phrase intact through
  swift-format's line wrapping (use the `\` continuation inside the
  multi-line literal as the neighbouring messages do).
- **Warnings-as-errors.** Restructuring the loop must not leave `expected`
  or `actual` unused on any path; the compare branch still uses both.
- **Trailing-newline normalisation in the test.** `output.stages[.tokens]`
  has no trailing newline; `normalize` handles either way, and the refusal
  fires before any comparison, so writing the raw string is fine — but the
  "drifted" `expected.ast` should append `"// DRIFT\n"` after a newline so
  the file is unambiguously different if anyone later reads it.
- **Linux.** Pure Foundation/Swift Testing file I/O already used by the
  neighbouring tests; no new platform surface. CI is disabled, so
  `bin/check` locally is the gate; a `swift:6.2-noble` probe is not
  required for this change (no path-case or Glibc surface).

## Complexity Assessment

**low** — agree with the `complexity:low` label. One `if` plus one deleted
`else` in `GoldenRunner.check`, one two-file harness fixture, three
scratch-copy tests in an existing idiom, and four prose edits; no source
target, no corpus golden, no ADR moves.

## Amendment (review of PR #89, 2026-09-23)

**Status:** the plan above landed on
`issue-68-check-mode-refuses-stage-file-beside-rejected` as commit
`e49559d`. The check-mode branch, the `rejected-at-parser` fixture, the
parser-row test, and the prose edits are correct and do not change. This
amendment fixes one should-fix and one nit from the review; nothing else
moves.

### Finding 1 (should-fix): the `produced nothing` negative proves nothing

`GoldenHarnessTests.swift:188`,
`#expect(!failures.contains { $0.contains("produced nothing") })`, sits in
a test that writes only `expected.tokens` and `expected.ast` beside
`rejected-at-codegen`. On a codegen rejection `GoldenCompiler.produce`
returns non-nil for both, so `output.stages[stage]` is never nil for either
file and the deleted "the compiler reported errors, so the stage produced
nothing" branch could not have fired for this input even on master. The
negative assertion is vacuous, and the test therefore does not demonstrate
acceptance criterion 2 (the two messages are reconciled, not stacked).

**Fix — `checkModeRefusesStaleStagesBesideCodegenRejection`, same scratch
copy, three concrete edits:**

1. After the `ast` write, add the `swift` row — the nil-stage path the old
   branch owned:

   ```swift
           // expected.swift is the one stage the old "produced nothing"
           // branch could reach here: codegen refused the input, so
           // `produce(.swift)` is nil. Writing it proves the two messages
           // are reconciled into one, not stacked.
           #expect(output.stages[.swift] == nil)
           try "// stale\n".write(to: copy.url(for: .swift), atomically: true, encoding: .utf8)
   ```

2. Change the count and add the third file name:

   ```swift
           let failures = GoldenRunner.check(copy)
           #expect(failures.count == 3)
           #expect(failures.allSatisfy { $0.contains("pins only expected.diagnostics") })
           #expect(failures.contains { $0.contains("rejected-at-codegen/expected.tokens") })
           #expect(failures.contains { $0.contains("rejected-at-codegen/expected.ast") })
           #expect(failures.contains { $0.contains("rejected-at-codegen/expected.swift") })
           #expect(!failures.contains { $0.contains("output changed") })
           #expect(!failures.contains { $0.contains("produced nothing") })
   ```

   Keep the two negatives. With the `swift` file present, `produced
   nothing` is now a live regression guard: reinstating the old `hasErrors`
   arm of the nil-guard (stacking) would either add a fourth failure or
   leak the old string, and both assertions catch it.

3. Extend the follow-up steps to the third file — update mode leaves it
   alone, deleting all three makes check pass:

   ```swift
           #expect(try GoldenRunner.update(copy).isEmpty)
           #expect(FileManager.default.fileExists(atPath: copy.url(for: .tokens).path))
           #expect(FileManager.default.fileExists(atPath: copy.url(for: .ast).path))
           #expect(FileManager.default.fileExists(atPath: copy.url(for: .swift).path))

           try FileManager.default.removeItem(at: copy.url(for: .tokens))
           try FileManager.default.removeItem(at: copy.url(for: .ast))
           try FileManager.default.removeItem(at: copy.url(for: .swift))
           #expect(GoldenRunner.check(copy).isEmpty)
   ```

Rename the display name to `"check mode refuses every stale stage file
beside a codegen-rejected fixture"` and extend the doc comment's
parenthetical to name the third copy: "… (the tokens copy below), has
drifted (the ast copy), or was never producible at all (the swift copy —
the one the old 'produced nothing' branch handled) …". The function name
is unchanged. Test Strategy above has been rewritten to match.

Why `expected.swift` and not `expected.html`: `.html` is also nil here, but
it is nil for *every* fixture (never produced) and is the `unavailable-stage`
case; writing it would prove the refusal precedes the "cannot run" arm, which
is true but not the finding. The finding is about the arm that was deleted,
and `swift` is the stage it handled. Do not add a fourth file.

No other test changes. The parser-row test is unaffected: `expected.tokens`
beside `rejected-at-parser` is the only file the parser row lets through,
and the `ast`/`swift` rows for that fixture are the lexer-row shape already
covered by `pinned-diagnostics`-style nil stages.

### Finding 2 (nit): README enumerates three file names

`Goldens/README.md:261` reads "an `expected.tokens`, `expected.ast` or
`expected.swift` next to an `error:`". The rule the code implements is
`for stage in GoldenStage.allCases`, i.e. any stage file — including
`expected.html` today and any stage added later — so the enumeration
understates it and will go stale the day a stage is added. Cheap and inside
this issue: replace that clause with "any `expected.*` stage file next to
an `error:`". Step 5 above now carries the corrected paragraph. Nothing
else in the paragraph moves; `GoldenHarnessFixtures/README.md` and the
`update` doc comment already say "any stage file" and need no edit.

Not handled: the review's note that "44 `diagnostic-*` fixtures" is a
stale count. That figure lives in the issue body, not in the repo, so there
is nothing to edit here.

### Gate for the amendment

`swift format lint --recursive Tests`, then `bin/check` with
`CUMULUS_UPDATE_GOLDENS` unset. Two files change:
`Tests/CumulusTemplatesTests/GoldenHarnessTests.swift` and
`Tests/CumulusTemplatesTests/Goldens/README.md`. Stage them explicitly.
The commit body names M0 and cites the #89 review finding.
