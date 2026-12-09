# Compose `--wait` with an app healthcheck (#275, M2)

Does `docker compose up -d --wait` on a generated app exit non-zero when the
entrypoint's `db prepare` fails late, and exit 0 only once `GET /up` answers?
The answer below comes from one real run of [`probe`](probe) against the
real image. Its output, unedited, is [`transcript.txt`](transcript.txt).
Where this file and the transcript disagree, the transcript is right.

The transcript is the probe's standard output from one run, saved to the
file and not edited since. The recorded command line was
`PROBE_DOCS=10000000 probe > transcript.txt 2>&1`. Docker build logs are not
part of it.

Re-run it with `docs/demos/m2/compose-wait-healthcheck/probe`. It needs:

- Docker with compose v2.24 or later (the override uses `ports: !override`),
  `curl`, `python3`, and a Swift toolchain for the CLI.
- About thirteen minutes for a cold image build (the first run measured 759 s;
  the recorded run reused the build cache: 10 s), a few GiB of disk, and a
  free host port (`PROBE_PORT`, default 8275).
- Stage template edits first: the probe builds from `git archive` of the
  index, not the working tree.

Nothing is removed by pattern and no build cache is pruned. The probe's own
project, volume, image and scratch directory are removed by its exit trap.

## Versions

Docker 29.8.2, compose 5.6.0, Darwin arm64, `mongo:8`. The cumulus tree was
index `7718b0cf` on top of `729ce1b` (this branch, staged). The one edit to
the generated app is `Note`'s index made unique, printed as a diff at the top
of the transcript.

## What happened

### The healthcheck as compose sees it

`docker compose config` shows `./bin/docker-healthcheck`, `timeout: 15s`,
`interval: 5s`, `retries: 3`, `start_period: 10m0s`: the generated block.

### S1: empty database (positive control)

`up -d --no-build --wait` exits 0 (`app-1 Healthy`). One `curl -fsS /up`
with no retry prints `ok`. `ps` shows `Up 5 seconds (healthy)`. The log has
`create     notes.title_1 { title: 1 } unique` and `Server started`. As
predicted.

### S2: slow success (10,000,000 documents)

`up -d --no-build --wait` exits 0 after 16 s, and the single `curl` that
follows prints `ok`: `--wait` did not return before the server answered.
The health log has three entries: exit 1 at +5.1 s, exit 1 at +10.3 s, exit
0 at +15.4 s after `StartedAt`. The two failures are the build still running
inside the start period; they do not count against `retries`. The app log
holds only the three prepare and startup lines: the probes add none. As
predicted.

### S3-control: the bug as it was (healthcheck disabled)

Duplicate title inserted and `notes.title_1` dropped, so prepare must build
the unique index and be refused. With the healthcheck disabled,
`up -d --wait` exits **0** after 1 s. The container then exits 1 after
running 10.8 s; the log has the `E11000 duplicate key` error line and
`stopped at the error`. This is #275's complaint reproduced on the real
image, and it fixes "late" as roughly 11 seconds here. As predicted.

### S3: the late failure with the generated healthcheck

The same deploy with the generated healthcheck: `up -d --wait` exits **1**
after 12 s with `container ...-app-1 exited (1)`. `ps -a` shows `Exited (1)`
and `/up` has no answer (`curl` exit 7). As predicted.

### S4: the budget exceeded

With `start_period: 0s`, `interval: 1s`, `retries: 1` on the same (now
valid) data, `up -d --wait` exits **1** after 2 s with `container
...-app-1 is unhealthy`, while `ps` shows `Up 1 second (unhealthy)`. Ten
seconds later `/up` answers `ok` and `ps` shows `Up 11 seconds (healthy)`.
As predicted: `unhealthy` is not `failed`.

## What this changes

- The README's "Deploy" and "When `db prepare` fails at start" text, and
  `docs/cli/db-prepare-output.md` "Container start", now say that `--wait`
  is reliable for a prepare that fails late, and that `is unhealthy` can mean
  a prepare still building. The caveat ("the `app` service has no
  `healthcheck`") is gone.
- `bin/check-docker` starts compose with `up -d --no-build --wait` and
  asserts `healthy`.

## Limits

- **A first attempt with 1,000,000 documents did not reach S4.** The unique
  build over a million small documents took about one second on this
  machine, so `S4` saw `--wait` exit 0 and the probe stopped with its "raise
  PROBE_DOCS" message. S3-control and S3 had already passed that run (the
  app exited 1 after 1.0 s; `--wait` without a healthcheck exited 0 and with
  one exited 1). That run is not recorded. "Late" depends on data size and
  hardware; the knob exists for that.
- **A prepare longer than the budget makes `--wait` exit 1 on a deploy that
  then succeeds** (S4, with a shortened budget). With the shipped values the
  budget is `start_period` 10 minutes plus three failed probes at 5 s
  intervals; the README says how to raise it.
- **The restart-policy runs are busybox runs from the plan, not this image.**
  With `restart: unless-stopped`, a failing container loops prepare and
  `--wait` reports `is unhealthy` instead of `exited (1)`. The template has
  no `restart:` and this change adds none.
- The probe has no scenario for MongoDB unreachable (`/up` 503); that is
  covered by `bin/check-docker` (stop mongo, `/up` answers 503).
- Before-and-after `docker system df` were not captured around the recorded
  run; the daemon reported an empty cache when the run started and the
  recorded run reused the cache of the first (cold) run.
