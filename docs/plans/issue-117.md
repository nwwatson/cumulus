# Issue #117: Importmap pinning, vendored Turbo + Stimulus, Stimulus controller autoload, Tailwind release build

## Understanding

Implement the second half of ADR 0011 — the half the record assigns to
#117: the `Importmap` declaration and its rendering into
`RenderContext.importmapTags` (decision 4), the vendored Hotwire files and
the JS scaffold in `cumulus new` (decision 5), Tailwind's `--minify` build
as step 1 of `App assets build` with `Tailwind` moved from the CLI into
`CumulusAssets` (decision 6), and `data-turbo-track="reload"` on the
generated layout's stylesheet link (decision 7).

**Branch drift.** `automated/issue-117-dab91b` is 12 commits behind
`origin/master`: #116 (PR #155, merged 2026-10-07) landed everything this
issue builds on — `Sources/CumulusAssets/{AssetBuild,AssetError,
AssetLoadPaths,AssetManifest,AssetScan}.swift`, `Sources/CumulusCore/Assets/`,
the `RenderContext` members, the `CumulusAssetsTests` target — plus ADR 0018.
On this branch `Sources/CumulusAssets/` still holds only `AssetDigest.swift`.
This plan is written against `origin/master`; **step 0 is the rebase**, and
every file path and line number below is master's.

**Criterion-by-criterion, what is already done on master:**

