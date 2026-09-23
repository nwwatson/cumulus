# Issue #59: Bench: the Linux rebuild baseline is measured under uncontrolled conditions

## Understanding

`docs/perf/inner-loop.md` § Baseline carries a Linux clean-build figure
(209.911 s) that the document itself calls "indicative rather than a
tight baseline", because both container passes taken for #26 ran
immediately after a full macOS clean build on the same host, and the
second ("idle") pass came out 25% *slower* than the first ("contended")
one. The issue asks for one thing: a Linux clean-build number for
`CumulusFixtures` measured under **stated, uncontended conditions**, with
the conditions recorded in the row the way the existing rows record load
average, and the caveat either removed or restated to match.

The issue offers three routes. Two are unavailable here:

- **CI runner** — GitHub Actions CI is disabled (CLAUDE.md, 2026-09-18)
  and re-enabling it is not this issue's to do. Not planned.
- **Separate machine** — there is no second Linux host in this setup.
  Not planned.

The remaining route is the one planned: **a settled-host container
measurement** — `swift:6.2-noble` on the container's native filesystem,
exactly the method § How to reproduce already prescribes, but with the
host and the Docker VM demonstrably idle beforehand and **no macOS bench
run at all** in this issue. The output is a documentation change plus the
measurement evidence; no source file, script, or workflow changes.

**Interpretation flagged — "settled".** The issue does not define it. This
plan defines it operationally, matching how the doc already describes the
macOS row's "reasonably idle" condition (host load ~3.6–4.4): host 1-minute
load average ≤ 4.5 and falling or flat across the three figures; Docker
VM 1-minute load average (from `uptime` *inside* a throwaway container)
≤ 0.5; no `swift build`/`swift test` on the host in the preceding 15
minutes; no other container consuming CPU (`docker stats --no-stream`
shows 0.00% for anything running). These thresholds are evidence to
record, not a gate that blocks the measurement — if they cannot be met
after a reasonable wait, record what was achieved and say so in the row,
which is what #26's Amendment 1 finding 2 already required.

**Interpretation flagged — "materially slower" (AC 3).** Also undefined.
This plan uses **> 10% above 167.540 s, i.e. ≥ 184.3 s**, confirmed by a
second settled run (one sample of a ~3-minute build is not enough to file
a risk on). Note for the implementer's framing, not a pre-judgement: the
doc's § History already records PR #48's hand-timed Linux clean build at
**212.5 s** in an arm64 container on this same Mac. If the settled number
lands near 210 s again, two of three container measurements agree and
167.540 s is the outlier — that is still the AC 3 branch as written, but
the risk issue must say so plainly rather than present ~210 s as a
regression from 167 s.

**Interpretation flagged — the whole row moves, not one cell.** The
script produces the clean, warm-up, steady-state, template-edit and
Swift-edit figures from a single run; a row mixing a new clean figure with
old edit figures would not be a coherent measurement. The new run replaces
the entire Linux row and the entire Linux raw-output block. The edit-case
budget verdict is re-checked against the new figures (it is expected to
hold with wide margin; if it does not, stop and report — that is a
separate finding, per #26).

**Worktree gotcha (probed, 2026-09-23).** The implementer runs in a git
worktree. The doc's reproduce recipe (`git clone -q /src cumulus` inside
the container) **fails from a worktree** — the worktree's `.git` is a file
whose `gitdir:` is a host-absolute path that does not exist in the
container (`fatal: not a git repository:
/Users/…/.git/worktrees/issue-59-…`). The working alternative, probed
end to end, is to pipe `git archive HEAD` into the container:

```bash
git archive --format=tar HEAD | docker run --rm -i -w /tmp swift:6.2-noble bash -c '
  mkdir cumulus && tar -x -C cumulus && cd cumulus && uptime && bin/bench-rebuild'
```

`git archive` preserves the executable bit on `bin/bench-rebuild`; the
extracted tree has no `.git`, so the script's dirty-file pre-flight is
skipped (harmless — an archive of HEAD is clean by construction). This is
a *measurement* recipe for this issue only. Changing the documented
recipe for worktrees is #60's item and stays out of scope.

