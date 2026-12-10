# Issue #345: Gap: the generated app's stop budget misses Vapor's HTTP server stop and the queue's 12 s worst case

Branch: `issue-345-stop-budget` (equal to `origin/master` `aad41a7` when this
was planned). Step 0 is `git fetch` and a rebase if master moved.

## Understanding

The generated app is told to stop with SIGTERM and killed if it has not
exited within a stop timeout: `stop_grace_period: 15s` in the generated
`compose.yaml`, `DevRunner.gracePeriod` (15 s) under `cumulus dev`, and
`-t 15` / `--stop-timeout 15` in the generated README. That 15 s was sized
against the worker's 8-second grace alone (#304). Two waits were never
counted:

1. Since #344 the queue's own stop is bounded at 2 s (scheduler margin) +
   8 s (worker grace) + 2 s (worker margin) = 12 s.
2. Vapor stops its HTTP server **after** the queue's lifecycle handler and
   waits up to `shutdownTimeout` (10 s by default) for requests in flight.

The issue asks for a recorded decision on the total budget, for the comment
in `compose.yaml` and the two CLI test pins to state the real worst case,
and for a probe that shows the generated app exiting inside its stop timeout
with MongoDB silent and a request in flight.

### What the source says (Vapor 4.122.1, the version in `Package.resolved`)

- `Application.asyncShutdown()` (`Sources/Vapor/Application.swift:308`) runs
  every lifecycle handler's `shutdownAsync`, **then**
  `storage.asyncShutdown()`. `ServeCommand.asyncShutdown()` lives in storage
  and calls `server.shutdown()`. So the queue's stop and the HTTP server's
  stop are sequential, and the server keeps accepting requests during the
  queue's whole stop.
- `HTTPServer.shutdown()` (`HTTPServer.swift:480`) awaits
  `connection.close(timeout: configuration.shutdownTimeout)`; on timeout it
  logs `Could not stop HTTP server: Abort.500: Server stop took too long.`
  and carries on. It does not hang.
- `HTTPServer.Configuration.shutdownTimeout` is a public `TimeAmount`,
  default `.seconds(10)` in every initializer. `app.http.server.configuration.shutdownTimeout = …`
  is a real API in this version.
- The generated `/up` (`AppTemplate/app/controllers/HealthController.swift`)
  calls `request.db.ping()`, which has no deadline of its own
  (`Sources/CumulusData/Database.swift:60`). With MongoDB silent it blocks
  until the driver's 30-second query timeout.
- The compose health check runs `/up` every 5 s with a 15 s timeout, so
  during a silent outage a request is in flight most of the time.

### What the planner's probe measured (2026-12-10)

A real generated app (`cumulus new --path`, built from `aad41a7`) plus one
job type and an every-minute schedule so the queue installs; the generated
`Dockerfile` and `compose.yaml` (ports removed, `build:` replaced by the
built image, `LOG_LEVEL: info`); Docker Desktop 29.8.2, macOS arm64,
`mongo:8`. MongoDB silenced with `docker pause` on the mongo container
(accepts connections, never answers — #305's P7 method; no TCP forwarder is
needed, and `socat` is not installed on the dev machine).

| Scenario (MongoDB paused in all) | Stop | Took | Exit |
|---|---|---|---|
| Health check only, no extra request | `docker compose stop app` (generated 15 s) | 15.6 s | 137 |
| One held `/up` request | `docker compose stop app` (generated 15 s) | 15.8 s | 137 |
| One held `/up` request | `docker stop -t 120` | 22.08 s, 20.57 s | 0 |
| Held `/up` + scheduler pass in flight (SIGTERM 1.6 s after a minute tick, pause 6 s before it) | `docker stop -t 120` | 22.36 s | 0 |
| Fresh app, no jobs, held `/up` | `docker stop -t 120` | 10.66 s | 0 |

In the 22.36 s run the log shows the three give-up lines 2 s, 12 s and 22 s
after SIGTERM: `queue: the recurring scheduler did not stop within 2.0
seconds`, `queue: the worker did not stop within 10.0 seconds`, `Could not
stop HTTP server: Abort.500: Server stop took too long.` After the server
gives up, `Disconnecting MongoDB Cluster` and the rest take under 10 ms
(trace log); one run had an unexplained 1.7 s between the last line and the
exit.

