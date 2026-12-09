# Issue #275: Gap: the generated app service has no healthcheck, so docker compose up -d --wait can pass a prepare that fails late

## Understanding

The generated `compose.yaml` gives `mongo` a healthcheck and `app` none.
With no healthcheck, `docker compose up -d --wait` accepts `app` as soon as
its container is running. The entrypoint runs `./App db prepare` before
`./App serve`, so a prepare that takes more than about a second and then
exits 1 passes `--wait` while the site is down. The fix is a healthcheck on
`app` that asks `GET /up`, plus the README and doc changes that follow from
it, plus a recorded run against the real image.

This is a `kind:gap` issue found by a probe (#214, then #257), not by a
port, so it names no Prose source file. That is accepted, as it was for
#257: the sources of truth are the template files and the probes below.
For the record, Prose's side was read: `prose-rails/Dockerfile` installs
`curl`, `config/routes.rb:153` maps `up` to `rails/health#show`,
`bin/docker-entrypoint` runs `db:prepare` only for `rails server`, and
`config/deploy.yml` leaves the Kamal proxy block commented out. Nothing
there decides this issue.

### The chosen direction: a bash script in the image, no new tool, no new API

A new generated file, `bin/docker-healthcheck`, opens a TCP connection to
the server with bash's `/dev/tcp`, sends `GET /up`, and exits 0 only when
the status line is `HTTP/1.1 200`. The compose file's `app` service runs it
as its healthcheck. The runtime image already has bash (the entrypoint is a
bash script), so nothing is installed.

Why not the other two directions:

- **apt-installed `curl`.** Measured in `ubuntu:noble` after
  `ca-certificates tzdata`: 15 new packages (libcurl, krb5, ldap, libssh,
  rtmp, nghttp2 and others), 6447 kB. That is a network client and its
  library stack in an image that today carries one static binary. It buys
  nothing the bash script does not do.
- **An `./App` subcommand that probes `/up`.** A framework-registered
  command is app-developer-facing API and would need `/design-api` and an
  ADR first. It would also boot the whole app every five seconds:
  `configure` connects to MongoDB before any command runs.

### What was probed while planning (2026-12-08)

Docker 29.8.2, compose v5.6.0, macOS arm64.

**The script, against a real Vapor app.** `prose-preview-app-1` is a
running container built from this template's Dockerfile shape
(`ubuntu:noble` runtime, uid 1000, PID 1 is `./App serve … --port 8080`).
Read-only `docker exec` runs:

- The image has bash 5.2.21, `grep`, `head`, `timeout`, `ps`. It has no
  `curl`, `wget` or `nc`.
- This script, piped to `bash -s 8080`, exits 0. With port 8081 (nothing
  listening) it prints `connect: Connection refused` and exits 1.

  ```bash
  set -e
  exec 3<>"/dev/tcp/127.0.0.1/${1:-8080}"
  printf 'GET /up HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n' >&3
  IFS= read -r status <&3
  case "$status" in "HTTP/1.1 200 "*) exit 0 ;; esac
  exit 1
  ```

- The status line read is `HTTP/1.1 200 OK` followed by a carriage return,
  so the match must be a prefix match, as above. Vapor answers an
  `HTTP/1.0` request with an `HTTP/1.1` status line too.
- The same script on macOS bash 3.2.57 against an `nc -l` listener: a 200
  response exits 0, a 503 response exits 1, a closed port exits 1. So a
  test can run the script on the host.

**`--wait` with a healthcheck.** busybox services, healthcheck
`test -f /tmp/ok`, `interval: 2s`:

| Scenario | `up -d --wait` | Container afterwards |
|---|---|---|
| A. runs 6 s, exits 1; `start_period: 60s` | exit 1 after 6 s, `container … exited (1)` | exited, 1 |
| C. becomes healthy at 6 s | exit 0 after 11 s, `Healthy` | running, healthy |
| D. never healthy; `start_period: 4s`, `retries: 2` | exit 1 after 6 s, `container … is unhealthy` | **running**, unhealthy |
| E. runs 14 s then exits 1; `start_period: 4s`, `retries: 2` | exit 1 after 7 s, `container … is unhealthy` | running at that moment |
| B. as A plus `restart: unless-stopped` (3 runs) | exit 1 after 6–7 s, `container … is unhealthy` | restarting, `RestartCount` 1 |

What this says:

- It is the **exit** that `--wait` catches in A. While a healthcheck
  exists and the container is not yet healthy, compose keeps waiting, and
  an exited container ends the wait with exit 1 at any moment, inside the
  start period or after it.
- Once the start period and the retries are used up, `--wait` exits 1 with
  `is unhealthy` even though the container is still running (D, E). So a
  late failure is non-zero in both regimes, which is the first acceptance
  criterion. The cost is the other side: a legitimate prepare that runs
  longer than `start_period` plus `retries × interval` makes `--wait` exit
  1 while the deploy is in fact still going and will succeed.
- A restart policy does not make a failed prepare pass in these runs, but
  it changes the message to `is unhealthy`, hides the exit, and reruns
  prepare in a loop (B). The template has no `restart:` today and this plan
  adds none.
- An override file can change single healthcheck keys
  (`start_period`, `interval`, `retries`) or set `disable: true`;
  `docker compose config` shows the merge. The probe below uses both.

### The healthcheck values

```yaml
healthcheck:
  test: ["CMD", "./bin/docker-healthcheck"]
  interval: 5s
  timeout: 15s
  retries: 3
  start_period: 10m
```

- `start_period: 10m` is the budget for `db prepare`. The first probe that
  succeeds ends the start period, so a fast deploy is not slowed by it. A
  container that exits is caught at once whatever the value. The value
  only costs time when the server neither exits nor answers: `--wait` then
  takes about ten minutes to say `unhealthy`, and `--wait-timeout` bounds
  that. The README says how to raise it for a longer index build.
- `timeout: 15s` follows ADR 0019's "Known limit": with MongoDB unroutable
  the ping fails after NIO's 10-second connect bound, and the ADR tells
  hosts to set the probe timeout above it.
- `interval: 5s` and `retries: 3` match the scale of the `mongo` service's
  values. `--wait` returns up to one interval after the server starts.
- `/up` answers 503 when MongoDB does not answer the ping, so a running app
  with the database down is `unhealthy`. Compose only labels it; nothing
  restarts.

## Milestone

M2 (Admin CRUD), the "index migrations in anger" item of PRD §5, tracked
on epic #19. The chain is #214 (the risk probe that deployed prose-swift's
M2 image over an M1 database) → #257 (the failure is silent) → #275 (the
one command that could gate the deploy is not reliable). The Prose need is
the deploy of the prose-swift port: its entrypoint runs `db prepare` on
every start, and M2 adds unique indexes (`users.email_1`,
`sessions.token_1`) whose builds can be refused late on real data.

