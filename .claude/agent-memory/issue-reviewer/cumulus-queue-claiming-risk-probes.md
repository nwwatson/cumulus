---
name: cumulus-queue-claiming-risk-probes
description: How PR #340 (issue #305, kind:risk queue-claiming soak + two-container probe) was reviewed — forwarder probe of a cancelled driver call (41 s, not 30), transcript provenance by tree hash, and the write-up faults that recur after a master merge
metadata:
  type: project
---

PR #340 (#305, 2026-12-09): no Blocking, five non-blocking. Soak suite 2/2
twice (9.5 s), scheduler suite 10/10 three times, both skip directions
clean (`CUMULUS_QUEUE_SOAK` unset; Mongo URL on port 1).

**Why:** eight of eleven criteria rest on a transcript the reviewer may not
re-run (18 min of Docker), and the `Sources/` change is comments that quote
numbers from it.

**How to apply — on #329 and any later queue/driver-outage PR:**

- **A cancelled MongoKitten call against a silent server ends after about
  41 s, not 30 s and not forever** (7.16.3, two runs: 40.9 s, 41.4 s; the
  uncancelled sibling 31.0 s; error is `queryTimeout` either way, never
  `CancellationError`). Cancellation kills the per-call timeout child in
  `MongoConnection.executeMessage`; something later in the driver fails
  the promise. Recipe: 20-line Python forwarder in the scratchpad (listen
  27999 → 27017, drop data while a flag file exists), `ZZScratchProbe`
  with `TestDatabase.connect(to:)` on the forwarder port, warm one call,
  create the flag, start `JobStore.claim` in a `Task`, cancel after 1 s,
  poll a `Mutex` at 35/50/75 s. About 80 s per run. Kill the forwarder by
  the pid `lsof -iTCP:27999 -sTCP:LISTEN -t` returns, after checking its
  command line.
- **Transcript provenance.** The probe prints `git write-tree`; `git diff
  --stat <tree> HEAD -- Sources` shows exactly what the image did not
  contain. ObjectId timestamps of job ids matched the `started` rows to the
  second (see [[cumulus-risk-probe-transcript-review]]).
- **A probe README goes stale when master is merged after the run.** #340's
  Finding 1 still said the generated compose "sets no stop_grace_period"
  and "gap issue: drafted for filing" after #304 had landed and #339 was
  closed as a duplicate of #335. Grep the README for every issue state and
  every "the generated app does not" after a merge commit.
- **"Enqueued during the outage" with MongoDB down is impossible**; the
  evidence is the network-cut scenario (workers cut off, Mongo up), not the
  restart one. Check which scenario a PR-body row cites.
- **`kind:gap` on an AC is a label check**: `gh issue view N --json labels`.
  Pre-existing issues reused for a probe's faults (#329, #335) carried no
  `kind:gap`.
- A new comment in `QueueWorker.swift` repeated "Docker's 10-second stop
  timeout", the premise #335 exists to remove (daemon default 3 s here,
  generated compose 15 s). Grep new comments for it.
- The `explain` test copies the claim's filter/sort/update by hand; a
  change to `JobStore.claim` would not reach it.

The report-file constraint held again: findings went back inline although
the request named `docs/reviews/pr-340.md`.

Related: [[cumulus-queue-worker-probes]], [[cumulus-queue-store-probes]],
[[cumulus-jobs-under-dev-probes]], [[cumulus-queue-recurring-probes]].
