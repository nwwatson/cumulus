# Job claiming under concurrent workers and crashes (#305, M3)

Does ADR 0040's claim (one `findAndModify` and a 60-second lease) run every
job exactly once across two real `App serve` processes, and does its
recurring claim (a conditional update) enqueue one job per tick? What
happens to jobs when a worker is killed with `kill -9`, when MongoDB
restarts, when MongoDB accepts connections and never answers, and when the
workers are cut off from the network? The question is epic #20's one named
risk. The answer below comes from one real run of [`probe`](probe). Its
output, unedited, is [`transcript.txt`](transcript.txt). Where this file and
the transcript disagree, the transcript is right.

The recorded run's exact command line, from the repository root:

```
docs/demos/m3/queue-claiming/probe > docs/demos/m3/queue-claiming/transcript.txt 2>&1
```

It needs Docker with `docker compose`, `git`, `tar` and `python3`, and about
twenty minutes once the image is built (a cold build adds about three and a
half). It never builds inside the checkout: the repository is `git
archive`d from the index into a scratch directory, `app/` is copied beside
it, and the compile happens inside `docker build`. `PROBE_REUSE_IMAGE=1`
keeps and reuses the image; `PROBE_ONLY="P4 P7"` runs a subset (P0 always
runs) and is for developing the script, never for the transcript.

The in-process half of the issue is in `Tests/CumulusQueueTests`:
`QueueSoakTests.soakEveryJobRunsExactlyOnce` (2,000 jobs, eight workers at
concurrency 4), `QueueSoakTests.claimUsesTheSparseIndexAmongFailedJobs`
(the claim's `explain` with 100,000 failed jobs, with the index dropped as
the negative control), and
`QueueSchedulerTests.twoSchedulersTenTicksEnqueueTenJobsPerSchedule`.
`bin/check` runs the first two as its fourth step.
[`linux-tests.txt`](linux-tests.txt) is those two suites run on Linux: the
working tree copied onto a `swift:6.2-noble` container's own filesystem, a
`mongo:8` beside it on a private network, `swift build --build-tests`, then
`CUMULUS_QUEUE_SOAK=1 swift test --skip-build --filter QueueSoakTests` and
`swift test --skip-build --filter QueueSchedulerTests`, each under a
shell-level watchdog (a hung MongoKitten call is not broken by
`.timeLimit`).

## The worker app

[`app/`](app) is a package beside the probe that depends on the checkout by
path, the shape `cumulus new --path` generates, so it sees only Cumulus's
public API. It has no views or assets. It registers:

- `SoakJob { n, sleepMilliseconds }`: sleeps if asked, then inserts a
  `ProbeRow { jobKey: n, host }` into `probe_rows`, which has a unique index
  on `jobKey` (created by `db prepare`). A duplicate key is recorded in
  `probe_duplicates` with the job id and attempt, and the job returns
  normally, so a second run of a job is counted in MongoDB across processes
  rather than retried.
- `SlowJob { n, seconds }`: inserts a `started` row into `probe_runs`,
  sleeps (cancellably), then inserts a `finished` row.
- `TickJob`, scheduled `.everyMinute`: inserts one `probe_ticks` row.
- `App enqueue soak <count> [--sleep-ms N] [--from K]` and `App enqueue
  slow <seconds> [--from K]`, which run no worker.

`host` is the container's hostname, which is its short container id, so the
probe can `docker kill` the host a row names. The image is a debug build
(this is not a throughput probe) with the shipped timings: 60 s lease, 20 s
heartbeat, 1 s poll, 8 s grace, concurrency 4 (`QUEUE_CONCURRENCY`).

## Versions and isolation

