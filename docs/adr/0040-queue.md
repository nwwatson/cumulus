# 0040 — CumulusQueue: Codable jobs, one leased collection, typed schedules, workers in `serve`

**Status:** accepted · 2026-12-09 · extends 0003 (jobs on MongoDB, no Redis);
amends 0026 decision 5 (after-callbacks) and PRD §4.5; leaves 0015 unchanged
(it already permits `import MongoKitten` in CumulusQueue)

Issue #289. Implemented by #292 (store, enqueue, claim, retries), #293
(workers), #294 (recurring jobs), #303 (`cumulus g job`) and #304
(`cumulus dev` and the generated app); attacked by #305 (risk). #296
(after-write hooks) closes on decision 8.

## Pulling need (M3)

M3's acceptance line is "a scheduled newsletter reaches a real inbox". That
takes a job that wakes every minute and finds newsletters that are due, a job
that sends one, and mail sent outside the request. Today CumulusQueue is a
ten-line protocol whose `perform()` has no database, no storage and no worker.

What prose-rails runs in M3's scope:

- **Enqueued with arguments:** `SubscriberMailer.confirmation`/`magic_link`
  `deliver_later` (`subscriber.rb`), `SendPostNotificationsJob.perform_later(id)`
  (`post/notifiable.rb`), `SendNewsletterJob.perform_later(id)`
  (`newsletter/sendable.rb`), `NewsletterMailer.campaign … deliver_later`
  (`email_service/smtp.rb`).
- **Recurring** (`config/recurring.yml`): `PublishScheduledPostsJob` and
  `SendScheduledNewslettersJob` every minute; `SendDigestsJob("weekly")` at
  `0 8 * * 1` and `SendDigestsJob("monthly")` at `0 8 1 * *`, in UTC.
  `sync_stripe_subscriptions` (daily, 3am) is M5. **`PrunePostVersionsJob`
  is not recurring**, and PRD §4.5 listed it by mistake. It is not enqueued
  either: nothing calls `perform_later` on it. Prose prunes inline, in
  `Post::Versionable#create_version!`, keeping the newest 50, and the M4
  port does the same with no job (corrected 2026-12-15, #397; this line
  first said the job "is enqueued per post").
- **No retry policy.** `ApplicationJob` declares none. The jobs are
  idempotent instead: a unique `NewsletterDelivery` row per subscriber,
  `subscribers_notified_at` claimed before enqueue, the `last_digest_at`
  cursor.
- **No delayed job in M3.** The one `set(wait:)` is ActivityPub federation
  (`post/federatable.rb`). Scheduled newsletters and posts are found by the
  every-minute jobs, not enqueued for later.
- **Jobs run in the web process in production.** `config/deploy.yml` sets
  `SOLID_QUEUE_IN_PUMA: true`; the separate `job` role is commented out.
  `config/queue.yml` gives the worker three threads.

## The surface

```swift
// app/jobs/SendNewsletterJob.swift — Rails: app/jobs/send_newsletter_job.rb
import CumulusData
import CumulusQueue

struct SendNewsletterJob: Job, Equatable {
    var newsletterID: ObjectID

    func perform(_ job: JobContext) async throws {
        // Deleted since it was enqueued: nothing to send, and nothing to retry.
        guard let newsletter = try await Newsletter.where(\.id == newsletterID).first(on: job.db) else { return }
        for try await batch in newsletter.pendingRecipients.batches(of: 500, on: job.db) {   // #295
            for subscriber in batch {
                guard try await newsletter.recordDelivery(to: subscriber, at: job.now, on: job.db) else { continue }
                try await NewsletterMailer(…).campaign(newsletter, to: subscriber).deliverLater(on: job.queue)   // #290
            }
        }
        try await newsletter.markSent(on: job.db)
    }
}

// Rails: send_scheduled_newsletters_job.rb
struct SendScheduledNewslettersJob: Job {
    func perform(_ job: JobContext) async throws {
        for var newsletter in try await Newsletter.readyToSend(at: job.now).all(on: job.db) {
            try await newsletter.send(on: job.db, queue: job.queue)   // claims scheduled → sending, then enqueues
        }
    }
}

// Rails: publish_scheduled_posts_job.rb
struct PublishScheduledPostsJob: Job {
    func perform(_ job: JobContext) async throws {
        for var post in try await Post.readyToPublish(at: job.now).all(on: job.db) {
            try await post.publish(on: job.db)
            try await post.notifySubscribersIfPublished(on: job.db, queue: job.queue)
        }
    }
}

// Rails: send_digests_job.rb — a recurring job with an argument
struct SendDigestsJob: Job, Equatable {
    var frequency: Subscriber.DigestFrequency   // .weekly | .monthly — Rails' ArgumentError cannot happen
    func perform(_ job: JobContext) async throws { … }
}
```

