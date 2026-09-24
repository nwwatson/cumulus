---
title: "Production-shaped deploy: Dockerfile with Tailwind + asset build, `db prepare` on start, MONGO_URL, /up health, compose for app + mongo"
labels: [complexity:medium, area:cli, area:assets, kind:feature]
depends_on: [03-database-boot-and-request-access, 06-index-migrations-db-prepare, 16-asset-digest-and-path-helper, 17-importmap-and-hotwire]
---
## Milestone & why now
M1's acceptance line: "serves the real blog content read-only **in a
production-shaped deployment** behind a Dockerfile." `cumulus new`'s
Dockerfile (`Sources/cumulus/AppTemplate/Dockerfile`) builds and runs the
binary and copies `public/` — no Tailwind, no digesting, no database, no
health check. Prose's Dockerfile + `bin/docker-entrypoint` run
`db:prepare` at start, run as uid 1000, and expose `/up` (`routes.rb:107`);
Kamal's `deploy.yml` mounts a volume and passes secrets by env. The Swift
equivalent must be reproducible on a laptop with Docker before it is
reproducible on a server.

## App-developer API
Files `cumulus new` generates (and the port repo therefore has):

```dockerfile
# Dockerfile — multi-stage
FROM swift:6.2-noble AS build
# … download pinned tailwindcss standalone; swift build -c release; .build/release/App assets build (ADR 0011)
FROM ubuntu:noble
# … non-root user; COPY App, public/assets, public/
ENV MONGO_URL=
EXPOSE 8080
ENTRYPOINT ["./bin/docker-entrypoint"]      # runs `./App db prepare` then exec "$@"
CMD ["./App", "serve", "--env", "production", "--hostname", "0.0.0.0", "--port", "8080"]
```
```yaml
# compose.yaml — app + mongo:8 with a named volume; the whole "app + MongoDB, nothing else" deployment
```
```
GET /up → 200 "ok" when Mongo answers ping; 503 otherwise
```

## Rails analogue / deliberate divergence
Rails' generated Dockerfile + `bin/docker-entrypoint` + Thruster; Kamal.
Divergences: no Thruster/proxy layer in M1 (Vapor serves directly; TLS
is the host's concern); no Kamal yet (M5 "deploy polish") — compose is
the production shape; assets are built inside the image, not on the host.

## Acceptance Criteria
- [ ] `docker build` of a freshly generated app succeeds on a clean
      machine (CI-shaped: no cache, `linux/amd64`) and the image contains
      `public/assets/.manifest.json` and a digested, minified `tailwind-<digest>.css`.
- [ ] `docker compose up` starts mongo and the app; the entrypoint runs
      `db prepare` (idempotent, 06) and the app answers `GET /` with the
      generated home page and `GET /up` with 200; stopping mongo makes
      `/up` return 503 without crashing the app.
- [ ] Missing `MONGO_URL` fails the container start with the message from
      03 (visible in `docker logs`), exit non-zero.
- [ ] The process runs as a non-root user; `public/` is read-only to it.
- [ ] Image size is recorded in the PR (static stdlib build; the ubuntu
      runtime stage carries no Swift toolchain).
- [ ] The Tailwind standalone binary version is pinned in the Dockerfile
      with its SHA-256 checked (supply-chain hygiene for a curl-in-build).
- [ ] `bin/setup` and the generated README document `docker compose up`
      as the production-shaped local run.
- [ ] `cumulus new` template test (two-way tree test from #54) covers the
      new files; `CUMULUS_GENERATOR_BUILD=1` still passes.

## Tests
Generator tests (tree + build). A `bin/check-docker` script (opt-in, not
part of `bin/check`) that runs the build + compose + curl sequence; the
M1 demo (27) calls it.

## Out of scope
Kamal, TLS termination, a reverse proxy, log shipping, multi-arch images,
`--workers` (M3), image variants storage (M5). Deploying to a real host —
that is the demo (27), with whatever host the user chooses.
