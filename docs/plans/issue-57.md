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