```swift
// app/config/configure.swift
app.cumulus.queue.jobs = [SendNewsletterJob.self, SendPostNotificationsJob.self]
app.cumulus.queue.recurring = [
    .everyMinute(PublishScheduledPostsJob()),
    .everyMinute(SendScheduledNewslettersJob()),
    .weekly(on: .monday, hour: 8, SendDigestsJob(frequency: .weekly)),
    .monthly(on: 1, hour: 8, SendDigestsJob(frequency: .monthly)),
]
```

```swift
// a controller action — Rails: SendNewsletterJob.perform_later(newsletter.id)
try await req.queue.enqueue(SendNewsletterJob(newsletterID: newsletter.id))

// post/notifiable.rb's after_commit, as a call the port makes after each save that can publish
extension Post {
    func notifySubscribersIfPublished(on db: Database, queue: JobQueue) async throws {
        guard status == .published, subscribersNotifiedAt == nil else { return }
        let claimed = try await Post.where(\.id == id, \.subscribersNotifiedAt == nil)
            .update(set: \.subscribersNotifiedAt, to: Date(), on: db)   // #295
        if claimed == 1 { try await queue.enqueue(SendPostNotificationsJob(postID: id)) }
    }
}
```

```swift
// a test (CumulusTesting), against the real test database
try await app.cumulus.queue.runRecurring(at: newsletter.scheduledFor!)
try await app.cumulus.queue.runRecurring(at: newsletter.scheduledFor!)   // the same tick: no second job
#expect(try await app.cumulus.queue.enqueued(SendNewsletterJob.self) == [SendNewsletterJob(newsletterID: newsletter.id)])
try await app.cumulus.queue.performEnqueued(at: newsletter.scheduledFor!)
```

The framework types:

```swift
public protocol Job: Codable, Sendable {
    static var name: String { get }                          // default: String(describing: Self.self)
    static var maxAttempts: Int { get }                      // default: 5
    static func retryDelay(after attempt: Int) -> Duration   // default: attempt⁴ + 2 seconds
    func perform(_ job: JobContext) async throws
}

public struct JobContext: Sendable {
    public let application: Application   // how a job reaches mail and settings, as Request.application does
    public let db: Database
    public let queue: JobQueue            // to enqueue further jobs
    public let logger: Logger             // carries the job's id and name as metadata
    public let attempt: Int               // 1 on the first run
    public let now: Date                  // the instant the job was claimed
}

public struct JobQueue: Sendable {        // app.cumulus.queue and req.queue
    public var jobs: [any Job.Type] { get nonmutating set }
    public var recurring: [Recurring] { get nonmutating set }
    public var concurrency: Int { get nonmutating set }          // default 10 (was 3, see Workers)
    public var pollInterval: Duration { get nonmutating set }    // default 1 second
    public func enqueue<J: Job>(_ job: J) async throws
}

public struct Recurring: Sendable {
    public static func everyMinute(_ job: some Job) -> Recurring
    public static func weekly(on day: Weekday, hour: Int, minute: Int = 0, _ job: some Job) -> Recurring
    public static func monthly(on day: Int, hour: Int, minute: Int = 0, _ job: some Job) -> Recurring
}

public protocol UnretryableError: Error {}   // thrown from perform: fail now, do not retry
```

## Decisions

### 1. A job is a Codable struct; the app lists its types

A job's stored arguments are its own fields, encoded to BSON with the job. The
stored name is `static var name`, which defaults to the type's name; a job
renamed in Swift overrides `name` to keep its old jobs runnable.

Swift cannot turn a stored name back into a type at runtime, so the app lists
its job types in `app.cumulus.queue.jobs`, beside `app.cumulus.models`. A type
that appears in `recurring` is registered by being scheduled and need not be
listed. At boot, two types with the same stored name are refused, naming both.
`enqueue` of an unregistered type throws `QueueError.unregistered(name:)`, so a
forgotten registration fails in the first test that enqueues it, not in a
worker in production.

