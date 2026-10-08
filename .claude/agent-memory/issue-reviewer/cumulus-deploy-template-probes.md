---
name: cumulus-deploy-template-probes
description: How PR #160 (issue #119, generated Dockerfile/compose/entrypoint, /up health, ADR 0019) was verified — bin/check-docker is the cheap end-to-end proof (2 min cached), Dockerfile idiom probes, the --build-context sibling-named-`cumulus` trap, image-size accounting (containerd compressed size for non-native platforms), Linux container recipe with the OOM/-j trap
metadata:
  type: project
---

PR #160 (issue #119, 2026-10-08) was clean: no Blocking. Three Should-fixes,
all about the PR body / README rather than code: non-comparable image
sizes, the `--build-context` sibling-name constraint, and the never-built
default (git-pinned) flavour.

**Why these probes, and what they cost:**

- **`bin/check-docker` is the whole criteria 1–4 proof and is cheap once
  layers are cached** (2:08 here with the implementer's layers, on
  `CUMULUS_DOCKER_PORT=18080` to dodge a local 8080). It waits politely on
  the SwiftPM `.build` lock if a `swift test` is running. `CUMULUS_DOCKER_KEEP=1`
  keeps the scratch app but the image is `rmi`'d; rebuild it from the kept
  dir (cached, seconds) to run `docker history` / `ls -la` on it, then
  `rm -rf` the kept dir yourself.
- **Dockerfile idiom probe (~30 s, `ubuntu:noble`)**: `FROM scratch AS
  cumulus` + `COPY --from=cumulus / /cumulus` with no `--build-context`
  yields an empty dir, not an error; a named context honours *its own*
  `.dockerignore` (so the root `.dockerignore` really drops `Tests/`, and
  SwiftPM loads a dependency graph without a dependency's `Tests/` —
  checked with `swift package show-dependencies` on a `cumulus new --path`
  app against a trimmed `git archive`). `sha256sum -c -` with a wrong sum
  exits 1; verify the pinned sums against the release `sha256sums.txt`
  with one curl, never the binary.
- **`--path` + `--build-context` only works when the checkout is a sibling
  named `cumulus`**: `cumulus new --path` writes a relative `path:` and the
  Dockerfile copies the context to a fixed `/cumulus`. `bin/check-docker`
  names its scratch dirs `cumulus`/`hello`, so it cannot see this. Generate
  against a differently named dir to reproduce (`path: "../c119"`).
- **Image size accounting**: the arm64 image is ~100 MB base + 13 MB apt +
  a 193 MB unstripped static `App`. An emulated `linux/amd64` image that
  Docker Desktop never unpacked reports *compressed* content size
  (95 MB), so "arm64 410 / amd64 95" is not a real gap. Ask for `docker
  save | wc -c` or a native-host number when sizes are an AC.
- **Linux container recipe trap**: a cold `swift build --build-tests` in
  `swift:6.2-noble` with default `-j` on this Docker Desktop died silently
  around 2300/2551 compiles (no error line, no "Build complete") — looked
  like the OOM killer. Rerun with `-j 3` on the same `/scratch` finished
  in 45 s. Pipe the build to a file and grep "Build complete" before
  trusting `--skip-build` output; the `xctest doesn't exist` error means
  the build never finished.
- **Empty `MONGO_URL` counts as unset** (`DatabaseURL.resolve`), so
  `docker run -e MONGO_URL=` is a valid "missing" probe and the script's
  grep for the #103 message is sound.
- Vapor's `ServeCommand` installs SIGTERM/SIGINT sources, so `exec "$@"`
  making `App` PID 1 is fine; the only unhandled window is during the
  short `./App db prepare` child.

**How to apply:** on any PR touching the generated Dockerfile, compose or
entrypoint (M5 Kamal, #127 demo), run `bin/check-docker` first, then the
idiom probe for any new `COPY --from` / `USER` / `ADD --checksum` line, and
re-check the sibling-name constraint if the `--build-context` mechanism is
still the `--path` story. Related: [[cumulus-generator-probes]],
[[cumulus-asset-pipeline-probes]], [[cumulus-database-boot-probes]],
[[cumulus-review-workflow]].