So the issue's arithmetic is confirmed: **the worst case is 22 s, and today
the generated app is killed at 15 s** during a silent-MongoDB outage, with
the health check alone as the request in flight.

Two facts the issue does not state:

- The full 22 s needs SIGTERM within about 8 s of MongoDB going silent.
  Later than that, the driver's 30 s timeout ends the requests in flight
  before the server's 10 s runs out (a run with SIGTERM 12 s after the pause
  took 18.0 s).
- The sum also matters on a healthy stack. The server accepts requests
  during the queue's grace, so a job that runs to the end of the 8-second
  grace plus a request that arrives late and takes 8 s also passes 15 s.
  This is arithmetic, not probed.

### Recommended decision (needs the owner's word at the plan gate)

**Raise the stop timeout to 30 seconds everywhere it is stated**:
`stop_grace_period: 30s`, `DevRunner.gracePeriod = .seconds(30)`, `-t 30` /
`--stop-timeout 30` in the generated README. Record it as a dated amendment
in ADR 0040 §7. No framework behaviour changes.

Reasons:

- It is the only option that changes no behaviour: three numbers and their
  comments. A clean stop is as fast as before (0.2 s idle, about 8 s with a
  job running); the timeout is a ceiling.
- 30 s leaves about 8 s above the measured 22.4 s for a loaded host.
- The pins can then be computed from `WorkerTimings` and Vapor's own
  default, so a later change to either fails a test.

Rejected, with the reasons the ADR amendment should carry:

- **Lower `shutdownTimeout` in the generated `configure.swift`.** To fit
  15 s it would have to be about 1 s (15 − 12, less headroom), which cuts
  off healthy slow requests on every deploy. It also adds a line to every
  app's configuration that exists only for an outage.