| | |
|---|---|
| cumulus | HEAD `b24e503`, index `3a85583` (the image builds from the index; this branch's `Sources/` changes are comments only and were written after the run) |
| Docker | 29.8.2 (Docker Desktop, macOS arm64) |
| compose | 5.6.0 |
| MongoDB | `mongo:8`, `db.version()` 8.3.17 |
| Swift image | `swift:6.2-noble`, `swift@sha256:27e5cc21c07d96c69772d5ac5051c96fbb5c0ea4732ffcc598f173d8a29e4670` |

- **Build time.** The recorded run's `docker build` was a layer-cache hit
  (1 s). The first build of the same `app/` on the same day was cold:
  203 s, with four `Corrupted JSON` lines from the model macro (harmless,
  ADR 0017).
- **Isolation.** Compose project `cumulus-305-probe-<pid>`, image
  `cumulus-305-probe`, database `cumulus_305_probe` on the project's own
  `mongo:8`, which publishes no port. The EXIT trap runs `docker compose
  down -v` and `docker rmi`; nothing is removed by pattern.
- **MongoDB is stopped, started, paused and unpaused** with `docker
  stop|start|pause|unpause` on the project's mongo container: the same
  clean SIGTERM as `docker compose stop mongo`, without compose deciding
  what else to stop or start with it.
- **Every `docker stop` of a worker passes `-t`.** This daemon's own
  default is 3 s, not the 10 s ADR 0040 §7 sizes the 8-second grace
  against (P5c). The scenarios use `-t 10`.

## Scenarios

All 38 assertions passed (`PASS: 38  FAIL: 0`); three lines are marked
`MEASURED` because they record a number rather than assert one.

### P0 — start

`db prepare` created `probe_rows.jobKey_1` (unique) and
`cumulus_jobs.availableAt_1` (sparse). Both workers logged `queue: running
jobs in this process, concurrency 4, polling every 1.0 seconds` and `queue:
running 1 recurring schedule in this process`. worker-b saw the schedule
first and recorded its past tick, 00:36:00, without running it: that is
`L0`.

### P1 — 2,000 jobs across two processes

**Operator:** stop both workers, `App enqueue soak 2000` (0.57 s), start
both.

**Result:** drained 2.5 s after the workers' start. `probe_rows` 2,000,
`probe_duplicates` 0, no `SoakJob` left in any state, and the split was
1,035 / 965 between the two hosts. Neither worker logged an `ERROR` or
`WARNING` line.

### P2 — the claim's `explain` with 100,000 failed jobs

**Operator:** insert 100,000 failed documents (`state: "failed"`, no
`availableAt`, named `ParkedJob` so later `SoakJob` counts stay exact) and
ten ready documents due an hour ahead, so the workers leave them alone;
then `explain` the claim's exact `findAndModify` at now + 2 h with
`executionStats`.

```
winning plan:        UPDATE <- LIMIT <- FETCH <- IXSCAN(availableAt_1)
totalKeysExamined:   1
totalDocsExamined:   1
executionTimeMillis: 0
COLLSCAN: no
```

Then `App enqueue soak 200 --from 2000`: 200 rows, 0 duplicates, drained
in 0.5 s beside the 100,000 failed jobs. The failed documents stay for the
rest of the run. The in-process test adds the negative control: with the
index dropped, the same walker sees `COLLSCAN` and at least 100,000
documents examined.

### P3 — ten ticks, two schedulers

Both workers run the every-minute schedule. Between `L0` (00:36:00) and
`L1` (00:46:00) there are ten ticks; `probe_ticks` holds ten rows, one per
minute, five run on each host. P1's stop of both workers spanned no minute
boundary.

### P4 — `kill -9` mid-job

**Operator:** `App enqueue slow 30`; when it started on worker-b, `docker
kill -s KILL` that container.

**Result:** exit 137. The job started again on worker-a 59.1 s after the
kill, as attempt 2 (the kill came within a second of the claim, before the
first heartbeat, so the lease ran its full 60 s from the claim). It finished 30 s
later. 75 s after that, and again 10 s after worker-b came back, there were
exactly two `started` rows and one `finished` row, and no `SlowJob` left.

### P5 — shutdown on a healthy stack (the control for P7)

- **P5c, the daemon's default stop timeout.** A container whose PID 1
  ignores SIGTERM (`--entrypoint sleep`): a bare `docker stop` took 3.2 s
  and exited 137. A bare `docker compose stop` behaves the same (3.2 s,
  measured by hand). This is below the 8-second grace; see Findings.
- **P5a, an idle worker, `-t 10`:** 0.3 s, exit 0.
- **P5b, a worker running a 60 s job, `-t 10`:** 8.2 s, exit 0. The worker
  logged `still running at shutdown: cancelled, and released to run again
  without using an attempt`; the job document right after was `ready`,
  `attempts 0`; worker-a started it 8.7 s after the stop began, as
  attempt 1.

### P6 — MongoDB restarts with work in flight

**Operator:** `App enqueue soak 600 --sleep-ms 200 --from 3000`; 3 s later
(480 left) `docker stop` the mongo container; 20 s outage; `docker start`;
once healthy (2.3 s), `App enqueue soak 100 --from 4000`.

**Result:**

- **No lost job:** every key 3000–3599 and 4000–4099 has its row (700;
  missing keys: none). The 100 jobs enqueued after the return ran.
- **Nothing ran twice:** 0 duplicates, so no job had inserted its row and
  then failed to record its outcome when MongoDB went (the case the
  at-least-once guarantee would run again, bounded at 8 in the probe).
- **Neither worker was silent:** each logged its first `job claim failed:
  No hosts could be connected with…` within a second of the stop (both at
  00:50:31.06) and one per second after (20 and 21 in 20 s). The longest gap between log lines
  was 8.6 s on worker-a and 1.0 s on worker-b.
- **Both recovered without a restart:** both stayed running; they performed
  258 jobs each after MongoDB came back. The queue drained 61.2 s after the
  stop, 37.8 s after MongoDB was healthy.
- **Log volume:** 246 lines per worker over the 20 s outage (an `ERROR` per
  failed claim and per failed job outcome, with the driver's `WARNING`s and
  its multi-line `Solution(s):` text), about 12 lines per second per process.

### P7 — a MongoDB that accepts connections and never answers

**Operator:** with the queue empty, `docker pause` the mongo container;
3 s later, stop the two workers one after the other.

- **P7a, `docker stop -t 10 worker-a`:** 10.3 s, exit 137. SIGKILL arrived
  before the driver gave up.
- **P7b, `docker stop -t 120 worker-b`, issued about 13 s after the
  pause:** 17.8 s, exit 0, so `stop()` returned about 31 s after the pause.
  worker-b logged nothing from the pause until the end, then `Failed to do
  handshake: The query timed out` and `job claim failed: The query timed
  out` at the same instant. `stop()` is bounded by the driver's 30-second
  timeout on the claim in flight, not by the 8-second grace; it did not
  hang past the timeout.
- After `docker unpause`, both workers restarted and 10 new jobs ran.
- **P7c, a running job:** `App enqueue slow 60`; when it started on
  worker-a, pause MongoDB and `docker stop -t 10` worker-a: 10.2 s, exit
  137, and no log line reached `docker logs` after the pause. Yet once
  MongoDB was unpaused the job was started by worker-b 1.0 s later **as
  attempt 1**, not 2. Only the release takes an attempt back, so the
  release worker-a sent at the end of its grace period (8 s after SIGTERM,
  2 s before SIGKILL) reached the paused server and was applied when it
  resumed, after the process that sent it was dead. The predicted
  cost (an attempt used, the job back only after its lease) did not occur
  here; it would if the release had not been sent before the kill, or if
  the server had not come back.

### P8 — workers cut off from the network, MongoDB up

**Operator:** `docker network disconnect` both workers; `App enqueue soak
100 --from 6000` through a third container; wait 45 s; `docker network
connect` both.

**Result:** both workers stayed running. Each logged **nothing for about
30 s** after the cut (the cut followed P7c's last line at about 00:53:28;
the first lines are at 00:53:59.9 and 00:54:00.3), then `job claim failed: The query timed out` (the
claim in flight at the cut), a handshake timeout, and then one failure per
second (16 and 11 `job claim failed` lines by the end of the 45 s). After
the reconnect the 100 jobs drained in 1.9 s, split 76 / 24, with 0
duplicates. The scheduler caught up its missed 00:54 tick at 00:54:15.

## Findings

1. **The daemon's default stop timeout (3 s) is below the 8-second
   grace.** With a bare `docker stop` or `docker compose stop` on this
   host, a worker with a running job is SIGKILLed after 3 s: no release,
   the job waits out its lease and uses an attempt (seen in a development
   run of this probe: 3.2 s, exit 137, job left `running` with `attempts
   1`). Already tracked: #304 pins `stop_grace_period: 15s` in the
   generated app's `compose.yaml`, and #335 corrects ADR 0040 §7's and
   `WorkerTimings`' 10 s assumption (#339, filed from this run, was closed
   as its duplicate).
2. **A worker cut off from MongoDB is silent for the driver's 30 s timeout**
   (P8), and a worker whose MongoDB stops answering cannot stop for up to
   30 to about 40 s (P7b: 31 s; a claim cancelled at grace expiry took up
   to 41 s in #305's review), longer than the grace, the probe's `-t 10`
   and the generated compose's 15 s. Both are #329's
   subject (bounding the wait on a MongoKitten call); recorded there, no
   new issue.
3. **#329's forever hang did not reproduce.** Every hung call in P6, P7
   and P8 ended at the driver's 30 s timeout.
4. **No double claim and no lost job** anywhere: P1, P2, P4, P6, P7 and P8
   all ran every job and counted 0 duplicates; P3 ran one job per tick.

## What this does not show

- **Replica sets and write concern.** The probe runs a standalone mongod.
- **A killed mongod.** MongoDB is stopped cleanly; a standalone mongod
  acknowledges a write before its journal is flushed, so `kill -9` on it
  can lose an enqueued job. Out of scope for #305.
- **Throughput.** Drain times are reported, not asserted, and the image is
  a debug build.
- **Linux Docker.** This is Docker Desktop on macOS. The 3 s stop default
  and the socket-buffer behaviour in P7c may differ elsewhere.