The stub's `static var queue` is removed. Prose uses one queue, `default`;
named queues arrive with a need for them.

*Rejected:* a `@Job` macro emitting the registration. It saves one line per
job in `configure`; more magic than it's worth. *Rejected:* registering types
lazily on first enqueue — a worker in another process (or after a restart)
would not know the type.

### 2. `perform` gets a `JobContext`

The context carries what a job needs without a `Request`: the database, the
queue (a job may enqueue), a logger tagged with the job, the attempt number,
the claim instant, and the `Application` — the one way to reach app services
such as mail delivery, as `Request.application` is for controllers.

`now` is the instant of the claim, and tests set it (decision 9). A job
compares "due" times against `job.now`, not `Date()`, so a test can run it at
a chosen instant.

*Rejected:* `perform()` with globals or task-locals for the database. ADR
0013 §10 keeps the database explicit; a job should not be different.

### 3. Storage: `cumulus_jobs` and `cumulus_recurring`

One document per job in `cumulus_jobs`:

| Field | Meaning |
|---|---|
| `_id` | the job's id |
| `name` | the type's stored name |
| `payload` | the encoded job |
| `state` | `ready`, `running` or `failed` — for people reading the collection; no query depends on it |
| `availableAt` | when the job may next be claimed; absent once failed |
| `attempts` | claims so far |
| `claim` | a fresh id per claim; absent when not running |
| `lastError` | the last failure's description |
| `enqueuedAt`, `failedAt` | timestamps |

and one document per schedule in `cumulus_recurring`: `{ _id: <key>,
lastRunAt: <tick> }`.

Both are framework `Model` types at package visibility. CumulusData gains a
package-scoped list of framework models that `db prepare` prepares with the
app's own `app.cumulus.models`; the queue adds its two models when `jobs` or
`recurring` is set. `cumulus_jobs` declares one index,
`Index(\.availableAt, sparse: true)`; `cumulus_recurring` needs only `_id`.

A job that succeeds is deleted. A failed job stays, with its error, and
nothing deletes it automatically.

*Rejected:* Solid Queue's split into ready, scheduled, claimed and failed
tables. The split exists to keep row locks short in SQL; one document updated
atomically needs none of it. *Rejected:* keeping finished jobs under a TTL
index. Nothing reads them; Prose's only interaction with finished jobs is
pruning them hourly.

### 4. Claiming is one `findAndModify`, and a claim is a lease

`availableAt` means "when this job may be claimed": for a ready job, when it
may run; for a running job, when its claim expires. The claim:

```
filter: { availableAt: { $lte: now } }
sort:   { availableAt: 1 }
update: { $set:  { state: "running", availableAt: now + 60s, claim: ObjectId() },
          $inc:  { attempts: 1 } }
returns the updated document
```

Every write after the claim filters on `{ _id, claim }`:

| Outcome | Write |
|---|---|
| success | `deleteOne` |
| heartbeat, every 20 s | `$set { availableAt: now + 60s }` |
| retry | `$set { state: "ready", availableAt: now + retryDelay(attempts), lastError }`, `$unset { claim }` |
| fail | `$set { state: "failed", failedAt, lastError }`, `$unset { availableAt, claim }` |
| released at shutdown | `$set { state: "ready", availableAt: now }`, `$unset { claim }`, `$inc { attempts: -1 }` |

What each part prevents:

| Part | Failure it prevents |
|---|---|
| filter and update in one atomic `findAndModify` | **double claim**: the update moves `availableAt` past `now`, so a second claimer's filter no longer matches the document |
| `availableAt: now + 60s` on a running job | **a job lost when its worker dies**: the lease expires and the ordinary claim query takes the job again; no sweeper process |
| `claim` in every later filter | **a stale worker finishing a job it no longer holds**: after a reclaim, the old worker's delete, retry or fail matches nothing |
| `$inc: { attempts: 1 }` at claim | **a crash loop**: a job that kills its worker counts attempts; a claimed job whose `attempts` already exceeds `maxAttempts` is failed without running ("worker lost the job") |
| the heartbeat | **a long job stolen while alive**: `SendNewsletterJob` over a large list outlives 60 s; renewal keeps the lease |
| sort on `availableAt` and the sparse index | oldest-first order, and a claim that never scans failed jobs |

