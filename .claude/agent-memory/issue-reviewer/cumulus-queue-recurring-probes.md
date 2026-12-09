---
name: cumulus-queue-recurring-probes
description: Probes for CumulusQueue recurring schedules (PR #330, issue #294, ADR 0040 §6/§9) — integer-arithmetic tick oracle, validator recipe for a refused enqueue, held-clock scheduler probe, and the gaps left open
metadata:
  type: project
---

PR #330 (#294, `Recurring`, `RecurringScheduler`, `runRecurring(at:)`)
reviewed 2026-12-09: no Blocking, five non-blocking. The three new suites
ran 3/3 green in about 1.4 s each; always run under `timeout 300` (#329 can
hang `swift test` forever).

**Why:** the PR's own tests are strong on the once-per-tick guarantee, so
the findings came only from probes that stepped outside what the plan
listed as accepted.

**How to apply:** on #305 (risk probe) and later scheduler PRs, reuse these
as `Tests/CumulusQueueTests/ZZScratchProbe.swift` per
[[cumulus-queue-store-probes]]:

- **Tick oracle.** Minute index → weekday `((days + 3) % 7)` (Monday 0) and
  Hinnant's civil-from-days for day of month; scan back and forward a minute
  at a time from random instants 1960–2110 (half snapped to a whole minute).
  2,550 cases, 0 mismatches on #330. Independent of `Calendar`, which the
  PR's tests share with the code.
- **Refused enqueue after a claim.** `collMod` a validator onto
  `cumulus_jobs` (`name: {$type: "int"}`) after creating the collection;
  the pass throws, `lastRunAt` has already moved, and later passes enqueue
  nothing: the tick is lost while the log says "trying again". Fixed in
  036a308 (release back to the previous tick); see the section below.
- **Held clock.** Serving app with `TestClock`, sleep 500 ms, read
  `passesCompleted`: 1 on #330. No test pins this, so a pass-every-slice
  mutant would survive; the probe is the only evidence.
- A `cumulus_recurring` document without a Date `lastRunAt` silences its
  schedule forever with no log (`$lt` never matches, insert is a duplicate).
- A schedule that is not due costs a claim plus a refused duplicate-key
  insert on every pass.

**Release commit 036a308 (reviewed 2026-12-09, no Blocking).** The claim is
released with `{_id, lastRunAt: tick} → back`, `back` = previous tick.
Verified: 21,000 random ticks over seven cadences give
`nextTick(after: back) == tick`; a later claim is not undone; `.run` path
and missed-tick case release to `tick - cadence`; a refused release still
rethrows the enqueue error. What that review found, to re-check later:

- **Head-of-line blocking.** A schedule whose enqueue always throws (a job
  whose `encode` throws) now fails every pass, so schedules declared after
  it never run; before the release they ran on the retry pass. Probe: two
  schedules `[BadJob, RecordingJob]`, three passes at one instant.
- `failedEnqueueReleasesTheTick` kills only "drop the release". Survivors:
  unconditional release filter, `back = .distantPast`, `.run` path without
  release. It asserts `released < tick` and `throws: (any Error)`.
- Recipe for a refused release: validator `lastRunAt: {$gte: tick}` on
  `cumulus_recurring` lets the claim through and refuses the release.
- Mutants ran in an APFS clone (`cp -Rc` the worktree to the scratchpad,
  delete the clone's `.git` file first: it points at the real gitdir). Full
  rebuild there is about 3 minutes, then 20 s per mutant. A mutant that
  leaves an unused `let` does not compile (warnings are errors): redirect
  the call (`key + " nope"`) instead of deleting it.

The reviewer constraint against writing report files held even though the
request named a scratchpad path: findings went back inline.

Related: [[cumulus-queue-worker-probes]], [[cumulus-exit-test-probes]].
