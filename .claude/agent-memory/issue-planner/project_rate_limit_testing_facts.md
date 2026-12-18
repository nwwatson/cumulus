---
name: rate-limit-testing-facts
description: Facts probed planning #567 (ADR 0090, app.cumulus.rateLimits) that any later rate-limited port or CumulusTesting helper reuses - TTL removes past-instant windows mid-test, rethrows vs try under warnings-as-errors, where CumulusTesting tests live, the public-type count pin, reset-all needs a scratch database
metadata:
  type: project
---

Found 2026-12-17 planning #567 (cumulus 533f71f). Re-check before citing.

- **A fixed test instant must be in the future.** `cumulus_rate_limits` has a TTL index
  (`expiresAt_1`, `expireAfterSeconds: 0`; present in `cumulus_test`, and in any app test database
  that ran `db prepare`). Probed on MongoDB 8.3.17: a document with a past `expiresAt` was removed
  after 54 s; a future one stayed. A window written at a past instant can vanish mid-test, so
  request `limit + 1` passes. ADR 0090's sample instant `1_800_000_000` is 2027-01-15 and goes
  stale then; `t0` in `QueueTestSupport.swift` is the same number (no TTL there).
  **Why:** the ADR sample looks safe today. **How to apply:** in any plan that fixes a limiter's
  clock (#463, #464), use a far-future minute boundary such as `4_102_444_800` (2100-01-01).
- **`rethrows` + `try`.** A call to an `async rethrows` helper whose closure cannot throw must be
  written without `try`; with it, "no calls to throwing functions occur within 'try' expression"
  is an error under warnings-as-errors (6.4.4 and 6.2.4). Say so in the plan's test rules.
- **There is no `CumulusTestingTests` target.** CumulusTesting helpers are tested in the target of
  the subsystem they serve (`queue.reset()` in CumulusQueueTests). An ADR saying "new CumulusTesting
  tests" means one of those.
- **A new public CumulusTesting type moves a count pin:**
  `PublicTypeNameTests.scannerFindsCumulusTestingsSurface` lists the names exactly (title says the
  count); the two probes after it check the new name against Foundation and Vapor.
- **A helper that empties a whole framework collection needs a scratch database per case**
  (`cumulus_test_<area>_<12 hex>`, the `QueueTestSupport.swift:36-66` pattern, private copy per
  test target). All test targets run in one process in parallel, so a whole-collection delete on
  `cumulus_test` breaks other suites' counts.
- **Trap tests** for CumulusTesting preconditions are Swift Testing exit tests with a `#if DEBUG`
  stderr gate (`QueueRegistryTests.swift:168-180`). `queue.reset()`'s not-connected arm has none.
- Issue and ADR line citations for `RateLimit.swift` were off by five (`:136` for `:131`);
  the "private mongo on a session port" a coordinator names may not be running: check before
  planning a gate on it.

Related: [[port-rest-api-facts]], [[cumulus-fixture-and-test-facts]], [[cumulus-queue-facts]].
