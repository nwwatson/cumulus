---
name: cumulus-queue-log-line-probes
description: How PR #381 (issue #336, the queue's `job succeeded in N ms` info line) was reviewed — what pins a queue log line, the mutants reasoned through, and the two small gaps left
metadata:
  type: project
---

PR #381 (#336, 2026-12-14) had no Blocking. One `logger.info` in
`JobRunner.runReporting` after `store.succeed` matched, plus
`JobRunner.succeededMessage(after:)`, a README sample line and tests.
`swift test --filter CumulusQueueTests` passed 126/126 three times in a row
(about 3 s each with Mongo up).

**Why:** a log-line PR is small enough that the review is mostly "which
mutant would each test catch", and the answer is reusable for the next queue
line.

**How to apply — on any PR that adds or changes a queue log line:**

- **Where each property is pinned.** Level: `logs.entries(.info, containing:)`
  in QueueTestSupport filters by level, so a wrong level fails the count.
  Metadata: `job.id` / `job.name` / `job.attempt` come from the logger built
  at the top of `runReporting`; a line logged through `application.logger`
  instead loses all three. README: `NewCommandTests.readmeSaysWhereJobsRun`
  needs the phrase contiguous in both the template README and a
  `Sources/CumulusQueue` file.
- **Negatives must wait for something logged after the point under test.**
  The lost-lease negative is sound only because it waits for the
  "superseded" warning, which is written after `store.succeed` returned. The
  shutdown-release negative is doubly protected (a removed `stillHeld` guard
  still fails the claim match), so it proves little by itself.
- **Captured-log format differs from the README's.** Under `swift test` no
  `LoggingSystem.bootstrap` runs, so lines print as
  `… info codes.vapor.application: job.attempt=1 … [CumulusQueue] message`.
  The README's `[ INFO ] message [k: v]` is Vapor's console logger in a
  generated app; no test compares the two.
- **Piping `swift test` through `grep … | head -20` loses the summary** when
  "started" lines match the pattern. Grep for `Test run with|recorded an
  issue|✘` only.

Left unpinned on #381: the supervised duration includes the heartbeat
task's teardown (the plan accepts it, the doc comment says "`perform`'s
duration"); `QueueIntegrationTests.succeededJobIsDeleted` does not assert
`job.id`; nothing asserts the line is hidden at `notice` (it rests on
Vapor's `Logger.Level.detect`).

Related: [[cumulus-queue-worker-probes]], [[cumulus-jobs-under-dev-probes]],
[[cumulus-review-workflow]].
