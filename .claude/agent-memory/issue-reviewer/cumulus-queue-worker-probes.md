---
name: cumulus-queue-worker-probes
description: Probes for the CumulusQueue worker loop (PR #320, issue #293) — TCP-forwarder recipe for a really unreachable MongoDB, the shutdown-race stress probe, and the gaps left unpinned
metadata:
  type: project
---

PR #320 (#293, worker loop inside `App serve`) reviewed 2026-12-09: no
Blocking, six non-blocking. Suite stable 15/15 under full CPU load.

**Diff base.** Local `master` was behind `origin/master`; diff against
`origin/master...HEAD` or #292's files appear as part of the change.

**Why:** the suite's "unreachable" case closes the app's own pool
(`db.close()`), which fails in microseconds and never reconnects, so it
says nothing about a refused or hung server.

**How to apply:** on #294, #305 and later worker PRs, reuse these, written as
`Tests/CumulusQueueTests/ZZScratchProbe.swift` per
[[cumulus-queue-store-probes]]:

- **Really unreachable Mongo.** A 40-line Python TCP forwarder in the
  scratchpad (`python3 -I`, listen on a spare port, forward to 27017, watch
  a flag file: `refuse` closes everything and exits, `blackhole` keeps
  sockets open and drops data). Connect the app to the forwarder's port and
  a direct inspector to 27017. Refused: one `.error` per `pollInterval`,
  shutdown in exactly the grace. Blackhole: claims hang 30 s (MongoKitten's
  query timeout, not cancellable), no log for 30 s, `asyncShutdown()` took
  30 s. Recovery after Mongo returns was not probed.
- **Shutdown race.** 40 sleeping jobs whose durations straddle the grace,
  concurrency 8, 25 parameterised iterations; afterwards count raw documents
  in `running`, `ready` with `attempts != 0`, and negative `attempts`. All
  zero on #320. `left + done > 40` is expected (a job finished and was
  released: at-least-once).
- `t0` in QueueTestSupport is 2027-01-15, in the future: a probe document
  with `availableAt: t0` is never claimed by a wall-clock worker. Use a past
  instant. Test helpers such as `record` are `private`; keep your own
  counter.

Unpinned on #320: the worker's `claimedAt` wiring (every test holds the
clock still), the worker's undecodable-claim branch, public `enqueue`
ignoring `queue.clock` (until 2027-01-15), a claim cancelled at grace
expiry after the server committed it.

Related: [[cumulus-queue-store-probes]], [[cumulus-database-boot-probes]].
