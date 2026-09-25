---
name: cumulus-database-boot-facts
description: Probed facts for planning anything that connects to Mongo at boot or in tests — MongoKitten 7.16.3 eager-connect timings (refused 0.01 s, DNS 0.33 s, unroutable 10 s NIO bound, no retry, cancel ignored), pool→MongoCluster cast, connectionState after disconnect, URI-error shapes, Vapor storage/.env/cwd behaviour, the `.env.*` gitignore trap
metadata:
  type: project
---

Verified 2026-09-25 (macOS, Swift 6.4, MongoKitten 7.16.3, vapor 4.122.1)
with a scratch SwiftPM package depending on `.build/checkouts/MongoKitten`
by path (builds in ~30 s once the main package is built — cheaper than a
`swiftc -I` dance for anything that must *run*). Re-check versions in
`Package.resolved` before citing.

- **`MongoDatabase.connect(to:)` makes one attempt and fails fast**:
  refused port 0.01 s (`NIOConnectionError`, names `localhost/127.0.0.1:N`),
  DNS failure 0.33 s, unroutable host 10.02 s (`ChannelError Connect timeout
  (10 s)` — NIO `ClientBootstrap`'s default; MongoKitten never sets
  `connectTimeout` on the bootstrap, so `ConnectionSettings.connectTimeout`
  is inert). The eager `MongoCluster(connectingTo:)` path calls
  `_getConnection()` once; the 3-attempt `makeConnectionRecursively` only
  serves later pool requests. `Task.cancel()` does not shorten the connect.
  A structured `withThrowingTaskGroup` race cannot return early either (it
  awaits every child) — do not plan a timeout wrapper; the 10 s bound is
  the worst case.
- Missing database name → `MongoKittenError(.cannotConnect,
  .noTargetDatabaseSpecified)` after a `critical` log line (pre-check
  `ConnectionSettings(uri).targetDatabase` to avoid the log). Bad scheme →
  `MongoInvalidUriError`, whose description does **not** echo the URI.
  `mongodb://host:27017/?x=y` parses with `targetDatabase == nil`.
- `MongoDatabase.pool as? MongoCluster` succeeds (`MongoCluster` is a
  `final class`, re-exported by `MongoKitten`); `await cluster.disconnect()`
  then `cluster.connectionState` (sync) is `.closed` — the post-shutdown
  assertion. `MongoDatabase` is `public class … @unchecked Sendable`; its
  init is internal, so wrappers go through `connect(to:)`.
- Vapor: `Application.storage` is a computed get/set property;
  `Storage.setWithAsyncShutdown(_:to:onShutdown:)` is `mutating async` and
  runs the closure at `asyncShutdown`. `DirectoryConfiguration.detect()` is
  plain `getcwd` (no Package.swift walk). `Application.make` loads `.env`
  and `.env.<env>` from cwd (`Application.swift:176`). `Environment.get` is
  `ProcessInfo` env. `VaporTesting.withApp(configure:)` takes an
  `async throws` closure and uses `.testing`.
- `cumulus new`'s `.gitignore` has `.env.*`, which ignores a generated
  `.env.example` — any plan adding one must add `!.env.example`.
- #103's plan introduced a `Sources/CumulusTesting` library target (the
  `VaporTesting` precedent) as the home for the shared `TestDatabase`
  helper; test targets and `CumulusFixtures` depend on it. Do not plan a
  second test-support target or put helpers in the fixture app.

**Why:** these were probed while planning #103; the timing facts decide
whether boot needs timeout machinery (it does not), and the storage/.env
facts decide where lifecycle hooks go.

**How to apply:** cite when planning #106 (`db prepare`), #119 (`/up`,
compose), #122 (importer), or any test that boots an app with a database.
Related: [[cumulus-fixture-and-test-facts]], [[cumulus-issue-overlap]].
