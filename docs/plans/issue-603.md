# Issue #603: Queue: a shutdown mid-pass may leave a scheduled job both run and still recorded

Planned 2026-12-18 against `origin/master` 9133460f. Everything below was
read from source; nothing was built or run at the planning stage (the
machine is shared). Step 1 of the order of operations is the run that
confirms it, and it has a stop condition.

## Understanding

`QueueSchedulerTests.shutdownNeverSplitsClaimFromEnqueue`
(`Tests/CumulusQueueTests/QueueSchedulerTests.swift:291-329`; the issue's
line 285 has drifted) failed once under load with
`runs + jobs == moved + 1`: one scheduled job was in the test's run journal
and still had a `cumulus_jobs` record. The issue asks whether that is (a) a
test accounting gap or (b) a real chance of a second run, and for the
matching fix.

### The code path

Test timings (`withServingApps`, `QueueTestSupport.swift:135-138`): poll
20 ms, heartbeat 50 ms, **grace 200 ms**, margin 2 s (the default),
concurrency 3 (the default), a `TestClock` fixed at `t0`.

1. The startup pass (`JobQueue.runDueSchedules`, `RecurringScheduler.swift`)
   walks 40 due schedules in order: claim the tick (`RecurringStore.claim`,
   `moved` + 1), then insert the job (`jobs` + 1).
2. The worker loop (`WorkerLoop.run`, `QueueWorker.swift:204`) claims a
   record (`JobStore.claim`: `state: running`, `availableAt: now + 60 s`,
   fresh `claim`, `attempts + 1`) and starts it (`start`, line 327), which
   registers it in `WorkerState.running`.
3. `JobRunner.runReporting` (`JobRunner.swift:126`), with supervision:
   - `performWithHeartbeat` (line 222): `perform` runs beside a heartbeat
     task. `RecordingJob.perform` is `record(token, job)`
     (`QueueTestSupport.swift:274`): **a driver read**
     (`JobRecord.count`), then the journal append. That append is the
     test's `runs` increment.
   - after `perform`: `group.cancelAll()` and `waitForAll()` on the
     heartbeat. A heartbeat write in flight is waited for.
   - `supervision.stillHeld()` (line 173): removes the job from
     `WorkerState.running`. `false` means the worker already released the
     claim; the runner returns `.released` and **writes nothing**.
   - otherwise `store.succeed` (line 189): `deleteOne { _id, claim }`.
4. The job's task returns `.jobFinished`; the loop counts it down.
5. `asyncShutdown()` runs `QueueBootHandler.shutdownAsync`: the
   scheduler's `stop()` first (waits for the pass in flight, at most the
   2 s margin), then the worker's `stop()`, then Vapor closes the Mongo
   pool (`DatabaseConfiguration.swift:102-104`).
6. The worker's `stop()`: the loop stops claiming and, with jobs running,
   starts the grace timer (line 298). At `.graceExpired`
   `releaseRunningJobs` (line 362) empties `WorkerState.running`, calls
   `group.cancelAll()`, and writes `JobStore.release` for each job taken
   (`state: ready`, `availableAt: now`, `$unset claim`, `attempts - 1`),
   logging the warning `… still running at shutdown: cancelled, and
   released to run again without using an attempt` with `job.id` in the
   metadata. The loop then keeps waiting for the jobs' tasks. `stop()`
   returns when the loop ends or at grace + margin (2.2 s here), logging
   `the worker did not stop within` when it gives up.

### The interleaving that gives `runs + jobs == moved + 1`

Once `stop()` has returned normally nothing is running, so the three
numbers are static and the surplus must be one job that journaled and
whose record survives. Three paths give that sign. None is the issue's
form of (a).

