# Issue #305: Risk: job claiming and recurring enqueue under concurrent workers and crashes

## Understanding

A `kind:risk` issue with no app-developer API. It asks for evidence, at
volume and across real processes, that ADR 0040's claim (one
`findAndModify`, a lease) and recurring claim (a conditional update) neither
run a job twice without cause nor lose one. It also asks for three items
from PR #320's review to be measured and written down. The deliverables are:

1. Standing tests in `Tests/CumulusQueueTests` (real MongoDB, Swift Testing).
2. A container probe with a committed transcript under
   `docs/demos/m3/queue-claiming/`, in the style of #214's
   `docs/demos/m2/index-migrations/` (`probe`, `transcript.txt`, `README.md`).
3. Doc comments and one code comment in `Sources/CumulusQueue`. **No
   behaviour change in `Sources/` is planned.**
4. A `kind:gap` issue for every fault the run confirms, and a ledger line.

This is a probe issue, so it names no Prose file. That is expected here (the
transcript is the source of truth), not a defect in the issue.

### What the planner already measured (2026-12-09)

Run on macOS, Swift 6.4, MongoKitten 7.16.3, `mongo:8` = 8.3.17, in a scratch
copy of this branch with a temporary test file. These are predictions for
the implementer to reproduce, not results to copy into the PR.

| Question | Result |
|---|---|
| Soak: 2,000 jobs, 8 serving apps in one process, concurrency 4, the suite's short timings | 3 runs: drained in 8.4–9.2 s (test 9.0–9.8 s). 2,000 rows, 2,000 runs, 0 duplicates, 0 log lines at warning or above. Each worker issued 212–284 claims. Enqueueing 2,000 jobs one by one took 0.57 s. |
| Claim `explain` with 100,000 failed jobs, 10 ready, 5 running | With the sparse index: `UPDATE <- LIMIT <- FETCH <- IXSCAN(availableAt_1)`, 1 key and 1 document examined. Without it: `UPDATE <- SORT <- COLLSCAN`, 100,015 documents examined. `explain` does not modify anything. |
| `docker pause` on Mongo, then wait | No log line for 31.1 s. Then `job claim failed: The query timed out` once, and later claims fail faster with a driver warning `Failed to do handshake`. |
| `docker pause` on Mongo, `stop()` 1.5 s later, 2 s grace | `stop()` returned after **37.0 s**. Cancelling the task group did not interrupt the driver call. The claim then failed with `The query timed out` and was logged, because it is not a `CancellationError`. PR #320's reviewer measured 30.1 s with a 1 s grace. |
| `docker stop` on Mongo for 45 s, then `docker start` | Run 1 (15 s outage): no failed-claim line in 15 s and `claimsIssued` did not move, so the claim in flight at the drop was hanging. Runs 2 and 3: one `job claim failed: No hosts could be connected with…` per second from about 2.6 s after the stop, with two driver warnings per claim. After the server returned, a job enqueued on a fresh connection ran within 1 s. So the worker does reconnect. |

Two things in the issue body do not match these measurements. Plan against
the measurements:

- **"`stop()` waits out the driver's 30 s query timeout."** It is 30–37 s,
  and the upper part is a second driver timeout (a handshake on a new
  connection). The issue's "no failed claim is logged meanwhile" holds.
- **"the client saw a `CancellationError`" (finding 6).** No run produced a
  `CancellationError` from a MongoKitten call. A claim cancelled at grace
  expiry kept waiting and then failed with a driver error, or returned its
  record. The orphaned claim is still possible, by another route: see step 9.

### Overlap with #329, and what this issue does about it

#329 ("a dropped Mongo connection mid-claim hangs shutdown and a #293 test
forever") owns bounding `stop()` and the ADR 0040 amendment if it is left
unbounded. **This issue does not change `stop()`'s behaviour.** For the
"never answers" and "claim in flight at grace expiry" criteria it measures,
documents on `QueueWorker.stop()`, adds a code comment, and adds its
numbers to #329 as a comment. The issue's wording allows this ("either bound
it or document it"; "fix it, or record it in a code comment").

### Interpretations to flag

- **"a row keyed by job id".** `JobContext` has no job id, and adding one is
  new API. The test job carries its own key in its payload (one fresh
  `ObjectID` per enqueued job) and inserts `{ _id: key }`. Every
  collection's `_id` index is unique, so a second run of the same job is a
  duplicate-key error. This also catches a double enqueue.
- **"finished jobs" in the `explain` criterion.** A job that succeeds is
  deleted (ADR 0040 §3). The only finished jobs that stay are failed ones,
  which have no `availableAt`. The test stores 100,000 failed documents.
- **"jobs enqueued during the outage".** Nothing can be enqueued while Mongo
  is down. The probe covers both readings: jobs enqueued right after Mongo
  returns (restart scenario), and jobs enqueued through a third container
  while only the workers are cut off from Mongo (partition scenario).
- **"tagged so `bin/check` can run it or skip it".** `swift test` has no
  tag filter (checked: `swift test --help` on 6.4 offers only `--filter` and
  `--skip` on identifiers). The suite carries a `.soak` tag and an
  environment gate. See step 3.

## Milestone

M3 (PRD §5: "a scheduled newsletter reaches a real inbox"). The Prose need
is `SendNewsletterJob` and the every-minute `SendScheduledNewslettersJob`
running in more than one `serve` process during a deploy: a double claim
sends a newsletter twice, a lost claim never sends it. This is epic #20's one
named risk.

