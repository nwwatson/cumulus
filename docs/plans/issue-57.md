# Issue #57: Hand `cumulus dev`'s output contract and first build numbers to #27 / #26

## Understanding

#13 shipped `cumulus dev`, which prints a handful of one-line status
messages. Two later M0 issues depend on those messages: #27 (the demo
script, `bin/demo-m0`) will grep them, and #26 (the rebuild-time baseline)
wanted the first hand-measured numbers. This issue asks for both to be
written down somewhere durable — not in a PR body or a plan file — so #27
can cite the lines instead of re-reading `DevLoop.swift`.

Half of the work is already done. `docs/perf/inner-loop.md` § History
records the #13 data points verbatim (macOS `built in 138.0s` /
`rebuilt in 4.5s`, range 3.9–5.0 s; Linux container `5.8s` / `2.3s`), #26
is closed (2026-09-22), and a comment on #57 says "#26's half of this is
done … the output-contract half is #27's". So **AC2 is satisfied as-is**;
this plan verifies it and does not touch the perf doc.

What remains is the output contract (AC1) and the hand-off to #27 (AC3).
#27 is open and has no implementation, so "#27 asserts against the
documented lines" cannot be proven from this repo today. The interpretation
planned against: write the contract doc, make it the source that the code
comments and the existing `DevLoopTests` pin point at, and leave a comment
on #27 naming the doc and the exact grep anchors. When #27 is implemented
its script must cite `docs/cli/dev-output.md`; that is #27's acceptance
work, not this issue's.

**Where the issue text and the code disagree** (the doc must follow the
code, not the issue):

1. The Tailwind degrade line is not `tailwind: no tailwindcss binary in
   bin/ or on PATH; skipping CSS (…)`. The real suffix is fixed text:
   `tailwind: no tailwindcss binary in bin/ or on PATH; skipping CSS (install the standalone CLI to build public/tailwind.css)`
   (`Sources/cumulus/Dev/DevRunner.swift:179-181`; `Tailwind.outputPath`
   is the constant `public/tailwind.css`).
