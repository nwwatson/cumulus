---
name: cumulus-hotwire-vendoring-and-docker-facts
description: Verified facts for planning anything that vendors JS into the `cumulus new` template, downloads a binary in the generated Dockerfile, or shapes the generated deploy (Dockerfile runtime stage, compose, entrypoint) — Turbo/Stimulus versions, jsDelivr URL forms, swift:6.2-noble has no curl so `ADD --chmod`, per-arch checksum via RUN sha256sum, `--path` apps need the `FROM scratch AS cumulus` + `--build-context` mechanism, ubuntu:noble's stock uid-1000 user, VAPOR_ENV fallback, DriverBoundaryTests covers the template (no driver imports ⇒ ping needs a CumulusData API + ADR)
metadata:
  type: project
---

Verified 2026-10-07 while planning #117 (unauth curl, Docker Desktop on
arm64 with `--platform linux/amd64` for the cross check). Re-probe before a
version bump.

**Versions behind ADR 0011 decision 5:**
- turbo-rails `v2.0.23` (Prose's `Gemfile.lock`) bundles **Turbo 8.0.23**
  (banner of `app/assets/javascripts/turbo.min.js` on that tag). The ADR
  wants the *plain* `@hotwired/turbo` ESM build, not turbo-rails' bundle
  (which inlines the Action Cable stream source).
- stimulus-rails `v1.3.4`'s `stimulus.min.js` was last changed by the
  commit "Bump for Stimulus 3.2.2" (2023-08-07) — the file carries no
  version string, so the commit log is the evidence. Its first three lines
  are Sprockets `//= link` directives; strip them when vendoring.
- Local rbenv gems live at
  `~/.rbenv/versions/4.0.0/lib/ruby/gems/4.0.0/gems/<gem>-<ver>/` and are
  **not** necessarily Prose's versions (turbo-rails 2.0.20 / Turbo 8.0.19
  installed vs 2.0.23 locked) — never copy from the gem without checking.

**jsDelivr URL forms that work:**
- `https://cdn.jsdelivr.net/npm/@hotwired/turbo@8.0.23/dist/turbo.es2017-esm.min.js`
  — jsDelivr minifies on the fly (no `.min` in the npm package); it
  prepends a `/** Minified by jsDelivr … Do NOT use SRI … */` comment and
  appends `//# sourceMappingURL=/sm/<hash>.map`; strip both, keep the
  `/*! Turbo … */` licence banner. 102 249 bytes, UTF-8 (the `©`), no bare
  `import`.
- `https://cdn.jsdelivr.net/gh/hotwired/stimulus-rails@v1.3.4/app/assets/javascripts/{stimulus.min.js,stimulus-loading.js}`
  — byte-identical to the gem files (`cmp`).
- The jsDelivr `data.jsdelivr.com/v1/package/npm/...` listing API returned
  nothing for the flat form; probe the file URL directly with `curl -sIL`.
- GitHub API `releases/tags/v4.1.18` for tailwindcss lists
  `tailwindcss-linux-{x64,arm64}[-musl]`, `tailwindcss-macos-{x64,arm64}`,
  `tailwindcss-windows-x64.exe` — amd64 is spelled **x64**.

