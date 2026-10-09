# Issue #119: Production-shaped deploy: Dockerfile with Tailwind + asset build, `db prepare` on start, MONGO_URL, /up health, compose for app + mongo

## Understanding

Turn the `cumulus new` Dockerfile into a deployable image and add the two
files around it that make "app + MongoDB, nothing else" reproducible on a
laptop: `bin/docker-entrypoint` (runs `db prepare` before the server, as
Prose's `bin/docker-entrypoint` does) and `compose.yaml` (the app image plus
`mongo:8` on a named volume). Plus a `GET /up` health route, a `.dockerignore`,
docs, generator-test coverage, and an opt-in `bin/check-docker` in this repo
that proves the whole sequence with a real Docker daemon.

**Branch state.** `automated/issue-119-705b14` is at `origin/master`
(`0 0` from `git rev-list --left-right --count HEAD...origin/master` on
2026-10-08). No rebase needed; re-check at step 0 anyway.

**Criterion by criterion, what master already has** (the issue was drafted
2026-09-24; #116's review amendment and #117 pulled Dockerfile steps forward):

| Criterion | State on master |
|---|---|
| Tailwind standalone pinned by version, downloaded in the build stage | done — `ARG TAILWINDCSS_VERSION=4.1.18` + `ADD --chmod=755 … ${TARGETARCH/amd64/x64}` (#117, ADR 0011 decision 6) |
| `App assets build` inside the image, no database needed | done — `RUN .build/release/App assets build` (#116 Amendment 2, ADR 0018) |
| SHA-256 of the Tailwind binary checked | **not done** |
| Non-root user; `public/` read-only | **not done** — runtime stage runs as root |
| `bin/docker-entrypoint`, `db prepare` on start | **not done** — #106 deliberately left it (`docs/plans/issue-106.md:29–38`) |
| Missing `MONGO_URL` fails with the #103 message | framework half done (`DatabaseError.missingURL`, `DatabaseURL.swift:41` treats empty as unset); the generated `Entrypoint` logs it via `app.logger.report(error:)` then rethrows, which traps at `main` ("Fatal error: Error raised at top level", SIGILL/132 on Linux) — non-zero, but a backtrace for a configuration error |
| `GET /up` | **not done**; see ADR Coverage — this is the one piece with no ADR |
| `compose.yaml` | **not done** |
| `bin/setup` + README document `docker compose up` | **not done** |
| Tree test covers the new files | the two-way `generatesTheTree` fails until `generatedTree` gains them (that is the test working) |
| Image size recorded in the PR | a PR-body chore; `bin/check-docker` prints it |

**Interpretations, stated:**

1. **No `ENV MONGO_URL=` line.** The issue's sketch has one; an empty value
   is "unset" to the framework (`DatabaseURL.swift:41`), so it adds nothing,
   and `NewCommandTests.dockerfileBuildsAssetsInTheBuildStage` already pins
   that no non-comment Dockerfile line names `MONGO_URL` (the image must
   never bake a URL). A comment documents that `MONGO_URL` is passed at run
   time. `ENV VAPOR_ENV=production` *is* added: Vapor's `Environment.detect`
   falls back to `VAPOR_ENV` when `--env` is absent (verified,
   `vapor/Sources/Vapor/Environment/Environment.swift:34–44`), so the
   entrypoint's `./App db prepare` and any `docker compose run app ./App
   routes` are production too. The `CMD` keeps `--env production` as the
   issue spells it.
2. **The entrypoint prepares the database only when the command is the
   server.** Prose's `bin/docker-entrypoint` checks that the last two
   arguments are `./bin/rails server`; ours checks that the first two are
   `./App serve`. So `docker run --rm <image> ls public/assets` (which
   `bin/check-docker` uses to prove the manifest is in the image) runs
   without a database, and a one-off `./App routes` does not touch indexes.
3. **`--path` apps and the build context.** A generated app whose
   `Package.swift` says `.package(name: "cumulus", path: "../cumulus")`
   (every app on this machine, and prose-swift) cannot `docker build`: the
   checkout is outside the context. Verified mechanism (Docker 29.8.2,
   `# syntax=docker/dockerfile:1`): an empty `FROM scratch AS cumulus` stage
   plus `COPY --from=cumulus / /cumulus` in the build stage copies nothing
   by default and copies the checkout when the caller passes `docker build
   --build-context cumulus=<checkout> .`; `/build/Package.swift`'s
   `../cumulus` then resolves to `/cumulus`. The named context honours the
   checkout's own `.dockerignore` (verified: a `.build/` entry was
   excluded), so this repo gains one. A git-pinned app (`branch: "master"`)
   needs nothing. This is what lets `bin/check-docker` test the tree under
   review instead of GitHub's master.
4. **Checksum per architecture.** `ADD --checksum=sha256:${ARG}` works
   (verified, including the failure on a mismatch) but takes one value, and
   the download URL already varies on `TARGETARCH`. Dockerfile has no nested
   variable expansion, so the check is a `RUN case "$TARGETARCH" … |
   sha256sum -c -` right after the `ADD`, with both sums pinned as `ARG`s.
   Sums from the release's `sha256sums.txt` (fetched 2026-10-08):
   `tailwindcss-linux-x64` =
   `737becf8d4ad1115ea98df69fa94026d402ca8feb91306a035b5b004167da8dd`,
   `tailwindcss-linux-arm64` =
   `7a7702db6c93718a9b6655d455304edda18600f5a4f195242342ed3b5b70ebe8`. The
   image build itself re-verifies them on both architectures.
5. **uid 1000 on `ubuntu:noble` is taken.** The base image ships a stock
   `ubuntu` user with uid 1000 *in the `sudo` group* (verified with `docker
   run --rm ubuntu:noble id ubuntu`). `useradd --uid 1000` fails unless that
   user is removed first, and `USER 1000` without creating anything would run
   the app as that sudo-capable user. The runtime stage therefore runs
   `userdel ubuntu` before creating `app` (uid/gid 1000). Prose's Dockerfile
   has the same uid on `ruby:slim` (Debian, no stock user).
6. **`/up` pings the database; Rails' does not.** `Rails::HealthController`
   answers 200 as soon as the app booted and explicitly does not check the
   database. The issue asks for 503 when Mongo does not answer `ping`. That
   divergence, and the framework method it needs, are the ADR gap below.
7. **Missing `MONGO_URL` exits 1, not 132.** The generated `Entrypoint`'s
   `catch` gains `exit(1)` after `report(error:)` and the shutdown — the same
   reasoning `DatabasePrepareCommand` already records (an error escaping
   `main` traps with a backtrace and an unreadable status). The logged line
   is `DatabaseError.description` (Vapor's `Logger.report` uses
   `String(reflecting:)`, which takes `CustomStringConvertible`'s
   `description`; `Logger+Report.swift:33`), at `.warning`, visible at the
   production default level.
8. **`linux/amd64` on an arm64 laptop is emulated.** A `swift build` of
   Vapor + Cumulus under emulation is very slow. `bin/check-docker` defaults
   to the host platform and takes `CUMULUS_DOCKER_PLATFORM=linux/amd64` for
   the CI-shaped run; the PR body records which platforms were run and the
   image size of each.

The issue names its Prose files; all were read: `Dockerfile` (multi-stage,
`USER 1000:1000`, `ENTRYPOINT ["/rails/bin/docker-entrypoint"]`, `CMD
["./bin/thrust", "./bin/rails", "server"]`), `bin/docker-entrypoint`
(`db:prepare` only when the command is `./bin/rails server`, then `exec
"$@"`), `config/routes.rb:107` (`get "up" => "rails/health#show"`),
`config/deploy.yml` (secrets by env, `volumes: prose_storage:/rails/storage`),
`.dockerignore`.

## Milestone

**M1** (PRD §5): "*Accept: prose-swift serves the real blog content
read-only in production-shaped deployment* … Deployed behind a Dockerfile."
Prose need: `Dockerfile` + `bin/docker-entrypoint` (`db:prepare` at start,
uid 1000), `config/routes.rb:107` (`/up` for the host's health probe), and
`config/deploy.yml`'s "database next to the app on a volume, secrets by env"
shape — Kamal's deploy reduced to compose until M5's deploy polish. The M1
demo (#127, `docs/issues/m1/27-m1-demo-production-deploy.md:19`) starts with
`docker compose build && up -d (19)` and curls `/up`; it cannot run without
this issue.

## ADR Coverage

- **Build stage (Tailwind download, `App assets build`):** ADR 0011
  decision 6 and ADR 0018 — already implemented; this issue adds the
  checksum the ADR's "pinned by an `ARG`" implies.
- **The deploy files themselves** (`bin/docker-entrypoint`, `compose.yaml`,
  `.dockerignore`, non-root runtime, `ENV VAPOR_ENV`, the `cumulus` named
  context): **no new API surface.** They are generated files, not Swift
  API; `cumulus new`'s tree (#12) and its Dockerfile edits (#116, #117)
  landed under no deploy ADR, and the issue carries no `needs-adr`.
- **`GET /up`: needs `/design-api`.** No accepted ADR covers it. ADR 0010's
  Prose sketch shows `Get("up", HealthController.show)  //
  Rails::HealthController skips ApplicationController's filters` (line 49)
  and the route-table row (line 127) but never says who provides
  `HealthController` or what it checks. A ping needs a framework method:
  `Database` has no `ping()`, and the generated app cannot reach
  `req.db.mongo` — `DriverBoundaryTests.driverImportsStayInsideCumulusDataAndQueue`
  walks `Sources/**` including `Sources/cumulus/AppTemplate` and fails on
  any `import MongoKitten` there. Adding `Database.ping()` adds a public
  signature to the ADR 0013 §12 surface, and the 503-on-ping semantics
  diverge from the Rails analogue. **The pipeline stops here until the ADR
  lands.** Steps 1–8 below do not depend on it; steps 9–11 do, and the issue
  cannot close without them.

  Recommended shape for the `/design-api` session, so it is short — record
  as `docs/adr/0019-health-check-pings-the-database.md`, status `accepted ·
  <date> · extends 0013 (does not supersede it)`:

  ```swift
  // CumulusData — Sources/CumulusData/Database.swift
  extension Database {
      /// Sends `{ ping: 1 }` and returns when the server answers; throws
      /// when it does not. Rails analogue: none — `Rails::HealthController`
      /// answers 200 without touching the database; Cumulus pings because
      /// MongoDB is the app's only dependency and a host's health probe
      /// should notice it is gone. Pulled by M1 (#119).
      public func ping() async throws
  }
  ```
  ```swift
  // app/controllers/HealthController.swift — generated, app-owned (unlike
  // Rails, where the controller is in the framework), so a port can add
  // checks to it.
  struct HealthController: Controller {
      func show(_ request: Request) async throws -> Response {
          do {
              try await request.db.ping()
              return Response(status: .ok, body: .init(string: "ok"))
          } catch {
              request.logger.warning("GET /up: MongoDB did not answer ping: \(error)")
              return Response(status: .serviceUnavailable, body: .init(string: "mongodb unreachable"))
          }
      }
  }
  // app/config/routes.swift — outside every Group, per ADR 0010's sketch
  Get("up", HealthController.show)
  ```
  Implementation note for the session: `ping` is
  `try await mongo.pool.next(for: .basic).ping()` (MongoKitten
  `Connection.swift:134`, `ConnectionPool.swift:34`); the pool retries a
  connection three times (`Cluster.swift:579`), so a stopped server fails
  fast when its name no longer resolves and after NIO's 10 s connect bound
  when it is unroutable — there is no timeout wrapper (cancellation is
  ignored by the connect; `docs/plans/issue-103.md:60`). If the session
  instead chooses Rails parity (200 on boot, no ping), amend the issue's
  second criterion before implementing.

## Files to Touch

### `cumulus new` template (`Sources/cumulus/AppTemplate/`)
- `Dockerfile` — rewrite around the lines the tests pin (`COPY . .`, `ARG
  TAILWINDCSS_VERSION=4.1.18`, the `ADD` line, `RUN swift build -c release
  --static-swift-stdlib --product App`, `RUN .build/release/App assets
  build`, `FROM ubuntu:noble`, `COPY --from=build /build/public ./public` —
  keep every one byte-identical). Add, in this order: `FROM scratch AS
  cumulus` as the first stage with the `--build-context` comment
  (Understanding 3); `COPY --from=cumulus / /cumulus` right after `COPY .
  .`; after the `ADD`, `ARG TAILWINDCSS_SHA256_X64=…`, `ARG
  TAILWINDCSS_SHA256_ARM64=…` and one line `RUN case "$TARGETARCH" in amd64)
  sum="$TAILWINDCSS_SHA256_X64" ;; arm64) sum="$TAILWINDCSS_SHA256_ARM64" ;;
  *) echo "no tailwindcss checksum for $TARGETARCH" >&2; exit 1 ;; esac &&
  echo "$sum  bin/tailwindcss" | sha256sum -c -` (one physical line so the
  test can pin it; comment: the release's `sha256sums.txt`, copied so a
  replaced asset fails the build; bump both with the version). Runtime
  stage: `RUN apt-get -q update && apt-get -q install -y
  --no-install-recommends ca-certificates tzdata && rm -rf
  /var/lib/apt/lists/*` (what a `--static-swift-stdlib` binary still needs
  from the OS — TLS trust roots for a TLS `MONGO_URL`, zone data; neither
  exists in `ubuntu:noble`, verified; `zlib1g`/`libstdc++6` do); `RUN
  userdel ubuntu && groupadd --gid 1000 app && useradd --uid 1000 --gid 1000
  --no-create-home --home-dir /app app` (Understanding 5); `WORKDIR /app`;
  `COPY --from=build /build/.build/release/App ./App`; `COPY --from=build
  --chmod=755 /build/bin/docker-entrypoint ./bin/docker-entrypoint`; the
  pinned `COPY … ./public`; `ENV VAPOR_ENV=production` with its comment; a
  comment that `MONGO_URL` is passed at run time and what happens without
  it; `USER 1000:1000`; `EXPOSE 8080`; `ENTRYPOINT ["./bin/docker-entrypoint"]`;
  the existing `CMD`. Files stay root-owned (no `--chown`), which is what
  makes `public/` read-only to uid 1000 (verified: `touch public/x` →
  `Permission denied`). Header comment: Rails analogue (the generated Rails
  Dockerfile + `bin/docker-entrypoint`), no Thruster/proxy, TLS is the
  host's.
- `bin/docker-entrypoint` (new) — `#!/usr/bin/env bash` + `set -e`; if
  `"${1:-}" = "./App"` and `"${2:-}" = "serve"` then `./App db prepare`
  (plain — no `--prune`/`--force`, the #106 zero-downtime rule that
  `generatedFilesNeverPassPruneOrForce` scans for); then `exec "$@"`.
  Comment names Prose's `bin/docker-entrypoint` and why only `serve`.
  `AppGenerator.generate()` chmods every `bin/*` file 0o755, so nothing
  else is needed for the executable bit.
- `compose.yaml` (new) —
  ```yaml
  services:
    app:
      build: .
      ports:
        - "8080:8080"
      environment:
        MONGO_URL: mongodb://mongo:27017/__DATABASE_NAME___production
      depends_on:
        mongo:
          condition: service_healthy
    mongo:
      image: mongo:8
      volumes:
        - mongo-data:/data/db
      healthcheck:
        test: ["CMD", "mongosh", "--quiet", "--eval", "db.runCommand({ ping: 1 }).ok"]
        interval: 5s
        timeout: 5s
        retries: 12
  volumes:
    mongo-data:
  ```
  Header comment: the production shape locally — app + MongoDB on a named
  volume, nothing else (PRD §1); Rails analogue Kamal's `deploy.yml`
  accessories/volumes without Kamal (M5); the healthcheck exists because
  `db prepare` makes one connection attempt and never retries (#103). No
  `image:` key (the app's own build is the default; `bin/check-docker`
  injects a prebuilt tag through a compose override file).
- `.dockerignore` (new) — `.build/`, `.swiftpm/`, `.git/`, `.env`, `.env.*`,
  `public/assets/`, `app/assets/builds/*`, `!app/assets/builds/.keep`,
  `.github/`, `compose.yaml`. Rails analogue: the generated
  `.dockerignore`. Without it a developer's `.build/` (gigabytes) becomes
  the build context.
- `app/Entrypoint.swift` — `import Foundation`; the `catch` ends in
  `exit(1)` with a two-line comment citing `DatabasePrepareCommand`'s
  reason (Understanding 7).
- `app/controllers/HealthController.swift` (new; after the ADR) — the shape
  in ADR Coverage, doc comment naming `Rails::HealthController` and the
  divergence.
- `app/config/routes.swift` — `Get("up", HealthController.show)` after
  `Root(PagesController.home)` in `body`, with ADR 0010's comment that it
  sits outside any `Group` so filters never run on the probe.
- `Tests/AppTests/AppTests.swift` — `GET /up answers ok` (status 200, body
  `ok`, `Content-Type` starts with `text/plain`); Mongo-gated like the
  rest (the suite boots `configure`).
- `README.md` — a "Deploy" section after "Run": `docker compose up` as the
  production-shaped local run (what it starts, `MONGO_URL` it sets, the
  volume, `/up`); the entrypoint rule; `docker run -e MONGO_URL=…` for a
  bare image; the `--path` paragraph: `docker build --build-context
  cumulus=<checkout> -t <tag> .` then `docker compose up --no-build` with
  an override naming the tag (give the three-line override); what the
  image does *not* do (TLS, proxy — M5). Never write `--force` or
  `--prune` in it (the scan test).
- `bin/setup` — after "Setup complete.", one `echo` block: the
  production-shaped run is `docker compose up` (see README "Deploy").

### Framework (after the ADR)
- `Sources/CumulusData/Database.swift` — `public func ping() async throws`
  as recorded by the ADR.

### Repo root
- `.dockerignore` (new) — `.build/`, `.git/`, `.claude/`, `docs/`,
  `Tests/`: what a `--build-context cumulus=…` ships into an app's image
  build. Comment says so.
- `bin/check-docker` (new, 0755) — the opt-in Docker proof (Test
  Strategy). Not called by `bin/check`.
- `bin/check` — header comment gains one line beside the `bench-rebuild`
  note: `bin/check-docker` is the opt-in Docker proof (#119), never run
  here.

### Tests
- `Tests/CumulusCLITests/NewCommandTests.swift` — `generatedTree` gains
  `bin/docker-entrypoint`, `compose.yaml`, `.dockerignore`,
  `app/controllers/HealthController.swift`; `generatesTheTree` also asserts
  `bin/docker-entrypoint` is executable; `dockerfileBuildsAssetsInTheBuildStage`
  extended and a new `dockerfileRunsAsNonRootWithAnEntrypoint`; new
  `entrypointPreparesTheDatabaseOnlyForServe`, `composeRunsTheAppBesideMongo`;
  `generatedAppBuildsAndServesThePage` gains the missing-`MONGO_URL` step
  (runs without Mongo) — details in Test Strategy. The `run` helper gains
  an `unsetting: [String]` parameter that removes keys from the inherited
  environment (today it can only merge).
- `Tests/CumulusDataTests/DatabaseTests.swift` — `ping` cases (after the
  ADR).

### Docs
- `docs/issues/m1/README.md` — tick line 109 (`- [ ] #119 —
  production-deploy-template`). Do not add boxes.
- `.claude/skills/cumulus-conventions/SKILL.md` — "App layout" bullet
  (line 352–355): the tree also has `bin/docker-entrypoint`,
  `compose.yaml`, `.dockerignore`, `HealthController` (`/up`); one sentence
  on the `cumulus` named build context for `--path` apps.
- Issue #127: a comment naming `bin/check-docker` and its knobs as the
  sequence the demo calls (the hand-off idiom; the demo script is #127's).

## Order of Operations

0. `git fetch origin && git rev-list --left-right --count HEAD...origin/master`;
   rebase if behind. `swift build` once.
1. **Template Dockerfile** (checksum, named context, runtime stage, user,
   entrypoint, `VAPOR_ENV`) + `bin/docker-entrypoint` + `.dockerignore` +
   root `.dockerignore`. Extend `dockerfileBuildsAssetsInTheBuildStage` and
   add the Dockerfile/entrypoint tests; `generatedTree` gains three files
   (the controller comes at step 9). `swift test --filter NewCommandTests`
   (no nested build) green.
2. **Docker proof of step 1, by hand**: `.build/debug/cumulus new
   <scratch>/hello --path <this checkout>`; `docker build --build-context
   cumulus=<this checkout> -t hello-probe <scratch>/hello`; `docker run
   --rm hello-probe ls -la public/assets` shows `.manifest.json` and
   `tailwind-<16 hex>.css`; `docker run --rm hello-probe id -u` prints
   `1000`; `docker run --rm hello-probe` (no env) exits non-zero and prints
   `MONGO_URL is not set; the production environment requires it`. Fix the
   Dockerfile before going further — the runtime-stage package list and the
   static binary's loader needs are only provable here.
3. **`Entrypoint.swift` `exit(1)`** + the missing-`MONGO_URL` step in
   `generatedAppBuildsAndServesThePage`. Re-run step 2's third probe: the
   log line is there and the status is 1, with no "Fatal error" line.
4. **`compose.yaml`** + its test. By hand: `docker compose -f
   <scratch>/hello/compose.yaml up -d --build` (git-form shape — or with
   the override from step 6), `curl -s localhost:8080/` contains
   `<p class="greeting">Hello, world!</p>`, `docker compose logs app`
   shows `db prepare`'s `create     notes.title_1` on first start and
   `nothing to do` on a restart. `docker compose down -v`.
5. **README "Deploy" section, `bin/setup` echo**, root `bin/check` comment.
   Re-run `swift test --filter NewCommandTests` — the `--prune`/`--force`
   scan now covers the README's new text.
6. **`bin/check-docker`** (shape in Test Strategy, without its `/up` and
   stop-mongo assertions — those arrive at step 10; the compose wait polls
   `GET /` until then). Run it natively; record the image size it prints.
   Then once with `CUMULUS_DOCKER_PLATFORM=linux/amd64` (slow; may be
   deferred to the PR body as "run on <host>").
7. `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
   (CLAUDE.md: required whenever the generator changes; the new
   missing-`MONGO_URL` step runs even without Mongo).
8. **Stop for the ADR** (`/design-api` → ADR 0019). Steps 1–7 can be
   opened as the PR's first commits, but the PR stays a draft until step 11.
9. **`Database.ping()`** + `DatabaseTests` cases. `swift test --filter
   DatabaseTests` (Mongo-gated cases skip cleanly without a server).
10. **Template `HealthController`, route, `AppTests` case**; `generatedTree`
    gains the controller; `bin/check-docker` gains the `/up` wait, the
    stop-mongo 503 and the start-mongo recovery assertions (the compose
    wait switches from `GET /` to `GET /up`). Run the script again
    natively.
11. Docs: skill bullet, tick `docs/issues/m1/README.md:109`, comment on
    #127. `bin/check`; `CUMULUS_GENERATOR_BUILD=1 swift test --filter
    CumulusCLITests`; a `swift:6.2-noble` container run of `swift test
    --filter 'CumulusCLITests|CumulusDataTests'` (CumulusCLITests is not
    Linux-excluded; the generator tests' executable-bit and
    `/private/tmp` cases are the Linux risk). PR body: all four results,
    the image sizes per platform, the ADR number, and the note that
    prose-swift's Dockerfile/compose are applied by hand under #127.

## Test Strategy

Swift Testing throughout. No Docker daemon is assumed by any `swift test`
case — the generator tests pin file contents and ordering; the daemon-backed
proof is `bin/check-docker`, run by hand and reported in the PR. Mongo-backed
cases skip cleanly through `TestDatabase` as today. No golden files change
(no template-compiler behaviour is touched).

**`CumulusCLITests/NewCommandTests`**
- `generatesTheTree`: the two-way symmetric difference stays empty with the
  four new entries; `bin/docker-entrypoint` is executable (same assertion
  as `bin/setup`).
- `substitutesEveryPlaceholder`: unchanged, now also covers `compose.yaml`'s
  `__DATABASE_NAME__` (add `#expect(compose.contains("mongodb://mongo:27017/hello_production"))`).
- `generatedFilesNeverPassPruneOrForce`: `scanned == generatedTree.count`
  keeps holding; add the entrypoint as a positive control
  (`entrypoint.contains("./App db prepare")`).
- `dockerfileBuildsAssetsInTheBuildStage` (extend): `FROM scratch AS
  cumulus` is line 0 of the non-comment lines; `COPY --from=cumulus /
  /cumulus` sits after `COPY . .` and before the `ADD`; the two `ARG
  TAILWINDCSS_SHA256_*` lines and the `RUN case … sha256sum -c -` line sit
  after the `ADD` and before `RUN swift build …`; both pinned sums appear
  verbatim; the existing order assertions and the "no non-comment line
  names `MONGO_URL`" assertion unchanged.
- `dockerfileRunsAsNonRootWithAnEntrypoint` (new): in the runtime stage
  (after `FROM ubuntu:noble`): a `RUN` line containing `userdel ubuntu` and
  `useradd --uid 1000`; `ENV VAPOR_ENV=production`; `USER 1000:1000` after
  every `COPY --from=build` line and before `ENTRYPOINT
  ["./bin/docker-entrypoint"]`, which precedes the `CMD` line (pinned
  verbatim: `CMD ["./App", "serve", "--env", "production", "--hostname",
  "0.0.0.0", "--port", "8080"]`); no `--chown` anywhere (root ownership is
  the read-only mechanism); `COPY --from=build --chmod=755
  /build/bin/docker-entrypoint ./bin/docker-entrypoint` present.
- `entrypointPreparesTheDatabaseOnlyForServe` (new): the script's text
  contains `./App db prepare`, the `"serve"` guard, and ends with `exec
  "$@"`; and — real process, no Docker — copy the generated script to a temp
  dir beside a stub `App` (`#!/bin/sh` that appends `"$@"` to `argv.txt`),
  run `./bin/docker-entrypoint ./App serve --port 1` → `argv.txt` has two
  lines (`db prepare` then `serve --port 1`); run `./bin/docker-entrypoint
  ./App routes` → one line (`routes`); run `./bin/docker-entrypoint ls` →
  status 0, `argv.txt` absent. Exercises the only logic the script has.
- `composeRunsTheAppBesideMongo` (new): `compose.yaml` contains `image:
  mongo:8`, `mongo-data:/data/db`, `condition: service_healthy`, `MONGO_URL:
  mongodb://mongo:27017/hello_production`, `"8080:8080"`, and no `image:`
  under `app` (the build is the default). Parse-free string pins; the
  schema proof is `docker compose config` inside `bin/check-docker`.
- `generatedAppBuildsAndServesThePage` (nested build, `CUMULUS_GENERATOR_BUILD=1`):
  after `swift build`, **before** the `databaseReachable` guard, run
  `<bin>/App db prepare --env production` in the app dir with `MONGO_URL`
  removed from the environment (`unsetting: ["MONGO_URL"]`) → status `1`
  and output contains `MONGO_URL is not set; the production environment
  requires it`, and does not contain `Fatal error`. Then, inside the guard,
  the existing steps; the generated `AppTests` now include `GET /up`.
- `.swift-format` lint covers the test file; `bin/check` runs it.

**Generated `Tests/AppTests/AppTests.swift`** — `GET /up answers ok`: 200,
body `ok`, content type starts with `text/plain`. Runs in the nested build
when Mongo is reachable (the suite boots `configure`, which connects).

**`CumulusDataTests/DatabaseTests`** (after the ADR) — `pingAnswersOnAReachableServer`
(gated on `TestDatabase.isReachable()`: `connect(to:)`, `ping()` does not
throw) and `pingThrowsAfterClose` (gated likewise: `connect(to:)`,
`close()`, `ping()` throws — the pool is closed; assert it throws, not the
driver's error type, per the ADR 0015 boundary). The "server stopped
mid-flight" path is proven only by `bin/check-docker`.

**`bin/check-docker`** (opt-in; bash 3.2-portable like `bin/demo-m0`: no
`timeout(1)`, no `date +%N`, no `sed -i`; EXIT trap tears everything down;
never `pkill -f` — cleanup is `docker compose -p <project> down -v` and
`docker rmi`). Knobs: `CUMULUS_DOCKER_PLATFORM` (default: host),
`CUMULUS_DOCKER_NO_CACHE=1`, `CUMULUS_DOCKER_PORT` (default 8080, with the
`demo-m0` port pre-flight), `CUMULUS_DOCKER_TIMEOUT` (seconds to wait for
`/up`, default 120), `CUMULUS_DOCKER_KEEP=1`. Sequence:
1. Preconditions: `docker`, `docker compose`, `curl` on PATH. `swift build
   --product cumulus` (this script is not run inside `swift test`, so a
   build is allowed).
2. Scratch dir; `git archive --format=tar "$(git write-tree)" | tar -x -C
   <scratch>/cumulus` — the index, i.e. what the next commit would contain
   (stage template edits first; the header says so).
3. `cumulus new <scratch>/hello --path <scratch>/cumulus` (manifest gets
   `../cumulus`).
4. `docker build [--platform …] [--no-cache] --build-context
   cumulus=<scratch>/cumulus -t cumulus-check-hello <scratch>/hello`.
   Print `docker image inspect --format '{{.Size}}'` in MB (the PR records
   it; the script prints, never quotes, numbers).
5. Image assertions through the entrypoint (none needs Mongo): `docker run
   --rm cumulus-check-hello ls public/assets` → `.manifest.json` and one
   `tailwind-<16 hex>.css`; `docker run --rm cumulus-check-hello cat
   public/assets/.manifest.json` has `"tailwind.css"`; `id -u` → `1000`;
   `sh -c 'touch public/x'` → non-zero; `docker run --rm cumulus-check-hello`
   (no env) → non-zero status and output contains `MONGO_URL is not set`.
6. Compose: write `<scratch>/override.yaml` (`services.app.image:
   cumulus-check-hello`, `services.app.ports: ["<port>:8080"]`); `docker
   compose -p cumulus-check-<pid> -f hello/compose.yaml -f override.yaml
   config` (schema proof) then `up -d --no-build`; poll `curl -fs
   localhost:<port>/up` until `ok` or timeout; `curl -s /` contains the
   greeting markup; `docker compose logs app` contains `create
   notes.title_1` (first start); `docker compose restart app`, logs then
   contain `nothing to do` (idempotent); `docker compose stop mongo`; `/up`
   → HTTP 503 (`curl -s -o /dev/null -w '%{http_code}'`), `/` still 200,
   `docker compose ps --status running app` lists the app (no crash);
   `docker compose start mongo`, `/up` returns to 200 within the timeout
   (reconnect — report-only if it does not, see Risks).
7. Trap: `down -v`, `docker rmi`, remove the scratch dir unless `KEEP`.
   Exit non-zero on the first failed assertion, printing `docker compose
   logs app`.

**What changes in existing tests and why it is not a regression:**
`generatedTree` grows (new template files; the two-way test exists to
force this); `dockerfileBuildsAssetsInTheBuildStage` gains ordering
assertions but every existing pin holds (the Dockerfile keeps those lines
verbatim); `generatedAppBuildsAndServesThePage` gains one no-Mongo step.
No test loses an assertion. `CumulusDataTests.DriverBoundaryTests` keeps
passing: `ping()` lives in `CumulusData`, and the template still imports no
driver module.

## Non-Goals

- **Do not implement `/up` before the ADR lands**, and do not implement it
  as `req.db.mongo` from the template (`DriverBoundaryTests` forbids the
  import; ADR 0013 §12 reserves the hatch for the importer).
- **No Kamal, no Thruster/reverse proxy, no TLS, no log shipping, no
  multi-arch manifest push, no registry push, no `--workers`, no restart
  policies, no `SWIFT_BACKTRACE` env** — the issue's out-of-scope list; M5
  deploy polish.
- **Do not edit `~/Projects/full-stack-vapor/prose-swift`.** The port is
  never regenerated; its Dockerfile/compose are applied by hand under #127
  (say so in the PR body).
- **Do not add `--force-recreate`, `--force-rm`, `--prune` or any
  `--force` spelling to any generated file or the README** —
  `generatedFilesNeverPassPruneOrForce` scans every generated file as
  text.
- **Do not add `ENV MONGO_URL=`** (Understanding 1) or any default URL in
  the image.
- **Do not make `bin/check` run `bin/check-docker`**, and do not add a
  generator test that shells out to `docker` — the daemon is not a `swift
  test` prerequisite anywhere in this repo.
- **Do not add a retry loop to `db prepare` or to boot** for the compose
  race; the mongo healthcheck + `condition: service_healthy` is the fix
  (#103 decided one attempt, no retry).
- **Do not add a `cumulus docker`/`cumulus deploy` subcommand**, a
  `Dockerfile.dev`, a devcontainer, or compose profiles.
- **Do not switch the Tailwind download to `curl`** or add `curl` to the
  build stage; `ADD` stays (#117, verified the image has no curl).
- **Do not pin the Tailwind checksum with `ADD --checksum`** — single
  value, two architectures (Understanding 4).
- **Do not change the generated `CMD`**, the port, or Vapor's `serve`
  flags; do not wrap `serve`.
- **Do not write `cumulus`'s `docker-compose.yml`** (the repo's Atlas-local
  dev file) into the template or rename it; the generated file is
  `compose.yaml` (Compose's current default name).

## Risks

- **The static binary on bare `ubuntu:noble`.** `--static-swift-stdlib`
  links the Swift runtime, not the C libraries: `zlib1g` and `libstdc++6`
  are in the base image (verified), `ca-certificates`/`tzdata` are not and
  are installed. If `docker run` fails with a missing `.so`, `ldd ./App`
  inside the build stage names it; add it to the `apt-get` line and the
  test's package pin. Vapor's own template installs the same two plus
  `libjemalloc2`, which we do not link.
- **`userdel ubuntu`** depends on the stock user existing; a future
  `ubuntu:noble` without it would fail the `RUN`. Write it as `userdel
  ubuntu 2>/dev/null || true`? No — keep it strict so a base-image change is
  noticed; it is one line to fix.
- **The checksum pins a release asset that GitHub can re-upload.** A
  mismatch fails the build with `sha256sum: WARNING: 1 computed checksum
  did NOT match` — the intended behaviour. Re-fetch `sha256sums.txt`, not
  the binary, to re-pin.
- **Health check latency when Mongo is unroutable.** Pool `next(for:)`
  retries three times and the NIO connect bound is 10 s per attempt
  (`docs/plans/issue-103.md:60`), so `/up` could take up to ~30 s to say
  503 against a black-holed host. In compose a stopped container's name
  stops resolving, so the failure is fast (DNS). Record what the script
  observed; a bounded ping is a follow-up if the demo host shows the slow
  path.
- **Reconnect after `docker compose start mongo`** is MongoKitten's
  behaviour, not ours; `bin/check-docker` reports it but the issue does not
  require it. If the pool never recovers, file a gap (it affects the demo
  host's Mongo restarts) rather than adding reconnect code here.
- **`linux/amd64` on this machine is emulated** (Docker Desktop arm64). A
  cross-platform `swift build` of Vapor + Cumulus can take well over an
  hour; the checksum, `TARGETARCH` and `x64` naming are the parts that
  differ per platform and are also exercised natively on arm64. The PR
  body must say which platforms were built.
- **`git write-tree` in `bin/check-docker` archives the index**, not the
  working tree: unstaged template edits are invisible to the script. The
  header says so; the alternative (`git add -A` inside the script) mutates
  the user's index and is worse.
- **`generatedAppBuildsAndServesThePage` run time** grows by one `App db
  prepare` invocation (sub-second; it fails before connecting).
- **The production manifest load precedes nothing here**: `connect()` runs
  in `configure`, before `asyncBoot`, so a missing `MONGO_URL` is reported
  before `AssetBootHandler` could complain about a manifest (relevant only
  to the nested-build test, which runs the binary outside the image with
  no `public/assets/`).
- **`VAPOR_ENV` and `swift test` inside the image**: nobody runs tests in
  the runtime image; the build stage never sets it, so `App assets build`
  there is unaffected (ADR 0018's gate is on the command name, not the
  environment).
- **Compose healthcheck relies on `mongosh` in `mongo:8`** (the official
  image ships it). If a future tag drops it, the check falls to
  `mongod --version`-style alternatives; `docker compose config` in the
  script catches schema errors, not a missing binary — the `up` wait does.

## Complexity Assessment

**medium** — agree with the label: the code is a Dockerfile, two small
generated files, a shell script, one framework method and a handful of
text-pin tests, all following patterns that exist (`bin/demo-m0`,
`NewCommandTests`, `DatabasePrepareCommand`'s exit rule), but four of the
acceptance criteria can only be proven with a Docker daemon and multi-minute
image builds, the `--path` build context needed a mechanism the issue did
not anticipate, and `/up` is gated on an ADR.

## Amendment 1 — review findings (PR #160, 2026-10-08)

Source: the issue-reviewer's review of PR #160. No Blocking findings; the user
approved fixing Should-Fix items 1 and 2 only.

1. **Like-for-like image size.** `bin/check-docker` currently prints
   `docker image inspect` sizes that differ wildly between platforms (410 MB
   arm64 vs 95 MB emulated amd64: Docker Desktop's containerd store reports
   compressed content size for an image it never unpacked). Change it to
   also print a comparable number — the byte count of `docker save <image> |
   wc -c` — for whichever platform it built, label both figures, and say what
   each measures. The PR body is then updated with like-for-like numbers for
   both platforms. Stripping the 193 MB static `App` is a follow-up, not this
   amendment.
2. **`--build-context cumulus=<checkout>` must not require a directory
   literally named `cumulus`.** `cumulus new --path` writes a relative
   `path:` (`New.swift:28`; the reviewer's probe produced `../c119`), while
   the Dockerfile copies the named context to a fixed `/cumulus`. Fix so any
   checkout directory name works (e.g. an `ARG` naming the directory the
   `path:` dependency resolves to, derived from the generated Package.swift
   or documented as a single build-arg), keeping the default git-pinned flavour
   (empty `scratch` stage) working unchanged. `bin/check-docker` must exercise
   a checkout directory NOT named `cumulus`; the README Deploy section and the
   `cumulus new` tree/Dockerfile tests are updated to match.

Not in this amendment: the three nits, Should-Fix 3 (build a `--path`-less app
after merge), and any change to ADR 0019 (accepted records are not edited).
Re-verify after the change: `bin/check`, `CUMULUS_GENERATOR_BUILD=1 swift test
--filter CumulusCLITests`, and `bin/check-docker` (native; plus the
`CUMULUS_DOCKER_PLATFORM=linux/amd64 CUMULUS_DOCKER_NO_CACHE=1` run).

## Amendment 2 — review nits (PR #160, 2026-10-09)

The user asked for the four nits from the review to be fixed:

1. `bin/docker-entrypoint`: add a comment that `db prepare` runs only for the
   exact `./App serve` argv, so `/app/App serve` (or any other spelling)
   skips it silently — as Rails' entrypoint is equally strict.
2. ADR 0019 says the generated `/up` test "skips cleanly without" Mongo; it
   does not (the generated AppTests don't skip; the gated runner skips the
   whole nested `swift test`). Correct the wording. This is a factual
   correction to a not-yet-merged ADR; no decision changes. Flag it in the
   report.
3. Dockerfile `CMD` passes `--env production` while `ENV VAPOR_ENV=production`
   is also set. Keep both (the issue's own CMD sketch, and robust if a deploy
   overrides the ENV) but say in a Dockerfile comment that the redundancy is
   deliberate. No behavioural change.
4. `vendor/javascript/README.md` ships as `public/assets/README-<digest>.md`
   (pre-existing, #116/#117). Fix with the SMALLEST change in the generated
   template (e.g. the vendored README is not under a load path, or is
   renamed/moved). If the fix needs a change to the asset-scan rules in
   CumulusAssets, STOP and report instead.
