# Issue #10: Build-tool plugin: discover, compile, and incrementally rebuild templates

## Understanding

The compiler is finished and driver-shaped: `TemplateCompiler(source:path:)
.compile()` returns `Result { swift: String?, diagnostics: [Diagnostic],
hasErrors }`, `Diagnostic.render()` prints `file:line:col: severity: message`
plus a snippet (the #8 hand-off: "call `compile()`, write `swift` when
`!hasErrors`, print `Diagnostic.render(diagnostics)` to stderr, exit non-zero
on errors"). What does not exist is anything that reads a template *from
disk*: `Plugins/CumulusTemplatePlugin/Plugin.swift` returns `[]`, is attached
to no target, and has no tool to call; `Package.swift` declares no compiler
executable and no `CumulusFixtures` target. This issue is the last M0 compiler
stage: the plumbing from "`.html` in a target" to "Swift in the module".

Concretely, four things:

1. **A tool executable** `cumulus-template-compiler` (new target, depends only
   on `CumulusTemplates` + Foundation) that compiles one template file to one
   Swift file, prints diagnostics to stderr in the #8 shape, and exits
   non-zero on any error. The build plugin cannot link package targets
   (plugins may import only `PackagePlugin` and Foundation), so this
   executable is the only way the plugin reaches the compiler — the
   "invokes the compiler as a tool executable" criterion is a SwiftPM fact,
   not a choice.
2. **The plugin** discovering every `.html` under the target, deriving the
   view path relative to the views root, and emitting one `.buildCommand` per
   template with `inputFiles: [template]`, `outputFiles: [generated.swift]`.
   Incrementality, add/delete pickup and build failure on tool error are
   then SwiftPM's contract, verified during planning (see Risks for the
   experiment and its results).
3. **A `#sourceLocation(file:)` naming policy.** The comment on #10 (from the
   PR #39 review) is real and worse than it says. Verified with Swift 6.4
   during planning: two views whose paths share a last component
   (`posts/show.html`, `users/show.html`) make swiftc warn
   `'#sourceLocation' directive produces '#fileID' string of 'App/show.html',
   which conflicts with '#fileID' strings produced by other paths in the
   module` — **unconditionally under `-c`** (batch and whole-module; no
   force-unwrap or `#fileID` use needed), **once per pragma** (a view with
   thirty interpolations warns thirty times), silent under `-typecheck` (why
   #4's spot check missed it), and **in no diagnostic group** (Swift 6.2+'s
   `-Wwarning`/`-Werror <group>` cannot touch it; only `-suppress-warnings`,
   which silences everything). Every Rails-shaped app has `index.html`,
   `show.html`, `new.html`, `edit.html` under several controllers, so passing
   any real path — absolute, package-relative or view-relative — turns every
   build into a wall of warnings. The pragma string therefore must have a
   unique last component, which means it cannot be a real file. Policy: the
   pragma carries the view-relative path with `/` replaced by `.`
   (`posts/show.html` → `posts.show.html`, `admin/posts/show.html` →
   `admin.posts.show.html`), which is exactly as injective as
   `TemplateTypeName.derive` (a root-level file literally named
   `posts.show.html` already collides on the type name `PostsShow`, and Swift
   reports that redeclaration). Verified: the dotted spelling compiles with
   zero warnings. The compiler's *own* diagnostics do not go through the
   pragma, so they keep the real absolute path SwiftPM hands the plugin —
   the same spelling swiftc uses for ordinary sources — and stay
   editor-clickable. Two spellings for one file is a deliberate trade:
   the tool's doc comment and `PragmaFileName`'s doc comment say why.
