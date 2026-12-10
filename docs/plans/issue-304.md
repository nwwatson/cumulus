# Issue #304: CLI: jobs under cumulus dev and in the generated app — workers run inside serve (ADR 0040)

Planned 2026-12-09 against `origin/master` b24e503 (branch
`issue-304-jobs-under-dev`).

## Understanding

ADR 0040 §7 already puts the workers and the scheduler inside `App serve`
(#293, #294, both merged). `cumulus dev` runs `App serve`, and the generated
`compose.yaml` runs it in the `app` container, so jobs already run in both
places without a new process. The issue asks for three things: prove that,
document it in the generated app, and make sure a restart or a deploy gives
the workers time to stop.

**Two real defects were found. The first is the only Swift change.**
`DevRunner.gracePeriod` (`Sources/cumulus/Dev/DevRunner.swift`) is 5 seconds.
On a rebuild `DevRunner` calls `server.stop(gracePeriod:)`, which sends
SIGTERM, waits 5 s, then SIGKILLs (`ChildProcess.stop`). The queue gives
running jobs 8 s before it cancels and releases them
(`WorkerTimings.shutdownGrace`, ADR 0040 §7). So today a server with a job in
`perform` is killed 3 s before the release can happen. The job stays claimed
until its 60-second lease expires, and then runs as attempt 2. The second
acceptance criterion fails on master. The fix is to raise the grace to 10 s.

**The second is in the generated `compose.yaml`: Docker's default stop
timeout cannot be relied on.** The file sets no `stop_grace_period`. On the
machine probed (Docker Desktop, engine 29.8.2) a plain `docker stop` and
`docker compose stop app` sent SIGKILL 3 seconds after SIGTERM, not 10. The
app container was killed with its job still claimed (exit code 137, no
release). With `stop_grace_period: 10s` the same stop took 8.2 s, exited 0
and released the job. The third criterion offers "Docker's default 10 s, or
an explicit `stop_grace_period`"; only the explicit value works, so the plan
takes it and the comment must not call 10 s Docker's default. ADR 0040 §7
says the 8 s grace is "under Docker's default 10-second stop timeout"; that
premise did not hold here. The plan does not edit the ADR (see Risks and the
note for the owner).

The rest is a README "Jobs" section and tests.

### Facts verified by probe on 2026-12-09 (macOS, Swift 6.4.2, local mongod)

A scratch app from `cumulus new --path <worktree>`, with a `ProbeJob` that
logs, sleeps `seconds` and logs again, and a `GET /enqueue?seconds=N` route
that enqueues it. The scripts are in Test Strategy.

- **Criterion 1 holds on master.** Under `cumulus dev`, the only child of
  the CLI is `App serve` (Tailwind's watcher exited at once on this
  machine: no working binary). A
  job enqueued by `GET /enqueue?seconds=0` ran and `cumulus_jobs` was empty
  afterwards. The job's lines read:
  `[ INFO ] probe job finished [job.attempt: 1, job.id: 6b19d85a9a23392bb91ca1e3, job.name: ProbeJob]`
- **Criterion 2 fails on master.** With a 300-second job running, an edit
  caused a rebuild; the old server was gone 5 s after `rebuilt in`, no
  `released to run again` line was printed, and the job had not started
  again 20 s later.
- **`App serve` alone takes 8.1–8.3 s from SIGTERM to exit with a job in
  `perform`** (two runs: 8.32 s, 8.14 s). It logged
  `[ WARNING ] job ProbeJob <id> still running at shutdown: cancelled, and released to run again without using an attempt [job.id: <id>, job.name: ProbeJob]`,
  the stored document was `state: "ready", attempts: 0`, and the next
  `App serve` claimed it at once as `job.attempt: 1`. So 10 s leaves about
  1.7 s of margin on this machine.
- **Vapor shuts lifecycle handlers down before storage**
  (`Application.asyncShutdown`), and the HTTP server stops in storage
  shutdown. So the server keeps listening during the workers' 8 s; the
  whole wait is inside the old process, and `DevRunner` starts the new
  server only after the old one exited.
- **A job that succeeds logs nothing from the framework.** `JobRunner.run`
  logs only failures, retries and superseded claims. The lines a developer
  sees for a healthy job are the ones `perform` writes through `job.logger`.
  The README must say this.
- **Production hides `INFO` lines.** Vapor's default level is `.notice` in
  production and `.info` elsewhere (`LoggingSystem+Environment.swift`),
  overridden by `LOG_LEVEL`. In the container the worker's start line and a
  job's `info` lines do not appear unless `LOG_LEVEL=info` is set. Warnings
  and errors (a failed job, a job released at shutdown) do appear.
- **A fresh generated app runs no worker.** The queue installs itself only
  when `app.cumulus.queue.jobs` or `recurring` is set, and the template's
  `configure.swift` sets neither. The README must say jobs start once one
  of them is set.
- **The served binary's argv is not the canonical path.** `ps` showed
  `/tmp/…/.build/out/Products/Debug/App serve` where `pwd -P` gives
  `/private/tmp/…`. The probe script finds the server as a child of the
  CLI's pid, not by path.
- **Compose accepts `stop_grace_period: 10s`** on the app service
  (`docker compose config`, Docker 29.8.2); the container then shows
  `Config.StopTimeout` 10. The generated file has none today, and the
  container shows `StopTimeout` `<nil>`.
- **`bin/demo-m0` waits 30 s for `cumulus dev` to exit**, more than two
  children stopped one after the other at 10 s each. No change needed
  there.

### Facts verified in a container on 2026-12-09 (Docker Desktop, engine 29.8.2, linux/arm64)

The generated app's image (release build, 262 s), with the same `ProbeJob`
logging at `notice`, run through the generated `compose.yaml`.

| Stop | Time to exit | Exit code | Job |
|---|---|---|---|
| `docker stop`, no job running | 0.2 s | 0 | — |
| `docker kill -s TERM`, job running | 8.2 s | 0 | released, `attempts` unchanged |
| `docker stop` (default), job running | 3.2 s | 137 | still claimed; not run again 30 s later |
| `docker compose stop app` (file as generated today), job running | 3.2 s | 137 | still claimed |
| `docker stop -t 10`, job running | 8.2 s | 0 | released |
| `docker compose stop app` with `stop_grace_period: 10s`, job running | 8.2 s | 0 | released; ran again on `start` |
| `docker compose down -v` with `stop_grace_period: 10s`, job running | 8.4 s | — | — |

- The app itself is sound on Linux: as PID 1 (the entrypoint `exec`s it)
  it handles SIGTERM, waits the 8 s and exits 0.
- `docker events` for the default stop showed `kill 15` and then `kill 9`
  three seconds later. A plain `mongo:8` container running a shell that
  ignores SIGTERM was killed after 3.1 s too, so this is the engine's
  default here and nothing in the template. Why this engine's default is
  3 s and not the documented 10 s was not established.
- Services listed by `docker compose ps --services`: `app`, `mongo`.

### Interpretations, flagged

- The issue's Tests line asks for "dev-loop unit tests on `DevLoop`'s state
  machine". `DevLoop` is pure by design (no clocks, no processes; see its
  doc comment), and the grace lives in `DevRunner`. The plan puts the new
  tests in `DevRunnerTests` and adds none to `DevLoopTests`: the existing
  cases "a failed build keeps the previous server" and "an exit of a
  replaced server is ignored" already pin the state machine's part.
