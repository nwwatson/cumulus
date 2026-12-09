---
name: cumulus-queue-store-probes
description: How to probe CumulusQueue PRs (ADR 0040) — scratch test recipe against real Mongo, the probes that found gaps on #319 (#292), and what is still unpinned for #293/#318
metadata:
  type: project
---

PR #319 (#292, queue store/enqueue/claim/retries) reviewed 2026-12-09: no
Blocking, three non-blocking findings.

**Recipe.** Drop `Tests/CumulusQueueTests/ZZScratchProbe.swift` with
`@testable import CumulusQueue`, reuse `withQueue(jobs:)`, `t0`, `newToken()`
and the test jobs from `QueueTestSupport.swift`, print `PROBE …` lines, run
`swift test --filter CumulusQueueTests 2>&1 | grep PROBE`, delete the file,
check `git status`. Incremental build plus run is under a minute. Skip
direction: `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/cumulus_test`.

**Why:** `JobStore`, `JobRunner` and `JobRecord` are `package`, so only a
file in the test target reaches them; every case gets its own scratch
database, so probes cannot disturb the real suites.

**How to apply:** on #293, #294, #318 and later queue PRs, re-run these
probes first — each one was green or a finding on #319:

- A document that does not decode as `JobRecord` (insert `{_id, availableAt}`
  through `db.mongo`): the claim commits, `.decode` throws, and the document
  is re-claimed once per 60 s lease forever, never failed. Unfixed as of
  #319; check whether #293's worker loop handles a throwing claim.
- Same stored name, different type, only one registered: `enqueue` must
  throw `unregistered`. Correct on #319 but no test pins the
  `ObjectIdentifier` comparison.
- `job.queue.enqueue` uses `application.cumulus.database.current`, not the
  runner's `db`. Matters once #318's `performEnqueued` exists.
- Green on #319: a job with no stored fields, an overridden `name`,
  `maxAttempts = 1`, a fractional-second `retryDelay`, `jobs` set twice.

The cumulus-conventions skill sentence on at-least-once delivery landed with
the ADR 0040 commit, not with #292 — an AC naming the skill can be met by a
PR that never touches it; grep the skill before calling it missing.

Related: [[cumulus-index-force-probes]], [[cumulus-database-boot-probes]],
[[cumulus-review-workflow]].
