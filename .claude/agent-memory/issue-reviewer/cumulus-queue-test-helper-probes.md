---
name: cumulus-queue-test-helper-probes
description: Probes for CumulusTesting's queue calls enqueued/performEnqueued (PR #334, issue #318, ADR 0047) — four scratch probes that were green, the two pins left open, and the report-file rule when the request wants a PR-comment body
metadata:
  type: project
---

PR #334 (#318, `enqueued(_:)`, `performEnqueued(at:)`, `JobNotPerformed`,
ADR 0047) reviewed 2026-12-09: no Blocking, two non-blocking and a nit.
`CumulusQueueTests` 106/106 in 3 s; `QueueTestHelperTests` 21/21 four times.
Local `master` matched `origin/master` this time.

**Why:** the PR's suite is strong (run journal plus stored documents, a 2001
instant that only the clock pin can satisfy), so findings came only from
stepping outside its listed cases.

**How to apply:** on #300 (`deliverLater`) and #303 (`cumulus g job`), which
call `performEnqueued()`, reuse these as
`Tests/CumulusQueueTests/ZZScratchProbe.swift` per
[[cumulus-queue-store-probes]] (`@testable import CumulusTesting` too):

- **Lost job.** Insert a registered job's record with `attempts: 5`; the
  drain throws `JobNotPerformed` with the name and "worker lost the job".
  Green on #334 but no test pins it (ADR 0047 decision 2 names four cases,
  the suite pins three).
- **Sub-millisecond instant.** Drain at `1_000_000_000.0007` with a chain
  job: all links ran, but `JobContext.now` was 0.7 ms before the argument
  (`snappedToBSONMillisecond` truncates). The public doc says "is `instant`".
- **Enqueue of an unregistered type inside `perform`.** `QueueError` is
  rethrown unchanged, the job is `ready` with `attempts` 1, clock back to nil.
- **Wall-clock enqueue, past instant.** Not run, still listed by `enqueued`:
  the documented limit of ADR 0047 decision 6.

Facts worth keeping:

- The worker calls `runner.run(...)`, a wrapper over `runReporting(...)`
  since #334; a later change to `runReporting` changes the worker too.
- `enqueued` sorts `availableAt`, `enqueuedAt`, `id`, but the public promise
  is only `availableAt`; two quick public enqueues can tie on both stamps and
  fall to random `_id` order.
- `QueueTestHelperTests` finishing in 0.09 s is real, not a skip: check for
  per-test "passed after" lines before suspecting it.
- `swift format lint` needs `-r` for directories.
- The idle-claim flake in `QueueWorkerTests` is #322; a PR body that
  describes it should cite it.

Report files: when the request asks for a scratchpad Markdown file as the
body of a PR comment, writing it there is input for `gh pr comment`, and the
full findings still go back in the handback. See
[[cumulus-queue-recurring-probes]] for the earlier case where findings went
back inline only.

Related: [[cumulus-queue-worker-probes]], [[cumulus-review-workflow]].
