# Review: PR #79 — Record the `cumulus dev` output contract (issue #57)

Branch `issue-57-dev-output-contract-baseline` against `master`, reviewed
at `ba0493c` (one commit on `0614d1c`).

## Verdict

**Approve, with one process item to settle before #57 is closed.** AC1 and
AC2 are met and were verified against the source and the perf doc byte for
byte, not by reading the PR body. AC3 ("#27 asserts against the documented
lines") cannot be met inside this repository today — #27 is open with no
implementation and, as of this review, no comment — so it is a forward
obligation on #27. That is the honest state and the plan says so; the only
thing to fix is *how* the obligation is recorded on #27 (see Non-blocking
1). No Blocking findings.

Probes run (tree left clean apart from this file):

- **Byte-level literal check.** A script extracted every backtick span in
  `docs/cli/dev-output.md` and compared the five contract lines and five
  informational lines against the string literals in
  `Sources/cumulus/Dev/DevLoop.swift` and `DevRunner.swift` (with
  `\(elapsed)` → `<N.N>s`, `\(status)` → `<N>`, and the Tailwind line
  reassembled from its two concatenated halves plus
  `Tailwind.outputPath = "public/tailwind.css"`). All ten match. The
  non-ASCII characters are the same code points on both sides: U+2014 EM
  DASH in both failure lines, U+2026 HORIZONTAL ELLIPSIS in
  `building App…`; nothing else in the source literals is non-ASCII, so
  the doc's "anchor on ASCII fragments" advice covers every case.
- **`DevLoop.format` claims.** Compiled the function standalone
  (scratchpad, not in the tree) and fed it `.milliseconds(349)` → `0.3s`,
  `.milliseconds(350)` → `0.4s`, `.milliseconds(1_050)` → `1.1s`,
  `.milliseconds(1_049)` → `1.0s`, `.milliseconds(1_999)` → `2.0s`,
  `.seconds(138)` → `138.0s`, `.seconds(84.2)` → `84.2s`,
  `.seconds(1234.56)` → `1234.6s`. "One decimal place, rounded half-up,
  `s` suffix, no thousands separator" is exactly right, including the
  tenths→seconds carry.
- **Test names.** `DevLoopTests` "the duration is printed every cycle",
  "a failed build keeps the previous server", "a failed first build
  serves nothing and says so" and `TailwindTests` "locate returns nil
  when absent" all exist with those exact `@Test` strings. Each pins the
  literal the doc attributes to it (the first also pins `built in`
  through `failedFirstBuildServesNothing`'s `built in 4.0s`).
- **Perf doc.** `docs/perf/inner-loop.md:164-167` (§ History, the
  "PR #55 / issue #57 (2026-09-18)" bullet) holds `built in 138.0s`,
  `rebuilt in 4.5s` "(range 3.9–5.0 s across runs)", Linux `5.8s` warm
  start / `2.3s` rebuild — every number in #57's table. #26 is CLOSED
  (2026-09-22). The perf doc is unchanged in this PR, as the PR body says.
- **Stream claim.** `DevRunner.say` writes through
  `FileHandle.standardOutput.write` (line 237). `Builder.build()` sets no
  stdio on the `swift build` process (inherited); the only piped
  invocation is `--show-bin-path`, whose output is consumed, not shown.
  `ChildProcess.init` sets no stdio either, so `App serve` and
  `tailwindcss` inherit. The doc's "interleaved on the same stream"
  warning is accurate.
- `swift format lint --strict` on the three changed Swift files: clean.
  The Swift changes are comment-only (diff confirms no code tokens
  changed), so `bin/check` was not re-run here; the implementer's pass is
  accepted.
- `gh issue view 27 --json comments`: zero comments. `#27` body's
  walkthrough already says `dev prints "rebuilt in 2.9s"`, i.e. it quotes
  the line rather than re-deriving it, but nothing on #27 points at the
  new doc yet.

## Acceptance Criteria

- [x] **The three greppable lines and the Tailwind degrade line are
  recorded where #27 can cite them** — `docs/cli/dev-output.md`
  "Contract lines" table (five rows: the issue's three, the failed-first-
  build line the issue omitted, and the Tailwind line with its real fixed
  suffix instead of the issue's `(…)`) plus "Grep anchors for #27". Every
  literal verified byte for byte against the source. The code comments at
  `DevLoop.swift:106-108`, `DevRunner.swift:179-180` and
  `DevLoopTests.swift:5-7` now point at the doc instead of the draft
  issue file, so a rewording trips a test and the test's comment names
  the doc.
- [x] **The baseline numbers above are recorded where #26 can compare
  against them** — already true on `master` at
  `docs/perf/inner-loop.md:164-167`; verified, not re-done. The doc's
  "Numbers" section points there.
- [ ] **#27 asserts against the documented lines rather than re-deriving
  them** — *not met, not meetable here.* #27 is unimplemented. The PR
  provides the thing #27 must cite; the plan defers the hand-off to a
  post-merge `gh issue comment 27`. See Non-blocking 1 for why a comment
  alone is a weak binding.

## Blocking

None.

## Non-blocking

1. **Bind AC3 to #27 as an acceptance box, not only a comment.** The plan's
   step 8 posts a comment on #27 after merge. Comments are easy to skip
   when #27 is planned; the reviewer of #27 will grade its AC boxes. The
   durable form is an added line in #27's Acceptance Criteria — e.g.
   "`bin/demo-m0` greps only the anchors in `docs/cli/dev-output.md`
   (`built in `, `rebuilt in `, `still serving the previous build`,
   `nothing to serve yet`) and cites the doc" — with the comment as the
   explanation. Note also that the PR body says `Closes #57`, so #57
   auto-closes on merge *before* step 8 runs; the "close #57 with a
   comment naming the #27 comment" sequence in the plan becomes a comment
   on an already-closed issue. Do the #27 edit first, then merge, or
   accept the ordering and still post the closing note.
2. **`docs/cli/dev-output.md` "Numbers" section over-cites.** It says the
   hand-measured times are "recorded in `docs/perf/inner-loop.md`
   § History and § Baseline". Only § History holds the hand-measured
   `cumulus dev` numbers; § Baseline is `bin/bench-rebuild`'s
   `CumulusFixtures` table, a different measurement of a different
   target. It also says "#13's and #57's manual runs" — #57 ran nothing;
   the range `3.9–5.0 s` comes from #57's *issue body* (plan Understanding
   item 7). Suggest "recorded in `docs/perf/inner-loop.md` § History
   (the PR #55 / issue #57 bullet); § Baseline has the bench-rebuild
   figures they are compared against".
3. **The intro's "nothing here changes without updating the pins in
   `DevLoopTests` first" is not true of the Tailwind row**, which the same
   table admits has no unit pin. One clause — "…the pins in
   `DevLoopTests` (or, for the Tailwind line, the doc alone)" — keeps the
   opening sentence honest with its own table. The `DevRunner.swift:179`
   comment already says this correctly.
4. **"Pinned by `DevLoop.format` and `DevLoopTests`"** (Duration format
   section): `DevLoop.format` is the implementation, not a pin. "Implemented
   by `DevLoop.format`, pinned by `DevLoopTests`" is what is meant.

## Nits

- `docs/cli/` is a new directory with one file and no index; the plan's
  Non-Goal says not to add one. Fine — noting only so nobody later files
  "docs/cli has no README" as a gap.
- The planner-memory note added in this PR
  (`.claude/agent-memory/issue-planner/project_issue_overlap.md`) is
  accurate against what happened here (#57's comment did say "#26's half
  is done"); no correction needed.
