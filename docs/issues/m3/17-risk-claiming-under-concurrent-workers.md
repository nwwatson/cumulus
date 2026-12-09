---
title: "Risk: job claiming and recurring enqueue under concurrent workers and crashes"
labels: [complexity:high, area:queue, kind:risk]
depends_on: [04-queue-enqueue-claim-retry, 05-queue-worker-lifecycle, 06-queue-recurring-jobs]
---
## Milestone & why now
M3. Epic #20's one named risk: "Job claiming correctness under
concurrent workers needs real-Mongo integration tests, not mocks". A
double claim sends a newsletter twice; a lost claim never sends it. The
unit-sized tests in drafts 04–06 show the mechanism; this issue attacks
it at volume and across real processes, the way #214 attacked index
migrations.

## App-developer API
None. A probe and a standing test.

## Rails analogue / deliberate divergence
Solid Queue leans on `FOR UPDATE SKIP LOCKED`. MongoDB has no such
thing; correctness rests on single-document atomicity of
`findAndModify` and on unique indexes. That difference is the risk.

## Acceptance Criteria
- [ ] A test enqueues 2,000 jobs that each insert a row keyed by job id
      into a collection with a unique index, runs 8 workers at
      concurrency 4, and asserts 2,000 rows, zero duplicate-key errors
      and zero jobs left ready or claimed; test
      `soakEveryJobRunsExactlyOnce` (tagged so `bin/check` can run it or
      skip it by the time budget recorded in the PR).
- [ ] A probe with two real worker processes (two containers on one
      Mongo) gives the same result, and its transcript is committed
      under `docs/demos/m3/queue-claiming/`.
- [ ] `kill -9` of a worker mid-job: the job is performed again after
      the stale-claim timeout and exactly once more; transcript in the
      same directory.
- [ ] Two schedulers running for ten ticks enqueue ten jobs per
      schedule, not twenty.
- [ ] A Mongo restart while workers are running: workers reconnect or
      exit non-zero (so the container restarts); neither a silent idle
      worker nor a lost job; transcript committed.
- [ ] The claim query uses an index: `explain` shows no collection scan
      with 100,000 finished jobs present; the output is in the PR.
- [ ] The doc comment on the job protocol states the delivery guarantee
      in one sentence (at-least-once; jobs must be idempotent) and the
      cumulus-conventions skill repeats it.
- [ ] Every fault found is filed as a `kind:gap` issue and added to the
      M3 ledger.

## Tests
Mongo integration at volume; a multi-process container probe with a
committed transcript.

## Out of scope
- Replica-set failover and write-concern tuning (the deployment is one
  mongod, PRD goal 3).
- Throughput targets. Prose's list is small.
