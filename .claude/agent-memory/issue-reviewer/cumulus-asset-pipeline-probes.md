---
name: cumulus-asset-pipeline-probes
description: How PRs #155 (#116 digest/manifest/assetPath) and #157 (#117 importmap, vendored Hotwire, Tailwind release build) were reviewed — what to re-check on #119 (Dockerfile) and any vendored-JS bump: Mongo-up gated run, vendored-file provenance recipe, Linux container of the new suites, Docker-daemon stall trap, dev-output.md doc contract, loading-counter blind spot
metadata:
  type: project
---

PR #155 (issue #116, 2026-10-07) was clean on the acceptance criteria: no
Blocking. Verification that was cheap and sufficient (no mutant loop
needed — the tests hit a real temp filesystem and a real Vapor app):

- `python3` FNV-1a 64 one-liner against the pinned vectors (`""`, `"a"`,
  `"foobar"`, `"10"` with leading zero) — all matched.
- `grep -rn '^import' Sources/CumulusView` must print nothing (AC
  "imports nothing"); `Sources/CumulusAssets` must be Foundation-only.
- `swift build --build-tests` then `swift test --skip-build --filter
  'Asset|RenderContext|RenderedTests|Fixture|Tailwind|FileSnapshot|NewCommand'`
  (~4 s after build); gated run `CUMULUS_GENERATOR_BUILD=1 swift test
  --skip-build --filter CumulusCLITests` separately in the background.
