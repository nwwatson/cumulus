---
name: cumulus-hotwire-vendoring-and-docker-facts
description: Verified facts for planning anything that vendors JS into the `cumulus new` template or downloads a binary in the generated Dockerfile — which Turbo/Stimulus versions the Prose gems bundle, the jsDelivr URL forms that work (npm auto-minify, gh gem files byte-identical), what to strip, that the swift:6.2-noble image has no curl/wget/python3 so `ADD --chmod` + `${TARGETARCH/amd64/x64}` is the download form, Tailwind release asset names, and the rbenv gem path (installed versions lag Prose's lockfile)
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