## ADR Coverage

No new API surface.

- `bin/docker-healthcheck` is a generated, app-owned deploy file, like
  `bin/docker-entrypoint`, `Dockerfile` and `compose.yaml`. None of those
  has an ADR and none is framework API.
- ADR 0019 already decides what the probe targets: its Consequences say
  "The generated Dockerfile/compose health probe (#119) targets `/up`", and
  its "Known limit" section gives the timeout rule used above. This issue
  implements that consequence; it does not change `HealthController` or
  `Database.ping()`.
- No Swift package dependency and no apt package is added.
- `/design-api` is not needed for this direction. It would be needed for an
  `./App` probe subcommand, which is why that direction is rejected.

## Files to Touch

- `Sources/cumulus/AppTemplate/bin/docker-healthcheck` — new. The bash
  script from "What was probed", with a header comment: what it is, the
  Rails analogue (Kamal's proxy health check on `/up`; Rails' image ships
  `curl`, this one does not), why bash `/dev/tcp`, that the default port is
  the Dockerfile `CMD`'s `--port`, and that 503 counts as unhealthy.
- `Sources/cumulus/AppTemplate/Dockerfile` — one `COPY --from=build
  --chmod=755 /build/bin/docker-healthcheck ./bin/docker-healthcheck` line
  with a one-line comment, directly after the entrypoint `COPY`. No
  `HEALTHCHECK` instruction and no change to the `apt-get` line.
- `Sources/cumulus/AppTemplate/compose.yaml` — the `healthcheck:` block on
  `app`, inserted after the `depends_on:` block (after
  `condition: service_healthy`, before `mongo:`), and two or three comment
  lines in the file header naming `docker compose up -d --wait`. Nothing
  else moves. PR #266 inserts comment lines between `MONGO_URL:` and
  `depends_on:`; three unchanged lines separate that from this insertion,
  so the two merge cleanly as long as neither touches those three lines.
