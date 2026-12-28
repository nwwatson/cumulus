# 0011 — Assets: digested paths through `RenderContext`, a Swift importmap, vendored Hotwire, Tailwind release build

**Status:** accepted · 2026-09-24 · decided in #115 (M1); implemented by
#116 (digest, manifest, serving, `assetPath`) and #117 (importmap, vendored
JS, Tailwind release); the Dockerfile step lands in #119

Prose's layout ends its `<head>` with `stylesheet_link_tag :app,
"data-turbo-track": "reload"` and `javascript_importmap_tags`
(`app/views/layouts/application.html.erb:38–39`). Its public pages run
Stimulus controllers (theme toggle, infinite scroll over Turbo Frames, TOC,
code highlight, X-post widget) pinned by `config/importmap.rb`, which also
pins highlight.js from a CDN with `preload: false`. M1's acceptance is a
production-shaped deploy, so those files need content-hashed URLs and
immutable cache headers. This record settles the whole pipeline and the two
`RenderContext` members it needs.

What the survey of Prose ruled *out*: none of its CSS uses `url()` (no CSS
URL rewriting), no JS file uses a relative import (bare importmap names
suffice), its content security policy is disabled (no nonce on the inline
importmap), and `:app` is four stylesheets — `tailwind.css`,
`application.css`, `syntax_highlight.css`, `actiontext.css`.

## The app-developer surface

```swift
// app/config/importmap.swift — Rails analogue: config/importmap.rb
import CumulusAssets

let importmap: Importmap = [
    .pin("application"),                                   // app/javascript/application.js
    .pin("@hotwired/turbo", to: "turbo.min.js"),           // vendor/javascript/
    .pin("@hotwired/stimulus", to: "stimulus.min.js"),
    .pin("@hotwired/stimulus-loading", to: "stimulus-loading.js"),
    .pinAll(from: "app/javascript/controllers", under: "controllers"),
    .pin(
        "highlight.js",
        url: "https://cdn.jsdelivr.net/npm/@highlightjs/cdn-assets@11.11.1/es/highlight.min.js",
        preload: false),
]
```

```swift
// app/config/configure.swift
func configure(_ app: Application) async throws {
    // Mounts /assets and registers the `assets build` command.
    try app.assets.configure(importmap: importmap)
    app.middleware.use(
        FileMiddleware(
            publicDirectory: app.directory.workingDirectory + "public/",
            cachePolicy: .noCache))
    try routes(app)
}
```

```html
<!-- app/views/layouts/public.html — the Prose port of lines 38–39 -->
<link rel="stylesheet" href={ context.assetPath("tailwind.css") } data-turbo-track="reload">
<link rel="stylesheet" href={ context.assetPath("application.css") } data-turbo-track="reload">
<link rel="stylesheet" href={ context.assetPath("syntax_highlight.css") } data-turbo-track="reload">
<link rel="stylesheet" href={ context.assetPath("actiontext.css") } data-turbo-track="reload">
{ context.importmapTags }
```

```dockerfile
# build stage, after `swift build -c release --product App` (#119)
RUN .build/release/App assets build
```

Prose's `app/javascript/controllers/index.js`
(`eagerLoadControllersFrom("controllers", application)`) and
`controllers/application.js` port verbatim: the vendored
`stimulus-loading.js` discovers controllers from the importmap in the page.
The one JS line that changes is `application.js`'s
`import "@hotwired/turbo-rails"` → `import "@hotwired/turbo"`
(turbo-rails' extras are Action Cable stream sources, M4).

## Decision 1 — the `RenderContext` members

```swift
public struct RenderContext: Sendable {
    /// Logical asset path → the path it is served at. Filled from the
    /// production manifest; empty in development and testing, where every
    /// asset is served under its logical name. Pulled by M1, ADR 0011.
    let assetPaths: [String: String]

    /// The importmap `<script type="importmap" data-turbo-track="reload">`,
    /// one `<link rel="modulepreload">` per preloaded pin, and
    /// `<script type="module">import "application"</script>`.
    ///
    /// Rails analogue: `javascript_importmap_tags`. Pulled by M1, ADR 0011.
    public let importmapTags: SafeHTML

