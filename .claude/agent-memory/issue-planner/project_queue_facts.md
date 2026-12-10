---
name: cumulus-queue-facts
description: Verified facts for planning CumulusQueue work (ADR 0040) — the claim through MongoKitten, @Model on a package struct with a Document field, payload coding through an existential, the stdlib `Job` name, test isolation per database, #318 owning ADR 0040 §9's helpers, running `serve` in-process (wrapper command, signals, shutdown order, closed-pool stand-in for a dead server), and pinning worker wiring with a stepping clock and mutant tables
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

Related: [[cumulus-odm-write-facts]], [[cumulus-fixture-and-test-facts]],
[[cumulus-public-type-naming-facts]].
