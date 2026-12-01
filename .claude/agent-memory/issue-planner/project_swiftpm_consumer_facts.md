---
name: cumulus-swiftpm-consumer-facts
description: Verified SwiftPM facts for anything that ships resources in the CLI, generates an app Package.swift, consumes cumulus as a path dependency, or spawns a nested swift build from a test — Bundle.module on executables (both platforms), dotfile survival, sources:/path: limits, the name: requirement on path deps, swiftbuild html warnings, cold consumer-build timing, SE-0480 warnings-as-errors semantics (per-target; path deps keep the flag), the /private/tmp flat-tree generator gotcha
metadata:
  type: project
---

Verified 2026-09-18 (Swift 6.4 / Xcode 26 on macOS; `swift:6.2-noble` in
Docker for Linux). Re-verify on a new toolchain before citing as current.

**Resources on an `executableTarget` (`resources: [.copy("Dir")]`):**
- `Bundle.module` resolves from `swift run`, from a test target that
  `@testable import`s the executable module, and from the built binary
  copied elsewhere *on the same machine* (accessor falls back to the
  build-dir path compiled in) — macOS and Linux alike. A binary moved to a
  machine without that `.build` would `fatalError`; wrap the lookup in a
  typed error.
- Dotfiles (`.gitignore`), dot-dirs (`.github/`), `.keep` files and
  **empty directories** all survive the copy. No `_gitignore` rename
  scheme needed.
- `.swift` (and a file literally named `Package.swift`) inside the copied
  directory are resources — not compiled, no "unhandled" warning — but
  `swift format lint --recursive Sources` **does** lint them. Template
  Swift must be lint-clean; keep placeholders inside string literals so
  the file stays parseable.
- A nested `.gitignore` under `Sources/` is a live ignore file for that
  subtree in the framework repo — keep its patterns inert.

**Generated-app / consumer package shape:**
- `.package(name: "cumulus", path: …)` — the `name:` is required whenever
  the checkout directory is not literally `cumulus` (worktrees are named
  `issue-N-xxxx`); without it `package: "cumulus"` product references fail
  with an unhelpful SwiftPM error.
- `sources:` entries cannot leave the target `path:` — `"../config"` is
  **silently ignored** (symbols just go missing). A root-level Swift dir
  outside the target directory is impossible without a second target.
- `path: "."` + `exclude:` list builds clean but SwiftPM warns "found N
  file(s) which are unhandled" for **every** root file not listed (any
  extension, `.md` included; dotfiles are ignored). Chronic for an app that
  adds root files.
- `path: "."` + explicit `sources: ["app", "config"]` makes macOS
  swiftbuild print `no rule to process file '….html'` per template per
  build (native/Linux not checked) and still warns about `Tests/*.swift`.
  Default discovery (`path: "app"`, no `sources:`) with the plugin attached
  is warning-free; `.css`/other non-template files under the target need
  `exclude:`.
- Plugin discovery found `app/views/**` under `path: "app"` exactly as
  `Plugins/CumulusTemplatePlugin` documents (first `views` dir under the
  target dir).
- Cold `swift build --build-tests` of a one-page consumer app against a
  local cumulus path (Vapor + MongoKitten + cumulus + plugin): **2 min 38 s
  wall on an M-series Mac**; expect ~3–5× on GitHub runners. Size CI jobs
  for it separately.
- The repo has **no git tags**; a non-path dependency must pin
  `branch: "master"` (`https://github.com/nwwatson/cumulus.git`).
- Codegen'd templates `import CumulusView`; controllers need `CumulusCore`
  + `Vapor` explicitly (no re-export). The `Cumulus` umbrella product plus
  `.product(name: "Vapor", package: "vapor")` with the same `from:` string
  as cumulus's own `Package.swift` resolves cleanly.