2. The issue lists three "stable by contract" lines but `DevLoop` has a
   fourth outcome the issue omits — a failed **first** build:
   `build failed after N.Ns — nothing to serve yet; save a change to rebuild`
   (`DevLoop.swift:92`, pinned by `DevLoopTests` "a failed first build
   serves nothing and says so"). #27's script starts `cumulus dev` cold,
   so this is the line it would see if the generated app did not compile;
   the doc records it as part of the contract.
3. `cumulus dev` also prints lines the issue does not mention:
   `building App…` (start), `server exited (status N); waiting for a
   change to rebuild`, `tailwind: watching app/assets/tailwind/application.css into public/tailwind.css`,
   `tailwind: could not start <path> (<error>); continuing without it`,
   `tailwind exited (status N); continuing without it`. The doc lists
   these as *informational — not contract* so #27 knows not to grep them.
4. The duration is `%.1f` seconds, rounded half-up
   (`DevLoop.format`: `.milliseconds(349)` → `0.3s`, `.seconds(84.2)` →
   `84.2s`). The issue's `N.Ns` shorthand is right but the doc should say
   "one decimal place, no thousands separator, rounded" so a grep for
   `rebuilt in [0-9]+\.[0-9]s` is derivable.
5. The failure lines contain a Unicode em dash (`—`) and the start line a
   Unicode ellipsis (`…`). The doc should tell #27 to anchor on the
   ASCII-only fragments `built in `, `rebuilt in `, and
   `still serving the previous build` (exactly what the #13 plan's
   hand-off named), not on the full line.
6. Stream: all of these go to **stdout** via
   `FileHandle.standardOutput.write` (unbuffered), while the child
   `swift build`, the `App serve` process, and `tailwindcss` inherit the
   parent's stdout/stderr, so their output is interleaved. #27 must read
   stdout and not assume the contract lines are the only lines there.
7. The macOS warm-rebuild *range* "3.9–5.0 s" has no source other than the
   issue body itself (PR #55's body reports a single `rebuilt in 4.5s`).
   The perf doc already records it as "range 3.9–5.0 s across runs"; that
   stays as is, attributed to #57.

## Milestone

M0 (docs/PRD.md §5). Prose need: none directly — this is a chore on the
M0 critical path pulled by #27, which is the M0 exit ritual ("every
milestone ends with a running, deployable artifact and a demo script",
PRD §5; WORKFLOW.md step 5). `docs/issues/m0/README.md` lists #57 under
"Follow-ups filed during M0" as "before #27". The Prose need that pulls
#27 is the epic's acceptance line itself: an app developer runs
`cumulus new` → `cumulus dev` → edits a template → sees the rebuild.

## ADR Coverage

No new API surface. This issue writes documentation, code comments, and an
issue comment; it adds no type, command, flag, or template syntax. The
printed strings already exist and are already tested.

## Files to Touch

- `docs/cli/dev-output.md` — **new.** The output contract: the four
  contract lines (built / rebuilt / failed-with-server / failed-first),
  the Tailwind degrade line verbatim, the duration format, the stream,
  the grep anchors #27 should use, the informational lines that are *not*
  contract, and a pointer to `docs/perf/inner-loop.md` § History for the
  numbers. Also names the test that pins each line.
- `Sources/cumulus/Dev/DevLoop.swift` — the `format` doc comment
  (lines 107–108) currently says the *draft* `docs/issues/m0/04-m0-demo-script.md`
  greps the lines; repoint it at `docs/cli/dev-output.md`. Comment-only
  change; no behaviour.
- `Sources/cumulus/Dev/DevRunner.swift` — one `///`/`//` line above the
  Tailwind degrade `say(…)` (line 179) noting the wording is recorded in
  `docs/cli/dev-output.md`. Comment-only.
- `Tests/CumulusCLITests/DevLoopTests.swift` — a one-line comment on the
  suite (or on `durationIsPrintedEveryCycle`) saying the string literals
  are the contract pinned by `docs/cli/dev-output.md` and must change
  together. No assertion changes.
- `docs/issues/m0/README.md` — tick `#57` (line 128).
- GitHub, not a file: `gh issue comment 27` pointing at
  `docs/cli/dev-output.md` and listing the three grep anchors plus the
  cold-failure line, so #27's implementer finds the contract without
  reading `DevLoop.swift`.

Not touched, deliberately: `docs/perf/inner-loop.md` (already has the
numbers), `Sources/cumulus/AppTemplate/README.md` (already describes the
lines with examples; editing it would require the
`CUMULUS_GENERATOR_BUILD=1` gate for no gain), `docs/issues/m0/04-m0-demo-script.md`
(a filed draft; the live issue is #27).

## Order of Operations

1. Verify AC2 is already met: confirm `docs/perf/inner-loop.md` § History
   contains the PR #55 / #57 bullet with `138.0s`, `4.5s`, `3.9–5.0 s`,
   `5.8s`, `2.3s`, and that `gh issue view 26` is CLOSED. No edit.
2. Re-derive the contract from code, not from this plan or the issue:
   `grep -n '\.print(\|say(' Sources/cumulus/Dev/*.swift` and copy each
   literal exactly (em dash, ellipsis, the Tailwind suffix). Confirm
   `Tailwind.entryPath` / `outputPath` values for the interpolated lines.
3. Write `docs/cli/dev-output.md`. Suggested shape (keep it to one
   screen; this is a reference card, not a design doc):
   - Title, one sentence: what `cumulus dev` prints, why the wording is
     frozen (#27 greps it), and where it goes (stdout, interleaved with
     inherited child output).
   - **Contract lines** table: literal line · when · pinned by (test
     name). Four rows from `DevLoop` plus the Tailwind degrade row (note
     the Tailwind row has no unit test — `startTailwind` is private and
     the line is emitted through `say`; it is contract by doc and by the
     PR #55 manual run, see Risks).
   - **Duration format**: one decimal, rounded half-up, `s` suffix, no
     separators; examples `0.3s`, `84.2s`, `138.0s`.
   - **Grep anchors for #27**: `built in `, `rebuilt in `,
     `still serving the previous build`, `nothing to serve yet` — ASCII
     only, with a note on the non-ASCII characters in the full lines.
     First build is `built in`, every later one `rebuilt in`.
   - **Informational lines (not contract)**: the list from Understanding
     item 3, marked "may change without notice; do not assert on them".
   - **Numbers**: one line linking `docs/perf/inner-loop.md` § History
     and § Baseline; do not duplicate the table.
4. Repoint the code comments (`DevLoop.swift` `format` doc comment;
   one comment at the Tailwind degrade `say` in `DevRunner.swift`; one
   comment in `DevLoopTests.swift`). Run `swift format lint` — comments
   are still subject to line-length.
5. Tick `#57` in `docs/issues/m0/README.md`.
6. `bin/check`. The generator template did not change, so the
   `CUMULUS_GENERATOR_BUILD=1` run is not required.
7. Open the PR (branch off `master`, body states the `bin/check` result
   and names M0). Stage paths explicitly; never `git add -A`
   (`.claude/agent-memory/**` is versioned).
8. After the PR merges, `gh issue comment 27` with the doc path and the
   anchors (step 3's "Grep anchors" list, copied), and note that the
   cold-failure line is the one to expect if the generated app fails to
   compile. Then close #57 with a comment naming the doc and the #27
   comment. (Doing the #27 comment after merge means the path it cites
   exists on `master`.)

## Test Strategy

No new test code; the contract is already pinned and this issue makes the
doc the thing those pins cite.

- `Tests/CumulusCLITests/DevLoopTests.swift`, suite `cumulus dev loop`:
  - "the duration is printed every cycle" pins `built in 84.2s`,
    `rebuilt in 2.9s`, `rebuilt in 0.3s` (first vs later build, and the
    rounding).
  - "a failed build keeps the previous server" pins
    `build failed after 1.5s — still serving the previous build`.
  - "a failed first build serves nothing and says so" pins
    `build failed after 3.0s — nothing to serve yet; save a change to rebuild`.
  - "a server exit is reported and waits for a change" pins the
    informational `server exited …` line — the doc must list that line as
    informational even though it is tested, because #27 has no reason to
    assert on it.
  Every literal in the new doc must be copied from these tests or from
  the source; the implementer should diff the doc's code spans against
  `grep -o '"[^"]*"' Sources/cumulus/Dev/DevLoop.swift` by eye.
- The Tailwind degrade line has no unit pin (private method, `say` to
  stdout). It is covered by `TailwindTests` "locate returns nil when
  absent" for the *condition* and by the PR #55 manual run for the
  *wording*. Adding a seam to test the wording is a Non-Goal.
- Goldens: none involved. Mongo: none involved. Generator: unchanged.
- No existing test or golden changes.

## Non-Goals

- Do not add a test that reads `docs/cli/dev-output.md` from disk and
  cross-checks it against `DevLoop` output. It needs repo-root discovery
  from `#filePath`, and the string-literal pins in `DevLoopTests` already
  break the build on any wording change; the doc drifting is caught by
  the comment trail added in step 4.
- Do not refactor `DevRunner.say` / `startTailwind` to inject an output
  sink so the Tailwind line can be unit-pinned. Follow-up if #27 ends up
  grepping it (it should not — Tailwind is out of #27's scope per its
  issue body).
- Do not change any printed wording, even to "improve" it (for example
  replacing the em dash with `-` to make grepping easier). The issue is
  about freezing the strings; changing them is exactly what it forbids.
- Do not write `bin/demo-m0` or `docs/demos/m0.md`; those are #27.
- Do not re-measure build times or add rows to
  `docs/perf/inner-loop.md`; #26 is closed and #59/#60 own its
  follow-ups.
- Do not edit `Sources/cumulus/AppTemplate/README.md`; it already
  describes the lines with examples and touching it triggers the
  generator gate for no benefit.
- Do not edit `docs/issues/m0/04-m0-demo-script.md`; it is the filed
  draft, and `/expand-milestone` must not re-create it. The live target
  is issue #27 itself.
- Do not add a `docs/cli/` index or a general CLI reference. One file
  for this one command's output.

## Risks

- **Doc/code drift is only guarded by string pins in tests and
  comments.** Someone rewording a line will hit the test failure, see the
  comment, and (hopefully) update the doc. Acceptable for a reference
  card; the alternative (a doc-reading test) is a Non-Goal above.
- **The Tailwind degrade line is contract-by-doc only** (no unit test).
  If its wording changes, nothing fails. Low consequence: #27 is told not
  to grep it.
- **AC3 is not fully closable here.** #27 is unimplemented; the best this
  repo can do is publish the contract and leave the pointer on #27. If a
  reviewer expects an in-repo proof that "#27 asserts against the
  documented lines", the answer is that #27's own plan must cite
  `docs/cli/dev-output.md` — record that expectation in the #27 comment.
- **Ordering with #27.** The m0 README says #57 is "before #27". If #27 is
  picked up concurrently, its implementer should be told the doc path
  early (the comment in step 8 can be posted from the PR branch before
  merge, citing the branch, if timing demands it).

## Complexity Assessment

low — one new reference doc transcribed from existing string literals,
three comment-only source touches, a checklist tick, and one issue
comment; half the acceptance criteria are already met by #26's closure.

## Amendment 1 — review fixes (PR #79)

**Doc-only.** This amendment changes one file, `docs/cli/dev-output.md`,
and nothing else: no Swift, no tests, no goldens, no perf doc, no
checklist. It folds review findings 2–4 from
`docs/reviews/issue-57-pr-79.md` (§ Non-blocking) into the open PR #79 on
branch `issue-57-dev-output-contract-baseline`. Finding 1 is excluded
(see Non-Goals below). The original plan sections above are unchanged;
where this amendment supersedes one of them it says so.

### What the review found, verified

Each claim was checked against the current files before planning:

- **Finding 2 — "Numbers" over-cites.** `docs/perf/inner-loop.md`
  § Baseline (lines 43–77) is `bin/bench-rebuild`'s `CumulusFixtures`
  table: a different target (the fixture package, not a `cumulus new`
  app) measured a different way (scripted SwiftPM timings, not
  `cumulus dev`'s printed lines). Only § History's bullet
  "**PR #55 / issue #57 (2026-09-18)**" (lines 164–167) holds the
  hand-measured `cumulus dev` numbers (`built in 138.0s`,
  `rebuilt in 4.5s`, range 3.9–5.0 s, Linux `5.8s` / `2.3s`). The doc's
  phrase "#13's and #57's manual runs" is also wrong on its second half:
  #57 ran nothing — the range came from #57's *issue body* (Understanding
  item 7 above). The original plan's step 3 "Numbers" bullet ("one line
  linking … § History and § Baseline") is what led to the over-cite; this
  amendment supersedes that bullet.
- **Finding 3 — intro over-promises the pins.** `dev-output.md` lines 5–7
  say "nothing here changes without updating the pins in
  `Tests/CumulusCLITests/DevLoopTests.swift` first", but the same doc's
  Tailwind row (line 20) says "No unit test … Contract by doc, not by
  test." The intro contradicts its own table. `DevRunner.swift:179`'s
  comment already states the Tailwind case correctly, so the fix is to the
  doc only.
- **Finding 4 — "Pinned by `DevLoop.format`".** Lines 29–30 read "Pinned
  by `DevLoop.format` and `DevLoopTests`." `DevLoop.format` is the
  implementation of the format; the pin is the test suite. Wording fix.

### Files to Touch

- `docs/cli/dev-output.md` — three wording edits (exact text below): the
  intro's "pins" clause (finding 3), the Duration format section's last
  sentence (finding 4), and the whole "Numbers" section (finding 2). No
  other line of the file changes; the contract literals in the table are
  untouched.

Nothing else. Explicitly not touched: `docs/perf/inner-loop.md` (it is
correct; the doc under review mis-cited it), `Sources/cumulus/Dev/*.swift`,
`Tests/CumulusCLITests/DevLoopTests.swift`, `docs/issues/m0/README.md`
(#57 is already ticked in this PR), `docs/plans/issue-57.md` original
sections.

### Exact replacements

**Edit 1 — intro (finding 3).** Replace, in the first paragraph of
`docs/cli/dev-output.md`:

```
frozen: #27's demo script (`bin/demo-m0`) greps it, so nothing here changes
without updating the pins in `Tests/CumulusCLITests/DevLoopTests.swift`
first. The child `swift build`, the `App serve` process, and `tailwindcss`
```

with:

```
frozen: #27's demo script (`bin/demo-m0`) greps it, so nothing here changes
without updating the pins in `Tests/CumulusCLITests/DevLoopTests.swift`
first (or, for the Tailwind line, which has no unit pin, this doc alone).
The child `swift build`, the `App serve` process, and `tailwindcss`
```

Rewrap the rest of the paragraph as needed so no line exceeds the file's
existing ~78-column width; the sentence content after "`tailwindcss`" is
unchanged.

**Edit 2 — Duration format (finding 4).** Replace:

```
`.seconds(138)` → `138.0s`. Pinned by `DevLoop.format` and
`DevLoopTests`.
```

with:

```
`.seconds(138)` → `138.0s`. Implemented by `DevLoop.format`, pinned by
`DevLoopTests`.
```

**Edit 3 — Numbers (finding 2).** Replace the entire section body:

```
The hand-measured build/rebuild times from #13's and #57's manual runs are
recorded in `docs/perf/inner-loop.md` § History and § Baseline; this doc
does not duplicate that table.
```

with:

```
The hand-measured `cumulus dev` build/rebuild times (PR #55's manual runs
of a `cumulus new` app, plus the 3.9–5.0 s rebuild range quoted from #57's
issue body) are recorded in `docs/perf/inner-loop.md` § History, in the
"PR #55 / issue #57" bullet. § Baseline of that doc is `bin/bench-rebuild`'s
`CumulusFixtures` table — a different app measured a different way — which
those hand-measured figures are compared against, not duplicated by. This
doc does not repeat either table.
```

The section heading `## Numbers` stays.

### Order of Operations

1. On branch `issue-57-dev-output-contract-baseline`, apply Edits 1–3 to
   `docs/cli/dev-output.md` verbatim. Do not touch any other line.
2. Re-run the reviewer's byte-level check on the contract literals to prove
   the table did not move: extract every backtick span in the table rows
   and diff against the string literals in
   `Sources/cumulus/Dev/DevLoop.swift` and `DevRunner.swift` (same method
   as the review's first probe). Expected: all ten still match.
3. Check the two cited perf-doc sections still exist with those names:
   `grep -n '^## History\|^## Baseline\|PR #55 / issue #57' docs/perf/inner-loop.md`.
4. `git diff --stat` must show exactly one file changed.
5. Amend the PR body's change list with one line: "Amendment 1: review
   findings 2–4 (doc-only wording fixes in `docs/cli/dev-output.md`)".
   `bin/check` was run for the original commit; a Markdown-only change to
   a file outside every SwiftPM target does not invalidate that result —
   say so in the PR body rather than re-running the full gate. (Running
   it again is harmless if the implementer prefers.)
6. Commit separately from `ba0493c` (imperative subject; body names M0
   and the review findings), stage the path explicitly — never
   `git add -A` (`.claude/agent-memory/**` and `docs/reviews/` may be
   dirty in the worktree). Do not commit `docs/reviews/issue-57-pr-79.md`
   or the reviewer-memory files unless the orchestrator says to; they are
   the reviewer's, not this amendment's.

### Test Strategy

No test code changes and none needed: the edits are prose in a Markdown
file that no target compiles or reads. Proof that this is a regression-free
change:

- The contract table and grep-anchor list are byte-identical before and
  after (step 2). `DevLoopTests` (suite `cumulus dev loop`) continues to
  pin `built in`, `rebuilt in`, `still serving the previous build`,
  `nothing to serve yet` exactly as the doc records them; nothing in the
  Swift sources or tests is touched, so `swift test --filter
  CumulusCLITests` is unaffected.
- Finding 2's fix is checked by reading: the "Numbers" text must name
  § History as the location of the hand-measured lines and must not claim
  § Baseline holds them (step 3 confirms both headings exist).
- Goldens: none. Mongo: none. Generator: unchanged, so the
  `CUMULUS_GENERATOR_BUILD=1` run is not required.
- No existing test or golden changes.

### Non-Goals

- **Finding 1 (bind AC3 to #27 as an acceptance box; `Closes #57`
  merge ordering) is not part of this amendment.** It is pending user
  approval: it changes a GitHub issue body and the merge sequence, not a
  file in this repo. When approved, the durable form the review suggests
  is an added Acceptance Criteria line on #27 — "`bin/demo-m0` greps only
  the anchors in `docs/cli/dev-output.md` (`built in `, `rebuilt in `,
  `still serving the previous build`, `nothing to serve yet`) and cites
  the doc" — made *before* merging PR #79, since `Closes #57` auto-closes
  #57 on merge and the original plan's step 8 ordering would otherwise
  comment on an already-closed issue.
- Do not "fix" `docs/perf/inner-loop.md` to match the doc's old wording;
  the perf doc is right.
- Do not add a `Pinned by` seam or test for the Tailwind line to make the
  intro's original sentence true; the original plan's Non-Goal stands.
- Do not reword the contract literals, the grep anchors, or the
  informational-lines list — only the three passages named above.
- Do not restructure the doc (no new sections, no index, no table
  changes). Three sentences change; that is the whole amendment.
- Do not touch the plan's original step 3 text; this section supersedes
  its "Numbers" bullet by statement, not by rewrite.

### Risks

- None material. The only way to get this wrong is to drift a contract
  literal while editing nearby prose; step 2 catches that.

### Complexity Assessment

low — three prose edits in one Markdown file with no code, test, or
checklist consequences.