- `Sources/cumulus/AppTemplate/README.md` — "Deploy": add the detached
  deploy command `docker compose up -d --wait` and a short paragraph on
  the healthcheck (what it asks, `start_period`, what `is unhealthy`
  means, `--wait-timeout`, how to raise the budget in
  `compose.override.yaml`). "When `db prepare` fails at start": replace
  the caveat paragraph, and change "redeploy with `docker compose up -d`"
  to the `--wait` form. Details in step 5.
- `docs/cli/db-prepare-output.md` — "Container start": rewrite the
  `--wait` bullet and the closing "Probed while planning #257" paragraph
  to say what holds now and point at the new probe.
- `Tests/CumulusCLITests/NewCommandTests.swift` — add
  `bin/docker-healthcheck` to `generatedTree`; executable-bit check; new
  and changed pins listed under Test Strategy.
- `bin/check-docker` — start compose with `up -d --no-build --wait`, assert
  the `app` container reports `healthy`, and update the header comment.
  This is the standing real-image proof of the success case.
- `docs/demos/m2/compose-wait-healthcheck/probe` — new, executable. The
  real-image probe (step 8).
- `docs/demos/m2/compose-wait-healthcheck/transcript.txt` — new. The
  probe's unedited output from one run.
- `docs/demos/m2/compose-wait-healthcheck/README.md` — new. Reads the
  transcript, in the format of `docs/demos/m2/index-migrations/README.md`.
- `.claude/skills/cumulus-conventions/SKILL.md` — the "App layout" line
  `bin/{setup,check,docker-entrypoint}` gains `docker-healthcheck`, and
  one clause says the `app` service has a healthcheck on `/up`.
- `docs/issues/m2/README.md` — tick the #275 line (line 132), and add a
  box for any follow-up issue filed (see Non-Goals).

`Sources/cumulus/AppGenerator.swift` does not change: it already sets
`0o755` on every template file under `bin/`. `.dockerignore` does not
change: `bin/` is in the build context.

## Order of Operations

0. `git fetch origin && git rebase origin/master`. If PR #266 has merged,
   re-read `compose.yaml` and `NewCommandTests.swift` before editing; the
   insertion point above is still right.
1. Add `Sources/cumulus/AppTemplate/bin/docker-healthcheck`. Keep it
   portable to bash 3.2 (the host test runs it on macOS). The port is the
   first argument, defaulting to `8080`; no environment variable. Use
   `127.0.0.1`, not `localhost`: the server binds IPv4 `0.0.0.0`.
   Verify: `bash -n` on the file.
2. Add the script to `generatedTree` and write the script tests (Test
   Strategy, "Script behaviour"). Verify:
   `swift test --filter NewCommandTests`.
3. Add the `COPY` line to the Dockerfile and its pins. Verify as step 2.
4. Add the `healthcheck:` block and the header comment to `compose.yaml`,
   and its pins. Verify as step 2, then generate an app into a scratch
   directory and run `docker compose -f <scratch>/compose.yaml config
   >/dev/null` (exit 0 proves the YAML parses; it needs no image).
5. Rewrite the README text. Rules the tests enforce or that the facts
   require:
   - "Deploy" keeps the attached `docker compose up` as the first command.
     After the paragraph that describes the entrypoint, add the detached
     form as a command block, `docker compose up -d --wait`, and say: it
     waits until `GET /up` answers 200; it exits 1 with `exited (1)` when
     the entrypoint's prepare fails, and with `is unhealthy` when `/up`
     has not answered 200 within `start_period` (10 minutes) plus three
     failed probes, or answers 503 because MongoDB is down. State that
     `unhealthy` does not stop the container: a prepare that is still
     building an index carries on, and the remedy is a larger
     `start_period` in `compose.override.yaml` (the file the section
     already introduces). Mention `--wait-timeout` as the bound.
   - In the failure section, keep the sentence that plain
     `docker compose up -d` exits 0 either way. Replace the paragraph
     "`docker compose up -d --wait` exits 1 … not instead of it" with: the
     `app` service has a `healthcheck` (`bin/docker-healthcheck`), so
     `--wait` exits 1 with `container ... exited (1)` when prepare fails,
     however long prepare ran first. Keep `ps -a`, `curl … /up` and
     `logs app` as the way to see why.
   - Change "Then fix the cause and redeploy with `docker compose up -d`"
     to `docker compose up -d --wait`.
   - Do not write `--force-recreate`, `--prune`, or `--force` outside the
     failure section; do not write `-f compose.yaml` or `docker build`
     inside it. The failure section stays the last `###` in "Deploy".
   Verify as step 2.
