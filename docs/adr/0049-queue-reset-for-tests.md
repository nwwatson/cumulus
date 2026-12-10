# 0049 — `queue.reset()`: a test empties the queue before it ticks a schedule

**Status:** accepted · 2026-12-09 · extends 0040 §9 and 0047

Issue #338. Found porting #311.

## Pulling need (M3)

`runRecurring(at:)` (ADR 0040 §9) claims a schedule's tick against its
`cumulus_recurring` record. Its doc assumes an empty test database: a schedule
with no record runs the tick it is called at. After the first test run the
record stays. A later run at an instant on or before the stored `lastRunAt`
enqueues nothing, so the test passes or fails depending on when it last ran.

An app's test cannot clear that state. `cumulus_jobs` and `cumulus_recurring`
are framework models at `package` visibility (ADR 0040 §3). An app drops its
own models' collections between tests, but it cannot name these. The only
route is `db.mongo["cumulus_recurring"]`, a driver call with the collection
name as a string.

- **#311** avoided it: its job test enqueues `PublishScheduledPostsJob`
  directly and drains at the wall clock (prose-swift#18).
- **#310** cannot avoid it. ADR 0040's own sample is
  `runRecurring(at: newsletter.scheduledFor!)`.
- **#313** cannot either. Its digests run `.weekly(on: .monday, hour: 8)`, so
  the test must pick the tick.

Leftover `cumulus_jobs` documents have the same problem. A job a failed run
left `ready` is drained by the next run's `performEnqueued`.

## The surface

```swift
// prose-swift: Tests/AppTests/SendDigestsJobTests.swift (#313)
// Declared: .weekly(on: .monday, hour: 8, …) and .monthly(on: 1, hour: 8, …).
@Test("Monday 08:00 UTC sends the weekly digest once")
func weeklyDigestRunsOnItsTick() async throws {
    try await DigestsTestDatabase.withApp { app, db in
        try await app.cumulus.queue.reset()   // no jobs, and no schedule has run
        // The first tick after a reset runs every schedule's latest past tick,
        // so prime both schedules just after the monthly one (Thu 2026-01-01
        // 08:00) and drain what that enqueued.
        let primed = Date(timeIntervalSince1970: 1_767_254_460)   // 2026-01-01 08:01 UTC
        try await app.cumulus.queue.runRecurring(at: primed)
        try await app.cumulus.queue.performEnqueued(at: primed)

        let monday = Date(timeIntervalSince1970: 1_767_600_000)   // 2026-01-05 08:00 UTC
        try await app.cumulus.queue.runRecurring(at: monday)
        try await app.cumulus.queue.runRecurring(at: monday)      // same tick: nothing more
        #expect(try await app.cumulus.queue.enqueued(SendDigestsJob.self) == [SendDigestsJob(frequency: .weekly)])
        try await app.cumulus.queue.performEnqueued(at: monday)
    }
}
```

## Rails analogue and divergence

Rails: `ActiveJob::TestHelper` clears the test adapter's `enqueued_jobs` and
`performed_jobs` in `before_setup`, before every test, without being asked.
Solid Queue's recurring tasks never run under the test adapter.

Cumulus diverges in two ways:

- **The call is explicit.** Swift Testing has no `before_setup` that reaches
  an app a test builds for itself, and each test boots its own
  `Application`. A test that ticks a schedule or counts jobs calls `reset()`
  first, beside the line where it drops its own models.
- **It clears the real collections.** Cumulus has no test adapter (ADR 0040
  §9). `reset()` deletes the documents in the app's test database, through
  the same package-scoped stores the queue writes with.

## Decisions

1. **`JobQueue.reset() async throws`, in CumulusTesting.** It deletes every
   document in `cumulus_jobs` (ready, running and failed) and in
   `cumulus_recurring`. It deletes rather than drops, so the index
   `db prepare` made stays.
2. **Only in `.testing`.** Called on an app whose environment is not
   `.testing`, it traps. Emptying a live queue is never what a test helper
   should do. Calling it before `app.cumulus.database.connect()` also traps,
   as `enqueue` does.
3. **Package-scoped store calls.** `JobStore.removeAll()` and
   `RecurringStore.removeAll()` are the only new driver calls. No collection
   name or driver type reaches an app.
4. **Not automatic.** `connect` and `runRecurring` do not clear anything. A
   suite that shares one test database across parallel tests decides when
   to clear, and a test that relies on state left by an earlier call in the
   same test keeps it.

## Rejected

- **Clearing the queue on `connect` in `.testing`.** A second app connected
  to the same database in one test (prose-swift's HTTP and job tests share
  helpers) would wipe the first one's jobs mid-test. More magic than it's
  worth.
- **Making the two models public so an app can drop them like its own.**
  This exposes a driver `Document` field and the stored schema that ADR
  0040 §3 keeps package-scoped.
- **`runRecurring(at:ignoringHistory:)`.** It would remove the guarantee the
  same-tick case tests ("the same tick: no second job"), and it would leave
  leftover jobs in place.
- **Documenting `db.mongo["cumulus_recurring"].drop()`.** Every app's tests
  would then know the framework's collection names as strings.

## Consequences

- **CumulusQueue:** `JobStore.removeAll()` and `RecurringStore.removeAll()`
  (package).
- **CumulusTesting:** `JobQueue+Reset.swift`. Tests in
  `QueueTestHelperTests`.
- **`runRecurring(at:)`'s doc** points to `reset()` for the empty-database
  premise.
- **#310 and #313** call `reset()` before ticking. prose-swift's
  `PublishScheduledPostsJobTests` (#311) may switch to `runRecurring` in a
  follow-up, but it does not need to.
- **The first tick after a reset runs every schedule.** With no record, a
  schedule runs its latest past tick (`runRecurring(at:)`'s doc), so `reset()` alone
  cannot show that only one of several schedules fires at an instant. A
  test that needs that primes every schedule at an earlier instant first,
  as the sample does. Nothing clears jobs while keeping schedule records;
  `performEnqueued` drains the primed jobs instead.
- **`reset()` empties the queue for every test on that database.** Suites
  that run in parallel on one database must not call it; prose-swift gives
  each suite its own database.
- No dependency. No storage or migration.
