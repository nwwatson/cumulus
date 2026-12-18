---
name: cumulus-rate-limit-test-seam-probes
description: PR #579 (#567, ADR 0090 app.cumulus.rateLimits reset/at) review — no Blocking; what was probed and the traps for consumers #463/#464
metadata:
  type: project
---

PR #579 (#567, ADR 0090: `app.cumulus.rateLimits.reset()`, `reset(named:)`,
`at(_:perform:)` in CumulusTesting) reviewed 2026-12-17: no Blocking.

**Why it matters later:** #463 (REST API) and #464 (MCP) consume it.

**How to apply:**
- ADR 0090's sample instant `1_800_000_000` is 2027-01-15; after that a
  window written at it is already expired and the TTL monitor deletes it
  mid-test (flaky 61st-request 401). In #463/#464 reviews, check the
  instant is far-future (`4_102_444_800`, as the fixture test uses).
- Cheap probes that worked: targeted `swift test --filter` on the five
  suites (30 tests, ~6 s after build); mongosh `listDatabases` for leftover
  `cumulus_test_ratelimits_*`; a standalone `swiftc -swift-version 6
  -typecheck` replica to show a non-Sendable `body` closure compiles from a
  `@MainActor` caller.
- Exit tests for "not .testing" build an app with no database, so the
  database guard masks a deleted environment guard in release builds
  (stderr text is checked only under `#if DEBUG`). Same shape as
  `queue.reset()`; non-blocking. See [[cumulus-exit-test-probes]].
- `reset(named:)` matches the key prefix `<name>:`, so a name containing a
  colon would over-match. Related: [[cumulus-queue-reset-probes]].