## ADR Coverage

No new API surface. ADR 0040 (accepted) covers everything attacked here: §4
(claim and lease), §6 (recurring claim, the claim-release rule, every
schedule attempted each pass) and §7 (workers in `serve`, shutdown). ADR 0015
permits `import MongoKitten` in CumulusQueue and its tests. ADR coverage is
complete. No `/design-api` run is needed.

The plan does not edit ADR 0040. If the probe shows a decision is wrong,
that is a gap issue, not an edit here.

## Files to Touch

Tests:

- `Tests/CumulusQueueTests/QueueSoakTests.swift` — **new.** Suite
  `QueueSoakTests` with `soakEveryJobRunsExactlyOnce` and
  `claimUsesTheSparseIndexAmongFailedJobs`, its `SoakJob` and counters.
- `Tests/CumulusQueueTests/QueueTestSupport.swift` — add
  `extension Tag { @Tag static var soak: Self }`. Nothing else.
- `Tests/CumulusQueueTests/QueueSchedulerTests.swift` — add
  `twoSchedulersTenTicksEnqueueTenJobsPerSchedule`.

Sources (comments only):

- `Sources/CumulusQueue/QueueWorker.swift` — `stop()`'s doc comment states
  the measured bound when MongoDB does not answer. A code comment at the
  `.claimed(.failure(let error), _)` case records the orphaned claim
  (finding 6).
- `Sources/CumulusQueue/RecurringScheduler.swift` — `stop()`'s doc comment
  gets the same one-sentence bound (a pass in flight waits on the driver).
