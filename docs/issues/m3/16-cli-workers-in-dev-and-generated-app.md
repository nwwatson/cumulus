---
title: "CLI: workers under cumulus dev, and a worker service in the generated compose file"
labels: [complexity:medium, area:cli, kind:feature]
depends_on: [01-design-queue, 05-queue-worker-lifecycle, 06-queue-recurring-jobs]
---
## Milestone & why now
M3. PRD §4.6: `cumulus dev` is "server + Tailwind watch + worker"; PRD
§4.5: workers run "as a dedicated container". Today `DevRunner` starts
one child (`App serve`) and the generated `compose.yaml` has the app and
Mongo only. Without this the M3 demo has no process that sends the
newsletter.

## App-developer API
```
cumulus dev            # jobs run without a second terminal; job log lines are prefixed
docker compose up -d   # app + worker + mongo
```
```yaml
# compose.yaml (generated)
  worker:
    build: .
    command: ["./App", "<the ADR's worker command>", "--env", "production"]
    depends_on: { mongo: { condition: service_healthy } }
```

## Rails analogue / deliberate divergence
`bin/dev` with `SOLID_QUEUE_IN_PUMA`, `bin/jobs`, Kamal's `job` role.
Divergence: none intended.

## Acceptance Criteria
- [ ] Under `cumulus dev`, a job enqueued by a request is performed
      with no other process started by hand; test in `CumulusCLITests`'
      dev-loop suite or a scripted probe recorded in the PR.
- [ ] A rebuild-and-restart under `cumulus dev` leaves no worker from
      the previous generation running (the ADR's in-process or
      second-child shape; if a second child, it is stopped with the same
      grace period as the server); test `restartStopsOldWorker`.
- [ ] A job claimed when the dev server restarts is run again after the
      restart rather than lost.
- [ ] The generated `compose.yaml` has a worker service that runs
      `db prepare` zero times (only the app service prepares) and waits
      for Mongo's healthcheck.
- [ ] Exactly one process runs the recurring scheduler in the generated
      compose shape, and the README says what to do when scaling
      workers.
- [ ] `docker compose up -d --wait` in a fresh generated app brings up
      all three services healthy; the worker has a healthcheck or the
      README states why not; probed in a `swift:6.2-noble` container on
      its native filesystem and the transcript is in the PR.
- [ ] The generated README documents the worker, its command and how to
      read its logs.
- [ ] `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
      passes.

## Tests
Generator-builds-output; dev-loop unit tests on `DevLoop`'s state
machine; a container probe for the compose shape (Linux-only faults are
not caught by `bin/check`).

## Out of scope
- Kamal deploy config (M5). Autoscaling. A separate scheduler
  container.
- Adding the worker to prose-swift's own compose file (draft 26 does it
  for the demo).
