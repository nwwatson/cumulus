# Issue #293: Queue: worker loop — polling, concurrency, graceful shutdown, recovery of claims held by a dead worker

Planned against `master` at `8547c1b` (2026-12-09), which has #292's job
store (PR #319). The issue has no comments. Design: ADR 0040
(`docs/adr/0040-queue.md`), §2, §4 and §7. Where the issue and the ADR
differ, the ADR wins.

## Understanding

#292 left a package-scoped `JobStore` (insert, atomic claim, succeed, retry,
fail) and `JobRunner` (`runNext(at:)`, `run(_:claimedAt:)`). Nothing calls
them outside tests. This issue adds the loop that does:

- `App serve` (and bare `App`, whose default command is `serve`) starts one
  worker in the process. No other command does, and no test-booted app does.
- The worker claims jobs one at a time, runs at most `concurrency` at once,
  and waits `pollInterval` after a claim that found nothing or failed.
- While a job runs, its lease is renewed every 20 s.
- On shutdown the worker stops claiming, waits 8 s for running jobs, then
  cancels them and releases their claims without counting the attempt.
- Two public settings arrive on `JobQueue`: `concurrency` and `pollInterval`
  (ADR 0040's `JobQueue` listing). Nothing else is public.

Recovery of a dead worker's claim needs no new code: the lease expires and
the ordinary claim query takes the job (ADR 0040 §4). This issue pins it
with a test.

### Decisions this plan makes

ADR 0040 §7 leaves "how the queue tells `serve` from other commands" to this
issue. The others are gaps the ADR and issue do not settle. Each is internal
(no public API) and is listed again under "Open questions" in Risks.

1. **`serve` is told apart by wrapping the `serve` command, not by reading
   arguments.** `app.cumulus.queue.jobs`' setter replaces
   `app.asyncCommands.commands["serve"]` with a wrapper that runs Vapor's
   command and then starts the worker. Reasons: the worker starts only after
   the server has bound (a failed bind starts nothing); bare `App` works
   because the wrapper is also installed as the default command; a test app
   never runs the command, so nothing can start. Reading
   `environment.arguments` in `didBoot` (what `AssetBootHandler` does) was
   rejected: boot runs before the bind, "no subcommand" also means serve, and
   under `swift test` the arguments are the test runner's.
2. **A worker exists only when `jobs` was set.** An app with no jobs gets no
   wrapper and no worker, as it gets no boot check today. #294 calls the same
   once-only install from `recurring`'s setter.
3. **One claimer, not one poller per slot.** The acceptance criterion "an
   idle worker issues no more than one claim per `pollInterval`" rules out N
   independent polling loops.
4. **At the end of the grace period the worker releases the claims itself,
   then waits for the jobs.** A job that ignores cancellation cannot be
   stopped; releasing first means its document is `ready` even if the
   process is then killed. The job's own outcome write is skipped.
5. **A claim that returns after shutdown began is released at once**, not
   run, with the attempt uncounted.
6. **A heartbeat that matches nothing warns once and stops renewing.** The
   job runs on; its outcome write will match nothing, which #292 already
   logs.
7. **"MongoDB unreachable" means it went away after boot.** An app that
   cannot connect in `configure` still fails to boot (ADR 0018, unchanged).
8. **Time.** The lease (60 s) and every stored instant come from an injected
   clock; the heartbeat cadence, the grace period and the poll interval are
   real `Task.sleep` durations that tests shorten. A package-scoped queue
   clock is added so `job.queue.enqueue` inside a worker test stamps the same
   clock the worker claims with.

### Facts verified by probe on 2026-12-09

Probed in a `git archive` copy of this checkout with a temporary test file
in `CumulusQueueTests` (Swift 6.4.2 macOS, Vapor and MongoKitten as
resolved, local mongod). Not probed on Linux; step 11 is that proof.

- A struct conforming to `AnyAsyncCommand` that forwards to
  `app.asyncCommands.commands["serve"]` and then calls a hook compiles under
  Swift 6 with warnings as errors. `app.asyncCommands.defaultCommand is
  ServeCommand` is `true` on an app from `Application.make`. Both
  initialisers of `Application` register `serve` in `asyncCommands`.
- With the wrapper installed by `app.asyncCommands.use(wrapper, as: "serve",
  isDefault: true)`: `Environment(name: "testing", arguments: ["App",
  "serve"])` and `["App"]` both run the hook after `app.startup()`;
  `["App", "routes"]` does not. `["App", "--port", "0"]` throws
  `Unknown command`, so tests set the port on
  `app.http.server.configuration`, not by argument.
- `app.startup()` returns once the server is bound (under 1 ms);
  `app.http.server.shared.localAddress?.port` is the bound port and
  `app.client.get` reaches it.
- `asyncShutdown()` runs lifecycle handlers' `shutdownAsync` before it shuts
  storage down. Inside `shutdownAsync` the database still answers `ping()`
  and the HTTP server still answers requests.
- An app whose `startup()` threw, or that is dropped without
  `asyncShutdown()`, crashes the test process with `ServeCommand did not
  shutdown before deinit`. Every test path must shut the app down.
- After `ServeCommand` ran once, the process's SIGINT and SIGTERM
  dispositions are `SIG_IGN` on macOS and stay so after shutdown: a test
  process that ran `serve` no longer dies on Ctrl-C unless the test restores
  `SIG_DFL`.
- After `await db.close()` (package), `JobStore.claim(at:)` throws within
  0.1 ms every time ("No hosts could be connected with…"). `ping()` throws
  too (`DatabaseTests.pingThrowsAfterClose`). That is the test's stand-in
  for an unreachable server.
- `TaskGroup.cancelAll()` then awaiting the group returns only when a child
  that ignores cancellation returns. `try? await Task.sleep` in a cancelled
  task returns at once, so a test job that must ignore cancellation waits
  through `await Task.detached { try? await Task.sleep(…) }.value`.

## Milestone

M3 (PRD §5: "a scheduled newsletter reaches a real inbox"). The Prose need:
prose-rails runs its jobs inside the web process in production
(`SOLID_QUEUE_IN_PUMA: true` in `config/deploy.yml`) with three threads
(`config/queue.yml`). `SendNewsletterJob`, `SendPostNotificationsJob` and
the mailers' `deliver_later` are enqueued by #292's API and need something
to run them. The scheduler (#294) and `cumulus dev` (#304) build on this
worker.

This is an `area:queue` feature, not a port issue; no Prose file's behaviour
is being reproduced beyond the two settings above, which ADR 0040 already
read.

## ADR Coverage

**ADR 0040 covers every app-developer-facing API this issue adds. No
missing coverage.**

| Public addition | Where ADR 0040 decides it |
|---|---|
| `JobQueue.concurrency: Int { get nonmutating set }`, default 3 | "The surface" (`JobQueue` listing); §7 "Concurrency" |
| `JobQueue.pollInterval: Duration { get nonmutating set }`, default 1 s | "The surface"; §7 "Polling" |
| `App serve` runs the workers; no worker command | §7 |
| `JobContext` reaching a running job | §2 (type added by #292; unchanged here) |

Everything else is `package` or internal: the worker, the serve wrapper, the
timings, the queue clock, `JobStore.heartbeat`/`release`, the `.released`
outcome. No new public type, error case or protocol. No driver type enters a
public signature (`Int` and `Duration` only), so `DriverBoundaryTests` needs
no change.

Two behaviours are not API but are new rules an app developer meets; they
go in doc comments, not an ADR:

- Setting `concurrency` below 1 or `pollInterval` to zero or less traps
  (a programmer error in configuration, ADR 0021's rule for declarations).
  ADR 0040 does not say; flagged as an open question.
- `perform` is cancelled 8 s into a shutdown; a job should let
  `CancellationError` propagate.

If the owner wants either written into ADR 0040, that is a new `extends`
record (accepted ADRs are not edited). It does not block this issue.

## Files to Touch

- `Sources/CumulusQueue/JobQueue.swift` — add public `concurrency` and
  `pollInterval` (storage-backed, documented with Rails analogues); add
  package `clock`, `timings` and `worker` accessors; move the once-only
  install into one package function that also installs the serve wrapper;
  public `enqueue(_:)` uses the queue clock when one is set.
- `Sources/CumulusQueue/JobStore.swift` — add `heartbeat(id:claim:availableAt:)`
  and `release(id:claim:availableAt:)`, both filtered on `{ _id, claim }`
  and returning whether they matched (ADR 0040 §4's table).
- `Sources/CumulusQueue/JobRunner.swift` — `run(_:claimedAt:)` gains an
  optional supervision parameter: a heartbeat around `perform`, and a check
  after `perform` that skips the outcome write when the worker released the
  claim; `JobOutcome` gains `.released`.
- `Sources/CumulusQueue/QueueWorker.swift` (new) — the worker: the claim
  loop, the concurrency limit, the drain, the release at the end of the
  grace period; `WorkerTimings`.
- `Sources/CumulusQueue/ServeCommandWithWorkers.swift` (new) — the
  `AnyAsyncCommand` wrapper around Vapor's `serve`.
- `Sources/CumulusQueue/QueueBootHandler.swift` — add `shutdownAsync` (drain
  the worker) and sync `shutdown` (cancel it); update the doc comment.
- `Sources/CumulusQueue/Job.swift` — doc comment only: where jobs run, and
  that `perform` is cancelled at shutdown.
- `Tests/CumulusQueueTests/QueueWorkerTests.swift` (new) — the suite
  "Queue worker".
- `Tests/CumulusQueueTests/QueueTestSupport.swift` — serving-app helper,
  test clock, `eventually`, gated and enqueuing test jobs, a log recorder
  that keeps metadata.
- `Tests/CumulusQueueTests/QueueIntegrationTests.swift` — two store cases
  (`heartbeat`, `release`).
- `Tests/CumulusQueueTests/QueueRegistryTests.swift` — defaults and the two
  configuration traps (no Mongo needed).
- `.claude/skills/cumulus-conventions/SKILL.md` — extend the "Jobs" bullet:
  the two settings, workers run inside `serve`, let cancellation through.
- `docs/issues/m3/README.md` — tick `#293`.
- `.claude/agent-memory/issue-planner/` — the planner updated its memory
  while writing this plan; the files are in the working tree. Stage them by
  explicit path with the PR (the directory is versioned on purpose).

`Package.swift` does not change: CumulusQueue already depends on Vapor
(which re-exports ConsoleKit) and MongoKitten; `CumulusQueueTests` already
has VaporTesting and CumulusTesting.

## Order of Operations

Each step builds and its tests pass before the next.

1. **Store writes.** In `JobStore` add, as ADR 0040 §4's table writes them:
   - `heartbeat(id:claim:availableAt:) -> Bool`: `$set { availableAt }`.
   - `release(id:claim:availableAt:) -> Bool`: `$set { state: "ready",
     availableAt }`, `$unset { claim }`, `$inc { attempts: -1 }`.
   Both filter on `{ _id, claim }` and return `reply.updatableCount == 1`,
   like `retry` and `fail`. Callers pass instants already snapped to a BSON
   millisecond. Add the two store tests (Test Strategy, "Store").

2. **Settings.** In `JobQueue`:
   - `public var concurrency: Int`, default 3. Setter traps below 1:
     `precondition(newValue >= 1, "app.cumulus.queue.concurrency must be at
     least 1, got \(newValue)")`.
   - `public var pollInterval: Duration`, default `.seconds(1)`. Setter
     traps at or below `.zero`, naming the value.
   - `package var timings: WorkerTimings` — `heartbeatInterval` (default
     `.seconds(20)`) and `shutdownGrace` (default `.seconds(8)`), both
     `Duration`. Package-scoped: tests shorten them; apps cannot.
   - `package var clock: (@Sendable () -> Date)?`, default `nil`. When set,
     public `enqueue(_:)` calls the package overload with
     `db.withClock(clock)`, and the worker claims with it. When `nil`,
     both use the database's own clock (the wall clock), as today.
   All are storage-backed with private `StorageKey`s, like `jobs`. None of
   these setters installs anything; only `jobs` does. The worker reads them
   when it starts, so their order in `configure` does not matter. Doc
   comments on the two public ones: the `configure.swift` line, the default,
   the Rails analogue (`config/queue.yml`'s `threads` and
   `polling_interval`), and "read once, when `serve` starts".
   Add the defaults test and the two exit tests.

3. **Runner supervision.** Add to `JobRunner.run` an optional parameter
   (default `nil`, so `runNext(at:)`, #292's tests and #318 are unaffected)
   carrying three things: the heartbeat interval, a clock, and a
   `@Sendable () -> Bool` the runner calls once after `perform` has returned
   or thrown. Behaviour when it is present:
   - `perform` runs with a sibling heartbeat task (a task group whose body
     is `perform`). The heartbeat sleeps the interval, then calls
     `store.heartbeat(…, availableAt: clock() + JobStore.lease)` snapped to
     a millisecond, and repeats. If the write matches nothing and the task
     is not cancelled, it logs one `.warning` through the job's logger —
     message names the job's stored name and id, e.g. `job SendNewsletterJob
     <hex id> lost its lease: its heartbeat matched nothing, so another
     worker may run it too; letting it finish` — and stops renewing. If the
     write throws, it logs a `.warning` and keeps trying.
   - The heartbeat is cancelled and awaited before anything else happens
     after `perform`. This ordering is required: a heartbeat racing the
     success `deleteOne` would log a false lost-lease warning.
   - Then the runner calls the closure. `false` means the worker released
     this claim at shutdown: write nothing, log nothing at `.error`, return
     `.released`. `true`: record the outcome exactly as today.
   Add `case released` to `JobOutcome` with a doc comment. Keep the type
   small and package-scoped; the exact spelling (a struct, three parameters)
   is the implementer's choice.

4. **Worker.** New `QueueWorker` (package, `Sendable`; a final class with a
   `Mutex` for its shared state, or a struct over one — not an actor, the
   loop state itself is task-local). It owns one long-lived `Task` and a
   stop signal (an `AsyncStream<Void>` continuation is enough).

   The supervisor task is one `withTaskGroup` whose children return events,
   and a loop over those events that holds all loop state in local
   variables. This shape is what makes "stop claiming without cancelling the
   jobs" possible: cancelling the supervisor would cancel every job with it.

   | Child | Returns |
   |---|---|
   | a claim: `store.claim(at: clock())` | the record, `nil`, or the error |
   | a job: `runner.run(record, claimedAt:, supervision:)` | finished |
   | a poll timer: `Task.sleep(for: pollInterval)` | fired |
   | the stop waiter: awaits the stop signal | stop requested |
   | the grace timer: `Task.sleep(for: shutdownGrace)` | grace expired |

   Rules, each a line of the acceptance criteria:
   - **Claim** when not stopping, no claim or poll timer is pending, and
     fewer than `concurrency` jobs are running. So at most one claim is in
     flight, and at most `concurrency` jobs are in `perform`.
   - **Claim returned a job:** register `(id, claim)` in the running set,
     start its job child, and claim again at once if a slot is free (a
     backlog drains without waiting).
   - **Claim returned nothing:** start the poll timer. The next claim
     happens when it fires.
   - **Claim threw:** log at `.error` — `job claim failed: <error>; trying
     again in <pollInterval>` — and start the poll timer. The worker never
     exits because of a claim error. One exception:
     `JobStore.ClaimError.undecodableRecord` means a job was consumed and
     parked, not that the claim failed; log it as `JobRunner.runNext` does
     today and claim again at once, without the poll timer.
   - **Job finished:** free the slot; apply the claim rule.
   - **Stop requested:** claim no more. If nothing is running and no claim
     is in flight, finish. Otherwise start the grace timer.
   - **A claim returns a job after stop was requested:** release it at once
     with `store.release(…, availableAt: clock())`; do not run it.
   - **Grace expired:** take every `(id, claim)` still in the running set
     and mark them released (so each runner's post-`perform` check returns
     `false`), cancel the group's children, write `store.release` for each
     taken pair with `availableAt: clock()`, log one `.warning` per job
     naming it, then keep awaiting until every job child has returned.
     Order matters: mark, cancel, write, wait.
   - **A job whose `perform` has returned is not released.** The runner's
     post-`perform` check removes the job from the running set, so a job
     that finished just before the grace expired records its real outcome.
   - A store error while writing an outcome, a release or a heartbeat is
     logged at `.error` with the job's id and never stops the loop. The
     document then stays `running` until its lease expires — the same
     recovery as a dead worker.
   - The claim instant is `clock()` snapped to a BSON millisecond, and is
     the job's `JobContext.now`.

   The running set is a `Mutex<[ObjectID: ObjectID]>` (id to claim) shared
   between the supervisor and the job children. The worker also counts the
   claims it has issued (`claimsIssued`, package, read by tests).

   `start(application:)` reads `concurrency`, `pollInterval`, `timings` and
   `clock` once, builds `JobRunner(application:db:)` on
   `app.cumulus.database.current` (with the queue clock applied when set),
   and logs one `.info` line: `queue: running jobs in this process,
   concurrency <n>, polling every <interval>`. With no database connected
   it logs a `.warning` and starts nothing (`assets build` never reaches
   here; this is only a mis-ordered `configure`).
   `stop() async` signals and awaits the task; a second call returns at
   once. Leave one comment where the worker starts naming #294: the
   scheduler starts and stops beside it. Do not add a scheduler protocol or
   hook list.

5. **Serve wrapper and install.** New `ServeCommandWithWorkers:
   AnyAsyncCommand` holding the command it replaces. `run(using:)` runs the
   inner command, then starts the worker and stores it in application
   storage. `help`, `outputAutoComplete`, `outputHelp` and
   `renderCompletionFunctions` forward to the inner command, so `App serve
   --help` and `--port` are unchanged.

   In `JobQueue`, replace the body of `jobs`' once-only block with a call to
   one package function (so #294's `recurring` setter can call it too). It
   does what the block does today — `lifecycle.use(QueueBootHandler())` —
   and also: read `application.asyncCommands.commands["serve"]`; wrap it;
   `application.asyncCommands.use(wrapper, as: "serve", isDefault:
   application.asyncCommands.defaultCommand is ServeCommand)`.
   `registerFrameworkModel(JobRecord.self)` stays where it is.

6. **Shutdown.** `QueueBootHandler` gains:
   - `shutdownAsync(_:)`: `await application.cumulus.queue.worker?.stop()`.
     Lifecycle handlers run before storage shuts down, so the database is
     still open for the release writes (probed).
   - `shutdown(_:)` (the sync path, used only by apps on Vapor's deprecated
     sync API): cancel the worker's task without waiting. Claims are then
     recovered by lease expiry. Say so in the comment.
   Both must be implemented: the protocol's default `shutdownAsync` forwards
   to the sync one.

7. **Tests for the worker** (Test Strategy). Write the support first, then
   `workerRunsEnqueuedJob` and `nonServeCommandsStartNoWorker`, then the
   rest.

8. **Docs.** `Job`'s doc comment: jobs run inside `App serve`; at shutdown
   running jobs get 8 s, then `perform` is cancelled and the job is put back
   without using an attempt, so let `CancellationError` propagate.
   `QueueBootHandler`'s comment: it now also stops the worker. SKILL.md's
   "Jobs" bullet: `app.cumulus.queue.concurrency` (default 3) and
   `pollInterval` (default 1 s), "workers run inside `App serve`; there is
   no worker command", and the cancellation rule.

9. **Mutant checks.** For each row of the table in Test Strategy, make the
   change, run `swift test --filter CumulusQueueTests`, confirm the named
   test fails, and restore. Record the table's result in the PR body.

10. **Repeat for flakiness.** Run `swift test --filter "Queue worker"` at
    least ten times in a loop, and once while `swift build` of another
    package is loading the machine. Any failure is a defect in the test's
    waiting, not noise: fix the wait, do not raise a sleep.

11. **Linux.** Build and run `CumulusQueueTests` in a `swift:6.2-noble`
    container on its native filesystem (pipe `git archive "$(git
    write-tree)"` in; a MongoDB container on the same network, with
    `CUMULUS_TEST_MONGO_URL` set). The signal-disposition restore in the
    test support is Darwin-only (`#if canImport(Darwin)`).

12. **Gate and ledger.** `bin/check`; tick `#293` in
    `docs/issues/m3/README.md`; stage the agent-memory files by path. The
    CLI generator does not change, so the generator build is not required.

## Test Strategy

Swift Testing. Real MongoDB; the driver is never mocked. Every Mongo case
runs in its own scratch database (`scratchDatabaseURL()` in
`QueueTestSupport.swift`): the claim takes the oldest job in the whole
collection, so cases cannot share one. Suites carry
`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
TestDatabase.isReachable() }`.

### Support (`QueueTestSupport.swift`)

- **A serving app.** A helper that makes
  `Application.make(Environment(name: "testing", arguments: ["App",
  "serve"]), logger:)` with a recording log handler, sets
  `app.http.server.configuration.hostname = "127.0.0.1"` and `.port = 0`,
  sets `app.console` to the existing `CapturingConsole`, connects to a
  scratch URL, sets `jobs` and the settings the case names, and hands the
  app to the body **not yet started**; the body calls `try await
  app.startup()`. A variant makes two apps on one URL — "two
  `Application`s in one test process stand in for two containers".
  Cleanup, on the failure path too: `asyncShutdown()` every app exactly
  once (an app that is not shut down crashes the process — probed), then
  drop the database through a separate `TestDatabase.connect(to:)`
  connection and close it, then on Darwin restore `signal(SIGINT, SIG_DFL)`
  and `signal(SIGTERM, SIG_DFL)` (probed: `serve` leaves both ignored).
- **`TestClock`**: a `Mutex<Date>` starting at `t0`, with `set`. Assigned to
  `app.cumulus.queue.clock`.
- **`eventually(within: .seconds(10)) { condition }`**: polls every 10 ms
  and records an issue on timeout. Every wait in the suite is one of these.
  A case that asserts "nothing happened" first waits until the worker's
  `claimsIssued` has grown by at least 2 since the state it set up, then
  asserts; it never asserts after a bare sleep.
- **`GatedJob(token:, stubborn:)`**: records that it started, raises a
  per-token in-flight counter (keeping the maximum), then waits until the
  test opens the token's gate, checking every 5 ms. Cooperative form waits
  with `try await Task.sleep` (throws on cancellation). Stubborn form waits
  with `await Task.detached { try? await Task.sleep(…) }.value`, which
  cancellation does not interrupt.
- **`EnqueuingJob(token:, childToken:)`**: records its run (the existing
  `record` helper: attempt, `now`, a `JobRecord.count` through `job.db`),
  then `try await job.queue.enqueue(RecordingJob(token: childToken))`.
- **A log recorder that keeps level, message and metadata** (the handler's
  own metadata merged with the event's): `JobRunner` puts `job.id`,
  `job.name` and `job.attempt` in metadata, not in the message.

Short real durations used by the cases: `pollInterval` 20 ms,
`heartbeatInterval` 50 ms, `shutdownGrace` 200 ms unless a case says
otherwise. Instants are whole seconds from `t0`.

### Suite "Queue worker" (`QueueWorkerTests.swift`), Mongo-gated

| Test | What it pins |
|---|---|
| `workerRunsEnqueuedJob` | After `startup()`, `app.cumulus.queue.enqueue(RecordingJob)` runs without the test calling the runner: the journal has one run and `cumulus_jobs` is empty. A `GET` to a test route on the bound port answers 200 while the worker runs. |
| `defaultCommandStartsWorker` | The same with `arguments: ["App"]`. |
| `nonServeCommandsStartNoWorker` | Parameterised over `["App", "db", "prepare"]`, `["App", "db", "seed"]`, `["App", "routes"]`, `["App", "assets", "build"]`: one job is enqueued, the app runs `startup()` with those arguments, then `app.cumulus.queue.worker == nil` and the job is still `ready` with `attempts == 0`. `assets build` needs `app.assets.configure()` and `app.directory` pointed at a temp root holding one stylesheet (as `AssetsTests.buildThenUpToDate` does); it connects with `connect(to:)`, which the assets skip does not affect. `db seed` with no `seeds` exits 0. Only success paths: the `db` commands call `exit` on failure. A second case covers test-booted apps: `withQueue` plus `app.testing()` and `app.testing(method: .running(port: 0))` with one request each — no worker, job still `ready`. |
| `workerHonoursConcurrency` | `concurrency = 2`, six `GatedJob`s sharing one token's in-flight counter. Wait until two are in flight: exactly two documents are `running`, four are `ready`, and `claimsIssued == 2` (a full worker does not claim). Open the gates one at a time, waiting for each next job to start. At the end: six runs, and the in-flight maximum over the whole case is exactly 2 — not 3 (the limit) and not 1 (jobs do run in parallel). |
| `idleWorkerClaimsOncePerPollInterval` | `pollInterval = .milliseconds(200)`, `concurrency = 3`, empty queue. Measure elapsed time with `ContinuousClock` from before `startup()` to the read of `claimsIssued`, after about 1.1 s. Assert `claimsIssued <= Int(elapsed / 200 ms) + 1` (strict: `Task.sleep` never returns early) and `claimsIssued >= 2`. |
| `longJobIsNotStolen` | Two apps, one database, one `TestClock`. App A serves and claims a `GatedJob` at `t0` (stored `availableAt` = `t0 + 60`). Set the clock to `t0 + 59`; wait until the stored `availableAt` is `t0 + 119` (a heartbeat landed). Start app B. Set the clock to `t0 + 100` — past the original lease. Wait until B's `claimsIssued` has grown by 2; the journal still shows one start. Open the gate: one run, document deleted. |
| `staleClaimIsRecovered` | The test claims a `RecordingJob` itself with `JobStore.claim(at: t0)` and abandons it (a dead worker). An app serves with the clock at `t0 + 59`; after two more claims the journal is empty. Set the clock to `t0 + 60`: the job runs once with `attempt == 2` and `now == t0 + 60`, and is deleted. |
| `lostLeaseIsWarnedAndJobFinishes` | A `GatedJob` is running. The test overwrites the document's `claim` with a fresh `ObjectID` through `db.mongo` (another worker took it). Wait for one `.warning` whose message contains the job's stored name and hex id. After several more heartbeat intervals there is still exactly one such warning. Open the gate: the job runs to its end, and the document is still there, held by the other claim. |
| `shutdownLeavesNoOrphanedClaim` | `concurrency = 2`, `shutdownGrace = 200 ms`, clock at `t0`. Three jobs: a cooperative `GatedJob`, a stubborn one, and a third that stays unclaimed. Wait until two are in flight, set the clock to `t0 + 5`, start `asyncShutdown()` in a child task. Through a separate connection, wait until no document is `running`; then all three are `ready`, `attempts == 0`, no `claim`, and the two released ones have `availableAt == t0 + 5`. This holds while the stubborn job is still inside `perform`. Open its gate; shutdown returns. Re-read: still three `ready` documents, none deleted, none failed. |
| `shutdownLetsRunningJobFinish` | `shutdownGrace = 5 s`. One `GatedJob` in flight; start `asyncShutdown()`, then open the gate. Shutdown returns well inside the grace; the document is deleted (a real outcome, not a release). |
| `jobCanEnqueue` | Clock at `t0`. An `EnqueuingJob` runs: its recorded run is `Run(attempt: 1, now: t0, jobsCounted: 1)`; the child `RecordingJob` it enqueued through `job.queue` then runs with `now == t0`; the collection ends empty. |
| `throwingJobIsLoggedAndWorkerCarriesOn` | A `FailingJob` then a `RecordingJob`. One `.error` log whose metadata has `job.id` (the stored id), `job.name == "FailingJob"` and `job.attempt == "1"`; the `RecordingJob` runs; the failing job is `ready` with `lastError`. |
| `unreachableDatabaseIsLoggedAndPollingContinues` | The app has a test `GET /up` route with the generated `HealthController`'s body (`req.db.ping()`, else 503 `unavailable`) and a plain route. After `startup()`: `/up` is 200. `await db.close()`. Then: `.error` logs matching `job claim failed` keep arriving (wait for three), `claimsIssued` keeps growing, the plain route answers 200 and `/up` answers 503 over the real port. Shutdown still returns. |

### Store (`QueueIntegrationTests.swift`)

- `heartbeatRenewsOnlyItsOwnClaim` — after a claim at `t0`, `heartbeat`
  with the claim sets `availableAt` and returns `true`; with another
  `ObjectID` it returns `false` and changes nothing.
- `releaseReturnsJobUncounted` — after a claim at `t0`, `release(…,
  availableAt: t0 + 5)` leaves `state: ready`, `availableAt: t0 + 5`, no
  `claim` key, `attempts: 0`; with a stale claim it returns `false` and
  changes nothing; a claim at `t0 + 5` then takes the job with
  `attempts == 1`.

### No Mongo (`QueueRegistryTests.swift`)

- `workerSettingsDefault` — `concurrency == 3`, `pollInterval ==
  .seconds(1)`, `timings.heartbeatInterval == .seconds(20)`,
  `timings.shutdownGrace == .seconds(8)`, `JobStore.lease == 60`; a set
  value reads back.
- `concurrencyBelowOneTraps`, `nonPositivePollIntervalTraps` — exit tests
  in the form `RequestLocalTests` uses (`#expect(processExitsWith:
  .failure, observing: [\.standardErrorContent])`), with the stderr
  assertion under `#if DEBUG` (a precondition's message prints in debug
  builds only).

### Mutants (step 9)

| Change | Must fail |
|---|---|
| Start the worker from `didBoot` instead of the wrapper | `nonServeCommandsStartNoWorker` |
| Install the wrapper with `isDefault: false` | `defaultCommandStartsWorker` |
| Allow `concurrency + 1` jobs | `workerHonoursConcurrency` |
| Claim again at once after an empty claim | `idleWorkerClaimsOncePerPollInterval` |
| Remove the heartbeat | `longJobIsNotStolen` |
| Heartbeat without `claim` in its filter | `heartbeatRenewsOnlyItsOwnClaim`, `lostLeaseIsWarnedAndJobFinishes` |
| Drop `$inc { attempts: -1 }` from release | `releaseReturnsJobUncounted`, `shutdownLeavesNoOrphanedClaim` |
| Skip the release writes at grace expiry | `shutdownLeavesNoOrphanedClaim` |
| Release only after the jobs have returned | `shutdownLeavesNoOrphanedClaim` (the stubborn job) |
| Cancel jobs as soon as stop is requested | `shutdownLetsRunningJobFinish` |
| Exit the loop on a claim error | `unreachableDatabaseIsLoggedAndPollingContinues` |
| Public `enqueue` ignores the queue clock | `jobCanEnqueue` (after 2027-01-15, when the wall clock passes `t0`; before that the child is claimable either way — say so in the PR) |

### Existing tests

None should change. `JobRunner.run`'s new parameter defaults to `nil`;
`runNext(at:)` keeps its signature; `QueueRegistryTests` boot cases still
install only what `jobs` installs, plus a wrapped `serve` they never run. If
an existing case fails, the change has altered #292's behaviour — fix the
change, not the test. One thing to check, not assume: any test that asserts
`app.asyncCommands.commands["serve"] is ServeCommand` (none found by grep on
2026-12-09).

No template compiler, generator or golden file is involved.

## Non-Goals

- **No worker command, `--workers` flag or compose service** (ADR 0040 §7).
- **No change to `cumulus dev`, the app template or the fixture app**
  (#304). The fixture app sets no `jobs`.
- **No scheduler, `Recurring`, `cumulus_recurring` or `runRecurring`**
  (#294). Leave only the shared once-only install function and one comment
  at the worker's start. Do not add a "queue services" protocol or a list
  of start/stop hooks for #294 to register in.
- **No `enqueued(_:)` or `performEnqueued(at:)`, and no `CumulusTesting →
  CumulusQueue` dependency** (#318). Do not change `runNext(at:)`'s
  signature.
- **No many-workers soak, real-process probe, `kill -9` transcript or Mongo
  restart test** (#305). Recovery after the server comes back is #305's;
  this issue pins only that the worker keeps polling and logging.
- **No fix for #292's review finding 3** (`job.queue.enqueue` writes to the
  application's current database). Under `serve` the runner's database is
  the application's, so the finding does not bite here; it stays on #318.
- **No public delayed enqueue** (ADR 0040 §11), no named queues, no
  priorities, no per-job timeout, no jitter.
- **No public clock or timing settings.** `clock` and `timings` stay
  `package`. Do not make the lease, heartbeat or grace configurable by apps.
- **No virtual-time scheduler** for the sleeps. Shortened real durations
  plus the injected clock for stored instants are enough.
- **No retry or backoff on a failed claim** beyond waiting `pollInterval`
  (ADR 0040 §7: "the same interval"), and no exit when MongoDB is down.
- **No sweeper, no process registry, no `state`-based query.** Recovery is
  the lease and nothing else (ADR 0040 §4).
- **No metrics, dashboard, or `App jobs` command.**
- **Do not edit ADR 0040.** It is accepted; anything it should also say is
  a new `extends` record, decided by the owner.
- **Do not refactor `JobRunner` or `JobStore` beyond the additions named.**
  If routing the worker's claim through a shared helper with `runNext`
  needs more than a small private function, handle
  `ClaimError.undecodableRecord` in the worker directly instead.

## Risks

- **Test timing.** The worker is real concurrency with real sleeps. The
  suite is designed so every assertion follows an observed state change
  (`eventually`, `claimsIssued` growth, a stored instant), never a fixed
  sleep. Step 10's loop is the check. The one real-time bound,
  `idleWorkerClaimsOncePerPollInterval`'s upper limit, is exact because a
  sleep never returns early; its lower limit (`>= 2` in 1.1 s at 200 ms) is
  loose on purpose.
- **A serving app that is not shut down kills the test process** with
  `ServeCommand did not shutdown before deinit` (probed). The support
  helper must shut down on every path, including a throwing `startup()`.
- **`serve` leaves SIGINT and SIGTERM ignored in the test process on
  macOS** (probed). Without the restore in the helper, Ctrl-C stops working
  on a `swift test` run that reached the worker suite.
- **Swift Testing runs cases in parallel**, so several serving apps and
  their signal sources coexist. Each binds port 0 and has its own database;
  nothing else is shared. Do not add `.serialized` to hide a failure.
- **Shutdown budget.** The 8 s grace runs inside the lifecycle handler,
  while the HTTP server is still accepting (probed); the server shuts down
  afterwards, inside Docker's remaining 2 s. A request that arrives during
  the grace can still enqueue; that job waits for the next boot. ADR 0040
  chose 8 s; this plan does not change it.
- **A job that ignores cancellation delays shutdown** until it returns or
  the container is killed. Its claim has already been released, so the job
  runs again on the next boot — possibly while the old run's effects are
  half done. That is the at-least-once guarantee, and `Job`'s doc comment
  must say "let cancellation through".
- **Release and a real outcome can race** at the instant the grace expires.
  Both writes filter on `{ _id, claim }`, so exactly one wins; if the
  release wins over a job that had in fact succeeded, the job runs again.
  The running set narrows the window (a job past `perform` is not released)
  but cannot close it.
- **A claim in flight when the database dies can take up to 10 s to fail**
  (NIO's connect bound on an unroutable host; refused connections fail in
  milliseconds). Because the claim is a child task, a stop request is still
  seen at once, but the supervisor then waits for that claim to return
  before it can finish. Bounded by the driver; no timeout wrapper (a task
  group cannot return before its children).
- **The unreachable test uses a closed pool, not a stopped server.** It
  proves "logs and keeps polling", not reconnection. Reconnection is #305.
- **`TaskGroup` under Swift 6.2 strict concurrency.** The job child
  captures the runner, the record and the running set; all are `Sendable`.
  No `@unchecked Sendable` should be needed. If the implementation seems to
  need one, the state has leaked out of the supervisor's locals.
- **Swift 6.2 on Linux is unprobed for this shape.** `Mutex`, `Duration`
  and task groups are in 6.2; step 11 is the proof. The harmless
  `Internal Error: dataCorrupted … "Corrupted JSON"` line may print
  (ADR 0017).
- **Wrapping `serve` at `jobs`-set time** means an app that replaces
  `serve` *after* setting `jobs` loses the worker silently. No Cumulus app
  does this; noted, not handled.
- **Scratch databases** left by a killed test process are named
  `cumulus_test_queue_*` and are safe to drop.

### Open questions for the owner

None blocks the build; each has a default in this plan.

1. **Traps on `concurrency < 1` and `pollInterval <= 0`.** ADR 0040 is
   silent. Default here: trap, as a malformed `Index` does. Alternative:
   no check.
2. **A job that ignores cancellation at shutdown.** Default here: release
   its claim at 8 s, then wait for it (the container's stop timeout is the
   backstop). Alternative: leave the claim and let the lease recover it,
   which counts the attempt and contradicts "no job is left `running`".
3. **Log levels.** Default here: failed claim `.error` (one line per
   `pollInterval` while MongoDB is down), lost lease `.warning`, release at
   shutdown `.warning`, worker start `.info`.
4. **The package queue clock changes what public `enqueue(_:)` stamps when
   a test sets it.** Apps cannot set it. It is the smallest way to give
   `jobCanEnqueue` an exact `now`; #318 may want the same seam.

## Complexity Assessment

**high** — agreed with the label. The code is about two new files and three
edited ones, and the store and runner already exist, but the issue is a
concurrency contract: a supervisor that must stop claiming without
cancelling its jobs, a heartbeat that must not race the outcome write, a
release that must land before an uncooperative job returns, and eleven
acceptance criteria whose tests run real workers against real time and
MongoDB without flaking.

## Amendment 1 — review findings (PR #320)

Written 2026-12-09 against the branch `issue-293-queue-worker-loop` at
`36eb7e7` (PR #320). The review of PR #320 found nothing blocking and six
non-blocking findings. The owner approved closing findings 2, 3 and 4 in
this PR. All three are missing test pins; no behaviour changes.

Everything above this heading stands, with one exception: the last row of
the "Mutants (step 9)" table ("Public `enqueue` ignores the queue clock …
after 2027-01-15") is superseded by step A1 below, which kills that mutant
today.

### What changes

**No source change is needed.** No file under `Sources/` is touched. Finding
3 needs no new seam: the existing package-scoped `JobQueue.clock`
(`Sources/CumulusQueue/JobQueue.swift:151`) accepts any
`@Sendable () -> Date`, which is enough (see A2).

- `Tests/CumulusQueueTests/QueueWorkerTests.swift` — two assertions added to
  `jobCanEnqueue`; two new cases, `nowIsTheClaimInstantNotALaterReading` and
  `undecodableRecordIsParkedAndWorkerCarriesOn`.
- `Tests/CumulusQueueTests/QueueTestSupport.swift` — one new helper,
  `SteppingClock`, beside `TestClock`.

Line references, checked against `36eb7e7`:

| Review reference | Current code |
|---|---|
| `jobCanEnqueue`, `QueueWorkerTests.swift:386-401` | `@Test` at `:385`, body `:386-401`. Correct. |
| `start(record, claimedAt: …)`, `QueueWorker.swift:194` | `:194`, inside `case .claimed(.success(let record?), let now):` at `:189`. The claim instant is read at `:163` (`let now = clock().snappedToBSONMillisecond`). Correct. |
| Undecodable branch, `QueueWorker.swift:200-211` | `:200-211`. Correct. |
| Public `enqueue` and the queue clock | `JobQueue.swift:185`: `on: clock.map { db.withClock($0) } ?? db`. |

### The three changes, as probed

All three were written into a `git archive HEAD` copy of the branch, built,
and run against local MongoDB on macOS (Swift 6.4): the three cases pass,
`swift test --filter CumulusQueueTests` passes (45 tests in 4 suites),
and `swift test --skip-build --filter QueueWorkerTests` passed 20 times out
of 20. `swift format lint --strict` is clean on the text below. Linux was
not probed.

**A1 — finding 2, `jobCanEnqueue`.** Between the public `enqueue` call and
`startup()`, insert:

```swift
// Public `enqueue` stamps with the queue's clock, not the wall clock.
let parent = try #require(try await storedJob(db))
#expect(parent.enqueuedAt == t0)
#expect(parent.availableAt == t0)
```

`storedJob` is the file's existing private helper. Nothing else in the case
changes.

**A2 — finding 3, new case `nowIsTheClaimInstantNotALaterReading`.** The
review suggested advancing a `TestClock` while a `GatedJob` is held and then
asserting `now`. That does not kill the mutant: `start(record, claimedAt:
clock(), …)` reads the clock once, when the claim's result is handled,
before `perform` begins. Anything the test does to the clock while the job
is held comes after that reading. The two readings that must differ are the
one at `QueueWorker.swift:163` and the one the mutant would make at `:194`,
and a test cannot step in between them.

So the clock must differ on every reading. Add to `QueueTestSupport.swift`,
after `TestClock`:

```swift
/// A clock for `app.cumulus.queue.clock` that moves on one second at every
/// reading, starting at `t0`: no two readings are equal, so a value read at
/// the wrong moment is a different instant.
final class SteppingClock: Sendable {
    private let readings = Mutex(0)

    var now: @Sendable () -> Date {
        {
            self.readings.withLock { count in
                defer { count += 1 }
                return t0.addingTimeInterval(TimeInterval(count))
            }
        }
    }
}
```

The witness for the claim instant is the lease the claim itself wrote:
`JobStore.claim(at: now)` stores `availableAt = now + JobStore.lease`
(`JobStore.swift:68`). The case must stop the heartbeat from overwriting
that value, so it sets a 60-second heartbeat interval. Add under
`// MARK: The job's context`, after `jobCanEnqueue`:

```swift
@Test("perform's now is the instant the claim was made at, though the clock has moved on since")
func nowIsTheClaimInstantNotALaterReading() async throws {
    let clock = SteppingClock()
    try await withServingApps(
        jobs: [GatedJob.self],
        configure: {
            $0.cumulus.queue.clock = clock.now
            // No heartbeat during the case: the stored lease stays the claim's own write.
            $0.cumulus.queue.timings = WorkerTimings(
                heartbeatInterval: .seconds(60), shutdownGrace: .milliseconds(200))
        }
    ) { apps, db in
        let served = apps[0]
        let token = newToken()
        try await served.app.cumulus.queue.enqueue(GatedJob(token: token))
        try await served.app.startup()
        try await eventually("the job started") { gate(token).started == 1 }

        let held = try #require(try await storedJob(db))
        #expect(held.state == .running)
        let claimedAt = try #require(held.availableAt).addingTimeInterval(-JobStore.lease)
        #expect(claimedAt > held.enqueuedAt)

        openGateForAll(token)
        try await eventually("the job ran") { runs(token).count == 1 }
        #expect(runs(token) == [Run(attempt: 1, now: claimedAt, jobsCounted: 1)])
    }
}
```

`withServingApps` calls `configure` after it sets its own timings, so the
override holds. The case asserts no absolute instant, only that `job.now`
equals the stored lease minus 60 s, so it does not depend on how many times
the worker has read the clock.

**A3 — finding 4, new case `undecodableRecordIsParkedAndWorkerCarriesOn`.**
Add under `// MARK: Failures`, before
`throwingJobIsLoggedAndWorkerCarriesOn`:

```swift
@Test(
    "a claimed document that is not a job record is parked and logged, and the worker claims again at once"
)
func undecodableRecordIsParkedAndWorkerCarriesOn() async throws {
    let clock = TestClock()
    clock.set(seconds(10))
    try await withServingApps(
        jobs: [RecordingJob.self],
        configure: {
            $0.cumulus.queue.clock = clock.now
            $0.cumulus.queue.concurrency = 1
            // Longer than every wait below: a worker that slept after the
            // bad document would not reach the next job in time.
            $0.cumulus.queue.pollInterval = .seconds(60)
        }
    ) { apps, db in
        let served = apps[0]
        // No `name`: claimable by the filter, but not a `JobRecord`.
        let badID = ObjectID()
        let bad: Document = [
            "_id": badID, "payload": [:] as Document, "state": "ready", "availableAt": t0,
            "attempts": 0, "enqueuedAt": t0,
        ]
        try await db.mongo[JobRecord.collection].insert(bad)
        let next = newToken()
        try await served.app.cumulus.queue.enqueue(
            RecordingJob(token: next), availableAt: seconds(1), on: db)
        try await served.app.startup()
        let worker = try #require(served.worker)

        // Stop at the first timeout: the waits below would each time out too.
        let ran = try await eventually("the next job ran") { runs(next).count == 1 }
        guard ran else { return }
        try await eventually("the next job was deleted") { try await JobRecord.count(on: db) == 1 }
        // The bad document, the next job, and the claim that found nothing.
        try await eventually("the worker went idle") { worker.claimsIssued == 3 }

        let raw = try #require(try await db.mongo[JobRecord.collection].findOne(["_id": badID]))
        #expect(raw["state"] as? String == "failed")
        #expect(raw["failedAt"] as? Date == seconds(10))
        #expect(raw.keys.contains("availableAt") == false)
        #expect(raw.keys.contains("claim") == false)
        #expect(raw["attempts"] as? Int == 1)
        #expect((raw["lastError"] as? String)?.contains("stored job does not decode") == true)

        let errors = served.logs.entries.filter { $0.level == .error }
        #expect(errors.count == 1)
        #expect(errors.first?.metadata["job.id"] == badID.hexString)
        #expect(errors.first?.message.contains("job failed: stored job does not decode") == true)
        #expect(served.logs.entries(.error, containing: "job claim failed").isEmpty)
        #expect(served.logs.entries(.warning, containing: "superseded").isEmpty)
    }
}
```

The 60-second `pollInterval` is what pins "claims again at once": the bad
document has the older `availableAt`, so it is claimed first, and the
`RecordingJob` runs only if the worker claims again without a poll wait.
With a job finished and the queue empty, the worker's third claim finds
nothing and it sleeps; shutdown cancels that sleep, so the case still ends
in well under a second. `guard try await eventually(…) { … } else` does not
parse (a trailing closure in a `guard` condition), hence the `let ran`.

### Order of Operations

Run each mutant in the working tree, confirm the named failure, and restore
the source with `git checkout -- Sources/CumulusQueue` before the next. Use
`swift test --filter '<case name>'`; the filter matches test function names,
not the suite's display name ("Queue worker" matches nothing — use
`QueueWorkerTests`).

1. **Before any test change**, confirm the starting point: apply mutant M1
   (below) and run `swift test --filter jobCanEnqueue`. It passes. That is
   the surviving mutant. Restore.
2. **A1.** Add the two assertions to `jobCanEnqueue`. Run it: passes. Apply
   M1: it must fail on both new assertions. Restore.
3. **A2.** Add `SteppingClock` and `nowIsTheClaimInstantNotALaterReading`.
   Run it: passes. Apply M2: it must fail on the final `runs(token) == …`
   assertion. Restore.
4. **A3.** Add `undecodableRecordIsParkedAndWorkerCarriesOn`. Run it:
   passes. Apply M3, M4, M5 and M6 in turn; each must fail as the table
   says. Restore after each.
5. `git diff --stat -- Sources` is empty.
6. `swift test --filter CumulusQueueTests` passes: 45 tests in 4 suites (43
   before this amendment).
7. Run `swift test --skip-build --filter QueueWorkerTests` at least ten
   times in a loop. Any failure is a defect in a wait, not noise.
8. Linux: repeat the original plan's step 11 for `CumulusQueueTests` in a
   `swift:6.2-noble` container. The new code uses only `Mutex` and helpers
   the suite already uses there, but it has not been run on Linux. If Docker
   is not reachable in the session, say so in the PR body rather than
   claiming it.
9. `bin/check`. Add the mutant table's results and the three review findings
   closed to the PR body. The `docs/issues/m3/README.md` box for #293 is
   already ticked; no ledger change. The CLI generator does not change.

Mutants, with the exact edit and the result observed in the probe:

| | Edit | Must fail | Observed |
|---|---|---|---|
| M1 | `JobQueue.swift:185`: `on: clock.map { db.withClock($0) } ?? db` → `on: db` | `jobCanEnqueue`: `parent.enqueuedAt == t0` and `parent.availableAt == t0` | Both failed; the rest of the case still passed, as before. |
| M2 | `QueueWorker.swift:194`: `claimedAt: now` → `claimedAt: clock().snappedToBSONMillisecond`, **and** `:189`: `let now` → `_` | `nowIsTheClaimInstantNotALaterReading`: `runs(token) == [Run(attempt: 1, now: claimedAt, …)]` | Failed in 0.05 s. |
| M3 | Delete `QueueWorker.swift:200-211` (the whole `undecodableRecord` case, so the error reaches the generic claim failure at `:212`) | `undecodableRecordIsParkedAndWorkerCarriesOn`: "the next job ran" times out | Failed after 10 s. |
| M4 | Add `startPollTimer(&group)` after `:207` | the same wait times out | Failed after 10 s. |
| M5 | Replace `:207` `logger.error("job failed: \(lastError)")` with `_ = lastError` | `errors.count == 1` and the two `errors.first` assertions | Failed. |
| M6 | `:206`: metadata key `"job.id"` → `"job.ident"` | `errors.first?.metadata["job.id"] == badID.hexString` | Failed. |

M2 needs both edits. With only the first, the build fails under
warnings-as-errors (`immutable value 'now' was never used`), which is a
build failure, not a killed mutant.

### Test Strategy

Swift Testing, in the existing Mongo-gated suite `QueueWorkerTests`
("Queue worker"), against real MongoDB through `withServingApps` — a real
`App serve` on an ephemeral port with its own scratch database. No mocked
driver. Every wait is an `eventually`.

| Case | What it now pins |
|---|---|
| `jobCanEnqueue` (changed) | Additionally: a job stored by public `enqueue(_:)` has `enqueuedAt` and `availableAt` equal to the queue clock's `t0`, not the wall clock. |
| `nowIsTheClaimInstantNotALaterReading` (new) | Under a clock that differs on every reading, `job.now` equals the instant the claim was made at — the stored lease minus `JobStore.lease` — and that instant is later than `enqueuedAt`. |
| `undecodableRecordIsParkedAndWorkerCarriesOn` (new) | Under a live worker, a claimed document that is not a `JobRecord` ends `failed` with `failedAt` at the claim instant, no `availableAt`, no `claim`, `attempts == 1` and a `lastError` naming the decode failure; exactly one `.error` line, carrying `job.id` in metadata and `job failed: stored job does not decode` in its message; no `job claim failed` line and no `superseded` warning; the next job runs without a poll wait; the worker issues exactly three claims. |

No existing assertion changes or is removed, so nothing here can be a
regression in what the suite already pinned. `jobCanEnqueue` gains
assertions only. No golden file, generator or template is involved.

Not pinned, and not reachable deterministically: the `!parked` arm at
`QueueWorker.swift:208-211` (the fail write matched nothing because another
worker took the document between the claim and the park). `runNext`'s copy
of that arm is equally unpinned. Leave it.

### Non-Goals

- **Finding 1** — a hung MongoDB holds `stop()` for the driver's 30-second
  timeout. Out of scope; it goes to #305. Do not add a timeout wrapper and
  do not edit `stop()`'s doc comment here.
- **Finding 5** — recovery after MongoDB returns is neither tested nor
  probed. Out of scope; #305.
- **Finding 6** — a claim in flight when the grace expires can leave an
  orphaned claim until its lease ends. Out of scope; #305. Do not add the
  code comment the review suggests.
- **No source change of any kind**, including comments and doc comments. If
  a new case fails without a mutant applied, the case is wrong or the code
  has a defect: stop and report it; do not adjust `QueueWorker`.
- **Do not merge the worker's undecodable branch with `JobRunner.runNext`'s**
  now that both are pinned. The original plan's Non-Goals already say so.
- **Do not replace `TestClock` with `SteppingClock`** in other cases. The
  other cases assert absolute instants and need a clock that holds still.
- **Do not change `t0`** or add a dated reminder for 2027-01-15. With A1 in
  place the suite no longer depends on that date to catch M1.
- **The review's two nits** (Darwin-only signal restore; id, name and
  attempt in metadata versus message text) need no change.

### Risks

- **`SteppingClock` moves a second per reading, and an idle worker reads it
  every 20 ms.** Over the case's life the clock runs far ahead of real time.
  Nothing in the case depends on an absolute instant, and the 60-second
  heartbeat interval is real time, so no heartbeat lands. If a later change
  makes the worker read the clock inside `store.claim` or between the claim
  and the lease write, the witness (lease minus 60 s) stops being the claim
  instant and the case needs rethinking.
- **A3's mutant failures take 10 s each** (one `eventually` timeout). That
  is the cost of pinning "at once" without a fixed sleep; the passing case
  takes about 40 ms.
- **`errors.count == 1` in A3 counts every `.error` line the app logs.** If
  a later change makes `serve` or the worker log another error in a healthy
  run, this assertion fails first. That is intended.
- **Linux is unprobed for the three additions** (step 8).

### Complexity of the amendment

**low** — about ninety lines of test code and one test helper, already
written and run against six mutants; no source file changes.