- `grep -rn 'public/tailwind.css'` outside `.build`/`docs/plans` — the
  Tailwind output moved to `app/assets/builds/`, and `docs/cli/dev-output.md`
  is a *doc contract* for `cumulus dev` lines (its "no tailwindcss binary …
  build <outputPath>" row is "contract by doc, not by test"), so any change
  to `Tailwind.outputPath` must update that file. #155 missed it.

**Why these two Should-fixes recur on asset PRs:**

- **Production now refuses to boot without `public/assets/.manifest.json`**
  (`AssetBootHandler.didBoot`, all commands except `assets`). The generated
  `Sources/cumulus/AppTemplate/Dockerfile` still runs `serve --env
  production` with no `RUN .build/release/App assets build`, so a
  `cumulus new` image stopped booting the moment #155 merged. ADR 0011 hands
  the Dockerfile to #119, so it is Should Fix, not Blocking — but check
  #119 adds the RUN line *before* `COPY --from=build /build/public`.
- **The "loaded once" counter (`app.assets.manifestLoads`) counts
  `didBoot` runs, not `AssetManifest.read` calls.** A per-request read added
  to `Assets.renderContext` or `AssetMiddleware` would not trip
  `manifestLoadedOnce`. The AC asked for exactly a loading counter, so
  grade met and say the blind spot plainly; #117's importmap boot check
  should hang its own counter on the same `AssetState`.

Other facts verified for #117/#119: `Environment.detect` strips `--env`
wherever it appears (Dockerfile puts it after `serve`), and
`environment.arguments` keeps the executable while
`environment.commandInput.arguments` drops it — `AssetBootHandler
.isAssetsCommand` uses `dropFirst().first` on the former. `app.assets`
is a flat `Application` extension per the ADR, not under `app.cumulus`
(#103); the PR body raises the namespace question — leave it to a
follow-up ADR, do not nit it.

**Round 2 (2354c19, clean, 2026-10-07) — both Should-fixes closed by
ADR 0018, not by #119.** `App assets build` cannot run in a Docker build
stage while the generated `configure` calls `connect()` first, so the
no-arg `connect()` became `Database?` and returns `nil` when
`AssetBootHandler.isAssetsCommand(environment.arguments)` (now `package`).
Facts worth keeping:

- **The "cannot be tricked" check is positional**: `dropFirst().first ==
  "assets"`, so `serve --foo assets` is not exempt. Vapor strips both
  `--env` (EnvironmentSignature) and `--log` (`LogSignature(from:
  &environment.commandInput)` — the `commandInput` setter writes back to
  `arguments`) before `configure`, so `App --log debug assets build` still
  matches. The `isAssetsCommandTable` test has **no row with `assets` in a
  non-command position**, so a `contains("assets")` mutant survives; ask
  for `["App", "serve", "assets"]` on the next touch.
- **`connect(to:)` "never skips" is stated by the ADR and untested**: every
  `connect(to:)` test runs under xctest args, so adding the predicate there
  trips nothing. Low risk; a gated test under `["App","assets","build"]`
  would pin it.
- The `connect(variables:)` seam is `internal` on a public struct and
  reached via `@testable import`; `withProductionApp` builds
  `Application.make(Environment(name: "production", arguments:))` because
  `Environment.production`'s default arguments are the runner's.
- **Refused-port recipe still works**: `CUMULUS_TEST_MONGO_URL=mongodb://
  localhost:1/cumulus_test swift test --skip-build --filter
  'DatabaseTests|isAssetsCommand|dockerfileBuildsAssets|AssetsCommandTests'`
  — 5 gated skips, the three ADR 0018 cases pass in < 10 ms.
- **zsh trap:** `cat .gitignore; ls -a dir | grep -i docker` in one batch
  made `Dockerfile` look like a `.gitignore` line. Separate the outputs
  (`echo '-----'`) before reading a false positive as a regression.
- PR-body follow-up "`app.assets` vs `app.cumulus.assets` ADR" was still
  unfiled at round 2 (`gh issue list` shows only #116/#119/#127 for assets);
  filed as #156 before #117.

**#117 / PR #157 (clean, 2026-10-08) — importmap, vendored Hotwire,
Tailwind release build.** No Blocking. What closed the PR's disclosed gaps
cheaply, and what to redo on the next asset/vendoring PR:

- **Check Mongo yourself before accepting "generated tests did not run".**
  `nc -z localhost 27017` was up here though the implementer said down;
  the gated `CUMULUS_GENERATOR_BUILD=1 … --filter CumulusCLITests` run
  (220 s) then executes the generated app's own `swift test`, which is the
  only place the headless "every pin served + javascript content type"
  check lives. Exit 0 is the whole signal — nested output prints only on
  failure.
- **Vendored-JS provenance recipe (~10 s, network):** curl the README's
  three URLs into the scratchpad, apply its strip steps with `python3 -I`
  (regex-strip the leading `/** Minified by jsDelivr */` block and the
  trailing `//# sourceMappingURL` line; drop stimulus' three `//= link`
  lines), byte-compare. #157 matched modulo a trailing newline the README
  does not mention (nit). `stimulus-loading.js` is `cmp`-identical to the
  gh URL. The ADR 0011 "versions recorded in the ADR" AC wording is
  satisfied by decision 5's own sentence delegating the patch version to
  `vendor/javascript/README.md` — do not ask for an ADR edit.
- **Linux container for the new suites:** `git archive HEAD | tar -x` into
  the scratchpad, `docker run … swift:6.2-noble swift test --filter
  'TailwindTests|AssetBuildTests|ImportmapTests|…'` — 458 s build, 46
  tests; covers `Tailwind.build`'s `runToCompletion` twin (a copy of
  `Sources/cumulus/Subprocess.swift`; the CLI now depends on CumulusAssets
  so the twin could be deduplicated — Should Fix, not Blocking).
- **Docker daemon can stall a probe silently**: another session's `docker
  build` was hung and `docker buildx ls` took > 2 min; my `swift:6.2-noble
  ADD --chmod … ${TARGETARCH/amd64/x64}` probe never finished. Check
  `pgrep -fl 'docker build'` *before* launching, and pipe `--progress=plain`
  to a file rather than `tail` so partial progress is visible. The
  `${var/pattern/replacement}` form needs Dockerfile frontend ≥ 1.7 (Engine
  ≥ 26); `# syntax=docker/dockerfile:1` fetches it. Still unproven end to
  end as of #157 — #119 owns it; the template also has no `.dockerignore`.
- Importmap facts: `pinAll` maps only a top-level `index.js` to the bare
  prefix (importmap-rails strips `/index` at any depth); `HTMLBuffer.text(_:
  SafeHTML)` is the overload that makes `{ context.importmapTags }` render
  raw, so a probe template calling `buffer.text(context.importmapTags)` is
  the same path codegen takes.

Related: [[cumulus-controller-bridge-review]], [[cumulus-generator-probes]],
[[cumulus-doc-contract-review]], [[cumulus-review-workflow]],
[[cumulus-database-boot-probes]].