- The plan writes `stop_grace_period: 10s` out in compose. The criterion
  allows Docker's default instead; the container probe shows the default
  cannot be relied on, so the explicit value is required, not a preference.
- The plan adds `"CumulusQueue"` to the `CumulusCLITests` test target in
  `Package.swift`. That file is outside the directories the orchestrator
  named. It is one word in a test target's dependency list, it does not
  touch `Sources/CumulusQueue` or `Sources/CumulusTesting`, and
  `CumulusTesting` (already a dependency of the test target) already links
  `CumulusQueue`. If it is not acceptable, the fallback is in Test Strategy.

## Milestone

M3 (PRD §5): "a scheduled newsletter reaches a real inbox". The Prose need
is `config/deploy.yml`'s `SOLID_QUEUE_IN_PUMA: true`: Prose runs its jobs in
the web process, with `bin/dev` in development. prose-swift needs
`cumulus dev` and its compose deploy to run `SendScheduledNewslettersJob`
and `SendNewsletterJob` without a second process, and a deploy must not
strand a newsletter send for a minute or use up its retries. #314 (the M3
demo) restarts the app and depends on this.

## ADR Coverage

No new API surface. ADR 0040 §7 covers every behaviour here: workers inside
`App serve`, the 8-second shutdown grace, "`cumulus dev` needs nothing new:
it runs `serve`", and "the generated compose file keeps two services". Its
remark that 8 s is "under Docker's default 10-second stop timeout" did not
hold in the container probe (Understanding); the plan meets the ADR's
intent — the stop timeout exceeds the grace — by writing the timeout out,
and leaves the ADR's text to the owner. ADR 0040 §6 covers the README's
scheduler sentence (every serving process runs the scheduler; a tick is
claimed once). ADR 0040 §4 covers the lease and at-least-once wording.

Raising `DevRunner.gracePeriod` is internal to the CLI and changes no
app-developer-facing name. No ADR is amended.

## Files to Touch

- `Sources/cumulus/Dev/DevRunner.swift` — `gracePeriod` default from
  `.seconds(5)` to `.seconds(10)`, with a doc comment that names the queue's
  8 s and Docker's 10 s. This is the fix for criterion 2.
- `Sources/cumulus/AppTemplate/compose.yaml` — add `stop_grace_period: 10s`
  to the `app` service with a comment stating why (criterion 3, and the
  fix for the 3-second kill found in the container). Still two services.
- `Sources/cumulus/AppTemplate/README.md` — new `## Jobs` section between
  `## Run` and `## Deploy`; one sentence in `## Run` and one in `## Deploy`
  pointing at it (criterion 4).
- `Tests/CumulusCLITests/DevRunnerTests.swift` — two new cases: the default
  grace outlasts the queue's, and a restart lets the old server finish
  stopping before the next one starts.
- `Tests/CumulusCLITests/NewCommandTests.swift` — two new cases: compose
  gives the app's jobs time to stop, and the README says where jobs run.
- `Package.swift` — add `"CumulusQueue"` to `CumulusCLITests`' dependencies
  and extend the comment above them, so the tests read
  `WorkerTimings().shutdownGrace` instead of copying the number 8.
- `docs/cli/dev-output.md` — a short "Stopping the server" section: the
  10 s grace, why, and that a restart with a job running takes up to 8 s
  longer.

Not touched: `Sources/cumulus/Dev/DevLoop.swift`,
`Sources/cumulus/Dev/ChildProcess.swift`, `Sources/CumulusQueue/**`,
`Sources/CumulusTesting/**`, `bin/**`, the `Dockerfile` and
`bin/docker-entrypoint` templates (the entrypoint already `exec`s the
server, so SIGTERM reaches it). `docs/issues/m3/README.md` is ticked by the
orchestrator.

## Order of Operations

1. **Rebase check.** `git fetch origin && git status`: the branch should
   sit on `origin/master`. If #318 or #305 merged meanwhile, rebase first;
   they may have touched `Package.swift`.

2. **`Package.swift`.** In the `CumulusCLITests` target add `"CumulusQueue"`
   to the dependency array and add to the comment above it: "CumulusQueue
   for `WorkerTimings`: the dev loop's and the compose file's stop timeouts
   are pinned against the queue's shutdown grace (#304)". Verify:
   `swift build --build-tests` still passes.

3. **Write the failing tests first** (steps 4–6 make them pass). Add the
   four cases described in Test Strategy. Verify:
   `swift test --filter DevRunnerTests` fails on "the default grace period
   outlasts the queue's shutdown grace" (5 s < 8 s + 2 s) and
   `swift test --filter NewCommandTests` fails on the two new cases. The
   restart-order case passes already; it is a regression pin.

4. **`DevRunner.swift`.** Replace the `gracePeriod` line with:

   ```swift
   /// How long a stopped child gets between SIGTERM and SIGKILL. Ten
   /// seconds: `App serve` gives running jobs 8 seconds before it cancels
   /// them and puts them back (ADR 0040 §7), and a server killed sooner
   /// leaves its jobs claimed until their leases expire. It is also the
   /// generated compose file's `stop_grace_period`, so a restart here
   /// behaves as a deploy does.
   var gracePeriod: Duration = .seconds(10)
   ```

   Nothing else in the file changes: the restart, `.stopChildren` and the
   `defer` all read `gracePeriod` already. Tailwind's watcher shares the
   value; it exits at once on SIGTERM, so the ceiling costs nothing.

