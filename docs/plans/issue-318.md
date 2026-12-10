# Issue #318: CumulusTesting: enqueued and performEnqueued, ADR 0040 §9

Planned against `master` at `b24e503` (2026-12-09), which has #292's store
and runner (PR #319), #293's worker (PR #320) and #294's recurring jobs
(PR #330). Design: ADR 0040 (`docs/adr/0040-queue.md`) §4, §5, §6 and §9.
Where the issue and the ADR differ, the ADR wins.

**Amended 2026-12-09 after the plan-approval gate.** The owner approved the
plan "with (2) changed": a job the runner fails without `perform` throwing
now also makes `performEnqueued` throw, after the drain. That adds one
public error type, `JobNotPerformed`, and an `extends` record on ADR 0040
§9 (ADR 0047). Readings 1, 3 and 4, the runner's package variants and the
`queue.clock` override are approved as first written.

## Understanding

Two public calls on `JobQueue`, in the CumulusTesting target, for an app's
tests and the framework's own:

- `enqueued(_ type: J.Type) async throws -> [J]` reads the stored jobs of one
  type whose state is `ready`, decodes their payloads, and returns them
  oldest `availableAt` first.
- `performEnqueued(at instant: Date = Date()) async throws` claims and runs
  jobs at `instant` until a claim finds nothing, records each outcome as a
  worker does, and then throws for the first job that failed: what its
  `perform` threw, or a `JobNotPerformed` when the runner failed it without
  running it.

Both use the app's connected database (`app.cumulus.database.current`), as
`runRecurring(at:)` does. Nothing is faked.

What exists today (read these before starting):

- `Sources/CumulusTesting/JobQueue+RunRecurring.swift` — #294's helper. It
  is the pattern to copy: an `extension JobQueue` in CumulusTesting, a
  `guard let db = application.cumulus.database.current else {
  preconditionFailure(…) }`, then one call into a `package` function of
  CumulusQueue. Its `///` comment is the doc style to match.
- `Sources/CumulusQueue/JobRunner.swift` — `runNext(at:)` claims the oldest
  claimable job and runs it; `run(_:claimedAt:supervision:)` records the
  outcome. Both return a `JobOutcome`. **The error `perform` threw is turned
  into a string and dropped**, so the helper cannot rethrow it today.
- `Sources/CumulusQueue/JobStore.swift` — the claim and the outcome writes.
- `Sources/CumulusQueue/JobQueue.swift` — `package var clock` (the clock
  public `enqueue(_:)` stamps with; `nil` means the wall clock) and the
  package `enqueue(_:availableAt:on:)`.
- `Tests/CumulusQueueTests/QueueTestSupport.swift` — `withQueue`, `t0`,
  `TestClock`, the journal (`runs(_:)`, `newToken()`), and the test jobs
  `RecordingJob`, `FailingJob` (throws `Boom`), `RefusedJob` (throws the
  unretryable `Refused`), `EnqueuingJob`, `StrictJob`.
- `Tests/CumulusQueueTests/QueueRecurringTests.swift` — where
  `runRecurring`'s tests live, and the suite traits to copy.

The issue has one comment (from PR #319's review): inside a running job,
`job.queue.enqueue` writes to the application's current database, not the
database the runner was given. This plan drains the application's current
database, so the two are the same by construction. Do not add a database
parameter to either call.

### Four things the issue and ADR leave open, and the reading planned

All four were put to the owner at the plan-approval gate. Readings 1, 3 and
4 were approved as written; reading 2 was reversed and is given below as
decided. None changes a signature; reading 2 adds one public error type.

1. **A throwing job does not stop the drain.** ADR §9 says
   `performEnqueued` "runs every job available at `instant` … until none is
   left; a job that throws is recorded as a worker would record it, and the
   error is rethrown." It does not say when. Planned: the drain goes on
   after a throwing job and the error is rethrown once nothing is claimable.
   Reasons: "runs every job … until none is left" has no exception for a
   failure; a worker carries on after a throwing job (#293's test "a
   throwing job is logged at error … and the worker carries on"); and §6's
   bullet added by PR #330 sets the same rule for a scheduler pass ("a pass
   attempts every schedule and throws after the last one if any failed").
   When several jobs fail, the first one claimed decides what is thrown;
   the others are in the log (the runner logs every failure at `.error`)
   and in each job's `lastError`. This differs from Rails, where
   `perform_enqueued_jobs` raises at the first failure and performs nothing
   after it.
2. **A job failed without throwing also makes the call throw** (the
   owner's decision; the first draft of this plan had it the other way).
   The runner parks a job as failed without `perform` throwing in four
   cases: a stored name that is not registered, a payload that no longer
   decodes, `attempts` already past `maxAttempts` ("worker lost the job"),
   and a claimed document that is not a job record at all. The rule covers
   them all without listing them: **any run whose outcome is `.failed` and
   whose `perform` threw nothing** makes `performEnqueued` throw a
   `JobNotPerformed` after the drain, so a test cannot pass over it.
   - The drain still finishes first (reading 1).
   - Precedence is by claim order alone. Thrown errors and `JobNotPerformed`
     are one sequence; the first failure claimed is the one thrown, whichever
     kind it is. ADR 0040 ranks neither above the other, and §6's pass
     treats all failures alike.
   - An error `perform` threw is rethrown unchanged, never wrapped.
   - `.superseded` and `.released` are not failures here: the runner recorded
     nothing, and a single drain cannot produce them.

   **The error.** A public struct in CumulusTesting:

   ```swift
   public struct JobNotPerformed: Error, Hashable, Sendable, CustomStringConvertible {
       public let name: String?    // the job's stored name; nil when the stored document was not a job record
       public let reason: String   // what the runner recorded as the job's lastError
       public var description: String
   }
   ```

   `description` reads `job GhostJob was failed without running: <reason>`,
   or `a stored job was failed without running: <reason>` when `name` is
   `nil`. It has no public initializer (an internal one; only
   `performEnqueued` makes it), so a test asserts on its fields:
   `#expect(error.name == "GhostJob")`.

   Why CumulusTesting and not a `QueueError` case: ADR 0040's `QueueError`
   is what the queue itself throws to app code, "found at enqueue or at
   boot". No production path throws this one; only the test call does. A
   case on `QueueError` would be a value app code can match and never
   receive. The test library already owns the test-only surface (`Outbox`,
   `TestBrowser`). What it keeps from `QueueError`'s conventions: a typed
   value, `Hashable`, `Sendable`, `CustomStringConvertible`, fields that are
   plain strings, and a message that names the job. `name` is optional
   because the undecodable-record case has no name to give; a non-optional
   field would have to invent one.

3. **Jobs enqueued during the drain are stamped with `instant`.** Public
   `enqueue` stamps `availableAt` with the queue's clock, which is the wall
   clock unless the package seam `queue.clock` is set. A test that drains at
   an instant before the wall clock (`performEnqueued(at:
   newsletter.scheduledFor!)` with a fixed past date) would otherwise never
   run the jobs its jobs enqueue, which the acceptance criteria require.
   Planned: for the length of the call, `performEnqueued` sets `queue.clock`
   to return `instant`, and restores the earlier value on every exit path.
   This is the seam's stated purpose ("a job enqueued from inside a running
   job is stamped on the same clock the worker claims with") and
   `QueueWorkerTests.jobCanEnqueue` already proves it works.
4. **"Ready" means the stored state `ready`.** `enqueued(_:)` therefore
   lists a job waiting for a retry (state `ready`, `availableAt` in the
   future) and a job not yet claimable at the wall clock. It does not filter
   on `availableAt`; it has no instant to compare against.

### Termination rule

The drain ends at the first claim at `instant` that returns nothing. It is
finite whenever the jobs are:

- a job that succeeds is deleted;
- a claimed job's lease ends at `instant` + 60 s, so the same instant never
  claims a running job twice;
- a job that throws is retried at `instant` + `retryDelay(after:)`. The
  default delays are 3 s and up, so it is not claimable again at `instant`.
  A job type whose `retryDelay` returns zero (or less) **is** claimable
  again: one call then runs it once per attempt until `maxAttempts`, where
  the runner parks it as failed, which removes `availableAt`. Each claim
  adds one to `attempts`, so this ends after at most `maxAttempts` runs;
- a failed job has no `availableAt` and is never claimed.

One case does not end: a job that enqueues another job every time it runs
(an endless chain). The ADR asks for "including jobs those jobs enqueue,
until none is left", so the call keeps going. No cap is planned (see
Non-Goals); the `///` comment says so. No Prose job in M3 does this.

### Two limits to document, not fix

- A job enqueued through public `enqueue` is stamped with the wall clock.
  `performEnqueued(at:)` with an instant before that does not run it. The
  default `Date()` always does. `runRecurring(at:)` stamps with its own
  instant, so `runRecurring(at: x)` then `performEnqueued(at: x)` works for
  any `x`.
- Two jobs with the same `availableAt` to the millisecond come back from
  `enqueued(_:)` in no promised order. Nothing stored orders them: the
  driver's `ObjectId` has a random tail
  (`.build/checkouts/BSON/Sources/BSON/Types/ObjectId.swift`), so `_id` is
  not insertion order within a second. The claim has the same limit. A test
  that enqueues two jobs of one type back to back should not compare the
  result to an ordered array literal.

`JobContext.now` is `instant` snapped to a whole BSON millisecond
(`JobRunner.runNext` snaps it). The tests use whole-second instants.

The ADR's sample (`runRecurring` twice, then `enqueued(SendNewsletterJob.self)
== […]`) is not compiled and skips a step: `runRecurring` enqueues
`SendScheduledNewslettersJob`, and `SendNewsletterJob` appears only after
that job runs. Not this issue's problem; do not edit the ADR (accepted ADRs
are not edited for sample nits).

## Milestone

M3 (jobs, mail, subscribers). Pulling need: every ported Prose job test.
`prose-rails/test/jobs/send_newsletter_job_test.rb` uses
`perform_enqueued_jobs`, and `send_scheduled_newsletters_job_test.rb` uses
`assert_no_enqueued_jobs(only: SendNewsletterJob)`. Inside the framework,
#300 (`deliverLater`, whose ADR 0042 sample calls
`app.cumulus.queue.performEnqueued()`) and #303 (`cumulus g job`'s generated
test) are blocked on it.

## ADR Coverage

ADR 0040 §9 (accepted) decides both signatures. It does not decide the
failure order, what happens to a job failed without throwing, or the clock
of jobs enqueued during a drain, and it names no error for the second. The
owner settled all of these at this issue's plan gate, so this issue writes
them down as a new record, **ADR 0047, `extends 0040 (queue), decision 9`**,
before any code (CLAUDE.md prime directive 1). It is the one new
app-developer-facing type: `JobNotPerformed`.

The repo's pattern for a later addition (read `docs/adr/README.md` and
`docs/adr/0045-file-delivery-names-and-outbox-reading-rules.md`, which
extends 0042 the same way): a new numbered file whose status line is
`**Status:** accepted · <date> · extends 0040 (queue), decision 9`, a line
in the README index, and **no edit to `0040-queue.md`** (0042 carries no
pointer to 0043 or 0045 either). 0047 was the next free number on
2026-12-09 (`ls docs/adr`; no open PR or remote branch adds a 0047). Check
again at step 1 and take the next free one if it has gone.

The decision came from the owner at the approval gate, not from a
`/design-api` session. The record says so in its first paragraph. If the
pipeline requires `/design-api` to author every record, run it with the
outline in step 1 as its input; the content is settled either way.

## Files to Touch

- `docs/adr/0047-perform-enqueued-failures-and-clock.md` — **new.** The
  `extends` record on ADR 0040 §9: failure order, `JobNotPerformed`, the
  drain's clock, what "ready" means, termination, the two limits.
- `docs/adr/README.md` — one index line for 0047, after 0046's.
- `Sources/CumulusTesting/JobNotPerformed.swift` — **new.** The public error
  with its `///` comment.
- `Sources/CumulusQueue/JobRunner.swift` — keep what `perform` threw. Add a
  package result type (outcome, `thrown: (any Error)?`, and the job's stored
  `name: String?`) and package
  variants of `runNext(at:)` and `run(_:claimedAt:supervision:)` that return
  it; the existing two keep their signatures and return `.outcome`, so
  `QueueWorker` and every existing test are unchanged.
- `Sources/CumulusQueue/JobStore.swift` — add `ready(named:)`: the stored
  jobs with that name and state `ready`, sorted by `availableAt`, then
  `enqueuedAt`, then `id`.
- `Sources/CumulusQueue/JobQueue.swift` — add package
  `readyJobs<J: Job>(_ type: J.Type, on db: Database) async throws -> [J]`
  beside the package `enqueue(_:availableAt:on:)`: calls the store and
  decodes each payload. It lives here because CumulusTesting may not import
  BSON. Also add one sentence to `clock`'s comment: `performEnqueued(at:)`
  sets it for the length of a drain.
- `Sources/CumulusTesting/JobQueue+Enqueued.swift` — **new.** Public
  `enqueued(_:)` with its `///` comment.
- `Sources/CumulusTesting/JobQueue+PerformEnqueued.swift` — **new.** Public
  `performEnqueued(at:)` with its `///` comment; the drain loop.
- `Tests/CumulusQueueTests/QueueTestHelperTests.swift` — **new.** The suite
  below, with two private test jobs.
- `Tests/CumulusDataTests/DriverBoundaryTests.swift` — widen
  `publicSurfaceMentionsOnlyTheAllowedDriverTypes` to scan
  `Sources/CumulusTesting` too, so the criterion "no MongoKitten or BSON
  type in their signatures" is pinned by the test the issue names. Today it
  scans only CumulusData and CumulusQueue. The widened scan also covers
  `JobNotPerformed`, whose fields are `String?` and `String`; the allowlist
  does not change.
- `Package.swift` — **comment only** (lines 150–151): name all three queue
  test calls. The `CumulusTesting → CumulusQueue` dependency is already
  there (added by #294, line 155); do not add it again. That acceptance
  criterion is met by existing state.
- `.claude/skills/cumulus-conventions/SKILL.md` — extend the queue bullet
  that ends with `runRecurring(at:)` (near line 443) with the two calls and
  one clause on `JobNotPerformed`.
- `docs/issues/m3/README.md` — tick `#318` (line 131).

## Order of Operations

0. `git fetch`, confirm the branch `issue-318-queue-test-helpers` is on
   `origin/master` at or after `b24e503`. Confirm
   `Sources/CumulusTesting/JobQueue+RunRecurring.swift` exists and
   `Package.swift` lists `"CumulusQueue"` in CumulusTesting's dependencies.

1. **The ADR record** (`docs/adr/0047-…md`, `docs/adr/README.md`), before
   any code. Confirm 0047 is still free (`ls docs/adr`; `gh pr list` for an
   open PR adding one). Follow 0045's layout: title, status line
   (`accepted · <today> · extends 0040 (queue), decision 9`), a first
   paragraph naming issue #318 and that the owner decided these at its plan
   gate, then `## Pulling need (M3)`, `## The surface`, `## Decisions`,
   `## Rails analogue and the divergence`, `## Consequences`. Content:
   - *Surface*: the two calls as 0040 §9 gives them, `JobNotPerformed` as in
     reading 2, and a four-line test sample
     (`let error = await #expect(throws: JobNotPerformed.self) { try await
     app.cumulus.queue.performEnqueued() }`).
   - *Decision 1*: the drain runs every claimable job, then throws for the
     first failed job in claim order; the reasons in reading 1.
   - *Decision 2*: `JobNotPerformed`: when it is thrown (outcome failed,
     nothing thrown by `perform`), the four cases as examples, its fields,
     why it lives in CumulusTesting and not in `QueueError`, why `name` is
     optional. *Rejected:* a `QueueError` case; one error listing every
     failure (the log and each `lastError` already hold the rest).
   - *Decision 3*: jobs enqueued during a drain are stamped with `instant`.
   - *Decision 4*: `enqueued(_:)` lists stored state `ready`, including a
     job waiting for a retry; a payload that does not decode throws.
   - *Decision 5*: the termination rule, including the zero-`retryDelay`
     case, and that there is no cap on an endless chain.
   - *Decision 6*: the two limits (a wall-clock enqueue and an earlier
     instant; no order within one millisecond).
   - *Rails*: `perform_enqueued_jobs` raises at the first failure and stops;
     `enqueued_jobs` reads the test adapter's array.
   - *Consequences*: #300 and #303 call `performEnqueued()` with the default
     instant; 0040 §9's sample skips a step (`runRecurring` enqueues
     `SendScheduledNewslettersJob`, not `SendNewsletterJob`).
   Every rule the record states must name the `QueueTestHelperTests` case
   that pins it (fill these in after step 7). Add the README index line. Do
   not edit `0040-queue.md`.

2. **Runner keeps the thrown error** (`JobRunner.swift`).
   - Add a package struct, for example `JobRun`, with `outcome: JobOutcome`,
     `thrown: (any Error)?` and `name: String?` — the record's stored name,
     `nil` only on the undecodable-record path, where the claim has no
     record to read it from. `thrown` is non-nil exactly when `perform`
     threw: outcome `.retried`, `.failed` after a throw, or `.superseded`
     after a throw. It is `nil` for success and for the three failures that
     happen before `perform` (unregistered name, attempts past
     `maxAttempts`, undecodable payload) and for an undecodable record.
   - Move the body of `run` into a package function returning `JobRun`
     (for example `runReporting(_:claimedAt:supervision:)`), and the body of
     `runNext` likewise (`runNextReporting(at:) -> JobRun?`). `run` and
     `runNext` become one-line wrappers returning `.outcome`.
   - Verify: `swift build --build-tests`, then
     `timeout 600 swift test --filter QueueIntegrationTests` passes with no
     test edited.

3. **Reading ready jobs** (`JobStore.swift`, `JobQueue.swift`).
   - `JobStore.ready(named:)`: `JobRecord.where(\.name == name, \.state ==
     .ready).sort(\.availableAt).sort(\.enqueuedAt).sort(\.id).all(on: db)`.
     The ODM is enough; no raw driver call. (An enum in a condition is
     already used by `QueryIntegrationTests`.)
   - `JobQueue.readyJobs(_:on:)`: maps each record through
     `BSONDecoder().decode(J.self, from: record.payload)`. A payload that
     does not decode throws the decoding error; it is never skipped.
     It does not consult the registry: an unregistered type simply has no
     stored jobs.
   - Verify: builds.

4. **`enqueued(_:)`** (`JobQueue+Enqueued.swift`). Guard on
   `application.cumulus.database.current` with
   `preconditionFailure("queue.enqueued used before
   app.cumulus.database.connect() — call it in configure(_:)")`, then
   `readyJobs(type, on: db)`. Imports: CumulusCore, CumulusData,
   CumulusQueue (Foundation is not needed here).
   The `///` comment states: what "ready" covers (reading 4), the order and
   the same-millisecond limit, that running and failed jobs and other types
   are left out, that it throws when a stored payload does not decode, the
   trap before `connect()`, and the Rails analogue (`ActiveJob::TestHelper`'s
   `enqueued_jobs` / `assert_enqueued_with`; the difference: it reads the
   real collection, there is no test adapter).

5. **`JobNotPerformed`** (`JobNotPerformed.swift`), as designed in reading
   2. Its `///` comment says when it is thrown, gives the two common causes
   (a job type missing from `app.cumulus.queue.jobs` after a rename; a
   stored payload from an older shape of the type), shows the
   `#expect(throws:)` sample, and names the Rails analogue: none as a type
   — ActiveJob raises `NameError` or `ActiveJob::DeserializationError` from
   inside `perform_enqueued_jobs`. The name must pass `PublicTypeNameTests`
   (it scans `Sources/CumulusTesting` on its own; no edit expected).

6. **`performEnqueued(at:)`** (`JobQueue+PerformEnqueued.swift`). In order:
   - the same guard, with `queue.performEnqueued` in the message;
   - save `clock`, set `clock = { instant }`, and restore the saved value in
     a `defer` (the setter is synchronous, so `defer` covers the throwing
     paths);
   - `let runner = JobRunner(application: application, db: db)`;
   - loop `while let run = try await runner.runNextReporting(at: instant)`.
     Each run yields at most one failure: `run.thrown` when it is not `nil`;
     otherwise, when `run.outcome` is `.failed(lastError:)`, a
     `JobNotPerformed(name: run.name, reason: lastError)`. Keep the first
     failure seen, of either kind;
   - after the loop, throw that first failure if there is one.

   An error from the store itself (a claim or an outcome write failing)
   propagates at once and ends the drain; the `defer` still restores the
   clock.

   The `///` comment states: runs every job claimable at `instant`,
   including jobs those jobs enqueue, which are stamped with `instant`;
   `JobContext.now` is `instant`; outcomes are recorded as a worker records
   them (retry with backoff, or failed); the drain goes on after a throwing
   job and the call then throws for the first failed job in claim order:
   what its `perform` threw, unchanged, or a ``JobNotPerformed`` when the
   job was failed without running (unregistered name, undecodable payload); the wall-clock limit ("a job
   enqueued with `enqueue` is stamped with the wall clock, so an earlier
   `instant` does not run it"); a zero `retryDelay` runs all attempts in one
   call; a job that always enqueues another never drains; no heartbeat and
   no concurrency (one job at a time, in claim order); the trap before
   `connect()`; there is no inline mode; and the Rails analogue
   (`perform_enqueued_jobs`, which raises at the first failure and uses the
   test adapter). Include the ADR's two-line sample.

7. **Tests** (`QueueTestHelperTests.swift`) — see Test Strategy. Run with
   `timeout 600 swift test --filter QueueTestHelperTests`.

8. **Boundary pin** (`DriverBoundaryTests.swift`). In
   `publicSurfaceMentionsOnlyTheAllowedDriverTypes`, add
   `"Sources/CumulusTesting"` to the scanned directories and an
   `#expect(files.contains("Sources/CumulusTesting/JobQueue+PerformEnqueued.swift"))`
   beside the two existing ones. Update the comment above the list. The
   allowlist must not change. A planner check found no driver type name in
   CumulusTesting's 20 public declarations, so no new hit is expected; if
   one appears in a file this issue does not touch, stop and report it
   rather than widening the allowlist.

9. **Docs**: the `Package.swift` comment, the SKILL.md bullet (the two
   calls, and that `performEnqueued` throws `JobNotPerformed` for a job
   failed without running), the `clock` comment sentence, and the test
   case names in ADR 0047.

10. **Mutant pass** (table in Test Strategy): apply each mutant, run the
   suite, confirm the named test fails, revert.

11. `swift format --in-place --recursive Sources Tests Plugins`, then
   `timeout 2400 bin/check`. Tick #318 in `docs/issues/m3/README.md` in the
   same commit. Stage the files in Files to Touch by path (never
   `git add -A`). Commit message body: "Serves M3." PR body states the
   `bin/check` result, the four readings as decided, ADR 0047, and that the
   dependency criterion was already met by #294.

## Test Strategy

One new Swift Testing suite, real MongoDB, no mocked driver:

```swift
@Suite(
    "Queue test helpers",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .timeLimit(.minutes(1))
)
struct QueueTestHelperTests
```

It skips cleanly without Mongo (the `.enabled` trait, as the other queue
suites do). Every case runs inside `withQueue(jobs:)`, so each has its own
scratch database (`cumulus_test_queue_<12 hex>`), dropped afterwards: the
claim takes the oldest job in the whole collection, so cases must not share
one. Jobs are placed at chosen instants with the package
`enqueue(_:availableAt:on:)`; nothing sleeps. Imports as
`QueueRecurringTests.swift` has (`@testable import CumulusQueue`,
`CumulusTesting`).

**Time limits (#329).** A MongoKitten call in flight when its connection
drops never returns, and `.timeLimit` cannot break that hang. So:

- the suite carries `.timeLimit(.minutes(1))` (it catches an endless drain,
  which is a cooperative loop);
- every `swift test` run of queue tests is wrapped in `timeout`
  (`/usr/bin/timeout` exists on the dev machine and in the Linux
  container): `timeout 600 swift test --filter QueueTestHelperTests`,
  `timeout 900 swift test --filter CumulusQueueTests`, and
  `timeout 2400 bin/check`. Exit status 124 means a hang, not a failure.
- The new cases never close a database, so they add no exposure to #329.
  If a full run hangs in `QueueWorkerTests.unreachableDatabaseIsLoggedAndPollingContinues`,
  that is #329 (about 2 runs in 82): rerun, and say so in the PR body.
- Run the new suite 10 times in a loop under `timeout` before opening the
  PR, to show the cases do not interfere.

Two private jobs in the new file:

- `ChainJob { token, remaining: Int }` — records its run, then enqueues
  `ChainJob(token, remaining - 1)` through `job.queue` while `remaining > 0`.
- `ImpatientJob { token }` — `maxAttempts` 3, `retryDelay` `.zero`; records
  its run, then throws `Boom`.

`past` below is a fixed instant years before any wall clock, for example
`Date(timeIntervalSince1970: 1_000_000_000)`. It is what proves reading 3:
without the clock override, a child job is stamped with the wall clock and
is never claimable at `past`. (`t0` is 2027-01-15, which is after today's
wall clock and before next year's, so it cannot prove this on its own.)

Cases for `enqueued(_:)`:

| Case | Pins |
|---|---|
| `enqueuedReturnsReadyJobsOldestFirst` — three `RecordingJob`s inserted at `t0`+20, `t0`, `t0`+10 (in that order); result equals the three values ordered `t0`, +10, +20 | decoded by value; sorted by `availableAt`, not insertion |
| `enqueuedIgnoresOtherTypes` — one `RecordingJob`, one `FailingJob`; each type's call returns only its own | the name filter |
| `enqueuedIgnoresRunningAndFailedJobs` — three `RecordingJob`s: B at `t0`, claimed with `JobStore.claim(at: t0)`; C at `t0`+1, claimed at `t0`+1 and parked with `JobStore.fail`; A at `t0`+100; result is `[A]` | the state filter |
| `enqueuedListsAJobWaitingForRetry` — a `FailingJob` after one `performEnqueued` (which throws); `enqueued(FailingJob.self)` has that one job | reading 4 |
| `enqueuedOnAnEmptyQueueIsEmpty` | no throw, `[]` |
| `enqueuedThrowsWhenAPayloadDoesNotDecode` — a hand-built `StrictJob` record without `requiredField` (as `undecodablePayloadFailsLoudly` builds it) | not skipped silently |

Cases for `performEnqueued(at:)`:

| Case | Pins |
|---|---|
| `performsEveryJobClaimableAtTheInstant` — `RecordingJob`s at `t0`, `t0`+5, `t0`+60; drain at `t0`+5: the first two ran once each with `Run(attempt: 1, now: t0+5, …)`, one document is left and `enqueued` returns the third | claim filter at `instant`; `JobContext.now` is the instant, not `availableAt` and not the wall clock; success deletes |
| `performsJobsEnqueuedByJobs` — `ChainJob(remaining: 3)` at `past`, drain at `past`: 4 runs, every `now == past`, no document left | nested and nested-of-nested jobs; stamped with `instant`; they land in the drained database (the issue's comment) |
| `restoresTheQueueClock` — with no clock set, `app.cumulus.queue.clock == nil` after a drain and after a drain that throws; with a `TestClock` set, a public `enqueue` after a drain at another instant is still stamped `t0` | the `defer` |
| `throwingJobIsRetriedAndRethrown` — `FailingJob` at `t0`; the call throws `Boom` carrying the job's token (capture the error `#expect(throws: Boom.self)` returns); the stored job is `ready`, `attempts` 1, `availableAt` `t0`+3, `lastError` contains `boom <token>`, no `claim` | recorded as a worker records a retry; the original error, not a wrapper |
| `unretryableErrorFailsTheJobAndIsRethrown` — `RefusedJob`; throws `Refused`; stored job is `failed`, `failedAt == instant`, no `availableAt` | the "or failed" arm |
| `drainContinuesPastAThrowingJob` — `FailingJob` at `t0`, `RecordingJob` at `t0`+1, drain at `t0`+1; throws `Boom`, and the `RecordingJob` ran and was deleted | reading 1 |
| `firstThrownErrorIsTheOneRethrown` — `FailingJob` at `t0`, `RefusedJob` at `t0`+1; throws `Boom`, not `Refused`; both are recorded | reading 1, which error |
| `unregisteredStoredJobThrowsAfterTheDrain` — a hand-built record named `GhostJob` at `t0` (as `unknownJobTypeFailsLoudly` builds it), a `RecordingJob` at `t0`+1, drain at `t0`+1; throws `JobNotPerformed` with `name == "GhostJob"` and a `reason` containing `GhostJob` and `not registered`; the stored job is `failed`; the `RecordingJob` ran once and was deleted | reading 2; the drain finishes first |
| `undecodablePayloadThrowsAfterTheDrain` — a hand-built `StrictJob` record without `requiredField` at `t0`, a `RecordingJob` at `t0`+1, drain at `t0`+1; throws `JobNotPerformed` with `name == "StrictJob"` and a `reason` containing `requiredField`; the stored job is `failed`; the `RecordingJob` ran once | reading 2, the second cause |
| `storedDocumentThatIsNotAJobThrowsWithNoName` — a raw document with no `name` (as `undecodableRecordIsFailedNotRelooped` inserts it), a `RecordingJob` after it; throws `JobNotPerformed` with `name == nil` and a `reason` containing `does not decode`; the `RecordingJob` ran | the rule is "any failed outcome", not a list; the optional name |
| `firstFailureInClaimOrderWinsWhateverItsKind` — two arms, each in its own `withQueue`: `GhostJob` at `t0` then `FailingJob` at `t0`+1 throws `JobNotPerformed`; `FailingJob` at `t0` then `GhostJob` at `t0`+1 throws `Boom`. In both, both jobs are recorded | precedence is claim order, neither kind outranks the other |
| `jobNotPerformedDescribesItself` — no database: the description with a name and without one (build the value through the internal initializer with `@testable import CumulusTesting`) | the message text |
| `zeroRetryDelayRunsEveryAttemptThenFails` — `ImpatientJob`; one call: runs with attempts `[1, 2, 3]`, stored job `failed`, throws `Boom` | the termination rule |
| `defaultInstantRunsAJobEnqueuedNow` — public `enqueue(RecordingJob)` then `performEnqueued()`; ran once, `now` between wall readings taken before and after, no document left | the default argument, the #300/#303 call shape |
| `emptyQueueReturnsAndASecondDrainIsANoOp` | no throw; idempotent |

No exit test for the two `preconditionFailure` guards: `runRecurring`'s has
none, and the message is debug-only.

Mutants the implementer applies one at a time (step 10); each must fail the
named case:

| Mutant | Killed by |
|---|---|
| `ready(named:)` without `.sort(\.availableAt)` | `enqueuedReturnsReadyJobsOldestFirst` |
| `ready(named:)` without the state condition | `enqueuedIgnoresRunningAndFailedJobs` |
| `ready(named:)` without the name condition | `enqueuedIgnoresOtherTypes` (decoding the other type's payload throws, or returns extra) |
| `readyJobs` with `compactMap { try? … }` | `enqueuedThrowsWhenAPayloadDoesNotDecode` |
| no clock override in `performEnqueued` | `performsJobsEnqueuedByJobs` |
| clock set but not restored | `restoresTheQueueClock` |
| throw as soon as a job throws | `drainContinuesPastAThrowingJob` |
| keep the last error instead of the first | `firstThrownErrorIsTheOneRethrown` |
| swallow the error (never throw) | `throwingJobIsRetriedAndRethrown` |
| ignore a failed outcome with nothing thrown (the first draft's reading) | `unregisteredStoredJobThrowsAfterTheDrain`, `undecodablePayloadThrowsAfterTheDrain` |
| throw `JobNotPerformed` as soon as it is seen | `unregisteredStoredJobThrowsAfterTheDrain` (the `RecordingJob` did not run) |
| a thrown error always outranks `JobNotPerformed` | `firstFailureInClaimOrderWinsWhateverItsKind`, first arm |
| `JobNotPerformed` always outranks a thrown error | `firstFailureInClaimOrderWinsWhateverItsKind`, second arm |
| `JobRun.name` always `nil` | `unregisteredStoredJobThrowsAfterTheDrain` |
| wrap a thrown error in `JobNotPerformed` too | `throwingJobIsRetriedAndRethrown` |
| build `JobNotPerformed` only for an unregistered name, not from the outcome | `undecodablePayloadThrowsAfterTheDrain`, `storedDocumentThatIsNotAJobThrowsWithNoName` |
| `runNext(at: Date())` instead of `instant` | `performsEveryJobClaimableAtTheInstant` |
| one `runNext` instead of a loop | `performsEveryJobClaimableAtTheInstant` |

Existing tests: none changes. `QueueIntegrationTests` and `QueueWorkerTests`
keep calling `runNext` / `run` with their old signatures, and must pass
untouched after step 2; that is the proof the runner refactor changed no
behavior. `DriverBoundaryTests` gains one scanned directory and one
`#expect`; its allowlist is unchanged, so that is a wider pin, not a
loosened one. The new public `JobNotPerformed` falls inside the widened
scan and holds no driver type, so it needs no allowlist entry.
`PublicTypeNameTests` picks the new name up by itself
(`testingDirectories`); run `swift test --filter PublicTypeNameTests` and
expect it to pass with no edit. If it reports a clash, rename the type and
the ADR record together; do not add an exception.

No goldens (no template-compiler change). No generator change, so
`CUMULUS_GENERATOR_BUILD=1` is not needed. Nothing here is
platform-specific (no paths, no Glibc, no signals), so a Linux container
run is optional; if run, build the whole test tree under `timeout` in
`swift:6.2-noble`.

## Non-Goals

- **`runRecurring(at:)`** — done by #294. Do not touch
  `JobQueue+RunRecurring.swift` or `RecurringScheduler.swift`.
- **Adding the `CumulusTesting → CumulusQueue` dependency** — already in
  `Package.swift`. Only the comment above the target changes.
- **A cap on the drain** (stop or trap after N jobs). It needs either a new
  public error or a trap that kills the test process, and the ADR decides
  neither. If the owner wants one, file a follow-up with an `extends`
  record.
- **Any public error beyond `JobNotPerformed`**: no `QueueError` case, no
  error listing every failure of a drain (no `RecurringPassFailed` twin), no
  public initializer on `JobNotPerformed`, no job id or payload in it.
- **Throwing for `.superseded` or `.released`**, or changing what the
  runner records for any outcome.
- **Filters and assertion helpers**: no `only:` / `except:` parameter, no
  `assertEnqueued`, no count helper, no `enqueued()` over all types. The ADR
  has two calls with one parameter each. CumulusTesting stays free of
  `Testing` (`Package.swift` comment), so it asserts nothing.
- **An inline mode or an in-memory queue** (ADR §9 rejects both).
- **A database parameter** on either call, or draining anything but the
  app's current database.
- **A heartbeat, concurrency or a lease check in the drain.** One job at a
  time through the runner with no `supervision`.
- **Changing `JobContext.db`'s clock** so models a job writes are stamped
  with `instant`. The worker does not do it either.
- **Changing the worker**, `JobOutcome`'s cases, or the signatures of the
  existing `run` / `runNext`.
- **Fixing the same-millisecond order** (a sequence field on `cumulus_jobs`).
  It would change ADR 0040 §3's stored shape.
- **Editing `docs/adr/0040-queue.md`** (its §9 sample, or a pointer to
  0047). The readings go in the new record only.
- **#329** (the hung claim) and **#300 / #303**, which consume these calls.
- **Gitignoring or restructuring `.claude/agent-memory`.**

## Risks

- **The record's authorship.** ADR 0047 is written from the owner's
  decision at the plan gate, not from a `/design-api` session. If review
  asks for the session, the outline in step 1 is its input.
- **The ADR number.** 0047 was free on 2026-12-09; another M3 branch may
  take it first. Re-check at step 1 and again before merging.
- **`name` on the undecodable-record path.** `JobStore.ClaimError
  .undecodableRecord` carries an id and no name, so `JobRun.name` is `nil`
  there. Do not read the name out of the raw document to fill it; the plan
  keeps `JobStore.claim` as it is.
- **`queue.clock` is per-application state.** Two `performEnqueued` calls
  running at once on one application would overwrite each other's clock,
  and an `enqueue` from outside the drain during it is stamped with
  `instant`. A test drains from one task, so this is accepted; say it in
  the `///` comment in one sentence.
- **The wall-clock limit** (a job enqueued by the test, drained at an
  earlier instant, does not run) will surprise a port test that mixes a
  direct `enqueue` with a fixed past date. It follows from the ADR's words
  "available at `instant`". It is documented; #300's and #303's plans
  should use the default instant.
- **Runner refactor.** `run` has several early returns through a nested
  `fail` function. Returning the thrown error from each path is mechanical
  but easy to get wrong for the `.superseded`-after-throw path; the
  untouched `QueueIntegrationTests` are the guard.
- **#329.** A full `CumulusQueueTests` run can hang in a #293 test,
  unrelated to this change. Always run under `timeout`.
- **`Boom` is not `Equatable`.** Compare its `token`, or add `Equatable` to
  it in `QueueTestSupport.swift`; either is fine.
- **Warnings are errors.** A mutant or a draft that leaves a binding unused
  does not build; write `_ =` where a result is dropped.

## Complexity Assessment

medium — two short public functions and one small error type, but one
function needs the runner to keep an error it drops today, an `extends`
ADR record comes first, and the drain's failure order, clock override and
termination each need a pinned test against a real database.

## Amendment: review of PR #334 (owner: "Fix them, then mark the PR ready")

Two non-blocking review findings are fixed in this PR:

1. **Test the "worker lost the job" arm.** Add a case to `Tests/CumulusQueueTests/QueueTestHelperTests.swift`, e.g. `lostJobThrowsJobNotPerformedAfterTheDrain`. Insert a registered job record whose `attempts` already reaches or exceeds `maxAttempts`, so the claim pushes it past the limit and the runner fails it without running. Add a `RecordingJob` that must still run. Expect:
   - `performEnqueued` throws `JobNotPerformed` with `name` set to the job's name;
   - `perform` did not run;
   - the record is failed;
   - the other job ran.

   Add the new name to ADR 0047's "Pinned by" line for decision 2.
2. **Doc precision.** In `Sources/CumulusTesting/JobQueue+PerformEnqueued.swift` (around line 16), state that `JobContext.now` is `instant` truncated to whole milliseconds (BSON date precision), as a worker sees it. If ADR 0047 says "is the instant", make the same correction there.