- **W1, the likely one: the grace ends while the job is inside `perform`.**
  The job's driver read is still in flight 200 ms after the worker's stop
  began. The worker takes it out of `running`, cancels it and releases it.
  A MongoKitten call is not interrupted by cancellation (probed for #305
  and #329, recorded in ADR 0040 §7), so the read returns, the journal
  gets its entry, `stillHeld()` is `false`, and the runner writes nothing.
  Result: one run journaled, and the record still stored as `ready`,
  `attempts` 0, no `claim`.
- **W2: the grace ends after `perform` returned, during the heartbeat
  stop.** Same outcome. Here the job was not even cancelled mid-body: it
  ran over 50 ms, a heartbeat write was in flight, and the release landed
  in the wait at `waitForAll()`.
- **D: `stop()` gives up.** A job past `stillHeld()` whose delete, or a
  release write, has not returned 2.2 s after the stop began. `stop()`
  logs its error and returns, the pool closes, the write is lost or lands
  late. The record is still `running` with its `claim`, or is deleted a
  moment after the test counted it.

W1 and W2 need a 200 ms stall of one small read on a loaded machine; D
needs 2.2 s. The failure was at load about 8, in two consecutive rounds,
which fits one burst of slow replies. The one-off failure logged nothing,
so which of W1, W2 or D it was cannot be recovered; the verdict is the
same for all three.

Paths ruled out by reading:

- **The issue's (a) as written** (the job finished and its delete was
  still in flight when shutdown returned): `stop()` returns only when the
  loop has seen `.jobFinished` for every job, and a job's task returns
  only after `store.succeed` has returned. A delete in flight holds
  `stop()` open. It can be cut only at the stop limit, which is path D.
- A job run twice in one process: the worker claims nothing once it is
  stopping, and a claim that returns after the stop began is released
  unrun (`release(_:)`, line 392).
- A superseded claim: the clock is fixed, so a lease never expires.
- The scheduler giving up on a pass (2 s margin) leaves a tick claimed
  without its job: `moved` is the larger side, the opposite sign.
- A tick enqueued twice needs a driver error (ADR 0040 §6).

### Verdict