If a heartbeat matches nothing (the worker stalled past its lease and another
took the job), the worker logs a warning and lets the job finish. The
guarantee is **at-least-once**: every job must be idempotent. Prose's are.

The queue calls MongoKitten's `findOneAndUpdate`, `updateOne` and `deleteOne`
directly. ADR 0015 already permits `import MongoKitten` in CumulusQueue, and
no driver type appears in the queue's public API.

### 5. Failure: five attempts, polynomial backoff, an opt-out, nothing dropped

A job that throws is retried after `retryDelay(after: attempts)` until
`maxAttempts`. The defaults are ActiveJob's `retry_on` count and its
`:polynomially_longer` curve without jitter: 5 attempts, delays of 3, 18, 83
and 258 seconds. A job type overrides either static requirement. Jitter is left
out: one server, few jobs, and tests that can compute the next run.

An error conforming to `UnretryableError` fails the job at once. SendGrid's
4xx responses (#299) are the first.

A stored job whose `name` is not registered, or whose payload no longer
decodes, is failed at once with an error naming the type or the decoding
error. It is never dropped silently. Every failure is logged at `.error` with
the job's id, name and attempt.

### 6. Recurring jobs: typed schedules in UTC, one tick per schedule across processes

Schedules are values: `.everyMinute`, `.weekly(on:hour:minute:)` and
`.monthly(on:hour:minute:)`. They cover every schedule Prose has in M3;
`.daily` arrives with M5's Stripe sync. *Amended 2026-12-16 (#435): it
has. `.daily(hour:minute:)` ticks once a day at that UTC time; its key is
`<JobName> daily HH:MM`.* `monthly` accepts days 1–28 only —
anything else traps, like a malformed `Index` (ADR 0021) — so there is no
month-end rule to define. All schedules are in UTC, as Prose's are, so there
is no daylight-saving rule either.

A schedule's key is its job's stored name and its cadence
(`SendDigestsJob weekly mon 08:00`). Boot refuses two schedules with the same
key, naming both.

Every process that runs workers also runs the scheduler. For each schedule,
the scheduler sleeps to the next tick, then claims it:

```
update: { _id: <key>, lastRunAt: { $lt: <tick> } } → { $set: { lastRunAt: <tick> } }
```

If that matched one document, it enqueues the job; if none, another process
already did. That conditional update is what prevents a **double recurring
enqueue** — no leader election, no timing assumption.

- **A tick missed while the app was down runs once, late.** At start, the
  scheduler claims the latest past tick if `lastRunAt` is older. A deploy
  across Monday 08:00 does not skip that week's digest, and ten missed minutes
  run `PublishScheduledPostsJob` once, not ten times.
- **A schedule seen for the first time does not run its past tick.** Its
  document is inserted with the latest past tick as `lastRunAt`. Deploying on
  a Wednesday does not send Monday's digest. Two processes inserting at once
  collide on `_id`, and the loser carries on.
- **A crash between the claim and the enqueue loses that tick.** Accepted:
  the every-minute jobs catch up a minute later, and the digests move a
  cursor, so the next run covers the gap.
- **A failed enqueue releases its claim; it does not lose the tick.** If the
  enqueue after a claim throws, the scheduler sets the claim back to the
  schedule's previous tick, but only while `lastRunAt` still equals this tick:
  `{ _id: <key>, lastRunAt: <tick> } → { $set: { lastRunAt: <previous tick> } }`.
  The condition means a release never undoes a later claim by another process.
  It then rethrows, and the next pass claims the tick again. If the insert
  landed but its reply was lost, the tick is enqueued twice. That is accepted,
  because jobs are idempotent (decision 4). If the release itself fails, the
  tick may be lost, as in a crash.
- **One failing schedule does not stop the others.** A pass attempts every
  schedule and throws after the last one if any failed. Without this, a
  schedule whose enqueue always fails (a payload that will not encode) would
  re-claim, fail and release on every pass, and starve the schedules declared
  after it.

  *Added 2026-12-09 while implementing #294 (PR #330), from its review.*

*Rejected:* cron strings. A five-field parser, with day-of-week and month-end
cases, to serve two lines the typed constructors express and the compiler
checks. *Rejected:* Solid Queue's rule that missed ticks are dropped — a
deploy across 08:00 Monday would skip a week's digest without a word.

### 7. Workers run inside `App serve`

`App serve` starts the workers and the scheduler; no other command does
(`db prepare`, `db seed`, `routes`, `assets build`), and neither do tests.
How the queue tells `serve` from other commands is #293's to settle, with a
test that `db prepare` starts no worker.

- **Concurrency** is `app.cumulus.queue.concurrency`, default 3 (Prose's
  `JOB_CONCURRENCY` threads). At most that many jobs are in `perform` at once.
  *Amended 2026-12-28 (concurrency review): the default is 10. In Rails each
  running job holds a thread and a database connection; here a job that waits
  for a mail service holds neither. All jobs share one queue in the order
  they are due, so the number decides how long a password-reset mail waits
  behind a newsletter: with 200 mails of 0.2 s in front, 14.0 s at 3 and
  4.2 s at 10. Jobs share the processor with requests, so an app whose jobs
  compute for a long time sets a lower number. Rejected for now: priorities
  or a second queue, until an app needs one.*
- **Polling:** a worker with a free slot claims; when nothing is claimable it
  waits `pollInterval` (default 1 second) before trying again.
  *Amended 2026-12-28 (performance review): an enqueue in the same process
  ends that wait, so a job that is due starts within milliseconds instead of
  half an interval on average. Every process that serves also works, so this
  covers a job enqueued by a request or by another job. Polling stays, and
  correctness rests on it alone: it finds jobs enqueued by another process,
  jobs that become due (`enqueue(_:at:)`, retries) and expired leases. The
  API does not change. Rejected: a shorter default interval (every idle app
  would query MongoDB more often, for a delay still many times longer), and
  a change stream (it needs a replica set, and the generated compose file
  runs a single MongoDB).*
- **Shutdown:** on SIGTERM the workers stop claiming and give running jobs
  8 seconds. Jobs still running are cancelled and their claims released
  (decision 4), without counting the attempt, so a deploy does not use up a
  job's retries. Whatever stops the process must wait longer than the grace
  plus a margin before it kills it. Docker's own default is not long enough
  (about 3 seconds, measured on Docker Desktop engine 29.8.2, #304), so the
  generated `compose.yaml` sets `stop_grace_period: 30s`, `cumulus dev`
  waits 30 seconds, and the generated README tells users of a bare container
  to pass `-t 30` or `docker run --stop-timeout 30`. *Amended 2026-12-09
  (#335): this bullet gave "under Docker's default 10-second stop timeout"
  as the reason for 8 seconds. The grace is unchanged.* *Amended 2026-12-10
  (#345): the three figures were 15; see "Shutdown is bounded" for why they
  are 30.* *Amended 2026-12-18 (#603): a job released when the grace ends
  may already have finished its work, or may finish it after the
  cancellation, since a driver call is not interrupted. It has then run and
  is stored `ready`, and the next claim runs it again. That is decision 4's
  at-least-once, not a new loss.
  `QueueSchedulerTests.scheduledJobReleasedAtShutdownRunsAgain` pins it.*
  *Amended 2026-12-26 (#621): the runner takes its claim back from the
  worker as soon as `perform` returns, before it stops the heartbeat. Until
  now it did so after the heartbeat had stopped, so a grace that ended
  during a heartbeat write released a job that had already finished. The
  outcome is still written after the heartbeat stops, so a renewal cannot
  race it. The worker empties its list of held jobs before it cancels any,
  so a job whose claim was taken back in time returned before the worker
  cancelled it, and its result can be trusted. A job that threw in time is
  likewise a real failure: it is retried or failed, with the attempt
  counted. A job still in `perform` when the grace ends is released and runs
  again, even if it then finishes, as #603 recorded. If the heartbeat or the
  outcome write does not return before `stop()` gives up, the job stays
  `running` until its lease expires, then is claimed again with the attempt
  counted. Delivery stays at-least-once.* *Rejected (#621): letting a job
  that returns after its release delete its own record. The delete can be
  made safe against another worker's claim by matching only a `ready`,
  unclaimed record. The fault is in the result: a job that sees the
  cancellation and stops early also returns without throwing, and the queue
  cannot tell that from finishing. Today its work runs again; with the
  delete it would be lost without a word. It would also not help once
  another worker had claimed the job, which can happen within one
  `pollInterval`.*
- **Shutdown is bounded.** `stop()` does not wait without limit for work
  that does not return. The scheduler waits 2 seconds for a pass in flight.
  The worker waits the 8-second grace, then 2 more seconds for the releases
  to be written and the cancelled jobs to return. After that each logs an
  error and returns, so the process can exit: 12 seconds at worst. What is
  lost is what a kill loses: a job not released stays `running` until its
  lease expires and runs again with the attempt counted (decision 4); a tick
  claimed and not enqueued is lost (decision 6). The reason: a MongoKitten
  7.16.3 call whose connection is closed under it fails only at the driver's
  30-second query timeout, and never once its task has been cancelled; and a
  job may ignore cancellation. *Rejected:* a deadline around each driver
  call. It would bound a claim but not a job stuck in its own query, and an
  abandoned claim can still claim a job on the server. *Added 2026-12-09
  while implementing #329.* The 12 seconds is the queue's share of
  shutdown, not the process's: Vapor stops its HTTP server after the
  lifecycle handlers, and with requests in flight that can add up to its
  `shutdownTimeout` (10 seconds by default). *Amended 2026-12-10 while
  implementing #345.* **The generated app's stop budget is 30 seconds.** The
  worst case is 2 + 8 + 2 + 10 = 22 seconds: the queue's 12, then the HTTP
  server's 10, which Vapor starts only after the lifecycle handlers return
  and which keeps accepting requests meanwhile. It happens when MongoDB
  accepts connections and never answers: `/up` pings the database with no
  deadline of its own, so the health check is a request in flight most of
  the time. The probe measured 22.3 seconds three times with the generated
  `docker compose stop` exiting 0, and the old 15-second timeout killing
  the same setup (exit 137): `docs/demos/m3/stop-budget/transcript.txt`.
  30 leaves about 8 seconds for a loaded host. The timeout is a ceiling: a
  clean stop takes 0.2 seconds idle and about 9 with a job running. An app
  that raises Vapor's `shutdownTimeout` raises the stop timeout by the same
  amount; nothing enforces it. `CumulusCLITests` pin the generated
  `stop_grace_period`, `DevRunner.gracePeriod` and the README against the
  worst case computed from `WorkerTimings` and Vapor's default, so a change
  to either fails a test. *Rejected:* lowering `shutdownTimeout` in the
  generated `configure.swift` (to fit 15 seconds it would be about 1
  second, cutting off healthy slow requests on every deploy, and it adds a
  line to every app for an outage); making the queue's handler start the
  HTTP server's stop so the two overlap (it ties CumulusQueue to the order
  inside Vapor's `ServeCommand` and changes what an app serves during the
  grace); a deadline on `/up`'s ping (any request that touches MongoDB is in
  flight the same way, and cancelling a task does not interrupt a MongoKitten
  call); accepting the kill (it is one number, and a slow job plus a slow
  request on a healthy stack would be killed too). Measured on Docker Desktop
  only.
- **No database:** a worker that cannot reach MongoDB logs each failed claim
  and keeps trying with the same interval; `/up` (ADR 0019) already reports
  the database down.

`cumulus dev` needs nothing new: it runs `serve`. The generated compose file
keeps two services, app and MongoDB (PRD goal 3).

*Rejected:* a separate `App jobs` worker command and compose service. Prose
does not use one — its `job` role is commented out — and it would make every
deploy three containers. It arrives with a second server.

### 8. After a write, enqueue with an explicit call — no after-save hook

ADR 0026 deferred `afterCreate` and `afterSave` to "M3's post notification".
That need is met without them. The port calls
`notifySubscribersIfPublished(on:queue:)` after each save that can publish (the
admin update, `PublishScheduledPostsJob`). The call claims
`subscribersNotifiedAt` atomically (#295), so calling it after a save that
changed nothing does nothing, and calling it twice enqueues once.

A hook would need either CumulusData to depend on CumulusQueue (the edge runs
the other way in `Package.swift`), or an enqueue abstraction in CumulusData
for this one caller. Detecting Prose's `saved_change_to_status?` would also
need the previous document, which ADR 0026 decision 7 chose not to keep. #296
closes on this decision. ADR 0026's sentence on after-callbacks now reads that
they arrive with a need an explicit call cannot meet.

### 9. Tests drain the queue against the real database

CumulusTesting gains three calls on `JobQueue`:

- `enqueued(_ type: J.Type) async throws -> [J]` — the ready jobs of a type,
  decoded, oldest first;
- `performEnqueued(at instant: Date = Date()) async throws` — claims and runs
  every job available at `instant`, including jobs those jobs enqueue, until
  none is left; a job that throws is recorded as a worker would record it,
  and the error is rethrown;
- `runRecurring(at instant: Date) async throws` — what the scheduler does at
  `instant`: claims each due tick and enqueues its job.

Each uses the app's real test database; the queue is never replaced by an
in-memory fake (CLAUDE.md). There is no inline mode: a test that wants a mail
sent calls `performEnqueued`.

### 10. `cumulus g job`

`cumulus g job SendNewsletter newsletter:references` writes
`app/jobs/SendNewsletterJob.swift` (the struct, a `newsletterID: ObjectID`
field, an empty `perform`) and `Tests/AppTests/SendNewsletterJobTests.swift`,
then prints the `app.cumulus.queue.jobs` line under `Next steps:`, as `g model`
prints the `app.cumulus.models` line (ADR 0033). The name may be given with or
without the `Job` suffix. A field is `g model`'s `name[:type[?]]` without
modifiers (`:index`, `:unique`, a default), which a job's stored arguments do
not use. The generated job test fails with "not registered" until the printed
line is added. `Job`, `JobContext`, `Mail` and `EmailAddress` are reserved type
names for `g model` and `g scaffold`, because a model with one of those names would
hide the framework's. #303 implements it. *Amended 2026-12-10 (#303): the
example was `newsletterID:ObjectID`, which ADR 0033's grammar refuses. The
generator now refuses that spelling with a hint to use `:references`.*

### 11. No public delayed enqueue in M3

Delayed execution exists — retries set `availableAt` in the future — but
`enqueue(_:at:)` is not public. No M3 caller needs it (Prose's only
`set(wait:)` is federation), and the scheduled newsletter is found by polling,
as Prose finds it. It becomes public with the first caller.

*Amended 2026-12-16 (#481): public as `enqueue(_:at:)`; ADR 0080.*

## Rails analogue and the divergence

ActiveJob with Solid Queue: `perform_later`, `retry_on`, `discard_on`,
`config/recurring.yml`, `bin/jobs`, `SOLID_QUEUE_IN_PUMA`. Where Cumulus
differs, on purpose:

- **Arguments are typed fields**, not GlobalID-serialised positional
  arguments; enqueueing the wrong argument does not compile.
- **The registry is explicit** and checked at boot and at enqueue, where Rails
  constantizes a stored string in the worker.
- **Schedules are Swift values**, so a schedule naming a deleted job does not
  compile; there is no cron or natural-language parser.
- **Locking is a lease on one document**, not `FOR UPDATE SKIP LOCKED`, and
  one collection replaces Solid Queue's eleven tables.
- **Missed recurring ticks run once, late**; Solid Queue drops them.
- **`UnretryableError`** is a protocol the error adopts, where Rails lists
  exception classes on the job with `discard_on`.

## Changes to earlier decisions

- **PRD §4.5** now says: recurring jobs use typed schedules (`.everyMinute`,
  `.weekly`, `.monthly`), replacing Prose's `publish_scheduled_posts` and
  `send_scheduled_newsletters`; `prune_post_versions` is not recurring;
  workers run inside `serve`; delayed jobs are internal until a caller needs
  them.
- **ADR 0026 decision 5:** "No after-callbacks" stands; its reason now points
  here instead of at M3.
- **The `Job` stub:** `static var queue` and `perform()` are replaced.

## Consequences

- Every job must be idempotent. The `Job` doc comment and the
  cumulus-conventions skill say so (#292).
- A job that runs past its lease while its worker is stalled can run twice.
  #305 measures the claim under eight workers and `kill -9`.
- A failed job stays in `cumulus_jobs` until someone deletes it. There is no
  `App jobs retry` or dashboard; the error is in the log and the document.
- Ticks lost to a crash between claim and enqueue are not recovered; the jobs
  Prose schedules tolerate that (decision 6).
- Issues #292–#294, #296, #303, #304 and #314 are updated to match: no public
  `at:` in #292; typed schedules and a scheduler in every serving process in
  #294; no worker command or compose service in #293 and #304; #296 closes on
  decision 8; the demo restarts the app, not a worker.
