---
name: cumulus-asset-pipeline-probes
description: How PR #155 (issue #116, ADR 0011 asset digest / manifest / AssetMiddleware / context.assetPath) was reviewed — what to re-check on #117 (importmap) and #119 (Dockerfile): the generated Dockerfile boot regression, the dev-output.md doc contract, the loading-counter blind spot, and the cheap verification recipe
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

Related: [[cumulus-controller-bridge-review]], [[cumulus-generator-probes]],
[[cumulus-doc-contract-review]], [[cumulus-review-workflow]].