4. **`CumulusFixtures`, seeded.** The last criterion — "attached to the
   `CumulusFixtures` target (#11) so CI exercises it every run" — names a
   target that does not exist, and #11 lists #10 under Blocked By. The cycle
   resolves the way the M0 predecessors did (#4 absorbed #5's, #7 absorbed
   #6's): this issue creates the *smallest* `CumulusFixtures` that proves the
   plugin — one page template, one component it calls, one Swift file, and a
   test target that renders the compiled page and asserts its HTML. #11 then
   grows it (model, controller, layout, README rule, boot test) without
   touching the plugin. The seed uses **no layout**, because #47 (`Layouts.
   <Name>` naming) is open and its body says "Blocks #10": with no layout in
   the seed, #47 is not a blocker of this issue; it stays a hard blocker of
   #11's layout criterion.

**Interpretations flagged:**

- *"Editing one template rebuilds only that template's Swift, plus whatever
  depends on it."* Satisfied at the granularity the toolchain offers: llbuild
  re-runs exactly the one template command whose input changed; swift-driver's
  incremental mode then recompiles the regenerated file and the files that
  reference its type (verified: editing `users/show.html` recompiled
  `views.users.show.html.swift` and `main.swift`, nothing else). The plugin
  neither can nor should do better; "only that template's Swift" is read as
  "only that template's generated file is regenerated".
- *"`app/views/**/*.html`"* is the app layout `cumulus new` (#12) will
  generate. SwiftPM only hands a plugin files *inside the target's
  directory*, so the App target's `path:` must contain `views/` — the rule
  this plan gives the plugin is "the view path is the part after the first
  `views` directory component beneath the target directory", which serves
  `app/views/posts/show.html` (target path `app`) and
  `Sources/CumulusFixtures/views/pages/home.html` alike. A `.html` in a
  plugin-attached target with no `views` ancestor is a plugin
  `Diagnostics.error` naming the file (which fails the build), not a silent
  skip: an `.html` inside a Cumulus target is a template or a mistake.
- *"Compiler diagnostics reach the build log in parseable form."* Verified:
  a tool that exits 1 after writing `file:line:col: error: …` to stderr
  makes `swift build` fail with that line as the first line of its output,
  under both the Swift 6.4 default (`swiftbuild`) and `--build-system
  native` (what the CI's Swift 6.2 uses). Warnings are printed to stderr with
  exit 0; whether a *successful* command's stderr is echoed by each build
  system is for the implementer to check (step 9) — if it is swallowed, that
  is recorded, not worked around.
- *The timing note* the issue asks for is measured by hand and recorded in
  the PR body; #26 turns it into `bin/bench-rebuild` and a budget. Docker is
  available on the development Mac, so the Linux number comes from
  `swift:6.2-noble` locally (or from CI log timestamps).

**Blockers:** #4 closed, #8 closed. #47 is open and claims to block #10; per
point 4 it does not block this plan's scope. #43 (reserved prop names) is
open and unrelated.

## Milestone

M0 (PRD §5): *"clone → bin/setup → cumulus dev → edited template rebuilds and
renders"* — this is the "rebuilds" half, and the last compiler stage on the
critical path (`#9 → #2 → #3 → #14 → #4 → #5 → #8 → #6 → #7 → #10`,
`docs/issues/m0/README.md`). It is the standing risk PLAN.md names ("plugin
incrementality decides whether the ADR-0002 bet pays off") and the PRD §6
"macro build cost" risk's plugin half. The Prose need: every Prose view
(`~/Projects/full-stack-vapor/prose-rails/app/views/**`) becomes a `.html`
under the port's `app/views/`, and none of them can be registered by hand —
#12 (`cumulus new`) and #13 (`cumulus dev`) are blocked on this.

## ADR Coverage

- **The plugin, the tool, and "no manual registration"** — ADR 0002 ("Views
  are .html files compiled to Swift by a SwiftPM build-tool plugin"; "the
  compiler (lexer → parser → codegen → plugin) … is M0"). The app-facing
  surface is one standard SwiftPM line, `plugins: [.plugin(name:
  "CumulusTemplatePlugin", package: "cumulus")]`, which 0002 covers. No new
  ADR.
- **The views-root rule** (view path = everything after the first `views`
  directory under the target; it names the type via `TemplateTypeName`) —
  **not spelled in any accepted ADR.** ADR 0002/0004 and PRD §4 write
  `app/views/...` paths but never say what the root is. This is
  developer-visible (it decides `PostsShow`), the same class as "components/
  names the bare type" which #7 decided at plan level and #47 is already
  tasked to record in an extends-record of ADR 0004 alongside `layouts/`.
  **Recommendation: fold this one sentence into #47's record rather than
  run `/design-api` here** — it introduces no syntax, type or signature, and
  the alternative (the target directory is the root, so `app/views/posts/
  show.html` names `AppViewsPostsShow`) contradicts three accepted documents.
  The pipeline need not stop; the rule is documented in `TemplateTypeName`,
  the plugin and the conventions skill now, and #47's record makes it
  durable. Flagged for the maintainer.
- **The `posts.show.html` pragma spelling** — diagnostics presentation, the
  same class as #8's `file:line:col:` line, which had no ADR. Recorded in
  `PragmaFileName`'s doc comment with the swiftc facts above. No ADR.
- **`CumulusFixtures`** — PRD §3 lists it; not app-facing. No ADR.
- **The tool's command line** — a build-system implementation detail an app
  developer never types (the #8 plan already classified the driver this way).
  No ADR.

## Files to Touch

- `Package.swift` — add `.executableTarget(name: "cumulus-template-compiler",
  dependencies: ["CumulusTemplates"])`; give the plugin
  `dependencies: ["cumulus-template-compiler"]` and drop its "not yet
  attached" comment; add `.target(name: "CumulusFixtures", dependencies:
  ["CumulusView"], plugins: ["CumulusTemplatePlugin"])`; add test targets
  `CumulusTemplateCompilerTests` (depends on `"cumulus-template-compiler"`)
  and `CumulusFixturesTests` (depends on `"CumulusFixtures"`).
- `Plugins/CumulusTemplatePlugin/Plugin.swift` — the real
  `createBuildCommands`: `SourceModuleTarget` guard, `sourceFiles(withSuffix:
  ".html")`, views-root rule, sorted deterministic command list, one
  `.buildCommand` per template, `Diagnostics.error` for a template outside
  `views/`.
- `Sources/cumulus-template-compiler/TemplateCompilerTool.swift` (new) —
  `@main` struct with a testable `static func run(arguments:standardError:)
  -> Int32`: read input, `TemplateCompiler(source:path:pragmaFile:
  diagnosticsFile:).compile()`, write output (creating intermediate
  directories) only when `!hasErrors`, print `Diagnostic.render(diagnostics)`
  to stderr, exit 1 on errors or on any I/O failure with a one-line message.
- `Sources/CumulusTemplates/PragmaFileName.swift` (new) — `public enum
  PragmaFileName { static func derive(fromViewPath:) -> String }`: the dotted
  spelling, with the doc comment carrying the verified swiftc facts (per
  pragma, unconditional under `-c`, no group) so nobody "fixes" it back to a
  real path.
- `Sources/CumulusTemplates/TemplateCompiler.swift` — two new stored
  properties and init parameters, `pragmaFile: String? = nil` (what
  `TemplateCodegen.sourceFile` receives) and `diagnosticsFile: String? =
  nil` (what `Diagnostic.file` receives), both defaulting to `path`, so the
  golden harness and every existing caller are byte-for-byte unchanged.
- `Sources/CumulusTemplates/Diagnostic.swift` — doc comment on `file` ("the
  same string codegen writes into `#sourceLocation(file:)`") becomes "by
  default the same string …; the build tool passes the template's real path
  here and a unique name to the pragma — see `PragmaFileName`".
- `Sources/CumulusTemplates/TemplateTypeName.swift` — doc comment: define
  "the views root" (first `views` directory under the target) in the one
  place the type-name rule lives; no code change.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — line 10's "emitted …
  by the build plugin (#10)" loses the future tense. Comment only.
- `Sources/CumulusFixtures/CumulusFixtures.swift` (new) — `public enum
  CumulusFixtures {}` whose doc comment states what the target is (PRD §3's
  dummy app), that its `views/` compile through the plugin, and that #11
  grows it. One Swift file so the target is never source-less.
- `Sources/CumulusFixtures/views/components/greeting.html` (new) —
  `@template(name: String)` rendering `<p>Hello, { name }!</p>`; compiles to
  `Greeting`.
- `Sources/CumulusFixtures/views/pages/home.html` (new) — `@template(name:
  String)` with static markup and `<Greeting name={ name } />`; compiles to
  `PagesHome`. No `@layout` (see Understanding, point 4).
- `Tests/CumulusFixturesTests/FixtureTemplateTests.swift` (new) —
  `@testable import CumulusFixtures`; renders `PagesHome` and asserts exact
  HTML, including an escaped name. The end-to-end proof.
- `Tests/CumulusTemplateCompilerTests/TemplateCompilerToolTests.swift` (new)
  — `@testable import cumulus_template_compiler`; in-process `run(...)`
  cases against a temp directory (below).
- `Tests/CumulusTemplatesTests/TemplateCompilerTests.swift` — cases for the
  two new parameters and their defaults.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — one case pinning
  the reason for `PragmaFileName`: two generated views with the same
  basename compile under `swiftc -c` with no `conflicts with '#fileID'`
  warning.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift` — the two
  "Awaits #10" comments (`case html` and `produce`) reworded: the stage stays
  `nil`; rendered proof lives in `CumulusViewTests/CompiledGoldens` and
  `CumulusFixturesTests`. Comment only.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — line 38's "what #10's …"
  and the `expected.html` row (line 13) reworded the same way; the
  `<fixture>.html` file-name section gains one sentence pointing at
  `PragmaFileName` for what the real plugin passes.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/unavailable-stage/expected.html`
  — the HTML comment "lands here once #10 wires up the build plugin" reworded
  (only if `GoldenHarnessTests` does not pin its text; the implementer
  checks — if it does, leave it).
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` — line 12's "running a
  template is #10's build plugin" reworded. Comment only.
- `.claude/skills/cumulus-conventions/SKILL.md` — a short "How templates get
  compiled" paragraph: the `plugins:` line, the `views/` root rule, the two
  diagnostic spellings and why.
- `docs/issues/m0/README.md` — tick #10; add boxes for follow-ups filed from
  Non-Goals; note under #11 that the target now exists and #47 gates its
  layout.
- `docs/plans/issue-10.md` — this file.

Not touched: `.github/workflows/ci.yml` and `bin/check` (`swift build
--build-tests` already builds every target, so the plugin runs in all three
jobs with no change); `Sources/CumulusView/**` (nothing new is needed to
render the seed); every `Goldens/*/expected.*` (byte-identical, see Test
Strategy); `Sources/cumulus/**`.

## Order of Operations

1. **`PragmaFileName` + `TemplateCompiler` parameters** (CumulusTemplates
   only). Add the enum and the two defaulted parameters; thread `pragmaFile`
   into `TemplateCodegen(sourceFile:)` and `diagnosticsFile` into
   `Diagnostic.collect(file:)`. Run the full `CumulusTemplatesTests`: every
   golden must be byte-identical (the defaults are `path`). Add the unit
   cases from Test Strategy. Verifiable alone: `swift test --filter
   CumulusTemplatesTests`.
2. **The tool executable.** `Sources/cumulus-template-compiler/
   TemplateCompilerTool.swift`: `@main struct TemplateCompilerTool` with
   `static func main()` calling `exit(run(arguments: Array(CommandLine.
   arguments.dropFirst()), standardError: FileHandle.standardError))`.
   Command line, hand-parsed (three positionals, no swift-argument-parser —
   every app build must build this tool before its first template compiles,
   and ArgumentParser would add its compile time to every consumer's clean
   build for two flags):
   `cumulus-template-compiler <input.html> <output.swift> <view-path>`.
   Behaviour: read `input` as UTF-8 (failure → one line `error: cannot read
   <input>: <reason>` on stderr, exit 1); `TemplateCompiler(source:, path:
   viewPath, pragmaFile: PragmaFileName.derive(fromViewPath: viewPath),
   diagnosticsFile: input)`; write `Diagnostic.render(diagnostics)` + newline
   to stderr when non-empty (warnings included); if `hasErrors` exit 1
   without touching `output`; else create `output`'s parent directory
   (`withIntermediateDirectories: true`), write the Swift atomically, exit 0.
   Header doc names the Rails analogue (`ActionView::Template#compile!`
   invoked by the resolver, but at build time) and explains the two file
   spellings. Verifiable alone: `swift build --product
   cumulus-template-compiler` then run it by hand on a golden `input.html`.
3. **Tool tests** (`Tests/CumulusTemplateCompilerTests/`). Test target
   depends on the executable target (SwiftPM ≥ 5.5 supports `@testable
   import` of executable modules on macOS and Linux; the module name is
   `cumulus_template_compiler`). Cases in Test Strategy. Verifiable: `swift
   test --filter CumulusTemplateCompilerTests`.
4. **`Package.swift` wiring + the plugin.** Declare the tool target, give
   the plugin its dependency, and implement `createBuildCommands`:
   - `guard let module = target as? SourceModuleTarget else { return [] }`.
   - `let tool = try context.tool(named: "cumulus-template-compiler").url`.
   - For each `file` in `module.sourceFiles(withSuffix: ".html")`, sorted by
     path for deterministic logs: compute the path components of `file.url`
     relative to `module.directoryURL`; find the first component equal to
     `views`; the view path is the components after it joined by `/`. None
     found → `Diagnostics.error("\(file.url.path) is not under a views/
     directory; every .html in a target that uses CumulusTemplatePlugin is a
     template")` and continue (the plugin failing is the build failing).
   - Output: `context.pluginWorkDirectoryURL/Generated/<view path with .html
     → .swift>` (mirrors the directory shape, unique by construction; the
     tool creates the directories).
   - `.buildCommand(displayName: "Compiling template <view path>",
     executable: tool, arguments: [file.url.path, output.path, viewPath],
     inputFiles: [file.url], outputFiles: [output])`. Use the URL-based
     overloads only (the `Path` ones are deprecated at tools-version 6.0).
   The plugin imports `Foundation` and `PackagePlugin` and nothing else —
   it cannot import `CumulusTemplates`, which is why the views-root rule is
   duplicated here in ten lines rather than shared. Verifiable alone: `swift
   build` still succeeds with the plugin attached to nothing.
5. **Seed `CumulusFixtures`.** Add the target (with `plugins:`), the Swift
   file, and the two templates. `swift build --target CumulusFixtures` must
   print `Compiling template components/greeting.html` and `… pages/home.html`
   (with `-v` under `swiftbuild`; the native build system words it
   differently) and succeed. Then check the three incremental cases by hand
   before writing the test — this is the issue's risk, so do it first:
   no-op rebuild runs no template command; a one-character edit to
   `home.html` re-runs exactly one; a new `views/pages/about.html` compiles
   on the next `swift build` without `--clean`, and deleting it builds green
   (the stale `Generated/pages/about.swift` remains on disk and is not
   compiled — verified during planning; do not add a clean-up step).
   Also check: `touch Sources/CumulusTemplates/Lexer.swift` followed by
   `swift build` re-runs every template command (the tool is an implicit
   input). If it does not on either build system, add `tool` to
   `inputFiles` explicitly and say so in the PR.
6. **Fixture test target** (`Tests/CumulusFixturesTests/`). `@testable import
   CumulusFixtures` (generated structs are `internal`, the #4 decision) and
   `import CumulusView`. Cases in Test Strategy. This is the CI proof on
   both platforms. Verifiable: `swift test --filter CumulusFixturesTests`.
7. **`SourceLocationTests` uniqueness case** (Test Strategy). Note `-c`, not
   `-typecheck`: the warning does not fire under `-typecheck`.
8. **Comment and doc sweep.** The stale "#10 will…" comments listed in Files
   to Touch, the skill paragraph, `TemplateTypeName`'s views-root sentence,
   `Diagnostic.file`'s doc.
9. **Verify the diagnostics path end to end and the warning path.** Break
   `home.html` (e.g. `{ name` unterminated): `swift build` must fail and its
   output must begin with `<abs path>/Sources/CumulusFixtures/views/pages/
   home.html:2:…: error: …` (the tool's line) followed by the snippet and
   caret; restore. Then add an unused `children: Slot` prop to `greeting.html`
   so the compiler warns, build green, and record in the PR whether each
   build system (`swift build` and `swift build --build-system native`)
   echoes the warning; restore. Then put a Swift type error in an
   interpolation (`{ name.count.foo }`): the build must fail with
   `pages.home.html:2:…: error: …` — the pragma spelling — and no
   `#fileID` warning; restore.
10. **Timing note.** On macOS: `swift build` (clean, `rm -rf .build` first —
    note this rebuilds Vapor, so report the number but do not compare it to
    anything), then a one-character edit to `home.html` and `time swift
    build`; report the second number. On Linux: `docker run --rm -v "$PWD":
    /src -w /src swift:6.2-noble bash -c 'swift build && <edit> && time swift
    build'` (or CI log timestamps if Docker is unavailable). Put both in the
    PR body under "Timing note"; #26 owns turning them into a script and a
    budget.
11. **Ledger, preflight, PR.** Tick #10 in `docs/issues/m0/README.md`; add
    follow-up boxes (Non-Goals); note that #11's target now exists. Run
    `/preflight` (format lint covers `Sources Tests Plugins` — the new tool,
    plugin and fixture Swift must pass `swift format lint --strict`; the
    generated files live in `.build` and are never linted). Stage the files
    in Files to Touch explicitly — never `git add -A` or `commit -a`
    (`.claude/agent-memory/**` is versioned on purpose and must not be swept
    in). Commit message names M0. PR body: the `#fileID` finding and the
    policy chosen, the incremental checks from step 5 with what was observed,
    the step 9 observations, the timing note, and the follow-ups filed.

## Test Strategy

Swift Testing throughout. Suites and cases by name.

**`Pragma file names`** (`Tests/CumulusTemplatesTests/TemplateCompilerTests.swift`
or a new `PragmaFileNameTests.swift`, unit):
- `posts/show.html` → `posts.show.html`; `admin/posts/show.html` →
  `admin.posts.show.html`; `home.html` → `home.html` (no directory, unchanged).
- Two view paths with the same basename derive distinct names.

**`Template compiler`** (existing suite in `TemplateCompilerTests.swift`, new
cases):
- `pragmaFile` reaches the output: compiling with `pragmaFile:
  "posts.show.html"` yields Swift whose `#sourceLocation(file:` lines carry
  `"posts.show.html"` and whose header comment carries it too.
- `diagnosticsFile` reaches diagnostics: a template with an error compiled
  with `diagnosticsFile: "/abs/app/views/posts/show.html"` renders
  `/abs/app/views/posts/show.html:L:C: error: …`, while `path` still names
  the type (assert `struct PostsShow` in a clean compile with the same
  arguments).
- Defaults: omitting both is byte-identical to today (compile a golden's
  input with and without explicit `pragmaFile: path, diagnosticsFile: path`
  and `#expect` equal `swift` and equal rendered diagnostics).

**`Source location`** (existing suite, `SourceLocationTests.swift`, new case
`two views with one basename produce no #fileID warning`): compile
`posts/show.html` and `users/show.html` (any valid body) through the tool's
exact call (`pragmaFile: PragmaFileName.derive(...)`), write both files plus
the suite's stub `CumulusView` module into a temp directory, run `swiftc -c
-parse-as-library -module-name App -I <dir> a.swift b.swift` (must be `-c`;
`-typecheck` is silent) in that directory, and assert exit 0 and that stderr
does not contain `conflicts with '#fileID'`. Add the inverse as a second
case so the pin is honest: the same two views with `pragmaFile:` set to the
raw view paths *do* produce the warning — that proves the test would catch a
regression. Both skip via the suite's existing `swiftcRuns` trait.

**`Template compiler tool`** (`Tests/CumulusTemplateCompilerTests/
TemplateCompilerToolTests.swift`, new; `@testable import
cumulus_template_compiler`; every case works in a fresh temp directory and
passes a pipe or an in-memory `FileHandle` as `standardError`):
- `compiles a valid template`: writes `input.html` (a golden's input, e.g.
  `codegen-props`), runs `run(["<in>", "<out>/nested/dir/PostsShow.swift",
  "posts/show.html"])`, asserts exit 0, the output file exists, its content
  equals `TemplateCompiler(source:path: "posts/show.html", pragmaFile:
  "posts.show.html", diagnosticsFile: "<in>").compile().swift!`, and stderr
  is empty.
- `fails and writes nothing on a compile error`: an unterminated `{`; exit 1;
  no output file; stderr's first line matches `^<in>:\d+:\d+: error: `.
- `does not clobber a previous output on error`: write a sentinel at the
  output path first; after the failing run the sentinel is intact (the
  build fails regardless; the point is the tool never half-writes).
- `prints warnings and still succeeds`: the `warning-unused-children`
  golden's input; exit 0; output written; stderr contains
  `: warning: `.
- `reports an unreadable input`: nonexistent path; exit 1; stderr contains
  `error: cannot read`.
- `rejects a wrong argument count`: exit 1; stderr contains a usage line.

**`Fixture templates`** (`Tests/CumulusFixturesTests/FixtureTemplateTests.swift`,
new — the end-to-end proof that discovery, compilation, linking and
rendering work on macOS and Linux CI every run):
- `home page renders through its component`: `PagesHome(name: "Ada")
  .renderedHTML()` equals the exact expected string (the implementer pins it
  from the first green build and checks it by eye against the two templates
  — it must contain `<p>Hello, Ada!</p>` inside the page's markup).
- `interpolation is escaped by the runtime`: `PagesHome(name: "A<b")` renders
  `Hello, A&lt;b!`.
- `component is reachable by its bare name`: `Greeting(name: "x")
  .renderedHTML()` — proves the `components/` naming seam survives the real
  views-root rule (the golden harness never passes a directory path, so this
  is the first test that does).

**Existing tests and goldens:** no `expected.*` file changes; the new
`TemplateCompiler` parameters default to `path`, and the harness passes
`<fixture>.html` as before. `CompiledGoldenParityTests.expectedMirroredCount`
stays 25. `GoldenHarnessTests` unchanged (unless the `unavailable-stage`
comment text is pinned, in which case that fixture is left alone). Any golden
that moves under this issue is a false positive and a review blocker.

**Exercised, not unit-tested:** SwiftPM's incrementality and add/delete
pickup (step 5 by hand, recorded in the PR; #26 automates the timing) and
build failure on tool error (step 9 by hand). A test that runs `swift build`
on a throwaway package consuming Cumulus would take minutes per run (it
builds Vapor) and is a Non-Goal.

## Non-Goals

- **No `.html` golden stage.** `GoldenStage.html` stays `nil`; the comment is
  reworded, the case is not removed (removing it would touch the harness
  self-test fixtures for no behaviour). Rendered proof is
  `CompiledGoldens/` + `CumulusFixturesTests`. File a follow-up only if a
  future issue actually wants per-fixture rendered HTML.
- **No layout in the fixture, no `Layouts` glue, no `#47` work.** The seed is
  a page and a component. #11 adds the layout after #47 lands.
- **No model, controller, boot test or README rule in `CumulusFixtures`** —
  all #11.
- **No ArgumentParser in the tool.** Two paths and a view path; hand-parse.
- **No `cumulus` CLI subcommand that compiles templates** ("`cumulus
  templates compile`") — nothing pulls it; #13 restarts the app on rebuild
  and does not call the compiler directly.
- **No symlink farm, no renaming of user files, no `-suppress-warnings`**
  to make the pragma a real path. Considered and rejected: the symlink
  approach makes click-through work at the cost of writing a mirror tree at
  plugin-planning time on every build — more magic than it's worth; the flag
  silences every warning in the app.
- **No duplicate-type-name pre-check across the views root.** The plugin
  cannot call `TemplateTypeName.derive` (no package imports in plugins) and
  the tool sees one file at a time; Swift's "invalid redeclaration" in the
  generated file is the report. Note it in the PR as the #7 plan asked; file
  a `kind:chore` follow-up if the maintainer wants the plugin to duplicate
  the derivation rule for a friendlier message.
- **No clean-up of stale generated files** after a template is deleted or
  renamed. They are not compiled (verified) and llbuild owns the work
  directory.
- **No `TemplateCodegen` change.** The header comment will read "Generated …
  from posts.show.html" because `sourceFile` is one string; accept it.
- **No change to `#sourceLocation` semantics, message wording (#35), or
  payload positions** — all owned elsewhere.
- **No hot reload** (PRD §8 open question 1) and no `cumulus dev` (#13).
- **No CI workflow change and no `bin/bench-rebuild`** (#26).
- **No `cumulus new` template for the app's `Package.swift`** (#12) — but
  the `plugins:` line in the issue body is what #12 will emit, and the
  views-root rule means #12's App target path must contain `views/`; say so
  in the PR so #12's planner sees it.

## Risks

- **The `#fileID` warning is worse than the #10 comment says**, and the
  policy in Understanding point 3 is the plan's one real design decision.
  If the maintainer prefers editor-clickable swiftc diagnostics over
  warning-free builds, the change is one line in the tool (pass the real
  path as `pragmaFile`) and the deletion of the uniqueness test — but every
  Rails-shaped app would then warn per interpolation per colliding view on
  every build, which reads as a broken framework. Decide before step 2.
- **Verified on the planning machine only** (Swift 6.4 / Xcode, macOS,
  `swiftbuild` default and `--build-system native`). CI runs Swift 6.2 on
  both platforms. The experiment (a scratch package: build-tool plugin +
  tool executable + `.html` under the target) showed: no "unhandled files"
  warning with the plugin attached; no-op rebuild runs zero template
  commands; one edit re-runs one command and recompiles the regenerated
  file plus its dependents; add and delete are picked up without a clean
  build; stale outputs are ignored; a non-zero tool exit fails the build
  with the tool's stderr as the first line. Linux is exercised by CI (and
  step 10 via Docker); if the native build system on Linux behaves
  differently on any of these, that is a finding for the PR, not a reason
  to add plugin logic.
- **Plugins cannot import package targets.** The views-root rule lives
  twice (plugin and `TemplateTypeName` doc). Keep it to one sentence so it
  cannot drift.
- **Testable executable target.** `@testable import cumulus_template_compiler`
  relies on SwiftPM's entry-point renaming for executable targets. If it
  misbehaves on Linux (it should not; it has been supported since 5.5),
  fallback is to move `run(...)` into a tiny internal library target the
  executable and the test both depend on — say so in the PR rather than
  dropping the tests.
- **A target with no hand-written Swift.** Whether SwiftPM accepts a target
  whose only sources are plugin outputs is not verified; the seed includes
  `CumulusFixtures.swift` so the question never arises. `README.md` inside a
  target directory may count as an unhandled file — #11 should check before
  adding one (it may need `exclude:`).
- **Warnings on a green build** may or may not be echoed by each build
  system (step 9 records which). The golden corpus already pins every
  warning's text, so nothing is lost silently.
- **Absolute paths in generated code** (`Diagnostic.file` is the real path;
  only the pragma is virtual). Generated files live in `.build` and are
  never committed, and SwiftPM already passes absolute paths to swiftc, so
  this adds no new machine-specificity.
- **Clean-build cost.** Every consumer's first build now builds
  `CumulusTemplates` + the tool before any template compiles. The tool is
  Foundation-only by design; keep it that way.
- **Plugin sandbox on macOS**: build commands may write only under the
  plugin work directory. The tool writes exactly one file there. A future
  "write a manifest next to the sources" idea would break — do not.

## Complexity Assessment

**medium** — disagreeing with the `complexity:high` label, with the caveat
that the label was right at filing time. The issue was sized for the risk
that SwiftPM's dependency tracking could not be made correct ("the inner
loop dies"); that risk was retired during planning by running the real
experiment, and the second unknown — the `#fileID` collision — was measured
and has a one-line answer. What remains is coordination across
`Package.swift` (three new targets, two new test targets), a ~50-line
plugin, a ~80-line tool, two defaulted parameters in the compiler, a
two-template fixture, and hand-verified build-system behaviour recorded in
the PR. Nothing here is algorithmically hard; the care goes into not moving
a golden and into the manual verification steps. Keep it on the
`area:templates` review path regardless — it is the last stage of the
critical path.

## Decisions (2026-09-17, approval gate)

- **Complexity:** relabeled `complexity:high` → `complexity:medium` per this plan's assessment. Build routing is unchanged: `complexity:medium` + `area:templates` → opus.
- **Views-root rule ADR gap:** fold the one-sentence rule into the ADR #47 is already writing. No `needs-adr` stop for #10.
- **Open question 1 (`#sourceLocation` file name):** use the unique virtual name (view path with `/` → `.`, e.g. `posts.show.html`). The compiler's own diagnostics keep real absolute paths.
