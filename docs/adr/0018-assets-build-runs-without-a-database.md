# 0018 — `App assets build` runs without a database: `connect()` skips for the `assets` command

**Status:** accepted · 2026-10-07 · extends 0011 (does not supersede it)

ADR 0011 made the asset build a command in the app binary (`App assets
build`), said it "runs in any environment", and put it in the Docker build
stage (`RUN .build/release/App assets build`, after `swift build`). Issue
#116 / PR #155 found that, as shipped, this cannot work: the generated
`configure(_:)` calls `app.cumulus.database.connect()` before Vapor
dispatches any command, and a Docker build stage has no MongoDB. In
production with no `MONGO_URL` the connect throws `.missingURL`; with one
that points at an unreachable server it throws `.unreachable`. Either way
the image build fails. This record decides how the build gets past boot.

Rails analogue: `bin/rails assets:precompile` is routinely run in a Docker
build stage with a dummy or absent database (`SECRET_KEY_BASE_DUMMY=1`,
`DATABASE_URL` unset); Propshaft never opens a connection.

## Decision

- **The framework skips the connect, not the app.** The no-argument
  `app.cumulus.database.connect()` returns without connecting — and without
  resolving `MONGO_URL`, so a missing variable is not an error — when the
  invocation is the `assets` command. It logs one `.debug` line saying so.
  The generated `configure` does not change.
- **Its return type becomes `Database?`** (still `@discardableResult`); it
  returns `nil` when skipped and the connected database otherwise. No
  caller in the repo or the generated app reads the result; code that does
  must now unwrap it. `app.cumulus.database.current` stays `nil`, and the
  `db` command group is not registered, so `req.db` keeps its
  "used before connect" precondition rather than handing out a fake
  database.
- **`connect(to:)` is not exempt.** It is the explicit path for tools and
  tests that name their database; it stays non-optional and never skips.
- **One predicate.** "Is this the `assets` command" is
  `AssetBootHandler.isAssetsCommand(_:)` in CumulusCore (`package` access),
  read from `application.environment.arguments` (`--env` already stripped by
  `Environment.detect`). The manifest-load exemption (ADR 0011 decision 3)
  and the connect skip both call it, so the two exemptions cannot drift.
  CumulusData already depends on CumulusCore; it gains no edge to
  CumulusAssets.
- **Nothing else is exempted.** `serve`, `db prepare`, `routes` and every
  other command in production still require `MONGO_URL` and a reachable
  server (and, per 0011, the manifest).

## Consequences

- The generated Dockerfile's build stage runs `.build/release/App assets
  build` with no `MONGO_URL`; `public/assets/` is copied into the runtime
  image with the rest of `public/`.
- An `assets` invocation that reaches code needing `req.db` would hit the
  precondition; `AssetsBuildCommand` touches no database, and nothing else
  runs under it.

## Rejected

- **A lazily connected placeholder `Database`** (MongoKitten's
  `lazyConnect` with a dummy URL) to keep the non-optional return: a
  database that only fails when used is more magic than it's worth.
- **An app-level guard in the generated `configure`** (`if
  !app.assets.isBuildCommand { … }`): it moves a framework exemption into
  every app and drifts from the manifest exemption.
- **Running a MongoDB in the Docker build stage**, or skipping for every
  command in production: both trade a precise exemption for a broad one.
