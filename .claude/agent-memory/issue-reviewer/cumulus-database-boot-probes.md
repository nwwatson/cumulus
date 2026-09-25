---
name: cumulus-database-boot-probes
description: How PR #137 (issue #103, app.cumulus.database.connect / req.db / CumulusTesting) was verified — refused-port suite run, malformed-URL scratch probe, MongoKitten eager-connect facts, and the blind spots left open for #104/#106/#119
metadata:
  type: project
---

PR #137 (issue #103, 2026-09-25) was clean. It added `Application.Cumulus`
(CumulusCore), `Database` struct + `DatabaseError` + `DatabaseURL` +
`DatabaseConfiguration` + `Request.db` (CumulusData), the `CumulusTesting`
library target holding `TestDatabase`, and `__DATABASE_NAME__` /
`.env.example` in the generator.

**Why:** things future ODM-boot PRs (#104 query terminals, #106
`app.cumulus.models` / `cumulus db prepare`, #119 deploy) will lean on:

- **MongoKitten facts (7.16.x, read in `.build/checkouts`):**
  `MongoDatabase.connect(to: ConnectionSettings, logger:)` (the `async`
  overload — `try await` selects it) uses `MongoCluster(connectingTo:)`,
  which makes exactly one `_getConnection()` attempt before
  `scheduleDiscovery()`; the 3-attempt `makeConnectionRecursively` only
  serves `next(for:)` after boot. So a wrapper needs no timeout race; the
  worst case is NIO's 10 s connect timeout. On the failure path no
  discovery task has been scheduled, so nothing leaks except the driver's
  own ELG. `disconnect()` cancels discovery and sets `.closed`, which a
  test can read synchronously via `(mongo.pool as? MongoCluster)?.connectionState`.
- **Refused-port run is the "boots without a database" proof:**
  `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/cumulus_test swift test
  --filter "CumulusDataTests|CumulusFixturesTests|CumulusCoreTests"` — expect
  every gated case *skipped*, the fixture logging "booting without a
  database", and a sub-second run. If it takes ~10 s per gated test,
  someone pointed the default at an unroutable host instead of a refusing
  one.
- **Malformed-URL scratch probe** (a `ZZScratchProbe` suite in
  `Tests/CumulusDataTests` feeding ~20 strings to `DatabaseURL.settings`):
  no traps; only bare `mongodb://` / `mongodb+srv://` trap in the driver and
  the pre-check catches those. Driver oddities to *not* file against Cumulus:
  `mongodb://:27017/x` parses as host `27017`, `[::1]` becomes `[`,
  `localhost:abc` silently becomes 27017, a trailing `,` host is dropped.
- **Vapor facts:** `VaporTesting.withApp` calls `app.asyncShutdown()` on
  both paths, so a `setWithAsyncShutdown` hook is genuinely exercised by a
  `withApp` test; `Application.storage.setWithAsyncShutdown` is a
  `mutating async` method that compiles in-place on the computed property.
- **Known, accepted gaps:** `req.db` before `connect()` is a
  `preconditionFailure` and is unpinned (no death tests); the no-arg
  `connect()` (cwd-derived `<app>_test` default) is exercised only by the
  generated app's nested `swift test` under `CUMULUS_GENERATOR_BUILD=1`;
  `Application.Cumulus.connect(to:)`'s check-connect-check guard is not
  race-proof (comment overstates "never leave a second pool open") — fine
  while `configure` is sequential. `TestDatabase.isReachable()` opens and
  closes a full cluster (new ELG each time) per `.enabled` trait; pre-existing.
- **zsh trap for the reviewer:** `echo =====` fails in this shell (`=cmd`
  expansion); use `echo '-----'` as a separator in batched commands.

**How to apply:** on #104/#106, re-run the refused-port recipe (models and
terminals must still skip cleanly), and check any new `Database` member
against ADR 0001's "no driver abstraction" — the wrapper is one property
plus a description by design. On #119, the redacted-URL contract
(`DatabaseURL.redacted`: scheme + host:port list + `/db`, no query string)
is what the health endpoint and Dockerfile docs should quote.
Related: [[cumulus-review-workflow]], [[cumulus-generator-probes]],
[[cumulus-gate-and-golden-mode-probes]].