## Milestone

M0. The inner-loop rebuild-time baseline is M0 epic #17's "measure rebuild
time in the fixture app from the start" task, tracking PRD §6's "macro
build cost" risk. The Prose need is the same one #26 named: PRD §5 M0
acceptance is "edit a template → it rebuilds and renders", and the M0 exit
ritual compares the bench against its budget. The exit ritual cannot
treat 209.911 s as a clean reference while the doc says it is not one;
this issue makes the Linux reference trustworthy before #27 (demo) and
the M1 `@Model` before/after comparison depend on it. `docs/issues/m0/README.md`
lists #59 under "Follow-ups filed during M0".

## ADR Coverage

No new API surface. The change is a measurement and a Markdown document
edit; nothing an app developer imports or calls. ADR 0002 (the template
compile-step trade-off the budget prices) is cited by the doc already and
is not touched.

## Files to Touch

- `docs/perf/inner-loop.md` — § Baseline: replace the Linux table row
  (line 52) with the settled-run figures and its "Load average" cell with
  the recorded conditions; rewrite the Linux half of the load-average
  paragraph (lines 60–77) to state the new conditions and either drop or
  restate the "indicative rather than a tight baseline" sentence; replace
  the Linux raw-output `<details>` block (lines 116–151) with the new
  run's output; adjust the "Measured 2026-09-21" lead-in (line 42) so
  each row carries its own date. Nothing else in the doc changes.
- `docs/issues/m0/README.md` — tick the `#59` box under "Follow-ups filed
  during M0"; if the AC 3 branch fires, add a box for the new
  `kind:risk` issue directly below it.

Not touched, deliberately: `bin/bench-rebuild` (no clean-only mode, no
in-script `uptime` capture — see Non-Goals), `.github/workflows/ci.yml`,
`bin/check`, `docs/cli/dev-output.md` (cites § History only, which does
not change), any ADR.

## Order of Operations

1. **Confirm no macOS bench and no host build precede the run.** Do not
   run `bin/bench-rebuild` on the host in this issue at all. Do not run
   `swift build`/`swift test`/`bin/check` in the 15 minutes before step 3
   — run the gate (step 9) *after* the measurement, never before it.
   Record the wall-clock time of the last heavy build on the host (or
   "none this session").

2. **Record host-settledness evidence** into the scratchpad, in this
   order, and keep the raw output for the PR body:
   ```bash
   date                                   # timestamp of the evidence
   uptime                                 # host load averages (1/5/15 min)
   docker info --format 'NCPU={{.NCPU}} MemTotal={{.MemTotal}} Server={{.ServerVersion}}'
   docker ps                              # expect no unrelated containers, or…
   docker stats --no-stream               # …every running one at 0.00% CPU
   docker run --rm swift:6.2-noble uptime # Docker VM's own load average
   ```
   Settled means (see Understanding): host 1-min load ≤ 4.5 and not
   rising; VM 1-min load ≤ 0.5; no CPU-consuming containers; ≥ 15 min
   since the last heavy build. If not settled, wait and re-take the
   evidence; do not measure into a busy host. If it cannot be achieved
   in a reasonable time, proceed and record the achieved values verbatim
   in the row — never present a contended run as idle. At the time of
   planning (2026-09-23 15:06) the host read `4.23 3.18 3.01` with three
   unrelated containers up; the VM read `0.02 0.11 0.23`.

