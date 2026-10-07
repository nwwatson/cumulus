# Issue #116: Asset digesting: `App assets build`, manifest, far-future cache headers, `context.assetPath(_:)` in RenderContext

## Understanding

Implement the half of ADR 0011 that the record assigns to #116: the
Foundation-only asset pipeline in `CumulusAssets` (digest, load-path scan,
manifest read/write, the build), the Vapor glue in `CumulusCore`
(`app.assets.configure()`, the `/assets/` middleware, the `App assets build`
command, loading the manifest once at boot in production, filling
`RenderContext` in `Rendered.encodeResponse`), the two `RenderContext`
members plus `assetPath(_:)` in `CumulusView`, and the consumers: the
`cumulus new` template and `CumulusFixtures`. Nothing of this exists on
master beyond the FNV seed in `Sources/CumulusAssets/AssetDigest.swift`
(one file, unpadded hex, a "swaps to SHA-256" note) and a `CumulusAssets`
target that currently depends on `CumulusCore` — the edge ADR 0011 flips.

**Branch drift.** `automated/issue-116-implementation-f0d686` is 3 commits
behind `origin/master` (#154, `cumulus routes`, merged 2026-10-06). This plan
is written against `origin/master`; step 0 is the rebase. Nothing in #154
touches the files below except `Sources/cumulus/AppTemplate/README.md`
(it gained a `cumulus routes` paragraph — rebase cleanly, then edit).

**Interpretations, stated:**

1. **"Loaded once at `serve` start"** is implemented as a Vapor
   `LifecycleHandler.didBoot` that runs when `app.environment ==
   .production`. Verified against the vapor checkout
   (`Application.swift:232–243`): `startup()` calls `asyncBoot()` *before*
   dispatching any command, and `VaporTesting`'s `app.testing()` calls the
   sync `boot()` (`TestingApplicationTester.swift:14`) — so the same hook
   fires for `App serve`, for `App db prepare`, and inside tests, and a
   "loading counter" can be asserted without binding a port. Because boot
   precedes dispatch, the handler cannot otherwise know which command is
   running; ADR 0011's table says the manifest is "required when `serve`
   starts; `App assets build` runs in any environment", so the handler
   **skips the load when the invocation is the `assets` command** (read
   from `app.environment.commandInput.arguments`, which `Environment.detect`
   has already stripped `--env` from). Otherwise production + missing
   manifest throws at boot, and the server does not start. Every other
   environment ignores the manifest even when present (ADR decision 3).
2. **Manifest value shape.** ADR 0011 says the manifest "maps logical path
   → served path" and Propshaft's file maps `"app.css": "app-<d>.css"`. This
   plan follows Propshaft in the file (`"tailwind.css":
   "tailwind-<digest>.css"`, relative to `public/assets/`) and builds the
   `RenderContext.assetPaths` values as full paths (`/assets/tailwind-<d>.css`)
   once, at load. One file format, one lookup at render.
3. **"Other `public/` files carry the short max-age the ADR chose"** — the
   ADR chose `no-cache` (decision 3's table and the "Un-digested `public/`
   files get `no-cache`" paragraph). It is produced by Vapor's own
   `FileMiddleware(publicDirectory:cachePolicy: .noCache)`
   (`FileMiddleware.swift:211`, emits `Cache-Control: no-cache`), configured
   by the *app's* `configure` (the template), not by Cumulus. The repo's
   test pins that Vapor behaviour; the generated `AppTests` pins the
   template's wiring.
4. **`cumulus dev` "keeps working with the un-digested development path"**
   requires moving Tailwind's watch output from `public/tailwind.css` to
   `app/assets/builds/tailwind.css` (ADR decision 3 and Consequences:
   "`Dev/Tailwind.swift`'s output path … change with it"). `public/` is not
   a load path, so a layout that says `context.assetPath("tailwind.css")`
   (→ `/assets/tailwind.css` in development) is served by the asset
   middleware only from a load path. This is the one `Dev/` change in scope;
   `Tailwind.locate` moving into `CumulusAssets` and the `--minify` release
   build stay with #117.
5. **`importmapTags` lands now, empty.** The issue says "exactly the
   members ADR 0011 named"; decision 1 names two stored `let`s
   (`assetPaths`, `importmapTags`) and one method. Landing both now means
   #117 never reopens `CumulusView` or the `RenderContext.init` signature.
   `app.assets.configure()` takes no `importmap:` argument yet and does not
   throw; #117 adds the parameter (and the `try`).
6. **`app.assets`, not `app.cumulus.assets`.** ADR 0011's accepted surface
   is `app.assets.configure(...)`. The `app.cumulus` namespace (#103,
   `Cumulus.swift`) was created the day after the ADR was accepted. Settled
   ADRs are not relitigated silently: implement `app.assets` as written and
   call the namespace tension out in the PR body (see Risks) so a reviewer
   can decide whether an `extends 0011` record should move it later.

## Milestone

M1 (PRD §5). Prose need: the production-shaped deploy (#119) must serve
`tailwind.css` and, after #117, the vendored Turbo/Stimulus and controller
files under content-hashed URLs with `immutable` caching —
`app/views/layouts/application.html.erb:38–39`'s `stylesheet_link_tag :app,
"data-turbo-track": "reload"` in Prose; four stylesheets
(`tailwind.css`, `application.css`, `syntax_highlight.css`, `actiontext.css`)
the port's layout (#123) will reference through `context.assetPath`. Rails
analogue: Propshaft (`asset_path`, `assets:precompile`, `.manifest.json`).

## ADR Coverage

**ADR 0011** (`docs/adr/0011-assets-importmap-and-render-context-paths.md`,
accepted 2026-09-24) covers every app-developer-facing surface this issue
adds: `RenderContext.assetPath(_:)` and the two stored members (decision 1),
FNV-1a 64 with a pinned vector (decision 2), the manifest name and location,
`App assets build` as a command in the app binary, the load paths, the
`/assets/` middleware and its two cache policies, the two 404 messages
(decision 3), the dependency flip `CumulusCore → CumulusAssets →
CumulusView` ("The dependency graph changes"), and `app.assets.configure`.
No `/design-api` needed. Nothing here is outside the record; where the
record is silent (manifest value shape, the exact console lines) this plan
chooses and says so, and none of those choices is template-visible API.

## Files to Touch

### Package manifest
- `Package.swift` — flip `CumulusAssets`' dependency to `["CumulusView"]`;
  add `"CumulusAssets"` to `CumulusCore`'s dependencies; add a new
  `.testTarget(name: "CumulusAssetsTests", dependencies: ["CumulusAssets"],
  swiftSettings: strictWarnings)`; add `"CumulusAssets"` to
  `CumulusCoreTests`' dependencies (its tests call `AssetBuild` to seed a
  temp root). Update the `CumulusView` comment if it names the old edge
  (it does not today — leave it).

### CumulusView (depends on nothing — stays that way)
- `Sources/CumulusView/RenderContext.swift` — add `let assetPaths:
  [String: String]` (internal), `public let importmapTags: SafeHTML`,
  `public init(assetPaths: [String: String] = [:], importmapTags: SafeHTML =
  SafeHTML(trusted: ""))`, and `public func assetPath(_ logicalPath: String)
  -> String { assetPaths[logicalPath] ?? "/assets/" + logicalPath }`. Doc
  comments per ADR 0011 decision 1, each naming M1 and the ADR. Rewrite the
  type doc: drop "It is empty, and that is the M0 answer" and the "land in
  #116" clause of the growth-policy bullet (they landed); keep the fence
  text and the M2 candidates.

### CumulusAssets (Foundation + CumulusView only; no Vapor import anywhere)
- `Sources/CumulusAssets/AssetDigest.swift` — zero-pad `fingerprint` to 16
  hex characters (ADR decision 2 says "16 hex characters"; today
  `String(hash, radix: 16)` drops leading zeros for 1/16 of inputs). Replace
  the SHA-256 note with a pointer to ADR 0011 decision 2 ("a cache-buster;
  no security property depends on it"). Make `fingerprintedName` operate on
  the last path component only, so `controllers/toc_controller.js` →
  `controllers/toc_controller-<d>.js` and a dotted directory name cannot
  be mistaken for an extension.
- `Sources/CumulusAssets/AssetLoadPaths.swift` (new) — `public struct
  AssetLoadPath: Sendable, Equatable { public let relativePath: String;
  public let url: URL }` and `public enum AssetLoadPaths { public static
  func roots(in appRoot: URL) -> [AssetLoadPath] }`: every immediate
  subdirectory of `app/assets` except `tailwind` (sorted by name), then
  `app/javascript`, then `vendor/javascript`; only directories that exist.
  Hidden entries (leading `.`) are never roots. Rails analogue: Propshaft
  load paths.
- `Sources/CumulusAssets/AssetScan.swift` (new) — `public struct AssetFile:
  Sendable, Equatable { logicalPath: String; url: URL; loadPath:
  AssetLoadPath }` and `public enum AssetScan { public static func scan(_
  appRoot: URL) throws -> [AssetFile] }`: Foundation
  `enumerator(atPath:)` walk of each root (relative strings — see the
  Darwin realpath caveat in Risks), regular files only, skipping any path
  component that starts with `.` (`.keep`, `.DS_Store`), result sorted by
  `logicalPath`. Two files with one logical path throw
  `AssetError.duplicateLogicalPath(logicalPath:first:second:)` naming both
  app-relative paths (ADR decision 2 step 2).
- `Sources/CumulusAssets/AssetManifest.swift` (new) — `public struct
  AssetManifest: Sendable, Equatable, Codable { public var entries: [String:
  String] }` (logical path → served name relative to `public/assets/`),
  `public static let fileName = ".manifest.json"`, `public static let
  directory = "public/assets"`, `static func read(from url: URL) throws ->
  AssetManifest` (missing file → `AssetError.manifestMissing(path:)`; bad
  JSON → `AssetError.manifestUnreadable(path:underlying:)`), `func write(to
  url: URL) throws` using `JSONEncoder` with `[.sortedKeys, .prettyPrinted]`
  so the bytes are stable (ADR: "keys sorted so the output is stable"), and
  `public func servedPaths() -> [String: String]` mapping each key to
  `"/assets/" + value` (what `RenderContext.assetPaths` holds).
- `Sources/CumulusAssets/AssetBuild.swift` (new) — `public enum AssetBuild
  { public static func run(appRoot: URL) throws -> Report }` and `public
  struct Report: Sendable, Equatable { written: [String]; pruned: [String];
  manifestWritten: Bool; assetCount: Int; public var lines: [String] }`.
  Order is ADR decision 2 steps 2–5 (step 1, Tailwind, is #117): scan;
  compute `<stem>-<digest>.<ext>` per file (digest of the file bytes);
  create `public/assets/` (and nested dirs); write each digested file not
  already present; delete every regular file under `public/assets/` that is
  neither a value of the new manifest nor `.manifest.json`; write the
  manifest only if it differs from the one on disk (compare decoded
  `entries`, so a hand-reformatted file is not a change). `lines` are the
  console output: one `wrote public/assets/<served>` per written file, one
  `pruned public/assets/<served>` per deleted file, then exactly one
  summary — `assets: <n> files, manifest written` when anything changed or
  `assets: <n> files, up to date — nothing written` when nothing did.
- `Sources/CumulusAssets/AssetError.swift` (new) — `public enum AssetError:
  Error, Equatable, CustomStringConvertible` with
  `duplicateLogicalPath(logicalPath:first:second:)`,
  `manifestMissing(path:)` (description: `no asset manifest at <path> — run
  App assets build`), `manifestUnreadable(path:reason:)`. Typed errors, no
  strings thrown.

### CumulusCore (the Vapor glue; ADR "dependency graph changes")
- `Sources/CumulusCore/Assets/Application+Assets.swift` (new) — `extension
  Application { public var assets: Assets { Assets(application: self) };
  public struct Assets: Sendable { public let application: Application;
  public func configure() } }`. `configure()` is idempotent (a storage flag;
  a second call returns): it appends `AssetMiddleware` to
  `application.middleware` and registers `AssetBootHandler` with
  `application.lifecycle.use(_:)` and `AssetsCommandGroup` with
  `application.asyncCommands.use(_:as: "assets")`. Internal members for
  tests: `var state: AssetState?` (storage read), `var manifestLoads: Int`,
  and `var renderContext: RenderContext` (`RenderContext(assetPaths:
  state?.paths ?? [:])`). Private `struct AssetState: Sendable { paths:
  [String: String]; servedNames: Set<String>; loads: Int }` behind a
  `StorageKey`, like `RouteTableKey` in `Cumulus+Routes.swift`. Doc comments
  name Rails' Propshaft and ADR 0011.
- `Sources/CumulusCore/Assets/AssetBootHandler.swift` (new) — `struct
  AssetBootHandler: LifecycleHandler` implementing the **sync** `didBoot`
  (the async default forwards to it; `app.testing()` only calls the sync
  path). Logic: `guard application.environment == .production,
  !Self.isAssetsCommand(application.environment.commandInput.arguments)
  else { return }`; read `AssetManifest` from
  `application.directory.workingDirectory + "public/assets/.manifest.json"`
  (throws `AssetError.manifestMissing` — the server does not start);
  store `AssetState(paths: manifest.servedPaths(), servedNames:
  Set(manifest.entries.values), loads: previous + 1)`. `static func
  isAssetsCommand(_ arguments: [String]) -> Bool` is a pure function:
  `arguments.dropFirst().first == "assets"`. Comment why the gate exists
  (boot precedes command dispatch, ADR row "runs in any environment").
- `Sources/CumulusCore/Assets/AssetMiddleware.swift` (new) — `struct
  AssetMiddleware: AsyncMiddleware`. Path not under `/assets/` → chain.
  Otherwise it owns the response and never falls through (ADR decision 3).
  Name = path after `/assets/`, percent-decoded; empty name, a `..`
  component, or a leading `/` → 404 without a filesystem touch. Production
  (`state != nil`): name in `servedNames` → `req.fileio.asyncStreamFile(at:
  workingDirectory + "public/assets/" + name)` then **set the header as a
  literal string** `Cache-Control: public, max-age=31536000, immutable` via
  `replaceOrAdd(name: .cacheControl, value:)` — do *not* build it with
  `HTTPHeaders.CacheControl(...).serialize()`: that method filters
  `[String: KeyPath]` dictionaries (`HTTPHeaderCacheControl.swift:160–193`),
  so its directive order is per-process random and the pinned string
  would flake. Not in `servedNames` → `req.logger.warning(...)` with
  exactly `asset "<name>" is not in the manifest — run App assets build`
  and a 404 whose `text/plain` body is that message. Development/testing
  (`state == nil`): first `AssetLoadPaths.roots(in:)` root containing a
  regular file at `name` → `asyncStreamFile` (ETag + 304 for free) with
  `response.headers.cacheControl = .init(noCache: true)` (single directive,
  so order cannot vary); none → warning + 404 with exactly `asset "<name>"
  not found in any asset load path (searched: <relativePath>, …)` or, when
  no root exists, `… (searched: none — no app/assets/*, app/javascript or
  vendor/javascript directory under <workingDirectory>)`. Reads
  `application.directory.workingDirectory` per request (it is a stored
  value; no scan is cached — ADR: development must see edits).
- `Sources/CumulusCore/Assets/AssetsCommand.swift` (new) — `struct
  AssetsCommandGroup: AsyncCommandGroup { commands = ["build":
  AssetsBuildCommand()]; help }` and `struct AssetsBuildCommand:
  AsyncCommand { Signature = empty; run: let report = try
  AssetBuild.run(appRoot: URL(fileURLWithPath:
  context.application.directory.workingDirectory)); report.lines.forEach {
  context.console.print($0) } }`. Rails analogue `bin/rails
  assets:precompile` in the doc comment. Follow `RouteTableCommand.swift`'s
  shape; name it `AssetsBuildCommand` (Vapor exports nothing by that name,
  but keep the distinct-name rule from #114).
- `Sources/CumulusCore/Rendered.swift` — `page.render(into: &buffer,
  context: request.application.assets.renderContext)`; update the type doc
  ("M0 builds the empty `RenderContext()`; M1 asset paths …" → "M1 fills
  the asset paths from `app.assets` here (ADR 0011); M2 CSRF/flash …").
  Behaviour when `configure()` was never called: `renderContext` is the
  empty context, so every existing test keeps passing.

### CLI (`cumulus dev` keeps working)
- `Sources/cumulus/Dev/Tailwind.swift` — `outputPath =
  "app/assets/builds/tailwind.css"`; doc comment: the layout links it as
  `context.assetPath("tailwind.css")` and the asset middleware serves
  `app/assets/builds/` as a load path; the generated `.gitignore` ignores
  the file. Nothing else in `Dev/` references the path (`DevRunner.swift`
  goes through `Tailwind.output(in:)`).
- `Sources/cumulus/Dev/FileSnapshot.swift` — comment only: the `public`
  exclusion's rationale ("Tailwind writes `public/tailwind.css`") becomes
  "`App assets build` writes `public/assets/`"; `app/assets` already covers
  Tailwind's new output, say so.

### `cumulus new` template (`Sources/cumulus/AppTemplate/`)
- `app/views/layouts/application.html` — `<link rel="stylesheet" href={
  context.assetPath("tailwind.css") }>` (probed: the compiler emits
  `buffer.raw("… href=\"")` / `buffer.text(context.assetPath("tailwind.css"))`
  / `buffer.raw("\" …")` for this exact line). `data-turbo-track="reload"`
  is #117's criterion; do not add it here.
- `app/config/configure.swift` — `app.assets.configure()` **before** the
  `FileMiddleware`, which gains `cachePolicy: .noCache`; comment the order
  (the asset middleware must be outer so `/assets/` never reaches
  `FileMiddleware`) and the `no-cache` choice (ADR 0011 decision 3).
- `app/assets/builds/.keep` (new, empty) — Tailwind's output directory
  exists on a fresh checkout, so `cumulus dev` has somewhere to write and
  the load-path scan sees the directory. The scan skips dotfiles, so
  `.keep` is never digested.
- `.gitignore` — replace `public/tailwind.css` with `public/assets/`,
  `app/assets/builds/*` and `!app/assets/builds/.keep` (ADR Consequences).
- `Tests/AppTests/AppTests.swift` — the `/robots.txt` case also asserts
  `response.headers.first(name: .cacheControl) == "no-cache"`; add `GET
  /assets/missing.css is 404` (status only — the message is pinned in
  CumulusCoreTests, and the generated app's test must stay independent of
  framework wording).
- `README.md` — the Tailwind paragraph: output is
  `app/assets/builds/tailwind.css`, served at `/assets/tailwind.css` in
  development; one sentence on `swift run App assets build` writing
  `public/assets/` for production (the Dockerfile step is #119).
- `Dockerfile` — **unchanged** (#119 adds the `assets build` step).

### CumulusFixtures (the dummy app, PRD §3)
- `Sources/CumulusFixtures/views/layouts/public.html` — add `<link
  rel="stylesheet" href={ context.assetPath("fixture.css") }>` inside
  `<head>`.
- `Sources/CumulusFixtures/CumulusFixtures.swift` — `app.assets.configure()`
  after `connect`, before `routes` (mirrors the template).
- `Sources/CumulusFixtures/README.md` — the "One layout" inventory line
  mentions the `assetPath` link and names #116.

### Tests
- `Tests/CumulusAssetsTests/AssetDigestTests.swift` (new target) — vectors.
- `Tests/CumulusAssetsTests/AssetBuildTests.swift` — load paths, scan,
  collision, build, prune, idempotency, manifest stability.
- `Tests/CumulusViewTests/RenderContextTests.swift` (new) — `assetPath`.
- `Tests/CumulusCoreTests/AssetsTests.swift` (new) — middleware headers,
  404 messages, boot behaviour, loading counter, command output.
- `Tests/CumulusCoreTests/RenderedTests.swift` — one case: a template that
  reads `context.assetPath` renders the manifest path through
  `encodeResponse` in production.
- `Tests/CumulusFixturesTests/FixtureTemplateTests.swift` — exact-HTML
  expectation gains the `<link>` line; new case renders `Layouts.Public`
  with `RenderContext(assetPaths: ["fixture.css": "/assets/fixture-0123456789abcdef.css"])`.
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — `GET
  /assets/fixture.css` is 404 in the testing environment (no load path
  under the package root; status only).
- `Tests/CumulusCLITests/TailwindTests.swift` — the `-o` expectation
  becomes `/apps/hello/app/assets/builds/tailwind.css`; rename the case.
- `Tests/CumulusCLITests/FileSnapshotTests.swift` — add
  `app/assets/builds/tailwind.css` and `public/assets/x-0.css` to the
  written-but-excluded list in `takeWalksNestedDirectoriesAndHonoursExclusions`.
- `Tests/CumulusCLITests/NewCommandTests.swift` — `generatedTree` gains
  `"app/assets/builds/.keep"`.

### Docs
- `.claude/skills/cumulus-conventions/SKILL.md` — "Assets" section: drop
  "until they land, the generated app still links `/tailwind.css`
  directly" and say #116 landed the digest/manifest/serving half (#117 the
  importmap); the `cumulus dev` bullet (~line 380): Tailwind writes
  `app/assets/builds/tailwind.css`.
- `docs/issues/m1/README.md` — tick line 107 (`- [ ] #116 —
  asset-digest-and-path-helper`). Do not add boxes.

## Order of Operations

0. `git fetch origin && git rebase origin/master` (3 commits behind). Build
   once to confirm a clean baseline.
1. `Package.swift`: flip the `CumulusAssets` edge, add it to `CumulusCore`,
   add `CumulusAssetsTests`, add `CumulusAssets` to `CumulusCoreTests`.
   `swift build` — proves no file in `CumulusAssets` imported Core (none
   does today).
2. `CumulusView/RenderContext.swift`: members, init, `assetPath`, docs.
   `RenderContextTests`. `swift build --target CumulusView` and confirm
   `grep -n '^import' Sources/CumulusView/*.swift` is still empty.
3. `CumulusAssets`: `AssetDigest` padding + note; `AssetError`,
   `AssetLoadPaths`, `AssetScan`, `AssetManifest`, `AssetBuild`.
   `CumulusAssetsTests` green in a temp dir.
4. `CumulusCore/Assets/`: `Application+Assets`, `AssetBootHandler`,
   `AssetMiddleware`, `AssetsCommand`; wire `Rendered.encodeResponse`.
   Existing `RenderedTests`/`RoutesTests`/`RouteTableCommandTests` still
   pass unchanged (no `configure()` → empty context).
5. `CumulusCoreTests/AssetsTests` + the `RenderedTests` case: temp app
   root, `AssetBuild.run` to seed it, development via `withApp`, production
   via a local `withProductionApp(workingDirectory:)` helper
   (`Application.make(Environment(name: "production", arguments: ["App"]))`,
   `app.directory = DirectoryConfiguration(workingDirectory: root + "/")`,
   `defer asyncShutdown`). Capture logs with a `CapturingLogHandler:
   LogHandler` (swift-log is re-exported by Vapor, `Exports.swift:8`) passed
   through `Application.make(_, logger:)`.
6. CLI: `Tailwind.outputPath`, `FileSnapshot` comment, `TailwindTests`,
   `FileSnapshotTests`.
7. Template: layout, `configure.swift`, `app/assets/builds/.keep`,
   `.gitignore`, `AppTests`, `README.md`; `generatedTree` in
   `NewCommandTests`. Then `CUMULUS_GENERATOR_BUILD=1 swift test --filter
   CumulusCLITests` (required by CLAUDE.md whenever the generator changes).
8. Fixtures: layout, `configure`, README, `FixtureTemplateTests`,
   `FixtureAppTests`.
9. Docs: conventions skill, tick `docs/issues/m1/README.md:107`.
10. `bin/check`; then a `swift:6.2-noble` container run of `swift test
    --filter 'CumulusAssetsTests|CumulusCoreTests|CumulusFixturesTests'`
    (the asset middleware builds paths with lowercase `public/` — the class
    of bug macOS cannot catch). Record both in the PR body.

## Test Strategy

Swift Testing throughout; no mocks of Vapor or the filesystem — real temp
directories under `FileManager.default.temporaryDirectory`, removed in
`defer`. No golden files change: `context.assetPath(...)` in an attribute is
ordinary interpolation already covered by `codegen-attribute-interpolation`
(probed with `.build/debug/cumulus-template-compiler`; see Files to Touch).
No Mongo is involved anywhere here; the fixture-app cases that touch
`/assets/` do not hit `req.db`, so they need no `TestDatabase` gate.

**`CumulusAssetsTests` (new target)**
- `@Suite("AssetDigest")`: FNV-1a 64 vectors — `[]` →
  `cbf29ce484222325`, `"a"` → `af63dc4c8601ec8c`, `"foobar"` →
  `85944171f73967e8`; every output is exactly 16 lowercase hex characters
  (pin with an input whose hash has a leading zero nibble — find one by a
  short loop over `"\(i)"` at implementation time and hard-code it);
  `fingerprintedName("app.css", …)` → `app-<d>.css`, `"README"` →
  `README-<d>`, `"controllers/toc_controller.js"` →
  `controllers/toc_controller-<d>.js`, `"a.b/c"` → `a.b/c-<d>`.
- `@Suite("Asset load paths")`: a root with `app/assets/{stylesheets,
  images, tailwind, builds}`, `app/javascript`, `vendor/javascript`,
  `public` → roots are `[app/assets/builds, app/assets/images,
  app/assets/stylesheets, app/javascript, vendor/javascript]` in that
  order; a missing `vendor/` is simply absent; an empty root yields `[]`.
- `@Suite("Asset scan")`: logical paths relative to their root
  (`stylesheets/application.css` → `application.css`,
  `javascript/controllers/toc_controller.js` →
  `controllers/toc_controller.js`); `.keep` and `.DS_Store` skipped;
  `app/assets/stylesheets/x.css` + `vendor/javascript/x.css` throws
  `AssetError.duplicateLogicalPath` naming both relative paths (assert the
  `description` contains both).
- `@Suite("Asset build")`: first run writes `public/assets/<stem>-<d>.<ext>`
  for each file (nested dir created), `.manifest.json` decodes to the
  expected `entries`, its bytes have sorted keys (compare to a hand-built
  `JSONEncoder` output), `Report.manifestWritten == true`, `lines` ends
  with `assets: 2 files, manifest written`. **Idempotency:** snapshot
  `public/assets/` (every path + modification date) and the manifest bytes,
  run again → identical snapshot, `written == []`, `pruned == []`,
  `manifestWritten == false`, `lines == ["assets: 2 files, up to date —
  nothing written"]`. **Prune:** edit one source file, run → the old
  digested file is gone (`pruned` names it), the new one exists, a stray
  `public/assets/old-deadbeef.css` is also removed, `.manifest.json`
  survives. A source tree with no load paths produces an empty manifest and
  the up-to-date line on the second run.

**`CumulusViewTests/RenderContextTests`**
- `RenderContext().assetPath("x.css") == "/assets/x.css"`;
  `RenderContext(assetPaths: ["x.css": "/assets/x-0123456789abcdef.css"]).assetPath("x.css")`
  returns the mapped path; an unmapped `"nested/y.js"` → `/assets/nested/y.js`;
  `RenderContext().importmapTags == SafeHTML(trusted: "")`.

**`CumulusCoreTests/AssetsTests`** (temp app root seeded by `AssetBuild.run`
with `app/assets/stylesheets/app.css` and `public/robots.txt`)
- Development (`withApp(configure: { app.assets.configure(); FileMiddleware(…
  cachePolicy: .noCache) })`, `app.directory` set to the temp root):
  `GET /assets/app.css` → 200, body is the source, `Cache-Control:
  no-cache`, an `ETag` header is present, and a second request with
  `If-None-Match` → 304; `GET /assets/app-<d>.css` → 404 (digested names
  are not development paths); `GET /assets/missing.css` → 404 and the
  captured warning equals `asset "missing.css" not found in any asset load
  path (searched: app/assets/stylesheets)`; the same request against a root
  with no load paths pins the `(searched: none — …)` form; `GET
  /assets/../robots.txt` → 404 and nothing logged about robots; `GET
  /robots.txt` → 200 with `Cache-Control: no-cache` (Vapor's
  `FileMiddleware.CachePolicy.noCache`, which the template relies on);
  `GET /assets/` (empty name) → 404.
- Production (`withProductionApp`): `GET /assets/app-<d>.css` → 200,
  `Cache-Control` equals exactly `public, max-age=31536000, immutable`,
  body is the digested file; `GET /assets/app.css` → 404 and the captured
  warning equals `asset "app.css" is not in the manifest — run App assets
  build`; `GET /assets/.manifest.json` → 404 (never served); a manifest
  listing a file that was deleted from disk → the stream's error surfaces
  as Vapor's 404/500, not a crash (assert status != 200, nothing more).
- Boot: production with no `public/assets/.manifest.json` → `try
  app.testing()` throws `AssetError.manifestMissing` whose `description`
  ends with `— run App assets build`; production with arguments `["App",
  "assets", "build"]` and no manifest → boot succeeds and `state == nil`
  (the gate); `.testing`/`.development` with a manifest present → `state
  == nil` and `assetPath` resolves to `/assets/app.css` (development
  ignores the manifest, ADR decision 3). `AssetBootHandler.isAssetsCommand`
  table: `["App"]` false, `["App", "serve", "--port", "8080"]` false,
  `["App", "assets", "build"]` true, `["App", "routes"]` false.
- Loading counter: production, three `GET`s to a probe route whose
  `Template` writes `context.assetPath("app.css")` through
  `Controller.render` → every body contains `/assets/app-<d>.css` and
  `app.assets.manifestLoads == 1` after all three (the issue's "not per
  request" assertion).
- `configure()` twice → `app.middleware` gained exactly one
  `AssetMiddleware` (count the responder chain by issuing one request and
  asserting a single warning line for a miss).
- Command: following `RouteTableCommandTests`' `CapturingConsole` idiom
  (`CommandContext(console:input: CommandInput(arguments: ["App", "assets",
  "build"]))`, `context.application = app`, `try await
  app.asyncCommands.commands["assets"]!.run(using: &context)`): first run's
  lines end with `assets: 1 files, manifest written`, second run's are
  exactly `["assets: 1 files, up to date — nothing written"]`, and the files
  exist on disk; the command is registered under `"assets"` only after
  `configure()`.

**`CumulusCoreTests/RenderedTests`** — one added case using the existing
`Probe` pattern: production app with a manifest, `encodeResponse(for:)`
body contains the digested path. Existing cases unchanged.

**`CumulusFixturesTests`** — `FixtureTemplateTests.homePageRendersThroughItsLayoutAndComponent`'s
exact string gains `\n    <link rel="stylesheet" href="/assets/fixture.css">`
(not a regression: the layout changed on purpose; the issue's eighth
criterion); new `layoutRendersTheFixtureManifestPath` asserts
`Layouts.Public(title: "t").renderedHTML(context: RenderContext(assetPaths:
["fixture.css": "/assets/fixture-0123456789abcdef.css"]))` contains that
href; `FixtureAppTests` gains `GET /assets/fixture.css is 404 without a
load path` and its existing `GET /` byte-equality against `renderedHTML()`
keeps holding because the testing environment carries no manifest on either
side.

**`CumulusCLITests`** — `TailwindTests.commandUsesWatchAlways` expectation
moves to `app/assets/builds/tailwind.css` (not a regression: ADR 0011
decision 3 moved the output); `FileSnapshotTests` proves the new output and
`public/assets/` never trigger a rebuild; `NewCommandTests.generatesTheTree`
gains `app/assets/builds/.keep`; `CUMULUS_GENERATOR_BUILD=1 swift test
--filter CumulusCLITests` must pass — the generated `AppTests` now assert
`no-cache` on `/robots.txt` and 404 on `/assets/missing.css` (both run only
when Mongo is reachable, as today).

**Gate** — `bin/check` on macOS; `swift:6.2-noble` container run of the
three asset-touching suites (lowercase `public/` path construction, Linux
`FileManager` relative enumeration). State both results in the PR body.

## Non-Goals

- **No importmap, no `app.assets.configure(importmap:)`, no
  `Importmap`/`Pin` types, no `app/javascript` or `vendor/javascript`
  content in the template, no `{ context.importmapTags }` in any layout,
  no `data-turbo-track="reload"` on the stylesheet link** — all #117. The
  `importmapTags` member lands empty; nothing fills it.
- **No Tailwind invocation inside `App assets build`, no `Tailwind.locate`
  move into `CumulusAssets`, no `cumulus-cli → CumulusAssets` edge** —
  #117 (ADR decision 6). The only `Dev/Tailwind.swift` change is the
  output path constant and its comment.
- **No Dockerfile change, no `bin/docker-entrypoint`, no `/up`** — #119.
- **No `cumulus assets` CLI subcommand** — ADR 0011 "Rejected".
- **Do not digest `public/`**, do not serve `.manifest.json`, do not add
  CDN/asset-host prefixes, gzip/brotli, CSS `url()` rewriting, or an
  `AssetDigest` algorithm switch (ADR decision 2 keeps FNV-1a 64).
- **Do not make `assetPath` throw or log** — `CumulusView` has no logger and
  `render(into:context:)` does not throw (ADR 0004/0011). Do not add a
  template-plugin check of `assetPath("…")` literals (ADR "Rejected").
- **Do not rename `app.assets` to `app.cumulus.assets`** or touch
  `Cumulus.swift` — see Understanding 6 and Risks; raise it in the PR body.
- **Do not grow `CumulusFixtures` beyond the `<link>` line and
  `configure()`** — no real CSS file, no second layout (README growth
  rule). The served-asset proofs live in `CumulusCoreTests` on a temp root.
- **Do not add a shared log-capturing helper to `CumulusTesting`** for this
  issue; a private `CapturingLogHandler` in `CumulusCoreTests` is enough.
  If a second suite needs one, that is a small follow-up chore.
- **Do not cache the development load-path scan** per process — ADR
  decision 3: development must see edits without a restart.
- **Do not replace or wrap Vapor's `serve` command** to implement "at
  serve start"; the lifecycle hook plus the `assets` gate is the whole
  mechanism.

## Risks

- **`CacheControl.serialize()` directive order is nondeterministic.**
  Vapor filters two `[String: KeyPath]` dictionaries
  (`HTTPHeaderCacheControl.swift:160–193`), so `public, max-age=…,
  immutable` can come out in any order per process. The asset middleware
  must write the production header as a literal string or the pinned
  assertion flakes. `.noCache` is a single directive and is safe.
- **`Environment.production`'s default `arguments` are the *process*
  arguments** (`Environment.swift:94,157`) — under `swift test` that is the
  test runner's command line, which contains neither `serve` nor `assets`.
  Production tests must construct `Environment(name: "production",
  arguments: ["App", …])` explicitly, and the plan's gate reads
  `environment.commandInput.arguments` (which `detect` has stripped of
  `--env`). If the implementer finds `commandInput` is not what the
  generated `Entrypoint` sees after `Environment.detect()`, probe with
  `swift run App assets build --env production` on a generated app before
  changing the gate.
- **Boot order versus the chicken-and-egg.** Vapor boots before command
  dispatch, so without the `assets` gate `App assets build --env
  production` on a fresh checkout fails with "run App assets build". `db
  prepare`/`routes` in production still require the manifest; in #119's
  image it exists by then. Say this in the handler's doc comment so #119
  does not rediscover it.
- **The `app.assets` vs `app.cumulus` namespace tension.** ADR 0011 (09-24)
  spells `app.assets`; `Cumulus.swift` (09-25, #103) says every subsystem
  hangs off `app.cumulus`. This plan follows the ADR. A reviewer may want an
  `extends 0011` record moving it; that is a docs decision, not a reason to
  block this PR. Flag it in the PR body.
- **Darwin `FileManager.enumerator(at:)` realpaths entries** when an
  ancestor is a symlink (`/tmp`, `/var/folders`); use `enumerator(atPath:)`
  (relative strings) in `AssetScan` and the prune walk, as `FileSnapshot`
  does, so logical paths never carry `/private`.
- **Lowercase `public/`.** Vapor's `publicDirectory` is `Public/`; the
  middleware must spell `workingDirectory + "public/assets/"` itself and the
  Linux container run is the only proof (memory: PR #53 review).
- **`asyncStreamFile` on a missing file** throws Vapor's own error; the
  production branch checks `servedNames` first so a miss is our 404, but a
  manifest entry whose file was deleted will surface Vapor's error. The
  test asserts only "not 200" for that edge.
- **`FixtureTemplateTests` exact-HTML string** must be regenerated by eye
  after the layout edit; it is the only test whose expectation changes
  because of HTML, and the change is one `<link>` line.
- **`exclude: ["assets"]`** in the generated `Package.swift` already covers
  `app/assets/builds/`, so `.keep` and Tailwind's output produce no SwiftPM
  "unhandled file" warning; verify in the generator build run.
- **Swift Testing parallelism:** every temp root is per-test (`UUID`), and
  nothing here touches Mongo or shared collections, so no sole-writer
  concerns.

## Complexity Assessment

**high** — the label is right, but for breadth rather than depth: the work
spans four targets plus the template and the fixture (a dependency-graph
flip, a new library surface, a middleware with two serving modes and two
pinned log messages, a lifecycle hook with a command gate, a Vapor command
group, and a generator change that triggers the three-minute nested build),
and three of its criteria ("loaded once", "both messages", "stable across
platforms") need production-environment and Linux-container proofs that no
existing test helper provides.

## Amendment 1 — review of PR #155 (2026-10-07)

Source: issue-reviewer findings posted on PR #155. Scope is exactly the two Should-fix items; nothing else changes.

### A1. Generated Dockerfile must produce a bootable image
- `Sources/cumulus/AppTemplate/Dockerfile`: add `RUN .build/release/App assets build` to the build stage, after the `swift build` line and before `public/` is copied out (the existing `COPY --from=build /build/public ./public` then carries `public/assets/` into the runtime image). Check the binary path against the Dockerfile's actual `swift build` product/flags and `WORKDIR`.
- The command must run with the same `--env production`-free invocation the ADR shows (`App assets build`), since the boot gate skips the manifest load for the `assets` command.
- Test: extend the existing generator/`NewCommandTests` template assertions to pin that the Dockerfile contains the assets-build step ordered after `swift build` and before the runtime stage. No Docker daemon is required or assumed.
- Update the template README line that warns about this gap, and note in `docs/issues/m1/README.md` / PR body that #119 still owns the full deploy story (Dockerfile polish), but the image no longer regresses.

### A2. Stale `docs/cli/dev-output.md`
- Line ~21 (contract line for the missing tailwindcss binary) and line ~51 (informational "watching … into public/tailwind.css"): change `public/tailwind.css` to `app/assets/builds/tailwind.css` so they match what `DevRunner.swift` prints via `Tailwind.outputPath`.
- Grep `docs/` and `Sources/cumulus/AppTemplate/` for any other `public/tailwind.css` mention and fix those that describe the dev output (leave historical ADR text alone).

### Non-goals for this amendment
The reviewer's nits (counter doc comment, empty-subdirectory pruning, planner memory index wording) are not part of this fix. The `app.assets` vs `app.cumulus.assets` question stays a follow-up ADR.

### Verification
`bin/check`, plus `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.

## Amendment 2 — A1 redesign (user decision, 2026-10-07)

Implementer proved A1 as written cannot work: the generated `configure` calls `app.cumulus.database.connect()` before `app.execute()` dispatches any command, and a Docker build stage has no MongoDB, so `RUN App assets build` would fail the image build. User chose: **the framework skips the database connect when the running command is `assets`**, mirroring `AssetBootHandler`'s manifest exemption.

Order of operations:
1. **ADR first (CLAUDE.md prime directive).** Record the decision against ADR 0011 following the repo's existing convention for amending/extending an accepted ADR (check docs/adr/ for precedent; if none, add a short dated "Amendment" section to 0011 or a new ADR that extends it — pick whichever the precedent supports, state why in the PR body). Content: `App assets build` is a build-time command and must run without MongoDB; `database.connect()` becomes a no-op (with a debug log) when `environment.arguments` names the `assets` command; share the single "is this the assets command" predicate with `AssetBootHandler.isAssetsCommand` so the two exemptions cannot drift. Note the Rails analogue: `assets:precompile` runs with a dummy/absent DB.
2. Implement in `CumulusData`/`CumulusCore` wherever `database.connect()` lives (find it; keep the dependency graph — CumulusData must not gain a dependency on CumulusAssets; if the predicate must live in CumulusCore, put the skip at the CumulusCore layer that wraps connect).
3. Tests: with an unreachable/absent `MONGO_URL`, connect under `["App","assets","build"]` does not throw and does not connect; any other command still throws `.unreachable` / `.missingURL` (production). Extend the existing database tests; Mongo-gated tests skip cleanly as usual.
4. Dockerfile: add `RUN .build/release/App assets build` after `swift build -c release --product App` in the build stage (binary path verified by the implementer); no MONGO_URL needed. Update template README warning; add the Dockerfile-ordering test in the CLI template tests (A1 of Amendment 1).
5. End-to-end proof: generate an app, build `App`, run `App assets build` with an unreachable `MONGO_URL` and with `--env production` and no `MONGO_URL` — both must exit 0 and write the manifest. (Implementer's earlier probe recipe: `.build/debug/cumulus new probe --path <scratch>`, `swift build --product App`.) Remove the probe afterwards.
6. Verification: `bin/check`; `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.

Non-goals: `db prepare` / `routes` / `serve` in production keep requiring Mongo and the manifest; no other command is exempted.

### Amendment 2 — resolved decisions (user, 2026-10-07)
Implementer found `DatabaseConfiguration.connect()` (`Sources/CumulusData/DatabaseConfiguration.swift:47`) returns a non-optional `Database`, so it cannot no-op. Decisions:
- **Return type becomes `Database?`** for the no-argument `connect()` (`@discardableResult` kept); it returns `nil` when skipped for the `assets` command. `connect(to:)` stays non-optional and never skips (explicit tools/tests path).
- **ADR:** a NEW record `docs/adr/0018-….md` whose status line reads "extends 0011 (does not supersede it)", following the 0005/0007–0010/0012/0014–0017 precedent; ADR 0011 is not edited (ADR README: accepted records are never edited). It states the `Database?` return, `connect(to:)` not exempt, the shared predicate, and the Rails analogue. Add it to the ADR index if one exists. PR body notes the new-ADR choice.
- **Predicate:** stays in CumulusCore as `AssetBootHandler.isAssetsCommand`, made `package` access (`AssetBootHandler` a `package struct`, `didBoot` a `package func`) and called from `DatabaseConfiguration.connect()`. No new CumulusData → CumulusAssets edge.
- **Dockerfile:** `RUN .build/release/App assets build` right after `swift build -c release --static-swift-stdlib --product App`.
- **Tests:** in `Tests/CumulusDataTests/DatabaseTests.swift`, apps built from `Environment(name: "production", arguments: ["App","assets","build"])` vs `["App","serve"]`, with `MONGO_URL` unset or `mongodb://localhost:1/x`.
