---
name: cumulus-queue-facts
description: Verified facts for planning CumulusQueue work (ADR 0040) — the claim through MongoKitten, @Model on a package struct with a Document field, payload coding through an existential, the stdlib `Job` name, test isolation per database, #318 owning ADR 0040 §9's helpers, running `serve` in-process (wrapper command, signals, shutdown order, closed-pool stand-in for a dead server), pinning worker wiring with a stepping clock and mutant tables, and #304's stop-timeout facts (serve needs 8.3 s to stop with a job; Docker's default stop timeout was 3 s, not 10)
metadata:
  type: project
---

Verified 2026-12-09 while planning #292 (Swift 6.4.2 macOS, MongoKitten
7.16.3, BSON 8.2.2, local mongod 8.3.17), with a scratch consumer package
depending on the worktree by path. Re-check on a driver bump.

**Probe method.** A scratch package with `.package(name: "cumulus", path:
<worktree>)` plus MongoKitten and Vapor, one executable target under
`.treatAllWarnings(as: .error)`: cold build about 4 minutes (run it in the
background), rebuilds 5 s. It sees only `public` API — `package` seams
(`Database.clock`, `TestDatabase`) cannot be probed this way. A local mongod
is usually listening on 27017; use a `cumulus_probe_<issue>_<pid>` database
and drop it.

**Driver and macro**
- `@Model("…")` on a `package struct` with a `payload: Document` field, a
  `String` enum and several optionals compiles clean outside CumulusData. A
  `nil` optional is an absent key.
- `BSONEncoder().encode(value)` returns a `Document`; decoding through a
  generic function called with an `any P.Type` (implicit opening) round
  trips `ObjectID`, `Date` and a `nil` optional.
- `findOneAndUpdate(where:to:returnValue: .modified).sort(doc).decode(T.self)`
  is the findAndModify spelling. `FindAndModifyBuilder` is a non-Sendable
  class but compiles inside a task group under strict concurrency. Twenty
  concurrent claims over ten documents gave ten distinct documents.
- The claim query `{ availableAt: { $lte: now } }` sorted on `availableAt`
  uses a **sparse** `availableAt_1` index (IXSCAN, one key examined) and
  never matches a document without the field.
- `MongoCollection.findOne` takes the filter unlabelled (`findOne(doc)`),
  unlike `deleteOne(where:)` / `updateOne(where:to:)`.
- `Date.snappedToBSONMillisecond` (Model+Write.swift) was internal to
  CumulusData on 2026-12-09; another target needs it widened to `package`.

**Names**
- `Job` is also `_Concurrency.Job` (deprecated, renamed `ExecutorJob`). With
  `import CumulusQueue` Cumulus's protocol wins with no warning (6.4.2 and
  6.2.4-noble). Without the import the error is `'Job' is deprecated:
  renamed to 'ExecutorJob'`, not "cannot find type" — so `Sources/CumulusQueue`
  cannot be added to `PublicTypeNameTests`' cannot-find pin as it stands.
- `String(describing:)` of a nested type drops the parent (`Nested`);
  `String(reflecting:)` gives `Module.Outer.Nested`.

**Tests**
- The claim takes the oldest document in the whole collection, so any test
  that claims needs its **own database** (derive from `TestDatabase.url`
  with `URLComponents`, as `GeneratorTestSupport` does; drop it after).
  `.serialized` does not help: other suites and targets write `cumulus_jobs`.
- `DriverBoundaryTests`' public-surface scan covered only
  `Sources/CumulusData` on 2026-12-09; the import scan already allowed
  `Sources/CumulusQueue`.
- Running the `db` command group in-process (`app.asyncCommands.commands["db"]`
  with `CommandInput(arguments: ["App", "prepare"])`) needs no `@testable`;
  only success paths, because the commands call `exit(_:)`.

