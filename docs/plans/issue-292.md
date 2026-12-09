# Issue #292: Queue: store, enqueue (now and delayed), atomic claim, retries with backoff

Planned against `origin/master` at `371d023` (2026-12-09). No open PR touches
`Sources/CumulusQueue`, `Sources/CumulusData` or `Package.swift`.

## Understanding

Build the storage half of ADR 0040 (`docs/adr/0040-queue.md`, decisions 1–5
and 11). Today `Sources/CumulusQueue/Job.swift` is a ten-line protocol and
nothing else; there is no `Tests/CumulusQueueTests`.

After this issue:

- `Job` is ADR 0040's protocol and `JobContext`, `JobQueue`, `QueueError` and
  `UnretryableError` exist.
- `app.cumulus.queue.jobs = […]` registers job types; `req.queue.enqueue(job)`
  and `app.cumulus.queue.enqueue(job)` write one `cumulus_jobs` document.
- A **package-scoped** store and runner can claim one job at a chosen
  instant, run it, and record the outcome (delete, retry with backoff, or
  park as failed). Nothing calls them in production yet: the worker loop is
  #293. The tests of this issue drive them directly.
- `db prepare` creates `cumulus_jobs.availableAt_1` (sparse) without the app
  listing a model.

Interpretations this plan is written against. Each is flagged because the
issue or the ADR leaves room:

