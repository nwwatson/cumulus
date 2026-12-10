---
name: cumulus-bounded-stop-probes
description: How PR #344 (#329 bounded QueueWorker/RecurringScheduler stop, #322, #335) was reviewed — env-URL blackhole probe of asyncShutdown, Vapor's 10 s server stop stacking after the queue's bound, and the recurring unfiled follow-up
metadata:
  type: project
---

PR #344 (#329 + #322 + #335, 2026-12-09): no Blocking, four Should Fix.
`stop()` gives up after grace + `shutdownMargin` (worker) or the margin
(scheduler) through `finished(_:within:)` in `StopLimit.swift`; the loop task
is left running, not cancelled.

**Why:** the acceptance criterion is about `stop()`, but the ADR sentence it
adds ("so the process can exit: 12 seconds at worst") is about the process,
and nothing in the PR measured the process.

**How to apply — on any later shutdown-timing PR:**

- **Blackhole probe without touching the helpers.** Run only the scratch
  suite with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27999/cumulus_test`
  so `withServingApps` itself connects through the forwarder (forwarder as in
  [[cumulus-queue-claiming-risk-probes]], dropping data while a flag file
  exists; the test creates and removes the flag with `FileManager`). Gate the
  suite with `.enabled(if: env["ZZ_PROBE"] != nil)`. About 20 s plus the
  build. Remove the flag before the body returns or the inspector's drop
  hangs.
- **Measured on #344 (grace 1 s, margin 1 s, Mongo silent):** claim in
  flight, `asyncShutdown()` 2.04 s with the "did not stop within" error;
  the same with one `/up` request in flight, 12.02 s and Vapor's `Could not
  stop HTTP server: Abort.500: Server stop took too long`. Vapor runs
  lifecycle handlers first, then storage shutdown, where the HTTP server
  waits `shutdownTimeout` (default 10 s) for requests in flight. The
  generated compose polls `/up` every 5 s, so during a silent-Mongo outage a
  ping is nearly always in flight: queue 10–12 s + server 10 s is over the
  15 s `stop_grace_period`. Any "N seconds at worst" claim about process exit
  must add that 10 s or say it is the queue's share.
- **Mutation by reasoning was enough** (in-place source mutants are denied):
  the stubborn-job test's `elapsed >= grace + margin` kills a margin-only or
  grace-only limit, the `eventually` kills an unbounded one, and the raw
  `ready`/`attempts 0`/no-`claim` rows pin release-before-give-up. The two
  close()-mid-flight tests loop "until first hit, at most 40 rounds"; all
  three hit on round one here (1.2–1.4 s each, three runs).
- **A give-up log line can contradict the state the PR's own test pins.**
  The worker's line says a held job "stays running … attempt counted"; for a
  job that ignores cancellation the test asserts `ready`, attempts 0. Read
  each new log line against each path that reaches it.
- Driver citations to re-check on a MongoKitten bump:
  `Connection.swift:345-359` (timeout child dies on cancellation before
  `promise.fail`), `Cluster.swift` `disconnect()` (pool emptied before the
  closes). Both verified at 7.16.3.
- Recurred: a "follow-up outside this PR's scope" (CLI stop-timeout pins
  assume grace + 2 s; compose comment says "above 8 seconds") with no issue
  and no ledger box; planner memory modified and uncommitted; `Closes #N`
  on an issue with a knowingly pending criterion.
- `git diff master...HEAD` was wrong again (local master stale): diff
  against the base sha the request names.

Related: [[cumulus-queue-worker-probes]], [[cumulus-jobs-under-dev-probes]],
[[cumulus-queue-claiming-risk-probes]].