**Downloading in the generated Dockerfile:**
- `swift:6.2-noble` has **no curl, wget or python3** (perl only). Use
  Docker's own `ADD`:
  `ARG TAILWINDCSS_VERSION=4.1.18` / `ARG TARGETARCH` /
  `ADD --chmod=755 https://…/v${TAILWINDCSS_VERSION}/tailwindcss-linux-${TARGETARCH/amd64/x64} bin/tailwindcss`.
  Under the template's existing `# syntax=docker/dockerfile:1` the
  `${var/pattern/replacement}` substitution (frontend ≥ 1.7) resolved to
  `x64` under `--platform linux/amd64` and `arm64` natively, and
  `--chmod=755` gave `-rwxr-xr-x`. Put the `ADD` *after* `COPY . .` so a
  developer's local macOS `bin/tailwindcss` cannot shadow it. `ADD
  --checksum=sha256:…` exists for #119's pin.
- Pulling the swift image inside a probe takes minutes; probe Dockerfile
  syntax with `FROM busybox` and a 3 KB URL instead.

**Why:** #117's planning spent its probe budget here; the Dockerfile fact
mattered because #116's amendment had already put `App assets build` in
the image and the Tailwind error became fatal.

**How to apply:** cite for #119 (Dockerfile polish, checksum), for any
vendored-JS bump (`vendor/javascript/README.md` procedure), and for the M4
Turbo Streams / Action Cable JS decision (turbo-rails' bundle is the file
that carries it). Related: [[cumulus-process-and-watch-facts]],
[[cumulus-port-repo-facts]], [[cumulus-issue-overlap]].

**Deploy-shape facts (verified 2026-10-08 while planning #119, Docker
Desktop 29.8.2 arm64, busybox/ubuntu probes — re-probe on a Docker bump):**
- **`--path` apps cannot `docker build` as-is** (`../cumulus` is outside
  the context). Working mechanism: an empty `FROM scratch AS cumulus`
  stage + `COPY --from=cumulus / /cumulus` copies nothing by default and
  the checkout when the caller passes `--build-context cumulus=<dir>`
  (a named context overrides the same-named stage). The named context
  honours *its own* `.dockerignore`. Compose has no CLI flag for named
  contexts — scripts build the tag themselves and `up --no-build` with an
  override file naming `image:`.
- **`ADD --checksum=sha256:${ARG}` expands ARGs and fails on mismatch**,
  but takes one value — per-`TARGETARCH` sums need a one-line `RUN case
  "$TARGETARCH" … | sha256sum -c -` instead (no nested `${}` expansion in
  Dockerfile). `ARG X=.` + `WORKDIR /build/${X}` also works.
- **`ubuntu:noble` ships a stock `ubuntu` user, uid 1000, in `sudo`**;
  `useradd --uid 1000` fails until `userdel ubuntu`. The base has
  `zlib1g`/`libstdc++6` but no `/usr/share/zoneinfo` or `/etc/ssl/certs`
  (install `ca-certificates tzdata` for a static Swift binary, as Vapor's
  template does). Root-owned `COPY` + `USER 1000:1000` makes `public/`
  read-only (probed `touch` → EACCES).
- **Vapor `Environment.detect` falls back to `VAPOR_ENV`** when `--env`
  is absent (`Environment.swift:34–44`) — one `ENV VAPOR_ENV=production`
  makes every `./App …` in the image production.
- **`DriverBoundaryTests` walks `Sources/**` including the template**, so
  generated app code can never `import MongoKitten`; anything the template
  needs from the driver (a ping) must be a CumulusData method — which is
  new API and needs an ADR. Generated deploy files (Dockerfile, compose,
  entrypoint) have no ADR precedent and need none.
- **Prose's `bin/docker-entrypoint` runs `db:prepare` only when the
  command is `./bin/rails server`** (last two args), and
  `Rails::HealthController` does *not* touch the database.
- Tailwind `v4.1.18` release `sha256sums.txt` lists linux-x64
  `737becf8…da8dd` and linux-arm64 `7a7702db…ebe8` (fetch the file to
  re-pin; never the binary).
- `NewCommandTests.generatedFilesNeverPassPruneOrForce` is a text scan
  of every generated file for `--prune`/`--force` — READMEs and compose
  files must avoid `--force-recreate` etc.

**Uploads in the runtime image (probed 2026-11-18, Docker 29.8.2,
busybox, for #127):** the template image's `public/` is root-owned and
read-only to uid 1000, so anything that writes `public/uploads/` in the
container (import, seeds) fails with EACCES. Working shape: `RUN install
-d -o 1000 -g 1000 /app/public/uploads` before `USER`, plus a compose
named volume mounted there — an empty named volume inherits the image
directory's ownership (1000:1000), is writable by the app user, persists
across containers, and the rest of `public/` stays read-only. The runtime
image has no `curl`; route checks run from the host against the published
port (as `bin/check-docker` does). Files a command needs at run time
(seed images) must be `COPY`'d into the runtime stage explicitly — it
carries only `App`, `bin/docker-entrypoint` and `public/`.