5. **`compose.yaml` template.** In the `app` service, between the
   `environment:` block (after the commented `MAIL_FROM` line) and
   `depends_on:`, add:

   ```yaml
       # How long Docker waits after SIGTERM before it kills the container.
       # The app runs the jobs (README "Jobs"): on SIGTERM it gives running
       # jobs 8 seconds, then cancels them and puts them back to run again.
       # Keep this above 8 seconds, and keep the line: without it some
       # Docker versions kill after 3 seconds, mid-job.
       stop_grace_period: 10s
   ```

   The comment must contain the literal `8 seconds` and `SIGTERM` (the
   test pins both). It must not say that 10 seconds is Docker's default.
   Do not add a `restart:` key or a third service; an existing test
   forbids `restart:`.

6. **`README.md` template.** Add `## Jobs` between `## Run` and
   `## Deploy`. Wording is free; these facts are required and pinned:

   - Jobs run inside the server. `App serve` starts the workers and the
     scheduler once `app/config/configure.swift` sets
     `app.cumulus.queue.jobs` or `app.cumulus.queue.recurring`. A new app
     sets neither and runs none.
   - Nothing else to start: `cumulus dev` runs `App serve`; under
     `docker compose` the `app` container runs the jobs. `db prepare`,
     `db seed`, `routes` and `assets build` never run jobs.
   - A separate worker container is not supported: there is no worker-only
     command in Cumulus M3. Use the sentence "A separate worker container
     is not supported" verbatim.
   - Reading the log. Job lines share the server's stream (the
     `cumulus dev` terminal; `docker compose logs app`). Show a sample
     block with these lines (the shapes are copied from the probe above;
     the second is a line the app's own `perform` wrote through
     `job.logger`):

     ```
     [ INFO ] queue: running jobs in this process, concurrency 3, polling every 1.0 seconds
     [ INFO ] newsletter sent [job.attempt: 1, job.id: 6b19d85a9a23392bb91ca1e3, job.name: SendNewsletterJob]
     [ ERROR ] job failed, retrying at <time>: <error> [job.attempt: 1, job.id: …, job.name: SendNewsletterJob]
     [ ERROR ] job failed: <error> [job.attempt: 5, job.id: …, job.name: SendNewsletterJob]
     [ WARNING ] job SendNewsletterJob … still running at shutdown: cancelled, and released to run again without using an attempt [job.id: …, job.name: SendNewsletterJob]
     ```

     Then say: every line the queue writes about a job, and every line
     `perform` writes through `job.logger`, ends with the job's name and id
     (`job.name`, `job.id`) and usually its attempt. A job that succeeds is
     deleted and the queue logs nothing for it, so log from `perform` when
     a line is wanted. A job that used all its attempts stays in the
     `cumulus_jobs` collection with its `lastError`.
   - Production logs at `notice`, so the `INFO` lines above are hidden in
     the container; set `LOG_LEVEL=info` (under `environment:` in
     `compose.yaml`) to see them. Warnings and errors always show.
   - The scheduler. Every container that runs `App serve` also runs the
     scheduler. That is safe with more than one: each tick is claimed once
     in the database, so a recurring job is enqueued once however many app
     containers run. Schedules are in UTC.
   - Stops and restarts. On SIGTERM (a `cumulus dev` rebuild, Ctrl-C,
     `docker compose stop`, a redeploy) the workers stop taking jobs, give
     running jobs 8 seconds, then cancel them and put them back to run
     again without using an attempt. `cumulus dev` and `compose.yaml`
     (`stop_grace_period: 10s`) both wait 10 seconds before killing, to
     leave room for that. Say that the compose line must stay, and that a
     bare `docker stop <container>` on a container not created by this
     compose file needs `-t 10` (or `docker run --stop-timeout 10`),
     because Docker's own default may be shorter than 8 seconds. A server that is killed or crashes leaves its jobs
     claimed; they run again when the 60-second claim expires, and that
     uses an attempt. Either way a job can run twice, so every job must be
     idempotent. A rebuild under `cumulus dev` while a job is running
     takes up to 8 seconds longer to restart.

   In `## Run`, after the sentence ending "Ctrl-C stops everything.", add:
   "Jobs run inside this server; see "Jobs"." In `## Deploy`, after the
   paragraph that ends "which is the route to point a host's health probe
   at.", add one short paragraph: the `app` container also runs the jobs
   and the scheduler, and `stop_grace_period` in `compose.yaml` gives them
   time to stop (see "Jobs"). In the "To run the bare image against your
   own MongoDB" block, add `--stop-timeout 10` to the `docker run` line,
   since that container gets no compose setting.

   Constraints from existing tests on this file: do not write `--force` or
   `--prune` anywhere in the new text; keep `## Routes`, `## Forms`,
   `## Run` in that order; in `## Deploy`, any new line containing
   `start_period`, `is unhealthy` or `MongoDB is down` must be at most 78
   columns (simplest: do not use those words).

7. **`docs/cli/dev-output.md`.** Add a section "Stopping the server" before
   "Numbers": on a rebuild, Ctrl-C or SIGTERM, `cumulus dev` sends the
   server SIGTERM and waits up to 10 seconds before SIGKILL
   (`DevRunner.gracePeriod`); the server's job workers use up to 8 of them
   (ADR 0040 §7); the next server starts only after the old one exited; the
   value is pinned by `DevRunnerTests` "the default grace period outlasts
   the queue's shutdown grace". List under "Informational lines" nothing
   new: the job lines are the app's, not the CLI's.