6. Update `docs/cli/db-prepare-output.md` "Container start". Verify:
   `swift test --filter NewCommandTests` (the doc-pointer test reads it).
7. Update `bin/check-docker` and the SKILL.md line. Do not run
   `bin/check-docker` yet.
8. Write `docs/demos/m2/compose-wait-healthcheck/probe` (design below),
   run it once with `probe > transcript.txt 2>&1`, and write the README
   from the transcript. Before running: `docker ps` and `df -h /`; the
   machine has about 11 GiB free and other sessions' containers hold host
   ports 8080, 8090, 27017 and 5432.
9. Run `bin/check-docker` once with `CUMULUS_DOCKER_PORT` set to a free
   port (8080 is taken by convention on this machine; check first). It is
   a second image build: run it only after the probe's cleanup has
   finished, and record its last lines in the PR body.
10. Linux proof. The new script tests run bash and POSIX sockets, so run
    `swift test --filter CumulusCLITests` in a `swift:6.2-noble` container
    on its native filesystem (pipe `git archive "$(git write-tree)"` into
    the container; do not bind-mount the worktree). Stage the changes
    first. Run it alone, not beside a `docker build`.
11. `bin/check`, then
    `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`. State
    both results in the PR body.
12. Tick #275 in `docs/issues/m2/README.md`; add boxes for follow-ups
    filed. Commit with a body that names M2.

### The probe (step 8)

Modelled on `docs/demos/m2/index-migrations/probe` and `bin/check-docker`:
bash 3.2 portable, a `step` helper that prints `$ command`, the output and
`[exit status N]`, every knob printed in a header, cleanup in an EXIT trap,
nothing removed by pattern.

- **Names.** Compose project `cumulus-275-probe-<pid>`, image
  `cumulus-275-hello`, app port `PROBE_PORT` (default 8275), mongo
  unpublished. Knobs: `PROBE_PORT`, `PROBE_TIMEOUT` (default 180),
  `PROBE_DOCS` (default 1000000), `PROBE_REUSE_IMAGE=1`.
- **Sources.** `git archive "$(git write-tree)"` of this repository into a
  `mktemp -d` directory, `cumulus new <scratch>/hello --path <scratch>/<copy>`
  with the freshly built CLI, then
  `docker build --build-context cumulus=<copy> --build-arg CUMULUS_PATH=../<copy>`,
  exactly as `bin/check-docker` does. Compose runs with an override that
  names `image:` and `ports: !override`, and `up --no-build`.
- **One image only.** The stock `Note` declares `Index(\.title)`, which is
  not unique, so no data can make its build fail. The probe edits the
  scratch copy's `app/models/Note.swift` to `Index(\.title, unique: true)`
  and prints the `diff -u` at the top of the transcript, as #214's probe
  did for its declaration edits. Everything else is the generated app.
- **Seeding.** `docker compose exec -T mongo mongosh --quiet
  hello_production --eval …`, inserting `PROBE_DOCS` documents with
  distinct titles in batches of 10000 into `notes`. Prepare does not
  decode documents, so `{ title }` is enough.
