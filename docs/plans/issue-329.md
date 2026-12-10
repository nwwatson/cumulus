# Issue #329: Queue: a dropped Mongo connection mid-claim hangs shutdown and a #293 test forever

This plan also carries two small siblings that touch the same files and ship
on the same branch and PR:

- **#335** — Docs: ADR 0040 §7 and `WorkerTimings` assume Docker's default
  stop timeout is 10 s.
- **#322** — Test: QueueWorker idle-claim test is timing-sensitive under load.

Order: **#335 → #329 → #322**, one commit each. #335 goes first because #329
rewrites the same ADR bullet and the same doc comment; correcting the reason
first keeps #329's diff to the new decision. #322 goes last because its
20-run acceptance loop runs the whole of `QueueWorkerTests`, which #329
changes.

Branch: `automated/queue-worker-hardening-bc9827` (equal to `origin/master`
`ad552f7` when this was planned). Step 0 is `git fetch` and a rebase if
master moved.

## Understanding

### #329

The issue asks for three things: the #293 test must stop hanging the test
run, `stop()` on the worker and the scheduler must be bounded when the driver
never returns, and the driver behaviour must be confirmed and reported.

**The issue's account of the driver is partly wrong.** It says the timeout
fires but the reply future never completes. The source and a probe say
otherwise. There are two separate driver defects, and the hang needs both.

MongoKitten 7.16.3 (`Package.resolved`, revision `e3ba79a`), read in
`.build/checkouts/MongoKitten`:

1. **A cancelled caller loses its query timeout.**
   `Sources/MongoClient/Connection.swift:345-359`. `executeMessage` starts a
   task group. One child sleeps for `queryTimeout` (30 s by default, line 54)
   and then fails the reply promise (lines 347-352). The group's body awaits
   `promise.futureResult.get()` (line 355), which does not observe
   cancellation. When the calling task is cancelled, the child's `Task.sleep`
   throws `CancellationError` at line 348 and the child ends **before**
   `promise.fail` at line 350. Nothing is left to fail the promise. If no
   reply comes, the call never returns.
2. **`MongoCluster.disconnect()` does not fail queries in flight.**
   `Sources/MongoClient/Cluster.swift:711-716` empties the pool (line 712)
   and then closes each connection (line 716). The close callback
   (lines 475-481) calls `remove(connection:error:)` (lines 531-544), which
   looks the connection up in the pool, finds nothing, and so never reaches
   `cancelQueries` at line 543. A query in flight on that connection is left
   waiting. `MongoClientContext.cancelQueries`
   (`Sources/MongoClient/ConnectionContext.swift:65-72`) is the only thing
   that would have failed it. Cumulus reaches this through
   `Database.close()` (`Sources/CumulusData/Database.swift:78-79`).

Probed 2026-12-09 (macOS, Swift 6.4, local mongod, a scratch copy of this
branch, one `findOne` with `$where: "sleep(4000) || true"` in flight):

| Case | Result |
|---|---|
| Nothing done | returned after 4.05 s |
| Task cancelled, connection left open | returned after 4.04 s (cancellation is ignored) |
| `Database.close()` while in flight, task not cancelled | threw `The query timed out` after **30.006 s** |
| `Database.close()` while in flight, then task cancelled | **not returned after 75 s** |

How this becomes the hang in the worker
(`Sources/CumulusQueue/QueueWorker.swift`):

- A claim is in flight when the database closes. It is now waiting out the
  driver's 30 s timeout. `claiming` stays true, so the worker issues no other
  claim.
- `stop()` is called. The loop sets `stopping` and starts the grace timer.
- At grace expiry `releaseRunningJobs` calls `group.cancelAll()`. That
  cancels the claim's child task. Defect 1 removes its timeout.
- The loop waits for `!claiming` forever, and `stop()` awaits the loop.

So the worker's own cancellation at grace expiry is what turns a 30-second
wait into an endless one. In a real outage (`docker pause`) the cluster's
liveness check usually fails the query after 30 to 41 s (#305's probe),
because there the connection is still in the pool. That is still far longer
than any stop timeout.

**The #293 test fails as well as hangs.** With a claim in flight at
`close()`, no claim is logged as failed for 30 s. The test's
`eventually("three failed claims were logged")` gives up after 10 s. On
master the hang in cleanup hides that failure. Run against a prototype of
the bounded `stop()` below, the whole `CumulusQueueTests` target failed in 2
runs of 3 at `QueueWorkerTests.swift:550` and `:554`, in 22.5 s, with no
hang. So bounding `stop()` alone does not meet the first acceptance
criterion; the test must also close the database between two claims. With
that change the target passed 12 runs of 12 and the test took about 3 s.
(The hit rate was far above the issue's "2 in 82" because the machine was
loaded, which slows claims.)

**The chosen design, in one paragraph.** `QueueWorker.stop()` and
`RecurringScheduler.stop()` stop awaiting their loop task after a limit, log
an error, and return. The loop task is left running; it is not cancelled.
Nothing in the worker loop or the scheduler loop changes, apart from one
test-read counter. Details are in "Order of Operations".

**Decisions the owner should confirm at the plan gate:**

> **Approved 2026-12-09:** all three as written below: the limit covers a
> stuck job too; ADR 0040 §7 is amended in place with dated notes (no new
> ADR); the owner files the upstream report after this PR merges, so #329's
> box is ticked in `docs/issues/m3/README.md` with a note that the upstream
> report is pending.

1. **The limit covers a job that ignores cancellation, not only a driver
   call.** `stop()` today "returns when every job has returned". After this
   change it returns at the grace plus a margin even if a job's task has not
   returned. The job's claim has been released by then (the release is
   written at grace expiry, before the wait). ADR 0040 §7 never promised to
   wait for such a job, and a process that cannot stop is killed anyway. A
   bound that applied only to driver calls would need a deadline around every
   store call and a way to tell a stuck job from a stuck heartbeat inside it.