8. **Format and gate.** `swift format lint` (run the repo's formatter, do
   not hand-align), then `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
   (criterion 5; about 10 minutes of nested builds).

9. **Mutant check** (each must fail the named test, then be reverted):
   - `gracePeriod` back to `.seconds(5)` → "the default grace period
     outlasts the queue's shutdown grace".
   - In `.restartServer`, `server?.stop(gracePeriod: .zero)` → "a restart
     lets the old server finish stopping before the next one starts".
   - In `.restartServer`, move `server?.stop(gracePeriod: gracePeriod)` to
     after `try child.start { … }` (stop the old server after launching the
     new one) → the same test (the order of the lines).
   - `stop_grace_period: 8s` in the template → "compose gives the app's
     jobs time to stop".
   - Delete "A separate worker container is not supported" from the
     README → "the README says where jobs run".

10. **Hand the probes to the orchestrator.** The two scripts in Test
    Strategy are run after step 8 and their output goes in the PR body
    (criteria 1 and 2, and the container shape). Expected results are
    listed with each script.

## Test Strategy

All Swift Testing. No Mongo is needed by the new unit tests. No golden
changes. No existing test changes meaning; `DevRunnerTests`' private
`runner(app:builder:)` helper keeps overriding the grace to 1 s for the
other cases.

### `DevRunnerTests` (suite "cumulus dev runner") — two new cases

Add `import CumulusQueue` to the file.

1. **"the default grace period outlasts the queue's shutdown grace"**

   ```swift
   let runner = DevRunner(app: URL(fileURLWithPath: "/x"))
   #expect(runner.gracePeriod >= WorkerTimings().shutdownGrace + .seconds(2))
   ```

   `WorkerTimings` is `package` in CumulusQueue with a `package init`, so
   the test target can read it. Two seconds is the margin the probe showed
   is needed with room to spare (exit came 0.1–0.3 s after the 8 s). If the
   queue's grace is ever raised, this fails and names the place to change.

2. **"a restart lets the old server finish stopping before the next one
   starts"** — the automated stand-in for criterion 2, without Vapor. It
   drives `DevRunner.loop(_:)` with the file's `ScriptedBuilder` and a
   shell script in place of the `App` binary:

   - `temporaryApp()` as the other cases use. Write
     `<app>/FakeApp` (mode 0755; the app root is not a watched path):

     ```sh
     #!/bin/sh
     trap 'sleep 1; echo stopped >> "$0.log"; exit 0' TERM
     echo started >> "$0.log"
     while true; do sleep 0.1; done
     ```

     The trap is installed before `started` is written, so a reader that
     has seen `started` knows SIGTERM will be handled. The one-second
     sleep in the trap stands for the workers' grace.
   - `ScriptedBuilder(build:binaryPath:)` with the counting initializer.
     Build 1 writes `app/a.swift` (as "a source saved during the build
     queues exactly one more build" does) and returns `(true, .seconds(1))`.
     Build 2 first waits, with a 10 s deadline, until `FakeApp.log` holds
     one `started` line, then returns `(true, .seconds(1))`. `binaryPath`
     returns the script's URL.
   - Before calling `loop`, start a `Thread` that polls `FakeApp.log` until
     it holds two `started` lines (deadline 30 s), then
     `inbox.push(.shutdown)`. It pushes at the deadline too, so a broken
     run fails an expectation instead of hanging; the suite's one-minute
     limit is the backstop.
   - Runner: `DevRunner(app:builder:)` with `pollInterval = .milliseconds(20)`
     and `gracePeriod = .seconds(5)` (five times what the script needs).
   - Expect `FakeApp.log`'s lines to equal
     `["started", "stopped", "started", "stopped"]`, and
     `builder.buildCount == 2`, `builder.binaryPathCount == 2`.

   The first `stopped` proves the old server was given its time and not
   killed; its position before the second `started` proves the two
   servers never overlap, so two sets of workers never run at once. It
   takes about 2.5 s. `ChildProcess` passes the argument `serve`; the
   script ignores it.

### `NewCommandTests` — two new cases

Both generate with `AppGenerator(destination:appName: "hello",
cumulusDependency: .path("../cumulus"))` inside `withTemporaryDirectory`,
like their neighbours. Add `import CumulusQueue`.

3. **"compose gives the app's jobs time to stop"**
   - The service names are exactly `["app", "mongo"]`: collect the lines
     between `\nservices:\n` and `\nvolumes:\n` that match two spaces, a
     name, a colon and nothing else.
   - Slice the app service (from `\n  app:\n` to `\n  mongo:\n`, as
     "compose waits for the app through /up" does). It contains exactly one
     line `    stop_grace_period: <N>s`; parse `N` as an integer and expect
     `.seconds(N) >= WorkerTimings().shutdownGrace + .seconds(2)`.
   - The comment lines directly above that line (walk upward while the
     trimmed line starts with `#`) contain `SIGTERM` and
     `"\(WorkerTimings().shutdownGrace.components.seconds) seconds"`, so a
     changed queue grace makes the comment's number fail too.
   - The mongo service does not contain `stop_grace_period`.
   - The file contains neither `worker:` nor `jobs:` as a service line.

4. **"the README says where jobs run"**
   - `## Run`, `## Jobs`, `## Deploy` appear in that order; the section is
     the text between `\n## Jobs\n` and `\n## Deploy\n`.
   - The section contains each of: `App serve`, `cumulus dev`,
     `docker compose logs app`, `app.cumulus.queue.jobs`,
     `app.cumulus.queue.recurring`, `job.name`, `job.id`, `job.logger`,
     `LOG_LEVEL=info`, `scheduler`, `claimed once`,
     `A separate worker container is not supported`,
     `stop_grace_period: 10s`, `8 seconds`, `idempotent`. (Write the README so `claimed once`
     appears literally.)
   - Agreement with the framework: each of the queue's own phrases the
     README quotes — `queue: running jobs in this process`,
     `job failed, retrying at`,
     `released to run again without using an attempt` — appears in the
     section **and** in the concatenated text of
     `Sources/CumulusQueue/*.swift`, read through the suite's existing
     `Self.repoRoot`. This is a read, not an edit, of that
     directory. If a parallel issue rewords a log line, this case fails
     and the README is updated with it.
   - `## Run` contains `see "Jobs"`, and the text between `\n## Deploy\n`
     and the failure heading contains `stop_grace_period` and
     `--stop-timeout 10`.

### Existing tests that must stay green unchanged

- `NewCommandTests` "generated files never pass --prune or --force", "the
  README says what a failed db prepare at start looks like" (it asserts on
  the Deploy section's line widths and on words outside its section),
  "the README says where the form token starts", "compose runs the app
  beside MongoDB on a named volume", "compose waits for the app through
  /up".
