---
name: cumulus-delayed-enqueue-probes
description: Review of PR #505 (#481, ADR 0080 public enqueue(_:at:)) — the claim-order over-claim that was Blocking, what the five tests pin, and what stays unpinned for #474
metadata:
  type: project
---

PR #505 (#481, `JobQueue.enqueue(_:at:)`, ADR 0080) reviewed 2026-12-16: one
Blocking (wording only), four non-blocking, three nits. Five new tests green
through `run-gated.sh 481 swift test --filter 'delayed|Delayed'` (0.03 s).

**The Blocking finding.** ADR 0080 decision 3, the public `///` and a test
title all said a past instant is claimed "ahead of jobs already waiting". The
claim is `filter availableAt <= now, sort availableAt: 1`
(`JobStore.claim`), so it is ahead only of waiting jobs with a *later*
`availableAt`; a backlog older than the instant goes first. The test used a
job at `t0` against one at `t0 - 3600`, the favourable case only.

**Why:** any sentence about queue order must be read against the claim sort,
which knows nothing but `availableAt` (no state filter, no `enqueuedAt`
tiebreak in the claim itself). A false sentence in a new ADR is graded
Blocking here because ADRs are annotated, never reworded, after merge.

**How to apply:** on #474 (FederatePostJob, the first caller) and any later
queue PR, grep the diff for "ahead", "first", "before", "priority" and check
each against the sort. Also still unpinned after #505:

- `job.queue.enqueue(_:at: job.now + d)` inside a `performEnqueued(at: x)`
  drain (ADR 0080 decision 4 names no test; the plan's "a delayed job
  enqueued during a drain is not run by that drain" was dropped from the ADR).
- `JobQueue.clock`'s doc names only `enqueue(_:)` as stamped by it.
- Draft 47's sample uses a bare `now` and calls the method a gap; ADR 0080
  decision 4 is the source for #474, not the draft.

Process facts: the request barred source edits, so no scratch-test mutants;
say so in the report. ADR numbers were being claimed by parallel open PRs
(0078 by #486/#499, 0079 by #490): check
`git ls-tree <remote-branch> docs/adr/` across `git branch -r` before calling
a gap in the index a fault. The request wanted Blocking / Non-blocking / Nits
in a scratchpad file; that overrides the default section names.

Related: [[cumulus-queue-store-probes]], [[cumulus-queue-test-helper-probes]],
[[cumulus-doc-contract-review]].
