---
name: cumulus-generator-probes
description: How to verify `cumulus new` / generated-app PRs (#12 and the M1/M2 `cumulus generate` family) — the Linux Docker recipe for the CLI suite, the macOS-only blind spot (case-insensitive APFS hides `Public/` vs `public/`), what PR #53 got right, and what is still owed on the generated Dockerfile
metadata:
  type: project
---

PR #53 (issue #12, `cumulus new`) was clean (merged-ready after round 2, 29522ab) except for one bug, since fixed, the local
macOS gate structurally cannot see: the generated `configure.swift` used
`app.directory.publicDirectory` (Vapor hard-codes `<cwd>/Public/`) while
the tree ships lowercase `public/`. Case-insensitive APFS made it pass;
on Linux every static file 404s.

**Why:** generator output is judged on the platform the Dockerfile
targets, not the one the implementer runs; anything path-cased, symlinked
or filesystem-specific in generated code needs a Linux run or a source
read of the Vapor default it relies on.

**How to apply on any `area:cli` generator PR:**

- Run the generated tree's test on Linux yourself; CI may not have (#53
  shipped under a billing block). Recipe: `docker run --rm --platform
  linux/arm64 -v "$PWD":/src -v "$S/linux-build":/scratch -w /src
  swift:6.2-noble bash -c 'swift build --scratch-path /scratch
  --build-tests && CUMULUS_GENERATOR_BUILD=1 swift test --scratch-path
  /scratch --skip-build --filter CumulusCLITests'` — ~4m41s wall for the
  whole CLI suite including the nested Vapor build (259 s for the gated
  case). `#filePath` becomes `/src/Tests/…` so the `--path` climb from
  `/tmp/cumulus-new-<uuid>/hello` is `../../../src` and works.
- **Docker Desktop bind mounts from macOS are case-insensitive**, so a
  generated app mounted with `-v` proves nothing about `Public/` vs
  `public/`. Native-fs recipe (used on #53 round 2, 4 min): bind-mount
  only the Cumulus checkout at `/src` plus the cached `/scratch`, then
  `swift build --scratch-path /scratch --product cumulus &&
  /scratch/debug/cumulus new /tmp/hello --path /src` — `/tmp/hello` is
  on the container overlay fs. Prove it with `touch public/Probe; ls
  public/probe` (must fail). Run `swift test`, then `sed` the line under
  test back to the buggy form and re-run with `--skip-build` after an
  incremental build (~10 s) to get the negative. The gated CLI test's
  `/tmp/cumulus-new-<uuid>` is native too, so the `generator-linux` CI
  job covers the same path.
- `CChar` is `Int8` on Linux arm64 and x86_64 (probed on 6.2-noble), so a
  `[Int8]` `realpath` buffer under `#if canImport(Glibc)` is fine.
- Also generate through the real CLI (`swift run cumulus new
  <scratch>/hello --path .`) and build that copy with `grep -i warning`;
  the gated test only prints nested output on failure, so SwiftPM
  warnings in the generated package are invisible to it. #53's app built
  with zero warnings in 103 s on macOS.
- Grep every generated file for a Vapor default it leans on
  (`app.directory.*`, `Environment.detect`, `FileMiddleware`) and read
  the default in `.build/checkouts/vapor/`; do not trust the macOS pass.
- Probe the generator's typed-error surface directly with the built
  binary (`$(swift build --show-bin-path)/cumulus new <scratch>/hello
  --path /nowhere/x`, `--path Package.swift`, `--path ../nope`, and a
  `touch`ed destination). Both #53 gaps were closed by PR #77 (#54):
  `cumulusCheckoutMissing` (regular `Package.swift` at `--path`, checked
  in `New.run()` only — `AppGenerator` itself still writes any
  `.path(...)`) and `destinationNotDirectory`. Expect the M1 `cumulus
  generate` family to keep path validation in the command layer.
- Two-way tree test negative: `echo x >
  Sources/cumulus/AppTemplate/app/models/ZZProbe.swift`, run `swift test
  --filter NewCommandTests/generatesTheTree`, expect the symmetric
  difference to name it, `rm` it, confirm `git status` clean.
- The generated Dockerfile is untested by approved decision (M1 verifies
  deployment). Still owed when it is first built: `COPY` through the
  `.build/release` symlink (Vapor's template stages via
  `--show-bin-path`), runtime `ca-certificates tzdata`, and the fact that
  `--path` mode puts the dependency outside the build context.
- The approved trims (no importmap, no vendored JS, no
  `config/environments/*`, `config/` under `app/`) leave the literal
  "scaffolds the tree above" AC partially met; the recommendation was to
  amend the issue text on close, not restore scope. Expect the same
  question on #13 and the M1 generators.

Related: [[cumulus-build-plugin-probes]], [[cumulus-controller-bridge-review]],
[[cumulus-review-workflow]].

**#84 / PR #97 (clean, 2026-09-24) — symlink-spelling probes for the
template walk.** `Bundle.module` reports the resource root via
`standardizedFileURL`, which on Darwin *strips* `/private`, so a checkout
whose path is already spelled `/private/tmp/…` (the session scratchpad
is) still reproduces the flat tree — no need to spell it `/tmp`. Recipe
(cheap, ~3 min cold): `git archive HEAD | tar -x -C $S/c84`, `swift build
--product cumulus`, `.build/debug/cumulus new $S/app --path $S/c84`, `ls
$S/app/app`; then `perl -0pi` the old ternary back into
`relativePath(of:under:)`, rebuild (~10 s incremental) and expect the flat
listing (`.keep` twice, `home.html` at top level). Unit negative: same
perl swap in the worktree, `swift test --filter
'NewCommandTests/(relativizes|returnsNil)'`, `git checkout` the file.
Linux: the `git archive | docker run -i -w /tmp swift:6.2-noble` one-liner
from the plan ran `NewCommandTests` green with the `/private/tmp` case
reporting *skipped*; the enumerator does not resolve symlinks there, so the
portable symlinked-ancestor test is the only Linux coverage. Watch for
`.enabled(if: fileExists("/private/tmp"))`-style gates that test a proxy
instead of the resolution itself.