- `DevLoopTests`, all cases: `DevLoop` does not change.
- `ChildProcessTests`: `ChildProcess` does not change.
- The gated generator build (`NewCommandTests`, `CUMULUS_GENERATOR_BUILD=1`):
  no Swift in the template changes, so it should pass as before; it is
  still run because the issue requires it.

### Fallback if the `Package.swift` edit is refused

Drop `import CumulusQueue`. In cases 1 and 3, read
`Sources/CumulusQueue/QueueWorker.swift` through `#filePath`, extract the
integer from `shutdownGrace: Duration = .seconds(<N>)` with `#require`, and
compare against that. It is weaker (a text scan of a file another issue is
editing) and is the reason the typed form is preferred.

### Probe 1 — criteria 1 and 2 under `cumulus dev` (run by the orchestrator)

Not committed as a `bin/` script: it needs port 8080, a local MongoDB and a
multi-minute build, and #314's demo will exercise the same path for real.
It lives here (this file is committed) and its output goes in the PR body.
Every wait is bounded (#329: a shutdown can hang), cleanup kills only pids
it recorded, and the database is a throwaway one that is dropped.

It was run on 2026-12-09 against master's CLI: probe A passed, probe B
failed as described in Understanding. It was then run against an archive
copy of the tree with only `gracePeriod` changed to 10 s and printed
`B: old server 54211 gone 8 s after 'rebuilt in'`, the
`released to run again` line, `B: job ran again 9 s after 'rebuilt in'`
with `job.attempt: 1`, and `RESULT: PASS`. **Expected after the fix:** the
same.

Save as a file outside the repo and run
`bash probe-304.sh <cumulus checkout>` after `swift build --product cumulus`.

```bash
#!/usr/bin/env bash
# Probe for #304: jobs under `cumulus dev`. Portable to bash 3.2 (no timeout(1)).
# Usage: probe-304.sh <cumulus checkout> [<existing scratch app>]
# Needs: a local mongod on 27017, mongosh, curl, python3, port 8080 free.
set -uo pipefail

CUMULUS="$(cd "$1" && pwd -P)"
CLI="$(cd "$CUMULUS" && swift build --show-bin-path)/cumulus"
[ -x "$CLI" ] || { echo "FAIL: build the CLI first (swift build --product cumulus)"; exit 1; }
for tool in curl mongosh; do command -v "$tool" >/dev/null || { echo "FAIL: no $tool"; exit 1; }; done

curl -s -o /dev/null http://127.0.0.1:8080/; [ $? -eq 7 ] || { echo "FAIL: port 8080 is in use"; exit 1; }

if [ -n "${2:-}" ]; then
  APP="$(cd "$2" && pwd -P)"
else
  SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/cumulus-304.XXXXXX")"
  SCRATCH="$(cd "$SCRATCH" && pwd -P)"
  (cd "$SCRATCH" && "$CLI" new jobsprobe --path "$CUMULUS" >/dev/null) || { echo "FAIL: cumulus new"; exit 1; }
  APP="$SCRATCH/jobsprobe"
  mkdir -p "$APP/app/jobs"
  cat > "$APP/app/jobs/ProbeJob.swift" <<'EOF'
import CumulusQueue

struct ProbeJob: Job {
    var seconds: Int

    func perform(_ job: JobContext) async throws {
        job.logger.info("probe job started, sleeping \(seconds)s")
        try await Task.sleep(for: .seconds(seconds))
        job.logger.info("probe job finished")
    }
}
EOF
  cat > "$APP/app/controllers/ProbeController.swift" <<'EOF'
import CumulusCore
import CumulusQueue
import Vapor

struct ProbeController: Controller {
    func enqueue(_ request: Request) async throws -> Response {
        let seconds = (try? request.query.get(Int.self, at: "seconds")) ?? 0
        try await request.queue.enqueue(ProbeJob(seconds: seconds))
        return Response(status: .ok, body: .init(string: "enqueued\n"))
    }
}
EOF
  python3 - "$APP" <<'EOF'
import sys
app = sys.argv[1]
def edit(path, old, new):
    text = open(path).read()
    assert old in text, (path, old)
    open(path, "w").write(text.replace(old, new, 1))
edit(app + "/app/config/routes.swift", '        Get("up", HealthController.show)',
     '        Get("up", HealthController.show)\n        Get("enqueue", ProbeController.enqueue)')
edit(app + "/app/config/configure.swift", "import CumulusMail", "import CumulusMail\nimport CumulusQueue")
edit(app + "/app/config/configure.swift", "    app.cumulus.seeds = seeds",
     "    app.cumulus.seeds = seeds\n    app.cumulus.queue.jobs = [ProbeJob.self]")
EOF
fi

DB="cumulus_probe_304_$$"
export MONGO_URL="mongodb://localhost:27017/$DB"
LOG="$(mktemp "${TMPDIR:-/tmp}/cumulus-304-log.XXXXXX")"
echo "app: $APP"; echo "log: $LOG"; echo "db:  $DB"

"$CLI" dev "$APP" > "$LOG" 2>&1 &
DEV=$!

fail=0
cleanup() {
  kill -TERM "$DEV" 2>/dev/null
  i=0; while kill -0 "$DEV" 2>/dev/null && [ $i -lt 60 ]; do sleep 0.5; i=$((i + 1)); done
  if kill -0 "$DEV" 2>/dev/null; then
    echo "FAIL: cumulus dev still alive 30 s after SIGTERM; killing"; fail=1
    kill -KILL "$DEV" 2>/dev/null
  fi
  # Sweep by remembered pid (children of this run only); never pkill -f.
  for pid in $SEEN; do
    kill -0 "$pid" 2>/dev/null && { echo "FAIL: orphan $pid"; fail=1; kill -KILL "$pid" 2>/dev/null; }
  done
  mongosh --quiet "$MONGO_URL" --eval 'db.dropDatabase()' >/dev/null 2>&1
}
trap cleanup EXIT

count() { grep -c -- "$1" "$LOG" 2>/dev/null || true; }
# wait_count <fixed string> <count> <seconds>: 0 when the log holds at least <count> matching lines in time.
wait_count() {
  local deadline=$(( $(date +%s) + $3 ))
  while [ "$(count "$1")" -lt "$2" ]; do
    [ "$(date +%s)" -ge "$deadline" ] && { echo "FAIL: waited $3 s for $2 x '$1'"; fail=1; return 1; }
    kill -0 "$DEV" 2>/dev/null || { echo "FAIL: cumulus dev exited"; fail=1; return 1; }
    sleep 0.2
  done
}
# The server is found as a child of this run's `cumulus dev`, not by path: its argv spells the
# build directory as SwiftPM printed it (/tmp/... on macOS where `pwd -P` says /private/tmp/...).
children() { ps -eo pid=,ppid=,args= | awk -v parent="$DEV" '$2 == parent'; }
serve_pids() { children | awk '/ serve$/ {print $1}'; }
SEEN=""

# --- Probe A: a job enqueued by a request runs, and no other process was started.
wait_count "built in " 1 "${CUMULUS_PROBE_BUILD_TIMEOUT:-1200}" || exit 1
i=0; until curl -fsS -o /dev/null http://127.0.0.1:8080/up 2>/dev/null; do
  i=$((i + 1)); [ $i -gt 60 ] && { echo "FAIL: /up never answered"; exit 1; }; sleep 0.5
done
wait_count "queue: running jobs in this process" 1 10
echo "A: children of cumulus dev ($DEV):"; children
SEEN="$SEEN $(children | awk '{print $1}' | tr '\n' ' ')"
[ "$(serve_pids | wc -l | tr -d ' ')" = 1 ] || { echo "FAIL: expected exactly one App serve"; fail=1; }
curl -fsS "http://127.0.0.1:8080/enqueue?seconds=0" || { echo "FAIL: enqueue"; fail=1; }
wait_count "probe job finished" 1 15 && echo "A: PASS $(grep -- 'probe job finished' "$LOG" | tail -1)"
sleep 1
left="$(mongosh --quiet "$MONGO_URL" --eval 'db.cumulus_jobs.countDocuments({})')"
[ "$left" = 0 ] && echo "A: PASS cumulus_jobs is empty" || { echo "FAIL: cumulus_jobs holds $left"; fail=1; }

# --- Probe B: a rebuild-and-restart stops the old workers within the grace; the claimed job runs again.
OLD="$(serve_pids)"
[ -n "$OLD" ] || { echo "FAIL: no App serve to restart"; exit 1; }
curl -fsS "http://127.0.0.1:8080/enqueue?seconds=300" || { echo "FAIL: enqueue"; fail=1; }
wait_count "probe job started, sleeping 300s" 1 15
echo "// probe edit $(date +%s)" >> "$APP/app/controllers/ProbeController.swift"
wait_count "rebuilt in " 1 "${CUMULUS_PROBE_BUILD_TIMEOUT:-1200}" || exit 1
T0=$(date +%s)
i=0; while kill -0 "$OLD" 2>/dev/null; do
  i=$((i + 1)); [ $i -gt 150 ] && { echo "FAIL: old server $OLD alive 30 s after the rebuild"; fail=1; break; }; sleep 0.2
done
T1=$(date +%s)
echo "B: old server $OLD gone $((T1 - T0)) s after 'rebuilt in'"
[ "$(count 'released to run again without using an attempt')" -ge 1 ] \
  && echo "B: PASS $(grep -- 'released to run again' "$LOG" | tail -1)" \
  || { echo "FAIL: the old server did not release the job (killed before the queue's grace ended?)"; fail=1; }
# Released => the new server claims it at once. Killed => only after the lease (up to 60 s), as attempt 2.
wait_count "probe job started, sleeping 300s" 2 20 && {
  T2=$(date +%s); line="$(grep -- 'probe job started, sleeping 300s' "$LOG" | tail -1)"
  echo "B: job ran again $((T2 - T0)) s after 'rebuilt in': $line"
  case "$line" in *"job.attempt: 1"*) echo "B: PASS attempt not used";; *) echo "FAIL: attempt was used"; fail=1;; esac
}
SEEN="$SEEN $(children | awk '{print $1}' | tr '\n' ' ')"
[ "$(serve_pids | wc -l | tr -d ' ')" = 1 ] || { echo "FAIL: expected exactly one App serve after the restart"; fail=1; }

echo "--- queue lines"; grep -- 'queue:\|job' "$LOG" | tail -20
[ $fail -eq 0 ] && echo "RESULT: PASS" || echo "RESULT: FAIL"
exit $fail
```

Notes for whoever runs it: the first run does a cold build of the scratch
app (about 4 minutes here, 70 s with a warm module cache). The script
leaves the scratch app behind so a second run can pass it as the second
argument. The cleanup sends `cumulus dev` SIGTERM while a 300-second job is
running, so the exit itself takes about 8 s; that is the behaviour under
test, not a hang.

### Probe 2 — the compose shape, in a container (run by the orchestrator)

`bin/check` does not catch Linux-only faults, and the stop timeout is
Docker's to enforce, so this one runs the real image. It follows
`bin/check-docker`'s recipe for a `--path` app (archive the index into a
directory, pass it as the `cumulus` build context). Stage the template
edits first (`git add`), because the archive is `git write-tree`. The job
logs at `notice` so its lines show in production.