- **Make the two stops overlap** (the queue's handler starts the HTTP
  server's stop itself, so the worst case is 12 s). It makes CumulusQueue
  depend on the order inside Vapor's `ServeCommand` shutdown, and it changes
  what an app serves during the grace. Too much machinery to save 10 s
  during an outage.
- **Give `/up`'s ping a short deadline.** `/up` is only the request that is
  always there; any app request that touches MongoDB is in flight the same
  way, and cancelling a task does not interrupt a MongoKitten call (#329).
- **Accept the kill and say so.** The fix is one number, and the healthy
  slow-job-plus-slow-request case above would be killed too.

### Flags for the plan gate

- **The issue is `kind:gap` and names no Prose source file.** The planner's
  rule is to stop in that case. This plan proceeds because the orchestrator
  asked for it explicitly and nothing in it depends on Prose's behaviour:
  every fact comes from Vapor's source, the queue's source and the probe
  above. The owner should say if that reading is wrong.
- **The ADR change is an in-place dated note**, although
  `docs/adr/README.md` says records are never edited. ADR 0040 §7 already
  carries two such notes (#335, #329) on the same bullets, and the
  orchestrator prefers an amendment. The alternative is a new `extends`
  record (0059 or later; check `ls docs/adr` on `origin/master` at commit
  time) plus one README index line.

## Milestone

M3 (jobs and mail, PRD §5; epic #20). The Prose need: Prose runs its jobs
inside the web process (`SOLID_QUEUE_IN_PUMA: true`,
`prose-rails/config/deploy.yml:54`; `plugin :solid_queue`,
`config/puma.rb:38`) and deploys by stopping the container. The Swift port
runs jobs inside `App serve` the same way (ADR 0040 §7), so its deploy stop
must end before the kill. Listed in `docs/issues/m3/README.md` line 135.

## ADR Coverage

No new app-developer-facing API. The decision is recorded as a dated
amendment to ADR 0040 §7 (`docs/adr/0040-queue.md`), which already owns the
shutdown rules and the 15 s figure. No `/design-api` run is needed.

## Files to Touch

- `docs/adr/0040-queue.md` — §7: change the three 15 s figures in the
  **Shutdown** bullet to 30 with a dated "*Amended … (#345)*" note; replace
  the closing sentence of **Shutdown is bounded** ("#345 tracks the
  generated app's total stop budget") with the decision, the arithmetic
  (2 + 8 + 2 + 10 = 22 s), the measured figure with a link to the
  transcript, the rule for an app that raises `shutdownTimeout` (raise the
  stop timeout by the same amount), and the four rejected options.
- `Sources/cumulus/AppTemplate/compose.yaml` — `stop_grace_period: 30s` and
  a rewritten comment above it (text below).
- `Sources/cumulus/AppTemplate/README.md` — "Jobs" paragraph (lines
  234–239): 30 s, the 22 s worst case and what it is made of, `-t 30`,
  `--stop-timeout 30`; "Deploy" `docker run` example (line 301):
  `--stop-timeout 30`.
- `Sources/cumulus/Dev/DevRunner.swift` — `gracePeriod = .seconds(30)` and
  its doc comment (the worst case, not "about 9 seconds … 15").
- `docs/cli/dev-output.md` — "Stopping the server": 30 seconds, the worst
  case, and the renamed test's display name.
- `Sources/CumulusQueue/QueueWorker.swift` — comments only:
  `WorkerTimings.shutdownGrace` ("the generated `stop_grace_period` is
  15 s"), `shutdownMargin` ("matching the + 2 s the stop timeouts already
  allow"), and `stop()` ("#345 tracks …") now state the 30 s budget and
  point at ADR 0040 §7.
- `Sources/CumulusQueue/QueueBootHandler.swift` — comment only:
  `shutdownAsync`'s "#345 tracks …" sentence, same replacement.
- `Package.swift` — add `.product(name: "Vapor", package: "vapor")` to
  `CumulusCLITests`' dependencies and extend the comment above them (Vapor
  for `HTTPServer.Configuration`'s default `shutdownTimeout`, #345).
- `Tests/CumulusCLITests/StopBudget.swift` — new, small: the worst case
  computed from `WorkerTimings()` and Vapor's default, shared by the two
  pins. In its own file so `import Vapor` does not meet
  `@testable import cumulus_cli` names (`Routes` and others are ambiguous).
- `Tests/CumulusCLITests/DevRunnerTests.swift` — line 166–170: the pin
  becomes "outlasts the queue's and the HTTP server's worst-case stop".
- `Tests/CumulusCLITests/NewCommandTests.swift` — `composeGivesTheAppsJobsTimeToStop`
  (line 1030, 1039–1040) and `readmeSaysWhereJobsRun` (phrase list, line
  1062–1069): pin the worst case.
- `docs/demos/m3/stop-budget/probe` — new: the probe script (recipe below).
- `docs/demos/m3/stop-budget/transcript.txt` — new: its unedited output.
- `docs/demos/m3/stop-budget/README.md` — new, short: the question, the
  command line, versions, one line per scenario, what it does not show.
  Modelled on `docs/demos/m3/queue-claiming/README.md`, a tenth the size.
- `docs/issues/m3/README.md` — tick #345 (line 135); add a box for any
  follow-up filed (see Risks: prose-swift).

## Order of Operations

0. `git fetch`; rebase if `origin/master` moved. Re-read ADR 0040 §7 after
   the rebase (parallel sessions edit it).

1. **Test support first.** Add the Vapor product to `CumulusCLITests` in
   `Package.swift`. Create `Tests/CumulusCLITests/StopBudget.swift`:

   ```swift
   import CumulusQueue
   import Vapor

   /// The longest a generated app's `App serve` takes to stop (ADR 0040 §7).
   enum StopBudget {
       static let queue: Duration = {
           let timings = WorkerTimings()
           return timings.shutdownMargin + timings.shutdownGrace + timings.shutdownMargin
       }()
       static let httpServer = Duration.nanoseconds(HTTPServer.Configuration().shutdownTimeout.nanoseconds)
       static let worstCase = queue + httpServer
       /// Above the worst case, for a loaded host.
       static let headroom = Duration.seconds(5)
   }
   ```

   `HTTPServer.Configuration()` was read as unambiguous (only one
   initializer has every parameter defaulted) but **not compiled**; if it is
   ambiguous use `HTTPServer.Configuration(hostname: "127.0.0.1")`. Verify:
   `swift build --build-tests`.

2. **Change the pins, see them fail.**
   - `DevRunnerTests`: rename to `@Test("the default grace period outlasts
     the queue's and the HTTP server's worst-case stop")`;
     `#expect(StopBudget.queue == .seconds(12))`,
     `#expect(StopBudget.httpServer == .seconds(10))`,
     `#expect(runner.gracePeriod >= StopBudget.worstCase + StopBudget.headroom)`.
   - `composeGivesTheAppsJobsTimeToStop`: replace
     `>= grace + .seconds(2)` with `>= StopBudget.worstCase + StopBudget.headroom`;
     add comment pins: the comment contains `"\(StopBudget.worstCase.components.seconds) seconds"`
     (22) and `"\(StopBudget.httpServer.components.seconds) seconds"` (10),
     and keeps `SIGTERM` and the 8-second pin.
   - `readmeSaysWhereJobsRun`: add `"\(StopBudget.worstCase.components.seconds) seconds"`
     to the phrase list. The `devGrace` phrases follow the new value by
     themselves.
   Verify: `swift test --filter CumulusCLITests` fails on exactly these
   three tests (15 < 27; missing phrases).

3. **Change the values and the text.**
   - `DevRunner.gracePeriod = .seconds(30)` with its comment.
   - `compose.yaml`:

     ```yaml
         # How long Docker waits after SIGTERM before it kills the container.
         # The app runs the jobs (README "Jobs"): on SIGTERM it gives running
         # jobs 8 seconds, then cancels them and puts them back to run again;
         # then the HTTP server waits up to 10 seconds for requests in flight.
         # A clean stop with a job running takes about 9 seconds (near-instant
         # with none). The worst case is 22 seconds, when MongoDB has stopped
         # answering: 12 for the jobs to give up, then 10 for the server.
         # Keep this above 22 seconds, and keep the line: without it some
         # Docker versions kill after 3 seconds, mid-job.
         stop_grace_period: 30s
     ```

   - Template `README.md` "Jobs" and "Deploy", `docs/cli/dev-output.md`.
   Verify: `swift test --filter CumulusCLITests` passes;
   `grep -rn "15 seconds\|-t 15\|stop-timeout 15\|stop_grace_period: 15" Sources docs/cli`
   prints nothing.

4. **Queue comments.** Edit the three doc comments in `QueueWorker.swift`
   and the one in `QueueBootHandler.swift`. No code changes: `git diff
   Sources/CumulusQueue` must show comment lines only. Verify:
   `grep -rn "#345 tracks" Sources docs/adr` prints nothing after step 6.

5. **Probe.** Write `docs/demos/m3/stop-budget/probe` (recipe below), run it
   once from the repository root with the template changes staged, and
   commit its unedited output as `transcript.txt`. Write the short README
   from the transcript.

6. **ADR.** Amend ADR 0040 §7 with the decision, quoting the transcript's
   figures (not this plan's). If the probe's worst case is above 25 s or any
   30 s stop exits 137, stop and report: the number is wrong and the owner
   decides again.

7. Tick #345 in `docs/issues/m3/README.md`. Run `swift format`, `bin/check`,
   and `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.
   State all three results in the PR body.

### Probe recipe (step 5)

Model the script on `docs/demos/m3/queue-claiming/probe` (bash 3.2, no
`timeout(1)`, `python3 -I` for sub-second times, an EXIT trap that unpauses
mongo, runs `docker compose down -v`, removes the image and the scratch
directory; nothing removed by pattern). Needs Docker with compose, `git`,
`tar`, `python3`. About 4.5 minutes for a cold image build, then about one
minute per scenario.

1. `SCRATCH=$(mktemp -d)`; `git archive "$(git write-tree)" | tar -x -C
   "$SCRATCH/cumulus"` (the index: stage the template edits first).
2. `(cd "$SCRATCH/cumulus" && swift build --product cumulus)` — about one
   minute; the CLI links no Vapor.
3. `(cd "$SCRATCH" && cumulus/.build/debug/cumulus new probe345 --path cumulus)`.
   The `--path` is relative to the working directory; `../cumulus` fails.
4. Give the app a queue, or no worker runs: write `app/jobs/TickJob.swift`
   (a `Job` whose `perform` logs one line, and a function that sets
   `app.cumulus.queue.jobs = [TickJob.self]` and
   `app.cumulus.queue.recurring = [.everyMinute(TickJob())]`), and insert a
   call to it before `try app.cumulus.routes(Routes.self)` in
   `app/config/configure.swift`. Fail the probe if the insertion point is
   not found.
5. `docker build --build-context "cumulus=$SCRATCH/cumulus" -t cumulus-345-probe "$SCRATCH/probe345"`.
6. Write a compose file from the generated one, changing only: `build: .` →
   `image: cumulus-345-probe`; the `ports:` key and its one entry removed
   (8080 may be taken); `LOG_LEVEL: info` added under `environment:`. **Do
   not touch `stop_grace_period`**: the probe tests the generated value.
   `COMPOSE_PROJECT_NAME=cumulus-345-probe-$$`.
7. Each scenario starts from `docker compose up -d --wait` and ends with
   `down -v`. The witness is `docker inspect --format '{{.State.ExitCode}}'`
   on the app container (0 clean, 137 killed) and the elapsed time of the
   stop command.
   - **P0:** `docker inspect --format '{{.Config.StopTimeout}}'` is 30.
   - **P1, control:** MongoDB healthy, `docker compose stop app`: exit 0, a
     second or less.
   - **P2, health check only:** `docker pause` mongo, wait 7 s,
     `docker compose stop app`: exit 0; record the time.
   - **P3, worst case, three runs:** wait until second 55 of the minute;
     `docker pause` mongo; wait until 0.5 s past the minute (the scheduler's
     pass is now in flight); start a held request with
     `docker exec -d <app> bash -c 'exec 3<>/dev/tcp/127.0.0.1/8080; printf "GET /up HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n" >&3; sleep 300'`;
     wait 1 s; `docker compose stop app`. Assert exit 0, under 30 s, and the
     three give-up lines in `docker logs -t --since <pause>`. The planner
     measured 22.36 s. The timing matters: SIGTERM more than about 8 s after
     the pause gives a shorter stop, because the driver's 30 s timeout ends
     the request first.
   - **P4, negative control:** P3's setup, stopped with `docker stop -t 15`:
     exit 137. This is the value before this change.
8. Print `PASS`/`FAIL` per assertion, `MEASURED` for recorded times, and
   exit 1 if any failed.

## Test Strategy

- **Swift Testing, `CumulusCLITests`** (no MongoDB needed for these):
  - `DevRunnerTests` "the default grace period outlasts the queue's and the
    HTTP server's worst-case stop" — replaces "…outlasts the queue's
    shutdown grace". Pins the queue's share at 12 s, Vapor's default at
    10 s, and `gracePeriod ≥ 22 s + 5 s`.
  - `NewCommandTests.composeGivesTheAppsJobsTimeToStop` — same inequality
    on the generated `stop_grace_period`; the comment above the line names
    22 seconds, 10 seconds, 8 seconds and SIGTERM. The existing equality
    with `DevRunner.gracePeriod` and the `docs/cli/dev-output.md` "up to N
    seconds" pin stay and follow the new value.
  - `NewCommandTests.readmeSaysWhereJobsRun` — the "Jobs" section names the
    22-second worst case; `-t 30`, `--stop-timeout 30` and
    `stop_grace_period: 30s` follow from `devGrace`.
  These three change on purpose. It is not a regression: the old pins
  asserted `≥ grace + 2 s`, which a 15 s timeout passed while the app was
  being killed.
- **Mutant check** (state the result in the PR body): with
  `gracePeriod = .seconds(25)` the DevRunner pin fails; with
  `stop_grace_period: 25s` in the template the compose pin fails twice
  (inequality, and equality with DevRunner).
- **Generator build:** `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
  (the template changed).
- **The probe** is the proof of the third acceptance criterion. It is not in
  `bin/check`: it needs Docker, an image build and a paused MongoDB, and a
  hung driver call cannot be bounded by `.timeLimit`. Its transcript is
  committed.
- No golden files change. No real-MongoDB integration test is added: the
  behaviour under test is Vapor's and Docker's, and no framework code
  changes.
- `bin/check` before the PR.

## Non-Goals

- Changing `WorkerTimings` (grace, margin) or anything in `stop()` — #329's
  ground, and the issue's stated out-of-scope. `Sources/CumulusQueue` gets
  comment edits only.
- Setting `shutdownTimeout` in the generated `configure.swift`, or adding a
  Cumulus setting for it.
- Stopping the HTTP server from a Cumulus lifecycle handler, or reordering
  shutdown.
- A deadline on `Database.ping()` or in `HealthController`. If the owner
  wants `/up` to answer 503 quickly during an outage, that is its own issue
  against ADR 0019.
- Changing the health check's `interval` or `timeout`.
- Editing `docs/demos/m3/queue-claiming/` (README, transcript, probe): it is
  the record of a past run and says "15 s" correctly for its date.
- Editing `docs/plans/issue-304.md`, `issue-305.md` or `issue-329.md`.
- Editing prose-swift in this PR (see Risks).
- A new test that silences MongoDB inside `swift test`.

## Risks

- **`import Vapor` in `CumulusCLITests`.** Not compiled by the planner.
  Vapor already links into this test target through `CumulusQueue`, so the
  cost is the manifest line. Keep the import in `StopBudget.swift` only. If
  it fails on Linux for a reason not seen here, fall back to a literal
  `Duration.seconds(10)` in `StopBudget` with a comment naming
  `HTTPServer.Configuration.shutdownTimeout`, and say so in the PR body.
  Probe Linux in a `swift:6.2-noble` container (`swift build --build-tests`
  on its own filesystem), since CI is disabled.
- **A Vapor bump that changes the default** fails the 10 s pin by design;
  the fix then is a new decision, not a new number in the test.
- **An app that raises `shutdownTimeout`** has a larger worst case than the
  generated files state. The ADR note and the compose comment say to raise
  the stop timeout with it; nothing enforces it.
- **The worst-case probe run is timing-sensitive** (pause, minute tick,
  SIGTERM within about 8 s). A run that misses the window is still a clean
  exit, only shorter; assert exit code and `< 30 s`, record the time, and
  assert the three give-up lines only in P3. If P3's lines are missing in
  all three runs the timing is off, not the app.
- **Docker Desktop on macOS only.** The planner's numbers and the committed
  transcript are from it; Linux Docker is not probed. Say so in the demo
  README.
- **`cumulus dev` waits longer for a stuck child.** `gracePeriod` is also
  passed to the Tailwind child's `stop`; a child that ignores SIGTERM now
  holds a rebuild or Ctrl-C for 30 s instead of 15. Accepted.
- **Text scans over the template.** `NewCommandTests` scans the generated
  README and `compose.yaml` for several phrase sets (the `restart:` count,
  `healthcheck:` count, prune/force wording). Keep the new text free of
  `restart:` and `healthcheck:`, and run the whole of `CumulusCLITests`.
- **`docs/cli/dev-output.md` names the test by its display name**; rename
  both together.
- **prose-swift is not regenerated.** Its `compose.yaml` on the checked-out
  branch (`issue-307-subscribers`) has no `stop_grace_period` line at all,
  so its `docker compose stop` uses the daemon's default (3 s measured in
  #304). After this merges, check for an existing prose-swift issue and
  otherwise file one: add `stop_grace_period: 30s` with the template's
  comment. Add its box to the M3 ledger.
- **The unexplained 1.7 s tail** seen once after the last log line. With
  30 s the measured total (22.4 s) still leaves 7.6 s.

## Complexity Assessment

medium — no framework behaviour changes and the edits are numbers, comments
and three test pins, but it spans the ADR, the generator template, the dev
runner, a test-target dependency and a Docker probe with a committed
transcript.
