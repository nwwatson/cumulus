# Issue #336: Queue: log a line when a job succeeds

## Understanding

Today `JobRunner.runReporting` (`Sources/CumulusQueue/JobRunner.swift`) ends
the success path with `store.succeed(id:claim:)` (the delete) and returns
`.succeeded` without logging. Failures, retries, a superseded claim and the
shutdown release all log; success is the only outcome with no line. The
generated README says so ("the queue logs nothing for it, so log from
`perform` when a line is wanted").

The issue asks for one `info` line per successful job, carrying `job.name`,
`job.id`, `job.attempt` and the duration. Rails analogue: Active Job's
`Performed <Job> (Job ID: …) from <adapter> in <ms>ms` at info.

Interpretations this plan is written against (flagged, none blocks):

- **Where the fields go.** The runner already builds a logger with
  `job.id`, `job.name` and `job.attempt` as *metadata* and every existing job
  line relies on it (`job failed: …`, `job failed, retrying at …`). The new
  line uses the same logger, so the three fields are metadata, and the
  duration is in the message. The line is:

  ```
  job succeeded in 12.3 ms
  ```

  which the console prints as
  `[ INFO ] job succeeded in 12.3 ms [job.attempt: 1, job.id: …, job.name: SendNewsletterJob]`.
- **What "duration" measures.** The time `perform` took (Rails measures the
  same), on a monotonic clock (`ContinuousClock`), not the queue's settable
  `clock` (tests pin that one to fixed instants, and it is wall-clock). It
  does not include the claim or the delete.
- **Unit and format.** Milliseconds with one decimal, truncated, built with
  integer arithmetic from `Duration.components` (no `String(format:)`, no
  locale). 1.5 s prints `1500.0 ms`.
- **When it is logged.** Only after the success delete matched. A job whose
  `perform` returned but whose claim was superseded keeps today's warning
  and gets no success line; a job released at shutdown gets none either.
- **Which callers.** The line is written in `JobRunner`, so both the worker
  and the test helper `performEnqueued` (CumulusTesting) log it. That is
  intended: one code path, and Rails logs `Performed` under tests too.

Criterion 2 ("production still logs at `notice`") is already true and needs
no code: the generated `app/Entrypoint.swift` calls
`LoggingSystem.bootstrap(from: &env)`, and Vapor's
`Logger.Level.detect(from:)` returns `--log`, else `LOG_LEVEL`, else
`.notice` in production and `.info` otherwise. Cumulus sets no level itself.
The criterion is met by logging at exactly `.info` and by leaving the
README's "Production logs at `notice`…" paragraph in place.

## Milestone

M3 (jobs, mail, subscribers). The owner has pulled #336 into M3 scope; the
need is the M3 demo (#314) and the port's job runs (newsletter send,
scheduled publishing), where an operator has no proof a job ran unless
`perform` logs by hand. The #304 probes had to add their own `job.logger`
lines for that reason.

## ADR Coverage

No new API surface. The change is one operator-facing log line; no public
or `package` type, method or setting an app developer writes against is
added. ADR 0040 (the queue) says failures are logged at `.error` and says
nothing that makes success silent, so nothing accepted is contradicted and
no ADR is edited. (Next free number is 0063; this issue does not use it.)

## Files to Touch

- `Sources/CumulusQueue/JobRunner.swift` — time `perform` with
  `ContinuousClock` in both arms (supervised and unsupervised), log
  `job succeeded in <n>.<d> ms` at `.info` through the job-tagged `logger`
  when `store.succeed` matched; add a `package static func
  succeededMessage(after: Duration) -> String` holding the format; update
  the `runReporting` doc comment (step 4: "`perform` returns → deleted, and
  logged at info") and `JobOutcome.succeeded`'s comment.
- `Tests/CumulusQueueTests/JobTests.swift` — new Mongo-free suite pinning
  `JobRunner.succeededMessage(after:)`.
- `Tests/CumulusQueueTests/QueueWorkerTests.swift` — new case for the line
  under a running worker (level, metadata, duration lower bound, exactly
  one); negative expectations added to three existing cases.
- `Tests/CumulusQueueTests/QueueIntegrationTests.swift` — extend
  `succeededJobIsDeleted` to capture the app's log and expect the line on
  the unsupervised path (the one `performEnqueued` uses).
- `Tests/CumulusQueueTests/QueueTestSupport.swift` — only the doc comment on
  `QueueLogs` if it needs a word about the success line; no helper is
  required (`QueueLogs`, `QueueLogHandler`, `entries(_:containing:)` already
  do the job). Skip if untouched.
- `Sources/cumulus/AppTemplate/README.md` — Jobs section: add the success
  line to the sample block and replace "A job that succeeds is deleted and
  the queue logs nothing for it, so log from `perform` when a line is
  wanted."
- `Tests/CumulusCLITests/NewCommandTests.swift` — `readmeSaysWhereJobsRun`:
  pin the new phrase in both the README and the queue sources, and pin that
  "logs nothing" is gone.
- `docs/issues/m3/README.md` — tick the `#336` box (line 158) and reword its
  note, in the same PR.

No other file quotes the old wording: `grep -rn "logs nothing"` over
`Sources`, `Tests`, `docs/adr`, `docs/demos` and the conventions skill finds
only `Sources/cumulus/AppTemplate/README.md:219` (plus old plan and memory
files, which are not edited). No golden contains a README.

## Order of Operations

0. Branch from current `origin/master` (fetch first; rebase if it moved).

1. **Format function.** In `JobRunner` add:

   ```swift
   /// The line logged for a job that succeeded: `perform`'s duration in
   /// milliseconds, one decimal, truncated. Rails analogue: Active Job's
   /// "Performed … in 12.3ms".
   package static func succeededMessage(after duration: Duration) -> String
   ```

   Body: `let (seconds, attoseconds) = duration.components`,
   `let tenths = seconds * 10_000 + attoseconds / 100_000_000_000_000`
   (0.1 ms is 1e14 attoseconds), return
   `"job succeeded in \(tenths / 10).\(tenths % 10) ms"`. Verify with step 4's
   unit suite.

2. **Measure.** In `runReporting`, take `let started = ContinuousClock.now`
   immediately before `perform` is entered and compute
   `let elapsed = ContinuousClock.now - started` immediately after it
   returns or throws, for both arms. The smallest edit: read `started`
   just before `let thrown: (any Error)?` / `if let supervision {`, and
   compute `elapsed` right after `performWithHeartbeat` returns (before the
   `stillHeld` guard) and right after the unsupervised `do/catch`. In the
   supervised arm this includes awaiting the cancelled heartbeat task, which
   is acceptable (it returns at once from a cancelled sleep; an in-flight
   renewal write can add its round trip). Do not move the measurement into
   `performWithHeartbeat` unless that reads more simply; either is fine as
   long as both arms measure.

3. **Log.** Replace the last two lines of `runReporting`:

   ```swift
   let matched = try await store.succeed(id: record.id, claim: claim)
   return report(matched ? .succeeded : superseded(logger))
   ```

   with a form that, when `matched`, calls
   `logger.info("\(Self.succeededMessage(after: elapsed))")` and returns
   `.succeeded`, and otherwise returns `superseded(logger)` as today. `logger`
   is the local that already carries `job.id`, `job.name`, `job.attempt`.
   Nothing changes in `QueueWorker.swift`. Update the doc comments named in
   Files to Touch.

4. **Tests** (see Test Strategy). Run
   `swift test --filter CumulusQueueTests`.

5. **README.** In `Sources/cumulus/AppTemplate/README.md`, Jobs section:
   - Insert, as the third line of the sample block (after the
     `newsletter sent` line, so "The second line is one a job's own
     `perform` wrote" stays true):

     ```
     [ INFO ] job succeeded in 12.3 ms [job.attempt: 1, job.id: 6b19d85a9a23392bb91ca1e3, job.name: SendNewsletterJob]
     ```
   - Replace the sentence "A job that succeeds is deleted and the queue logs
     nothing for it, so log from `perform` when a line is wanted." with:
     "A job that succeeds is deleted, and the queue logs the third line for
     it: how long `perform` took." Keep the following sentence ("A job that
     used all its attempts stays in the `cumulus_jobs` collection with its
     `lastError`.").
   - Leave the "Production logs at `notice`, so the `INFO` lines above are
     hidden in the container; set `LOG_LEVEL=info` …" paragraph unchanged; it
     now covers the new line too.

6. **CLI test.** In `NewCommandTests.readmeSaysWhereJobsRun`, add
   `"job succeeded in"` to the second phrase list (the one checked against
   both `section` and `queueText`), and add
   `#expect(!section.contains("logs nothing"))`. Run
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` (the
   template changed, so CLAUDE.md requires it).

7. **Ledger.** In `docs/issues/m3/README.md` line 158 change
   `- [ ] #336 — Queue: log a line when a job succeeds (follow-up found
   building #304; pulled only if a Prose need or #314 wants it)` to
   `- [x] #336 — Queue: log a line when a job succeeds (follow-up found
   building #304; pulled into M3 by the owner for #314's demo)`.

8. `swift format` on the touched Swift files, then `bin/check`; state the
   result in the PR body. Commit message body names M3.

## Test Strategy

All Swift Testing; Mongo-backed cases sit in suites already gated with
`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
TestDatabase.isReachable() }` and use a scratch database per case through
`withQueue` / `withServingApps`. No mocked driver.

Log capture idiom already in the target (`QueueTestSupport.swift`):
`withServingApps` builds each app with
`Logger(label:) { _ in QueueLogHandler(logs: logs) }` and exposes
`served.logs`; `QueueLogs.Entry` has `level`, `message` and the merged
`metadata`; `served.logs.entries(.info, containing: "…")` filters.
`QueueLogHandler.logLevel` is `.info`, so the new line is recorded.

1. `Tests/CumulusQueueTests/JobTests.swift`, new
   `@Suite("Job success line")` (no Mongo), one parameterised or four plain
   cases on `JobRunner.succeededMessage(after:)`:
   - `.zero` → `job succeeded in 0.0 ms`
   - `.microseconds(12_340)` → `job succeeded in 12.3 ms`
   - `.microseconds(999)` → `job succeeded in 0.9 ms` (truncates)
   - `.milliseconds(1500)` → `job succeeded in 1500.0 ms`

2. `QueueWorkerTests`, new case
   `@Test("a job that succeeds is logged once at info with its id, name, attempt and duration")`
   `func succeededJobIsLoggedAtInfo()`: `withServingApps(jobs:
   [GatedJob.self])`; enqueue `GatedJob(token:)`; read its id from
   `JobRecord.all(on: db)`; `startup()`; `eventually` `gate(token).started
   == 1`; `try await Task.sleep(for: .milliseconds(50))`; `openGateForAll`;
   `eventually` one `.info` entry containing `"job succeeded in"`. Then
   expect: `metadata["job.name"] == "GatedJob"`, `metadata["job.id"] ==
   id.hexString`, `metadata["job.attempt"] == "1"`; the message matches
   `job succeeded in <digits>.<digit> ms` exactly (parse the number between
   the prefix and ` ms`) and the parsed value is `>= 50.0`. Only a **lower**
   bound: a sleep never returns early, so it holds under load; no upper
   bound (the repo has been burned by wall-clock upper bounds, #322/#358).
   Finally `eventually` the job is deleted and expect the count of success
   entries is still 1. The lower bound is what kills "duration is zero /
   measured the wrong span".

3. Negative pins added to existing `QueueWorkerTests` cases (each one
   expectation):
   - `throwingJobIsLoggedAndWorkerCarriesOn`: no `.info` "job succeeded"
     entry has `metadata["job.name"] == "FailingJob"`; and `eventually` one
     has `job.name == "RecordingJob"` (use `eventually`: the line is written
     after the delete, later than `runs(next)` is recorded).
   - `lostLeaseIsWarnedAndJobFinishes`: after the "superseded" warning
     appears, `served.logs.entries(.info, containing: "job succeeded")` is
     empty. Kills "logged before / regardless of the delete matching".
   - `shutdownLeavesNoOrphanedClaim`: at the end, no "job succeeded" entry
     for the released `GatedJob`s (filter by `job.name == "GatedJob"`; the
     case also registers `RecordingJob`, so do not assert the list is empty
     without reading what that case runs).

4. `QueueIntegrationTests.succeededJobIsDeleted` (unsupervised path, the
   one `performEnqueued` takes): before `runNext`, set
   `app.logger = Logger(label: "cumulus.queue.test") { _ in
   QueueLogHandler(logs: logs) }` with a local `QueueLogs()` (assigning
   `app.logger` is the idiom `Tests/CumulusMailTests/LogDeliveryBootTests.swift`
   uses; `JobRunner` reads `application.logger` at run time). After the
   existing expectations: exactly one `.info` "job succeeded in" entry with
   `job.name == "RecordingJob"` and `job.attempt == "1"`.

5. `NewCommandTests.readmeSaysWhereJobsRun` as in step 6: the README quotes
   `job succeeded in`, the queue sources still contain it (so README and
   code cannot drift), and "logs nothing" is gone. No generate-then-build
   change is needed beyond running the gated CLI suite; no golden changes.

Existing tests that could notice the new line, checked:
`QueueSoakTests` counts only `level >= .warning`; every other assertion in
`CumulusQueueTests` filters by level `.error`/`.warning` or by message text;
`CumulusMailTests`' `LogRecorder` assertions filter by message. None
compares a whole log to a literal, so none should need changing; if one
does fail, it is an exact-list assertion gaining one `info` entry, and
adding the entry is not a regression.

Criterion 2 gets no new test: the level choice is Vapor's
(`Logger.Level.detect`), not Cumulus code, and cases 2 and 4 pin that the
line's level is exactly `.info`.

## Non-Goals

- No setting to silence or re-level the line (`app.cumulus.queue.logsSuccess`
  or similar) — that would be new API and needs an ADR; `LOG_LEVEL` is the
  control.
- No "job started"/"Performing" line, no enqueue line, no line for the
  recurring scheduler beyond what it logs today.
- No duration on the failure or retry lines, and no change to their text;
  `readmeSaysWhereJobsRun` pins them.
- No duration in metadata (`job.duration`), no structured/JSON logging, no
  metrics or tracing hooks.
- No change to `JobOutcome`, `JobRun`, `JobContext`, `QueueWorker.swift` or
  the store; do not thread the duration out to callers.
- Do not change the default log level, `Entrypoint.swift`, `compose.yaml` or
  the Dockerfile; do not add `LOG_LEVEL=info` to the generated compose file.
- Do not use the queue's settable `clock` (or `Date()`) for the duration.
- Do not edit ADR 0040, old plans, or `docs/demos/m3/*` (their probes'
  hand-written `job.logger` lines are a record of what was run).
- Do not touch prose-swift; its README is the port's own. If the port wants
  its hand-written "sent" lines removed, that is a port issue.

## Risks

- **Test-run noise.** Every job run through `performEnqueued` or a worker in
  a test whose app uses the default logger now prints one info line to the
  test output (framework tests and generated apps' tests alike). Harmless,
  and matches Rails' test log; mention it in the PR body.
- **Supervised duration includes heartbeat teardown.** If a renewal write is
  in flight when `perform` returns, the measured span grows by that round
  trip. Acceptable for a log line; do not restructure the task group to
  avoid it.
- **Line order vs. observable effects.** The line is written after the
  delete, so a test that waits on `runs(token)` or on the job's deletion can
  read the log too early. Every new log assertion goes through `eventually`.
- **`Duration.components` types** are `Int64`; keep the arithmetic in
  `Int64` and interpolate directly (no conversion warnings under
  warnings-as-errors).
- **Linux.** Nothing platform-specific is used (`ContinuousClock`, integer
  formatting); `bin/check` on macOS is the gate, and CumulusQueueTests and
  CumulusCLITests both run on Linux if a container probe is wanted.
- **README pin.** `readmeSaysWhereJobsRun` requires the phrase to appear
  verbatim in a `Sources/CumulusQueue/*.swift` file; keep the literal
  `job succeeded in` contiguous in the source (it is, inside
  `succeededMessage`).

## Complexity Assessment

low — one log call and a twelve-line format function in one source file, a
two-sentence README edit, and tests that reuse the existing log-capture
helpers; no API, schema, or ADR.