It was run on 2026-12-09 against master's template: the build took 262 s,
the stop took 3.3 s with exit code 137, and the job had not run again 30 s
after `start` (the table in Understanding). With `stop_grace_period: 10s`
added by an override file, by hand, the stop took 8.2 s with exit code 0.

**Expected after the fix:** `compose config` prints
`stop_grace_period: 10s`; services are `app mongo`;
`docker compose stop app` takes about 8–9 s; exit code 0 (137 means Docker
killed it); the log holds `released to run again without using an
attempt`; after `start` the job runs again as `job.attempt: 1`.
**Decision rule:** if the stop takes more than 9 s, or the exit code is
137 with the line present, raise the template's `stop_grace_period` to
`15s` and say so in the PR; the unit test compares against the queue's
grace, so it needs no change.

```bash
#!/usr/bin/env bash
# Container probe for #304: `docker compose stop app` with a job running.
# Usage: probe-304-compose.sh <cumulus checkout>. Needs docker, curl, git, python3; port 8080 free.
set -euo pipefail
CUMULUS="$(cd "$1" && pwd -P)"
CLI="$(cd "$CUMULUS" && swift build --show-bin-path)/cumulus"
curl -s -o /dev/null http://localhost:8080/ 2>/dev/null && { echo "FAIL: port 8080 in use"; exit 1; }
SCRATCH="$(mktemp -d "${TMPDIR:-/tmp}/cumulus-304-compose.XXXXXX")"
IMAGE="cumulus-probe-304"; PROJECT="cumulus-probe-304-$$"
COMPOSE=(docker compose -p "$PROJECT" -f "$SCRATCH/hello/compose.yaml" -f "$SCRATCH/override.yaml")
cleanup() { set +e; "${COMPOSE[@]}" down -v >/dev/null 2>&1; docker rmi "$IMAGE" >/dev/null 2>&1; rm -rf "$SCRATCH"; }
trap cleanup EXIT

mkdir "$SCRATCH/checkout-copy"
(cd "$CUMULUS" && git archive --format=tar "$(git write-tree)") | tar -x -C "$SCRATCH/checkout-copy"
"$CLI" new "$SCRATCH/hello" --path "$SCRATCH/checkout-copy" >/dev/null
APP="$SCRATCH/hello"
mkdir -p "$APP/app/jobs"
cat > "$APP/app/jobs/ProbeJob.swift" <<'EOF'
import CumulusQueue

struct ProbeJob: Job {
    var seconds: Int

    func perform(_ job: JobContext) async throws {
        job.logger.notice("probe job started, sleeping \(seconds)s")
        try await Task.sleep(for: .seconds(seconds))
        job.logger.notice("probe job finished")
    }
}
EOF
cat > "$APP/app/controllers/ProbeController.swift" <<'EOF'
import CumulusCore
import CumulusQueue
import Vapor

struct ProbeController: Controller {
    func enqueue(_ request: Request) async throws -> Response {
        let seconds = (try? request.query.get(Int.self, at: "seconds")) ?? 0
        try await request.queue.enqueue(ProbeJob(seconds: seconds))
        return Response(status: .ok, body: .init(string: "enqueued\n"))
    }
}
EOF
python3 - "$APP" <<'EOF'
import sys
app = sys.argv[1]
def edit(path, old, new):
    text = open(path).read()
    assert old in text, (path, old)
    open(path, "w").write(text.replace(old, new, 1))
edit(app + "/app/config/routes.swift", '        Get("up", HealthController.show)',
     '        Get("up", HealthController.show)\n        Get("enqueue", ProbeController.enqueue)')
edit(app + "/app/config/configure.swift", "import CumulusMail", "import CumulusMail\nimport CumulusQueue")
edit(app + "/app/config/configure.swift", "    app.cumulus.seeds = seeds",
     "    app.cumulus.seeds = seeds\n    app.cumulus.queue.jobs = [ProbeJob.self]")
EOF
printf 'services:\n  app:\n    image: %s\n' "$IMAGE" > "$SCRATCH/override.yaml"

SECONDS=0
docker build --build-context "cumulus=$SCRATCH/checkout-copy" --build-arg CUMULUS_PATH=../checkout-copy -t "$IMAGE" "$APP" > "$SCRATCH/build.log" 2>&1 \
  || { tail -30 "$SCRATCH/build.log"; echo "FAIL: docker build"; exit 1; }
echo "docker build took ${SECONDS}s"
"${COMPOSE[@]}" config | grep -n "stop_grace_period" || echo "compose config: no stop_grace_period (the engine's default applies)"
"${COMPOSE[@]}" up -d --wait --no-build --wait-timeout 180 2>&1 | tail -3
echo "services: $("${COMPOSE[@]}" ps --services | tr '\n' ' ')"

curl -fsS "http://localhost:8080/enqueue?seconds=0"
sleep 3
curl -fsS "http://localhost:8080/enqueue?seconds=300"
i=0; until "${COMPOSE[@]}" logs app 2>&1 | grep -q "sleeping 300s"; do i=$((i+1)); [ $i -gt 30 ] && { echo "FAIL: job never started"; "${COMPOSE[@]}" logs app | tail -20; exit 1; }; sleep 0.5; done
CID="$("${COMPOSE[@]}" ps -q app)"
T0=$(python3 -c 'import time; print(time.time())')
"${COMPOSE[@]}" stop app 2>&1 | tail -1
python3 -c "import time,sys; print('docker compose stop app took %.1f s' % (time.time() - float(sys.argv[1])))" "$T0"
echo "exit code: $(docker inspect -f '{{.State.ExitCode}}' "$CID") (0 = stopped by itself, 137 = killed at the stop timeout)"
"${COMPOSE[@]}" logs app 2>&1 | grep -a "job\|queue" | tail -8
"${COMPOSE[@]}" start app >/dev/null 2>&1
i=0; until [ "$("${COMPOSE[@]}" logs app 2>&1 | grep -c 'sleeping 300s')" -ge 2 ]; do i=$((i+1)); [ $i -gt 60 ] && { echo "FAIL: the job did not run again within 30 s"; break; }; sleep 0.5; done
"${COMPOSE[@]}" logs app 2>&1 | grep -a "sleeping 300s" | tail -1
```

