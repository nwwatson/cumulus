# Issue #300: Mail: deliverLater — mail sent through the queue

Planned against `master` at `ad552f7` (2026-12-09), which has the queue
store, runner, worker and recurring jobs (#292–#294, #304, #305), the queue
test calls (#318, ADR 0047), and mail with its file, log, recording and
SendGrid deliveries (#297–#299). Design: ADR 0042 decision 6
(`docs/adr/0042-mail.md`), ADR 0043 decisions 2 and 5
(`docs/adr/0043-mail-sender-and-header-safety.md`), ADR 0040 decisions 1, 5,
7 and 9 (`docs/adr/0040-queue.md`), ADR 0047. Where the issue and an ADR
differ, the ADR wins; the table under Understanding says where.

## Understanding

`Mail` gains one public method:

```swift
public func deliverLater(on queue: JobQueue) async throws
```

It stores the rendered mail as one job in `cumulus_jobs` and returns. A
worker (inside `App serve`) or a test's `performEnqueued()` later decodes the
mail and sends it with `deliverNow(on: job.application.cumulus.mail)`. Nothing
of this exists today: `deliverLater` is mentioned only in doc comments and
ADRs, `CumulusMail` does not depend on `CumulusQueue`, and the queue has no
way for a framework target to add a job type (`JobQueue.registeredTypes` is
`jobs + recurring` with a comment saying the framework's own types "are
added here once").

The job is ADR 0042's `DeliverMailJob`: a `package` struct in CumulusMail
holding one `Mail`, stored under the name `Cumulus.DeliverMail`, with the
queue's default 5 attempts and backoff. Its `perform` rethrows
`MailDeliveryError.rejected`, `.noSender` and `.unsafeHeaderValue` as an
`UnretryableError` (ADR 0043 decision 5 widened ADR 0042's set), so those
fail the job at once; `.unavailable`, `.transport` and `.notWritten` are
thrown unchanged and retried.

### Where the issue's criteria and the ADRs differ

| Issue text | ADR | The plan follows |
|---|---|---|
| "equal in from, to, subject, **headers, metadata** and both parts" | ADR 0042 decision 5: `Mail` has no `from`, no headers dictionary and **no metadata** (both rejected by name). | The ADR. `queuedMailEqualsImmediateMail` compares what exists: the `Mail` value (`to`, `subject`, `html`, `text`, `listUnsubscribe`), the `from` the delivery was handed, the `package` header pairs `Mail.headers` derives from `listUnsubscribe`, and the outbox's `linkPaths`. There is no metadata to compare. |
| "a non-retryable [error] fails it without retry" | ADR 0043 decision 5: the set is `rejected`, `noSender`, `unsafeHeaderValue`. | The ADR's set of three. |
| (not in the issue) | ADR 0043 decision 2: `deliverLater` runs the header scan at enqueue on every field but the sender. | The ADR: the scan is part of this issue. |
| "there is no inline mode" | ADR 0040 decision 9, ADR 0047. | Same. Tests drain with `performEnqueued()`. |
| "Per-mail priority, `deliver_later(wait:)`" out of scope | ADR 0040 decision 11: no public delayed enqueue. | Same. Checked in prose-rails: the six `deliver_later` callers (`app/models/subscriber.rb:28,31`, `app/jobs/send_digests_job.rb:34`, `app/jobs/send_post_notifications_job.rb:7`, `app/jobs/comment_reply_notification_job.rb:12`, `app/services/email_service/smtp.rb:3`) pass no arguments. |

### Three readings the ADRs leave open (for the approval gate)

ADR 0042 decision 6 says "CumulusMail registers it … through a
package-scoped list in CumulusQueue (#300)". It does not say what runs that
registration, and Swift has no module initializer: some call the app already
makes has to do it. ADR 0040 decision 1 rejects registering on first
enqueue ("a worker in another process, or after a restart, would not know
the type"), so it cannot be `deliverLater` itself.

- **R1. Setting a sender registers the job.** Assigning a non-nil
  `app.cumulus.mail.defaultFrom` registers `DeliverMailJob`, registers
  `cumulus_jobs` with `db prepare`, and installs the queue (boot check,
  `serve` wrapped to start the workers), exactly as assigning
  `app.cumulus.queue.jobs` does today. Every app that can deliver a mail sets
  a sender (ADR 0043 decision 1 refuses delivery without one), and every
  process of that app runs the same `configure`, so a worker always knows
  the type. Assigning `nil` registers nothing.
  *Alternative considered:* also registering from the `delivery` setter. The
  generated app sets `delivery = .file(…)` in development, so every fresh
  `cumulus new` app would start polling workers in development and not in
  production, and the README's "A new app sets neither and runs none" would
  become false. The sender alone keeps a fresh app as it is.
- **R2. `deliverLater` in an app that never set a sender throws
  `MailDeliveryError.noSender`, storing nothing.** Without this, the enqueue
  would throw `QueueError.unregistered(name: "Cumulus.DeliverMail")`, whose
  text tells the developer to add the type to `app.cumulus.queue.jobs`: a
  type they cannot name and must not list. Under R1, "the mail job is not
  registered" means "no sender was ever set", so `noSender` is true and its
  existing text ("set app.cumulus.mail.defaultFrom in configure") is the
  fix. ADR 0043 decision 2 says the enqueue scan covers every field "except
  the sender"; this is not that scan (a sender's control characters are
  still found only at delivery), but it is a refusal at enqueue that ADR
  0043 does not list, so it is flagged. A sender set and later cleared still
  enqueues, and the job then fails with `noSender`, unretried, as ADR 0043
  decision 5 says.
- **R3. The unretryable wrapper is not public.** ADR 0042 and 0043 say the
  three cases are "rethrown as an `UnretryableError`" and name no type.
  `MailDeliveryError` cannot adopt the protocol (three of its cases are
  retried), so `perform` throws an internal wrapper,
  `UndeliverableMail: UnretryableError, CustomStringConvertible`, holding
  the `MailDeliveryError` and forwarding its `description` (which is what
  the runner stores as `lastError`). `performEnqueued()` rethrows what
  `perform` threw unchanged (ADR 0047), so an app's test sees an error it
  can catch but cannot name. No Prose test needs to match it today; making
  it public is new API and waits for a need.

If the owner rejects R1 or R2, the Files and Order sections change only in
`MailService.swift` and `Mail+DeliverLater.swift`; the queue change below
is needed under every reading.

## Milestone

M3 (PRD §5: "a scheduled newsletter reaches a real inbox"). The Prose need:
every Prose mail is `deliver_later` (the six callers listed above), so a slow
or failing SendGrid call does not hold the subscribe request, and a campaign
is one retried job per subscriber (ADR 0042 decision 6, "Rejected: sending a
campaign synchronously"). It blocks the M3 ports #307, #308, #310, #312,
#313 and #314, which all send through `deliverLater`.

## ADR Coverage

- `Mail.deliverLater(on:)`: ADR 0042, "The framework types" and decision 6.
  Accepted.
- The enqueue-time header scan and the unretryable set: ADR 0043 decisions
  2 and 5. Accepted.
- `DeliverMailJob`, its stored name and the package-scoped framework-job
  list in CumulusQueue: ADR 0042 decision 6. `package`, not app-facing.
- Draining in tests: ADR 0040 decision 9 and ADR 0047. Already implemented.

**No new public type and no new public member beyond `deliverLater`**, so no
ADR 0050 is needed as planned. Three behaviours are not written in any ADR
(R1, R2, R3 above). They are decisions about when existing API acts, not new
surface; the plan asks for them at the approval gate. If the owner wants
them on record, the vehicle is a short `extends 0042` record numbered
**0050** (0048, 0049 and 0051 are taken), written in this PR with one line in
`docs/adr/README.md`; ADR 0042 itself is not edited. One visible consequence
of R1 belongs in that record if it is written: setting
`app.cumulus.mail.defaultFrom` now makes `App serve` run job workers.

## Queue change required

A parallel session is changing `Sources/CumulusQueue` internals (#329,
#322). This issue needs two small edits there and nothing else in that
directory. ADR 0042 decision 6 asks for the first by name.

1. **`Sources/CumulusQueue/JobQueue.swift`: a package-scoped framework-job
   list.** About 20 lines, all additive except one expression:
   - `package var frameworkJobs: [any Job.Type]`, read from a new private
     storage key, default empty;
   - `package func registerFrameworkJob(_ type: any Job.Type)`: appends
     unless a type with the same `ObjectIdentifier` is there, then does what
     the `jobs` setter does after storing: `application.cumulus
     .registerFrameworkModel(JobRecord.self)` and `installOnce()`;
   - `registeredTypes` becomes `jobs + recurring.map(\.jobType) +
     frameworkJobs`.
   `enqueue`, `checkRegistry`, the runner and the worker read
   `registeredTypes` / `registeredType(named:)` already, so nothing else
   changes: a framework type is accepted at enqueue, resolved by the runner,
   and an app type that takes the stored name `Cumulus.DeliverMail` is
   refused at boot by the existing duplicate check. The public `jobs` getter
   does not contain framework types (as `models` does not contain framework
   models).
2. **`Sources/CumulusQueue/QueueWorker.swift`, one log string (optional,
   can be dropped at the gate).** The no-database warning says
   "app.cumulus.queue.jobs or recurring is set but no database is
   connected". After change 1 the queue can be on with neither set. Reword
   to name all three causes, for example "queue: not running jobs: the app
   has jobs to run (app.cumulus.queue.jobs, recurring, or mail's
   defaultFrom) but no database is connected; call
   app.cumulus.database.connect() in configure(_:)". No test or document
   quotes the present wording (grepped `Sources`, `Tests`, `docs`).

Doc comments in `JobQueue.swift` and `Job.swift` that say a type must be
"listed or scheduled" stay true for app types and are left alone, to keep
the diff in that directory small. Everything else goes through the queue's
existing API: public `enqueue(_:)`, and the `package` `registeredType(named:)`.

## Files to Touch

- `Package.swift` — `CumulusMail` gains the `"CumulusQueue"` dependency (and
  its comment says why: `DeliverMailJob`, ADR 0042 decision 6).
  `CumulusMailTests` gains `"CumulusQueue"`, `"CumulusData"` and the
  `MongoKitten` product (the tests read `JobRecord`, connect a scratch
  database and drop it, as `CumulusQueueTests` does). No package dependency
  is added. `CumulusTemplates` is not touched.
- `Sources/CumulusQueue/JobQueue.swift` — queue change 1.
- `Sources/CumulusQueue/QueueWorker.swift` — queue change 2 (one string).
- `Sources/CumulusMail/DeliverMailJob.swift` (new) — `package struct
  DeliverMailJob: Job` with `var mail: Mail`, `static var name` returning
  `"Cumulus.DeliverMail"`, and `perform` calling `mail.deliverNow(on:
  job.application.cumulus.mail)` and mapping the three unretryable cases to
  the internal `UndeliverableMail` wrapper (R3), declared in the same file.
  Must `import CumulusQueue` (without it `Job` is the standard library's
  deprecated `_Concurrency.Job`).
- `Sources/CumulusMail/Mail+DeliverLater.swift` (new) — the public
  `deliverLater(on:)` with its `///` doc (Rails analogue `deliver_later` /
  `ActionMailer::MailDeliveryJob`; the divergence: the rendered mail is
  stored, so it shows the data as of enqueue; at-least-once delivery means a
  mail can be sent twice; needs a sender set in `configure`; the
  optional-chaining decline example). Order inside: the R2 guard, the header
  scan without the sender, then `queue.enqueue(DeliverMailJob(mail: self))`.
- `Sources/CumulusMail/Mail+Delivery.swift` — `checkHeaderValues` takes an
  optional sender and skips the two sender fields when it is `nil`, and is
  widened from `private` so `deliverLater` can call it; the field order
  (`MailHeaderField` order) is unchanged. `deliverNow`'s doc gains one
  sentence pointing at `deliverLater`. No behaviour change to `deliverNow`.
- `Sources/CumulusMail/MailService.swift` — `import CumulusQueue`; the
  `defaultFrom` setter calls `application.cumulus.queue
  .registerFrameworkJob(DeliverMailJob.self)` when the new value is not
  `nil` (R1); its doc comment says so and what follows (`db prepare`
  prepares `cumulus_jobs`; `App serve` runs the workers; set it in
  `configure`, not later).
- `Sources/CumulusMail/Mail.swift` — the type's doc comment example gains a
  `deliverLater` line; text only.
- `Tests/CumulusMailTests/DeliverLaterTests.swift` (new) — the suite below.
- `Tests/CumulusMailTests/MailTestSupport.swift` — a `withQueuedMailApp`
  helper: an app connected to its own scratch database
  (`cumulus_test_mail_<12 hex>`, derived from `TestDatabase.url` with
  `URLComponents` as `Tests/CumulusQueueTests/QueueTestSupport.swift`'s
  `scratchDatabaseURL()` does), a sender set, dropped on both paths.
- `Tests/CumulusQueueTests/QueueRegistryTests.swift` — cases for queue
  change 1 (below). Additive; the parallel session's files
  (`QueueWorkerTests.swift`) are not touched.
- `Sources/cumulus/AppTemplate/README.md` — the "Jobs" section's sentence
  "`App serve` starts the job workers and the scheduler once … sets
  `app.cumulus.queue.jobs` or `app.cumulus.queue.recurring`. A new app sets
  neither and runs none." gains the third cause (a mail sender,
  `app.cumulus.mail.defaultFrom`, because `deliverLater` mail is sent by the
  workers). Keep every phrase `NewCommandTests.readmeSaysWhereJobsRun` pins.
- `Sources/cumulus/AppTemplate/app/config/configure.swift` — one comment
  sentence in the commented SendGrid block: setting `defaultFrom` also turns
  on the job workers that send `deliverLater` mail. Comment only; the lines
  `NewCommandTests` pins (around lines 854 and 905–915 of that test file)
  must still match.
- `.claude/skills/cumulus-conventions/SKILL.md` — the "Mail" section's
  "`deliverLater` (#300) … follow" becomes landed, with the call, the
  no-app-registration rule, the sender rule (R1/R2) and the unretryable set;
  the "Jobs" bullets that say job types are listed in `jobs` gain "the
  framework's mail job is not listed".
- `docs/issues/m3/README.md` — tick `- [ ] #300 — Mail: deliverLater through
  the queue`.
- `docs/adr/0050-….md` and `docs/adr/README.md` — only if the owner asks for
  R1–R3 on record (see ADR Coverage).

## Order of Operations

0. `git fetch` and confirm the branch still equals or contains
   `origin/master`; if the parallel queue session has merged, rebase first
   and re-read `JobQueue.registeredTypes` before editing it.
1. **Queue change 1** in `JobQueue.swift`, with its `QueueRegistryTests`
   cases. Verify: `swift test --filter QueueRegistryTests`.
2. **Package edge.** Add `"CumulusQueue"` to `CumulusMail` in
   `Package.swift`. Verify: `swift build` (SwiftPM refuses a cyclic target
   graph at this step, which is the cycle criterion's first proof).
3. **`DeliverMailJob`** and the wrapper in `DeliverMailJob.swift`. Verify:
   `swift build`.
4. **Registration** in `MailService.defaultFrom`'s setter. Verify: the whole
   existing `CumulusMailTests` target still passes (`swift test --filter
   CumulusMailTests`); its helpers all set a sender, so every existing mail
   test now also installs the queue's boot handler on a database-less app.
5. **`checkHeaderValues`** widened, then **`deliverLater`** in
   `Mail+DeliverLater.swift`.
6. **Tests**: `Package.swift` test-target dependencies, the
   `withQueuedMailApp` helper, `DeliverLaterTests`. Verify with MongoDB
   running, then once with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x`
   to see the Mongo cases skip and the two Mongo-free ones pass.
7. **Queue change 2** (the log string), if kept.
8. **Docs**: doc comments, the generated app's README and `configure`
   comment, `SKILL.md`.
9. **Ledger**: tick #300 in `docs/issues/m3/README.md`.
10. **Gate**: `swift format` then `bin/check`; because the CLI template
    changed, also `CUMULUS_GENERATOR_BUILD=1 swift test --filter
    CumulusCLITests`. State both results in the PR body, with the R1–R3
    decisions as approved.

## Test Strategy

Swift Testing throughout. The Mongo cases use the real queue and a real
MongoDB; the driver is never mocked, and the only stand-in is the delivery
adapter (`app.cumulus.mail.recording()` or the existing test
`RecordingDelivery(failure:)`), which ADR 0042 decision 8 says is the test
seam.

**Isolation.** A claim takes the oldest claimable job in the whole
collection, so every Mongo case gets its own database through
`withQueuedMailApp` and drops it. `.serialized` would not be enough: other
suites write `cumulus_jobs` in the shared test database.

### `Tests/CumulusMailTests/DeliverLaterTests.swift`

`@Suite("deliverLater")`, `struct DeliverLaterTests`, imports
`@testable import CumulusMail` (for `UndeliverableMail`), `CumulusQueue`,
`CumulusData`, `CumulusTesting`. Mongo cases carry
`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
TestDatabase.isReachable() }`.

| Case | Proves (criterion) |
|---|---|
| `deliverLaterDoesNotDeliverInline` | After `deliverLater`: the recording outbox is empty; exactly one `JobRecord` exists, named `Cumulus.DeliverMail`, state `ready`, attempts 0; `enqueued(DeliverMailJob.self)` has one job whose `mail` equals the mail. (Criterion 1.) |
| `queuedMailEqualsImmediateMail` | Parameterised over two mails: one with a display name, a non-ASCII subject, a `listUnsubscribe` and a link on the base URL; one with none of the optionals (a `nil` optional is an absent BSON key). Sends each with `deliverNow`, then with `deliverLater` + `performEnqueued()`, and compares the two `SentMail`s: `mail` (`==`), `from`, `mail.headers` pairwise, `linkPaths`. (Criterion 2, as the ADR maps it.) |
| `performEnqueuedDeliversWithoutAWorker` | `app.cumulus.queue.worker == nil`, `performEnqueued()` puts the mail in the outbox, and no `JobRecord` is left. (Criterion 6.) |
| `retryableErrorIsLeftToTheQueue` | Parameterised over `.unavailable(status: 503)`, `.transport("…")`, `.notWritten(path:reason:)`. `performEnqueued()` rethrows that `MailDeliveryError` unchanged; the record is `ready`, attempts 1, `lastError` equal to the error's `description`, `availableAt` later than the drain instant. Then the delivery is swapped for a recording one and `performEnqueued(at:)` an hour later delivers the same mail: the retry is real. (Criterion 3, first half.) |
| `unretryableErrorFailsTheJobAtOnce` | Parameterised over the three: `.rejected(status: 400, body: "…")` from the delivery; `.noSender` by clearing `defaultFrom` after the enqueue; `.unsafeHeaderValue(field: .fromAddress)` by setting a sender with a line break after the enqueue. `performEnqueued()` throws `UndeliverableMail` whose `error` is the case; the record is `failed`, attempts 1, has no `availableAt`, `lastError` equals the `MailDeliveryError`'s description (not `UndeliverableMail(error: …)`); a drain an hour later runs nothing. (Criterion 3, second half; ADR 0043 decision 5.) |
| `declinedMailEnqueuesNothing` | `let mail: Mail? = nil; try await mail?.deliverLater(on: app.cumulus.queue)` leaves `cumulus_jobs` empty. (Criterion 4. The decline is optional chaining; nothing in the framework runs.) |
| `appDoesNotListTheMailJob` | With `app.cumulus.queue.jobs` never assigned: `jobs` is empty, `deliverLater` and the drain work. Then with an unrelated app job assigned to `jobs` before and, in a second arm, after the sender is set: both still work, so neither setter clobbers the other. Also `app.cumulus.frameworkModels` contains `JobRecord`, so `db prepare` creates the claim index for a mail-only app. (Criterion 5.) |
| `unsafeHeaderValueIsRefusedAtEnqueue` | Parameterised over `toAddress`, `toName`, `subject`, `listUnsubscribe`, each with `"\r\n"` (one `Character`: the scan must read scalars) and with a lone `"\n"`. Throws `.unsafeHeaderValue(field:)` for the right field; nothing is stored. (ADR 0043 decision 2.) |
| `senderIsNotScannedAtEnqueue` | A sender with a line break: `deliverLater` stores the job; the failure arrives in the job (covered above). Pins "every field but the sender". |
| `neverConfiguredSenderIsRefusedAtEnqueue` | Mongo-free: a bare `withApp` app with no sender; `deliverLater` throws `MailDeliveryError.noSender` before touching the database. (R2.) |
| `settingASenderRegistersTheMailJob` | Mongo-free: `registeredType(named: "Cumulus.DeliverMail")` is `nil` on a fresh app, still `nil` after `defaultFrom = nil`, and `DeliverMailJob` after a non-nil assignment; assigning twice lists it once. (R1.) |

Each criterion's case fails under its obvious mutant: delivering inside
`deliverLater` fails the first; dropping the wrapper leaves the job `ready`
in `unretryableErrorFailsTheJobAtOnce`; wrapping every error fails the
retry case; removing the scan or the guard fails its own case.

### `Tests/CumulusQueueTests/QueueRegistryTests.swift` (queue change 1)

Add `@testable import CumulusQueue` if the file needs the `package` members
(it imports the module plainly today; `package` members are visible without
it). New cases, all Mongo-free:

- `frameworkJobIsRegisteredWithoutBeingListed`: after
  `registerFrameworkJob(T.self)`, `jobs` is empty, `registeredType(named:)`
  returns `T`, and `frameworkModels` contains `JobRecord`.
- `frameworkJobRegisteredTwiceIsListedOnce`.
- `frameworkJobInstallsTheQueue`: the `serve` command is the queue's wrapper
  afterwards. No existing test asserts this (grepped `Tests/CumulusQueueTests`
  for `ServeCommandWithWorkers`: no hit), so this case needs
  `@testable import CumulusQueue` and checks
  `app.asyncCommands.commands["serve"] is ServeCommandWithWorkers`.
- `appJobTakingAFrameworkNameIsRefusedAtBoot`: an app job whose `name` is
  the framework job's fails boot with `QueueError.duplicateName`, naming
  both.

### Existing tests

- No existing test or golden should need a change. Step 4 is the check: the
  mail helpers set a sender on apps with no database, which now installs
  the queue's lifecycle handler and wraps `serve`; `didBoot` only checks the
  registry and shutdown with no worker is a no-op.
- `PublicTypeNameTests`: `Sources/CumulusMail` is scanned for public type
  names. This issue adds none (`DeliverMailJob` is `package`, the wrapper
  internal), so its lists do not change; if one changes, a type was made
  public by mistake.
- `DriverBoundaryTests`: `Sources/CumulusMail` may not import the driver.
  It does not need to; `import CumulusQueue` is enough.
- `NewCommandTests`: the template README and `configure.swift` edits keep
  every pinned phrase; run the generator build (step 10).
- **Package graph criterion.** A cycle is a SwiftPM error at `swift build`.
  "CumulusTemplates still has no dependencies" is the manifest line
  `.target(name: "CumulusTemplates", swiftSettings: strictWarnings)`, which
  this issue does not touch; no manifest-reading test exists and none is
  added (say so in the PR body with the `git diff Package.swift` hunk).

### Probe behind this plan

The core of this plan was built and run in a scratch copy; what was and was
not observed is under "Probe result" at the end of Risks.

## Non-Goals

- **No `deliverLater(wait:)`, priority, named queue or rate limit.** ADR
  0040 decision 11; Prose has no caller.
- **No metadata, no headers dictionary, no `from` on `Mail`.** ADR 0042
  decision 5 rejected them; do not add them to make the issue's criterion
  read literally.
- **No inline or immediate mode**, and no test-only switch that makes
  `deliverLater` deliver at once.
- **No public job type and no public error type.** `DeliverMailJob` stays
  `package`; the wrapper stays internal (R3).
- **No other change under `Sources/CumulusQueue`.** In particular: do not
  reword `QueueError.unregistered` or the runner's "not registered in
  app.cumulus.queue.jobs" message, do not touch the worker loop, the store,
  shutdown, or `QueueWorkerTests` (#329 and #322 are in flight). A stored
  mail job met by a process that never set a sender is failed with the
  runner's existing "not registered" text; that is a mis-deployed app, and
  improving the message is a follow-up for after the queue work lands.
- **No registration from the `delivery` setter, from `recording()`, from the
  `app.cumulus.mail` getter or from `deliverLater`** (R1; the last is ADR
  0040's rejected lazy registration).
- **No de-duplication of mail.** Delivery is at-least-once; a job whose
  outcome write fails is sent again. Idempotency keys are not designed.
- **No pruning or redaction of failed mail jobs.** ADR 0042's Consequences
  accept that a failed job keeps the rendered mail, token included.
- **No fixture-app (`CumulusFixtures`) change and no port change.** The
  issue puts its tests in `CumulusMailTests`; the ports (#307 and later)
  call the API.
- **No production-boot refusal for `.log` delivery** (#324) and no
  `cumulus g mailer` (#303).
- **No edit to ADR 0040, 0042 or 0043.** Accepted records are not amended;
  a new `extends` record is the only vehicle.

## Risks

- **R1 turns the queue on for every app with a sender.** Such an app now
  runs workers under `App serve` (one `findAndModify` per second when idle,
  the default poll), gets `cumulus_jobs` from `db prepare`, and logs the
  no-database warning if it serves without a database. This is required for
  queued mail to be sent at all, but it is a visible behaviour change tied
  to a mail setting, which is why it is put to the owner.
- **Setting the sender after boot registers the type but starts no worker**
  (`installOnce` after boot adds a lifecycle handler that never boots, and
  `serve` is already running). The doc comment must say "in `configure`".
- **Concurrent edits in `Sources/CumulusQueue`.** Queue change 1 touches
  `registeredTypes` and adds declarations at the end of the `JobQueue`
  struct and one storage key at the end of the file: small, but a rebase
  conflict with the parallel session is possible. Step 0 handles it.
- **#329 (a driver call can hang when its connection drops).** These tests
  never break the connection, so they are not exposed; do not add a case
  that does.
- **Typed-throws catch on Swift 6.2.** `perform` catches what
  `deliverNow` throws (`throws(MailDeliveryError)`) and switches over it.
  If a bare `catch { switch error { … } }` does not infer the typed error on
  6.2, write `do throws(MailDeliveryError) { … } catch { … }` or
  `catch let error as MailDeliveryError` plus a rethrowing fallback. Linux
  and 6.2 were not probed; GitHub CI is off, so build `CumulusMail` and
  `CumulusMailTests` once in a `swift:6.2-noble` container on its native
  filesystem before the PR (CLAUDE.md).
- **BSON document size.** One job holds the whole rendered mail; MongoDB's
  limit is 16 MB per document. Prose mail is kilobytes. An insert past the
  limit throws from `deliverLater`; nothing is designed for it.
- **A stored mail is data at rest.** Recipient address, subject and body
  (and a magic-link token) sit in `cumulus_jobs` until sent, and stay in a
  failed job. ADR 0042's Consequences accept this; the doc comment on
  `deliverLater` should say it in one sentence.
- **`lastError` text.** The runner stores `String(describing:)` of what
  `perform` threw. The wrapper must forward `MailDeliveryError.description`
  (which never holds a header value, ADR 0043 decision 3), or a failed job
  would read `UndeliverableMail(error: …)` with the enum's payload dumped.
  `unretryableErrorFailsTheJobAtOnce` pins it.
- **Stored name is forever.** `Cumulus.DeliverMail` is written into every
  queued mail; renaming the Swift type is safe, changing the string is not.

### Probe result

Run 2026-12-09 on macOS, Swift 6.4, local MongoDB, in a scratch copy of
`ad552f7` (since deleted) carrying queue change 1, the `CumulusMail →
CumulusQueue` edge, `DeliverMailJob`, the wrapper, a guard-then-enqueue
`deliverLater`, and registration from the `defaultFrom` setter (on every
assignment; the plan narrows it to non-nil, which was not run). Not run on
Linux or Swift 6.2.

- `swift build --build-tests` was clean under warnings-as-errors: no cycle,
  the `package` job compiles in CumulusMail, and a bare `catch { switch
  error { … } }` around `deliverNow` infers `MailDeliveryError` on 6.4.
- Three throwaway cases passed against a scratch database each: a mail with
  a non-ASCII recipient and subject and a `listUnsubscribe` was not in the
  outbox after `deliverLater`, was one `enqueued(DeliverMailJob.self)`
  entry, and after `performEnqueued()` the outbox's mail was `==` the
  original with no job left; a `.rejected` delivery made the drain throw the
  wrapper and left no ready job, with the log line `job failed: the mail
  provider rejected the mail with status 400: no` (the forwarded
  description); a `.unavailable` delivery rethrew the `MailDeliveryError`
  unchanged and left one ready job (`job failed, retrying at …`); an app
  with no sender threw `MailDeliveryError.noSender` from `deliverLater`
  with no database connected.
- All 61 existing `CumulusMailTests` cases and the 6 `QueueRegistryTests`
  cases still passed with the queue installed by the sender setter.

Not probed: the enqueue-time header scan, the non-nil narrowing of R1, the
generated app, `App serve` delivering a queued mail through a real worker
(covered by the queue's own worker tests plus the registration cases; an
in-process `serve` case is deliberately not planned here, because the
helpers for it live in `CumulusQueueTests` and leave signal handlers
behind).

## Complexity Assessment

**medium** — agreed with the label. The code is small (one job, one public
method, about 20 additive lines in the queue), but it adds a target
dependency edge, changes when the queue switches on (R1), needs three
readings settled at the gate, and its tests are Mongo-backed with one
scratch database per case.

## Amendment 1: review fixes (approved by the user after the PR #343 review)

These four non-blocking findings from the review are now in scope. Where they conflict with the Non-Goals above, this amendment overrides them (specifically, the "not registered" messages may now change).

1. **A sender that was set and later cleared.** `Mail.deliverLater(on:)` must also refuse with `MailDeliveryError.noSender`, storing nothing, when `queue.application.cumulus.mail.defaultFrom == nil`. That covers the job still being registered from an earlier non-nil assignment. Keep the doc's claim "Without a sender this throws `noSender`, storing nothing" true. Add a test, `clearedSenderIsRefusedAtEnqueue`: set the sender, clear it, call `deliverLater`, expect `.noSender` and zero stored jobs. This can be Mongo-free if it throws before touching the store, as the existing `neverConfiguredSenderIsRefusedAtEnqueue` does. The `.noSender` arm of `unretryableErrorFailsTheJobAtOnce` stays: it reaches delivery through a job that was already stored, which is still possible.
2. **The "not registered" advice.** `QueueError.unregistered`'s description (`Sources/CumulusQueue/QueueError.swift`) and the runner's permanent-fail message (`Sources/CumulusQueue/JobRunner.swift`, around line 150) must stop sending a framework job's owner to `app.cumulus.queue.jobs`. CumulusQueue cannot name CumulusMail, so make the advice generic:
   - for an app job: add `X.self` to `app.cumulus.queue.jobs`;
   - for a framework job: name the configuration that registers it in that process, for example `app.cumulus.mail.defaultFrom` for `Cumulus.DeliverMail`. This must hold in every process that runs workers.

   Mentioning the mail example is fine in a string; the code must not import or reference the CumulusMail module. Keep the job's name in both messages. The test `QueueIntegrationTests.swift:229` asserts that the job is "naming it"; keep that passing. Change only these two strings: no behaviour change in the runner, and nothing else in `Sources/CumulusQueue` beyond item 4.
3. **The enqueue guard checks the type.** In `deliverLater`, compare `ObjectIdentifier(registeredType) == ObjectIdentifier(DeliverMailJob.self)`, not just the name. An app job that claims the stored name `Cumulus.DeliverMail` must then make `deliverLater` throw `.noSender`, never `QueueError.unregistered`. Add a test if it is cheap (Mongo-free).
4. **Stale queue docs.** Doc comments only:
   - `Sources/CumulusQueue/ServeCommandWithWorkers.swift` (around lines 5–6): the serve wrap is also installed when a framework job is registered.
   - `JobQueue.enqueue`'s `///` doc (`Sources/CumulusQueue/JobQueue.swift`, around lines 247–248): it throws when the type is not in `jobs`, not scheduled, and not a framework job.

Nits from the review, also in scope since they're cheap:
- `DeliverLaterTests.swift:271`: replace the unawaited shutdown `Task` in `defer` with the do/catch shape the other cases use.
- `DeliverLaterTests.swift:94-95`: drop the redundant derived-header comparison, or keep it if it documents intent.
- `DeliverLaterTests.swift:193`: fix the "Arm one" comment.

Coordination: since the plan was written, `origin/master` has been merged into the branch (ed3c6b8). It brought nothing in `Sources/CumulusQueue`.