**Ledger**
- ADR 0040 §9's `enqueued(_:)` and `performEnqueued(at:)` are owned by #318
  (filed 2026-12-09; blocks #300 and #303). #294 owns `runRecurring`.
- ADR 0040 names only `QueueError.unregistered(name:)`; other error
  spellings are undecided. ADR 0042 §6 expects a package-scoped
  framework-job list in CumulusQueue (#300).

**Running `serve` in-process (probed 2026-12-09 planning #293, macOS 6.4.2;
Linux unprobed)**
- Probe method that sees `package` seams: `git archive HEAD | tar -x` into
  the scratchpad, add a temporary test file to the copy, `swift test
  --filter`. Cold build about 6 minutes, rebuild 80 s. Run it with
  `run_in_background`, never a trailing `&` (the shell exits and kills it).
- A struct conforming to `AnyAsyncCommand` can wrap
  `app.asyncCommands.commands["serve"]` and run a hook after it;
  `app.asyncCommands.use(wrapper, as: "serve", isDefault:
  app.asyncCommands.defaultCommand is ServeCommand)` keeps bare `App`
  working. `["App", "routes"]` never reaches the wrapper. `["App", "--port",
  "0"]` is `Unknown command` — set `app.http.server.configuration.port = 0`
  instead.
- `Application.make(Environment(name: "testing", arguments: ["App",
  "serve"]))` + `app.startup()` returns once bound;
  `app.http.server.shared.localAddress?.port` + `app.client.get` reach it.
- An app whose `startup()` threw or that is dropped without
  `asyncShutdown()` crashes the test process (`ServeCommand did not shutdown
  before deinit`).
- After `ServeCommand` ran, SIGINT and SIGTERM stay `SIG_IGN` in the process
  on macOS, even after shutdown; a test helper restores `SIG_DFL`.
- `asyncShutdown()` runs lifecycle `shutdownAsync` before storage shutdown:
  inside it the database still pings and the HTTP server still answers.
- After `await db.close()`, `JobStore.claim` (and `ping`) throw in under
  0.1 ms every time — the in-process stand-in for an unreachable server (it
  does not reconnect, so it cannot test recovery).
- `try? await Task.sleep` returns at once in a cancelled task; a test job
  that must ignore cancellation waits via `Task.detached { … }.value`.
- `t0` in QueueTestSupport is 2027-01-15: a job enqueued with the wall clock
  stops being claimable by a `t0`-clocked worker after that date.

**Pinning worker wiring (probed 2026-12-09 amending #293 after PR #320's
review, macOS 6.4.2)**
- Trace a reviewer's suggested test against the mutant before planning it.
  "Advance the clock while the job is held" cannot catch a value read once
  before `perform`; a clock that steps on every reading can
  (`SteppingClock` in QueueTestSupport). The independent witness for the
  claim instant is the stored lease minus `JobStore.lease`, with the
  heartbeat interval raised so nothing overwrites it.
- "Claims again at once" is pinned with a `pollInterval` longer than the
  `eventually` limit, not with a sleep; shutdown cancels the poll timer, so
  the passing case stays fast.
- A mutant that leaves a binding unused does not build (warnings are
  errors): give the full edit, including `let x` → `_`, in the mutant table.
- `swift test --filter "Queue worker"` matches nothing: the filter matches
  identifiers (`QueueWorkerTests`), not a suite's display name.
- `guard try await eventually(…) { … } else` does not parse; bind the
  result first.
- With the worktree's build cache warm, the archive-copy
  `swift build --build-tests` took 78 s, and a mutant rebuild plus three
  cases about 30 s.

**Recurring jobs (found 2026-12-09 planning #294; read from source, not run)**
- `Model` requires `var id: ObjectID`, so ADR 0040 §3's `cumulus_recurring`
  (`_id: <string key>`) cannot be a `@Model`; the plan uses a raw-document
  store. Check an ADR's "is a Model" claims against `Model.swift`.
- ADR 0040 §6 (a first-seen schedule enqueues nothing) contradicts §9's
  sample (`runRecurring` on an empty test database enqueues on the first
  call). Planned as a package-level mode; needs the owner's word.
- A raw `collection.insert(doc)` with a duplicate `_id` does not throw: it
  is a `writeErrors` entry, code 11000, on an `ok: 1` reply.
- Cancelling a task that awaits an `AsyncStream` ends the stream, so a
  per-wait stop-waiter child is wrong; keep one long-lived waiter.
- `CumulusTesting` did not depend on `CumulusQueue`; #318 and #294 both add
  that one line to `Package.swift`.
- `t0` is Friday 2027-01-15 08:00:00 UTC (whole minute and hour).
- Two ADR files share number 0021; "ADR 0021's rule for programmer errors"
  is `0021-optional-embedded-is-enforced-at-runtime.md`.

**Volume and outage behaviour (probed 2026-12-09 planning #305, macOS 6.4.2,
MongoKitten 7.16.3, mongod 8.3.17 through Docker Desktop's port proxy)**
- Fast probe copy: `git archive HEAD | tar -x` into the scratchpad, then
  `cp -cR <worktree>/.build <copy>/.build` (APFS clone). `swift build
  --build-tests` took 113 s; a one-file rebuild plus one test about 30 s.
- Soak: 2,000 jobs, `withServingApps(8)` at concurrency 4, short timings:
  drained in 8.4-9.2 s, 0 duplicates, about 250 claims per worker. `perform`
  is about 1 ms, so a worker rarely holds two jobs at once. With the claim's
  `availableAt` line removed the queue never drains (8,000 duplicates).
- Claim `explain` with 100,000 failed documents: `UPDATE <- LIMIT <- FETCH <-
  IXSCAN(availableAt_1)`, 1 key, 1 document; without the index `UPDATE <-
  SORT <- COLLSCAN`. `explain` of a findAndModify writes nothing.
- `docker pause` on Mongo: no log for 31 s, then `job claim failed: The query
  timed out`; later claims fail sooner with a driver `Failed to do handshake`
  warning. `stop()` 1.5 s after the pause with a 2 s grace returned after
  37 s (PR #320's reviewer saw 30.1 s). Task cancellation does not interrupt
  a MongoKitten call, and no run produced a `CancellationError` from one.
- `docker stop` then `start` on Mongo: usually one `job claim failed: No
  hosts could be connected with` per second plus two driver warnings; once
  in three runs the claim in flight hung silently for 15 s or more. After
  the return the worker reconnects and runs a new job within 1 s.
- Docker Desktop's port proxy accepts a TCP connection before mongod
  listens: a fresh connect right after `docker start` waited out the 30 s
  timeout. Do not read host-side recovery times as container-network times.
- `swift test` has no tag filter (6.4): a `@Tag` needs an environment-gated
  `.enabled(if:)` beside it for a script to run or skip the suite.
- `.timeLimit` cannot stop a hung driver call (#329), so tests that break
  the server stay out of the gate and go in a container probe. For a
  `kind:risk` probe needing a worker binary, the plan put a consumer
  package under `docs/demos/m<n>/<topic>/app/`, built only in `docker
  build` (template Dockerfile shape with `--build-context cumulus=`).
- `shutdownAsync` awaits the scheduler before the worker (read, not run).

**Test helpers (found 2026-12-09 planning #318; read from source, not run)**
- `JobRunner.run` turns what `perform` threw into a string; the error value
  is gone from `JobOutcome`. Anything that must rethrow needs the runner to
  return it.
- Public `enqueue` stamps with `queue.clock ?? wall clock`. A drain at an
  instant before the wall clock never sees jobs enqueued inside jobs unless
  `queue.clock` is set to that instant. `t0` cannot prove this (it is
  future until 2027-01-15, past after); use an instant years in the past.
- Nothing stored orders two jobs with the same `availableAt` millisecond:
  the driver's `ObjectId` tail is random, so `_id` is not insertion order.
- A job type with `retryDelay` zero is claimable again at the same instant;
  it stops at `maxAttempts` (failed removes `availableAt`).
- `DriverBoundaryTests`' public-surface scan does not cover
  `Sources/CumulusTesting`; an offline grep of driver type names against
  its 20 public declarations found no hit, so widening it is safe.
- #329: a driver call in flight when its connection drops never returns,
  and `.timeLimit` cannot break it. Wrap queue test runs in `timeout`
  (`/usr/bin/timeout` exists on the dev machine); exit 124 = hang.
- ADR 0040 §9 is silent on: stop or continue after a throwing job, which
  error when several throw, jobs failed without throwing, a drain cap.
  §6's "attempt every schedule, throw after the last" is the precedent.
- `CumulusTesting → CumulusQueue` is in `Package.swift` since #294.
- Owner's decision at #318's plan gate (2026-12-09): the drain finishes,
  then throws for the first failed job in claim order — a thrown error
  unchanged, or a CumulusTesting `JobNotPerformed` for a job failed without
  running. A test helper must never pass over a recorded failure; propose
  the throwing reading first next time. Recorded as ADR 0047 (extends 0040
  §9), planned in #318 — a number claimed by a plan, not yet merged.
- `extends` records never get a pointer in the parent ADR (0042 has none
  to 0043/0045); only the README index line.

**Jobs under `cumulus dev` and compose (probed 2026-12-09 planning #304,
macOS 6.4.2 + Docker Desktop engine 29.8.2 linux/arm64)**
- `App serve` with a job in `perform` takes 8.1–8.3 s from SIGTERM to exit
  (macOS and in the container, as PID 1): the workers wait the whole 8 s
  grace, then release. Idle it exits in 0.2 s. Anything that stops a
  server must wait at least 10 s before SIGKILL.
- **Docker's default stop timeout was 3 s here, not 10 s**: plain
  `docker stop` and `docker compose stop` sent `kill 9` three seconds
  after `kill 15` (`docker events`), for a plain `mongo:8` container too.
  `Config.StopTimeout` is `<nil>` without `stop_grace_period`, 10 with
  `stop_grace_period: 10s`, and then the stop is clean (exit 0, released).
  Never plan against "Docker's default 10 s" (ADR 0040 §7 does); require
  the explicit line, and `--stop-timeout 10` / `-t 10` for bare containers.
  Exit code 137 vs 0 from `docker inspect` is the killed/clean witness.
- A job that succeeds logs one info line, `job succeeded in <ms> ms` (#336,
  PR #381), timed around `perform` alone (`JobRunner.timedPerform`), and
  only once the success delete matched; superseded and released claims log
  no success line. Failures, retries and the shutdown release log too.
  The log level is Vapor's alone (`Logger.Level.detect`: `--log`, then
  `LOG_LEVEL`, then notice/info) — Cumulus sets none. Log-line plans: every
  job line's id/name/attempt are logger metadata set in `runReporting`;
  `NewCommandTests.readmeSaysWhereJobsRun` requires each quoted line in both
  the template README and `Sources/CumulusQueue`; no test compares a whole
  captured log to a literal (checked 2026-12-13). Metadata
  prints as `[job.attempt: 1, job.id: …, job.name: …]`. Production's
  default level is `.notice` (Vapor), so `info` lines are hidden in the
  container unless `LOG_LEVEL=info`.
- A fresh `cumulus new` app runs no worker: the queue installs only when
  `jobs` or `recurring` is set.
- Under `cumulus dev` the server's argv is `/tmp/…/App serve` where
  `pwd -P` says `/private/tmp/…`: find it as a child of the CLI's pid
  (`ps -eo pid=,ppid=,args=`), not by path.
- Probe recipe: `cumulus new --path <worktree>` + a sleeping `ProbeJob`
  and a GET route that enqueues it; cold build 4 min, warm 70 s; image
  build 262 s via check-docker's `--build-context` recipe. To test a CLI
  change without editing the tree: `git archive HEAD` copy, patch,
  `swift build --product cumulus` (20 s — the CLI links no Vapor). The
  two scripts are in `docs/plans/issue-304.md`.
- `CumulusCLITests` reads another target's `package` constants by adding
  that target to its dependencies (`CumulusTesting` already links
  CumulusQueue); prefer that to a text scan of the source.

**Why a driver call hangs, and bounding `stop()` (probed 2026-12-09 planning
#329, macOS 6.4.2, MongoKitten 7.16.3; upstream master identical)**
- #329's own account was wrong; the earlier "#329: never returns" lines in
  this file are the special case below. Two driver defects:
  (1) `Connection.swift:345-359` — the timeout child's `Task.sleep` throws
  on cancellation before `promise.fail`, and the body's
  `promise.futureResult.get()` ignores cancellation, so **a cancelled call
  has no timeout**; (2) `Cluster.swift:711-716` — `disconnect()` empties the
  pool before closing, so the close callback's `remove(connection:)` never
  reaches `cancelQueries`.
- Measured with `findOne(["$where": "sleep(4000) || true"])` in flight (the
  recipe for a real driver call that is in flight on demand): nothing done
  4.05 s; cancel only 4.04 s; `Database.close()` only → `The query timed
  out` at 30.006 s; close then cancel → not returned after 75 s.
- The worker's `group.cancelAll()` at grace expiry is what makes a claim
  hang forever. Never cancel a task to "unstick" a MongoKitten call.
- A task group cannot bound a wait (it awaits every child, and `await
  task.value` ignores the awaiter's cancellation). What works, compiled
  clean under warnings-as-errors: two unstructured tasks (timer, watcher)
  and a `CheckedContinuation` held in a `Mutex<…?>` resumed once.
- Closing the app's database mid-drain (300 jobs) hung a worker call in 8
  rounds of 15; mid-pass over 40 due schedules, 5 of 15. Loop "until first
  hit, at most N rounds" for a real-fault test.
- A test that closes the database must do it between two claims (a
  returned-claims counter + a long poll interval), or the next "claim
  failed" log is 30 s away. Under a loaded machine the in-flight rate was 2
  runs in 3, not the issue's 2 in 82.
- `swift test --filter CumulusQueueTests` matches the target (110 tests).
- The CLI pins (`DevRunnerTests:169`, `NewCommandTests:998`) require the
  stop timeout ≥ grace + a literal 2 s.
- Coordinator constraint seen on #329: a plan may be limited to named
  directories; then an ADR change is an in-place dated note (as #294's in
  0040 §6), since a new record needs `docs/adr/README.md`. Flag the
  README's "never edited" rule for the owner.

Related: [[cumulus-odm-write-facts]], [[cumulus-fixture-and-test-facts]],
[[cumulus-public-type-naming-facts]].

**Recurring cadences (#435, planned 2026-12-16 on master e898a5e)**
- `Recurring.Cadence` is switched on only inside `Recurring.swift` (`key`,
  `latestTick`, `nextTick`); scheduler, store, boot check and
  `runRecurring(at:)` read only `key`/`job`/`jobType` and the two tick
  functions, so a new cadence is one file plus tests. Keys are stored
  `_id`s: never change an existing arm.
- `t0` in the queue tests is Friday 2027-01-15 08:00 UTC; trap tests are
  exit tests with the stderr check inside `#if DEBUG`.
- ADR 0040 carries in-place `*Amended YYYY-MM-DD (#N): …*` notes after the
  amended sentence (lines 371, 475): that is the form for an issue that
  says "update ADR 0040's line", not a rewrite.
- The cumulus-conventions skill (queue paragraph, about line 461) repeats
  the cadence list; issues tend not to name it. When parallel queue work
  is in flight, leave it out and flag it as a follow-up.

**Shutdown accounting (#603, planned 2026-12-18 on master 9133460f; read, not run)**
- `QueueWorker.stop()` returns normally only after every job's outcome
  write returned, so "delete still in flight when shutdown returned" needs
  the stop limit (grace + margin). A job that ran and is still stored
  after a normal stop was released at grace expiry: either still in
  `perform` (a driver read survives cancellation) or already returned and
  waiting on the heartbeat stop before `stillHeld()`. Record shape:
  `ready`, no `claim`, attempt taken back; the release warning carries
  `job.id` in metadata. This is ADR 0040 §4/§7 at-least-once, not a bug.
- Tests that shut down mid-work with the suite's 200 ms grace must count
  jobs by id (`job.logger[metadataKey: "job.id"]` inside `perform`) and
  explain a run-and-stored job by its release warning; raise
  `shutdownMargin` in the test so no `stop()` gives up (a give-up fails
  the round). Scheduler give-up has the opposite sign (tick without job).
- `GateState.finished` is set before any driver call: the witness for
  "body completed" that does not depend on cancellation behaviour.
- Gate wrapper for heavy runs: `.m5-gate/run-gated.sh <label> <cmd>`
  beside the checkouts (two slots machine-wide); planners do not build.