`docker compose stop` is itself bounded by the stop timeout, and
`up --wait` by `--wait-timeout`; the `docker build` is the only unbounded
step (a hung release build is #194 — interrupt it after 30 minutes).

## Non-Goals

- **No worker command, no worker compose service, no `App jobs`.** ADR 0040
  §7 rejected them. Do not add a third service "for later" or a commented
  one.
- **No change to `Sources/CumulusQueue` or `Sources/CumulusTesting`.**
  Parallel issues #318 and #305 are editing them. In particular: do not add
  a "job succeeded" log line (see the follow-up below), do not make the
  8 s grace configurable, and do not widen any access level. The tests only
  read `WorkerTimings`, which is already `package`.
- **No change to `DevLoop`.** No new phase, event or effect for "stopping";
  no "waiting for jobs…" message. The grace is `DevRunner`'s.
- **No separate grace for Tailwind**, no `--grace` flag on `cumulus dev`,
  no environment variable for it.
- **No change to `ChildProcess.stop`** (for example, printing when it
  escalates to SIGKILL). Useful, but not needed by a criterion.
- **No sample job in the generated app.** `cumulus g job` is #303. The
  README shows log lines, not a job to copy.
- **No `LOG_LEVEL` line in the generated `compose.yaml`** and no change to
  the template's logging bootstrap. The README sentence is enough.
- **No committed probe script under `bin/`**, and no change to
  `bin/check-docker` or `bin/demo-m0`.
- **No edit to prose-swift's compose file** (#314 checks it) and no Kamal
  (M5).
- **No edit to ADR 0040 or PRD §4.6.** "`cumulus dev` (server + Tailwind
  watch + worker)" stays true: the worker is inside the server.