- **Scenarios**, in this order. Predicted output is from the busybox runs
  above and from reading the code, **not from the real image**; the
  transcript is what counts.
  - **S1, empty database (positive control).** `up -d --no-build --wait`.
    Predicted: `Healthy`, exit 0. Then one `curl -fsS …/up` with no retry
    loop prints `ok`; `ps` shows `healthy`; the log shows
    `create     notes.title_1 … unique` and `Server started`. Then
    `down -v` (a fresh volume for what follows).
  - **Seed.** `up -d --wait mongo`, insert `PROBE_DOCS` documents.
  - **S2, slow success.** `up -d --no-build --wait`, timed with `SECONDS`.
    Predicted: exit 0, and the single `curl` that follows prints `ok`,
    which shows `--wait` did not return before the server answered. Record
    the container's `StartedAt` and the first healthy probe time from
    `docker inspect`. Also print `docker compose logs app | tail` here so
    the README can say whether the probes add log lines in production
    (predicted: none; Vapor's production level is `notice`).
  - **Make it fail.** Stop and remove `app` (`compose rm -sf app`), drop
    `notes.title_1` with mongosh, insert one document whose title repeats
    an existing one.
  - **S3-control, the bug as it was.** The same deploy with a second
    override holding `healthcheck: { disable: true }`. Predicted: `--wait`
    exits **0**; then poll `ps -a` until `app` is `exited`, and print its
    exit code (1), the seconds from `StartedAt` to `FinishedAt`, and the
    log's `error` line (E11000). If `--wait` exits non-zero here the
    failure was not late enough: the probe fails with "raise PROBE_DOCS".
    This control is what proves the next scenario is the late case.
  - **S3, the late failure with the healthcheck.** `compose rm -sf app`,
    then `up -d --no-build --wait` with the generated healthcheck.
    Predicted: exit **1**, `container …-app-1 exited (1)`, after about the
    time S3-control measured. `ps -a` shows `exited (1)`; `/up` has no
    answer.
  - **S4, the budget exceeded (the documented limit).** Delete the
    duplicate, `compose rm -sf app`, and deploy with an override of
    `start_period: 0s`, `interval: 1s`, `retries: 1`. Predicted: `--wait`
    exits 1 with `is unhealthy` while `ps` shows `app` running; then poll
    `/up` until `ok` and print the seconds. This shows `unhealthy` is not
    `failed`. If the build is faster than the shortened budget, the probe
    fails with the same "raise PROBE_DOCS" message.
- **Cleanup.** `docker compose -p <project> down -v`, `docker rmi
  cumulus-275-hello`, remove the scratch directory. The probe never runs
  `docker builder prune` or `docker system prune`: other sessions share
  the daemon. The README notes `docker system df` before and after the
  recorded run so the user can decide about the build cache.
- **README.** Sections as in the #214 record: what was asked, how to
  re-run and what it needs, versions (Docker, compose, the cumulus commit),
  one subsection per scenario with the quoted lines and "As predicted" or
  the difference, then "What this changes" (the README and doc text) and
  "Limits" (S4; the restart-policy runs, cited as busybox runs from this
  plan, not from the real image). The sentence "Where this file and the
  transcript disagree, the transcript is right" stays.
- If a scenario contradicts its prediction in a way that breaks an
  acceptance criterion, stop and report; do not adjust the healthcheck
  values to make the transcript pass without saying so in the PR.

## Test Strategy

All in `Tests/CumulusCLITests/NewCommandTests.swift`, Swift Testing, no
Docker daemon. Tests read the generated copy (app `hello`), never the
template file.

**Tree and mode (existing tests, extended).**
- `generatedTree` gains `"bin/docker-healthcheck"`; `generatesTheTree`
  then enforces it both ways, and
  `generatedFilesNeverPassPruneOrForce`'s `scanned == generatedTree.count`
  covers the new file.
- The executable-file expectations beside `bin/docker-entrypoint` gain
  `bin/docker-healthcheck`.

**Script behaviour (new test, "the healthcheck is healthy only for a 200
from /up").** Runs the generated script with `Self.run` against a listener
the test opens on `127.0.0.1` port 0 (read the port back with
`getsockname`), passing the port as the script's argument.
- 200 response → exit 0, and the request the listener read starts with
  `GET /up HTTP/1.1\r\n`.
- 503 response → exit 1.
- No listener (bind, read the port, close) → exit 1.
- The listener is a few lines of POSIX sockets in a private helper: accept
  one connection on a background thread, read to `\r\n\r\n`, write the
  canned response, close. On Linux `SOCK_STREAM` is an enum
  (`Int32(SOCK_STREAM.rawValue)`); guard with `#if canImport(Glibc)`. No
  new test dependency: do not import NIO through MongoKitten.
- Mutants each case kills: dropping the status match (503 passes),
  changing the path (request pin), dropping `set -e` or the connect check
  (closed port).

**File-content pins (new test, "compose waits for the app through
/up").**
- In the text between `  app:` and `  mongo:`: `healthcheck:`,
  `test: ["CMD", "./bin/docker-healthcheck"]`, `interval: 5s`,
  `timeout: 15s`, `retries: 3`, `start_period: 10m`.
- `healthcheck:` occurs exactly twice in the file (app and mongo).
- The file contains no `restart:` and no `start_interval`.
- The script's default port, the Dockerfile `CMD`'s `--port` value and
  the container side of the compose `ports` entry are the same string
  (`8080`).

**Dockerfile pins (extend `dockerfileRunsAsNonRootWithAnEntrypoint`).**
- The runtime stage contains
  `COPY --from=build --chmod=755 /build/bin/docker-healthcheck ./bin/docker-healthcheck`
  (the existing `lastCopy < user` ordering then covers it).
- No line of the Dockerfile starts with `HEALTHCHECK`.
- The runtime stage's `apt-get` line still installs exactly
  `ca-certificates tzdata` (no `curl`, no `wget`).

**README pins (change `readmeSaysWhatAFailedPrepareLooksLike`).**
- Kept as they are: every existing pin in the list, including
  `healthcheck` and `docker compose up -d --wait` in the section, and
  `detached > waiting` (the section still names plain `up -d` as the form
  that hides the failure).
- Added, in the section: `exited (1)`, `bin/docker-healthcheck`.
- Added, absent from the whole README: `has no \`healthcheck\``,
  `not instead of it`, `passes \`--wait\``. These are the caveat's words;
  their absence is the second acceptance criterion.
- Added, outside the section: `docker compose up -d --wait`,
  `start_period`, `is unhealthy`, `--wait-timeout`.
- This changes an existing test on purpose. It is not a regression: the
  pins that go were written for the caveat this issue removes.

**Doc pin (extend `readmeDocPointerNamesASectionThatExists`).**
`docs/cli/db-prepare-output.md` no longer contains
`the generated compose file has none`.

**Real image.** `bin/check-docker` (success through `--wait`, `healthy`)
and the probe transcript (late failure exits 1; slow success exits 0 only
once `/up` answers). Neither is part of `bin/check`.

**Gates.** `bin/check`;
`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`;
`swift test --filter CumulusCLITests` in `swift:6.2-noble`.

No golden files change. No Mongo-backed test is added.

## Non-Goals

- No `./App` health subcommand and no framework code at all. Nothing under
  `Sources/Cumulus*` changes.
- No `curl` or `wget` in the image.
- No `HEALTHCHECK` instruction in the Dockerfile. The budget belongs in
  the compose file, where an operator can override it, and a baked-in
  check would also run for every one-off `docker compose run`.
- No `restart:` policy on `app` (scenario B: it hides the exit and loops
  prepare). If someone wants one later it is its own issue.
- No `start_interval`. It would shorten the wait by a few seconds and
  needs Docker Engine 25; not needed by the criteria.
- No timeout or retry logic inside the script; Docker's `timeout` and
  `retries` do that.
- No environment variable for the port or path.
- No change to `HealthController`, `/up`'s contract, or ADR 0019.
- No change to `bin/docker-entrypoint` or to `db prepare`.
- No edit to `docs/demos/m2/index-migrations/` (the #214 record). Its
  README says a healthcheck is needed and cites #257; it is a record of
  that run and stays as written.
- No change to prose-swift. The port is never regenerated, so it does not
  get the healthcheck from this PR. File a follow-up issue ("Port: add the
  app healthcheck to prose-swift's compose file and image") and add its
  box under #275 in the M2 ledger.
- No edits to `.env.example`, and no edits to `compose.yaml` beyond the
  header comment and the one block (PR #266 is open on both files).
- Do not fix anything else the probe turns up. Record it in the probe
  README and file it.

## Risks

- **The real image may not behave like busybox.** The late-failure
  prediction rests on compose's handling of an exited container, which was
  shown with busybox only. The probe's S3-control and S3 pair is the test;
  if S3 passes `--wait`, the issue cannot be closed by this design.
- **"Late" depends on data size.** A unique build over one million small
  documents is assumed to take more than the second or so that `--wait`
  needs without a healthcheck. S3-control checks that assumption on every
  run; `PROBE_DOCS` is the knob.
- **`start_period` is a guess.** Ten minutes covers the builds this
  project has seen, not every collection. The README must say plainly
  that exceeding it yields `is unhealthy` on a deploy that then succeeds
  (S4 records it).
- **Disk.** About 11 GiB free. The probe build, `bin/check-docker` and the
  container test run each take gigabytes of build output. Run them one at
  a time, check `df -h /` and `docker system df` between them, and do not
  prune shared caches.
- **Shared daemon.** Other sessions' containers are running
  (`prose-preview-*`, `cumulus-204-mongo`, a Postgres). Use own project
  names and ports; never `down` or `rm` by pattern.
- **Merge with PR #266.** Both touch `compose.yaml` and
  `NewCommandTests.swift`. The compose insertions are three lines apart.
  In the test file, add new tests next to `composeRunsTheAppBesideMongo`
  rather than inside it, so the hunks do not overlap.
- **The `--prune`/`--force` scan.** It reads the new script, the compose
  comment and the README text outside the failure section. None of the
  planned text names either flag; `--wait-timeout` is fine.
- **Linux file mode.** The script test runs the generated file, whose mode
  the generator sets. If the test copies or rewrites the script first, set
  `posixPermissions` again after every write: an atomic rewrite resets the
  mode to `0644` on Linux and keeps it on macOS (found in the #272
  review). Step 10 is what catches this.
- **Probe noise in one-off containers.** `docker compose run --rm app
  ./App routes` also runs the healthcheck, which fails quietly into the
  container's health log. That is harmless; mention it only if the probe
  shows otherwise.

## Complexity Assessment

medium — the change itself is one small script, one YAML block and prose,
all on established patterns, but it carries a socket-backed test that must
pass on two platforms and a real-image probe with a recorded transcript.

## Amendment 1 (PR #280 review)

Appended 2026-12-08 after `docs/reviews/pr-280.md`. It plans fixes for
Non-blocking 1 and 2 and the first Nit, and nothing else. The plan above is
unchanged. Line numbers below are from branch `issue-275-app-healthcheck`
with master (including PR #266) merged in; re-check them before editing.

### What is wrong

Two texts say `--wait` reports `exited (1)` for a failed prepare "however
long" prepare ran. That holds only while the healthcheck's budget lasts
(`start_period` 10 minutes plus three failed probes). Past it `--wait` has
already exited 1 with `is unhealthy`, the container is still up, and the
log has no `conflict` or `error` line yet. The exit status is non-zero in
both cases, so the acceptance criterion holds; only the message and the
moment are misdescribed.

A third text lists "answers 503 because MongoDB is down" as a cause of
`is unhealthy` without saying when. Docker does not count failed probes
until one probe has passed or `start_period` has ended. So a 503 from the
first probe on is reported only after the full ten minutes. This rests on
Docker's documented rule and on busybox scenario D above; the real-image
probe has no 503 scenario.

### Files to touch

- `Sources/cumulus/AppTemplate/README.md` — two paragraphs.
- `Sources/cumulus/AppTemplate/compose.yaml` — the header comment at lines
  8–10 only.
- `Tests/CumulusCLITests/NewCommandTests.swift` — pins in
  `readmeSaysWhatAFailedPrepareLooksLike` and
  `composeWaitsForTheAppThroughUp`.

No other file changes. In `compose.yaml`, lines 21–26 (PR #266's
`SECRET_KEY_BASE` comment) and everything from `services:` down stay
byte-identical.

### Wording

Wrap every changed README paragraph at 78 columns. The wording below is
the content to land; rewrap freely, but keep each pinned phrase (listed
under "Pins") on one line.

1. **README "Deploy", the healthcheck paragraph (now lines 163–172).**
   Replace from "It exits 1 with `exited (1)`" up to and including "or
   answers 503 because MongoDB is down." with:

   > It exits 1 with `exited (1)` when the entrypoint's prepare fails
   > within `start_period` (10 minutes, the budget for prepare). It exits 1
   > with `is unhealthy` when `/up` has not answered 200 by the end of
   > `start_period` plus three failed probes. That covers a prepare that is
   > still running, a prepare that fails later, and a server that answers
   > 503 from the start because MongoDB is down: failed probes do not count
   > before `start_period` ends, so none of these is reported sooner.

   The sentences before it ("The `app` service has a `healthcheck` …
   returns once `/up` answers 200.") and after it ("`unhealthy` does not
   stop the container …" to the end) stay as they are. This rewrite also
   removes the 119-column line (now line 168), which is the Nit.

2. **README "When `db prepare` fails at start", the `--wait` paragraph
   (now lines 232–235).** Replace the whole paragraph with:

   > `docker compose up -d --wait` exits 1 when prepare fails: the `app`
   > service has a `healthcheck` (`bin/docker-healthcheck`), so `--wait`
   > does not accept the container until `/up` answers. Within the
   > healthcheck's `start_period` it says `container ... exited (1)`, and
   > the commands above show why. Past `start_period` it has already said
   > `container ... is unhealthy` while prepare was still running (see
   > "Deploy" above). At that moment `ps -a` shows `app` up and unhealthy
   > and the log has no `conflict` or `error` line yet; run the commands
   > above again once the container has exited.

   Do not add `--force`, `--prune`, `docker build`, `-f compose.yaml` or
   `TLS` to this section; the existing test refuses them there.

3. **`compose.yaml` header comment (now lines 8–10).** Replace the three
   lines with:

   ```
   # The app healthcheck asks GET /up, so `up -d --wait` exits 0 once /up
   # answers and exits 1 when the entrypoint's `db prepare` fails. Both hold
   # within the healthcheck's start_period; past it `--wait` exits 1 with
   # `is unhealthy` whatever happens next. See the README's "Deploy".
   ```

   The comment must not contain the string `healthcheck:` (with the
   colon): the test counts that string and expects exactly two.

### Pins

In `readmeSaysWhatAFailedPrepareLooksLike`:

- Add `"is unhealthy"` and `"start_period"` to the list of pins the
  **section** must contain. Both are already required outside the section;
  that stays.
- Add `"however long"` to the `gone` list (absent from the whole README).
- Add to the pins **outside** the section: `"503 from the start"` and
  `"do not count"`. These are the qualifier for finding 2.
- Add one line-length check over the "Deploy" section (from `\n## Deploy\n`
  to `\n## JavaScript\n`): the paragraphs this amendment touches must
  fit, but six older lines there are longer than 78 and are not this
  amendment's to fix (two command lines, 178 and 192, and prose lines 147,
  213, 217 and 244, as numbered on the branch today; none of them holds a
  phrase named below). So do not assert a blanket limit. Assert instead that no line containing `start_period`,
  `is unhealthy` or `MongoDB is down` is longer than 78 characters. That
  pins the Nit without rewrapping text outside the findings.

In `composeWaitsForTheAppThroughUp`:

- Take the header as the text before `\nservices:\n`. Assert it contains
  `is unhealthy` and `start_period`, and that the whole file does not
  contain `however long`.
- Assert the #266 line is still present and commented:
  the file contains `# SECRET_KEY_BASE: ${SECRET_KEY_BASE:?`. Skip this
  one if a pin for that line already exists elsewhere in the file (grep
  `SECRET_KEY_BASE` in `NewCommandTests.swift` first).
- The existing pins (`healthcheck:` counted twice, no `restart:`, no
  `start_interval`, the timing values, the port) are unchanged and must
  still pass.

What each new pin catches: reverting either README paragraph or the
compose comment brings back `however long`; dropping the qualifier from
the failure section loses `is unhealthy` or `start_period` there; dropping
the 503 sentence loses `503 from the start`; a paragraph left unwrapped
fails the length check.

### Order

1. Edit the two README paragraphs and the compose comment.
2. Check the wrap by hand: `awk 'length > 78 { print FILENAME": "FNR": "length }'
   Sources/cumulus/AppTemplate/README.md` must list only lines that were
   already there before this amendment.
3. Add the pins. Run `swift test --filter NewCommandTests`.
4. Generate an app into a scratch directory and run
   `docker compose -f <scratch>/compose.yaml config >/dev/null` (exit 0;
   needs no image), then
   `git diff master -- Sources/cumulus/AppTemplate/compose.yaml` and
   confirm the only changed lines since the last commit are in the header
   comment.
5. Gates: `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`. State
   both results in the PR body, and say there that the review's
   Non-blocking 1 and 2 and the line-length Nit are fixed by this commit.

No image build, no probe re-run and no `bin/check-docker` run: only a
comment and README prose change, and neither file is in the runtime image
(`compose.yaml` is in `.dockerignore`; the runtime stage copies `App`,
the two `bin/` scripts and `public/`). No Linux container run either: no
test added here runs a process or touches file modes.

### Not in this amendment

- `docs/cli/db-prepare-output.md:189–195` also says "however long prepare
  ran first", followed at once by the `start_period` limit. The review
  reads it as correct. Leave it.
- Non-blocking 3 (the unfiled prose-swift follow-up) and the other two
  Nits (`read -t` in the script, the PR body's pre-merge results). They
  were not approved for this change.
- The demo README and transcript under
  `docs/demos/m2/compose-wait-healthcheck/`.
- Any healthcheck value, and any line of `compose.yaml` below the header.