2. **The ADR is amended in place**, in §7, with dated notes, as #294 did in
   §6. `docs/adr/README.md` says records are never edited after acceptance.
   #335's acceptance criteria require the edit, and the coordinating session
   limited this work to `docs/adr/0040-queue.md`. If the owner wants an
   `extends` record instead, the next free number is after 0051.
3. **The upstream report is drafted here and filed by the owner.** The third
   acceptance criterion says "reported upstream". An agent does not post to
   an outside repository on its own. The draft is at the end of this plan and
   goes in the PR body. #329's third box is ticked when the owner has filed
   it, with the link.

### #335

Documentation only. ADR 0040 §7's Shutdown bullet and the doc comment on
`WorkerTimings.shutdownGrace` say the 8 s grace is "under Docker's default
10-second stop timeout". Docker's default was measured at about 3 s (#304).
The 8 s decision stands. The text must say that whatever stops the process
has to wait longer than the grace plus a margin, and point at the generated
`stop_grace_period: 15s`.

### #322

Test only. `idleWorkerClaimsOncePerPollInterval` sleeps 1,100 ms and asserts
`claims >= 2`. The lower bound depends on scheduling. The fix waits for the
claim count instead of sleeping, and keeps the upper bound.

The third criterion runs all of `QueueWorkerTests` 20 times under load, so
the one other wall-clock upper bound in that file
(`shutdownLetsRunningJobFinish`, `< .seconds(2)`, line 377) is fixed here
too. A sibling session saw it fail under load.

## Milestone