**Vapor's `app.directory.publicDirectory` is `<workingDirectory>/Public/`
— capital P** (`DirectoryConfiguration.swift`, hard-coded). The generated
app's convention is Rails' lowercase `public/`; the two only agree on
case-insensitive APFS. Anything serving static files from a generated app
must spell `app.directory.workingDirectory + "public/"` (always
slash-terminated), and any plan touching static files must include a
Linux-run assertion (a `GET /robots.txt` case in the generated `AppTests`
is the #12 precedent) — macOS cannot catch this class of bug. Found by the
PR #53 review, 2026-09-18.

**Nested builds from tests:** a Swift Testing case spawning
`/usr/bin/env swift build --package-path <dir>` via `Process` with the
inherited environment succeeds under `swift test` on macOS. Linux not
probed as of this writing (#12's CI job is the first check).

**Why:** #12 planning burned ~40 minutes establishing these by scratch
packages; #13 (`cumulus dev`), #26 (rebuild baseline), the M1/M2
generators and the Prose port's `Package.swift` all sit on the same facts.

**How to apply:** Cite when planning any `area:cli` generator, any test
that builds a generated package, any change to what `cumulus new` emits,
or a `Package.swift` for a consumer app. Related:
[[cumulus-build-plugin-facts]], [[cumulus-fixture-and-test-facts]].

**Tools-version bump probe (verified 2026-09-21):** editing the repo's
`swift-tools-version` from 6.1 to 6.2 changes only the `toolsVersion`
line of `swift package dump-package` on Swift 6.4 and inside
`swift:6.2-noble` (the 6.2 encoder additionally omits a null
`defaultLocalization` key — cosmetic), and `swift package resolve`
leaves `Package.resolved` byte-identical. `swiftLanguageVersions` is
null at both (default Swift 6 mode). Cheap way to probe a manifest
change without a build: `git archive HEAD | tar -x -C <scratch>`, edit,
`swift package dump-package`, diff. 6.2 unlocks `treatAllWarnings(as:)`
(SE-0480) and `defaultIsolation` (SE-0466); adopting either is a policy
decision, not a side effect of the bump.

**SE-0480 `treatAllWarnings(as: .error)` (verified 2026-09-23, Swift 6.4
swiftbuild + 6.2.4 native):** per-target only — `Package.init` has no
`swiftSettings`, and `.plugin(...)` rejects the parameter (`extra
argument 'swiftSettings' in call`); the idiom is one top-level `let`
array applied to every other target. Both toolchains turn a warning into
`error:`. SwiftPM strips the flag and passes `-suppress-warnings` for
**remote** deps (Vapor et al.) **but not for `.package(path:)` deps**:
a `--path` consumer app compiles cumulus's targets with
`-warnings-as-errors` intact (a planted warning in CumulusCore failed the
app's build); the app's own targets get neither flag. Any plan that adds
a warning-producing construct to cumulus must remember the port builds
cumulus too. SE-0480's text says `-Xswiftc -suppress-warnings` then
errors ("conflicting options") — stated, not probed.

**Foundation symlink facts (probed 2026-09-24 on Swift 6.4/macOS 26 and
`swift:6.2-noble`, while planning #84 — the `/private/tmp` flat-tree
bug; check whether #84 has landed before working around it):**
- Darwin `FileManager.enumerator(at:)` yields entries **realpath-resolved**
  whenever any *ancestor* of the root is a symlink (`/tmp`, `/var/folders`,
  a generic `link → real`); Linux corelibs yields them under the root
  spelling as given. So string-prefix tests against an unresolved root
  break on macOS only.
- Darwin `URL.resolvingSymlinksInPath()` **and** `standardizedFileURL`
  *strip* `/private` (`/private/tmp/x` → `/tmp/x`); they never add it.
  `realpath(3)` adds it on both spellings, on both platforms — it is the
  only canonicaliser that makes both sides agree; `AppGenerator` already
  wraps it (`canonicalPath`).
- `enumerator(at:)` on a root whose **leaf** is a symlink yields **zero
  entries** on both platforms — never build a test root that way.
- `enumerator(atPath:)` yields relative strings directly (both platforms).
- Until #84 lands, consumer probes from `/private/tmp` must hand-copy
  `Sources/cumulus/AppTemplate` and `sed` `__APP_NAME__`/`__CUMULUS_PATH__`
  rather than run the binary; the bug cannot be reproduced from a
  worktree under `/Users` — use a `git archive` copy under `/private/tmp`.

**`.copy` resource directories take the working tree, junk included
(probed 2026-11-30, Swift 6.4.2 macOS swiftbuild + `--build-system native`,
and 6.2.4 in `swift:6.2-noble`):**
- Target `exclude:` paths that point *inside* a `.copy("Dir")` directory
  have **no effect** on any of the three — `.build/`, `.swiftpm/` still
  reach the bundle. There is no bundle-time exclusion short of a per-file
  resource list; filter where the bundle is read.
- macOS swiftbuild **strips `.DS_Store`** from copied resources (with or
  without `exclude:`); native and Linux copy it. A `.DS_Store` repro via
  the built binary shows nothing on default macOS — plant in a
  `FileManager.copyItem` copy instead (it keeps dot-entries, both
  platforms).
- `enumerator(at:)` + `skipDescendants()` prunes a subtree on both
  platforms.
- `AppGenerator.generate()` had no template-root seam before #142; any
  test that needs a doctored template goes through the root-taking
  overload that issue adds (check it landed).
- Piping a tree into a container with macOS `tar` adds AppleDouble `._*`
  files unless `COPYFILE_DISABLE=1` is set — they show up as extra
  template entries and fail the two-way tree test.
- "Generates the tree" fails on any checkout with untracked files in
  `Sources/cumulus/AppTemplate` — a useful tripwire, and a reason a
  developer-machine failure there is usually local junk, not a regression.