1. **"Enqueue (now and delayed)" in the title is not a public delayed
   enqueue.** ADR 0040 §11 and the issue body agree: `enqueue(_:at:)` is not
   public. The store has a package-scoped `availableAt` parameter (tests need
   distinct instants; #294 and retries need the field), and that is all.
2. **Retry time is measured from the claim instant.** The issue says
   "`availableAt` = the claim instant + `retryDelay(after: attempts)`". ADR
   0040 §4's retry row says `now + retryDelay(attempts)` without saying which
   `now`; the claim block above it defines `now` as the claim's. The plan
   uses the claim instant (`JobContext.now`). Consequence: a job that runs
   for ten minutes and then throws is claimable again at once. Stated in
   Risks; not a conflict.
3. **Only part of `JobQueue` lands here.** ADR 0040's `JobQueue` also has
   `recurring` (#294), `concurrency` and `pollInterval` (#293). This issue
   adds `jobs` and `enqueue` only. `Recurring` and `cumulus_recurring` are
   #294's.
4. **"Not scheduled" in the unregistered criterion cannot be exercised yet**
   (no `recurring` until #294). The registry is one package-scoped computed
   list so #294 (scheduled types) and #300 (CumulusMail's framework job, ADR
   0042 §6) add a source without touching `enqueue`.
5. **Enqueue with no database connected traps**, as `req.db` does
   (`Sources/CumulusData/Request+Database.swift`): it is the same programmer
   error. ADR 0040 does not say; this follows the existing rule.
6. **The duplicate-name refusal is a `QueueError` case.** ADR 0040 §1 fixes
   the behaviour ("refused at boot, naming both") and names only
   `QueueError.unregistered(name:)`. This plan spells the second case
   `QueueError.duplicateName(name:first:second:)`. See ADR Coverage.

Two gaps in the M3 ledger, found while planning. Neither blocks this issue:

- **ADR 0040 §9's `enqueued(_:)` and `performEnqueued(at:)` have no owning
  issue.** #294 owns `runRecurring(at:)`; #300 and #303 consume
  `performEnqueued`; no acceptance criterion of #292, #293 or #294 asks for
  either. This plan builds the package-scoped runner those helpers would wrap
  and leaves the public CumulusTesting helpers out (Non-Goals). A follow-up
  issue is needed before #300.
- **`cumulus_recurring` is not registered here.** ADR 0040 §3 says the queue
  adds "its two models"; the second has no index and arrives with #294.

Facts verified by probe on 2026-12-09 (scratch consumer package against this
checkout, Swift 6.4.2 macOS, MongoKitten 7.16.3, BSON 8.2.2, local mongod
8.3.17; `-warnings-as-errors`, language mode 6). The implementer may rely on
them:

- A `package struct` with `@Model("cumulus_jobs")`, a `payload: Document`
  field, a `String`-raw-value `state` enum, optional `availableAt`, `claim`,
  `lastError`, `failedAt`, and `static var indexes { [Index(\.availableAt,
  sparse: true)] }` compiles clean outside CumulusData. A `nil` optional is
  stored as an absent key: a freshly inserted record has exactly the keys
  `_id, name, payload, state, availableAt, attempts, enqueuedAt`.
- `BSONEncoder().encode(job)` gives the payload `Document`;
  `BSONDecoder().decode(J.self, from: payload)` inside a generic function
  called with an `any Job.Type` (implicit existential opening) gives back an
  equal value, including an `ObjectID`, a `nil` optional and a `Date`.
- The claim, written as
  `db.mongo["cumulus_jobs"].findOneAndUpdate(where: ["availableAt": ["$lte": now]], to: ["$set": […], "$inc": ["attempts": 1]], returnValue: .modified).sort(["availableAt": 1] as Document).decode(JobRecord.self)`,
  compiles under strict concurrency inside a task group. Twenty concurrent
  callers over ten ready documents returned ten distinct documents and ten
  `nil`s; each had `attempts == 1`, `state == running`, `availableAt == now +
  60 s` and a claim. Sequential claims came out in ascending `availableAt`.
  A claim at an instant before every `availableAt` returned `nil`.
- `deleteOne(where: ["_id": id, "claim": <another id>])` reports `deletes ==
  0`; `updateOne` filtered on the right `{ _id, claim }` reports
  `updatableCount == 1`. After the fail write (`$unset availableAt, claim`)
  the record decodes with both `nil` and no later claim returns it.
- `explain` of the claim on mongod 8.3.17 with 50 failed documents present:
  `IXSCAN availableAt_1`, one key and one document examined. The sparse index
  serves the filter and the sort.
- `String(describing: Outer.Nested.self)` is `"Nested"`, so two nested job
  types can collide on the default name; `String(reflecting:)` gives
  `Module.Outer.Nested`, which is what the boot error should print.
- `Duration.seconds(attempt⁴ + 2)` for attempts 1–4 is 3, 18, 83, 258 s.
- **`Job` is also a name in the Swift standard library** (`_Concurrency.Job`,
  deprecated, renamed `ExecutorJob`). In a file that imports `CumulusQueue`,
  `Job` resolves to Cumulus's protocol with no warning — probed on Swift
  6.4.2 (macOS) and 6.2.4 (`swift:6.2-noble`): conformance, `any Job.Type`
  and `<J: Job>` all typecheck under `-warnings-as-errors`. In a file that
  does **not** import `CumulusQueue`, `Job` is not "cannot find type": it is
  `'Job' is deprecated: renamed to 'ExecutorJob'`. `JobContext`, `JobQueue`,
  `QueueError` and `UnretryableError` are "cannot find type" against
  Foundation, Vapor, MongoKitten and the Cumulus modules.

## Milestone

**M3 — Jobs, mail, subscribers** (PRD §5; acceptance: "a scheduled newsletter
reaches a real inbox from the Swift app").

Prose need: `SendNewsletterJob.perform_later(id)`
(`newsletter/sendable.rb`), `SendPostNotificationsJob.perform_later(id)`
(`post/notifiable.rb`) and every mailer `deliver_later` need a job stored by
one process and run once by another. ADR 0040's "Pulling need" section lists
the call sites. Ledger entry: `docs/issues/m3/README.md`, "#292 — Queue:
store, enqueue, atomic claim, retries".

## ADR Coverage

**ADR 0040 (accepted 2026-12-09) covers the app-developer API of this
issue**: `Job` (`name`, `maxAttempts`, `retryDelay(after:)`,
`perform(_:)`), `JobContext` (six fields), `JobQueue.jobs`,
`JobQueue.enqueue(_:)`, `app.cumulus.queue`, `req.queue`,
`UnretryableError`, and `QueueError.unregistered(name:)` (decision 1). ADR
0015 already permits `import MongoKitten` under `Sources/CumulusQueue/` and
`DriverBoundaryTests.driverImportsStayInsideCumulusDataAndQueue` already
allows it. ADR 0013 §8 covers the index declaration; ADR 0040 §3 covers the
package-scoped framework-model list, which is `package`, not app-facing.

**One spelling is not in any ADR:** the `QueueError` case for the boot
refusal of a duplicate stored name. ADR 0040 §1 decides the behaviour and
that it names both types; it does not spell the case. This plan uses
`duplicateName(name: String, first: String, second: String)`. That is an
error value an app never constructs and rarely matches on, so the plan
treats it as an implementation spelling under a decided behaviour and does
**not** stop for `/design-api`. The PR body must state the spelling so the
owner can object. If the owner wants it recorded, that is a short `extends
0040` record, not an edit to ADR 0040 (accepted ADRs are not edited,
`docs/adr/README.md`).

No other new app-facing API. `JobQueue.recurring`, `concurrency`,
`pollInterval`, `Recurring`, and the CumulusTesting calls of ADR 0040 §9 are
not introduced here.

No new package dependency: `MongoKitten` and `Vapor` are already in the
graph; `CumulusQueue` only starts declaring the products it imports.

## Files to Touch

Framework:

- `Package.swift` — `CumulusQueue` target: add the `MongoKitten` and `Vapor`
  products it now imports (same packages, no new dependency). Add the
  `CumulusQueueTests` test target (`CumulusQueue`, `CumulusData`,
  `CumulusCore`, `CumulusTesting`, `VaporTesting`, `MongoKitten`;
  `swiftSettings: strictWarnings`).
- `Sources/CumulusQueue/Job.swift` — replace the stub with ADR 0040's
  protocol and its three defaults; remove `static var queue` and `perform()`.
  The doc comment states the Rails analogue (ActiveJob), the at-least-once
  guarantee and that every job must be idempotent, and tells a renamed type
  to override `name`.
- `Sources/CumulusQueue/JobContext.swift` (new) — `public struct JobContext:
  Sendable` with `application`, `db`, `queue`, `logger`, `attempt`, `now`; a
  `package init`.
- `Sources/CumulusQueue/JobQueue.swift` (new) — `public struct JobQueue:
  Sendable` holding the `Application`; `jobs` (get / nonmutating set over
  `Application.storage`); `public func enqueue<J: Job>(_:)`; the
  `Application.Cumulus.queue` and `Request.queue` accessors; the
  package-scoped `registeredTypes` list and the package-scoped
  `enqueue(_:availableAt:on:)` the public call forwards to.
- `Sources/CumulusQueue/QueueError.swift` (new) — `public enum QueueError:
  Error, Hashable, Sendable, CustomStringConvertible` with
  `unregistered(name:)` and `duplicateName(name:first:second:)`; `public
  protocol UnretryableError: Error {}`.
- `Sources/CumulusQueue/JobRecord.swift` (new) — the `package`
  `@Model("cumulus_jobs")` struct with ADR 0040 §3's fields and the one
  sparse index.
- `Sources/CumulusQueue/JobStore.swift` (new) — package-scoped; the only
  file that calls the driver: insert, `claim(at:)`, and the three
  claim-filtered outcome writes (delete, retry, fail). Holds the 60-second
  lease as a package constant (#293 shortens it in tests).
- `Sources/CumulusQueue/JobRunner.swift` (new) — package-scoped; takes one
  claimed record, resolves its type, checks the crash-loop rule, decodes,
  builds the `JobContext`, calls `perform`, and records the outcome through
  the store. Returns a package `JobOutcome`. Logs every failure at `.error`
  with id, name and attempt (ADR 0040 §5).
- `Sources/CumulusQueue/QueueBootHandler.swift` (new) — a Vapor
  `LifecycleHandler` whose sync `didBoot` throws
  `QueueError.duplicateName` (the async default forwards to the sync one,
  and `app.testing()` runs only the sync path — the reason
  `AssetBootHandler` is written the same way).
- `Sources/CumulusData/Models.swift` — add the package-scoped framework-model
  list on `Application.Cumulus` (a second `StorageKey`) and a package
  `registerFrameworkModel(_:)` that adds a type once. `models` is untouched.
- `Sources/CumulusData/DatabaseCommands.swift` — `DatabasePrepareCommand`
  passes `models + frameworkModels` to `IndexPreparer.prepare`; its doc
  comment and help say framework collections are included.
  `DatabaseSeedCommand` is untouched.
- `Sources/CumulusData/Model+Write.swift` — widen
  `Date.snappedToBSONMillisecond` from internal to `package` so the queue
  stores instants that reload equal. No behaviour change.

Tests:

- `Tests/CumulusQueueTests/JobTests.swift` (new) — defaults and backoff
  arithmetic; no MongoDB.
- `Tests/CumulusQueueTests/QueueRegistryTests.swift` (new) — the boot
  refusal; no MongoDB.
- `Tests/CumulusQueueTests/QueueIntegrationTests.swift` (new) — every
  Mongo-backed criterion.
- `Tests/CumulusQueueTests/QueueTestSupport.swift` (new) — the per-case
  scratch database helper, the test job types, the capturing console.
- `Tests/CumulusDataTests/DriverBoundaryTests.swift` — widen
  `publicSurfaceMentionsOnlyTheAllowedDriverTypes` to scan
  `Sources/CumulusQueue` as well as `Sources/CumulusData`; the allowlist
  stays the same two rows.

Docs:

- `docs/cli/db-prepare-output.md` — say that collections the framework owns
  (`cumulus_jobs`) are prepared with the app's, and correct the "When"
  column of the `no models registered in app.cumulus.models` line (printed
  only when neither list has a model).
- `.claude/skills/cumulus-conventions/SKILL.md` — already states the
  guarantee (the "Jobs (ADR 0040)" bullet, lines 417–421: "Delivery is
  **at-least-once**: every job must be idempotent"). Verify it still reads
  so after the change; edit only if the shipped spelling differs. Expected:
  no change.
- `docs/issues/m3/README.md` — tick `#292`; add a box for the follow-up
  issue below.

## Order of Operations

0. Branch from `origin/master`. Confirm `nc -z localhost 27017` (or
   `CUMULUS_TEST_MONGO_URL`) so the integration suite runs rather than
   skips while you work.

1. **CumulusData seam.** In `Models.swift` add `package var
   frameworkModels: [any Model.Type]` (default empty) and `package func
   registerFrameworkModel(_ model: any Model.Type)`, which appends only when
   no element has the same `ObjectIdentifier`. In `DatabaseCommands.swift`
   pass `application.cumulus.models + application.cumulus.frameworkModels`.
   Widen `snappedToBSONMillisecond` to `package`. Verify: `swift build`;
   existing `CumulusDataTests` pass unchanged.

2. **Public types.** Rewrite `Job.swift`; add `JobContext.swift`,
   `QueueError.swift`. Defaults: `name` = `String(describing: Self.self)`,
   `maxAttempts` = 5, `retryDelay(after:)` = `.seconds(attempt⁴ + 2)` with
   integer arithmetic. Every public declaration gets `///` with its Rails
   analogue (`perform_later`, `retry_on … wait: :polynomially_longer`,
   `discard_on` for `UnretryableError`). Verify: `swift build`.

3. **`JobRecord`.** Fields: `id: ObjectID`, `name: String`, `payload:
   Document`, `state` (`ready | running | failed`, a `String` enum),
   `availableAt: Date?`, `attempts: Int`, `claim: ObjectID?`, `lastError:
   String?`, `enqueuedAt: Date`, `failedAt: Date?`. One index:
   `Index(\.availableAt, sparse: true)`. `package`, never `public` (it holds
   a `Document`).

4. **`JobQueue`, registry, boot check.** `jobs`' setter stores the list,
   calls `registerFrameworkModel(JobRecord.self)`, and installs
   `QueueBootHandler` once (guard with a storage flag, as
   `app.assets.configure()` does). `registeredTypes` is the one
   package-scoped list every lookup uses; today it is `jobs`. The boot
   handler walks it and throws `duplicateName` for the first two distinct
   types (`ObjectIdentifier`) sharing a `name`, printing each with
   `String(reflecting:)`. The same type listed twice is not a duplicate.
   Verify with `QueueRegistryTests`.

5. **Enqueue.** `enqueue(_:)` looks up `J.name` in `registeredTypes` and
   requires the entry to be `J` itself (identity, not just the name);
   otherwise it throws `QueueError.unregistered(name:)` **before any
   write**. It then encodes the job and inserts a `JobRecord` with `state:
   .ready`, `attempts: 0`, `enqueuedAt` and `availableAt` both
   `db.clock().snappedToBSONMillisecond`, and no `claim`, `lastError` or
   `failedAt`. The public call resolves the database from
   `application.cumulus.database.current` and traps with a message naming
   `connect()` when it is `nil`; the package overload takes `on db:
   Database` and an optional `availableAt`. Verify with
   `enqueueRoundTripsPayload` and `unregisteredJobIsRefusedAtEnqueue`.

6. **Claim.** `JobStore.claim(at now: Date, on db:)` is exactly ADR 0040
   §4: filter `{ availableAt: { $lte: now } }`, sort `{ availableAt: 1 }`,
   update `$set { state: "running", availableAt: now + lease, claim: <new
   ObjectID> }`, `$inc { attempts: 1 }`, returning the modified document.
   One `findOneAndUpdate`; no read-then-write, no retry loop, no second
   query. `now` is snapped to a BSON millisecond by the caller. Verify with
   `concurrentClaimsNeverShareAJob`, `claimsAreFIFO`,
   `retriedJobIsNotClaimedEarly`.

7. **Outcome writes.** Three store functions, each filtered on `{ _id,
   claim }` and each returning whether it matched (`deletes == 1` /
   `updatableCount == 1` — the matched count, never `updatedCount`):
   - succeed: `deleteOne`;
   - retry: `$set { state: "ready", availableAt, lastError }`, `$unset {
     claim }`;
   - fail: `$set { state: "failed", failedAt, lastError }`, `$unset {
     availableAt, claim }`.
   Heartbeat and release-at-shutdown are #293's; do not add them.

8. **Runner.** For one claimed record, in this order:
   1. `name` not in `registeredTypes` → fail, error text naming the stored
      name. (No type means no `maxAttempts`; it fails at once.)
   2. `attempts > type.maxAttempts` → fail without decoding or running,
      error text "worker lost the job" (ADR 0040 §4's crash-loop row).
   3. payload does not decode → fail, error text carrying the decoding
      error.
   4. `perform(JobContext(…))` with `attempt: record.attempts`, `now:` the
      claim instant, `db:` the store's database, `queue:` the app's queue,
      and a logger carrying the job's id and name as metadata.
   5. returns → succeed (delete).
   6. throws an `UnretryableError` → fail.
   7. throws anything else: `attempts >= maxAttempts` → fail; otherwise
      retry at claim instant + `retryDelay(after: attempts)`.
   `lastError` is `String(describing: error)`. `failedAt` is the claim
   instant. An outcome write that matches nothing returns
   `JobOutcome.superseded` and logs a warning; it does not throw. Every
   failure and retry logs at `.error` with id, name and attempt. The runner
   does not catch `CancellationError` specially — #293 decides that.
   Verify with the remaining integration tests.

9. **`db prepare`.** No new code beyond steps 1 and 4; add the test
   `dbPrepareCreatesTheJobsIndex` and update
   `docs/cli/db-prepare-output.md`.

10. **Boundary pin.** Widen the surface scan in `DriverBoundaryTests` to
    both directories. Prove it bites: temporarily make `JobRecord.payload`
    `public` on a `public struct`, see the test fail, revert. Record the
    mutant in the PR body.

11. **Docs and ledger.** Check the skill bullet; tick #292 in
    `docs/issues/m3/README.md`; file the follow-up issue for ADR 0040 §9's
    `enqueued`/`performEnqueued` and add its box.

12. **Gate.** `swift format --in-place --recursive Sources Tests Plugins`,
    then `bin/check`. Run the queue suite in a loop (`for i in $(seq 10); do
    swift test --skip-build --filter CumulusQueueTests || break; done`) and
    once with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x` to see every
    Mongo case skip and the rest pass. Build and run `CumulusQueueTests` in
    a `swift:6.2-noble` container on its native filesystem (pipe `git
    archive` in; `bin/check` no longer proves Linux) and state the result in
    the PR body. The CLI generator is not touched, so
    `CUMULUS_GENERATOR_BUILD=1` is not required.

## Test Strategy

Swift Testing throughout; real MongoDB; the driver is never mocked.

**Isolation — read this before writing a test.** The claim takes the oldest
claimable document in the whole collection, so two cases sharing
`cumulus_jobs` steal each other's jobs. Swift Testing runs suites and cases
in parallel, and #293, #294 and #300 will add more writers of the same
collection. Therefore **every Mongo-backed case gets its own database**:
`QueueTestSupport.withQueue(jobs:) { app, db in … }` derives a URL from
`TestDatabase.url` by replacing the path with
`cumulus_test_queue_<12 hex of a UUID>` (the `URLComponents` approach of
`Tests/CumulusCLITests/GeneratorTestSupport.swift`), connects with
`app.cumulus.database.connect(to:)` inside VaporTesting's `withApp`, sets
`app.cumulus.queue.jobs`, runs the body, and drops the database
(`db.mongo.drop()`) on both the success and the failure path. Do not use
`.serialized` and do not `deleteAll` on `cumulus_jobs` in `cumulus_test`.

Test jobs record what ran in a file-scope `Mutex` journal **keyed by a
per-case token carried in the job's payload**, because the journal is shared
by parallel cases. Pin instants to whole seconds
(`Date(timeIntervalSince1970: 1_800_000_000)` and offsets), pass them as the
claim's `now`, and never sleep.

Skip rule: the integration suite carries `.enabled("MongoDB unreachable at
CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }`. `JobTests`
and `QueueRegistryTests` need no database and always run.

`@Suite("Job defaults")` — `JobTests.swift`:
- `defaultNameIsTheTypeName`; `nameCanBeOverridden`.
- `defaultMaxAttemptsIsFive`.
- `defaultRetryDelayIsPolynomial` — attempts 1–4 give exactly 3, 18, 83,
  258 seconds.
- `retryDelayCanBeOverridden`.

`@Suite("Queue registry")` — `QueueRegistryTests.swift`:
- `duplicateJobNameIsRefusedAtBoot` — two distinct types whose `name` is
  equal; `try await app.asyncBoot()` throws `QueueError.duplicateName`, and
  its description contains both types' reflected names.
- `sameTypeListedTwiceBoots`; `distinctNamesBoot`.

`@Suite("Queue store and runner")` — `QueueIntegrationTests.swift`:
- `enqueueRoundTripsPayload` — read the raw document: its keys are exactly
  `_id, name, payload, state, availableAt, attempts, enqueuedAt`; `state ==
  "ready"`, `attempts == 0`, `availableAt == enqueuedAt ==` the injected
  clock; the payload decodes to a job `==` the one enqueued (use a job with
  an `ObjectID`, an optional and a `Date`). Also enqueue once through
  `req.queue` (a `Request(application:on:)`) to pin the accessor.
- `unregisteredJobIsRefusedAtEnqueue` — throws
  `QueueError.unregistered(name:)` with the type's name; the collection
  count is still 0.
- `concurrentClaimsNeverShareAJob` — ten jobs, twenty claims in a task
  group at one instant: ten non-nil results, ten distinct ids, ten distinct
  claims, every `attempts == 1`.
- `claimsAreFIFO` — jobs inserted out of order with distinct `availableAt`
  (via the package overload); sequential claims return ascending
  `availableAt`.
- `failedJobIsRetriedWithBackoff` — a job that always throws, run four
  times, each run claimed at the previous `availableAt`: after run *n* the
  document has `state == "ready"`, no `claim`, `lastError` containing the
  thrown error's text, and `availableAt ==` that run's claim instant + 3,
  18, 83, 258 s.
- `retriedJobIsNotClaimedEarly` — after a retry, a claim one millisecond
  before `availableAt` returns `nil`; a claim at `availableAt` returns the
  job with `attempts == 2`.
- `exhaustedJobIsParkedAsFailed` — the fifth failing run leaves `state ==
  "failed"`, `failedAt` set, no `availableAt` key and no `claim` key in the
  raw document; a claim a year later returns `nil`; the job ran exactly
  five times.
- `unretryableErrorFailsAtOnce` — failed after one run, `attempts == 1`.
- `unknownJobTypeFailsLoudly` — a record inserted with an unregistered
  name: the run leaves it failed, `lastError` contains that name, and the
  document still exists.
- `undecodablePayloadFailsLoudly` — a record whose payload lacks a required
  field: failed, `lastError` contains the missing key's name, document
  still exists, `perform` never ran.
- `crashLoopingJobIsFailedWithoutRunning` — a record inserted with
  `attempts == maxAttempts` and a past `availableAt`: the run fails it with
  "worker lost the job", and the journal shows no run.
- `succeededJobIsDeleted` — count 0 after the run; the journal shows one
  run with `attempt == 1`, `now ==` the claim instant, and a `db` that can
  read.
- `staleClaimCannotFinishJob` — claim at *t*; claim again at *t* + 61 s
  (lease expired, new claim id, `attempts == 2`); then each of the three
  outcome writes carrying the **first** claim reports no match and the
  document is unchanged: still present, still `running`, still the second
  claim. One assertion per write, so each filter is pinned separately.
- `dbPrepareCreatesTheJobsIndex` — set `app.cumulus.models = []` and
  `app.cumulus.queue.jobs = [X.self]`; run the registered `db` command
  group in-process with a capturing `Console` and `CommandInput(arguments:
  ["App", "prepare"])` (the idiom of
  `SeedIntegrationTests.commandPrintsTheSeededLine`). Expect a `create`
  line containing `cumulus_jobs.availableAt_1`; the live index is sparse on
  `{ availableAt: 1 }`; `app.cumulus.models` is still empty; a second run
  prints `nothing to do`. Run only success paths in-process: the command
  calls `exit(_:)` on a non-zero status.

Changed existing test: `DriverBoundaryTests
.publicSurfaceMentionsOnlyTheAllowedDriverTypes` scans one more directory.
It is a wider pin with the same allowlist, not a regression; it is what
makes "no MongoKitten or BSON type in CumulusQueue's public API" a checked
fact. No golden changes. No other existing test should need a change — if
`IndexIntegrationTests`, `SeedIntegrationTests` or a `db prepare` output pin
fails, the framework list leaked into a path it should not be on; fix the
code, not the pin.

Mutants to run by hand and list in the PR body (each must fail a named
test): drop the `claim` term from the delete filter
(`staleClaimCannotFinishJob`); change `$lte` to `$gte`
(`retriedJobIsNotClaimedEarly`); drop the sort (`claimsAreFIFO`); drop `$inc`
(`failedJobIsRetriedWithBackoff`: every delay becomes 2 s); the crash-loop
check's `attempts > maxAttempts` to `>=` (`exhaustedJobIsParkedAsFailed`:
the job runs four times, not five); skip the `$unset availableAt` on fail
(`exhaustedJobIsParkedAsFailed`).

## Non-Goals

- **No worker loop, polling, concurrency limit, heartbeat, shutdown release,
  `$inc { attempts: -1 }`, or stale-claim recovery test** (#293). Nothing in
  `App serve` runs a job after this issue. Do not add `concurrency` or
  `pollInterval` to `JobQueue`.
- **No `Recurring`, `Weekday`, `JobQueue.recurring`, `cumulus_recurring`
  model, or scheduler** (#294).
- **No public `enqueue(_:at:)`** (ADR 0040 §11). The package-scoped
  `availableAt` parameter stays `package`.
- **No public `enqueued(_:)` / `performEnqueued(at:)` in CumulusTesting**
  (ADR 0040 §9), and no `CumulusTesting → CumulusQueue` dependency. They are
  ADR-covered but unowned; file a follow-up issue ("CumulusTesting: enqueued
  and performEnqueued, ADR 0040 §9", blocks #300 and #303) and add its box
  to the M3 ledger. The runner of step 8 is what they will wrap.
- **No package-scoped framework-job list** for CumulusMail's
  `DeliverMailJob` (ADR 0042 §6, #300). Keep `registeredTypes` a single
  list so #300 can add to it.
- **No use of #295's query-level update API** for the claim. ADR 0040 §4
  settles it: the queue calls the driver directly.
- **No named queues, priorities, per-class concurrency limits, jitter, TTL
  on finished jobs, dashboard, `App jobs retry`, or failed-job CLI** (ADR
  0040 §1, §3, §5, consequences).
- **No change to `db seed`**: its per-collection counts stay the app's
  models only. No change to `app.cumulus.models`' meaning.
- **No `cumulus g job`** (#303), no change to the `cumulus new` template,
  the fixture app, or prose-swift.
- **Do not add `Sources/CumulusQueue` to `PublicTypeNameTests`.** That
  suite's enforcing check is "cannot find type" against Foundation and
  Vapor, and `Job` resolves to the standard library's deprecated
  `_Concurrency.Job` there, so the suite would fail on a name ADR 0040 has
  already accepted. ADR 0023's rule names Foundation and Vapor only.
- **Do not edit ADR 0040, 0015 or 0024.** Accepted records are not edited.
- **Do not gitignore or skip `.claude/agent-memory`**; stage explicit paths.
- **No soak test, multi-process probe, or `explain` pin** (#305).

## Risks

- **Parallel tests on one collection.** The largest practical risk. A case
  that claims from the shared `cumulus_test.cumulus_jobs` will pass alone
  and fail one run in several. The per-case database is not optional; the
  ten-run loop in step 12 is the check.
- **Equal `availableAt` has no defined order.** The sort is on
  `availableAt` alone (ADR 0040 §4, "as written there"), and BSON dates have
  millisecond resolution, so two jobs enqueued in the same millisecond come
  out in either order. `claimsAreFIFO` must use distinct instants. Do not
  add `_id` to the sort to "fix" it — that departs from the ADR's query and
  from its index. If the owner wants a tie-break it is an ADR change.
- **Retry measured from the claim instant** (Understanding, point 2): a
  long-running job that fails is retried without the backoff wait. Say so
  in the `retryDelay(after:)` doc comment. If the owner reads ADR 0040 §4's
  `now` as the failure instant instead, only the runner's one addition and
  two test expectations change.
- **`Job` and the standard library.** A job file that forgets `import
  CumulusQueue` fails with `'Job' is deprecated: renamed to 'ExecutorJob'`
  rather than "cannot find type". Mention the import in `Job`'s doc
  comment. Not a reason to rename: ADR 0040 chose the name, and with the
  import it resolves cleanly on 6.4.2 and 6.2.4.
- **Nested job types share a default name** (`String(describing:)` drops
  the parent). The boot check catches it; the error must print reflected
  names or both will read the same.
- **Boot handler and existing suites.** The handler is installed only when
  `jobs` is set, so no existing test boots it. Keep it that way: installing
  it unconditionally from `app.cumulus.queue` would run in every app.
- **Vapor boots before it dispatches a command**, so the duplicate check
  also runs for `db prepare` and `routes`. That is correct here (a bad
  registry should stop every command) and is the opposite of what #293
  needs for workers.
- **`db prepare --prune` now sees `cumulus_jobs`**: an index someone added
  to it by hand is listed as undeclared and dropped under `--prune`. That is
  the documented rule for every registered collection; note it in
  `db-prepare-output.md`.
- **The surface scan over-approximates.** `DriverBoundaryTests` matches any
  driver type *name* in a public declaration, derived from the checkout
  (`Document`, `ObjectId`, …). `ObjectID` (Cumulus's alias, capital D) does
  not match. If a public queue declaration trips it on a coincidental name,
  rename the parameter or drop the modifier; do not widen the allowlist.
- **`@unchecked Sendable` is not needed.** The probe compiled the storage
  accessor, the existential registry and the claim inside a task group with
  no annotation. If the implementation seems to need one, the design has
  drifted.
- **Linux.** Not probed for the full shape (only the `Job` name
  resolution). `Duration`, `Mutex` and existential opening are all in 6.2;
  the container run in step 12 is the proof. The `@Model` macro may print
  the harmless `Internal Error: dataCorrupted … "Corrupted JSON"` line (ADR
  0017).
- **Scratch databases left behind** if a test process is killed. They are
  all named `cumulus_test_queue_*`; say so in the support file's comment.

## Complexity Assessment

**high** — agreed with the label. The code is modest (about eight small
files) and the claim itself was probed working, but the issue carries a
concurrency-correctness contract (single-document atomicity, a lease, claim
filters on every later write), sixteen named tests whose isolation is easy
to get wrong, a new seam across two targets (`db prepare`'s framework
models), a wider boundary pin, and an API that #293, #294 and #300 all build
on.

## Amendment — review fixes (PR #319 review, approved by owner 2026-12-09)

The review of PR #319 found no blocking issues. The owner chose to fix two
non-blocking findings on this PR. The rest of the plan stands.

### Fix 1 — a claimed document that does not decode as `JobRecord` must fail, not loop

`JobStore.claim(at:)` (`Sources/CumulusQueue/JobStore.swift`) commits the
claim and then `.decode(JobRecord.self)`. If the stored document does not
decode (e.g. a future `JobRecord` adds a required field, or a document is
hand-damaged), the throw carries no id, nothing marks the job failed, and it
is re-claimed after every 60 s lease, forever.

Change:
- `claim(at:)` takes the claimed result as a raw `Document` first (same
  single `findOneAndUpdate`; ADR 0040 §4's filter, sort and update unchanged),
  then decodes it. When decoding fails, read `_id` and `claim` from the raw
  document and park it with the existing `{ _id, claim }`-filtered fail write:
  `state: failed`, `failedAt` = `now`, `$unset availableAt`, `lastError`
  naming the decoding error (e.g. "stored job does not decode: …"). Log at
  `.error` with the id. Do not report this as "nothing claimable": the
  caller must see that a job was consumed, so `JobRunner.runNext(at:)`
  reports it as a failed outcome and a worker loop (#293) keeps draining.
  Pick the smallest shape that fits the existing `JobRunner`/`JobOutcome`
  types; keep everything package-scoped (no public API change).
- If the raw document lacks a usable `_id` or `claim`, throw a package error
  naming the problem (cannot happen via this filter/update, since the update
  sets `claim`; do not add speculative handling beyond that).

Test (in `QueueIntegrationTests`, own scratch database as the others):
`undecodableRecordIsFailedNotRelooped` — insert directly into `cumulus_jobs`
a ready document with `availableAt` in the past that cannot decode as
`JobRecord` (e.g. missing `name`, or `attempts` as a string); run the runner
once; expect the document to be `state: failed` with `failedAt`, no
`availableAt`, and a `lastError` mentioning decoding; a second run at a time
past the lease claims nothing.

### Fix 2 — pin the identity half of the enqueue check

`JobQueue.enqueue(_:availableAt:on:)` refuses a job whose stored name is
registered to a *different* type (`ObjectIdentifier` comparison). No test
fails if that comparison is removed.

Test (in `QueueIntegrationTests` or `QueueRegistryTests`, whichever already
has a database):
`sameNameDifferentTypeIsRefusedAtEnqueue` — register type `A` with
`name = "Shared"`; enqueue an instance of an unregistered type `B` whose
`name` is also `"Shared"`; expect `QueueError.unregistered(name: "Shared")`
and zero documents in `cumulus_jobs`. Verify it fails with the
`ObjectIdentifier` comparison removed, then restore it.

### Out of scope for this amendment
- Review finding 3 (a job's `job.queue.enqueue` writes to the application's
  current database, not the runner's): recorded on #318, not changed here.
- The review's nits.
