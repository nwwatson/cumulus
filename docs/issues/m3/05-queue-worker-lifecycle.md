---
title: "Queue: worker loop — polling, concurrency, graceful shutdown, recovery of claims held by a dead worker"
labels: [complexity:high, area:queue, kind:feature]
depends_on: [01-design-queue, 04-queue-enqueue-claim-retry]
---
## Milestone & why now
M3. Draft 04 can store and claim; nothing runs. Prose runs one worker
process with three threads and a dispatcher (`config/queue.yml`), or
workers inside Puma (`SOLID_QUEUE_IN_PUMA`). PRD §4.5: "Workers run
in-process (`cumulus dev`) or as a dedicated container
(`serve --workers`)".

## App-developer API
As the queue ADR settles it. Its sketch:
```swift
// configure.swift
app.cumulus.queue.register(SendNewsletterJob.self, PublishScheduledPostsJob.self, …)
app.cumulus.queue.workers = .inProcess(concurrency: 3)   // or none; a `work` command runs them alone
```
```
./App serve --workers        # or: ./App work — the ADR names the command
```

## Rails analogue / deliberate divergence
`bin/jobs` (Solid Queue supervisor, workers, dispatcher) and the Puma
plugin. Divergence: Swift structured concurrency instead of forked
processes and threads; one process type per container.

## Acceptance Criteria
- [ ] A running worker performs an enqueued job without the test calling
      `perform`; test `workerRunsEnqueuedJob`.
- [ ] With concurrency N, no more than N jobs are in `perform` at once;
      test `workerHonoursConcurrency`.
- [ ] An idle worker issues no more than one claim query per polling
      interval; the interval is configurable and the test pins it.
- [ ] On shutdown (the signal Vapor's `serve` handles) the worker stops
      claiming and either lets the running job finish within the ADR's
      grace period or releases its claim; no job is left claimed by a
      worker that has exited; test `shutdownLeavesNoOrphanedClaim`.
- [ ] A job claimed by a worker that died (simulated by abandoning the
      claim) becomes claimable again after the ADR's timeout and its
      attempt is counted; test `staleClaimIsRecovered`.
- [ ] A job that outlives the timeout while its worker is alive is not
      handed to a second worker (heartbeat or the ADR's equivalent);
      test `longJobIsNotStolen`.
- [ ] `perform` receives the ADR's context with a working database, and
      a job can enqueue another job from it; test `jobCanEnqueue`.
- [ ] A throwing job is logged with its type, id and attempt, and the
      worker carries on with the next job.
- [ ] The standalone worker command exits non-zero with a message when
      `MONGO_URL` is unreachable, rather than idling.

## Tests
Mongo integration with an injected clock where time matters. Two
`Application`s in one test process stand in for two containers.

## Out of scope
- `cumulus dev`, `cumulus new`'s compose file and Dockerfile (draft 16).
- The recurring scheduler (draft 06).
- The many-workers soak and crash probe (draft 17).
