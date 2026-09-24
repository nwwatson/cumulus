# Issue #82: Chore: bench-rebuild header quotes the superseded Linux warm-up figures

## Understanding

`bin/bench-rebuild`'s header comment (lines 8–13) explains why the
no-change rebuild is run twice and, in passing, quotes the warm-up →
steady-state pair for both platforms:

```
#   2. a no-change rebuild, run twice — the first warm rebuild after a clean
#      build measures slower than the second on both platforms (macOS
#      3.330s -> 3.070s, Linux 6.045s -> 1.011s); the cause has not been
```

The Linux pair is from the pre-#59 uncontrolled run. PR #80 re-measured
Linux on a settled host and `docs/perf/inner-loop.md` now records
**5.449 s → 0.915 s** in three places (§ Baseline table row, line 54; the
Linux raw-output block, lines 148–149; the § Method notes "Steady-state
no-change" bullet, lines 285–286). The macOS pair (3.330 → 3.070) still
matches the doc. Verified in this worktree: `6.045`/`1.011` appear nowhere
under `docs/` or `bin/` except `bin/bench-rebuild:10` and the historical
review notes — the script header is the only stale copy.

The issue offers two fixes. **This plan takes the second: drop the inline
numbers and point at `docs/perf/inner-loop.md` § Baseline.** Justification:

- The stale pair exists precisely because the header duplicated a
  measured figure that the doc owns. #80 re-measured Linux, updated the
  doc in three places, and missed the fourth copy in the script — the
  #80 review noticed and deferred it, #60 did not pick it up, and it took
  a third review round (#81) to file it. Updating the numbers keeps that
  fourth copy alive; the next re-measure (the M1 macro-cost revisit named
  in the doc's § Budget, or the runner number once CI is re-enabled) would
  strand it again.
- The comment's purpose is to justify *reporting the second run*; the
  qualitative claim ("the first warm rebuild measures slower than the
  second on both platforms") carries that justification. The magnitudes
  are evidence, and the evidence lives in the doc with its conditions
  (load averages, toolchain, build system) — none of which the header can
  carry.
- The acceptance criterion is written to accept either ("either because
  the numbers now match or because it points at the doc instead"), so
  this is not a reinterpretation.

The header stays qualitative (it still says "slower on both platforms")
so the pointer is an addition of provenance, not a loss of meaning.

**Other comments in `bin/bench-rebuild` that quote figures** (audited so
the implementer does not have to):

| Line | Text | Verdict |
|---|---|---|
| 10 | `macOS 3.330s -> 3.070s, Linux 6.045s -> 1.011s` | The issue's target. Removed by this plan (both pairs — leaving macOS inline while pointing at the doc for Linux would be half a fix). |
| 24 | `(default deletes it — ~3 GB otherwise)` | A scratch-directory size estimate, not a recorded benchmark figure; it appears in no table in `inner-loop.md` (the doc says only "a few GB inside the cached `.build`", line 231) and has no settled counterpart to disagree with. **Not covered** — it is outside the issue's "figures that disagree with § Baseline" criterion. It could drift if the fixture app grows; if a future review finds it wrong, that is its own one-line chore. |
| 21–22 | `1-999 (default 3 -> 6 samples each: append + restore)` | Script constants and arithmetic, not measurements. Not a stale-figure risk. |
| 2 | `(#26)` | Issue reference, not a figure. |

No other numeric claims exist in the header (lines 1–37) or in the
in-body comments (`timed`'s docstring, the pre-flight messages).

## Milestone

**M0** (docs/PRD.md §5). The pulling need is the same one that pulled
#26, #59 and #60: PRD §2's "Rails-grade inner loop" goal and PRD §6's
"Macro build cost … or the inner loop dies" risk. `bin/bench-rebuild` and
`docs/perf/inner-loop.md` are the M0 artefacts that track that risk, and
the M1 macro work is told (§ Budget) to re-run the bench before and after
landing. A script header that quotes figures the doc has superseded is a
defect in that tracking, and #82 is on the M0 checklist
(`docs/issues/m0/README.md:131`).

## ADR Coverage

No new API surface. This changes a comment in a shell script and ticks a
checklist box; no ADR applies and none is needed.

## Files to Touch

- `bin/bench-rebuild` — rewrite header lines 8–13 (item 2 of the "reports
  wall time for" list) to drop both inline warm-up/steady-state pairs and
  point at `docs/perf/inner-loop.md` § Baseline. Nothing below line 37
  changes.
- `docs/issues/m0/README.md` — tick `- [ ] #82 …` (line 131) to `- [x]`.

`docs/perf/inner-loop.md` is **not** touched (acceptance criterion 2).

## Order of Operations

1. In `bin/bench-rebuild`, replace lines 8–13 with (wrap ≤ 78 columns,
   matching the header's existing widest line, line 8):

   ```
   #   2. a no-change rebuild, run twice — the first warm rebuild after a clean
   #      build measures slower than the second on both platforms (the
   #      recorded pairs are in docs/perf/inner-loop.md § Baseline); the cause
   #      has not been investigated, so the second run alone is reported as
   #      the steady-state floor that detects a plugin re-running when it
   #      should not
   ```

   Keep the em dash and the "cause has not been investigated" clause —
   they are the substance of the comment; only the parenthetical changes.
   Do not add the numbers back in any form (no "e.g. ~5 s → ~1 s").
2. Verify the header no longer carries a time figure:
   `awk 'NR<=37' bin/bench-rebuild | grep -E '[0-9]+\.[0-9]+ ?s'` must
   print nothing. Then `grep -rn '6\.045\|1\.011' bin docs/perf` must
   print nothing.
3. `bash -n bin/bench-rebuild` (acceptance criterion 3).
4. `git diff --stat` shows only `bin/bench-rebuild` and
   `docs/issues/m0/README.md`; `git diff --quiet -- docs/perf/inner-loop.md`
   exits 0 (acceptance criterion 2).
5. Tick `#82` in `docs/issues/m0/README.md` (line 131) in the same commit.
6. Run `bin/check` and state the result in the PR body. It is unaffected
   by construction — the gate lints `Sources Tests Plugins` and, per its
   own header, never runs the bench — but it is the merge gate and must be
   run and reported.

## Test Strategy

There is no Swift, template, ODM, queue or generator behaviour here, so no
Swift Testing suite, golden or Mongo test applies and none should be
added. Proof is the acceptance criteria themselves:

- `bash -n bin/bench-rebuild` — the edit is comment-only, so this is the
  whole syntax proof.
- The two greps in step 2 — the positive proof that the header no longer
  quotes any figure that could disagree with § Baseline, and that the
  superseded pair is gone from every non-historical file.
- `git diff --quiet -- docs/perf/inner-loop.md` — the doc is byte-identical.
- `bin/check` — passes; report in the PR body.

No existing test or golden changes. The historical copies of `6.045`/
`1.011` in `docs/reviews/`, `docs/plans/`, and the agent-memory notes are
records of what was true at the time and stay as they are.

## Non-Goals

- **Running the benchmark** on either platform, for any reason — the
  issue's "Out of scope" line. No number in `inner-loop.md` moves.
- **Editing `docs/perf/inner-loop.md` at all**, including "while I'm
  here" tidies of § Baseline or § Method notes. Acceptance criterion 2
  says unchanged.
- **Updating the numbers instead of pointing at the doc.** The issue
  allows it, but doing both (numbers *and* a pointer) recreates the stale
  copy; pick the pointer only.
- **Touching the `~3 GB` scratch-size estimate** on line 24. It is not a
  § Baseline figure and nothing currently contradicts it (see the audit
  table in Understanding).
- **Adding a lint or test** that greps `bin/` for figures, or a
  `bin/check` step for shell scripts. One comment does not justify gate
  machinery; the pointer fix removes the class of drift for this script.
- **Rewriting the rest of the header** (Knobs, restore notes) or moving
  the explanation into `inner-loop.md`. The doc already has the
  "Steady-state no-change" bullet; the script's one-sentence rationale is
  what a reader of the script needs.
- **Retro-editing `docs/plans/issue-60.md`, `docs/reviews/pr-80.md`, or
  agent-memory files** that mention the old pair. Plans and reviews are
  historical records.

## Risks

None of substance. The only way to get this wrong is scope creep into
the doc (forbidden by AC 2) or leaving one of the two pairs inline (the
macOS pair currently matches but would drift on the next macOS
re-measure, which is exactly the failure mode the issue names). Line
numbers in the issue (`bin/bench-rebuild:9-10`) are current in this
worktree; `inner-loop.md` line references above (54, 148–149, 285–286)
are for orientation only since that file is not edited.

## Complexity Assessment

**low** — a six-line comment rewrite plus a checklist tick, proven by
`bash -n`, two greps, and an unchanged-file check; matches the issue's
`complexity:low` label.