3. **Run the Linux bench once, from the worktree, via `git archive`**
   (the `git clone` recipe fails from a worktree — Understanding). Capture
   the full output to a file; `CUMULUS_BENCH_RUNS` stays at its default 3
   so the row is directly comparable with the existing one:
   ```bash
   git archive --format=tar HEAD | docker run --rm -i -w /tmp swift:6.2-noble bash -c '
     mkdir cumulus && tar -x -C cumulus && cd cumulus &&
     echo "== container uptime (before) ==" && uptime &&
     bin/bench-rebuild &&
     echo "== container uptime (after) ==" && uptime' 2>&1 | tee "$SCRATCH/linux-bench-1.txt"
   ```
   Immediately after it exits, take host `uptime` again for the "after"
   half of the load-average cell. Expect ~4–6 minutes wall time. The
   script's EXIT trap only edits files inside the container's throwaway
   tree; nothing on the host is modified.

4. **Decide the branch** from the `clean build (CumulusFixtures)` line:
   - **≤ 184.3 s** (within 10% of 167.540 s, or faster): the settled
     number replaces the indicative one; the caveat is removed. Go to
     step 6.
   - **≥ 184.3 s**: do not file anything yet. Let the host settle again
     (repeat step 2 until settled; at least 15 minutes after the first
     run finished) and repeat step 3 into `linux-bench-2.txt`. If the
     second clean figure is also ≥ 184.3 s, the AC 3 branch is confirmed:
     go to step 5. If the second is ≤ 184.3 s, the two runs disagree
     under identical stated conditions — record **both** clean figures in
     the paragraph, use the second run for the row, restate (not remove)
     the caveat to say the clean figure varies by N s across two settled
     runs, and go to step 6.

