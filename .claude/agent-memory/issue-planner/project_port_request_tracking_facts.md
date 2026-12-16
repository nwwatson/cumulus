---
name: cumulus-port-request-tracking-facts
description: Facts for port issues that record something per request or need the app secret, client IP, URL parsing or seed pins (found planning #454, 2026-12-16) — no app-facing derived key on Secrets, in-memory requests have no peer, strict URLComponents matches Ruby URI.parse, seeded-line pins move with every new model, per-request writes vs "no write" tests, prose-swift SchemaTests is JSON-LD
metadata:
  type: project
---

Verified 2026-12-16 against cumulus `e898a5e`, prose-swift `deb6eb8`.
Re-check before citing.

- **No app-facing derived key.** `Application.Cumulus.Secrets` exposes only
  `configure`, `sign` and `verify`; `MessageKeys`, `cookieKey` and
  `publicDevelopmentKey` are internal. An app needing a keyed hash reads
  `Environment.get("SECRET_KEY_BASE")` itself and repeats the rule
  "development and testing use a public key and never read the variable".
  Crypto (`HMAC`, `HKDF`, `SHA256`, `SymmetricKey`) comes with
  `import Vapor`. A second consumer is the point to file a gap.
- **Vapor's in-memory tester gives `req.remoteAddress == nil`.** A test
  that needs a peer address uses `app.testing(method: .running(port: 0))`
  (peer is loopback). `req.clientIP` (ADR 0070) is not built until #439;
  ADR 0070 trusts no proxy by default, Rails trusts eight private and
  link-local ranges (actionpack 8.1 `remote_ip.rb:40-48`).
- **`URLComponents(string:encodingInvalidCharacters: false)`** refuses what
  Ruby's `URI.parse` raises on (spaces, bare `%`, `%zz`, non-ASCII host) —
  probed on macOS 6.4 only. The plain initialiser percent-encodes and
  accepts them. A scheme-less string has a nil host but keeps its query.
- **Seed pins:** `SeedsTests.seededLine`, `productionSeededLine`,
  `bin/demo-m1` `EXPECTED` and README (near line 209) all carry the
  `seeded: …` line in `app.cumulus.models` order. Any new registered model
  changes all four; concurrent port sessions conflict there.
- **Idempotent seeds with relative dates:** key on a fixed
  `ObjectID("…24 hex…")!` with `firstOrInsert`, not on a natural key that
  contains a `now`-relative date.
- **Test databases drop only what their `dropping:` list names**
  (`PostsTestDatabase` drops `ProseImporter.models`). A write added to a
  public GET leaves documents in every suite's database that requests that
  page; only suites counting that collection need a change.
- **prose-swift `SchemaTests` is schema.org JSON-LD**, not the database
  schema. Index pins live in `ModelDeclarationTests`; "created by
  `db prepare`" for a unique index is proved by a refused duplicate
  (`LovesTests`), for a non-unique one by the captured prepare output.
- **Real-database failure injection without a mock (unprobed idea):** a
  second `@Model` on the same collection in the test file with a unique
  index, prepared after boot, makes the second insert fail with E11000.
- **Log capture in the port:** `app.logger` is settable and a request's
  logger is copied from it; the capturing handler pattern is in cumulus
  `Tests/CumulusCoreTests/SignedCookiesTests.swift`.
- zsh in this harness globs unquoted `--include=*.swift`; quote it.

**Why:** each of these cost a read or a probe while planning #454, and
#455/#456/#462 will hit the same ground.

**How to apply:** cite for any port plan that hashes or signs with the app
secret, reads the client address, parses URLs the way Ruby does, adds a
model or seed, or adds a write to a public GET. Related:
[[cumulus-port-page-facts]], [[cumulus-cookie-and-secrets-facts]],
[[cumulus-port-repo-facts]].