**M3** ("a scheduled newsletter reaches a real inbox", epic #20). The Prose
need is the one ADR 0040 names: Prose runs its jobs inside the web process
(`SOLID_QUEUE_IN_PUMA`), so the Cumulus worker and scheduler live in `App
serve`, and a deploy must be able to stop that process. A `serve` that
cannot stop when MongoDB drops is killed mid-release. The test hang also
blocks `bin/check`, the merge gate for every other M3 issue.

All three issues are on the M3 ledger (`docs/issues/m3/README.md`, lines
134, 145 and 147).

## ADR Coverage

**No new app-developer-facing API.** Everything added is `package`-scoped
(`WorkerTimings.shutdownMargin`, `QueueWorker.claimsReturned`, one free
function). The public enqueue API is not touched; #300 (mail `deliverLater`)
depends on it.

ADR 0040 covers the area. Two dated amendments go in §7 (see Understanding,
decision 2):

- #335 corrects the reason given in the Shutdown bullet.
- #329 records the new decision: shutdown is bounded.

No dependency is added and MongoKitten is not forked.

## Files to Touch

### #335

- `docs/adr/0040-queue.md` — rewrite §7's Shutdown bullet; add a dated note.
- `Sources/CumulusQueue/QueueWorker.swift` — the doc comment on
  `WorkerTimings.shutdownGrace` only.

### #329

- `Sources/CumulusQueue/StopLimit.swift` — **new**. The `package` function
  that waits for a task up to a limit, and its private once-only resumer.
- `Sources/CumulusQueue/QueueWorker.swift` — `WorkerTimings.shutdownMargin`;
  `QueueWorker` keeps the limit and a logger and uses the new function in
  `stop()`; `claimsReturned` counter; rewritten doc comment on `stop()`;
  the comment in the `.claimed(.failure)` branch that mentions #329.
- `Sources/CumulusQueue/RecurringScheduler.swift` — `RecurringScheduler`
  keeps the limit and a logger and uses the new function in `stop()`;
  `SchedulerLoop` carries the limit; rewritten doc comment on `stop()`.
- `Sources/CumulusQueue/QueueBootHandler.swift` — doc comment on
  `shutdownAsync` only (the order of the two calls does not change).
- `Sources/CumulusQueue/JobQueue.swift` — the doc comment on `timings`
  (line 189) names the margin. No code change.
- `docs/adr/0040-queue.md` — a new "Shutdown is bounded" bullet in §7, and
  one clause in the Shutdown bullet giving the worst case.
- `Tests/CumulusQueueTests/StopLimitTests.swift` — **new**. The function on
  its own, no MongoDB.
- `Tests/CumulusQueueTests/QueueWorkerTests.swift` — fix
  `unreachableDatabaseIsLoggedAndPollingContinues`; add two shutdown cases.
- `Tests/CumulusQueueTests/QueueSchedulerTests.swift` — add one shutdown
  case; correct the comment at line 343.
- `Tests/CumulusQueueTests/QueueRecurringTests.swift` — correct the comment
  at line 52 (it says "can hang (#329)").
- `Tests/CumulusQueueTests/QueueRegistryTests.swift` — pin the margin's
  default beside the two defaults at lines 67-68.
- `Tests/CumulusQueueTests/QueueTestSupport.swift` — only if the three new
  shutdown cases share a helper (see Test Strategy). Optional.
- `docs/issues/m3/README.md` — tick #329 (line 134).

### #322

- `Tests/CumulusQueueTests/QueueWorkerTests.swift` —
  `idleWorkerClaimsOncePerPollInterval` and `shutdownLetsRunningJobFinish`.
- `docs/issues/m3/README.md` — tick #322 (line 145) and #335 (line 147; tick
  it in #335's own commit).

Not touched: `Sources/CumulusMail`, `Sources/CumulusData`,
`Sources/cumulus`, `Tests/CumulusCLITests`, `Package.swift`,
`docs/adr/README.md`, `docs/demos/`.

## Order of Operations

### Step 0 — branch state

`git fetch origin`; rebase onto `origin/master` if it moved. Confirm MongoDB
answers at `CUMULUS_TEST_MONGO_URL`. Run every queue test command in this
plan under `timeout` (`/usr/bin/timeout` exists on the dev machine); exit
status 124 means a hang.

### #335 (commit 1)

1. In `docs/adr/0040-queue.md` §7, replace the Shutdown bullet. Keep "stop
   claiming", "8 seconds", "cancelled and their claims released (decision
   4), without counting the attempt". Remove "under Docker's default
   10-second stop timeout". Add: whatever stops the process must wait longer
   than the grace plus a margin before it kills it; Docker's own default is
   not long enough (about 3 s measured on Docker Desktop engine 29.8.2,
   #304); the generated `compose.yaml` sets `stop_grace_period: 15s`,
   `cumulus dev` waits 15 s, and the generated README tells users of a bare
   container to pass `-t 15` or `docker run --stop-timeout 15`
   (`Sources/cumulus/AppTemplate/README.md:233-237`,
   `Sources/cumulus/AppTemplate/compose.yaml:46`). End with a dated note in
   the form §6 already uses: *Amended 2026-12-09 (#335): this bullet gave
   "under Docker's default 10-second stop timeout" as the reason for 8
   seconds. The grace is unchanged.*
2. In `QueueWorker.swift`, rewrite the doc comment on
   `WorkerTimings.shutdownGrace` to say the same in two sentences: 8 s; the
   deploy target must give at least the grace plus a margin; the generated
   `stop_grace_period` is 15 s.
3. Tick #335 in `docs/issues/m3/README.md`.
4. Verify: `grep -rn "default 10-second" docs/adr/0040-queue.md
   Sources/CumulusQueue` prints nothing. `swift build` passes. No test
   changes: `NewCommandTests` (line 1035) pins "8 seconds" in the generated
   README, which does not change.

### #329 (commit 2)

5. **Add `Sources/CumulusQueue/StopLimit.swift`.** One `package` function:

   ```swift
   /// Waits for `task`, but no longer than `limit`. Returns whether it finished.
   package func finished(_ task: Task<Void, Never>, within limit: Duration) async -> Bool
   ```

   The mechanism, exactly:

   - It suspends on `withCheckedContinuation`.
   - A private `final class` holds the continuation in a
     `Mutex<CheckedContinuation<Bool, Never>?>`. Its `resume(_:)` takes the
     continuation out under the lock and resumes it outside the lock. A
     second call finds `nil` and does nothing.
   - An unstructured **timer** task sleeps for `limit`. If the sleep
     returns, it resumes with `false`. If the sleep throws (it was
     cancelled), it returns without resuming.
   - An unstructured **watcher** task awaits `task.value`, cancels the
     timer, and resumes with `true`.

   Why not a task group: a group does not return until every child has
   returned, and `await task.value` does not return early when its awaiting
   task is cancelled. A group racing "the loop finished" against "the timer
   fired" would wait for the stuck child and bound nothing. The two tasks
   must be unstructured and the result must come through something the
   caller can leave: a continuation resumed once.

   Why a continuation and not an `AsyncStream`: iterating a stream ends at
   once when the caller's task is cancelled. `stop()` today is not affected
   by its caller's cancellation, and this keeps it so.

   What is left behind when the limit wins: the watcher task (suspended on
   `task.value` until the loop ends, if it ever does) and the loop task
   itself. Neither holds a thread. The name `finished` is a suggestion; the
   shape is not.

   This file compiled clean under Swift 6 with warnings as errors in the
   planner's prototype (macOS, 6.4). It imports only `Synchronization`.

6. **`WorkerTimings` gains `shutdownMargin: Duration`, default 2 s.** Put
   the init parameter after `shutdownGrace` with its default, so every
   existing call site compiles unchanged. Document it: how long `stop()`
   waits beyond the grace for releases to be written and cancelled jobs to
   return, and how long the scheduler waits for a pass, before giving up.
   Two seconds matches the "+ 2 s" that `DevRunnerTests` (line 169) and
   `NewCommandTests` (line 998) already require of the stop timeout.

7. **`QueueWorker.stop()`.** Store `stopLimit = timings.shutdownGrace +
   timings.shutdownMargin` and the application's logger on `QueueWorker`
   (both come from the `WorkerLoop` in `init`). After `stopSignal.finish()`,
   replace `await task.value` with a call to the new function. When it
   returns `false`, log at `.error` and return:

   > `queue: the worker did not stop within <limit>: a MongoDB call or a job
   > has not returned. Giving up; a job it still holds stays running until
   > its lease expires, then runs again with that attempt counted`

   Check the wording against each case before committing it: a claim that
   never returned (it may have claimed a job on the server: held, true); a
   release that never returned (held, true); a job that ignores cancellation
   after its release was written (nothing is held; the sentence is
   conditional, so it stays true). Do not name the driver's timeout in the
   message.

   **The loop task is not cancelled when `stop()` gives up.** Cancelling it
   would cancel every driver call still in flight, and by defect 1 that
   removes their timeouts. Left alone, the loop is in its `stopping` state:
   it claims nothing. If a stuck call returns later, the loop does what it
   would have done: releases a job the claim returned, lets a job's runner
   record its outcome, then ends. After Vapor has closed the database those
   writes fail at once (measured: under 0.1 ms) and are logged. If the stuck
   call never returns, the task stays suspended until the process exits,
   which for `serve` is right after shutdown. It keeps the `Application` and
   the `Database` alive for that time; that is harmless, since the
   application has been shut down.

   A claim that the worker itself cancelled at grace expiry may never
   return. That is existing behaviour and it stays (see Non-Goals).

   `stop()` called a second time still returns at once. `cancel()` is
   unchanged.

8. **`claimsReturned`.** Add `claimsReturned = Mutex(0)` to `WorkerState`
   and a `package var claimsReturned: Int` on `QueueWorker`, beside
   `claimsIssued`. Increment it in the claim's child task, in a `defer`, so
   it counts a claim that returned or threw. Tests read it to know that no
   claim is in flight. This is the only change inside `WorkerLoop.run`.

9. **`RecurringScheduler.stop()`.** The same shape, with `stopLimit =
   timings.shutdownMargin` (carried on `SchedulerLoop` from
   `RecurringScheduler.start`). A pass is a handful of driver round trips;
   it has no grace of its own. When the wait gives up, log at `.error`:

   > `queue: the recurring scheduler did not stop within <limit>: a pass has
   > not returned. Giving up; a tick that pass claimed and has not enqueued
   > may be lost`

   The loop task is not cancelled, for the same reason. A pass that resumes
   later may still enqueue what it claimed; one that does not is ADR 0040
   §6's accepted crash loss.

10. **`QueueBootHandler.shutdownAsync` keeps its order**: scheduler, then
    worker. The worst case is now the scheduler's margin, then the worker's
    grace and margin: 2 + 8 + 2 = **12 s**, under the 15 s the generated
    app, `cumulus dev` and the README give. Update its doc comment and the
    two `stop()` doc comments to say so. In `QueueWorker.stop()`'s comment,
    keep the measured facts from #305 (cancellation does not interrupt a
    driver call; a claim can take 30 to 41 s to fail), drop "Bounding this
    wait is #329", and state the limit and what is lost when it is reached.

    The planner's prototype stopped both at once (`async let`) with the
    scheduler's limit at grace plus margin. That also works, but it changes
    the order of two calls for no need, and nothing can pin the change
    without a wall-clock upper bound. The plan is the sequential form. The
    helper, the log lines and the test shapes are the same in both.

11. **ADR 0040 §7.** Add a bullet after Shutdown, and a clause in Shutdown
    giving the 12 s worst case:

    - **Shutdown is bounded.** `stop()` does not wait without limit for work
      that does not return. The scheduler waits 2 seconds for a pass in
      flight. The worker waits the 8-second grace, then 2 more seconds for
      the releases to be written and the cancelled jobs to return. After
      that each logs an error and returns, so the process can exit: 12
      seconds at worst. What is lost is what a kill loses: a job not
      released stays `running` until its lease expires and runs again with
      the attempt counted (decision 4); a tick claimed and not enqueued is
      lost (decision 6). The reason: a MongoKitten 7.16.3 call whose
      connection is closed under it fails only at the driver's 30-second
      query timeout, and never once its task has been cancelled; and a job
      may ignore cancellation.
    - *Rejected:* a deadline around each driver call. It would bound a claim
      but not a job stuck in its own query, and an abandoned claim can
      still claim a job on the server.
    - End with *Added 2026-12-09 while implementing #329.*

    Cite the two driver locations (`Connection.swift:345-359`,
    `Cluster.swift:711-716`) in the PR body, not in the ADR: line numbers
    move on a driver bump.

12. **Fix `unreachableDatabaseIsLoggedAndPollingContinues`** (details in
    Test Strategy), add the new cases, correct the two stale comments, pin
    the default. Tick #329's ledger box.

13. Verify #329 (all under `timeout`):
    - `swift build --build-tests`.
    - `timeout 600 swift test --skip-build --filter CumulusQueueTests`
      passes. The filter matches the target (110 tests in 9 suites before
      this change).
    - The acceptance loop, 50 runs:
      `for i in $(seq 1 50); do timeout 300 swift test --skip-build --filter
      CumulusQueueTests > "$SCRATCH/run-$i.log" 2>&1; echo "run $i: $?";
      done`. Every run must print 0. Record the count in the PR body. 124 is
      a hang; anything else non-zero is a failure to investigate, not to
      retry.
    - `bin/check`.

### #322 (commit 3)

14. Rewrite `idleWorkerClaimsOncePerPollInterval`:
    - Keep `pollInterval = .milliseconds(200)`, `concurrency = 3`, and
      `start` taken before `startup()`.
    - Replace the 1,100 ms sleep and `#expect(claims >= 2)` with
      `eventually("the idle worker claimed three times") {
      worker.claimsIssued >= 3 }`.
    - Then read `claims`, **then** `elapsed`, in that order, and keep
      `#expect(claims <= Int(elapsed / .milliseconds(200)) + 1, …)`.
    - Reading the count before the clock keeps the bound sound under any
      load: time measured after the count can only be longer. The bound is
      also tight: three claims need at least 400 ms, and 3 ≤ 400/200 + 1.
15. In `shutdownLetsRunningJobFinish`, raise the test's `shutdownGrace` from
    5 s to 60 s and the assertion from `< .seconds(2)` to `< .seconds(30)`.
    The assertion's meaning is "shutdown returned because the job finished,
    not because the grace ran out". With a 60 s grace, 30 s of slack says
    that under any load. A regression now takes 60 s to fail instead of 5.
    Also assert that no `did not stop within` line was logged.
16. Verify: 20 runs of `timeout 300 swift test --skip-build --filter
    QueueWorkerTests` while the CPU is loaded. For load, run `swift build
    --build-tests` in a loop in a scratch copy of the repository (`git
    archive HEAD | tar -x` into the scratchpad), or one `yes > /dev/null`
    per core; stop it afterwards. Record 20 of 20 in the PR body. Tick
    #322's ledger box.

### Before the PR

17. `swift format lint`, `bin/check`, and state the result in the PR body.
    The CLI generator does not change, so the generator build is not needed.
18. Linux: the new code uses `Synchronization.Mutex` and a checked
    continuation, both already used by this target on Linux. Run
    `CumulusQueueTests` once in a `swift:6.2-noble` container on its native
    filesystem if MongoDB is reachable from it;
    `docs/demos/m3/queue-claiming/linux-tests.txt` shows how #305 did. If it
    cannot be run, say so in the PR body rather than claim it.
19. Put the upstream report draft (end of this plan) in the PR body and ask
    the owner to file it.

## Test Strategy

Swift Testing throughout. MongoDB cases use the real server through
`withServingApps` and skip when it is absent; the driver is never mocked.
The driver-hang cases use the real fault: `Database.close()` while calls are
in flight.

### #335

No test. `grep` in step 4 is the check. No existing test changes.

### #329

**`StopLimitTests`** (new suite, no MongoDB):

- A task that has finished: returns `true`. Use a 60 s limit and assert the
  call took under 30 s, so a wait for the limit is visible.
- A task that never finishes (it awaits an `AsyncStream` the test finishes
  at the end): returns `false`, and the elapsed time is at least the limit.
  A lower bound holds under any load.
- The task finishes after the limit has won: finish the stream, await the
  task, and give the watcher a moment. The second resume must be dropped; a
  missing once-guard traps here.
- A cancelled caller still waits: call the function in a task, cancel that
  task, then let the watched task finish; the result is `true`.

**`QueueWorkerTests`**:

- **Changed: `unreachableDatabaseIsLoggedAndPollingContinues`.** Set
  `pollInterval` to 500 ms for this case. Before `close()`, wait for a
  moment with no claim in flight:
  `let seen = worker.claimsIssued`, then `eventually("a claim returned") {
  worker.claimsReturned > seen && worker.claimsReturned ==
  worker.claimsIssued }`, then close at once. The next claim is about 500 ms
  away. Raise the limit of `eventually("three failed claims were logged")`
  to 45 s, with a comment: if a claim is in flight at `close()` after all,
  the driver fails it after 30 s, and the test must pass then too. The rest
  of the test is unchanged. This is not a regression: the test asserts the
  same things, and the longer limit only covers a wait the driver imposes.
  Prototype result: 12 passes in 12 runs of the whole target, about 3 s
  each; before the change, 2 failures in 3.
- **New: `stopGivesUpOnAJobThatNeverReturns`.** Deterministic. Timings:
  grace 200 ms, margin 600 ms. Enqueue a stubborn `GatedJob`, start, wait
  until it is in flight. Run `asyncShutdown()` in a `Task` and wait for it
  with `eventually`, so an unbounded `stop()` is a recorded issue and not a
  hung run; on that path open the gate before leaving. Assert:
  - shutdown returned while the gate was still closed;
  - elapsed time is at least 800 ms (kills "grace only" and "margin only");
  - exactly one `.error` line contains `the worker did not stop within`;
  - the stored job is `ready`, `attempts` 0, no `claim` (the release was
    written before the worker gave up).

  Then open the gate and wait for `gate(token).inFlight == 0` before the
  helper drops the database. Prototype: shutdown took 0.504 s with a 500 ms
  limit and logged one line.
- **New: `stopIsBoundedWhenTheConnectionDropsMidDrain`.** The real fault.
  In rounds, up to 40, stopping at the first hit: enqueue 300
  `RecordingJob`s, start, wait until five have run, close the app's
  database, shut down, and look for the worker's give-up line. Every round
  must return from shutdown. After the loop, require at least one hit.
  Prototype: 8 hits in 15 rounds; a hit took 0.50 to 0.54 s with a 500 ms
  limit, a miss under 2 ms. Forty rounds without a hit has a probability
  near 10⁻¹¹ at that rate.
- **Changed by #322**: see below.

**`QueueSchedulerTests`**:

- **New: `schedulerStopIsBoundedWhenTheConnectionDropsMidPass`.** The setup
  of `shutdownNeverSplitsClaimFromEnqueue` (40 weekly schedules, all due),
  with a short margin (300 ms). When the first job appears, close the app's
  database and shut down. Rounds up to 40, stopping at the first hit; every
  round must return; require at least one line containing `the recurring
  scheduler did not stop within`. Prototype: 5 hits in 15 rounds.
- The comment at line 343 says a closed connection makes "shutdown hang".
  Change it to the reason that still holds: the test needs the server to
  refuse and then accept again, and a closed database never comes back.

**`QueueRecurringTests`**: the comment at line 52 ("can hang (#329)")
becomes "is failed only after the driver's 30 s timeout".

**`QueueRegistryTests`**: beside lines 67-68, add
`#expect(queue.timings.shutdownMargin == .seconds(2))`.

**Failure mode of the two driver-hang cases.** If the bound regresses, these
two hang; they cannot unstick a driver call. `.timeLimit` cannot break the
hang either. That is why every command in this plan runs under `timeout`.
The deterministic stubborn-job case fails without hanging and covers the
same code in `stop()`.

**Mutants to run by hand** (suite-filtered, one at a time):

| Mutant | Killed by |
|---|---|
| `stop()` awaits `task.value` again | `stopGivesUpOnAJobThatNeverReturns` (recorded issue) |
| limit is the grace alone, or the margin alone | the 800 ms lower bound |
| the give-up line is not logged | the log assertions |
| the once-guard resumes unconditionally | `StopLimitTests`, late finish (trap) |
| scheduler `stop()` unbounded | the scheduler case (hangs; `timeout` 124) |
| the watcher does not cancel the timer | **nothing** — no behaviour differs; accepted |
| `claimsReturned` never incremented | the unreachable-database case times out at "a claim returned" |

Existing cases that pass unchanged, and why: `shutdownLeavesNoOrphanedClaim`
holds a stubborn job past the grace, but `withServingApps` leaves the margin
at its 2 s default and the test opens the gate within milliseconds; if a
loaded machine lets the limit pass first, `shutdown.value` still returns and
none of its assertions depends on which happened. The planner's prototype
passed the whole target with the bound in place, apart from the
unreachable-database case described above.

### #322

- `idleWorkerClaimsOncePerPollInterval` as rewritten in step 14.
  - A worker that stops polling while idle never reaches three claims:
    `eventually` records an issue after 10 s. (Second criterion.)
  - A worker that claims without waiting reaches three claims in
    milliseconds and fails the upper bound, as before.
  - A poll interval cut in half reaches three claims at 200 ms and fails
    the upper bound (3 > 2). The old test also caught this.
- `shutdownLetsRunningJobFinish` as changed in step 15.
- The 20-run loop under load in step 16.

## Non-Goals

- **No deadline around individual driver calls** (claim, heartbeat, release,
  outcome writes), and no change to how the loop reacts to a slow claim. A
  worker cut off mid-claim still issues no claim for up to 30 s; that is
  recorded in `docs/demos/m3/queue-claiming/README.md` and is not this
  issue.
- **Do not shield the claim from `group.cancelAll()`** so that its driver
  timeout survives. It would let an abandoned loop end after 30 s instead of
  never, which matters to nothing: `serve` exits, and tests end.
- **Do not change the order in `shutdownAsync`** or run the two stops
  concurrently.
- **Do not cancel the loop task** when `stop()` gives up.
- **No change to `Database.close()`** or anything in `Sources/CumulusData`.
  Failing the in-flight queries on close needs `MongoConnection.context`,
  which is internal to the driver.
- **No MongoKitten fork, pin change or new dependency.** No workaround that
  reaches into the driver's internals.
- **No change to the public queue API** (`enqueue`, `jobs`, `recurring`,
  `concurrency`, `pollInterval`). #300 builds on it in parallel.
- **No change to `shutdownGrace` (8 s), the generated `stop_grace_period`
  (15 s), `DevRunner.gracePeriod`, or the generated README.** They already
  cover the 12 s worst case.
- **No edit to `Tests/CumulusCLITests`.** Its two pins use a literal
  `+ .seconds(2)`. Replacing the literal with `shutdownMargin`, and raising
  the requirement to the 12 s worst case, is a follow-up (see Risks).
- **No edit to `docs/demos/m3/queue-claiming/`.** It is a dated transcript
  of #305's run and names #329 as open at that time.
- **No injected clock for the poll timer** (#322 allows it as an
  alternative; `eventually` is enough, and #322 puts the worker loop out of
  scope).
- **No general rework of timing in the queue tests.** A sibling session saw
  several `QueueSchedulerTests` waits fail under heavy load during
  `bin/check`. That file has no wall-clock upper bound; its waits are
  `eventually` with the 10 s default, and its one sleep (line 278) is a
  negative check that load cannot fail. If they fail again, file a
  follow-up to raise `eventually`'s default limit, with the failing lines.
  Do not raise it here.
- **Do not file the upstream issue.** Draft it; the owner files it.
- **No new ADR file and no `docs/adr/README.md` change**, unless the owner
  asks for an `extends` record at the plan gate.

## Risks

- **The first criterion needs both halves.** Bounding `stop()` without the
  test change turns a hang into a failure (measured, 2 runs in 3 under
  load). Do not ship one without the other.
- **The 45 s backstop leans on the driver's default `queryTimeout` (30 s).**
  A driver bump that changes it changes the worst-case time of that test.
- **The two driver-hang cases are probabilistic.** They loop until the
  fault is hit. On a much faster or slower machine the hit rate will
  differ; 40 rounds leaves a wide margin at the measured rates (8/15 and
  5/15). If a run reports no hit, raise the job or schedule count before
  raising the round count.
- **A leaked loop can log after shutdown.** If a stuck call returns late,
  the loop's release or outcome write fails on the closed database and logs
  an error. In tests the line lands in that app's own `QueueLogs`, which no
  later test reads.
- **The CLI pins understate the need.** `DevRunnerTests` and
  `NewCommandTests` require the stop timeout to be at least grace + 2 s
  (10 s). The true worst case becomes 12 s. Both are met by 15 s today, but
  the pins would not catch a stop timeout lowered to 11 s. Follow-up issue,
  outside this work's directories.
- **ADR amendment form.** `docs/adr/README.md` says accepted records are not
  edited. This plan edits 0040 in place with dated notes, as #294 did and
  as #335 requires. The owner may prefer an `extends` record.
- **`stop()`'s contract changes** from "returns when every job has
  returned" to "returns by the limit". Anything that relied on a job having
  returned after shutdown would break. A search found no such reliance in
  `Sources/` or in the queue tests; `shutdownLeavesNoOrphanedClaim` is the
  nearest and is analysed above.
- **The third criterion closes only when the owner files the report.** If
  that is not done by merge time, leave #329's third box unticked and say
  so in the PR, rather than tick the ledger line early.
- **Linux is unprobed for this change.** Nothing in it is
  platform-specific, but the prototype ran on macOS only.
- **The upstream master has the same code** (checked 2026-12-09:
  `Connection.swift` and `Cluster.swift` on `master` match 7.16.3 at the
  cited lines). An unauthenticated search of the upstream tracker for
  "cancellation timeout" returned nothing; the owner should look again
  before filing.

## Complexity Assessment

**medium** — agrees with the label. The source change is small (one new
40-line file, about 25 changed lines in two others, no loop logic), and a
prototype of it compiled and behaved as planned. What makes it more than
low is the reasoning the tests must carry: a fault that can only be hit by
racing a real connection close, a test whose failure mode is a hang, and an
ADR amendment that changes what `stop()` promises. #335 and #322 are low on
their own.

---

## Review fixes (round 2, approved 2026-12-09)

The PR #344 review had no Blocking findings and four Should Fix items. The owner approved fixing all four on this branch as **one commit**: "Address #344's review: queue's share of shutdown, give-up line, follow-ups". Its body names M3, #329 and the review.

1. **The 12 s is the queue's share, not the process's.** Reword these three places:
   - `docs/adr/0040-queue.md` §7, the "Shutdown is bounded" bullet (around line 371-375, "so the process can exit: 12 seconds at worst").
   - `Sources/CumulusQueue/QueueWorker.swift` `stop()` doc comment (around line 120-122, "12 s, under the 15 s the generated app gives").
   - `Sources/CumulusQueue/QueueBootHandler.swift` doc comment (around line 25).

   Each should say that 12 s is the queue's share of shutdown. Vapor's HTTP server stop runs after the lifecycle handlers and can add up to its `shutdownTimeout` (10 s by default) while requests are in flight. #345 tracks the generated app's total stop budget. In the ADR, append this to the existing dated 2026-12-09 #329 note; do not add a new section.
2. **The worker's give-up log line** in `QueueWorker.stop()` (around line 134-139) must cover both ways the limit is reached:
   - **A job ignores cancellation.** Its claim was already released at grace expiry, so another worker can claim it while it is still running in this process. No attempt is counted.
   - **A MongoDB call has not returned.** A claim or release may not have been written. A job this process still holds runs again after its lease expires, with that attempt counted.

   Keep the line to one log statement, starting "queue: the worker did not stop within \(stopLimit)". If a test pins the old wording, update the test. `stopGivesUpOnAJobThatNeverReturns` and the close-mid-flight tests check for "did not stop within". Do not change behaviour.
3. **Follow-ups filed by the orchestrator:**
   - #345: the generated app's stop budget misses Vapor's HTTP server stop and the queue's 12 s worst case. It covers the CLI pins, `compose.yaml:44` and the ADR's "grace plus a margin".
   - #346: report the MongoKitten defects upstream.

   In `docs/issues/m3/README.md`:
   - Add an unticked box for each, right after the #329 line.
   - Change #329's note from "the upstream MongoKitten report is pending, the owner files it after merge" to "the upstream report is #346".
   - Ledger format: `- [ ] #345 — Gap: … (follow-up found reviewing #344)`.
4. **`Closes #329` stays.** #346 now tracks the remaining criterion, so #329 can close on merge. The orchestrator edits the PR body; the implementer does nothing here.

**Nit:** commit the modified files under `.claude/agent-memory/` (issue-planner and issue-reviewer) in the same commit.

Not in scope: anything in `Sources/cumulus`, `Tests/CumulusCLITests` or `compose.yaml` (#345 covers those).

## Appendix: upstream report draft (for the owner to file)

Repository: `orlandos-nl/MongoKitten`. Seen in 7.16.3; `master` had the same
code on 2026-12-09. No project details are needed in the report.

**Title:** A cancelled task loses its query timeout, and
`MongoCluster.disconnect()` leaves in-flight queries pending

**Body:**

> Two things combine to make a query wait forever.
>
> **1. Cancelling the calling task removes the query timeout.**
> `MongoConnection.executeMessage` (`Sources/MongoClient/Connection.swift`,
> the `withThrowingTaskGroup` at the end of the function) adds a child that
> sleeps for `queryTimeout` and then calls `promise.fail(...)`. The group's
> body awaits `promise.futureResult.get()`, which does not observe
> cancellation. If the calling task is cancelled, the child's `Task.sleep`
> throws `CancellationError` and the child ends before it reaches
> `promise.fail`. From then on only a reply can complete the promise. If
> none comes, the call never returns.
>
> **2. `MongoCluster.disconnect()` does not fail queries in flight.**
> `disconnect()` sets `self.pool = []` and then closes each connection. The
> `closeFuture` callback registered in `makeConnection` calls
> `remove(connection:error:)`, which looks the connection up in the pool.
> The pool is already empty, so `cancelQueries` is never called for it. A
> query in flight on that connection stays pending until its query timeout.
>
> **Reproduction** (7.16.3, Swift 6, macOS, a local standalone mongod):
> insert one document, start
> `collection.findOne(["$where": "sleep(4000) || true"])` in a `Task`, and
> after 500 ms do one of the following.
>
> | Action | Result |
> |---|---|
> | nothing | returns after 4 s |
> | cancel the task | returns after 4 s |
> | `await cluster.disconnect()` | throws `queryTimeout` after 30.0 s |
> | `await cluster.disconnect()`, then cancel the task | has not returned after 75 s |
>
> **Expected:** `disconnect()` fails in-flight queries with
> `connectionClosed` straight away, and a cancelled query still ends by its
> timeout (or fails with `CancellationError`).
>
> **Possible fixes:** in `disconnect()`, call
> `await connection.context.cancelQueries(MongoError(.queryFailure, reason:
> .connectionClosed))` for each connection it closes (or fail pending
> queries from the channel's inactive event). In `executeMessage`, fail the
> promise when the timeout child is cancelled, or wrap the wait in
> `withTaskCancellationHandler`.
>
> We hit this in a worker that cancels its outstanding work at shutdown: a
> query that was in flight when the connection closed kept the shutdown
> waiting indefinitely.
