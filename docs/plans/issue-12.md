# Issue #12: cumulus new <app>: generate a runnable application

## Understanding

Replace the `New` placeholder in `Sources/cumulus/CLI.swift` with a real
generator: `cumulus new <name> [--path <cumulus-checkout>]` copies a
checked-in application template tree into a new directory, substitutes a
handful of placeholders, and the result is a Rails-shaped SwiftPM package
that builds through `CumulusTemplatePlugin` and serves one page (layout +
one component) via the ADR 0006 `Controller`/`render(_:)` bridge. The
template tree ships as real files (SwiftPM resources on the `cumulus-cli`
target), and a generator test generates into a temp dir and builds the
result, on both CI platforms.

Criterion by criterion, with the interpretation this plan takes:

| Criterion | State on master | Interpretation / remaining |
|---|---|---|
| Scaffolds "the tree above" | Placeholder prints "lands in M0" | The tree in **Files to Touch → generated tree**, with three trims explained below (importmap, vendored JS, per-environment config files) |
| `--path` pins a local path dependency | — | `.package(name: "cumulus", path: …)`; **`name:` is required** (verified: the path's last component is otherwise the identity, and this repo is routinely checked out under a worktree name, which breaks `package: "cumulus"` product references). The path is written **relative to the app directory** so the Prose port can commit its `Package.swift` |
| Generated app builds and serves a page through the compiled-template pipeline | — | Verified with a prototype against this worktree (below); the generated `AppTests` boots the app and asserts the component's markup |
| `bin/setup`, Dockerfile, CI workflow mirror this repo | Repo has `bin/setup`, `bin/check`, `.github/workflows/ci.yml`; **no Dockerfile** | `bin/setup`/`bin/check`/`ci.yml` mirror the repo's three-step gate literally. There is nothing to mirror for the Dockerfile; it follows the CI image (`swift:6.2-noble` build stage, `ubuntu:noble` runtime) and is *not* built by any test — deployment verification is M1 (draft 04 says so explicitly) |
| Templated files live as real files in the CLI target | — | `Sources/cumulus/AppTemplate/**` declared `resources: [.copy("AppTemplate")]`, read via `Bundle.module` |
| Replaces the placeholder | — | `New` moves to `New.swift`; the other three placeholders stay |

**Verified during planning (Swift 6.4 / Xcode 26 on macOS; `swift:6.2-noble`
in Docker for the Linux half):**

1. **Executable-target resources work on both platforms.** A `.copy`
   directory resource on an `executableTarget` is reachable through
   `Bundle.module` from `swift run`, from a test target that `@testable
   import`s the executable module, and (on Linux) from the built binary
   copied elsewhere on the same machine. Dotfiles (`.gitignore`), dot-dirs
   (`.github/`), `.keep` files and *empty* directories all survive the
   copy — no `_gitignore` renaming scheme is needed. `.swift` files inside
   the resource directory are resources, not sources (no warning, not
   compiled), and `swift format lint --recursive Sources` **does** lint
   them — which is a feature: the template Swift must be lint-clean, so
   the generated app's own `bin/check` passes.
2. **The generated package shape.** A prototype app with
   `.package(name: "cumulus", path: "<this worktree>")`, an
   `executableTarget(name: "App", path: "app", exclude: ["assets"],
   plugins: [.plugin(name: "CumulusTemplatePlugin", package: "cumulus")])`,
   three templates under `app/views/`, the ADR 0006 controller, and a
   `Tests/AppTests` boot test built (`swift build --build-tests`, 2 min 38 s
   wall on an M-series Mac from a cold `.build`, ~100 s of it compiling) and
   its test passed (`GET /` contains
   `<p class="greeting">Hello, world!</p>`), with **zero warnings**.
   The plugin found the views root at `app/views` (first `views` directory
   under the target directory) exactly as `Plugins/CumulusTemplatePlugin`
   documents.
3. **Where `config/` can live — the one place the issue's tree cannot be
   taken literally.** SwiftPM compiles only files under a target's `path:`;
   `sources: ["../config"]` is *silently ignored* (probed: `configure`
   fell out of scope). The two ways to get a root-level `config/` with
   Swift in it both cost something: `path: "."` + `sources: ["app",
   "config"]` makes macOS's swiftbuild print `no rule to process file
   …html` for every template on every build and warns about
   `Tests/AppTests/AppTests.swift` as unhandled; `path: "."` + an
   `exclude:` list builds clean but warns for **every** root file not in
   the list (probed with a stray file), so each `docker-compose.yml`,
   `LICENSE`, `Procfile` the Prose port adds becomes a SwiftPM warning
   until listed. **This plan puts the boot Swift in `app/config/`**
   (`app/config/configure.swift`, `app/config/routes.swift`) and keeps
   `path: "app"` — warning-free, no exclude list to maintain, the `config/`
   grouping survives one level down. ADR 0006's `// config/routes.swift`
   comment becomes `// app/config/routes.swift`; that is a sample-comment
   path, not a decided edge, so no ADR change. **Flag for the gate:** if
   the maintainer wants `config/` at the root regardless, the alternative
   is `path: "."` with the exclude list; nothing else in this plan changes.
4. **A nested `swift build` runs from inside `swift test`.** A Swift
   Testing case spawning `/usr/bin/env swift build --package-path …` via
   `Process` succeeded on macOS with the inherited environment. Not
   re-probed on Linux (the outer `swift test` there sets nothing exotic);
   see Risks.
5. **No tag exists in this repo** (`git tag` is empty), so the non-`--path`
   mode must pin `branch: "master"` on
   `https://github.com/nwwatson/cumulus.git`.
6. The generated templates import `CumulusView` (codegen emits `import
   CumulusView`), the controller imports `CumulusCore` and `Vapor`; the
   umbrella product `Cumulus` covers both, and Vapor is declared explicitly
   because `CumulusCore` does not re-export it (ADR 0006 / #50 plan).

**Three scope trims, stated plainly (CLAUDE.md "honest about gaps"):**

- **No importmap file.** The pin format (`config/importmap.rb` in Rails) is
  CumulusAssets' M1 design and has no ADR; generating a file in a format
  M1 will define is inventing app-facing surface. Nothing in the M0 page
  needs JavaScript.
- **No vendored Turbo/Stimulus JS.** The only source would be downloading
  `@hotwired/turbo` and `@hotwired/stimulus` distributions from a CDN at
  authoring time and committing them into the CLI's resources; the M0
  page does not use them, and where they are vendored from is exactly the
  question CumulusAssets (M1, PRD §4.4) answers. The issue's M0 note says
  "vendored JS only" — this plan trims that further and says so.
- **No `config/environments/{development,test,production}.swift`.** There
  is no Cumulus configuration-loading API (no ADR); the generated app uses
  Vapor's `Environment` (`--env production`, `app.environment`) — plain
  Vapor, no new surface. "dev/test/prod configuration" in M0 is the
  Dockerfile's `--env production` and the test target's `.testing`.

**What ships for assets in M0:** `app/assets/tailwind/application.css`
(Tailwind v4 CSS-first entry, `@import "tailwindcss";` — the "config"
#13 checks for before starting the standalone CLI; no `tailwind.config.js`,
which is the v3 form), `public/` served by Vapor's `FileMiddleware`, a
`<link rel="stylesheet" href="/tailwind.css">` in the layout (a 404 until
Tailwind runs; harmless), and `.gitignore` ignoring `public/tailwind.css`.
No digesting, no `path(asset:)` — M1.

**What the generated app says about `cumulus dev` (#13, out of scope):**
`bin/setup` does *not* call it. The generated `README.md` shows the
issue's `bin/setup && cumulus dev` line and states that `cumulus dev`
arrives with #13; until then the app runs with `swift run App serve` and
the `cumulus` binary itself is run from the framework checkout as
`swift run cumulus …` (nothing installs it on `PATH` in M0).

**Naming choices the generator makes** (so the implementer does not
re-decide them): the executable target and module are `App` (Vapor's
convention; the app *name* appears only in the package `name:` and the
README, so the Swift is identical for every app and needs no
substitution); the entry point is `enum Entrypoint` (not `App`, to avoid
shadowing the module); the layout is `application.html` →
`LayoutsApplication`, referenced as `Layouts.Application` through the
same glue file the fixture carries until #47; the page is
`pages/home.html` → `PagesHome` and the component
`components/greeting.html` → `Greeting`, matching CumulusFixtures and ADR
0006 (draft 04's `app/views/home/index.html` example should be aligned to
`app/views/pages/home.html` when #27 is filed — note it in the PR, do not
edit the draft here).

Nothing makes the issue unimplementable; the plan proceeds.

## Milestone

**M0 — Compiler + skeleton.** PRD §5's M0 acceptance is written in terms
of this command: "`cumulus new hello` builds and serves a compiled-template
page with a layout and one component", and PLAN.md's ladder row reads
"clone → `bin/setup` → `cumulus dev` → …". The Prose need is PRD §3 /
PLAN.md "The Prose port": the port repo *is* `cumulus new prose`,
consuming Cumulus as a local path dependency while both evolve — the
`--path` mode exists for that repo and no other reason. #13 (`cumulus
dev`) and #27 (the M0 demo) are blocked on this.

## ADR Coverage

**No new app-developer-facing API is introduced.** Everything the
generated app writes is covered, or is not framework API:

- `struct PagesController: Controller`, `render(PagesHome(…))`,
  `app.get(use: PagesController().home)`, explicit `import Vapor` —
  **ADR 0006** (accepted 2026-09-17), including its "Consequences" line
  that #12 generates this shape.
- `@template`, `@layout(Layouts.Application(…))`, `children: Slot`,
  `@children`, `<Greeting name="world" />`, `{ expr }` — **ADR 0002 / 0004**.
- `plugins: [.plugin(name: "CumulusTemplatePlugin", package: "cumulus")]`
  and the `views/` discovery rule — #10's plugin, documented in the
  conventions skill; no ADR needed for a `Package.swift` line.
- `Layouts` typealias glue — the same #11 glue, deleted by #47.
- `Entrypoint.main`, `configure(_:)`, `routes(_:)`, `FileMiddleware`,
  `Environment`, `withApp`/`app.testing()` — Vapor and VaporTesting API.
- The CLI's own flags (`cumulus new <name> --path`) are the issue's stated
  API and PRD §4.6's; a CLI flag is not an app-developer *code* surface,
  and this repo has never ADR'd one (#10's compiler tool CLI was not).

**Deliberately not generated because no ADR covers them:** a
configuration-loading API (`config/environments/*`), the routes builder
(ADR 0006 defers it to an M1 sibling), importmap pins and asset helpers
(CumulusAssets, M1). If the gate wants any of these in the generated app,
that is `/design-api` first, not a generator change. Nothing here needs
`/design-api`.

## Files to Touch

### Framework repo

- `Package.swift` — `cumulus-cli` gains `resources: [.copy("AppTemplate")]`
  (path stays `Sources/cumulus`). New
  `.testTarget(name: "CumulusCLITests", dependencies: ["cumulus-cli"])`
  (mirrors how `CumulusTemplateCompilerTests` depends on an executable
  target). No new package dependency; the generator is Foundation +
  ArgumentParser.
- `Sources/cumulus/CLI.swift` — `New` is removed from this file (stays in
  `subcommands:`); `Generate`, `Dev`, `Routes` placeholders untouched.
- `Sources/cumulus/New.swift` (new) — `struct New: ParsableCommand`:
  `@Argument var name: String` (a path, like `rails new path/to/app`; the
  app name is its last component), `@Option(name: .long) var path:
  String?` (help: "Use a local Cumulus checkout as a path dependency"),
  `run()` builds an `AppGenerator` and prints each created path relative
  to the destination, Rails `create` style. `///` doc names `rails new`
  and the divergence (plugin wired, typed templates).
- `Sources/cumulus/AppGenerator.swift` (new) — the pure generator:
  `struct AppGenerator` with `destination: URL`, `appName: String`,
  `cumulusDependency: CumulusDependency` (an enum: `.path(String)` holding
  the *relative* path to write, `.gitBranch` for the URL + `master` form);
  `static func templateRoot() throws -> URL` (`Bundle.module.url(forResource:
  "AppTemplate", withExtension: nil)`); `func generate() throws -> [String]`
  walks the template tree with `FileManager.enumerator`, recreates
  directories (including empty ones), reads every file as UTF-8, applies
  the substitutions, writes, and sets `0o755` on everything under `bin/`
  (resource copies do not reliably preserve the mode). Refuses a
  destination that exists and is non-empty, and a last path component
  that is empty, `.`, `..`, or contains characters outside
  `[A-Za-z0-9_-]`. `enum GeneratorError: Error, CustomStringConvertible`
  with those cases plus `templatesMissing`. A `static func
  relativePath(from base: URL, to target: URL) -> String` helper computes
  `../cumulus`-style paths for `--path` (both standardized; falls back to
  the absolute path when there is no common prefix, e.g. different
  volumes).
- `Sources/cumulus/AppTemplate/**` (new, resources) — the generated tree,
  below. Placeholders: `__APP_NAME__` (in `Package.swift` `name:`,
  `README.md`), and the exact Swift expression
  `.package(name: "cumulus", path: "__CUMULUS_PATH__")` in `Package.swift`,
  which is replaced whole by
  `.package(url: "https://github.com/nwwatson/cumulus.git", branch: "master")`
  in the non-`--path` mode and has only `__CUMULUS_PATH__` substituted in
  `--path` mode. Keeping the placeholder inside a valid Swift expression
  is what lets `swift format lint` check the template.
- `Tests/CumulusCLITests/NewCommandTests.swift` (new) — Test Strategy.
- `.github/workflows/ci.yml` — two new jobs, `generator-linux`
  (`ubuntu-24.04`, `swift:6.2-noble`, no Mongo service) and
  `generator-macos` (`macos-15`, same Xcode selection step), each: checkout,
  restore the same SwiftPM cache key as the test jobs, `swift build
  --build-tests`, then `CUMULUS_GENERATOR_BUILD=1 swift test --skip-build
  --filter CumulusCLITests`. Separate jobs so the ~10-minute nested build
  runs in parallel with the existing matrix rather than doubling it.
- `bin/check` — header comment only: note the gated generator step
  (`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`) and
  that CI runs it as its own jobs, so the "same three steps" sentence
  stays true.
- `.claude/skills/cumulus-conventions/SKILL.md` — one short subsection
  under "Controllers and routing" or a new "App layout" heading: the
  generated tree (`app/{config,controllers,models,views}`, `Tests/AppTests`,
  `public/`), that the target is `app/` and why `config/` sits inside it,
  and that `cumulus new … --path` is how the Prose port pins Cumulus.
- `Sources/CumulusFixtures/README.md` — one clause: "`cumulus new` (#12)
  cribs from this inventory; keep the two in step" (the growth rule
  already says "may crib"; make it present tense).
- `docs/issues/m0/README.md` — tick `#12 — cumulus new`.
- `docs/plans/issue-12.md` — this file.

Not touched: `Sources/CumulusCore/**`, `Sources/CumulusView/**`,
`Sources/CumulusTemplates/**`, `Plugins/**`,
`Sources/cumulus-template-compiler/**`, every golden under
`Tests/CumulusTemplatesTests/Goldens/`, `docs/adr/**`, `docker-compose.yml`,
`bin/setup`.

### Generated tree (`Sources/cumulus/AppTemplate/`, emitted verbatim after substitution)

```
Package.swift                      tools 6.1, platforms macOS 15, deps: cumulus (placeholder expr),
                                   vapor from 4.106.0; executableTarget App (path "app",
                                   exclude ["assets"], products Cumulus + Vapor, plugin);
                                   testTarget AppTests (App + VaporTesting)
README.md                          __APP_NAME__; run/build/test; cumulus dev note (#13)
.gitignore                         .build/ .swiftpm/ .DS_Store public/tailwind.css .env .env.*
.github/workflows/ci.yml           lint (app Tests), test-linux (swift:6.2-noble, mongo:8 service,
                                   CUMULUS_TEST_MONGO_URL), test-macos — same shape as this repo's
Dockerfile                         swift:6.2-noble build stage (release, --static-swift-stdlib,
                                   product App) → ubuntu:noble runtime; copies App + public/;
                                   CMD serve --env production --hostname 0.0.0.0 --port 8080
bin/setup                          mirrors this repo's: toolchain check, Mongo warning, bin/check
bin/check                          swift format lint --strict --recursive app Tests;
                                   swift build --build-tests; swift test --skip-build
app/Entrypoint.swift               @main enum Entrypoint — Environment.detect, LoggingSystem.bootstrap,
                                   Application.make, configure, execute, asyncShutdown
app/Layouts.swift                  enum Layouts { typealias Application = LayoutsApplication } — #47 glue,
                                   doc comment says delete when #47 lands
app/config/configure.swift         FileMiddleware(publicDirectory:), try routes(app)
app/config/routes.swift            app.get(use: PagesController().home)  — ADR 0006 routes function
app/controllers/PagesController.swift   ADR 0006 shape; render(PagesHome(greeting: "Hello from Cumulus"))
app/models/.keep
app/views/layouts/application.html @template(title: String, children: Slot); doctype, meta charset,
                                   <title>{ title }</title>, tailwind <link>, <main>@children</main>
app/views/components/greeting.html @template(name: String) <p class="greeting">Hello, { name }!</p>
app/views/pages/home.html          @template(greeting: String) @layout(Layouts.Application(title: "__APP_NAME__"))
                                   <h1>{ greeting }</h1> <Greeting name="world" />
app/assets/tailwind/application.css   @import "tailwindcss";
public/.keep
Tests/AppTests/AppTests.swift      @Suite("App"): withApp(configure:) GET / → 200, text/html; charset=utf-8,
                                   body contains <p class="greeting">Hello, world!</p>; GET /nope → 404
```

The `.html` files and the controller are the fixture's shapes with the
fixture's `Note` model removed (the M0 page needs no model; `app/models/`
exists for `cumulus g model` in M1). No `.gitkeep`-style trick is needed
for the CLI resources — empty directories survive — but `app/models/.keep`
and `public/.keep` are emitted so `git init` in the app keeps them.

## Order of Operations

1. **Template tree first, by hand.** Create `Sources/cumulus/AppTemplate/`
   with every file above, then prove it *before* writing any generator
   code: copy the tree to a scratch directory, `sed` the two placeholders
   (`__APP_NAME__` → `hello`; the dependency expression → this checkout's
   path), `chmod +x bin/*`, and run `bin/check` inside it. Green means the
   tree is right; every later step is only plumbing. Also run `swift
   format lint --strict --recursive Sources` in the framework repo — the
   template Swift is linted.
2. **`Package.swift`**: resources on `cumulus-cli`, new `CumulusCLITests`
   target. `swift build --build-tests` green; the `Bundle.module` accessor
   now exists for the CLI module.
3. **`AppGenerator.swift`** with `GeneratorError`, `CumulusDependency`,
   `relativePath(from:to:)`. Unit tests for the pure parts land in the
   same step (Test Strategy, fast cases).
4. **`New.swift`** wired to the generator; delete the placeholder from
   `CLI.swift`. `swift run cumulus new /tmp/x/hello --path .` from the
   repo root, then `cd /tmp/x/hello && bin/setup` — the M0 acceptance line
   minus `cumulus dev`.
5. **Generator tests** (`NewCommandTests`): the fast cases, then the gated
   nested-build case. Run it locally once with
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` (expect
   ~3 minutes on an M-series Mac).
6. **CI**: add the two `generator-*` jobs; `bin/check` header comment.
   Push and confirm both new jobs are green on the PR before review — the
   Linux nested build is the one environment not probed during planning.
7. **Docs**: conventions-skill subsection, fixture README clause, tick #12
   in `docs/issues/m0/README.md`.
8. **Preflight and PR.** `bin/check`. Stage the files in Files to Touch
   explicitly — never `git add -A` (`.claude/agent-memory/**` is versioned
   on purpose). Commit body names M0. PR body notes: the `app/config/`
   placement (Understanding point 3) for the maintainer to confirm, the
   three trims, the draft-04 path alignment for #27, and the hand-off to
   #13 (`cumulus dev` runs `swift run App serve` in the app directory and
   watches `app/**`; Tailwind entry is `app/assets/tailwind/application.css`
   → `public/tailwind.css`).

## Test Strategy

All Swift Testing, in the new target `Tests/CumulusCLITests` (`@testable
import cumulus_cli`, the underscore spelling `CumulusTemplateCompilerTests`
already uses for an executable module). No goldens: nothing in the
template compiler changes. No Mongo: the generated M0 app never touches
it, and the generator does not either.

**`@Suite("cumulus new")` — fast cases, always run:**

- `generates the tree` — `AppGenerator(destination: tmp/hello, appName:
  "hello", cumulusDependency: .path("../cumulus")).generate()`; asserts
  every path in the generated-tree table exists (one literal list in the
  test, kept in step with the resources), `bin/setup` and `bin/check` are
  executable, `app/models/.keep` and `public/.keep` exist.
- `substitutes every placeholder` — no file under the destination contains
  `__APP_NAME__` or `__CUMULUS_PATH__`; `Package.swift` contains
  `name: "hello"` and `.package(name: "cumulus", path: "../cumulus")`.
- `pins the git branch without --path` — `.gitBranch` yields
  `.package(url: "https://github.com/nwwatson/cumulus.git", branch: "master")`
  and no `path:` dependency.
- `relativizes --path against the app directory` — parametrised over
  (`/a/b/cumulus`, `/a/b/apps/hello`) → `../../cumulus`, (`/a/cumulus`,
  `/a/hello`) → `../cumulus`, (`/x/cumulus`, `/y/hello`) → `../x/cumulus`
  (common prefix is `/`) — pure function, no filesystem.
- `refuses a non-empty destination` and `refuses a bad name`
  (`""`, `.`, `..`, `my app`) — `#expect(throws: GeneratorError.self)`
  with the specific case.
- `the command parses` — `New.parseAsRoot(["hello", "--path", "../c"])`
  round-trips into the expected `AppGenerator` inputs (no run).

**`generated app builds and serves the page` — gated:**
`.enabled(if: ProcessInfo.processInfo.environment["CUMULUS_GENERATOR_BUILD"]
== "1", "set CUMULUS_GENERATOR_BUILD=1 to run the nested build (≈3 min)")`,
`.timeLimit(.minutes(30))`. Generates `hello` into a temp directory with
`--path` = the repo root derived from `#filePath` (two
`deletingLastPathComponent()` up from `Tests/CumulusCLITests/`, as
`TemplateCompilerToolTests` does), then spawns `swift build --build-tests
--package-path <dir>` and `swift test --skip-build --package-path <dir>`
via `Process` (`/usr/bin/env swift`, inheriting the environment, stdout
and stderr captured and attached to the failure message), asserting exit
status 0 for both. The generated `AppTests` is what proves "serves a page
through the compiled-template pipeline": it boots the app and asserts the
component's markup and the `text/html; charset=utf-8` header. Skipped
(reported as skipped, not passed) everywhere the variable is unset —
`bin/check`, the existing `test-*` jobs, a developer's plain `swift test`.

**CI:** the two new `generator-*` jobs set the variable and run only
`--filter CumulusCLITests` after a cached `swift build --build-tests`.
Expect roughly 8–15 minutes per job (Vapor + MongoKitten + Cumulus compile
from scratch inside the generated app's own `.build`; the local number was
2 min 38 s). The existing three jobs are unchanged in content and time.

**Existing tests and goldens:** none change. No file under
`Tests/CumulusTemplatesTests/Goldens/`, `Tests/CumulusViewTests/` or
`Tests/CumulusFixturesTests/` moves; the fixture target is untouched. The
lint job now also lints `Sources/cumulus/AppTemplate/**/*.swift` — that is
new coverage, not a regression, and step 1 makes it green before the
generator exists.

## Non-Goals

- **No `cumulus generate …`, `cumulus dev`, `cumulus routes`** — their
  placeholders stay; #13 owns `dev`. Do not add a file watcher, a
  Tailwind runner, or a `serve` wrapper "while you're in there".
- **No importmap file, no vendored Turbo/Stimulus, no `<script
  type="importmap">`, no asset helper** — CumulusAssets, M1. The layout
  gets one `<link>` to `/tailwind.css` and nothing else.
- **No per-environment config files, no `.env` loading, no `Config`
  type** — no ADR; Vapor's `Environment` is the M0 answer.
- **No routes builder** (`Routes`, `Resources`, `Root`) in the generated
  `routes.swift` — ADR 0006 defers it; `app.get(use:)` is the shape.
- **No model in the generated app** (the fixture's `Note` is fixture-only;
  `app/models/` is empty on purpose) and no Mongo connection in
  `configure` — nothing in M0 reads a database from the generated app.
- **No Dockerfile build in tests**, no `docker build` job — M1 verifies
  deployment (draft 04). Do not add a `docker-compose.yml` to the app
  either; the repo's own is for the framework's Mongo.
- **No string-literal templates in Swift** — the AC forbids it; do not
  "just inline" `Package.swift` because it has a placeholder.
- **No renaming scheme for dotfiles** (`_gitignore` → `.gitignore`) — the
  copy preserves them; a rename rule is dead code.
- **No `--force`/`--skip-*` flags, no interactive prompts, no `git init`**
  — `rails new` does `git init`, but that is a second tool and a second
  thing to test; file it if the port wants it.
- **No installing `cumulus` on `PATH`**, no `Bundle.module` fallback for a
  relocated binary — M0 runs the CLI with `swift run cumulus` from the
  checkout (Risks).
- **No change to the plugin's discovery rule** to support a root-level
  `config/` — the layout decision is Understanding point 3; if the gate
  overturns it the fix is the exclude list in the generated
  `Package.swift`, not the plugin.
- **No edits to `docs/issues/m0/04-m0-demo-script.md`** (the
  `home/index.html` path) — #27's business; mention it in the PR.
- **No `Layouts` glue removal** — #47.

## Risks

- **`Bundle.module` and a relocated binary.** SwiftPM's generated accessor
  falls back to the build-directory path compiled into the binary. `swift
  run cumulus` and `swift test` both work (verified, both platforms); a
  `cumulus` binary copied to another machine with no `.build` would
  `fatalError` looking for `cumulus_cumulus-cli.resources`. M0 never does
  that; `AppGenerator.templateRoot()` should still throw
  `GeneratorError.templatesMissing` with the looked-up path rather than let
  Foundation crash, so the failure is legible when someone tries.
- **Nested build inside `swift test` on Linux** was not probed (macOS was).
  If the outer SwiftPM's environment breaks the inner one, the fix is to
  launch with a pared-down environment (`PATH`, `HOME`, `TMPDIR`,
  `SWIFTPM_*` removed); the test should already capture and print the
  child's output so the first CI run diagnoses it.
- **CI wall time and cache.** The nested `.build` is not cached (it lives
  in a temp dir). If the `generator-*` jobs prove too slow, the follow-up is
  a fixed scratch path (`--scratch-path $RUNNER_TEMP/cumulus-new`) under
  `actions/cache` — but SwiftPM's build state stores absolute paths, so the
  generated app must then also land at a fixed path. Do not do this in the
  first PR; measure first.
- **Version drift between the app's `vapor` range and Cumulus's.** Both say
  `from: "4.106.0"`; SwiftPM resolves the intersection. If Cumulus ever
  tightens its range the generated app still resolves (it only needs to
  overlap). Keep the two strings identical.
- **Worktree checkouts.** `.package(name: "cumulus", path:)` is what makes a
  checkout named `issue-12-ab20c5` work (verified); dropping `name:` breaks
  `package: "cumulus"` product references in every non-`cumulus`-named
  checkout, and the failure message from SwiftPM is unhelpful.
- **swiftbuild vs native.** The prototype was verified under macOS's
  swiftbuild; Linux CI uses the native build system. The `path: "app"`
  layout uses default source discovery on purpose because explicit
  `sources:` is what produced the `no rule to process file` warnings under
  swiftbuild. If native prints something different, it is a warning, not a
  failure.
- **Lint scope creep.** The lint job linting `AppTemplate/**/*.swift` means a
  future template edit that is not formatted fails CI — desirable, but
  mention it in the skill so the next editor is not surprised.
- **`.gitignore` inside `Sources/cumulus/AppTemplate/`** is a real ignore
  file for that subtree in *this* repo. Its patterns (`.build/`,
  `public/tailwind.css`, `.env`, `.DS_Store`, `.swiftpm/`) match nothing
  shipped in the template, so it is inert here; keep it that way (a future
  pattern like `*.keep` would silently drop `app/models/.keep` from the
  resources).

## Complexity Assessment

**medium — agreeing with `complexity:medium`, not bumping to high.** The
shape is now fully de-risked: the generated package is a verified
prototype (builds, tests pass, zero warnings, against a worktree path),
resource shipping and dotfile survival are verified on both platforms, and
the one genuine design fork (where `config/` can live) is decided with
evidence. What remains is ~150 lines of generator (walk, substitute,
chmod, relativize, typed errors), ~20 template files transcribed from the
fixture and this repo's scripts, a test target with one slow gated case,
and two CI jobs. The count of files is what the ledger called "many files,
clear shape"; nothing in it is algorithmically or concurrency-hard, and
nothing touches the compiler, the runtime or the plugin.

## Amendment 1 — static files 404 on Linux (PR #53 review) — 2026-09-18

Review comment:
https://github.com/nwwatson/cumulus/pull/53#issuecomment-5734243157
(Blocking). Implementation under review is commit `c0182cb` on
`issue-12-cumulus-new-generate-runnable-app`. The original sections above
stand; this section is the whole delta for the build re-run.

**The bug.** `Sources/cumulus/AppTemplate/app/config/configure.swift:5`
uses `FileMiddleware(publicDirectory: app.directory.publicDirectory)`.
Vapor's `DirectoryConfiguration` (`Utilities/DirectoryConfiguration.swift`,
line 33 in the resolved 4.122.1 checkout) hard-codes that as
`workingDirectory + "Public/"` — capital P. Everything else the generator
ships — `public/.keep`, `.gitignore`'s `public/tailwind.css`, the layout's
`<link href="/tailwind.css">`, the Dockerfile's `COPY … ./public`, the
README and the #13 hand-off — spells it lowercase `public/`.
Case-insensitive APFS hides the mismatch on macOS; on Linux (CI's
`generator-linux`, the Dockerfile's `ubuntu:noble` runtime) every static
file is a 404. The plan above never asked for a static-file assertion, so
the gated nested build could not catch it — that is the second half of
this fix.

**Scope (user-approved, nothing else):** (1) the one-line middleware fix;
(2) a `public/robots.txt` in the template tree plus a `GET /robots.txt`
case in the generated app's `AppTests`, so the nested build proves static
serving on both platforms; (3) the generator's expected-tree list gains
the new file. The review's non-blocking items (the `--path` existence
check, the `CocoaError` case, the Dockerfile notes) are **not** in scope
here.

### Files to Touch (delta)

- `Sources/cumulus/AppTemplate/app/config/configure.swift` — line 5
  becomes
  `app.middleware.use(FileMiddleware(publicDirectory: app.directory.workingDirectory + "public/"))`.
  `workingDirectory` is always slash-terminated (Vapor's init applies
  `finished(with: "/")`, line 30), so the concatenation is a clean path.
  Add one doc line above it: lowercase `public/` is the app's convention
  (Rails' `public/`); Vapor's `publicDirectory` would default to
  `Public/`, which only works on case-insensitive filesystems. No other
  line in the file changes.
- `Sources/cumulus/AppTemplate/public/robots.txt` (new resource) — the
  two-line Rails default:
  ```
  # See https://www.robotstxt.org/robotstxt.html for documentation on how to use the robots.txt file
  User-agent: *
  ```
  (Rails ships it with the allow-all comment; keep it to those lines so
  the test's body assertion is short and exact.) `public/.keep` stays —
  it is what keeps the directory once a real app deletes the placeholder
  file.
- `Sources/cumulus/AppTemplate/Tests/AppTests/AppTests.swift` — new case
  `@Test("GET /robots.txt is served from public/")`: inside
  `withApp(configure: configure)`, `app.testing().test(.GET,
  "/robots.txt")` asserting `response.status == .ok` and
  `response.body.string == "<exact robots.txt contents>"` (byte-for-byte
  against a string literal duplicated in the test — the generated app has
  no `#filePath`-relative reader and should not grow one for this). Suite
  doc comment gains a clause: "…and that `public/` is served on a
  case-sensitive filesystem".
- `Tests/CumulusCLITests/NewCommandTests.swift` — `generatedTree` gains
  `"public/robots.txt"` (keep it adjacent to `"public/.keep"`; the list is
  the plan's tree table in code and is checked by `generatesTheTree`).
- `docs/plans/issue-12.md` — this amendment; the generated-tree table in
  Files to Touch is left as written (the amendment is the record of the
  change, per repo convention).

Not touched: `Package.swift` (the resource directory is copied whole, a
new file inside it needs no declaration), `AppGenerator.swift`,
`New.swift`, `.github/workflows/ci.yml`, the Dockerfile (its lowercase
`./public` is now correct as-is), `.gitignore`, the layout, `bin/*`,
the README, the conventions skill.

### Order of Operations (delta)

1. **Fix `configure.swift`** (one line + one doc line). Run `swift format
   lint --strict --recursive Sources` in the framework repo — the template
   Swift is linted by the `lint` job (Understanding point 1).
2. **Add `public/robots.txt`** to the template tree and
   `"public/robots.txt"` to `generatedTree`. `swift test --filter
   CumulusCLITests` (fast cases only): `generatesTheTree` must see the new
   file come through `Bundle.module` — this is the quick proof the resource
   copy picked it up.
3. **Add the `GET /robots.txt` case** to the template `AppTests.swift`.
4. **Prove it on a case-sensitive filesystem before pushing.** macOS cannot
   catch this bug; the Linux CI job is the gate, but a local check is
   cheap: `swift run cumulus new /tmp/x/hello --path .` and then, in the
   `swift:6.2-noble` image already pulled on the dev machine, mount both
   the checkout and the app (`docker run --rm -v <checkout>:/cumulus -v
   /tmp/x/hello:/app -w /app swift:6.2-noble swift test`), with the app's
   `Package.swift` pointing at `/cumulus` (regenerate with `--path
   /cumulus` from inside the container, or edit the path in the scratch
   copy — the scratch app is throwaway). The new case must pass there;
   then run the gated case locally too
   (`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`).
5. **Preflight and push.** `bin/check`; stage the four touched files
   explicitly (never `git add -A`); commit body names M0 and the review
   comment; confirm `generator-linux` and `generator-macos` are green on
   the PR — `generator-linux` is now the job that would have failed
   before this amendment, and its passing is the acceptance for it.

### Test Strategy (delta)

- **`NewCommandTests.generatesTheTree`** (fast, always runs) — the
  extended `generatedTree` list proves `public/robots.txt` ships in the
  resources and is emitted.
- **Generated `AppTests` — `GET /robots.txt is served from public/`** —
  runs inside the gated nested build (`CUMULUS_GENERATOR_BUILD=1`, the
  `generator-*` CI jobs) on both platforms. Under `swift test`, Vapor's
  `DirectoryConfiguration.detect()` resolves `workingDirectory` to the
  package root (it walks up to `Package.swift`), so `workingDirectory +
  "public/"` is `<app>/public/`; the assertion is `200` plus the exact
  file body. On macOS this case passes with or without the fix (APFS is
  case-insensitive); **on `generator-linux` it fails without the fix and
  passes with it** — that job is the regression test this bug lacked.
- **Existing tests:** `GET /` and `unknown route is 404` in the generated
  `AppTests` are unchanged; no framework test, golden or fixture moves.
  The `generatedTree` list gaining one entry is the only edit to an
  existing test, and it is an addition, not a changed expectation.

### Non-Goals (delta)

- No `--path` existence check, no `CocoaError` handling, no Dockerfile
  edits — the review's non-blocking list is a separate round.
- No renaming `public/` to `Public/` to match Vapor's default: the app
  convention is Rails' lowercase `public/` (README, Dockerfile, #13
  hand-off all assume it), and the framework never depends on Vapor's
  `publicDirectory` value.
- No `DirectoryConfiguration` override on `app.directory`
  (`app.directory.publicDirectory = …`) — equivalent, but a mutation of a
  Vapor config struct is more surface than one middleware argument.
- No Cumulus-side helper (`app.cumulus.publicDirectory` or similar) — that
  is CumulusAssets' M1 territory and would need an ADR.
