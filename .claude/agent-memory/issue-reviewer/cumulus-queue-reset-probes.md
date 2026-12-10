---
name: cumulus-queue-reset-probes
description: Review of PR #341 (issue #338, ADR 0049 queue.reset() in CumulusTesting) — the ADR sample that fails as written because reset makes every schedule unseen, and the scratch probe that shows it
metadata:
  type: project
---

PR #341 (#338, `JobQueue.reset()`, `JobStore.removeAll()`,
`RecurringStore.removeAll()`, ADR 0049) reviewed 2026-12-09: code clean, one
finding against the ADR's own sample. `QueueTestHelperTests` 24/24 in 0.25 s.

**The finding.** After `reset()` every schedule is unseen, and
`runRecurring(at:)` runs every unseen schedule's latest past tick. ADR 0049's
sample (`reset()`, tick Monday 08:00, expect
`enqueued(SendDigestsJob.self) == [.weekly]`) is false in the app it is
written for: #313 and ADR 0040 declare weekly and monthly `SendDigestsJob`
schedules, and the probe returned both. A test that must show "only the
weekly fires on Monday" has to prime at an earlier instant first, and there
is no way to clear jobs without clearing schedule records.

**Why:** an ADR is frozen once accepted, so a wrong sample has to be caught
in the PR that adds it; the suite only uses one `everyMinute` schedule, so
no test shows the multi-schedule behaviour.

**How to apply:** for any ADR sample that calls `runRecurring`, count the
schedules the real app declares (ADR 0040 §6, the port issue) and run the
sample as a `ZZScratchProbe` with that many schedules
([[cumulus-queue-store-probes]]). On #310/#313 port reviews, check how the
test isolates one schedule's tick.

Facts checked and fine: no in-memory "already run" state on the
`runRecurring` path (only the serving scheduler holds a wake time); Vapor's
`Environment ==` compares names only; prose-swift test apps are
`Application.make(.testing)` on per-suite databases with `.serialized`;
`deleteAll` keeps indexes (probed); the exit test's debug stderr pin kills
guard-removal and guard-reorder mutants, and the not-connected trap has no
test here or for the sibling helpers.

Related: [[cumulus-queue-recurring-probes]],
[[cumulus-queue-test-helper-probes]], [[cumulus-design-adr-review]].