5. **AC 3 branch — file the `kind:risk` issue** before editing the doc,
   so the doc can cite its number:
   ```bash
   gh issue create --label kind:risk --label area:ci \
     --title "Risk: Linux clean build of CumulusFixtures is ~<N> s under settled conditions" \
     --body-file "$SCRATCH/risk-body.md"
   ```
   The body must contain: the two settled clean figures with the full
   settledness evidence from step 2 for each; the three prior container
   figures (PR #48 212.5 s hand-timed; #26 pass 1 167.540 s contended;
   #26 pass 2 209.911 s uncontrolled) so the reader can see whether
   167.540 s was the outlier; the macOS clean figure (76.535 s) for
   scale; the statement that the template-edit marginal cost and the
   ≤ 10 s budget are **not** implicated (quote the new edit figures);
   Docker's allocation (10 NCPU, ~11.4 GB) and the note that a Docker VM
   on an M4 is not a Linux runner; and "Out of scope: optimising the
   clean build here — this issue records the number so the M1 `@Model`
   revisit and a future CI-runner measurement have a reference." Add a
   `- [ ] #<new>` box under "Follow-ups filed during M0" in
   `docs/issues/m0/README.md`.

6. **Edit `docs/perf/inner-loop.md` § Baseline.** Concretely:
   - Line 42 lead-in: change "Measured 2026-09-21 (re-measured after …)"
     so it reads that the macOS row was measured 2026-09-21 and the Linux
     row on the new date under the conditions below; keep the
     `CUMULUS_BENCH_RUNS=3` sentence.
   - Line 52, the Linux row: replace every numeric cell with the new
     run's figures (clean, warm-up, steady state, template median/min,
     marginal = template median − steady state computed to 3 decimals,
     Swift median/min). Replace the "Load average" cell with: host
     `a b c → d e f`, VM `g h i` (from the container's own `uptime`),
     and the settledness note in the same cell in the existing style,
     e.g. `host 2.10 2.35 2.80 → 9.9 6.1 4.2; Docker VM 0.05 0.10 0.15
     before; no host build for 40 min, no macOS bench this session, no
     other containers`. Keep the toolchain/OS/hardware cells unless the
     footer shows a different toolchain (then transcribe the footer).
   - Lines 60–65 ("The Linux row's "before" load average was taken
     immediately before starting the container command (which followed
     directly after the macOS run, so it had not fully settled) …"):
     rewrite to state the actual conditions: the Linux run was taken on
     its own on <date>, N minutes after the last build on the host, with
     no macOS bench in the session; both host and Docker-VM load
     averages are recorded in the row; Docker Desktop's VM shares the
     host's CPUs (keep that sentence — still true).
   - Lines 65–77 (the superseded-pass paragraph): keep the superseded
     macOS and Linux first-pass numbers and the "did not move the same
     direction" sentence as history — they are the reason this issue
     exists — but change the tense: the 2026-09-21 Linux figure
     (209.911 s) joins the superseded list, and the final sentence
     becomes one of:
       - (step 4, first bullet) "The 2026-09-21 Linux clean figure
         (209.911 s) was taken immediately after the macOS run and is
         superseded by the settled-host row above (#59)." — the
         "indicative rather than a tight baseline" wording is **removed**.
       - (step 5) "Re-measured on a settled host for #59, the Linux clean
         build reproduced at <N1> s and <N2> s — materially slower than
         the 167.540 s first pass, so that pass, not this one, is the
         outlier; tracked as #<risk>." — the caveat is **restated** as a
         confirmed finding, not noise.
       - (step 4, disagreeing runs) restate the caveat with both figures
         and the spread, as described in step 4.
   - Lines 116–151: replace the contents of the Linux `<details>` code
     block with the new run's full script output (from `== resolve` to
     `Bench complete.`), including the two `== container uptime ==` lines
     the wrapper added — they are the in-container evidence.
   - Line 54 verdict sentence ("Both rows are comfortably within the
     ≤ 10 s template-edit budget; no `kind:risk` follow-up is filed from
     this baseline."): re-check against the new edit figures. If the
     AC 3 branch fired, amend the second clause to "…no `kind:risk`
     follow-up is filed on the *budgeted* case; the Linux clean-build
     figure is tracked as #<risk>" so the sentence stays true.
   - § Method notes, the "Linux baseline is a container, not CI" bullet
     (lines ~190–200): unchanged — it is still a container, and the CI
     step is still the intended successor.

7. **Self-check the doc for stale claims** — every number in the Linux
   row must appear in the new raw block, and the marginal-cost cell must
   equal the two cells it is computed from:
   ```bash
   grep -n '209.911\|indicative' docs/perf/inner-loop.md   # only in the superseded-history sentence, or absent
   grep -n '== container uptime\|clean build (CumulusFixtures)' docs/perf/inner-loop.md
   ```

8. **Tick the checklist**: `- [x] #59 …` in `docs/issues/m0/README.md`
   (leave its text as is; "may resolve when CI is re-enabled" is history
   of how it was filed, not a claim about how it closed).

9. **Gate, after the measurement**: `bin/check` (docs-only change, but
   the rule is unconditional); state the result in the PR body. Do not
   run it before step 3 — it is a full build and would unsettle the host.

10. **PR body** carries: the settledness evidence from step 2 verbatim
    (both runs if two), the wall-clock gap since the last host build, the
    branch taken in step 4 and why, and — per house practice — the note
    that the `git clone` recipe was not used because it fails from a
    worktree (with the error), and that changing the documented recipe
    is #60's item. Commit message body names M0.

## Test Strategy

There is no code under test; the artifact is a number and its
provenance. The proof is evidential, not a test suite:

- **No new tests, no golden changes, no fixture changes.** `swift test`
  runs unchanged as part of `bin/check` and must stay green; a docs-only
  diff cannot regress it, and `git diff --stat` in the PR must show only
  `docs/perf/inner-loop.md`, `docs/issues/m0/README.md` and this plan.
- **Measurement validity** is proved by the evidence in the PR body and
  the row: host and VM load averages before/after, `docker info`
  allocation, time since the last host build, no macOS bench in the
  session, and the full raw script output in the doc's `<details>` block.
  A reviewer must be able to check that every number in the table row
  appears verbatim in the raw block (step 7's grep).
- **Reproducibility** is the same recipe the doc already documents
  (container, native filesystem, `CUMULUS_BENCH_RUNS=3`), with the
  worktree-safe `git archive` variant stated in the PR body.
- **AC 3 discipline**: a risk issue is filed only on two settled runs
  agreeing (step 4); a single high sample is re-run, not filed.

Existing tests and goldens do not change; nothing here is a regression by
construction.

## Non-Goals

- **Do not run the macOS bench.** The whole point is a Linux number not
  taken after a macOS run. The macOS row stays exactly as measured on
  2026-09-21.
- **Do not modify `bin/bench-rebuild`** — no clean-only mode, no
  `uptime`/`docker info` capture inside the script, no `--runs` for the
  clean case. The evidence is captured by the wrapper command and the PR
  body. If in-script settledness capture seems worth having, file it as a
  `kind:chore` (or hand it to #60), do not do it here.
- **Do not change the documented `git clone` recipe** in § How to
  reproduce, even though it fails from a worktree — that is one of the
  #60 items the issue explicitly lists as out of scope. Mention it in the
  PR body; do not fix it.
- **Do not re-enable CI**, edit `.github/workflows/ci.yml`, or
  `bin/check`.
- **Do not touch the budget** (≤ 10 s), § Budget's rationale, § History,
  or the `@Model` revisit note.
- **Do not investigate or explain** the 6.045 s → 1.011 s no-change
  warm-up gap, the swiftbuild/native ~4× warm-rebuild gap, or why a
  Docker VM clean build costs what it costs. Record; do not optimise.
- **Do not remove the superseded first-pass numbers** (147.265 / 5.599;
  167.540 / 1.340 / 5.205) from the paragraph — the #58 second review
  put them there so both halves of the story are visible; this issue
  extends that history, it does not erase it.
- **Do not measure on a bind mount** or with `CUMULUS_BENCH_RUNS=1`; the
  row must be comparable with the one it replaces.
- **Do not touch any ADR.**

## Risks

- **The host cannot be made idle.** Three unrelated containers were up at
  planning time and the host load was ~4. If other sessions keep the
  machine busy, "settled" may take real waiting. Mitigation is
  procedural: record what was achieved and say so (step 2); a truthfully
  described contended run is acceptable, a misdescribed one is not.
- **Docker VM warm state.** The Docker VM had been up 1 d 16 h at
  planning; its page cache and the SwiftPM repository cache inside a
  *fresh* container are cold every time (the `--rm` container has no
  cache), so `resolve` is a network fetch (untimed) and the clean build
  is genuinely cold. That is comparable with the earlier rows, which
  were also fresh containers. Do not "pre-warm" by reusing a container.
- **The number lands near 210 s again.** Then two of three container
  measurements agree and 167.540 s was probably the contended-pass
  outlier — plausible if the first pass's host contention happened to
  throttle *macOS* while the VM had its CPUs mostly to itself. The AC 3
  branch still applies as written, but the risk issue must present it as
  "the settled Linux clean build is ~210 s; 167.5 s was the anomaly"
  rather than as a regression. The doc's History (PR #48, 212.5 s)
  already supports that reading.
- **Run-to-run variance in the clean build itself.** Two settled runs may
  differ by tens of seconds for reasons unrelated to this repo (Docker
  VM scheduling, thermal state of the Mac). Step 4's "two runs
  disagree" branch exists for this; do not average them into a fake
  precise figure — report both.
- **Worktree recipe.** The documented recipe fails from a worktree
  (probed). An implementer who does not read Understanding will lose
  time on `fatal: not a git repository`; the `git archive` variant is
  the fix and is spelled out in step 3.
- **Time cost.** Each Linux run is ~4–6 minutes plus settling waits;
  the AC 3 branch doubles it. Budget 30–60 minutes of wall time, most
  of it waiting.

## Complexity Assessment

low — the change is one Markdown table row, one paragraph, one raw-output
block and a checklist tick; the only difficulty is procedural
(measuring on a settled host and recording the evidence honestly), and
the branchy part (AC 3) is decided by a stated threshold with a
confirmation run before anything is filed.

## Amendment 1 — PR #80 review

PR #80 implemented the plan above (negative AC 3 branch: 170.328 s,
+1.66% over 167.540 s; no `kind:risk` filed). The review in
`docs/reviews/pr-80.md` found nothing blocking and four non-blocking
items. This amendment covers the doc-only follow-ups on the same branch.
**Do not re-run the bench**; every number needed is already in the Linux
raw block (`docs/perf/inner-loop.md` lines 130–164) or stated here.

Out of the implementer's scope: **review finding 2** (the PR body's
"Docker VM load 0.25" claim) is a PR-description edit the orchestrator
makes; do not touch the PR body. **Review finding 4** (VM "after" figure
in the row) is explicitly "acceptable as is" — leave the row's
load-average cell alone except where step 3 below says otherwise.
**`bin/bench-rebuild:10`** carries the same stale "6.045s -> 1.011s" pair
in its header comment; that file stays untouched (Non-Goals above) and
the header belongs to #60 — the orchestrator leaves the note on #60.

### Files to touch (amendment)

- `docs/perf/inner-loop.md` — three edits, all prose: (a) § Method notes
  "Steady-state no-change" bullet, lines 255–256, replace the superseded
  Linux pair; (b) § Baseline paragraph, lines 83–85, soften the
  "outlier" sentence; (c) § Baseline row cell (line 54) and/or the
  load-average paragraph (lines 65–69), record both Docker VM readings
  and the threshold miss. Nothing else in the doc changes.
- `docs/plans/issue-59.md` — this amendment (already written).

Not touched: `bin/bench-rebuild`, `docs/issues/m0/README.md` (#59 is
already ticked; no new box — nothing new is filed), `docs/reviews/pr-80.md`,
the PR body, any ADR.

### Order of operations (amendment)

1. **Finding 1 — § Method notes, lines 255–256.** The bullet currently
   reads "(macOS 3.330 s → 3.070 s; Linux 6.045 s → 1.011 s)". The Linux
   pair is the 2026-09-21 pass, which PR #80 removed from the row and the
   raw block, so nothing in the doc sources it any more. Change the Linux
   pair to the settled run's values, verbatim from the raw block lines
   137–138 (`no-change rebuild (first, warm-up)          5.449s` and
   `no-change rebuild                           0.915s`):

   > (macOS 3.330 s → 3.070 s; Linux 5.449 s → 0.915 s)

   Leave the macOS pair as is — it is still sourced by the macOS raw
   block (lines 98–99). The sentence's conclusion ("the first warm
   rebuild after a clean build is not representative of the floor") is
   unchanged and still true on the new numbers (0.915 s is ~6× below the
   warm-up). Do **not** edit `bin/bench-rebuild:10` to match.

2. **Finding 3 — § Baseline, lines 83–85.** The sentence "the settled
   figure (170.328 s) lands within 10% of the 167.540 s first-pass
   number, so 209.911 s, not 167.540 s, was the contended-run outlier"
   over-claims. § History (lines 174–176) records PR #48's hand-timed
   Linux clean build at 212.5 s in the same kind of container on the
   same Mac, and § History itself says those points are "not directly
   comparable" (different method). Two container passes agree at ~168–170
   and two at ~210–212; the settled run is evidence for the lower pair,
   not proof that the higher pair was noise. Replace the clause from
   "so 209.911 s, not" through "contended-run outlier." with wording to
   this effect (exact words are the implementer's, but every claim below
   must survive):

   > …the settled figure (170.328 s) lands within 10% of the 167.540 s
   > first-pass number, which is evidence that the 209.911 s pass was the
   > one affected by contention rather than the other way round. It is
   > evidence, not proof: PR #48's hand-timed 212.5 s (§ History) sits
   > with the higher pair, though § History's method is not directly
   > comparable with this table, and no run here has isolated why the two
   > pairs differ.

   Constraints on the rewrite: keep "170.328 s", "167.540 s", "209.911 s"
   and "212.5 s" all present and verbatim; keep the pointer to § History;
   do not investigate or speculate on the cause (Non-Goals above: record,
   do not optimise); do not touch the following "indicative rather than a
   tight baseline caveat is removed" sentence — AC 2 still holds because
   the *conditions* are now stated, and that is independent of which
   pair is "right". Do not edit § History.

3. **Docker VM load — state both readings.** The doc currently records
   only the in-container reading `0.94 0.68 1.10` (row cell line 54; raw
   block line 132, timestamped `19:36:50` by the container's clock,
   which is **UTC**). The plan's step-2 settledness probe
   (`docker run --rm swift:6.2-noble uptime`) read `0.25 0.54 1.06` at
   15:36:38 host-local time — about 12 seconds earlier, not four hours;
   confirm the offset against the scratchpad/PR evidence before writing
   it down, and state the zone for each timestamp so a reader does not
   mistake them for different sessions. Neither the 0.25 reading nor the
   fact that 0.94 exceeds the plan's ≤ 0.5 VM threshold appears in the
   doc. Make it record both, in the load-average paragraph (after "the
   Docker VM's own load average, taken from `uptime` inside the
   container just before the bench started", lines 67–69), e.g.:

   > The VM was probed twice: a separate `docker run --rm swift:6.2-noble
   > uptime` pre-flight at 15:36:38 local read `0.25 0.54 1.06`; the
   > in-container `uptime` at 19:36:50 UTC (≈15:36:50 local), taken after
   > the image start and archive extraction and immediately before
   > `bin/bench-rebuild`, read `0.94 0.68 1.10`. The second reading is
   > above the ≤ 0.5 1-minute VM figure the #59 plan set as its
   > "settled" threshold; the row records the in-container reading, being
   > the one closest to the timed build.

   Keep the row cell's "Docker VM 0.94 0.68 1.10 before" as is (it is the
   verbatim in-run source and finding 4 accepts the cell shape); the
   paragraph is where the second reading and the threshold miss live.
   Do not reframe the run as unsettled — the host-side conditions (no
   build, no macOS bench, ~25 min settling) are unchanged; the point is
   that the doc says what was measured, per the plan's "never present a
   contended run as idle" rule and its converse.

4. **Self-check** (Test strategy below), then `bin/check`, commit on the
   same branch with an imperative subject and an M0 body line, push to
   PR #80. Docs-only diff: `git diff --stat` must show only
   `docs/perf/inner-loop.md` and `docs/plans/issue-59.md`.

### Test strategy (amendment)

No code, no tests, no goldens change; the proof is grep-level
consistency between the doc's prose and its own raw blocks:

```bash
D=docs/perf/inner-loop.md
grep -n '6\.045\|1\.011' $D            # expect: no matches (finding 1 done)
grep -n '5\.449\|0\.915' $D            # expect: row (54), raw block (137–138), Method notes bullet
grep -n 'outlier' $D                   # expect: absent, or only inside the softened sentence
grep -n '212\.5' $D                    # expect: § History line AND the softened § Baseline sentence
grep -n '0\.25\|0\.94' $D              # expect: 0.94 in row + raw block + paragraph; 0.25 in paragraph
grep -n '15:36\|19:36' $D              # expect: both timestamps, each with its zone stated
grep -n 'indicative' $D                # expect: only the "caveat is removed" sentence, unchanged
grep -n '6\.045' bin/bench-rebuild     # expect: still present (untouched, #60)
git diff --stat                        # expect: inner-loop.md and this plan only
bin/check                              # unconditional gate; state the result in the PR
```

Existing tests and goldens do not change; a prose edit cannot regress
them. The review's "Verified, no action needed" list (row ↔ raw block,
medians, marginal 0.393 s, verdict sentence) must still hold after the
edit — none of those lines are touched.

### Non-goals (amendment)

- Do not re-measure, and do not add the VM "after" figure to the row
  (finding 4, accepted as is).
- Do not edit `bin/bench-rebuild`'s header (#60), the PR body (finding
  2, orchestrator), `docs/reviews/pr-80.md`, § History, § How to
  reproduce, or the m0 README.
- Do not explain why 0.25 became 0.94 in ~12 s, or why the two
  container pairs differ — record, do not investigate.