**(b), but not a defect: this is the at-least-once delivery ADR 0040
already decided (§4, and §7's "Jobs still running are cancelled and their
claims released"), and the test's invariant is stricter than that
guarantee.** What a later worker does with the surviving record decides
it:

| Path | Stored record | What the next worker does |
|---|---|---|
| W1, W2 | `state: ready`, `availableAt` = the release instant, no `claim`, the attempt taken back | Claims it at once: on the next boot, or in another serving process straight away, even while the body is still finishing here. It runs again as attempt 1. |
| D | `state: running`, `claim` set, `availableAt` = the claim or last heartbeat + 60 s, the attempt counted | Claims it when the lease expires and runs it again as the next attempt ("what a kill loses", ADR 0040 §7). |

So the job really does run a second time. With production timings the
grace is 8 s, so W1 needs a job still in `perform` 8 s after SIGTERM that
then completes instead of throwing `CancellationError`; W2 needs the
grace to end inside the few milliseconds of a heartbeat write. The test
hits W1 often enough to see because its grace is 200 ms and its job's
body is one uninterruptible driver read.

The docs do not say this plainly today. `Job`'s doc comment lists when a
job runs again and says a job that ignores cancellation has its
"half-done work" run again; it does not say that a job which *completes*
after the grace also runs again. `Recurring` and `QueueWorker` say
nothing about it. The acceptance criteria's (b) arm asks for exactly
that: documentation on `Recurring` and `QueueWorker` and a test that
pins it.

Planned against the (b) arm's second option: **document and pin; no
change to the worker, the runner or the claim.** The existing test is
rewritten to count jobs by identity, so it still fails when a tick
produces two jobs, and is stricter than before per schedule.

Confidence in the verdict: high from the code (about 85 %), not yet
confirmed by a run. Step 1 confirms it with delayed-write mutants and
stops the work if they disagree.

## Milestone

M5 (epic #22). The Prose needs: recurring jobs (`PublishScheduledPostsJob`
every minute, the weekly and monthly digests, M5's daily Stripe sync) run
through `Recurring` and `QueueWorker` shutdown on every deploy, so what a
deploy can run twice has to be stated; and the M5 gate (`bin/check`) must
not fail by chance under the parallel-session load, which is how
cumulus#601 found this.

## ADR Coverage

No new API surface. ADR 0040 (`docs/adr/0040-queue.md`) covers the
behaviour: §4 (at-least-once, every job idempotent), §6 (one job per
tick) and §7 (the grace, the release, the bounded stop). No guarantee
changes, so no new record and no `/design-api`. One dated in-place note
is added to §7's Shutdown bullet, in the form that section already
carries (`*Amended YYYY-MM-DD (#N): …*`), because §7 says the claims are
released and never says the released job may already have done its work.

## Files to Touch

- `Tests/CumulusQueueTests/QueueSchedulerTests.swift` — rewrite
  `shutdownNeverSplitsClaimFromEnqueue` to count jobs by id per schedule
  and to account for a released job explicitly; add a file-private
  `TickJob` and its journal; add `import Synchronization`; add the
  deterministic test that pins "ran, still recorded, runs again".
- `Sources/CumulusQueue/QueueWorker.swift` — doc comments only: the
  `QueueWorker` type comment and `stop()` say that a job released at the
  end of the grace may have finished, and what the stored record then
  looks like.
- `Sources/CumulusQueue/Recurring.swift` — doc comment only: the
  `Recurring` type comment says a tick enqueues one job and that job is
  delivered at-least-once like any other, naming the shutdown case.
- `Sources/CumulusQueue/Job.swift` — doc comment only: one clause in the
  "Delivery is at-least-once" paragraph, since `Job` is the comment an
  app developer reads and the other two point at it.
- `docs/adr/0040-queue.md` — one dated `*Amended …*` note at the end of
  §7's Shutdown bullet. Nothing else in the file moves.
- `docs/issues/m5/README.md` — tick `#603` (line 469) and tick `#593`
  (line 539; closed, never ticked).
- `docs/plans/issue-603.md` — this plan.

No file under `Sources/` changes behaviour. `QueueTestSupport.swift` is
not edited (other suites share it).

## Order of Operations

Run every `swift build` and `swift test` below through the gate wrapper,
`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label>
<command>`, with `CUMULUS_TEST_MONGO_URL` pointing at a private Mongo
(Test Strategy has the commands). Mutants are local edits: never
committed, each reverted with `git checkout -- <file>` before the next,
and `git status` shows no `Sources/` change before step 2.

1. **Reproduce on the unmodified test, and check the diagnosis.** Apply
   the mutants in Test Strategy's table one at a time against master's
   test and record what each round reports. To see which path a round
   took, add (locally) the counts of the `released to run again` warning
   and the `the worker did not stop within` error to the `#expect`
   comment.
   **Stop condition:** if a round shows `runs + jobs > moved` with
   neither log line, or mutant M3a (a 400 ms delay before the success
   delete) makes the test fail, the diagnosis above is wrong. Stop, write
   what was seen in the issue, and do not continue with this plan.
2. **Add `TickJob` and its journal** to `QueueSchedulerTests.swift`
   (file-private, beside the helpers at the top):
   - `struct TickJob: Job { var token: String; var slot: String }`.
     `perform` reads `job.logger[metadataKey: "job.id"]` (the runner sets
     it; throw a small error if it is absent), runs the same driver read
     `RecordingJob` does (`_ = try await JobRecord.count(on: job.db)`, so
     the body keeps the shape that exposed the problem), then appends
     `(id, slot)` to a file-private
     `Mutex<[String: [TickRun]]>` keyed by `token`.
   - `slot` is a `String` (`"\(index)"`), read back from a stored record
     as `payload["slot"] as? String`; an integer's BSON width is not
     worth pinning here.
3. **Rewrite `shutdownNeverSplitsClaimFromEnqueue`.** Keep the name, the
   display name, 10 rounds, 40 schedules seeded with `old`, the busy
   poll, and `#expect(moved >= 1)`. Change:
   - schedules are `Recurring.weekly(on:hour:TickJob(token: token, slot:
     "\(index)"))`; the poll loop reads the new journal;
   - `configure` also sets `timings` to the suite's values with
     `shutdownMargin: .seconds(30)`, so neither `stop()` gives up under
     load (the #583 precedent raised a margin for the same reason). After
     `asyncShutdown()`, `#expect` that no error line contains `did not
     stop within`. A round where a stop gave up is outside the invariant
     by ADR 0040 §7, and must fail loudly instead of being miscounted;
   - after shutdown read: the recurring documents, the raw
     `cumulus_jobs` documents, the journal, and the ids in the metadata
     of the warnings containing `released to run again without using an
     attempt`;
   - per schedule `index`: `ids` = the ids of stored records whose
     payload `slot` is that index, united with the ids journaled for that
     slot. `#expect(ids.count == (moved ? 1 : 0))`. **This is the check
     that fails when a tick produces two jobs**, and when a claimed tick
     has no job. It is per schedule, so two jobs for one tick and none
     for another no longer cancel out, as they could in the old sum;
   - no id is journaled twice;
   - every id that is both journaled and stored must be in the released
     ids, and its record must be `state: ready`, `attempts` 0, no
     `claim`. Anything else that ran and is still stored fails the test,
     with the record's state in the comment;
   - replace the test's leading comment with three lines saying why a
     run-and-stored job is allowed only with its release warning, citing
     ADR 0040 §7 and #603.
4. **Add the pin**, in the Shutdown section:
   `@Test("a scheduled job still running when the grace ends has run, is
   released, and runs again")`, `func
   scheduledJobReleasedAtShutdownRunsAgain()`.
   - `withServingApps(2, jobs: [], recurring: [.everyMinute(GatedJob(token:
     token, stubborn: true))])`, a shared `TestClock`, timings as in step
     3 (grace 200 ms, margin 30 s). Seed the schedule's document with
     `old` so the startup pass enqueues. `defer { openGateForAll(token) }`
     first in the body, so no failure path waits out the margin.
   - Start `apps[0]` only. Wait for `gate(token).inFlight == 1`.
   - `let shutdown = Task { try await apps[0].app.asyncShutdown() }`.
     Wait (60 s ceiling) for the `released to run again without using an
     attempt` warning, then `openGateForAll(token)` and
     `try await shutdown.value`.
   - Expect: `gate(token).finished == 1` (the body ran to completion;
     `finished` is set before any driver call, so this does not depend on
     a read surviving cancellation); exactly one stored record, `ready`,
     `attempts` 0, no `claim`, its id the one in the warning's metadata;
     `lastRunAt` moved; no `did not stop within` error.
   - Start `apps[1]`. Wait for `gate(token).finished == 2` and
     `JobRecord.count == 0`. Expect `lastRunAt` unchanged (the second
     run came from the stored record, not from a second enqueue), then
     shut `apps[1]` down.
5. **Doc comments** (wording to keep; adjust only for line length):
   - `Job.swift`, in "Delivery is at-least-once": add "or when shutdown's
     grace ends while `perform` is still running, even if `perform` then
     finishes its work" to the list of when a job runs again.
   - `Recurring.swift`, a paragraph before the Rails analogue: each tick
     enqueues one job, across processes (ADR 0040 §6); that job is then
     delivered at-least-once like any other (see `Job`). In particular a
     scheduled job still in `perform` when shutdown's 8-second grace ends
     is put back and runs again on the next boot, whether or not it
     finished. Extend the Rails analogue sentence: Solid Queue's
     recurring tasks are at-least-once on a crash in the same way.
   - `QueueWorker.swift`, the type comment and `stop()`: a job released
     at the end of the grace may already have returned from `perform`
     (the release can land while its heartbeat is being stopped) or may
     finish after the cancellation (a driver call is not interrupted).
     Its record is then `ready`, unclaimed, the attempt taken back, and
     the next claim runs it again. A job that returns inside the grace
     has its outcome written before `stop()` returns.
6. **ADR 0040 §7**: append to the Shutdown bullet, after the #345 note,
   dated the day the PR is opened:
   `*Amended <date> (#603): a job released when the grace ends may
   already have finished its work, or may finish it after the
   cancellation, since a driver call is not interrupted. It has then run
   and is stored `ready`, and the next claim runs it again. That is
   decision 4's at-least-once, not a new loss.
   `QueueSchedulerTests.scheduledJobReleasedAtShutdownRunsAgain` pins
   it.*`
7. **Re-run the mutants** against the new tests (Test Strategy), then the
   50-run loop, then `swift format lint`, then `bin/check`.
8. **Ledger and record.** Tick #603 and #593 in
   `docs/issues/m5/README.md`. Post to issue #603 (or hand the text to
   whoever posts): the mutant table with results, the verdict, and the
   50-run result. Put the same three in the PR body, with the `bin/check`
   result.

## Test Strategy

**Suites.** Swift Testing, real MongoDB, in
`Tests/CumulusQueueTests/QueueSchedulerTests.swift` (suite `Queue
scheduler`, type `QueueSchedulerTests`):

- `shutdownNeverSplitsClaimFromEnqueue` — changed. Not a regression: the
  old sum `moved == runs + jobs` denied a case ADR 0040 §7 allows. The
  new check is stricter everywhere else (per schedule, by job id) and
  allows a run-and-stored job only when the worker logged its release
  and the record has the released shape.
- `scheduledJobReleasedAtShutdownRunsAgain` — new; the pin the
  acceptance criteria ask for, and the proof that the allowed branch in
  the test above is a real state and not dead code.

No golden, generator or CLI test is affected. No log line is added or
changed, so `NewCommandTests.readmeSaysWhereJobsRun` is untouched.
`QueueWorkerTests.shutdownLeavesNoOrphanedClaim` already shows the same
state for an enqueued job (its stubborn job finishes after the release
and all three records remain); leave it as it is.

**Private Mongo and the wrapper.**

```sh
docker run -d --name mongo-603 --memory 4g -p 127.0.0.1:27603:27017 mongo:8
export CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:27603/cumulus_test
GATE=/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh
"$GATE" issue-603-build swift build --build-tests
```

Remove the container when done (`docker rm -f mongo-603`). The first
filtered run must report the expected number of tests run; `--filter`
matches identifiers, so if it reports 0, correct the spelling before
trusting any result.

**Mutants (local only).** `DELAY(ms)` is
`await Task.detached { try? await Task.sleep(for: .milliseconds(ms)) }.value`
— detached, because a plain `Task.sleep` returns at once in a cancelled
task. Run each with
`"$GATE" issue-603-mutant timeout 300 swift test --filter QueueSchedulerTests/shutdownNeverSplitsClaimFromEnqueue`.

| | Edit | Old test (step 1) | New tests (step 7) |
|---|---|---|---|
| M1 | `QueueTestSupport.swift` `record(_:_:)`: `DELAY(400)` before the `count` (step 7: the same line in `TickJob.perform`) | fails most rounds, `runs + jobs == moved + k`, k 1 to 3, with k release warnings (path W1) | passes; at least one round has a run-and-stored job with its warning |
| M2 | `JobRunner.performWithHeartbeat`: `DELAY(400)` after `timedPerform` returns, before `group.cancelAll()` | fails as M1 (path W2: `perform` returned uncancelled) | passes, as M1 |
| M3a | `JobRunner.runReporting`: `DELAY(400)` before `store.succeed` | **passes**: a delete in flight holds `stop()` open, so the issue's (a) form does not occur | passes |
| M3b | the same with `DELAY(3000)` | fails with the `the worker did not stop within` error and `running` records (path D). If the 1-minute limit is hit first, cut the rounds to 3 locally | passes: the 30 s margin outlasts the delay (cut the rounds to 3 locally for time) |
| M4 | `RecurringScheduler.swift`, the private `enqueue(_:tick:at:on:)`: repeat the `try await enqueue(schedule.job, …)` line | fails | **fails**, on `ids.count == 1`, in every round. This is the proof for "still fails if one tick produces two jobs" |
| M5 | new test only: call `openGateForAll(token)` before starting the shutdown task | — | the pin fails: the job finishes inside the grace and is deleted, so no release warning comes (use a 5 s ceiling on that wait for this run). The pin depends on the release, not on timing luck |

Record each cell's outcome in the issue. M1 and M2 are the deterministic
reproduction the first acceptance criterion asks for.

**50 consecutive runs**, at the gate's normal load (no mutant, whatever
else is running through the wrapper), bounded by the count and a per-run
`timeout`:

```sh
OUT=$(mktemp -d)
"$GATE" issue-603-loop sh -c '
  i=0
  while [ $i -lt 50 ]; do
    i=$((i+1))
    timeout 300 swift test --skip-build \
      --filter "QueueSchedulerTests/(shutdownNeverSplitsClaimFromEnqueue|scheduledJobReleasedAtShutdownRunsAgain)" \
      > "'"$OUT"'/run-$i.log" 2>&1 || { echo "FAILED at run $i"; exit 1; }
  done
  echo "50/50 passed"'
```

Exit 124 from `timeout` is a hang, not a pass. Record "50/50", the load
average during the loop, and how many rounds across the logs took the
released branch (zero is an acceptable answer at normal load; M1 and M2
are what exercise it). One failure ends the loop and reopens the
diagnosis; do not rerun until green.

**Gate.** `swift format lint`, then `bin/check` through the wrapper, with
the result in the PR body. The CLI generator is untouched, so
`CUMULUS_GENERATOR_BUILD=1` is not needed. No Linux-only surface changes;
`bin/linux-check` is optional.

## Non-Goals

- **No change to `QueueWorker`, `JobRunner`, `JobStore`, the scheduler or
  the claim.** In particular, do not make a job that returned successfully
  after its release delete its own record, and do not move
  `stillHeld()` ahead of the heartbeat stop to close W2. Both narrow the
  second-run window, both change ADR 0040 §7's release (a delete racing
  another process's claim of the released record), and neither is needed
  for the acceptance criteria. If the owner wants the window narrowed,
  that is a follow-up issue with its own ADR note.
- Do not lengthen the grace or the margin in `WorkerTimings`' defaults.
  The 30 s margin is set in these two tests only.
- Do not raise the test's grace to make W1 rarer. The test must be right
  when it happens, not lucky.
- Do not skip or tolerate a round where a `stop()` gave up; it fails.
- Do not edit `QueueTestSupport.swift`, `RecordingJob`, or other suites'
  shutdown tests, and do not touch the other scheduler timing flakes
  (#592 was handled in cumulus#601).
- Do not add a log line, a public API, or a new ADR record. Do not edit
  ADR 0040 beyond the one appended note, and leave the
  cumulus-conventions skill alone (its queue paragraph is already
  accurate).
- Do not commit a mutant, a diagnostic `print`, or a reduced round count.

## Risks

- **The diagnosis is from reading.** The one-off failure left no logs.
  Step 1's stop condition is the guard; if M1 and M2 do not reproduce
  `+k` with release warnings, the plan does not apply.
- **A driver read surviving cancellation** is what makes W1 journal the
  run. It was probed for #305 and #329 on MongoKitten 7.16.3; a driver
  bump could change it. The pin does not depend on it (it reads
  `gate(token).finished`); M1's expected result does.
- **`job.logger[metadataKey: "job.id"]`** is set by
  `JobRunner.runReporting` and carried by the test's `QueueLogHandler`.
  If a future runner stops setting it, `TickJob` throws and the test
  fails with that message, which is the wanted outcome.
- **Time limit.** The suite has `.timeLimit(.minutes(1))` per test. With a
  30 s margin a hung driver call (#329) ends the test at the limit
  instead of at 2 s; that is a failure either way. The pin holds a job
  for the length of one release write, well inside the limit, but a
  loaded startup has taken over 10 s (#592).
- **A release that fails or matches nothing** (a real MongoDB error
  during the loop) leaves a run-and-stored job without the warning, and
  the test fails. That is correct, and it would be a different report
  from this one.
- **The issue's wording.** Its (a) and (b) do not fit cleanly: the
  finding is "(b) by design". The issue comment should say so in those
  words so the criteria can be ticked against the (b) arm.
- `docs/adr/README.md` says records are never edited; ADR 0040 already
  carries in-place dated notes (§6, §7, §10, §11), and the brief for this issue asks
  for a dated amendment. Named here so the reviewer does not read the
  note as a breach.

## Complexity Assessment

medium — the label says `complexity:high`, which fits the diagnosis but
not the change: no product code changes, one test is rewritten, one is
added, and four files get doc or ADR text. It becomes high only if step
1's stop condition fires and the cause is something this plan has not
found.

## Amendment 2026-12-18 — review fixes (owner-approved)

The review of #613 found no blocking issues. The owner approved fixing
two of its non-blocking points in this PR:

1. **`QueueWorker` doc comments** (the type comment and `stop()`):
   replace "A job that returns inside the grace has its outcome written
   before `stop()` returns" with wording that does not contradict the
   W2 case: "A job whose runner reaches its outcome write before the
   grace ends has that write finished before `stop()` returns normally."
   Keep the rest of each paragraph. Doc comments only; no behaviour
   change.
2. **`shutdownNeverSplitsClaimFromEnqueue` accounts for every stored
   record.** Add one expectation that the number of stored records
   attributed to a schedule slot equals the total number of stored
   records, so a record with no readable `slot` or a non-`ObjectID`
   `_id` fails the test instead of being left out.

Verification: lint the touched files and run `QueueSchedulerTests`
through the gate on the private Mongo. Then the orchestrator reruns
macOS `bin/check`, the `CUMULUS_GENERATOR_BUILD=1` CLI tests and Linux
`bin/linux-check` on the new head. The 50-run record stands: the change
adds one expectation and changes no timing.
