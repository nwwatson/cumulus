---
name: cumulus-shutdown-replay-probes
description: Reviewing PR #613 (#603) — a job released at grace expiry that still finishes and is replayed; what makes the by-id accounting test and the pin sound, and what was left open
metadata:
  type: project
---

PR #613 (#603, reviewed 2026-12-18): no Blocking. Test and doc change only;
verdict "(b) by design" (ADR 0040 decision 4 and §7).

**Why:** the old invariant `moved == runs + jobs` denied a state the ADR
allows: `releaseRunningJobs` empties `WorkerState.running` before cancelling,
a cancelled driver read still returns, the body journals, `stillHeld()` is
false and the runner writes nothing.

**How to apply:** when a later PR touches worker shutdown or these tests,
re-check these, which is what the review rested on:

- Only the `matched == true` release line contains `released to run again
  without using an attempt`; the superseded and failed-release lines do not.
  A test that keys an allowance on that text is tight for that reason.
- A stop returns normally only after every job's outcome write returned, so
  "delete in flight when shutdown returned" needs the stop limit.
- The pin's `finished == 2 && count == 0` wait cannot pass if the tick were
  enqueued twice (`finished` rises before the delete). `lastRunAt == t0`
  under a fixed clock proves nothing by itself.
- Findings left non-blocking: `QueueWorker`'s comment says a job "that
  returns inside the grace has its outcome written", which the W2 case
  (release landing during the heartbeat stop) contradicts; stored records
  with no matching payload `slot` are not counted; the PR body's "narrow the
  window" follow-up was not filed.
- An `eventually` ceiling above the suite's `.timeLimit(.minutes(1))` is
  unreachable: nit only.

Run cost: `swift test --filter QueueSchedulerTests` through the gate wrapper
on a private Mongo built and ran in under two minutes; 8 `--skip-build`
repeats passed at load 36. Mutants were not re-run (traced by reading).

Related: [[cumulus-flaky-test-fix-probes]], [[cumulus-queue-worker-probes]],
[[cumulus-bounded-stop-probes]], [[cumulus-queue-recurring-probes]].
