# Issue #294: Queue: recurring jobs — declared schedules enqueued once per tick across processes

Planned against `master` at `5049dd7` (2026-12-09), which has #292's store
(PR #319) and #293's worker (PR #320). The issue has no comments. Design:
ADR 0040 (`docs/adr/0040-queue.md`) §1, §3, §6, §7 and §9. Where the issue
and the ADR differ, the ADR wins.

## Understanding

The app declares schedules as values in `app.cumulus.queue.recurring`. Each
process running `App serve` runs one scheduler beside its worker. At every
tick the scheduler claims the tick with a conditional update on one
`cumulus_recurring` document and, if the claim matched, enqueues the
schedule's job. Two processes at the same tick enqueue one job between them.

What exists today (read these before starting):

- `Sources/CumulusQueue/JobQueue.swift` — `jobs`, `concurrency`,
  `pollInterval`, package `timings`, package `clock`, `installOnce()`,
  `registeredTypes` (today just `jobs`; its comment says scheduled types are
  added there), `checkRegistry()`, and the package
  `enqueue(_:availableAt:on:)`.
- `Sources/CumulusQueue/QueueWorker.swift` — the worker: a task group whose
  children report events; stopping is an event, not a cancellation. Line 75
  holds the comment `// #294: the scheduler starts and stops beside this
  worker.`
- `Sources/CumulusQueue/ServeCommandWithWorkers.swift` — starts the worker
  after `serve` has bound. `QueueBootHandler.swift` runs the boot check and
  stops the worker in `shutdownAsync`.
- `Tests/CumulusQueueTests/QueueTestSupport.swift` — `withQueue`,
  `withServingApps`, `TestClock`, `eventually`, `QueueLogs`, `RecordingJob`,
  the per-case scratch database.

There is no `Recurring`, no `cumulus_recurring` code and no scheduler yet.

Prose source read: `prose-rails/config/recurring.yml`. It has
`publish_scheduled_posts` and `send_scheduled_newsletters` "every minute",
`send_weekly_digests` at `0 8 * * 1` and `send_monthly_digests` at
`0 8 1 * *` (both `SendDigestsJob` with one argument, server time zone, UTC
in the image). `sync_stripe_subscriptions` (daily 3am) is M5.
`clear_solid_queue_finished_jobs` has no Cumulus counterpart: finished jobs
are deleted (ADR 0040 §3).

### Three places the ADR conflicts with the code or with itself

The plan picks a reading for each. **The first two need the owner's
confirmation at the plan-approval gate**; none changes the public API.

1. **`cumulus_recurring` cannot be a `Model`.** ADR 0040 §3 says both
   collections are framework `Model` types, and that a recurring document is
   `{ _id: <key>, lastRunAt: <tick> }`. `Model` requires `var id: ObjectID`
   (`Sources/CumulusData/Model.swift`, lines 21–24), and the key is a
   string. Both cannot hold. **Planned:** keep the ADR's document shape and
   drop the `Model`: a package `RecurringStore` writes raw documents through
   `db.mongo["cumulus_recurring"]`, as `JobStore` already calls the driver
   directly. Nothing observable is lost: the collection has no index, so
   `db prepare` has nothing to do for it, and MongoDB creates it on the
   first write. The other choice (an `ObjectID` `_id` plus a unique `key`
   field) changes the stored shape and needs an index; not planned.
2. **`runRecurring(at:)` on a schedule with no document.** §6 says a
   schedule seen for the first time records its latest past tick and
   enqueues nothing. §9's sample calls `runRecurring(at:)` twice on a test
   database and expects the first call to enqueue and the second not to. A
   test database starts empty, so under §6's rule the first call would
   enqueue nothing and the sample could not pass. **Planned:** the tick
   function takes a package-level mode. The scheduler uses "record only"
   for an unseen schedule (§6). `runRecurring(at:)` uses "run": for an
   unseen schedule it inserts the document with the tick and enqueues the
   job. For a schedule that has a document the two behave the same.
   Consequence to know: the first `runRecurring` in a test enqueues every
   declared schedule's job, the digests included. If the owner prefers §6's
   rule in tests too, delete the mode and its one test; tests then call
   `runRecurring` once at an earlier instant first.
3. **`Weekday`'s scope and the error for a duplicate schedule are not
   spelled.** The ADR writes `on day: Weekday` inside `Recurring` and says
   boot refuses a duplicate key "naming both". **Planned:** `Weekday` is
   nested (`Recurring.Weekday`; call sites still write `.monday`), which
   adds no top-level public name (ADR 0023). The error is a new case
   `QueueError.duplicateSchedule(key:first:second:)`, following #292's
   `duplicateName(name:first:second:)`, which the ADR did not spell either.

Smaller readings, stated so the implementer does not have to choose:

- **Key format** (the ADR gives one example, `SendDigestsJob weekly mon
  08:00`): `"<name> everyMinute"`, `"<name> weekly <mon|tue|wed|thu|fri|sat|sun> HH:MM"`,
  `"<name> monthly <day> HH:MM"`, with `<name>` the job's stored name and
  `HH:MM` zero-padded. The payload is not part of the key: two
  `.weekly(on: .monday, hour: 8, …)` entries for one job type with different
  arguments are a duplicate. Keys are stored as `_id`, so the format must not
  change later without a reason.
- **One loop, not one sleeper per schedule.** §6 says "for each schedule,
  the scheduler sleeps to the next tick". One task that sleeps to the
  earliest next tick of any schedule and then runs every schedule's check is
  the same behaviour: a schedule that is not due does not match its claim.
- **Start-up and steady state are the same call.** "Claim the latest past
  tick if `lastRunAt` is older" is what the tick function does at any
  instant. The scheduler calls it once when it starts and once at each tick.
- **`.weekly` validates too.** The criterion names `.monthly`; an hour or
  minute out of range on `.weekly` traps the same way.
- **The enqueued job is stamped with the instant of the call**, not with
  the tick: `availableAt` and `enqueuedAt` are the instant. A tick claimed
  late is claimable at once either way, and `runRecurring(at: x)` followed by
  `performEnqueued(at: x)` (#318) must find the job.
- **A failed tick is retried after `pollInterval`.** §7 says a worker that
  cannot reach MongoDB "keeps trying with the same interval"; the ADR says
  nothing for the scheduler. Without a retry, an app with only a weekly
  schedule would wait a week after one failed claim.
- "ADR 0021's rule" in the issue is
  `docs/adr/0021-optional-embedded-is-enforced-at-runtime.md` (two files
  share the number): a programmer error in a declaration is a
  `preconditionFailure` naming the offender, as `Index` does.

## Milestone

M3 (PRD §5): "a scheduled newsletter reaches a real inbox". The Prose need
is `config/recurring.yml`: `SendScheduledNewslettersJob` and
`PublishScheduledPostsJob` every minute, and the two `SendDigestsJob`
schedules. Without this issue nothing wakes to find a due newsletter.

## ADR Coverage

ADR 0040 covers the whole app-facing surface: `JobQueue.recurring`,
`Recurring.everyMinute` / `.weekly(on:hour:minute:_:)` /
`.monthly(on:hour:minute:_:)` (§6 and "The framework types"), registration
by being scheduled (§1), the scheduler inside `serve` (§7) and
`runRecurring(at:)` in CumulusTesting (§9). No `/design-api` run is needed.

Gaps, all recorded under Understanding:

- §3's "`cumulus_recurring` is a `Model`" cannot be implemented (item 1).
- §6 against §9 on a first-seen schedule in `runRecurring` (item 2).
- `Weekday`'s scope and the duplicate-schedule error's spelling (item 3).
  The new `QueueError` case is public surface the ADR describes but does not
  name.

Per `docs/adr/README.md` an accepted ADR is not edited. The PR body states
the three readings. If the owner wants items 1 or 2 on record, that is a
short `extends 0040` record (next free number from `ls docs/adr`), written
before the build, not by the implementer on the side.

## Files to Touch

New, `Sources/CumulusQueue`:

- `Sources/CumulusQueue/Recurring.swift` — `public struct Recurring:
  Sendable` with the three static constructors and the nested `public enum
  Weekday`; package `Cadence` (the three cases), `key`, `jobType`, the job
  value, and the pure UTC arithmetic `latestTick(atOrBefore:)` and
  `nextTick(after:)`. The constructors validate and trap.
- `Sources/CumulusQueue/RecurringStore.swift` — package struct holding the
  two driver calls on `cumulus_recurring`: the conditional claim and the
  first-sight insert. No driver type in a public signature.
- `Sources/CumulusQueue/RecurringScheduler.swift` — the package tick
  function on `JobQueue` (one call does a whole scheduler tick at a given
  instant) and the package `RecurringScheduler` class `serve` starts.

Changed, `Sources/CumulusQueue`:

- `Sources/CumulusQueue/JobQueue.swift` — public `recurring` property;
  `registeredTypes` becomes `jobs` plus the scheduled types; a schedule
  check beside `checkRegistry()`; a package `scheduler` storage slot like
  `worker`; doc comments that say only `jobs` registers a type.
- `Sources/CumulusQueue/QueueError.swift` — `duplicateSchedule(key:first:second:)`
  and its description.
- `Sources/CumulusQueue/QueueBootHandler.swift` — run the schedule check at
  boot; stop the scheduler before the worker in `shutdownAsync`, cancel it
  in `shutdown`.
- `Sources/CumulusQueue/ServeCommandWithWorkers.swift` — start the
  scheduler after the worker; update the type's doc comment.
- `Sources/CumulusQueue/QueueWorker.swift` — remove the `// #294` comment;
  add the scheduler's one real-time setting to `WorkerTimings` (a new field
  with a default, so existing callers compile); the "no database" warning
  says `jobs or recurring`.
- `Sources/CumulusQueue/Job.swift` — doc comment only: a scheduled type is
  registered by being in `recurring`.

CumulusTesting (the coordinating session's limit: one new file, no edit to
an existing file there):

- `Sources/CumulusTesting/JobQueue+RunRecurring.swift` — new; `extension
  JobQueue { public func runRecurring(at instant: Date) async throws }`, a
  wrapper over the package tick function.
- `Package.swift` — **this edit is required**: `CumulusTesting` does not
  depend on `CumulusQueue` today (line 148: `["CumulusCore", "CumulusData",
  Vapor]`). Add `"CumulusQueue"` and one sentence to the comment block above
  the target. #318 adds the same dependency; whichever lands second resolves
  a one-line conflict. If #318 has merged when the build starts, this file
  is not touched.

Tests:

- `Tests/CumulusQueueTests/RecurringScheduleTests.swift` — new; arithmetic,
  keys, traps, registry. No MongoDB.
- `Tests/CumulusQueueTests/QueueRecurringTests.swift` — new; the tick
  function and `runRecurring` against MongoDB.
- `Tests/CumulusQueueTests/QueueSchedulerTests.swift` — new; the scheduler
  inside `serve`.
- `Tests/CumulusQueueTests/QueueTestSupport.swift` — a `recurring:`
  parameter (default `[]`) on `withQueue` and `withServingApps`, and a
  helper that reads a raw `cumulus_recurring` document.

Docs:

- `.claude/skills/cumulus-conventions/SKILL.md` — the Jobs bullet (near
  line 417) gains the schedule rules: UTC, the three constructors,
  `monthly` days 1–28, missed ticks run once late, a new schedule does not
  run its past tick, `runRecurring(at:)` in tests.
- `docs/issues/m3/README.md` — tick `- [ ] #294 — Queue: recurring jobs`
  (line 133) in the PR that completes it.

Not touched: `JobStore.swift`, `JobRecord.swift`, `JobRunner.swift`,
`JobContext.swift`, anything in `Sources/CumulusData`, any existing file in
`Sources/CumulusTesting`.

## Order of Operations

0. `git fetch origin` and rebase on `origin/master`. Check whether #318 has
   merged (`grep -n CumulusQueue Package.swift` near the `CumulusTesting`
   target, `ls Sources/CumulusTesting`). Confirm the owner's answer on
   Understanding items 1 and 2.

1. **`Recurring` and its arithmetic** (`Recurring.swift`). Pure, no
   database.
   - `Recurring.Weekday`: seven cases, `monday` … `sunday`, `Sendable`.
   - `Cadence`: `everyMinute`, `weekly(Weekday, hour, minute)`,
     `monthly(day, hour, minute)`.
   - Constructors are generic over `some Job`; `Recurring` keeps the job
     value as `any Job` and its type as `any Job.Type`. Each is documented
     with `///` and its Rails analogue (a `config/recurring.yml` entry).
   - Validation in the constructors, by `preconditionFailure`, with the
     job's stored name and the bad value in the message, for example
     `Recurring.monthly for SendDigestsJob: day must be 1–28, got 31`.
     Ranges: day 1–28, hour 0–23, minute 0–59; `.weekly` checks hour and
     minute.
   - `latestTick(atOrBefore instant: Date) -> Date` is the greatest tick
     `<= instant`; `nextTick(after instant: Date) -> Date` is the smallest
     tick `> instant`. A tick exactly at `instant` is the latest tick.
     Everything is UTC: a Gregorian `Calendar` with
     `TimeZone(secondsFromGMT: 0)`, or plain arithmetic on seconds since
     1970 for `everyMinute` and `weekly`. Ticks are whole seconds.
   - `key`, in the format under Understanding.
   Verify: the unit suites of step 7 that need no database.

2. **`JobQueue.recurring`, registration, boot check** (`JobQueue.swift`,
   `QueueError.swift`, `QueueBootHandler.swift`).
   - `public var recurring: [Recurring] { get nonmutating set }`, stored
     like `jobs`. The setter also calls
     `registerFrameworkModel(JobRecord.self)` (an app with only `recurring`
     still needs `cumulus_jobs`' index from `db prepare`) and
     `installOnce()`.
   - `registeredTypes` returns `jobs` plus each schedule's type.
     `checkRegistry()` then already refuses a scheduled type that shares a
     stored name with a different type, and accepts one type both listed and
     scheduled.
   - A schedule check: the first two entries of `recurring` with the same
     key throw `QueueError.duplicateSchedule(key:first:second:)`. `first`
     and `second` name the entries so both can be found:
     `recurring[<index>] <String(reflecting: type)>`. Do not print the job
     value: a payload may hold data that should not reach a log. Run it from
     `QueueBootHandler.didBoot` after `checkRegistry()`.
   Verify: the registry cases of step 7.

3. **`RecurringStore`** (`RecurringStore.swift`). Two calls on
   `db.mongo["cumulus_recurring"]`:
   - `claim(key:tick:) -> Bool`: `updateOne(where: ["_id": key,
     "lastRunAt": ["$lt": tick]], to: ["$set": ["lastRunAt": tick]])`.
     Read `reply.writeErrors` first and throw on any; then return
     `reply.updatableCount == 1` (the order `Model+Write.swift` uses).
   - `insertIfAbsent(key:lastRunAt:) -> Bool`:
     `collection.insert(["_id": key, "lastRunAt": tick])`. A duplicate `_id`
     is **not thrown** by MongoKitten: it arrives as a `writeErrors` entry
     with code 11000 on an `ok: 1` reply (see
     `Sources/CumulusData/Model+Insert.swift`, `throwIfRefused`). No write
     error means inserted (`true`); code 11000 means another process has the
     document (`false`); any other write error is thrown.
   Ticks are whole seconds, so they store and reload equal.

4. **The tick function** (`RecurringScheduler.swift`), package-scoped on
   `JobQueue`. Suggested shape: `runDueSchedules(at instant: Date, unseen:
   UnseenSchedule, on db: Database) async throws`, with `UnseenSchedule`
   a package enum `recordOnly | run`. For each schedule, in declaration
   order:
   1. `tick = latestTick(atOrBefore: instant)`.
   2. `claim(key, tick)`. Matched: enqueue the job and go to the next
      schedule.
   3. Not matched: `insertIfAbsent(key, tick)`. If it inserted, the
      schedule was unseen: under `.recordOnly` enqueue nothing; under `.run`
      enqueue the job. If it did not insert, another process holds this tick
      or a later one: do nothing.
   Enqueue is `enqueue(job, availableAt: instant, on:
   db.withClock { instant })`, so `availableAt` and `enqueuedAt` are the
   instant. Passing the `any Job` value to the generic `enqueue` relies on
   implicit existential opening; if the compiler refuses, capture a typed
   closure in the constructor instead. The function throws the first error
   and stops; a later call passes over schedules already claimed. Log each
   enqueue at `.info` with the key and the tick.
   Verify: step 8's suite.

5. **The scheduler** (`RecurringScheduler.swift`, `QueueWorker.swift`,
   `ServeCommandWithWorkers.swift`, `QueueBootHandler.swift`,
   `JobQueue.swift`).
   - `RecurringScheduler.start(application:)` returns `nil` when
     `recurring` is empty or no database is connected. It reads the clock as
     the worker does (`queue.clock`, else the database's).
   - The loop: run the tick function at `clock()` with `.recordOnly`;
     compute the earliest `nextTick(after:)` over all schedules; wait until
     the clock reaches it; repeat. The wait sleeps in slices of
     `min(remaining, timings.<new field>)` and re-reads the clock after each
     slice. The new `WorkerTimings` field defaults to 30 seconds; tests set
     10 ms so a `TestClock` advanced by a test is seen at once. The slice
     also bounds the damage of a wall-clock jump during a month-long wait.
   - A tick that throws is logged at `.error` and tried again after
     `pollInterval`; the scheduler never exits on an error.
   - Stopping follows the worker's pattern and holds these four rules:
     (a) a stop request is an event, never a cancellation of a tick in
     flight; (b) no tick starts after the request; (c) `stop()` returns only
     after a tick in flight has finished, so every claim it made is followed
     by its enqueue; (d) a sleeping scheduler stops at once. Do not wait on
     the stop signal with a child task that is cancelled per wait: cancelling
     a task that awaits an `AsyncStream` ends the stream. Use one long-lived
     waiter child, as `WorkerLoop.run` does.
   - `cancel()` (Vapor's deprecated sync shutdown) cancels the task. A tick
     cut between claim and enqueue is then lost, the same loss ADR 0040 §6
     accepts for a crash. Say so in the doc comment.
   - A package counter of completed passes, like
     `QueueWorker.claimsIssued`, so tests wait for a pass instead of
     sleeping.
   - `ServeCommandWithWorkers.run` starts it after the worker and stores it
     in `queue.scheduler`. `QueueBootHandler.shutdownAsync` stops the
     scheduler, then the worker; `shutdown` cancels both.
   - Log one `.info` line at start naming how many schedules run.
   Verify: step 9's suite.

6. **`runRecurring(at:)`** (`Package.swift` if #318 has not merged, then
   `Sources/CumulusTesting/JobQueue+RunRecurring.swift`). It takes the
   connected database (`preconditionFailure` when none, with `enqueue`'s
   wording) and calls the tick function with `.run`. Document it with `///`,
   the Rails analogue (none in Solid Queue's test support; the nearest is
   calling the recurring task's job in a test), and the first-call
   behaviour from Understanding item 2. CumulusTesting must stay free of
   `Testing` and `VaporTesting`.

7. **Unit tests** (`RecurringScheduleTests.swift`). See Test Strategy.

8. **Mongo tests of the tick function** (`QueueRecurringTests.swift`), with
   the `recurring:` parameter added to `withQueue`.

9. **Scheduler tests** (`QueueSchedulerTests.swift`), with the `recurring:`
   parameter added to `withServingApps`.

10. **Docs**: the skill's Jobs bullet; `Job.swift` and `JobQueue.swift` doc
    comments; tick #294 in `docs/issues/m3/README.md`.

11. **Gate**: `/preflight`, then `bin/check`. Run the policy suites by
    name, since this issue adds public types and a CumulusTesting
    dependency: `swift test --filter DriverBoundaryTests` and `swift test
    --filter PublicTypeNameTests`. Build and run `CumulusQueueTests` in a
    `swift:6.2-noble` container on its native filesystem (CI is off;
    `Calendar` arithmetic and exit tests are the Linux risks). Run the three
    new suites ten times in a loop to show they do not flake. State all
    results in the PR body, with the three ADR readings.

## Test Strategy

Swift Testing throughout. Mongo-backed suites carry the existing trait,
copied exactly from `QueueIntegrationTests`:
`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
TestDatabase.isReachable() }`, and every case uses its own scratch database
through `withQueue` / `withServingApps`. Nothing mocks the driver.

Facts to build cases on (checked): `t0` in `QueueTestSupport` is Friday
2027-01-15 08:00:00 UTC, a whole minute and hour, so `.weekly(on: .friday,
hour: 8, …)` ticks exactly at `t0`. Mondays: 2026-12-28, 2027-01-04,
2027-02-01, 2027-03-01, 2028-02-28, 2028-03-06. 2028-02-29 is a Tuesday.

**`RecurringScheduleTests` — suite "Recurring schedules", no MongoDB.**
Arithmetic cases are tables of `(instant, expected latest, expected next)`.

- `nextTickEveryMinute`: mid-minute; exactly on a minute (latest is the
  instant, next is 60 s on); 08:59:30 (hour end); 23:59:59 (day end);
  2026-12-31 23:59:30 (year end); 2028-02-29 23:59:30 (leap day end).
- `nextTickWeekly` for Monday 08:00: Monday 07:59:59; Monday 08:00:00
  exactly (next is seven days on); a Sunday; across a month end (latest
  2027-01-25, next 2027-02-01); across a year end (from Wednesday
  2026-12-30: latest 2026-12-28, next 2027-01-04); leap February (after
  2028-02-28 08:00 the next is 2028-03-06, not 03-07).
- `nextTickWeeklyWithMinute`: `.weekly(on: .monday, hour: 8, minute: 30, …)`.
- `nextTickMonthly` for day 1, 08:00: from 2027-01-31 (next 02-01); from
  2026-12-15 (latest 2026-12-01, next 2027-01-01); exactly 2027-03-01
  08:00:00. For day 28: from 2028-02-29 (latest 2028-02-28, next
  2028-03-28); from 2027-02-28 09:00 (next 2027-03-28).
- `nextTickBracketsTheInstant`: for every cadence and a spread of instants,
  `latest <= instant < next`, `latestTick(atOrBefore: next) == next`, and
  `nextTick(after: latest) == next`.
- `scheduleKeys`: the exact key strings for one schedule of each cadence,
  and that a job with an overridden `static var name` uses that name.
- `monthlyDayOutOfRangeTraps` (0 and 29), `hourOutOfRangeTraps` (24 on
  `.monthly` and on `.weekly`), `minuteOutOfRangeTraps` (60): exit tests in
  the form `QueueRegistryTests.concurrencyBelowOneTraps` uses
  (`#expect(processExitsWith: .failure, observing:
  [\.standardErrorContent])`), with the stderr assertion inside `#if DEBUG`
  because `preconditionFailure` prints its message in debug builds only.
  Each asserts the job's name and the bad value appear.
- `duplicateScheduleIsRefusedAtBoot`: two `.everyMinute` entries for one
  job type; `app.asyncBoot()` throws `.duplicateSchedule` whose description
  names the key, `recurring[0]` and `recurring[1]`.
- `sameJobTwoSchedules`: one type under `.weekly` and `.monthly` boots.
- `scheduledTypeIsRegistered`: with `jobs` empty,
  `registeredType(named:)` finds the scheduled type; a type both listed and
  scheduled boots; a scheduled type sharing a stored name with a different
  listed type is refused with `.duplicateName`.

**`QueueRecurringTests` — suite with the Mongo trait.** Each case calls the
package tick function unless it says `runRecurring`.

- `newScheduleDoesNotRunPastTick`: empty collection, `.recordOnly` at
  `t0 + 30 s`: no job; the raw document is exactly `{ _id: <key string>,
  lastRunAt: t0 }` (pin both fields and that there are only two).
- `dueScheduleEnqueuesOnce`: record at `t0`, tick at `t0 + 60 s`: one
  `cumulus_jobs` document whose payload decodes equal to the scheduled
  value, with `availableAt` and `enqueuedAt` at `t0 + 60 s`; `lastRunAt` is
  `t0 + 60 s`. Tick again at `t0 + 60 s` and at `t0 + 90 s`: still one.
- `missedTicksRunOnceLate`: `lastRunAt` at `t0`, one tick at
  `t0 + 615 s`: one job, `lastRunAt` at `t0 + 600 s`.
- `lastRunAtNeverMovesBack`: after a tick at `t0 + 600 s`, a tick at
  `t0 + 60 s` enqueues nothing and leaves the document unchanged.
- `scheduledJobNeedsNoListing`: `jobs` is empty; the tick enqueues, and a
  direct `queue.enqueue` of the scheduled type succeeds.
- `sameJobTwoSchedulesTickSeparately`: weekly and monthly entries of one
  type make two documents and claim independently.
- `concurrentTicksEnqueueOnce`: document recorded; twenty concurrent calls
  at the same due instant in a task group: exactly one job. This is the
  store-level form of the once-per-tick guarantee, modelled on
  `concurrentClaimsNeverShareAJob`.
- `concurrentFirstSightRecordsOnce`: empty collection, twenty concurrent
  `.recordOnly` calls: one document, no job, no error (the duplicate-key
  path).
- `runRecurringEnqueuesOncePerTick`: ADR 0040 §9's sample:
  `runRecurring(at: x)` twice on an empty database: one job. Then at
  `x + 60 s`: a second job.
- `runRecurringMatchesTheScheduler`: with documents already recorded,
  `runRecurring(at:)` and the `.recordOnly` call leave the same stored state
  for a due tick and for a tick that is not due.
- `concurrentRunRecurringOnFirstSightEnqueuesOnce`: empty collection,
  twenty concurrent `.run` calls: exactly one job.
- `dbPrepareCreatesTheJobsIndexForRecurringOnly`: `recurring` set, `jobs`
  never set; in-process `db prepare` (the recipe in
  `dbPrepareCreatesTheJobsIndex`) creates `availableAt_1`.

**`QueueSchedulerTests` — suite with the Mongo trait, `.serialized` if the
worker suite is.** Apps come from `withServingApps` with `jobs: []`, a
shared `TestClock` on `app.cumulus.queue.clock`, and the scheduler slice at
10 ms. Scheduled jobs are `RecordingJob(token:)`; the journal counts runs.
Wait with `eventually` and the pass counter, never a bare sleep.

- `schedulerEnqueuesAtTheTick`: start, wait for the first pass (document
  recorded, nothing run), advance the clock 60 s: `runs(token).count == 1`.
  Proves the scheduler runs under `serve` and that a scheduled type runs
  without being listed.
- `twoSchedulersEnqueueOneJob`: two apps, one database, one clock. Advance
  through five ticks, waiting for both schedulers' pass counters after each:
  runs plus stored jobs is exactly five, then still five after two more
  passes of each scheduler.
- `schedulerCatchesUpAtStart`: write `{ _id: key, lastRunAt: t0 - 600 s }`
  through the inspector connection before `startup()`: one run, not ten.
- `nonServeCommandsStartNoScheduler` (the argument sets of
  `nonServeCommandsStartNoWorker`) and `testBootedAppStartsNoScheduler`:
  `queue.scheduler` is `nil` and `cumulus_recurring` has no document.
- `schedulerClaimsNothingAfterShutdown`: after `asyncShutdown()`, advance
  the clock past the next tick and wait 20 slices: `lastRunAt` is unchanged
  and no job was added (read through the inspector connection).
- `shutdownNeverSplitsClaimFromEnqueue`: 40 weekly schedules of one job
  type (distinct weekday/hour/minute, so 40 keys), their documents written
  with an old `lastRunAt` so all are due at start. Start; as soon as one
  job exists, shut down. Then: the number of documents whose `lastRunAt`
  moved equals runs plus stored jobs. Repeat ten times. **This test passes
  deterministically for a correct scheduler but catches the mutant only by
  timing.** The implementer must run it against the mutant "`stop()`
  cancels the scheduler task" and report how many of ten runs fail. If it
  does not fail reliably, say so in the PR rather than claiming the pin;
  rule (c) of step 5 is then held by code structure and review.
- `schedulerRetriesAfterAFailedTick`: close the app's database
  (`await db.close()`, the stand-in for an unreachable server), advance to
  a tick: at least two `.error` log entries naming the scheduler appear, a
  `pollInterval` apart, and the process survives shutdown. Recovery cannot
  be tested this way: a closed pool does not reconnect.

Mutants the implementer should run and list in the PR body (full edit
each; an unused binding fails the build under warnings-as-errors):
`$lt` → `$lte` in the claim (`dueScheduleEnqueuesOnce`'s second tick);
enqueue on an unseen schedule under `.recordOnly`
(`newScheduleDoesNotRunPastTick`); insert without the 11000 branch
(`concurrentFirstSightRecordsOnce`); `nextTick` used for the claim instead
of `latestTick` (`missedTicksRunOnceLate`); scheduler started by
`installOnce` instead of by `serve` (`testBootedAppStartsNoScheduler`).

Existing tests: none should change. `registeredTypes` growing does not
alter any case that sets only `jobs`. If `workerSettingsDefault` compares a
whole `WorkerTimings` value it still passes, because the new field has a
default. Changing the "no database" warning text: grep the tests first; no
test pinned it on 2026-12-09.

## Non-Goals

- No cron strings, `.daily`, `.hourly`, seconds resolution, or time zones
  other than UTC. No month-end rule: days 29–31 trap.
- No schedules stored in or edited through the database; no listing of
  schedules with their next run; no `App` command for them.
- No `@Model` for `cumulus_recurring` and no index on it (Understanding
  item 1). No change to `Model`'s `id: ObjectID` requirement.
- No recovery of a tick lost between claim and enqueue (ADR 0040 §6 accepts
  it). Do not reorder to enqueue-then-claim, and do not add a transaction.
  Encoding the job before the claim, so an encode failure cannot lose a
  tick, would need `enqueue` split in two: leave it and file a follow-up if
  wanted.
- No `enqueued(_:)` or `performEnqueued(at:)` (#318). No edit to an
  existing file in `Sources/CumulusTesting`.
- No public delayed enqueue (ADR 0040 §11); the tick uses the package
  `enqueue(_:availableAt:on:)`.
- No separate scheduler process, leader election, or lock document.
- No refactor of `QueueWorker` to share a supervisor with the scheduler,
  and no generic "start/stop hook" registry on the queue. The scheduler is
  one more optional value started and stopped beside the worker.
- No change to `JobRunner`'s "not registered in app.cumulus.queue.jobs"
  message; tests pin failure text there.
- No Prose port code (`app.cumulus.queue.recurring = […]` in prose-swift is
  the port's own issue), and no `cumulus new` template change (#304).
- No edit to ADR 0040.

## Risks

- **The two open readings** (Understanding items 1 and 2). If the owner
  chooses the other way on item 2, one enum and two tests go; on item 1,
  the store and the raw-document pin change shape.
- **Package.swift and #318.** Both issues add `CumulusTesting →
  CumulusQueue`. The edit is one line; the conflict is trivial but certain
  if both branches are open at once.
- **Shutdown ordering.** Lifecycle handlers shut down before application
  storage, so the database is open while the scheduler finishes a tick. A
  tick in flight against a hung server delays shutdown by the driver's
  timeout; the worker has the same exposure today.
- **The split-claim test is timing-based** against its mutant (Test
  Strategy). Unprobed by the planner.
- **Real-time waits with a test clock.** The scheduler sleeps in real time
  and reads a settable clock; a test that advances the clock before the
  first pass has finished changes which tick is "first seen". Always wait
  for the pass counter before advancing.
- **`t0` is 2027-01-15.** Scheduler tests must put the `TestClock` on both
  the scheduler and the worker (one `queue.clock`), or jobs stamped on one
  clock are not claimable on the other.
- **Linux.** `Calendar` with a fixed UTC zone and exit tests both work on
  `swift:6.2-noble` elsewhere in this repo, but this code has not run
  there. Do not pin a `Duration`'s printed form in a log assertion; its
  description was not compared across platforms.
- **Implicit existential opening** for `enqueue(any Job)` is unprobed on
  6.2.4; the typed-closure fallback in step 4 avoids it.
- **A stored key outlives its schedule.** Removing a schedule leaves its
  document; renaming a job's stored name starts a new key, which is treated
  as first seen (one past tick is not run). Both are harmless; say so in
  the `recurring` doc comment.

## Complexity Assessment

high — the arithmetic and the conditional update are small, but the issue
adds a second long-lived task with shutdown rules, a cross-process
guarantee that needs concurrent Mongo tests, a new target dependency, and
two ADR conflicts that must be settled before the build.

## Amendment 1 — a failed enqueue releases its claim (review of #330, owner: fix in this PR)

**Problem.** `runDueSchedules` claims a tick and then enqueues. If the enqueue throws (a transient server error, a refused insert), `lastRunAt` already equals the tick. No later pass can claim it, so the tick is lost: for the weekly digest, a skipped week. Meanwhile the scheduler's "pass failed … trying again" log suggests a retry that cannot happen. ADR 0040 §6 accepts losing a tick when a process crashes between claim and enqueue, not on an error the process sees.

**Fix (CumulusQueue only).**
1. `RecurringStore.release(key:tick:back:)` is a conditional update `{ _id: key, lastRunAt: tick } → { $set: { lastRunAt: back } }`. It returns whether it matched, and reads `writeErrors` first, as `claim` does. The condition on `tick` means it never undoes a later claim by another process.
2. In `runDueSchedules`, when the enqueue after a successful claim throws, release with `back` = the schedule's tick before `tick` (`latestTick(atOrBefore: tick - 1 second)`). Any earlier value lets the next pass re-claim `tick`. Missed ticks still run once, because claims target the latest tick.
   - The same applies to the `.run` path (first sight in `runRecurring`): release the inserted document back the same way.
   - Then rethrow the original error.
3. Logging:
   - release succeeds: an error-level line naming the key and the tick, saying the claim was released and the tick is retried on the next pass;
   - release fails or does not match: an error-level line saying the tick at <tick> is lost. Rethrow the *enqueue* error either way.
4. **At-least-once, stated.** If the insert actually landed but the reply was lost, releasing can enqueue the tick twice. That matches the queue's at-least-once delivery (ADR 0040 §4 leases). Say so in the doc comment on `runDueSchedules`. No ADR change: §6 only promises one enqueue per tick across processes in the normal path, and the crash window it accepts is unchanged.

**Test** (`QueueRecurringTests`, Mongo, `.timeLimit(.minutes(1))`): `failedEnqueueReleasesTheTick`.
- A recorded schedule becomes due. A collection validator on `cumulus_jobs` refuses every insert (create the collection with `collMod`/`create`, as `schedulerRetriesAfterAFailedTick` does for `cumulus_recurring`).
- `runDueSchedules(.recordOnly)` at the due instant throws, leaves no job, and `lastRunAt` is back below the tick.
- Remove the validator, pass again at the same instant: exactly one job.
- Another pass: still one job.
- Mutant to kill: drop the release. The second pass then enqueues nothing.

## Amendment 2 — one failing schedule must not starve the rest (focused review of 036a308; owner: fix in this PR)

**Problem.** `runDueSchedules` throws at the first error. With Amendment 1's release, a schedule whose enqueue fails every time (a payload that will not encode, an insert a validator always refuses) re-claims, fails, releases and throws on every pass. Every schedule declared after it never runs. Before Amendment 1 its stuck claim let the retry pass move on.

**Fix (CumulusQueue only).**
1. **Run every schedule each pass.** In `runDueSchedules`, an error from one schedule (claim, insert, enqueue or release) is recorded and the loop continues with the next schedule. After the loop, if any schedule failed, throw.
   - With one failure, throw that error unchanged, so existing callers and tests that match the error type keep working.
   - With several, throw a package `RecurringPassFailed` carrying `[(key: String, error: any Error)]`, in declaration order; its description names every key.
   - The scheduler's "pass failed … trying again after pollInterval" behaviour is unchanged. `runRecurring(at:)` still throws when a schedule failed, but only after running the others.
2. **Doc comment on `runDueSchedules`**, replacing "Throws the first error and stops" and the "at least once" sentence:
   - every schedule is attempted each pass, and a failing one does not stop the rest;
   - a released tick is retried by the next pass;
   - a tick can be enqueued twice when an insert landed but its reply was lost, which is acceptable because jobs are idempotent (ADR 0040 §4);
   - a tick can still be lost in §6's crash window.
3. **Log wording.**
   - The "releasing the claim failed" line says the tick "may be lost".
   - The no-match line says the claim was no longer held, so another process claimed a later tick or the document is gone, and this tick is not retried here.
   - The `release` doc comment notes that `false` can also mean the document is gone.

**Tests** (`QueueRecurringTests`, Mongo, existing suite traits). Make a job fail every time without breaking its neighbours: a test job type whose `encode(to:)` throws, defined in the test file.
- `failingScheduleDoesNotStarveTheRest`: `[everyMinute(AlwaysFailsToEncodeJob), everyMinute(RecordingJob)]`, recorded at t0, one pass at t0+60. The pass throws, and `RecordingJob` has exactly 1 job. A second pass at the same instant throws again, still 1 `RecordingJob` job, and the failing schedule's `lastRunAt` is t0.
  - Mutant to kill: stop at the first error (the old behaviour).
- `twoFailingSchedulesAreBothNamed`: two always-failing schedules; the thrown error names both keys.
- Tighten `failedEnqueueReleasesTheTick`: assert `lastRunAt == t0` exactly, not `< tick`.
- `failedEnqueueReleasesToThePreviousTickAfterMissedTicks`: `lastRunAt` 11 minutes stale, fail at t0+600. Expect `lastRunAt == t0+540`, then one job after the failure clears.
  - Kills `back = .distantPast` and "restore the old value".
- `releaseDoesNotUndoALaterClaim` (store-level): claim(t+60), claim(t+120), `release(tick: t+60, back: t)` returns `false` and `lastRunAt` stays t+120.
  - Kills the unconditional release.
- `runRecurringReleasesOnFirstSightFailure`: `runRecurring(at: t0)` on an empty database with the `cumulus_jobs` validator. It throws, leaves 0 jobs and `lastRunAt == t0 − 60`. With the validator removed, `runRecurring(at: t0)` leaves exactly 1 job.
  - Kills "`.run` path without release".
- Rename `lastRunAtNeverMovesBack` to say what it pins: a claim never moves `lastRunAt` back.

No ADR change in this PR. The release rule and its duplicate window go into ADR 0040 §6 as a one-bullet amendment if the owner asks.