- `Sources/CumulusQueue/Job.swift` — the delivery paragraph already states
  the guarantee (#292). Add the one cause it leaves out: a job also runs
  again when the write recording its outcome fails.

Gate:

- `bin/check` — a fourth step that runs the soak suite alone, skippable with
  `CUMULUS_SKIP_SOAK=1`. The header comment is updated to say four steps.
- `.github/workflows/ci.yml` — the same step after `swift test --skip-build`
  in both test jobs. CI is disabled, but `bin/check`'s header says the two
  stay in sync.

Probe (all new, under `docs/demos/m3/queue-claiming/`):

- `probe` — the bash script. One-off probe scripts live beside their
  transcript, not in `bin/`.
- `transcript.txt` — its unedited output from one run.
- `README.md` — what was asked, what happened per scenario, versions, how to
  re-run, the gap issues filed.
- `app/Package.swift`, `app/Sources/App/Entrypoint.swift`,
  `app/Sources/App/configure.swift`, `app/Sources/App/Jobs.swift`,
  `app/Sources/App/EnqueueCommand.swift` — the worker executable.
- `app/Dockerfile`, `app/compose.yaml` — its image and the two-worker stack.

Ledger and skill:

- `docs/issues/m3/README.md` — tick #305. Add one unticked box per gap
  issue filed.
- `.claude/skills/cumulus-conventions/SKILL.md` — **verify only.** Line 428
  already says "Delivery is **at-least-once**: every job must be idempotent."
  Edit it only if it has drifted from the `Job` doc comment.

Not touched: `Sources/CumulusTesting` (#318 in flight), `Sources/cumulus`
(#304 in flight), the root `Package.swift`, `docs/adr/`, `docs/demos/m3/README.md`
(#314 owns the milestone demo page).

### Why the worker executable is a package under `docs/demos`

The probe needs a real `App serve` binary with jobs registered. Three places
were considered:

- **A package beside the probe (chosen).** It depends on the checkout by
  path, sees only public API, and is compiled only inside `docker build`. It
  adds nothing to the root manifest, to `bin/check`'s build time, or to the
  strict-warnings surface. `bin/check` lints only `Sources Tests Plugins`,
  so it is not linted either. This is the consumer shape `cumulus new`
  generates, so the probe exercises the queue the way an app does, with the
  real 60 s lease, 20 s heartbeat, 1 s poll and 8 s grace.
- **An executable target in the root `Package.swift`.** Rejected: every
  `swift build` would compile it, and probe code would sit in the framework
  package for good.
- **A `cumulus new` app plus job files.** Rejected: it depends on
  `Sources/cumulus` while #304 is changing what a generated app contains.

## Order of Operations

Each step can be checked on its own. Steps 1–5 need only a local Mongo.
Steps 6–8 need Docker and about 30 minutes.

### 0. Start state

`git fetch && git rebase origin/master`. Confirm #292–#294 are on the
branch: `ls Sources/CumulusQueue/RecurringScheduler.swift`. Run
`swift build --build-tests` once.

### 1. `soakEveryJobRunsExactlyOnce`

In the new `QueueSoakTests.swift`:

```swift
@Suite(
    "Queue soak",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .enabled(
        if: ProcessInfo.processInfo.environment["CUMULUS_QUEUE_SOAK"] == "1",
        "set CUMULUS_QUEUE_SOAK=1 to run the volume tests (bin/check does; ≈15 s)"),
    .tags(.soak),
    .timeLimit(.minutes(2))
)
struct QueueSoakTests { … }
```

- `SoakJob: Job` has `token: String` and `key: ObjectID`. `perform` does
  `job.db.mongo["soak_rows"].insert(["_id": key])`. A raw insert does not
  throw on a duplicate: it returns `writeErrors` with code 11000. On 11000
  the job adds one to a per-token duplicate counter and returns normally. On
  any other write error it throws. It then records the run: a per-token run
  count, the attempt number, and `ObjectIdentifier(job.application)`.
  Returning normally on a duplicate matters. A throw would retry the job
  3 s later and hide the count.
- The test uses `withServingApps(8, jobs: [SoakJob.self], configure: {
  $0.cumulus.queue.concurrency = 4 })`. It sets no clock: `t0` is in 2027,
  and a `t0`-clocked worker cannot claim jobs stamped with the wall clock.
- It enqueues 2,000 jobs with `queue.enqueue(_:on:)` before any app starts,
  so all eight workers begin against a full queue. Then it starts the eight
  apps.
- It waits with `eventually(within: .seconds(90), …)` for
  `JobRecord.count(on: db) == 0`.
- It asserts:
  - `soak_rows` holds 2,000 documents;
  - the duplicate counter is 0;
  - the run count is 2,000 and every recorded attempt is 1;
  - `JobRecord.count == 0`, which covers ready, running and failed at once;
  - all eight applications performed at least one job (the positive control
    that eight workers took part);
  - no app logged at `.warning` or above.

Verify: `CUMULUS_QUEUE_SOAK=1 swift test --filter QueueSoakTests` passes
(`--filter` matches the type name, not the display name). Run it 10 times
in a loop and record the slowest time for the PR.

**Mutant check (do it, then revert).** In `JobStore.claim`, delete the
`"availableAt": now.addingTimeInterval(Self.lease),` line from the `$set`.
A running job then stays claimable. The test must fail.
The planner ran this mutant once: the queue never drained (jobs were parked
as "worker lost the job"), with 10,000 runs and 8,000 duplicate keys for
2,000 jobs. So the unmutated test's zero is a real zero. With the mutant the
test fails only when the 90 s wait runs out; to fail sooner, let the wait
also end when the duplicate counter is above zero.

### 2. `claimUsesTheSparseIndexAmongFailedJobs`

In the same suite, on `withQueue(jobs: [SoakJob.self])`:

1. Run `db prepare` in-process to create the index. Copy the `prepare()`
   helper from `QueueIntegrationTests.dbPrepareCreatesTheJobsIndex`.
2. Insert 100,000 failed documents with `db.mongo[JobRecord.collection]
   .insertMany` in batches of 5,000: `state: "failed"`, `attempts: 5`,
   `lastError`, `enqueuedAt`, `failedAt`, no `availableAt`, no `claim`. Add
   10 ready jobs and 5 running ones (`availableAt` 60 s ahead, a `claim`).
3. Run `explain` on the claim as a raw command. The pattern is
   `setRecurringValidator` in `QueueSchedulerTests.swift`:
   `db.mongo.pool.next(for: .writable)`, then `executeCodable` (or
   `executeEncodable` + `getDocument()`) with
   `["explain": ["findAndModify": "cumulus_jobs", "query": …, "sort": …,
   "update": …, "new": true], "verbosity": "executionStats"]`. The query,
   sort and update must be the ones `JobStore.claim` sends. Read them from
   that function when writing the test.
4. Walk `queryPlanner.winningPlan` (through `queryPlan` when present, then
   `inputStage` / `inputStages`) and collect the stage names.
5. Assert: no stage is `COLLSCAN`; one stage is `IXSCAN` with `indexName
   == "availableAt_1"`; `executionStats.totalDocsExamined <= 1` and
   `totalKeysExamined <= 1`. Read numbers as `Int32`, `Int64` or `Int`: the
   server answers in more than one width.
6. **Negative control in the same test:** drop the index, run `explain`
   again and expect `COLLSCAN` with `totalDocsExamined >= 100_000`. This
   proves the walker can see a collection scan.
7. Then prove the real claim agrees: `JobStore(db:).claim(at:)` returns one
   of the 10 ready jobs (recreate the index first).

Expected stage chain on 8.3.17: `UPDATE <- LIMIT <- FETCH <-
IXSCAN(availableAt_1)`. Do not pin the whole chain. Pin the three facts in 5.

### 3. Gate wiring

`bin/check`, after `swift test --skip-build`:

```bash
echo "== queue soak (#305) =="
if [ "${CUMULUS_SKIP_SOAK:-}" = "1" ]; then
  echo "skipped: CUMULUS_SKIP_SOAK=1"
else
  CUMULUS_QUEUE_SOAK=1 swift test --skip-build --filter QueueSoakTests
fi
```

Why a separate step and not the main `swift test` run:

- Eight serving apps draining 2,000 jobs load the machine for about 9 s.
  Swift Testing runs suites in parallel, and #322 already records a queue
  test that is timing-sensitive under load. Alone, the soak disturbs nothing.
- The main run reports the suite as skipped with the reason text, so it is
  visible that it exists.

Update the header comment (three steps become four; name the two variables
and the budget). Add the same step to both test jobs in
`.github/workflows/ci.yml`.

**Time budget:** the step should take under 30 s on the development
machine (predicted: soak about 10 s, the `explain` test a few seconds, plus
process start). Record the measured figure in the PR body. If it measures
over 60 s, keep the step and say so in the PR. Do not switch the default
to skipped without asking.

Without Mongo the step still passes: the suite's first trait skips it.
Verify with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x bin/check` or by
reading the skip line.

### 4. `twoSchedulersTenTicksEnqueueTenJobsPerSchedule`

In `QueueSchedulerTests`, beside `twoSchedulersEnqueueOneJob` (which stays):

- Two schedules of two job types, because a key is the stored name plus the
  cadence: `.everyMinute(RecordingJob(token: a))` and
  `.everyMinute(StrictJob(token: b, requiredField: 1))`.
- `withServingApps(2, jobs: [], recurring: [...], configure: {
  $0.cumulus.queue.clock = clock.now })`. Start both. Wait for each
  scheduler's first pass.
- For `tick` in 1...10: note both `passesCompleted`, set the clock to
  `t0 + 60 × tick`, wait for both schedulers to pass, then wait for
  `runs(a).count == tick && runs(b).count == tick` and an empty `cumulus_jobs`.
- After the loop, wait for two more claims per worker, then assert
  `runs(a).count == 10`, `runs(b).count == 10`, `cumulus_jobs` empty, and
  both `lastRunAt` values equal `t0 + 600`.

It inherits the suite's `.timeLimit(.minutes(1))`. It is not soak-gated: it
takes about a second.

**Mutant check (do it, then revert).** In `RecurringStore.claim`, change the
filter to `["_id": key]` (drop the `lastRunAt: { $lt: tick }` condition).
Both schedulers then enqueue every tick. The test must fail with counts
above 10.

### 5. The probe app

`docs/demos/m3/queue-claiming/app/`. It is built only inside Docker.

- `Package.swift`: tools 6.2, `.package(name: "cumulus", path: "../cumulus")`
  (the explicit `name:` is required: a checkout directory is rarely named
  `cumulus`), Vapor `from: "4.106.0"`, one executable target `App` depending
  on the `Cumulus` product and Vapor. No template plugin: there are no views.
- `Entrypoint.swift`: the generated app's (`Sources/cumulus/AppTemplate/app/Entrypoint.swift`),
  including `LoggingSystem.bootstrap(from: &env)`.
- `configure.swift`: `app.cumulus.database.connect()` (reads `MONGO_URL`),
  `app.cumulus.models = [ProbeRow.self, …]`,
  `app.cumulus.queue.jobs = [SoakJob.self, SlowJob.self]`,
  `app.cumulus.queue.recurring = [.everyMinute(TickJob())]`,
  `app.cumulus.queue.concurrency` from `QUEUE_CONCURRENCY` (default 4), a
  `GET /up` that pings the database, and the `enqueue` command.
- `Jobs.swift`. Only public API: `import CumulusData`, `CumulusQueue`, `Vapor`.
  - `ProbeRow` (`@Model("probe_rows")`): `id`, `jobKey: Int`, `host:
    String`, with `Index(\.jobKey, unique: true)`. This is the issue's
    "collection with a unique index", created by `db prepare`.
  - `SoakJob { n: Int, sleepMilliseconds: Int }`: sleeps if asked, then
    `ProbeRow(…).insert(on: job.db)`. On `InsertFailed` with code 11000 it
    inserts a `ProbeDuplicate { jobKey, host, attempt }` and returns. So
    duplicates are counted in Mongo, across processes.
  - `SlowJob { n: Int, seconds: Int }`: inserts a `ProbeRun { jobKey, host,
    attempt, phase: "started" }`, sleeps with `try await Task.sleep`, then
    inserts `phase: "finished"`. `probe_runs` has no unique index: the
    scenario counts runs.
  - `TickJob`: inserts a `ProbeTick { at: job.now, host }`.
  - `host` is `ProcessInfo.processInfo.hostName`, which in a container is
    the short container id, so `docker kill <host>` works.
- `EnqueueCommand.swift`: `App enqueue soak <count> [--sleep-ms N]
  [--from K]` and `App enqueue slow <seconds>`. It is not `serve`, so it
  starts no worker (ADR 0040 §7).
- `Dockerfile`: the template's shape, single stage, no Tailwind.
  `FROM scratch AS cumulus`, `FROM swift:6.2-noble`, `WORKDIR /build/app`,
  `COPY . .`, `COPY --from=cumulus / /build/cumulus`, `RUN swift build
  --product App` (debug: this is not a throughput probe),
  `CMD ["./.build/debug/App", "serve", "--env", "production", "--hostname",
  "0.0.0.0", "--port", "8080"]` in exec form, so the app is PID 1 and
  receives SIGTERM. Set `LOG_LEVEL=info` in compose: production defaults to
  `.notice` and would hide the queue's start lines.
- `compose.yaml`: `mongo` (`mongo:8`, a named volume, the template's
  healthcheck, **no published port**), `worker-a` and `worker-b` (the same
  image, `MONGO_URL: mongodb://mongo:27017/cumulus_305_probe`, `depends_on`
  mongo healthy, **no `restart:`**, so an exit stays visible), and a
  `tools` profile service of the same image for one-off commands.

Verify: `docker build --build-context cumulus=<scratch archive> app/`
succeeds. Expect the harmless `Internal Error: dataCorrupted … "Corrupted
JSON"` line (ADR 0017).

### 6. The probe script

`docs/demos/m3/queue-claiming/probe`. Model it on
`docs/demos/m2/compose-wait-healthcheck/probe` (header comment, tool checks,
knobs printed, EXIT-trap cleanup). Rules that carry over:

- bash 3.2 portable: no `timeout(1)`, no `sed -i`, no `date +%N`. Waits are
  counted loops with a limit, and each prints how long it took.
- Sources are scratch copies under one `mktemp -d`: `git archive "$(git
  write-tree)" | tar -x` for the cumulus context (stage edits first), and a
  copy of `app/`. Never build in the checkout. Use `COPYFILE_DISABLE=1` with
  `tar` on macOS.
- Its own names: compose project `cumulus-305-probe-$$` (set
  `COMPOSE_PROJECT_NAME`, since zsh and bash differ on splitting `-p name`),
  image `cumulus-305-probe`, database `cumulus_305_probe`. Run `docker ps`
  first: other sessions hold 27017, 8080 and others. Cleanup is `docker
  compose down -v` and `docker rmi` in the trap. Nothing is removed by
  pattern. Never touch `cumulus-test-mongo`.
- `PROBE_REUSE_IMAGE=1` keeps and reuses the image.
- Every assertion prints `PASS` or `FAIL` with the numbers, the script
  carries on after a `FAIL`, and it exits non-zero at the end if any failed.
  A `FAIL` in the transcript is a finding, not a reason to edit the script
  until it passes.
- Mongo is read with `docker compose exec -T mongo mongosh --quiet
  cumulus_305_probe --eval '…'`. Wrap `runCommand` in try/catch.

Scenarios, in this order. "Predicted" means read from source or from the
planner's host-side runs above, **not run in containers**.

**P0 — header.** Docker and compose versions, `db.version()`, the cumulus
commit, the build time, both workers' start lines (`queue: running jobs in
this process, concurrency 4, polling every 1.0 seconds` and `queue: running
1 recurring schedule in this process`). Record `cumulus_recurring`'s
`lastRunAt` as `L0` once both schedulers have passed.

**P1 — soak across two processes.** Stop both workers. `App enqueue soak
2000`. Start both. Wait for `cumulus_jobs` to hold no `SoakJob` (limit
180 s). Assert `probe_rows` = 2,000, `probe_duplicates` = 0, no `SoakJob`
left in any state, both hosts appear in `probe_rows` with a non-zero count
(the positive control that two processes took part), and neither worker
logged `[ ERROR ]` or `[ WARNING ]`. Print the split per host and the drain
time. Predicted: all pass, a roughly even split, under 30 s.

**P2 — `explain` at volume.** Insert 100,000 failed documents with mongosh
(batches of 5,000). Print the stage chain, `totalKeysExamined`,
`totalDocsExamined` and `executionTimeMillis` for the claim's `explain`.
Then `App enqueue soak 200 --from 2000` and assert 200 more rows, 0
duplicates. Predicted: `UPDATE <- LIMIT <- FETCH <- IXSCAN(availableAt_1)`,
1 key, 1 document. This output goes in the PR. Leave the failed documents in
place for the later scenarios.

**P3 — ten ticks, two schedulers.** Wait until `lastRunAt` is at least
`L0 + 600 s`. Read it as `L1`, wait 5 s, then assert `probe_ticks` count ==
`(L1 − L0) / 60` and that no two ticks share a minute. Print the per-host
split. P1 and P2 run inside this window, so the wait is what remains of ten
minutes. Predicted: 10 or 11 rows, equal to the tick count. The Swift test
in step 4 is the deterministic proof; this is the same claim on the wall
clock.

**P4 — `kill -9` mid-job.** `App enqueue slow 30`. Wait for a `started` row.
Read its `host`. `docker kill -s KILL <host>` and note the time. Wait for a
second `started` row (limit 120 s). Print the seconds from kill to second
start, and that row's `attempt` and `host`. Wait for one `finished` row and
an empty queue. Then wait 75 s more (past another lease) and assert exactly
2 `started` rows, 1 `finished` row, and no `SlowJob` left. Print the
killed container's exit code. Predicted: 137; the second start 40–61 s after
the kill (the lease ends 60 s after the last heartbeat, heartbeats are 20 s
apart, the poll adds up to 1 s), `attempt` 2, on the surviving host. Bring
the killed worker back with `docker compose up -d` and assert the counts
still hold after 10 s.

**P5 — shutdown baseline (the control for P7).** On a healthy stack:
(a) `time docker stop` on an idle worker; (b) `App enqueue slow 60`, wait
for `started`, `time docker stop` on that host. Print seconds and exit
codes, and for (b) the job's document right after (`state`, `attempts`) and
the other worker's `started` row. Predicted: (a) under 2 s, exit 0; (b)
about 8 s, exit 0, the log line `still running at shutdown: cancelled, and
released to run again without using an attempt`, the job `ready` with
`attempts: 0`, then started on the other worker within about 1 s with
`attempt` 1. Restart the stopped workers. Let the job finish or delete it
before going on.

**P6 — Mongo restart with work in flight.** `App enqueue soak 600
--sleep-ms 200 --from 3000` (about 15 s of work for 8 slots). After 3 s,
`docker compose stop mongo`. Wait 20 s. During the outage print: each
worker's `State.Running`, the count of `job claim failed` lines per worker,
and the first one in full. `docker compose start mongo`, wait for healthy.
Then `App enqueue soak 100 --from 4000`. Wait until no `SoakJob` is left
(limit 240 s, which covers a 60 s lease). Assert:

- **no lost job:** every `jobKey` 3000–3599 and 4000–4099 has a row;
- both workers are still running, or any that exited did so non-zero
  (print which);
- neither worker was silent: each logged at least one `job claim failed`
  during the outage, and each performed at least one job after the return;
- `probe_duplicates` for these keys is at most 8 (4 slots × 2 workers).

A duplicate here is **not a fault**. A job that inserted its row and then
could not delete itself, because Mongo had gone, runs again after its
lease: this is the at-least-once guarantee doing its work. Only a job in
flight at the stop can do this, hence the bound. Print each duplicate's key
and the matching `recording its outcome failed` log line. More than 8, or a
duplicate with no such line, is a finding.

Predicted from the host-side runs: an `.error` line per second per worker
during the outage with two driver warnings each, both workers alive
throughout, the 100 later jobs run within seconds of the return, and the
whole drain finished about 60–65 s after the stop. Also possible (seen once
in three host runs): a worker whose claim was in flight at the drop logs
nothing for up to 30 s. Record how long each worker's longest silence was.

Use `docker compose stop`, a clean shutdown. Killing mongod is out of
scope (see Non-Goals).

**P7 — a Mongo that accepts connections and never answers.** With the queue
empty: `docker compose pause mongo`. Wait 3 s. Then:

- (a) `time docker stop worker-a` with the default 10 s timeout. Print
  seconds and the exit code.
- (b) `time docker stop -t 120 worker-b`. Print seconds, the exit code, and
  the worker's log from the pause onward.

`docker compose unpause mongo`, `docker compose up -d`, `App enqueue soak 10
--from 5000`, assert 10 rows. Predicted: (a) 10 s and exit 137, because
Docker's SIGKILL arrives before the driver gives up; (b) 30–40 s and exit 0,
with no log line until a `job claim failed: The query timed out` near the
end. If (b) reaches 120 s and exits 137, `stop()` is unbounded: that is
#329's subject, so add the transcript lines to #329.

Then repeat (a) with a job running: `App enqueue slow 60`, wait for
`started`, pause Mongo, `docker stop` that host, unpause. Print the job's
document. Predicted: `state: running`, `attempts: 1` (the release could not
be written), then started again by the other worker when the lease ends,
with `attempt` 2. This is the cost the `stop()` doc comment must state: a
deploy while Mongo is not answering uses up one attempt of each running job.

**P8 — workers cut off, Mongo up.** `docker network disconnect
<project>_default <worker>` for both workers. `App enqueue soak 100 --from
6000` through the `tools` service. Wait 45 s (past the driver's 30 s
timeout). `docker network connect` both. Wait until no `SoakJob` is left
(limit 240 s). Assert all 100 rows, 0 duplicates, and both workers running
or exited non-zero. Print each worker's log across the cut and the seconds
from reconnect to the first job. Predicted: **unknown.** This is the
scenario most likely to show a silent idle worker. If a worker neither
resumes within 240 s nor exits, that is the #329 hang seen in a real
deployment shape. Record it on #329 and mark the assertion `FAIL` in the
transcript. If `docker network connect` gives the container a new address
and the result cannot be read cleanly, say so in the README and keep the
transcript.

### 7. Run it and commit the transcript

`docs/demos/m3/queue-claiming/probe > docs/demos/m3/queue-claiming/transcript.txt 2>&1`
(record this exact command line in the README; #214 did not keep its own).
One run, unedited. If the script needs a fix, fix it and run the whole thing
again.

Write `README.md` as #214's is written: the question, "the transcript is
right where they disagree", how to re-run and what it needs, a versions
table (cumulus commit, Docker, compose, `db.version()`, Swift image digest),
isolation names, then one section per scenario with what the operator did,
what happened, and the numbers. End with "Findings" (each with its gap
issue number or "none") and "What this does not show" (replica sets, a
killed mongod, throughput).

### 8. Linux run of the new tests

The macOS gate does not catch Linux faults. In a `swift:6.2-noble`
container on its native filesystem, with a Mongo beside it, run
`CUMULUS_QUEUE_SOAK=1 swift test --filter QueueSoakTests` and `swift test
--filter QueueSchedulerTests`. Put both results in the PR body, or append
them to the transcript directory as `linux-tests.txt` (M2's demo did this).
Use a shell-level watchdog: a hung MongoKitten call is not broken by
`.timeLimit`.

### 9. Comments in `Sources/CumulusQueue`

Write these **after** step 7, with the transcript's numbers, not the
planner's.

- `QueueWorker.stop()`. Keep the existing sentences and add: `stop()` also
  waits for a claim in flight, and cancelling the task group does not
  interrupt a MongoKitten call. When MongoDB accepts connections but does
  not answer, `stop()` returns only when the driver's query timeout fails
  the claim (30 s, measured N s in #305's probe), which is longer than the
  8-second grace and Docker's 10-second stop timeout. The container is then
  killed, the releases are not written, and each running job comes back
  when its lease expires with its attempt counted. Name #329 as the issue
  that owns bounding it, and the transcript path.
- `RecurringScheduler.stop()`: one sentence. A pass in flight waits on the
  driver in the same way, and `QueueBootHandler.shutdownAsync` awaits the
  scheduler before it stops the worker.
- The `.claimed(.failure(let error), _)` case in `WorkerLoop.run`: a comment
  recording finding 6. A claim cancelled at grace expiry is not interrupted.
  If the server committed the `findAndModify` and the reply never reached
  the client (the driver timed out, or the connection dropped), this branch
  sees only an error and cannot name the job. The job stays `running` with
  the attempt counted until its lease expires, and the ordinary claim then
  takes it. That is what a worker killed mid-claim leaves, and
  `QueueWorkerTests.staleClaimIsRecovered` pins the recovery. Nothing is
  lost. One attempt is used. Say what was observed about `CancellationError`
  (the planner's runs never saw one from the driver; the `stopping &&
  error is CancellationError` test stays as it is).
- `Job`'s delivery paragraph: extend "A job runs again when its worker dies
  or stalls past its lease, and when `perform` throws" with "or when the
  write recording its outcome fails (MongoDB restarting as the job
  finishes)". Keep the bold first sentence unchanged: it is the criterion's
  one sentence.

Then `swift format lint --strict --recursive Sources Tests Plugins`.

### 10. Findings, ledger, gate, PR

- For each confirmed fault: `gh issue create` with labels `kind:gap`,
  `area:queue`, milestone M3, citing the transcript lines. Before filing,
  check it is not #329 or #322 again: those get a comment with the
  transcript lines, not a new issue. Candidates are listed under Risks. File
  only what the run confirms.
- Comment on #329 with P7's and P8's numbers either way.
- `docs/issues/m3/README.md`: tick #305, add a box per new issue.
- `bin/check` passes (it now includes the soak step). State the result and
  the soak step's time in the PR body.
- PR against `master`. The body has: the soak time over 10 runs and the
  budget; P1's counts and split; P2's `explain` output; P4's kill-to-restart
  seconds; P6's lost and duplicate counts and recovery time; P7's stop times
  and exit codes; P8's outcome; the Linux run; every issue filed; and, per
  acceptance criterion, where it is met. Do not tick epic #20: the owner
  does.

## Test Strategy

All against a real MongoDB. Nothing is mocked. Every new test is in a suite
with `.enabled { await TestDatabase.isReachable() }` and a `.timeLimit`.
Each case uses its own scratch database through `withServingApps` or
`withQueue`, because the claim takes the oldest job in the whole collection.

| Test | Suite | Proves | Runs in |
|---|---|---|---|
| `soakEveryJobRunsExactlyOnce` | `QueueSoakTests` (new, `.tags(.soak)`, `.timeLimit(.minutes(2))`) | 2,000 jobs, 8 workers × 4: 2,000 rows, 0 duplicate keys, nothing ready, running or failed, all 8 workers took part, no warnings | `bin/check`'s soak step; skipped in plain `swift test` |
| `claimUsesTheSparseIndexAmongFailedJobs` | `QueueSoakTests` | With 100,000 failed jobs the claim plans `IXSCAN(availableAt_1)`, no `COLLSCAN`, ≤ 1 document examined; with the index dropped it is a `COLLSCAN` (negative control) | same |
| `twoSchedulersTenTicksEnqueueTenJobsPerSchedule` | `QueueSchedulerTests` (existing, `.timeLimit(.minutes(1))`) | Two schedulers, two schedules, ten ticks: ten runs each | plain `swift test` |

Mutants the implementer runs once and reverts (step 1 and step 4). Give the
result of each in the PR body.

Existing tests do not change, and no golden is involved. These existing
cases already pin parts of the criteria and are cited, not duplicated:
`QueueIntegrationTests.concurrentClaimsNeverShareAJob`,
`QueueWorkerTests.staleClaimIsRecovered` (the state an orphaned claim
leaves), `QueueSchedulerTests.twoSchedulersEnqueueOneJob` (five ticks, one
schedule).

Not automated, by decision: the never-answering Mongo, the Mongo restart
and `kill -9`. Each needs a server the test can break, and a MongoKitten
call that never returns cannot be stopped by `.timeLimit`, so one such test
can hang `bin/check` (this is #329). They are in the container probe, where
`docker stop` and the script's own limits bound every wait.

The probe is the generator-style proof for the multi-process criteria:
build the real thing, run it, commit the unedited transcript.

## Non-Goals

- **Bounding `stop()` or making a claim cancellable.** #329 owns it. No
  deadline in `stop()`, no `withTaskCancellationHandler`, no change to the
  order of `scheduler.stop()` and `worker.stop()`.
- **A compensating release for an orphaned claim.** `JobStore.claim` makes
  the claim id on the client, so a release by `{ claim: id }` after a failed
  claim is possible. It would be an unindexed query sent to a database that
  has just failed to answer, to save one attempt and up to 60 s. Not here.
  Mention it in the gap issue if the probe shows the orphan matters.
- **Fixing any fault the probe finds.** File it. The transcript keeps the
  `FAIL` line.
- **A job id on `JobContext`.** New API, no need: the test job carries a key.
- **An in-process TCP proxy or fault-injecting driver wrapper** to simulate
  a hung Mongo in Swift tests. It would put never-returning driver calls in
  the gate.
- **Changing `withServingApps`' timings, `JobStore.lease`, the heartbeat or
  the grace.** The probe runs the shipped values.
- **Editing ADR 0040.** Findings go to issues.
- **`Sources/CumulusTesting` and `Sources/cumulus`.** Other issues are in
  flight there. The probe app does not use `cumulus new`.
- **Replica sets, write concern, a killed mongod.** A standalone mongod
  acknowledges a write before its journal is flushed, so `kill -9` on Mongo
  can lose an enqueued job, and the fix is write-concern tuning: the issue
  puts that out of scope. The probe stops Mongo cleanly.
- **Throughput targets.** Drain times are reported, not asserted, beyond
  the test's own wait limit.
- **A root-manifest target, a new dependency, or a `bin/` script** for the
  probe.
- **`docs/demos/m3/README.md`.** #314 writes the milestone demo page.
- **Rewriting the existing five-tick scheduler test** into the ten-tick one.
  Add the new case and leave the old one.

## Risks

- **A hang in the gate.** The soak step starts and stops eight apps. If a
  driver call hangs at shutdown (#329), `bin/check` hangs and `.timeLimit`
  does not help. The planner's three soak runs and one mutant run did not
  hang. If the 10-run loop in step 1 hangs once, do not paper over it:
  comment on #329 and ask before merging a gate step that can hang.
- **The soak does not really exercise concurrency 4.** `perform` takes
  about a millisecond and each worker issues one claim at a time, so a
  worker seldom has two jobs in `perform`. The issue asks for claim
  correctness under eight claimers, which the test does stress (2,000
  claims from eight loops). Do not add a sleep to the job to force overlap
  without saying so in the PR; it would lengthen the gate.
- **Probe duration and flakiness.** About 30 minutes with a cold image
  build, 15 of them fixed waits (ten ticks, two leases). A late `FAIL`
  means a full re-run. Develop each scenario with `PROBE_REUSE_IMAGE=1` and
  a `PROBE_ONLY=P4`-style knob, then do the one recorded run with every
  scenario.
- **Docker Desktop is not Linux Docker.** The host-side predictions went
  through Docker Desktop's port proxy, which accepts a TCP connection
  before mongod listens (a fresh connect hung 30 s after `docker start`).
  Inside the compose network there is no proxy, so P6's recovery may be
  faster and P7 and P8 may differ. Trust the transcript.
- **`docker network disconnect` semantics (P8)** may change the worker's
  address on reconnect. If the result cannot be read cleanly, keep the
  transcript and say so in the README. P6 and P7 alone meet the acceptance
  criteria; P8 answers the "enqueued during the outage" reading literally.
- **Shared machine.** Other sessions run containers (`cumulus-probe-304-*`
  was up during planning) and `cumulus-test-mongo` holds 27017. The probe
  publishes no port and removes only its own project.
- **PID 1 signal handling.** The app is PID 1 in its container. Vapor
  installs SIGTERM and SIGINT handlers, so `docker stop` works (P5a is the
  check). If P5a takes 10 s and exits 137 on a healthy stack, fix the
  Dockerfile (`init: true` in compose) before reading anything into P7.
- **Log volume in an outage.** Each failed claim logs one `.error` and
  MongoKitten adds two warnings, about three lines per second per process.
  ADR 0040 §7 asks for a line per failed claim, so this is by design; note
  the figure in the README.
- **Gap candidates** (file only if the run confirms; none is to be fixed
  here):
  1. A worker silent for the driver's 30 s timeout after a drop, with
     nothing logged (P6, P8). Likely a comment on #329, not a new issue.
  2. `docker stop` while Mongo does not answer ends in SIGKILL and uses up
     an attempt of every running job (P7). Comment on #329.
  3. `shutdownAsync` awaits the scheduler before the worker, so a pass
     hung on the driver delays the workers' grace and release. Read from
     `QueueBootHandler.swift`, not observed. New issue if P7 shows it
     (pause Mongo just before a minute boundary to try).
  4. A worker that never resumes after a partition (P8). #329 if it is the
     same hang, else new.
  5. Any duplicate outside P6's bound, or any lost job, anywhere. New
     issue, and stop to tell the owner: that is the risk this issue exists
     to find.
- **`explain` reply shape** differs by server version (`queryPlan` wrapper,
  integer widths). The walker in step 2 handles both; the negative control
  catches a walker that sees nothing.

## Complexity Assessment

high — little framework code changes, but the work is a 2,000-job
eight-worker test, a raw `explain` test, a consumer package with its own
image, an eight-scenario fault-injection script whose one recorded run takes
about half an hour, and judgment about which results are faults; it also
sits on a known driver hang (#329) that can stall the gate.

## Review amendment (PR #340, 2026-12-09)

The owner asked for the review's should-fix items to be made on the same PR:

1. Demo README finding 1: the generated compose already pins `stop_grace_period: 15s` (#304); the wording is #335; #339 closed as its duplicate.
2. `QueueWorker.stop()` doc: the bound is 30 to about 40 s (a cancelled claim took up to 41 s in review); compare with the probe's `-t 10` and the generated 15 s, not "Docker's 10 s".
3. Label #329 and #335 `kind:gap` (AC 8).
4. PR body: the during-outage evidence is P8, not P6 (done in the body).
5. `JobStore.claim` doc names `claimUsesTheSparseIndexAmongFailedJobs`, whose `explainClaim` is a hand copy; both comments say to change them together.
Nits: one soak budget (about 15 s) in `bin/check`, the test and the PR; the probe's run time is about 20 minutes.