    public init(
        assetPaths: [String: String] = [:],
        importmapTags: SafeHTML = SafeHTML(trusted: "")
    )

    /// The path to serve `logicalPath` at: `/assets/<name>-<digest>.<ext>`
    /// in production, `/assets/<logicalPath>` otherwise.
    ///
    /// Rails analogue: `asset_path`. An unknown path is not an error at
    /// render: it returns `/assets/<logicalPath>`, which the asset
    /// middleware answers with a 404 that logs the missing name.
    public func assetPath(_ logicalPath: String) -> String
}
```

This passes all four growth-policy tests. A page in the current milestone
cannot render without it. Both stored members are `let`s set once in
`Rendered.encodeResponse`. It goes through this ADR. Both are plain values: a
dictionary and a `SafeHTML`, with nothing typed to the request. `assetPaths`
is internal so templates have one spelling (`assetPath(_:)`), not two.

**An unknown asset does not throw.** Propshaft raises `MissingAssetError`
at render. `render(into:context:)` does not throw (ADR 0004), and
`CumulusView` has no logger, so a miss returns the undigested path. The
asset middleware, which does have a logger, turns the resulting request into
a 404 that says `asset "x.css" is not in the manifest — run App assets build`
(production) or lists the load paths it searched (development). #116 pins
both messages in tests.

**The name** is `assetPath(_:)`, after Rails' `asset_path`. It says it
returns a path, which neither `asset(_:)` (the issue's sketch) nor PRD
§4.4's seed wording `path(asset:)` does.

## Decision 2 — digest, manifest, where the build runs

- **The digest stays FNV-1a 64**, 16 hex characters, with a test vector
  pinned (#116). The note in `AssetDigest.swift` that it "swaps to SHA-256"
  is retired by this record. The digest is a cache-buster: the only failure
  is an old and a new version of one file colliding, about 2⁻⁶⁴ per change,
  and no security property depends on it. Propshaft uses SHA-1 for the same
  job. SHA-256 would force one of two things. Either `CumulusAssets` declares
  swift-crypto directly, and the CLI, which links it (below), compiles
  BoringSSL on Linux. Or `CumulusAssets` stays on top of Vapor, which the
  graph change below rules out.
- **The manifest** is `public/assets/.manifest.json`, the same name
  Propshaft uses. It maps logical path → served path, with keys sorted so the
  output is stable. The asset middleware only serves paths listed in the
  manifest, so the manifest itself is never served.
- **The build is a command in the app binary**: `App assets build` (a Vapor
  `AsyncCommand`, registered by `app.assets.configure`). The Docker build
  stage already has the release binary and has no `cumulus` CLI, and Rails
  does the same with `bin/rails assets:precompile`. Locally,
  `swift run App assets build`. There is no `cumulus assets` subcommand in
  M1 (see Rejected).
- **What the build does, in order:**
  1. If `app/assets/tailwind/application.css` exists, run Tailwind (decision
     6).
  2. Scan the load paths (decision 3). Two files with the same logical path
     are an error naming both.
  3. Write `public/assets/<stem>-<digest>.<ext>` for each file not already
     present.
  4. Delete digested files the new manifest no longer names. The command
     owns that directory, and a Docker image never shares it with an older
     release.
  5. Write the manifest if it changed. With unchanged inputs it writes
     nothing and says so.

## Decision 3 — load paths and serving

**Load paths**, as in Propshaft:
- each immediate subdirectory of `app/assets` except `tailwind/` (the
  Tailwind *source*);
- `app/javascript`;
- `vendor/javascript`.

A logical path is the file's path relative to its load-path root:
`app/assets/stylesheets/application.css` → `application.css`,
`app/javascript/controllers/toc_controller.js` →
`controllers/toc_controller.js`.

**`public/` is not digested.** The issue sketch proposed it, but Propshaft
does not do it, and `robots.txt`, `icon.png` and `404.html` are reached by
fixed URLs. Tailwind's output moves from `public/tailwind.css` to
`app/assets/builds/tailwind.css` (the tailwindcss-rails location), so it is
an ordinary digested asset.

**Serving:** a Cumulus asset middleware owns the `/assets/` prefix and never
falls through to `FileMiddleware`. A `/assets/` path it cannot serve is its
404, and it logs that 404. It has to be Cumulus's own middleware for two
reasons: `FileMiddleware` takes one cache policy per instance, and it cannot
serve from several load paths in development.

| | development and testing | production |
|---|---|---|
| `context.assetPath("x.css")` | `/assets/x.css` | `/assets/x-<digest>.css` (from the manifest) |
| `/assets/*` served from | the load paths | `public/assets/`, manifest entries only |
| `/assets/*` `Cache-Control` | `no-cache` (revalidated with an ETag) | `public, max-age=31536000, immutable` |
| other `public/` files | `no-cache` | `no-cache` |
| importmap | rebuilt per request from a load-path scan | resolved once when the server starts |
| unresolvable pin | logged as a warning per request | the server does not start; the error names the pin |
| manifest | ignored, even when present | required when `serve` starts; `App assets build` runs in any environment |
| Tailwind | `cumulus dev` watches into `app/assets/builds/` | `--minify` once, inside `App assets build` |

**Un-digested `public/` files get `no-cache`.** Rails 8 gives every public
file a one-year max-age. For `robots.txt` that is simply stale after a
deploy. The rule here has no middle ground: a digested URL is cached
forever, and a fixed URL is revalidated every time, which costs a 304.

**Development ignores a manifest that happens to exist.** A local
`App assets build` left in `public/assets/` would otherwise shadow edits.
That is the classic Rails bug with stale precompiled assets.

**The importmap is rebuilt per request in development** because JS edits
must not restart the server (decision 5 excludes `app/javascript` from the
`cumulus dev` watcher). A controller file added in development therefore
appears on the next page load. The scan covers a few dozen files.

## Decision 4 — the importmap

**Shape.** `Importmap` is `ExpressibleByArrayLiteral` over `Importmap.Pin`:

```swift
public struct Importmap: Sendable, ExpressibleByArrayLiteral {
    public struct Pin: Sendable {
        /// `pin "name", to: "file.js"`. `to` defaults to `"<name>.js"`,
        /// a logical asset path resolved through the manifest.
        public static func pin(_ name: String, to logicalPath: String? = nil, preload: Bool = true) -> Pin
        /// `pin "name", to: "https://…"`. Passed through, never digested.
        public static func pin(_ name: String, url: String, preload: Bool = true) -> Pin
        /// `pin_all_from "dir", under: "prefix"`.
        public static func pinAll(from directory: String, under prefix: String, preload: Bool = true) -> Pin
    }
    public init(arrayLiteral pins: Pin...)
}
```

- **CDN pins are allowed.** Prose has one. A CDN pin is a separate case
  (`url:`) rather than a `to:` string sniffed for `https://`, which is the
  typed version of importmap-rails' behaviour.
- **`preload` defaults to `true`, as in importmap-rails 2.** A preloaded pin
  emits `<link rel="modulepreload">`.
- **What Swift buys, stated honestly:** the issue said a typo in a pin name
  would be a compile error. It is not. Names and targets are strings. What
  Swift buys is:
  - a typed structure, where `to:` and `url:` are different cases and
    `preload` is a `Bool`;
  - no configuration parser;
  - a production check when the server starts: every `to:` and every
    `pinAll` directory must resolve against the manifest.

**`pinAll`** takes an app-relative directory (Rails parity), which must lie
under a load path. It is resolved by string, with no filesystem access in
production. The directory's logical prefix is its path relative to the load
path (`app/javascript/controllers` → `controllers/`). Each `.js` logical
path under that prefix becomes a pin named `<under>/<relative path without
.js>`. `index.js` maps to `<under>` itself, as in importmap-rails, which is
what makes Prose's `import "controllers"` work. The candidate list comes from
the manifest keys in production and from the load-path scan in development,
through the same code. No build-plugin table is generated.

**Rendering.** `importmapTags` contains:
- `<script type="importmap" data-turbo-track="reload">`, whose JSON is
  `{"imports":{…}}`. Pins appear in declaration order, and `pinAll`
  expansions are sorted by name. `<` is escaped as `<`, so no pin can
  close the script.
- the `modulepreload` links.
- `<script type="module">import "application"</script>`.

A map with no pin named `application` is an error when the server starts.
The entry point is fixed, since M1 has one layout family.

## Decision 5 — vendored Turbo and Stimulus

`cumulus new` ships `vendor/javascript/` containing:
- `turbo.min.js`: the plain `@hotwired/turbo` ESM build, **at the Turbo 8.0.x
  version turbo-rails 2.0.23 bundles**, which is what Prose runs;
- `stimulus.min.js`: **Stimulus 3.2.2**, from stimulus-rails 1.3.4;
- `stimulus-loading.js`: from stimulus-rails 1.3.4, MIT;
- `README.md`.

#117 records the exact Turbo patch version, read from the file's banner, in
the README. The README also holds the update procedure: one `curl` per file
from jsDelivr, with the `//# sourceMappingURL` line stripped (the map is not
vendored), and a note to bump the versions it records.

The generated app also gains:
- `app/javascript/application.js`, which imports Turbo and `controllers`;
- `controllers/application.js`, which starts Stimulus;
- `controllers/index.js`, the Prose/stimulus-rails file.

The generated `Package.swift` excludes `javascript` from the `App` target,
because SwiftPM warns about files it does not handle. `cumulus dev`'s
watcher excludes `app/javascript` so a JS edit does not rebuild Swift.

## Decision 6 — Tailwind release build

`App assets build` runs `tailwindcss -i app/assets/tailwind/application.css
-o app/assets/builds/tailwind.css --minify` before it digests. The binary is
found the way `cumulus dev` finds it today: `bin/tailwindcss`, then `PATH`.
That logic moves from `Sources/cumulus/Dev/Tailwind.swift` into
`CumulusAssets`, and the CLI links it. If the entry file exists and no binary
is found, the build fails with an error naming both places it looked.

In the Dockerfile (#119), the build stage downloads the standalone binary
from Tailwind's GitHub releases into `bin/tailwindcss`. The version is pinned
by an `ARG`, defaulting to **4.1.18**, the version Prose's `Gemfile.lock`
resolves. The architecture comes from `TARGETARCH` (`x64` or `arm64`). Node is
not involved (PRD §1).

## Decision 7 — `data-turbo-track="reload"`

Turbo Drive compares the `[data-turbo-track="reload"]` elements in `<head>`
between the current page and the one it fetched. If they differ, it does a
full page load. A deploy changes every digested `href` and the importmap
JSON, so the stylesheet `<link>`s and the importmap `<script>` both carry the
attribute. The stylesheet links carry it because the layout writes it. The
importmap script carries it because `importmapTags` always emits it. In
development the paths never change, so Turbo never reloads for this reason,
which is correct because there is no deploy.

## The dependency graph changes

`CumulusAssets` depends on `CumulusView` only, and holds the Foundation-only
parts:
- the digest;
- the load-path scan;
- the manifest read and write;
- the build;
- `Importmap` and its rendering;
- `Tailwind`.

`CumulusCore` now depends on `CumulusAssets` (the edge used to run the other
way) and holds the Vapor parts:
- `app.assets`;
- the asset middleware;
- the `assets` command;
- filling in `RenderContext` in `Rendered.encodeResponse`.

`cumulus-cli` depends on `CumulusAssets` to reuse `Tailwind.locate`.

The reason for the flip: `Rendered` lives in Core (ADR 0006) and must build
the asset part of every `RenderContext`. With the old edge, Core would need
a per-request provider closure registered by `CumulusAssets`. That is an
open hook into a type whose doc comment calls itself "a fence, not a bag".

**No package is added.** `CumulusView` and `CumulusAssets` both stay free
of Vapor.

## Rails analogue and the divergence

Propshaft (`asset_path`, `assets:precompile`, load paths, `.manifest.json`),
importmap-rails (`pin`, `pin_all_from`, `javascript_importmap_tags`),
tailwindcss-rails (`app/assets/builds`, `tailwindcss:build`), stimulus-rails
(`stimulus-loading`). Where Cumulus diverges:

1. **The importmap is a Swift array literal**, checked when the server
   starts in production, not a Ruby DSL evaluated when Rails boots.
2. **An unknown asset gives a logged 404, not an exception at render**,
   because render does not throw.
3. **There is no `stylesheet_link_tag`.** The layout writes HTML and only
   the path comes from the framework (ADR 0002). `:app` becomes an explicit
   list.
4. **Two files with the same logical path are an error**, not
   first-wins.
5. **Nothing is digested in development.**
6. **No gem supplies the JS.** The files are vendored at pinned versions.
7. **Templates reach the manifest only through `RenderContext`**, never the
   filesystem.

## Rejected

- **A result builder (`Importmap { Pin(…); PinAll(…) }`)**: more magic than
  it's worth for a flat list. An array literal reads the same and costs no
  builder type-checking.
- **An `importmap.json` file parsed when the app boots**: a second
  configuration language, and `pinAll` would need invented keys.
- **The template plugin checking `assetPath("…")` literals against
  `app/assets` at build time**: more magic than it's worth. The plugin sees
  only its target's files, and the check would couple CumulusTemplates, which
  must stay dependency-free, to the asset pipeline.
- **Throwing on an unknown asset at render (Propshaft parity)**: it would
  change the non-throwing render signature of ADR 0004 for one member.
- **SHA-256**: see decision 2. It needs either a direct swift-crypto
  dependency compiled into the CLI or a Vapor-bound `CumulusAssets`, and it
  buys nothing a cache-buster uses.
- **Keeping `CumulusAssets → CumulusCore` and giving Core a context-provider
  hook**: it opens `RenderContext` construction to closures. The fence
  exists to prevent exactly that.
- **`cumulus assets build` in the CLI, or a CLI wrapper around the app
  command**: the Docker build stage has no CLI, and a local wrapper serves no
  Prose need. Precompiling locally is also what produces stale-asset bugs.
- **Digesting in development (Propshaft computes digests on the fly)**:
  a per-request cost with no development consumer.
- **Digesting `public/`**: its files are reached by fixed URLs.
- **Generating `controllers/index.js`**: vendoring `stimulus-loading.js`
  lets Prose's file port verbatim.
- **A `cumulus assets vendor` command**: three files updated about once a
  year. A README procedure is honest and costs nothing.

## Consequences

- `RenderContext.swift` gains the three members above (#116 lands them). Its
  doc comment loses "asset paths (M1)" from the future candidates **in the
  PR that records this ADR**.
- `AssetDigest.swift`'s SHA-256 note is replaced by a pointer to this record
  (#116).
- #116 and #117 lose `needs-adr` and implement against this record. #117's
  "Tailwind release build" criterion now reads `-o
  app/assets/builds/tailwind.css` and runs inside `App assets build`. #116's
  `cumulus assets build [dir]` becomes `App assets build`, and its
  `public/**` input is dropped.
- `cumulus new`: layout, `configure.swift`, `importmap.swift`,
  `app/javascript/`, `vendor/javascript/`, `Package.swift`'s exclude, and
  `.gitignore` gains `public/assets/` and `app/assets/builds/*` (keeping
  `.keep`). `Dev/Tailwind.swift`'s output path and `FileSnapshot`'s
  exclusions change with it.
- CumulusFixtures' layout switches to `context.assetPath`, and its tests
  render it with a fixture manifest.
- The cumulus-conventions skill gains an "Assets" section.
- Out of scope, as before: image variants and uploads (M5), CSS `url()`
  rewriting (no Prose need, file a gap if a port hits one), pre-compressed
  gzip/brotli (gzip: done since, by ADR 0115), asset hosts and CDN prefixes, CSP nonces (Prose's CSP is
  disabled), Turbo Streams (M4).