| Criterion | State on master |
|---|---|
| `RenderContext.importmapTags: SafeHTML` member + `init(assetPaths:importmapTags:)` | done (#116, `Sources/CumulusView/RenderContext.swift`); empty, nothing fills it |
| `App assets build` steps 2–5 (scan, digest, prune, manifest) | done (`AssetBuild.run(appRoot:)`); step 1 (Tailwind) is this issue |
| `app.assets.configure()`, middleware, boot handler, command group | done; `configure(importmap:)` does not exist |
| Tailwind watch output at `app/assets/builds/tailwind.css` | done (`Sources/cumulus/Dev/Tailwind.swift:21`) |
| `Tailwind.locate` in `CumulusAssets`, `cumulus-cli → CumulusAssets` edge | not done (explicit #116 Non-Goal) |
| Everything in the issue's six criteria | not done |

**Interpretations, stated:**

1. **Two `configure` spellings, not one.** ADR 0011 shows
   `try app.assets.configure(importmap: importmap)`. `configure()` (#116) is
   non-throwing and is called from `CumulusFixtures`, from six places in
   `Tests/CumulusCoreTests/AssetsTests.swift` and from `RenderedTests`. The
   smallest change is a second method, `configure(importmap:) throws`, that
   validates and stores the map and then calls `configure()`. Existing call
   sites do not change; an app without JS keeps `configure()` and an empty
   `importmapTags`.
2. **What "error when the server starts" means in code.** The *pure* check
   (a map with no pin named `application`) throws from `configure(importmap:)`
   in every environment — that is why the ADR spells it `try`. The
   *resolution* checks (every `to:` logical path and every `pinAll` directory
   resolves against the manifest) run in `AssetBootHandler.didBoot` in
   production, the same hook that loads the manifest, and throw so the
   server does not start. The handler already skips the `assets` command
   (ADR 0018), so `App assets build` on a fresh checkout is unaffected.
3. **Development resolves per request** (ADR decision 3: "rebuilt per
   request from a load-path scan"), from `Rendered.encodeResponse`, which is
   the one place that has both the application and a logger. An unresolved
   pin is logged at `.warning` per request and the rest of the map still
   renders. The scan is `AssetScan.scan`, so a duplicate logical path
   (`AssetError.duplicateLogicalPath`) propagates out of `encodeResponse` as
   the error it is — the same configuration error `App assets build`
   refuses; it is not swallowed.
4. **`pinAll`'s logical prefix is a string rule, not a filesystem lookup**
   (ADR decision 4: "resolved by string, with no filesystem access in
   production" — the runtime image has no `app/javascript`). The rule
   mirrors `AssetLoadPaths.roots` exactly: `app/javascript[/x]`,
   `vendor/javascript[/x]`, `app/assets/<sub>[/x]` with `<sub> != tailwind`.
   Anything else is `AssetError.pinAllOutsideLoadPaths`.
5. **The generated Dockerfile must keep building.** #116's Amendment 1 put
   `RUN .build/release/App assets build` into the template Dockerfile ahead
   of #119, and the template ships `app/assets/tailwind/application.css`.
   This issue's own criterion makes a missing `tailwindcss` binary a fatal
   error, so without a download step the generated image stops building the
   day this merges. ADR 0011 decision 6 specifies the mechanism and assigns
   it to #119; the *decision* is followed here and only the *issue
   assignment* moves: this plan adds the minimal pinned download (verified
   form below) and leaves everything else in #119 (checksum, entrypoint,
   compose, `/up`, non-root). The PR body must say so.
6. **Which Turbo file.** ADR decision 5 says "the plain `@hotwired/turbo` ESM
   build", not turbo-rails' bundle (which inlines the Action Cable stream
   source — M4). Probed 2026-10-07: turbo-rails `v2.0.23`'s bundled file
   carries the banner `Turbo 8.0.23`, so the version to vendor is **8.0.23**.
   stimulus-rails `v1.3.4`'s `stimulus.min.js` was last changed by the
   commit "Bump for Stimulus 3.2.2" (2023-08-07), confirming the ADR's
   **3.2.2**. The local rbenv gems are turbo-rails 2.0.20 / Turbo 8.0.19 —
   not what Prose's `Gemfile.lock` resolves — so do not copy Turbo from the
   gem.
7. **No `hello_controller.js`.** stimulus-rails installs one; Prose's
   controllers are #123–#125's. The template's `controllers/` holds exactly
   `application.js` and `index.js`, so the generated map has `controllers`
   (from `index.js`) and `controllers/application`. The "adds a new
   `*_controller.js` and sees it in the map" criterion is a unit test in a
   temp root plus a development per-request case, not a template file.

The issue names its Prose files (`config/importmap.rb`,
`app/javascript/application.js`, `controllers/index.js`,
`controllers/application.js`, `layouts/application.html.erb:38–39`); all
were read and are quoted where the plan depends on them.

## Milestone

**M1** (PRD §5, "assets + Tailwind", "deployed behind a Dockerfile"). The
Prose need: `app/views/layouts/application.html.erb:38–39` ends `<head>` with
`stylesheet_link_tag :app, "data-turbo-track": "reload"` and
`javascript_importmap_tags`; `config/importmap.rb` pins `application`,
`@hotwired/turbo-rails`, `@hotwired/stimulus`, `@hotwired/stimulus-loading`,
`pin_all_from "app/javascript/controllers", under: "controllers"` and a
`highlight.js` CDN pin with `preload: false`; `controllers/index.js` boots
every controller through `eagerLoadControllersFrom("controllers",
application)`, which reads the importmap `<script>` out of the page. The
public pages (#123–#125) need `theme_toggle_controller.js`,
`infinite_scroll_controller.js` (Turbo Frames), `toc_controller.js`,
`code_highlight_controller.js`, `x_post_widget_controller.js`. PRD §4.4 locks
"vendored Turbo + Stimulus served through importmap-style pinning; no Node
anywhere". Rails analogue: importmap-rails 2.2.3 + turbo-rails 2.0.23 +
stimulus-rails 1.3.4 + tailwindcss-rails 4.4.0 (`tailwindcss-ruby 4.1.18`).

## ADR Coverage

**ADR 0011** (`docs/adr/0011-assets-importmap-and-render-context-paths.md`,
accepted 2026-09-24) covers every app-developer-facing surface here:
`Importmap`/`Importmap.Pin` with the three static constructors and
`ExpressibleByArrayLiteral` (decision 4, signatures given verbatim),
`app.assets.configure(importmap:)` (surface sketch), the rendered tag shape
and `<` escaping (decision 4 "Rendering"), the three vendored files and the
generated JS tree (decision 5), the Tailwind command line, the
`bin/tailwindcss`-then-`PATH` lookup and the error naming both places
(decision 6), the Dockerfile `ARG`/`TARGETARCH` download (decision 6),
`data-turbo-track="reload"` (decision 7), and the `cumulus-cli →
CumulusAssets` edge ("The dependency graph changes"). **ADR 0018** covers why
`App assets build` boots without a database. No `/design-api` needed. Where
the record is silent — the exact error strings, the JSON being compact,
"later pin wins" on a duplicate name, `Tailwind.build`'s report line — this
plan chooses and says so; none of it is template-visible API. The ADR text
is not edited (`docs/adr/README.md`: accepted records are never edited); the
Turbo patch version goes in the vendored README, as decision 5 instructs.

## Files to Touch

### Package manifest
- `Package.swift` — `cumulus-cli` dependencies gain `"CumulusAssets"` (ADR:
  "cumulus-cli depends on CumulusAssets to reuse `Tailwind.locate`"); update
  the `cumulus-cli`/`CumulusCLITests` comments if they say the CLI is
  Foundation-only (the CLITests comment about `Logging` stays true).
  `CumulusAssetsTests` already exists; nothing else changes.

### CumulusAssets (Foundation + CumulusView only — no Vapor import)
- `Sources/CumulusAssets/Importmap.swift` (new) — `public struct Importmap:
  Sendable, Equatable, ExpressibleByArrayLiteral` with `public let pins:
  [Pin]`, `init(arrayLiteral:)`, `init(_ pins: [Pin])`; nested `public
  struct Pin: Sendable, Equatable` holding `name`, `preload` and an internal
  `enum Target { case asset(logicalPath: String); case url(String); case
  directory(String) }`, with exactly the ADR's three static constructors:
  `pin(_:to:preload:)` (`to` defaults to `"<name>.js"`), `pin(_:url:preload:)`,
  `pinAll(from:under:preload:)` (for `pinAll`, `name` is the `under` prefix).
  `public func validate() throws` → `AssetError.missingApplicationPin` when
  no `.asset`/`.url` pin is named `application`. `public func
  resolve(logicalPaths: some Sequence<String>, servedPath: (String) ->
  String) -> Resolution` — pure: walks pins in declaration order; `.asset`
  → entry if `logicalPath` is in the candidate set else
  `problems.append(.unresolvedPin(name:logicalPath:))`; `.url` → entry
  verbatim; `.directory` → `AssetLoadPaths.logicalPrefix(of:)` (below), nil
  → `.pinAllOutsideLoadPaths(directory:)`, else every candidate with that
  prefix and a `.js` extension becomes `<under>/<relative path minus .js>`
  (`index.js` directly under the directory → `<under>` itself), sorted by
  name, and zero matches → `.unresolvedDirectory(directory:)`. A name pinned
  twice: the later declaration wins (importmap-rails' hash semantics; drop
  the earlier entry). `public struct Resolution: Sendable, Equatable {
  public struct Entry: Sendable, Equatable { name, path, preload }; public
  var imports: [Entry]; public var problems: [AssetError] }`. Doc comments
  name `config/importmap.rb`, `pin`, `pin_all_from`, and what Swift buys
  (typed cases, no parser, a boot-time check) in the ADR's honest words.
- `Sources/CumulusAssets/ImportmapTags.swift` (new) — `public enum
  ImportmapTags { public static func render(_ resolution:
  Importmap.Resolution) -> SafeHTML }`. Builds with an `HTMLBuffer`:
  `<script type="importmap" data-turbo-track="reload">` + compact JSON
  `{"imports":{"name":"path",…}}` in `imports` order + `</script>`, then one
  `<link rel="modulepreload" href="…">` per entry with `preload == true`
  (CDN pins included — Prose's `preload: false` exists for exactly this),
  then `<script type="module">import "application"</script>`; tags
  separated by `\n` (Rails joins with `"\n"`). Hrefs go through
  `buffer.text(_:)` (attribute-escaped). The JSON is hand-built with a
  private `jsonString(_:)`: `"`→`\"`, `\`→`\\`, U+0000–U+001F→`\u00XX`
  (`\n` `\r` `\t` short forms allowed), and `<`→`<`, `>`→`>`,
  `&`→`&` so no pin can close the `<script>` (ADR: "`<` is escaped").
  Neither `JSONEncoder` (`.sortedKeys` destroys declaration order) nor
  `JSONSerialization` (unordered dictionary) is used. Rails analogue:
  `javascript_importmap_tags` (`importmap_tags_helper.rb`).
- `Sources/CumulusAssets/AssetLoadPaths.swift` — add `public static func
  logicalPrefix(of directory: String) -> String?`: trim trailing `/`;
  `"app/javascript"`→`""`, `"app/javascript/x/y"`→`"x/y/"`, same for
  `"vendor/javascript"`, `"app/assets/<sub>"`→`""` and
  `"app/assets/<sub>/x"`→`"x/"` for any `<sub>` except `tailwind`;
  `"app/assets"`, `"app/assets/tailwind…"`, `"public/…"`, anything else →
  `nil`. Doc: the string twin of `roots(in:)`, kept in step by the test.
- `Sources/CumulusAssets/AssetError.swift` — new cases, each with a
  description: `missingApplicationPin` (`the importmap has no pin named
  "application" — add .pin("application") to app/config/importmap.swift`),
  `unresolvedPin(name:logicalPath:)` (`importmap pin "<name>" → "<path>" is
  not an asset in any load path — in production, run App assets build`),
  `unresolvedDirectory(directory:)` (`importmap pinAll "<dir>" matched no
  .js asset`), `pinAllOutsideLoadPaths(directory:)` (`importmap pinAll
  "<dir>" is not under an asset load path (app/assets/*, app/javascript,
  vendor/javascript)`), `tailwindNotFound(path:)`
  (`app/assets/tailwind/application.css exists but no tailwindcss binary was
  found at bin/tailwindcss or on PATH (<path>) — download the standalone CLI
  from https://github.com/tailwindlabs/tailwindcss/releases and save it as
  bin/tailwindcss`), `tailwindFailed(status:)` (`tailwindcss exited with
  status <n>`). Keep the "Rails analogue" header; extend it with
  importmap-rails (which has no boot check) and tailwindcss-rails.
- `Sources/CumulusAssets/Tailwind.swift` (new; the body of
  `Sources/cumulus/Dev/Tailwind.swift` moved verbatim and made `public enum
  Tailwind`) — `entryPath`, `outputPath`, `configuration(in:)`,
  `output(in:)`, `locate(in:path:)` unchanged; `command(binary:input:output:)`
  renamed `watchCommand(binary:input:output:)`; new `buildCommand(binary:
  input:output:) -> [String]` = `[binary.path, "-i", input.path, "-o",
  output.path, "--minify"]`; new `public static func build(in app: URL,
  path: String) throws -> Bool` — `false` when there is no entry file;
  otherwise `locate` or throw `.tailwindNotFound(path:)`, create
  `app/assets/builds/` if missing, run the process with `currentDirectoryURL
  = app`, stdio inherited, non-zero → `.tailwindFailed(status:)`, `true`.
  The wait is a private `runToCompletion` twin: termination handler →
  `DispatchSemaphore` → `waitUntilExit()`, with a comment pointing at
  `Sources/cumulus/Subprocess.swift` for why (a bare `waitUntilExit()` first
  hangs on Linux). The doc header keeps the Rails analogue
  (`tailwindcss-rails`' `tailwindcss:watch` / `tailwindcss:build`) and gains
  the two consumers (`cumulus dev`, `App assets build`).
- `Sources/CumulusAssets/AssetBuild.swift` — `run(appRoot:path:)` gains
  `path: String = ProcessInfo.processInfo.environment["PATH"] ?? ""` and
  calls `Tailwind.build(in: appRoot, path: path)` first (ADR decision 2
  step 1); `Report` gains `public var tailwindBuilt: Bool` (init parameter
  with default `false` so existing call sites compile); `lines` starts
  with `tailwind: built app/assets/builds/tailwind.css` when it is true.
  Update the header comment ("step 1, Tailwind, is #117" → done).

### CumulusCore (the Vapor glue)
- `Sources/CumulusCore/Assets/Application+Assets.swift` — `public func
  configure(importmap: Importmap) throws`: `try importmap.validate()`,
  store in `application.storage[ImportmapKey.self]`, call `configure()`
  (a second call with a different map replaces it — say so). Internal `var
  importmap: Importmap?` (storage read). Replace the computed `var
  renderContext: RenderContext` with `func renderContext(for request:
  Request) throws -> RenderContext`: production (`state != nil`) →
  `RenderContext(assetPaths: state.paths, importmapTags:
  state.importmapTags)`; otherwise, no importmap → `RenderContext()`; with
  one → `AssetScan.scan(root)` where `root = URL(fileURLWithPath:
  application.directory.workingDirectory)`, `importmap.resolve(logicalPaths:
  files.map(\.logicalPath), servedPath: { "/assets/" + $0 })`, each problem
  `request.logger.warning("\(problem.description)")`, return
  `RenderContext(importmapTags: ImportmapTags.render(resolution))`.
  `AssetState` gains `var importmapTags: SafeHTML`. Doc comments: Rails
  analogue stays Propshaft + importmap-rails' railtie.
- `Sources/CumulusCore/Assets/AssetBootHandler.swift` — after reading the
  manifest: if an importmap is stored, `resolve(logicalPaths:
  manifest.entries.keys, servedPath: { served[$0] ?? "/assets/" + $0 })`
  with `served = manifest.servedPaths()`; `if let problem =
  resolution.problems.first { throw problem }` (the first in declaration
  order; its description names the pin); store `ImportmapTags.render(...)`
  in `AssetState.importmapTags`, else `SafeHTML(trusted: "")`. Extend the
  doc comment: "production: the server does not start; the error names
  the pin" (ADR decision 3 table).
- `Sources/CumulusCore/Assets/AssetsCommand.swift` — pass `path:
  ProcessInfo.processInfo.environment["PATH"] ?? ""`; `help` mentions
  Tailwind (`Build Tailwind (if app/assets/tailwind/application.css exists),
  then digest …`).
- `Sources/CumulusCore/Rendered.swift` — `page.render(into: &buffer,
  context: try request.application.assets.renderContext(for: request))`;
  type doc: "M1 fills the asset paths and the importmap from `app.assets`
  here (ADR 0011)".

### CumulusView (docs only)
- `Sources/CumulusView/RenderContext.swift` — `importmapTags` doc: drop
  "Empty until the importmap lands (#117)"; say it is empty when no
  importmap is configured. No signature change.

### CLI
- `Sources/cumulus/Dev/Tailwind.swift` — **deleted** (moved to
  `CumulusAssets`).
- `Sources/cumulus/Dev/DevRunner.swift` — `import CumulusAssets`;
  `Tailwind.command(` → `Tailwind.watchCommand(`. The printed lines keep
  `Tailwind.entryPath`/`Tailwind.outputPath`, so `docs/cli/dev-output.md`
  stays true as written.
- `Sources/cumulus/Dev/FileSnapshot.swift` — `excludedPaths` gains
  `"app/javascript"` (ADR decision 5: a JS edit must not rebuild Swift;
  development serves it from the load path on the next request); extend the
  comment.
- `Sources/cumulus/AppGenerator.swift` — only if a comment claims the CLI is
  Foundation-only in a way the new edge falsifies (`databaseName(for:)`'s
  "cannot call CumulusData's copy" stays true — leave it).

### `cumulus new` template (`Sources/cumulus/AppTemplate/`)
- `Package.swift` — `exclude: ["assets", "javascript"]` on the `App` target
  (SwiftPM warns about files it does not handle; ADR decision 5).
- `app/config/importmap.swift` (new) —
  ```swift
  import CumulusAssets

  /// The import map. Rails analogue: `config/importmap.rb` (ADR 0011).
  let importmap: Importmap = [
      .pin("application"),  // app/javascript/application.js
      .pin("@hotwired/turbo", to: "turbo.min.js"),  // vendor/javascript/
      .pin("@hotwired/stimulus", to: "stimulus.min.js"),
      .pin("@hotwired/stimulus-loading", to: "stimulus-loading.js"),
      .pinAll(from: "app/javascript/controllers", under: "controllers"),
  ]
  ```
  (a global `let` of a `Sendable` struct is fine under strict concurrency;
  the file has no top-level statements).
- `app/config/configure.swift` — `try app.assets.configure(importmap:
  importmap)`; comment gains "and resolves the importmap".
- `app/javascript/application.js` (new) — `import "@hotwired/turbo"` and
  `import "controllers"` with a one-line pointer to
  `app/config/importmap.swift` (Prose's file minus `@hotwired/turbo-rails`
  → `@hotwired/turbo`, and minus `import "lexxy"`, M5).
- `app/javascript/controllers/application.js` (new) — Prose's file
  verbatim (`Application.start()`, `application.debug = false`,
  `window.Stimulus = application`, `export { application }`).
- `app/javascript/controllers/index.js` (new) — Prose's/stimulus-rails'
  file verbatim (`eagerLoadControllersFrom("controllers", application)`).
- `vendor/javascript/turbo.min.js` (new) — `curl -fsSL
  https://cdn.jsdelivr.net/npm/@hotwired/turbo@8.0.23/dist/turbo.es2017-esm.min.js`
  (jsDelivr minifies the npm ESM build on the fly; probed 2026-10-07:
  102 249 bytes, UTF-8, banner `Turbo 8.0.23`, no bare `import`), with the
  leading `/** Minified by jsDelivr … */` comment and the trailing
  `//# sourceMappingURL=…` line stripped (ADR: the map is not vendored).
  Keep the `/*! Turbo 8.0.23 … */` licence banner.
- `vendor/javascript/stimulus.min.js` (new) — `curl -fsSL
  https://cdn.jsdelivr.net/gh/hotwired/stimulus-rails@v1.3.4/app/assets/javascripts/stimulus.min.js`
  (byte-identical to the gem file, verified with `cmp`), with the three
  Sprockets `//= link …` lines and the `//# sourceMappingURL` line
  stripped.
- `vendor/javascript/stimulus-loading.js` (new) — `curl -fsSL
  https://cdn.jsdelivr.net/gh/hotwired/stimulus-rails@v1.3.4/app/assets/javascripts/stimulus-loading.js`
  verbatim (3 315 bytes; it `import "@hotwired/stimulus"`s, which the map
  pins).
- `vendor/javascript/README.md` (new) — a table: file · package · version
  · source (Turbo **8.0.23**, `@hotwired/turbo`, the version turbo-rails
  2.0.23 bundles; Stimulus **3.2.2** and `stimulus-loading.js` from
  stimulus-rails 1.3.4; all MIT); the update procedure: the three `curl`
  commands above, what to strip, then bump the versions in this table. No
  `__APP_NAME__` placeholder in it.
- `app/views/layouts/application.html` —
  ```html
  <link rel="stylesheet" href={ context.assetPath("tailwind.css") } data-turbo-track="reload">
  { context.importmapTags }
  ```
  (`{ … }` compiles to `buffer.text(context.importmapTags)`, whose
  `SafeHTML` overload emits raw — golden `codegen-escaping-by-type`).
- `Dockerfile` — between `COPY . .` and `RUN swift build …` (after `COPY`
  so a developer's local macOS `bin/tailwindcss` never shadows it):
  ```dockerfile
  # The Tailwind standalone CLI for `App assets build` (Cumulus ADR 0011
  # decision 6). ADD, not curl: the swift image ships neither curl nor wget.
  # Tailwind names the amd64 build "x64".
  ARG TAILWINDCSS_VERSION=4.1.18
  ARG TARGETARCH
  ADD --chmod=755 https://github.com/tailwindlabs/tailwindcss/releases/download/v${TAILWINDCSS_VERSION}/tailwindcss-linux-${TARGETARCH/amd64/x64} bin/tailwindcss
  ```
  Verified 2026-10-07 with Docker Desktop under the existing
  `# syntax=docker/dockerfile:1` line: `${TARGETARCH/amd64/x64}` resolves to
  `x64` under `--platform linux/amd64` and `arm64` natively, `--chmod=755`
  produces `-rwxr-xr-x`, and the release assets are named
  `tailwindcss-linux-x64` / `tailwindcss-linux-arm64` (GitHub API,
  `v4.1.18`). Update the `assets build` comment: it now also builds Tailwind.
- `README.md` — a "JavaScript" section (importmap in
  `app/config/importmap.swift`, `app/javascript/`, vendored files and their
  README, `import "@hotwired/turbo"`); the Tailwind paragraph gains the
  production sentence (`App assets build` runs `tailwindcss --minify` first
  and fails with a message naming `bin/tailwindcss` and `PATH` when the
  binary is missing); `cumulus dev` paragraph: watches everything under
  `app/` except `app/assets/` and `app/javascript/`.
- `Tests/AppTests/AppTests.swift` — see Test Strategy.

### Tests
- `Tests/CumulusAssetsTests/ImportmapTests.swift` (new), 
  `Tests/CumulusAssetsTests/TailwindTests.swift` (moved from
  `Tests/CumulusCLITests/TailwindTests.swift`, which is deleted, plus new
  cases), `Tests/CumulusAssetsTests/AssetBuildTests.swift` (prefix table,
  Tailwind-in-build cases), `Tests/CumulusCoreTests/AssetsTests.swift`,
  `Tests/CumulusCoreTests/RenderedTests.swift`,
  `Tests/CumulusCLITests/FileSnapshotTests.swift`,
  `Tests/CumulusCLITests/NewCommandTests.swift`.

### Docs
- `.claude/skills/cumulus-conventions/SKILL.md` — "Assets" section: "#116
  landed …; #117 lands …" → both landed; the `cumulus dev` bullet (~line
  380) adds `app/javascript` to what is not watched.
- `docs/issues/m1/README.md` — tick line 108 (`- [ ] #117 —
  importmap-and-hotwire`). Do not add boxes.

## Order of Operations

0. `git fetch origin && git rebase origin/master` (12 commits behind; #116
   rewrote every asset file this plan touches). `swift build` once for a
   clean baseline.
1. `Package.swift`: `cumulus-cli` gains `"CumulusAssets"`. `swift build
   --product cumulus` still passes (nothing imports it yet).
2. `CumulusAssets`: `Tailwind.swift` (moved + `buildCommand` + `build`),
   `AssetError` cases, `AssetLoadPaths.logicalPrefix(of:)`, `Importmap`,
   `ImportmapTags`, `AssetBuild.run(appRoot:path:)` + report line. Move
   `TailwindTests` to `CumulusAssetsTests` and add `ImportmapTests`; run
   `swift test --filter CumulusAssetsTests`. Confirm `grep -n '^import'
   Sources/CumulusAssets/*.swift` shows only `Foundation` and `CumulusView`.
3. CLI: delete `Dev/Tailwind.swift`, `import CumulusAssets` in `DevRunner`,
   `watchCommand`, `FileSnapshot.excludedPaths`, `FileSnapshotTests`. `swift
   test --filter CumulusCLITests` (minus the generator build).
4. `CumulusCore`: `configure(importmap:)`, `ImportmapKey`,
   `renderContext(for:)`, `AssetState.importmapTags`, boot-handler
   resolution, command `path:`; `Rendered.encodeResponse`. Fix the one
   existing test that read the property
   (`AssetsBootTests.otherEnvironmentsIgnoreTheManifest`). Add the
   `AssetsTests` and `RenderedTests` cases.
5. `RenderContext.swift` doc comment.
6. Template: `importmap.swift`, `configure.swift`, the three
   `app/javascript` files, the four `vendor/javascript` files (fetch with
   the exact URLs above; strip as specified; `file` must say UTF-8),
   `Package.swift` exclude, layout, Dockerfile, README, `AppTests`.
   `NewCommandTests.generatedTree` gains the eight paths; add the Dockerfile
   ordering and byte-equality assertions. Then `CUMULUS_GENERATOR_BUILD=1
   swift test --filter CumulusCLITests` (CLAUDE.md: required whenever the
   generator changes; ~3 min nested build, Mongo-gated app tests).
7. Docs: conventions skill, tick `docs/issues/m1/README.md:108`.
8. `bin/check`; then in a `swift:6.2-noble` container (native filesystem,
   `git archive` the tree in): `swift test --filter
   'CumulusAssetsTests|CumulusCoreTests|CumulusCLITests'` — the
   `Tailwind.build` process wait and the stub-script tests are the Linux
   risk. `CumulusCLITests` is *not* Linux-excluded (only
   `CumulusDataMacrosTests` is), so it runs there too. Record both results
   in the PR body, with the ADR-assignment note from Understanding 5 and a
   line that #119 keeps the checksum/entrypoint/compose work.
9. Optional, recommended, not a gate: `cumulus new probe --path <cumulus>`
   into the scratchpad, `docker build --platform linux/amd64 .` there, and
   `docker run --rm <image> ls public/assets` shows a
   `tailwind-<digest>.css`; remove the probe. State whether it was done.

## Test Strategy

Swift Testing throughout; real temp directories, real processes (a
`#!/bin/sh` stub for `tailwindcss`), no mocks. **No golden files change**:
`{ context.importmapTags }` is ordinary text interpolation whose escaping is
decided by the `SafeHTML` overload, pinned by `codegen-escaping-by-type`;
`data-turbo-track="reload"` is a literal attribute. No Mongo anywhere in the
framework tests here; the generated `AppTests` are Mongo-gated as today
because the template's `configure` connects.

**`CumulusAssetsTests/ImportmapTests`** (`@Suite("Importmap")`)
- Array literal round-trips: the ADR's six-pin map has six `pins`;
  `.pin("application")` targets `application.js`; `preload` defaults true.
- `validate()`: the ADR map passes; `[.pin("@hotwired/turbo", to:
  "turbo.min.js")]` throws `.missingApplicationPin`; a URL pin named
  `application` passes.
- Resolution against candidates `["application.js", "turbo.min.js",
  "stimulus.min.js", "stimulus-loading.js", "controllers/index.js",
  "controllers/application.js", "controllers/toc_controller.js",
  "controllers/nested/x_controller.js", "controllers/notes.txt"]` with
  `servedPath = { "/assets/" + $0 }`: `imports` is, in order,
  `application`, `@hotwired/turbo`, `@hotwired/stimulus`,
  `@hotwired/stimulus-loading`, then `controllers` (from `index.js`),
  `controllers/application`, `controllers/nested/x_controller`,
  `controllers/toc_controller` (sorted by name), then `highlight.js` with the
  CDN URL verbatim and `preload == false`; `notes.txt` is absent;
  `problems == []`.
- **The issue's criterion:** resolve against the candidate list, then
  against the list plus `controllers/theme_toggle_controller.js` →
  `controllers/theme_toggle_controller` appears, mapped to
  `/assets/controllers/theme_toggle_controller.js`.
- Digested served paths: `servedPath` from a hand-built manifest →
  `imports` values are `/assets/application-0123456789abcdef.js` etc.;
  the CDN pin is **not** digested (the issue's fourth criterion).
- Problems: a `to:` not in candidates → `.unresolvedPin(name:logicalPath:)`
  whose `description` contains both; `pinAll(from: "public/js", under:
  "x")` → `.pinAllOutsideLoadPaths`; `pinAll(from: "app/javascript/empty",
  under: "e")` with no candidates → `.unresolvedDirectory`; the other pins
  still resolve (problems do not abort).
- Later pin wins: `[.pin("application"), .pin("application", to:
  "other.js")]` → one `application` entry → `other.js`.
- `pinAll` from a non-`app/javascript` root: `pinAll(from:
  "vendor/javascript", under: "vendor")` and `pinAll(from:
  "app/assets/scripts/lib", under: "lib")` resolve through the prefix rule.

**`CumulusAssetsTests/ImportmapTagsTests`** (`@Suite("Importmap tags")`)
- Shape: rendering the resolved ADR map yields exactly
  `<script type="importmap" data-turbo-track="reload">{…}</script>\n<link
  rel="modulepreload" href="/assets/application.js">\n…\n<script
  type="module">import "application"</script>` — assert the first line
  starts with the script open tag, the `modulepreload` count equals the
  preloaded entries (the CDN pin with `preload: false` has none), and the
  last line is the module script.
- **JSON validity (the issue's first criterion):** slice between `>` and
  `</script>`, `JSONSerialization.jsonObject` → `["imports": [String:
  String]]` equal to the expected dictionary; the raw JSON text lists keys
  in declaration order (`application` before `@hotwired/turbo`; compare the
  `range(of:)` offsets).
- Escaping: a pin named `</script><script>alert(1)` with path `x.js` →
  the JSON contains `</script>` and no literal `</script>`
  before the real close tag; `JSONSerialization` still decodes the name
  back to the original string. An href `https://cdn.example/a?b=1&c=2` →
  `&amp;` in the `<link>` and `&` in the JSON.

**`CumulusAssetsTests/AssetLoadPathsTests`** — `logicalPrefix(of:)` table:
`app/javascript`→`""`, `app/javascript/`→`""`,
`app/javascript/controllers`→`controllers/`,
`app/javascript/controllers/admin`→`controllers/admin/`,
`vendor/javascript`→`""`, `app/assets/stylesheets`→`""`,
`app/assets/scripts/lib`→`lib/`, `app/assets`→nil,
`app/assets/tailwind`→nil, `public/js`→nil, `app`→nil. Consistency: for a
temp root with `app/assets/{stylesheets,tailwind}`, `app/javascript`,
`vendor/javascript`, every `roots(in:).relativePath` has `logicalPrefix ==
""`.

**`CumulusAssetsTests/TailwindTests`** — the five moved cases unchanged
(the `commandUsesWatchAlways…` case now calls `watchCommand`), plus:
`buildCommand` equals `[bin, "-i", <entry>, "-o",
<app>/app/assets/builds/tailwind.css, "--minify"]`; `build(in:path:)` with
no entry → `false` and no process; with an entry and a `bin/tailwindcss`
stub (`#!/bin/sh` that appends `"$@"` to `argv.txt` next to itself and
writes `/* built */` to the `-o` path) → `true`, the recorded argv equals
`buildCommand`'s tail, the output file exists; with an entry and no binary
on an empty `path` → `.tailwindNotFound(path:)` whose description contains
`bin/tailwindcss` and `PATH` (the issue's fifth criterion); a stub that
`exit 3`s → `.tailwindFailed(status: 3)`.

**`CumulusAssetsTests/AssetBuildTests`** — existing cases unchanged (no
entry file → `tailwindBuilt == false`, same `lines`). New: a root with the
entry file and the stub → `lines.first == "tailwind: built
app/assets/builds/tailwind.css"`, the manifest has `tailwind.css`, and the
digested file's contents are the stub's output; the same root with
`path: ""` and no `bin/tailwindcss` → `run` throws `.tailwindNotFound`
and writes no `public/assets/`.

**`CumulusCoreTests/AssetsTests`** (extend `withAssetRoot` with an
optional seed, or add `withJavaScriptRoot`: `app/javascript/application.js`,
`app/javascript/controllers/{index,application}.js`,
`vendor/javascript/turbo.min.js`; a `jsImportmap` constant of four pins +
`pinAll`; a `ImportmapProbe: Template` that writes
`context.importmapTags`, and its controller)
- `configure(importmap:)` without `application` → throws
  `.missingApplicationPin`; nothing is mounted (a later `GET /assets/x`
  falls to Vapor's 404, no asset warning).
- Development: `GET /probe` body contains `"application":"/assets/application.js"`,
  `"controllers":"/assets/controllers/index.js"`, `"controllers/application":…`,
  `"@hotwired/turbo":"/assets/turbo.min.js"`, `<link rel="modulepreload"
  href="/assets/application.js">`, and `data-turbo-track="reload"`;
  **then** write `app/javascript/controllers/toc_controller.js` and request
  again → `"controllers/toc_controller"` appears with no restart (ADR
  decision 3, per-request scan).
- Development, unresolved: a map pinning `missing.js` → the page still
  renders the other entries and `logs.warnings` contains exactly one line
  equal to `AssetError.unresolvedPin(name: "missing", logicalPath:
  "missing.js").description`; two requests → two warnings (per request, as
  the ADR says).
- Production: `AssetBuild.run` then boot → `/probe` body has every value
  digested (`/assets/application-<d>.js` where `<d>` is
  `AssetDigest.fingerprint` of the file), the CDN pin verbatim,
  `manifestLoads == 1` after three requests (resolved once at boot, not per
  request); production with a pin not in the manifest → `try app.testing()`
  throws `.unresolvedPin` (the server does not start; the description names
  the pin); production with `["App", "assets", "build"]` arguments and an
  unresolvable map boots (the ADR 0018 gate still applies).
- `renderContext(for:)` in `.testing`/`.development` with a manifest on
  disk still resolves to logical paths (the rewrite of
  `otherEnvironmentsIgnoreTheManifest` — not a regression: the property
  became a method taking the request).
- Command: `assets build` on a root with the entry file and a stub
  `bin/tailwindcss` → the first console line is `tailwind: built
  app/assets/builds/tailwind.css` and the manifest lists `tailwind.css`;
  on a root with the entry file and no binary (`PATH` scrubbed by passing
  `path: ""` — give `AssetsBuildCommand` an internal `path` override, or
  run the `AssetBuild.run` call directly) → the thrown error's description
  names `bin/tailwindcss` and `PATH`.

**`CumulusCoreTests/RenderedTests`** — one case: production app with a
manifest and an importmap, `encodeResponse(for:)` body contains
`<script type="importmap" data-turbo-track="reload">` and a digested
`application` path.

**`CumulusCLITests/FileSnapshotTests`** —
`takeWalksNestedDirectoriesAndHonoursExclusions` adds
`app/javascript/controllers/x_controller.js` and `vendor/javascript/turbo.min.js`
to the written files; the expected key set is unchanged (`vendor/` was never
watched; `app/javascript` is now excluded). Not a regression: ADR decision 5.

**`CumulusCLITests/NewCommandTests`** — `generatedTree` gains
`app/config/importmap.swift`, `app/javascript/application.js`,
`app/javascript/controllers/application.js`,
`app/javascript/controllers/index.js`, `vendor/javascript/turbo.min.js`,
`vendor/javascript/stimulus.min.js`, `vendor/javascript/stimulus-loading.js`,
`vendor/javascript/README.md` (the two-way tree test fails until it does).
`generatedFilesNeverPassPruneOrForce`'s `scanned == generatedTree.count`
still holds (the vendored files contain neither string — grepped). New
case `vendored JavaScript is copied byte for byte`: for each of the three
`.js` files, `Data(contentsOf: generated) == Data(contentsOf:
AppGenerator.templateRoot()/vendor/javascript/<file>)` (the generator round-trips
through `String`; this pins that nothing is lost). Extend
`dockerfileBuildsAssetsInTheBuildStage`: the `ADD --chmod=755
https://github.com/tailwindlabs/tailwindcss/releases/download/v${TAILWINDCSS_VERSION}/tailwindcss-linux-${TARGETARCH/amd64/x64} bin/tailwindcss`
line and `ARG TAILWINDCSS_VERSION=4.1.18` sit after `COPY . .` and before
`RUN swift build …`. `substitutesEveryPlaceholder` keeps passing (no
placeholder in the new files).

**Generated `Tests/AppTests/AppTests.swift`** (runs inside
`generatedAppBuildsAndServesThePage` when Mongo is reachable — the issue's
"CLI test uses a headless fetch"):
- `GET /` body contains `<link rel="stylesheet" href="/assets/tailwind.css"
  data-turbo-track="reload">`, `<script type="importmap"
  data-turbo-track="reload">` and `<script type="module">import
  "application"</script>` (the issue's sixth criterion).
- `the importmap is valid JSON and every pin is served`: slice the JSON out
  of the `GET /` body, `JSONSerialization` → `imports` has exactly the keys
  `application`, `@hotwired/turbo`, `@hotwired/stimulus`,
  `@hotwired/stimulus-loading`, `controllers`, `controllers/application`;
  then `GET` each value → `200` with `Content-Type` containing
  `javascript` and a non-empty body (`turbo.min.js` body starts with
  `/*!\nTurbo 8.0.23`). This is the "home page loads without console
  errors" proof available without a browser: every module the page will
  request exists and is served.

**Gate** — `bin/check`; `CUMULUS_GENERATOR_BUILD=1 swift test --filter
CumulusCLITests`; the container run named in step 8. All three in the PR
body.

## Non-Goals

- **No Turbo Streams, no `turbo-rails`/Action Cable JS, no `TurboStream`
  response builders, no `Accept: text/vnd.turbo-stream.html` negotiation** —
  M4 (PRD §4.4). Vendor plain `@hotwired/turbo`, not turbo-rails' bundle.
- **No Stimulus controllers in the template** (no `hello_controller.js`,
  nothing Prose-shaped) and no `data-controller` on the generated home page
  — Prose's controllers are #123–#125's. No `lexxy`, `activestorage`,
  `actioncable` pins.
- **No JS bundling, minification, source maps, SRI/`integrity`
  attributes, CSP nonces** (Prose's CSP is disabled; ADR out-of-scope list).
- **No `cumulus assets build` / `cumulus assets vendor` CLI subcommand**
  (ADR "Rejected"); the Tailwind build lives only in `App assets build`.
- **No Dockerfile work beyond the three download lines** — no `--checksum`
  (#119's "SHA-256 checked" criterion), no `bin/docker-entrypoint`, `db
  prepare` at start, `/up`, non-root user, compose, `.dockerignore`. Say in
  the PR body that #119 owns them.
- **Do not grow `CumulusFixtures`** with an importmap, JS files or
  `data-turbo-track` — every end-to-end proof above lives in
  `CumulusCoreTests` on a temp root and in the generated app's tests; the
  fixture's README growth rule forbids additions that are not the only
  place a subsystem can be integration-tested.
- **Do not change `configure()`'s signature** (make it throw, add a
  defaulted `importmap:` parameter) — six existing call sites and the
  fixture depend on it; `configure(importmap:)` is the second spelling.
- **Do not move `runToCompletion` out of the CLI** or add a `Process`
  extension; the private wait inside `Tailwind.build` is the second copy
  (the first duplicate is in `CumulusTemplatesTests`, by prior decision).
  If a third appears, file a chore.
- **Do not cache the development load-path scan or the resolved map**
  per process (ADR decision 3), and do not watch `app/javascript` in
  `cumulus dev` (ADR decision 5).
- **Do not sort the importmap JSON keys or use `JSONEncoder`** —
  declaration order is the ADR's rule and `stimulus-loading.js` reads the
  map from the page.
- **Do not rename `app.assets` to `app.cumulus.assets`** — #156 owns that
  ADR question.
- **Do not edit ADR 0011** to record the Turbo patch version; the vendored
  README is where decision 5 puts it.
- **Do not add `preload`/`entry_point` variants, `pin(... to:)` sniffing
  for `https://`, an `importmap.json` loader, or a result builder** (ADR
  "Rejected" / decision 4).

## Risks

- **The generated Dockerfile would break without the download step**
  (Understanding 5). The `ADD`+`${TARGETARCH/amd64/x64}` form needs the
  Dockerfile frontend ≥ 1.7, which `# syntax=docker/dockerfile:1` resolves
  to on any current Docker; an older daemon without BuildKit would fail at
  the substitution, not silently. The download is ~100 MB per build (cached
  by BuildKit per URL); #119 adds `--checksum`.
- **`Process` in a library target on Linux.** The handler-first wait is
  the only shape that returns reliably (`Sources/cumulus/Subprocess.swift`
  header; re-probed 2026-09-23). Inheriting stdio is fine for the command;
  tests must not pipe the stub's output or they must drain it inside the
  wait. The container run in step 8 is the proof.
- **The stub script and `PATH`.** `Tailwind.locate` prefers
  `bin/tailwindcss` in the app, so tests never depend on the developer's
  `PATH`; but `AssetsBuildCommand` reads the real `PATH`, and on this
  machine `tailwindcss` on `PATH` is an rbenv shim that exits non-zero
  without output (memory, verified) — a Core command test that relies on
  "no binary found" must scrub `PATH` (`path: ""`) or it will see
  `.tailwindFailed` instead. Give the command an internal `path` seam.
- **Per-request scan in development** reads every load path on every
  rendered page. A few dozen files; ADR accepted it. If a port page ever
  shows it, that is a measured follow-up, not a cache added here.
- **`encodeResponse` can now throw `AssetError.duplicateLogicalPath`** in
  development (Understanding 3). It surfaces as Vapor's 500 with the
  message; the same tree fails `App assets build` with the same message.
- **`String` round-trip of vendored files.** `AppGenerator.generate` decodes
  every template file as UTF-8 and runs placeholder substitution. The three
  files are valid UTF-8 (the `©` in Turbo's banner) and contain no
  placeholder; the byte-equality test guards both. A future binary asset in
  the template would need a generator change — not this issue.
- **Generated-app build time.** `exclude: ["assets", "javascript"]` is
  required or SwiftPM warns about every `.js` under `app/`; `vendor/` is
  outside the target path and needs nothing. The nested build already takes
  ~3 min; the `CumulusAssets` dependency adds `CumulusView` + `CumulusAssets`
  to the CLI's link, both small.
- **Swift 6 and the global `let importmap`.** `Importmap` must be
  `Sendable` (it is a struct of `String`/`Bool`/enum) or the generated app
  fails under strict concurrency; the generator build test catches it.
- **`stimulus-loading.js` regex** matches `^controllers/.*_controller$` on
  the map's keys and strips `_controller`, so `index.js` → `controllers`
  (not a controller) and `controllers/application` (no `_controller`) are
  skipped at runtime — which is why the map must contain the `controllers`
  key itself (Prose's `import "controllers"`), pinned in `ImportmapTests`.
- **Browser behaviour is not tested.** No browser in CI; the proof is
  "every module the page imports is served". A real page load is the manual
  step 9 (`cumulus dev` + the browser console) and #127's demo.

## Complexity Assessment

**medium** — agree with the label, at its heavier end: the pieces are each
small and follow patterns that exist (#116's temp-root tests and boot
handler, #114's command tests, the CLI's process wait), but there are many
of them across five targets plus the template, the generator-build test
costs three minutes per run, the Tailwind move adds a real subprocess to a
library target (Linux proof required), and the Dockerfile consequence of
making the Tailwind error fatal was not in the issue text and had to be
discovered.