- **Do not work around #329** (a dropped Mongo connection mid-claim can
  hang shutdown). The 10 s SIGKILL in `cumulus dev` and Docker's stop
  timeout already bound it from outside.

Suggested follow-up issue, not part of this one: the queue logs nothing
when a job succeeds, so a healthy job is invisible in production unless
`perform` logs at `notice`. One `info` line per finished job (name, id,
attempt, duration) in `JobRunner.run` would give Rails' "Performed … in
12ms". It belongs to CumulusQueue and needs the owner's word.

## Risks

- **Docker's default stop timeout was 3 s, not 10 s, on the machine
  probed.** The generated file is fixed by this issue. Three things are
  not, and the owner should know: (a) ADR 0040 §7's sentence "under
  Docker's default 10-second stop timeout" states a premise that did not
  hold; ADRs are not edited here, so the PR body should say so and the
  owner decides whether an `extends` record is wanted. (b) prose-swift's
  own compose file needs the same `stop_grace_period` line; #314 checks
  that file, so the PR should leave a comment on #314. (c) Apps generated
  before this change have no line; the README's Jobs section is the only
  notice they get, and only if regenerated. Whether other Docker installs
  default to 10 s was not tested; the explicit line is right either way.
- **The margin is 2 s.** `App serve` took 8.1–8.3 s to exit (macOS and the
  Linux container) with one job. A loaded machine, a slow release write, or three jobs released at
  once could take longer; past 10 s the server is killed and the jobs wait
  out their leases, which is safe (at-least-once) but slower and uses an
  attempt. The container probe's decision rule covers Linux. A job that
  ignores cancellation always ends in a kill; that is documented on `Job`.
- **Dev restarts get slower when a job is running**: up to 8 s per rebuild,
  because the workers wait the full grace before cancelling. That is ADR
  0040's behaviour, now visible. The README says so. If it proves
  annoying in the port, the fix is a queue decision (a shorter grace in
  development), not a CLI one.
- **`Package.swift` conflicts.** #318 and #305 may edit the same file. The
  change is one word on one line; rebase and re-apply by hand.
- **The README agreement case reads `Sources/CumulusQueue/*.swift`.** If a
  parallel issue rewords one of the three quoted log lines, that case
  fails after a rebase. That is its purpose; update the README's sample.
- **The restart-order test uses real processes and a one-second trap.** It
  follows the existing `ChildProcessTests` idioms (`trap`, a 0.1 s sleep
  loop) and waits on file contents, not on sleeps, before each signal.
  On Linux, do not add a second `installSignalHandlers` call; the test
  drives `loop(_:)` through the inbox, like its neighbours.
- **The generated README test for the failed-prepare section** measures
  line widths in `## Deploy` and scans the text outside its own section
  for `--force`. Step 6 lists the constraints.
- **#329.** If the probe's Mongo connection drops mid-claim, the old
  server may not exit by itself. Probe 1 then shows the server killed at
  10 s and no release line; rerun it before concluding the fix is wrong.

## Complexity Assessment

low — one constant, two template edits and four tests; the only subtle
part is the process-driven restart-order test. Both probes are written and
were run against master (failing as described) and against the fix (the
dev probe with a patched copy of the CLI: `RESULT: PASS`, old server gone
8 s after `rebuilt in`, job running again 9 s after it as attempt 1; the
container with the compose line added by hand).

## Amendment (build stage, 2026-12-09): 15 s, not 10 s

The container probe against the 10 s template stopped in 8.7 s (exit 0,
job released): inside the plan's 9 s decision rule, but a 1.3 s margin on
an idle machine. A loaded host or a slow MongoDB at shutdown (#329) would
cross it and be SIGKILLed with its jobs still claimed. Both
`stop_grace_period` and `DevRunner.gracePeriod` are therefore 15 s, and
the README's `-t` / `--stop-timeout` examples follow. A clean stop is
unchanged (the server exits once the 8 s grace ends); only a hung stop
waits longer. Both probes were re-run against the 15 s tree.

## Amendment 2 (after review on PR #333): fixes for the review findings

1. **One 15 s, pinned everywhere.** `DevRunner(app:).gracePeriod` is the
   source of truth in tests. A test (in `NewCommandTests`) derives
   `N = DevRunner(app: …).gracePeriod.components.seconds` and expects:
   compose's app `stop_grace_period` equals `"\(N)s"`; the README Jobs
   section contains `stop_grace_period: \(N)s`, `up to \(N) seconds` and
   `-t \(N)`; the Deploy section contains `--stop-timeout \(N)`;
   `docs/cli/dev-output.md` contains `up to \(N) seconds`. Replace the
   literal `"stop_grace_period: 15s"` / `"--stop-timeout 15"` expectations
   with these derived ones. The existing ">= grace + 2 s" checks stay.
2. **Linux run of the process-driven test** — orchestrator runs
   `swift test --filter DevRunnerTests` in `swift:6.2-noble`; no code.
3. **Follow-ups filed** — orchestrator files two issues (ADR 0040 §7 and
   `QueueWorker.swift`'s `shutdownGrace` doc say "under Docker's default
   10-second stop timeout", false on Docker Desktop 29.8.2 where it is 3 s;
   an `info` line when a job succeeds) and adds m3 checklist boxes. No
   change to `Sources/CumulusQueue` or the ADR here.
4. **Agent memory** — the orchestrator commits the `.claude/agent-memory`
   updates in their own commit.

Nits:
- `compose.yaml` comment and `DevRunner.gracePeriod` doc: "a clean stop
  takes about 9 seconds" → say it is with a job running (a stop with no
  job running is near-instant).
- README Jobs: "both wait 15 seconds before killing" → "both wait up to 15
  seconds before killing"; rewrap that paragraph to the file's width.
- README Jobs: "Every line the queue writes about a job … ends with the
  job's name and id" overstates one case: the line for a record that
  cannot be decoded carries only `job.id`. Say so.
- Tailwind's watcher also gets the 15 s grace (`DevRunner` uses one
  `gracePeriod` for both children): accepted, no change.
