# Issue #114: `cumulus routes`: print the app's route table with controller and action names

## Understanding

Replace the `cumulus routes` stub in `Sources/cumulus/CLI.swift` with the
real command: build the app's `App` product (the `Builder` that `cumulus
dev` and `cumulus db prepare` already share), run `App routes` with the
CLI's stdio inherited, and exit with the child's status. The framework
side is a Vapor `AsyncCommand` that CumulusCore registers under the name
`routes` from inside `app.cumulus.routes(_:)`, replacing Vapor's stock
`RoutesCommand` (method + path only) with one that prints
`app.cumulus.routeTable` — controller, REST role or declaration site,
filters, and the typed-param check — one aligned line per route in
registration order. No app code is loaded into the CLI process.

Everything the table needs already exists on master from #112:
`RouteEntry` carries `method`, `path`, `controller`, `action`, `file`,
`line`, `filters`, `parameter`, `constraint`; `Root` displays as `/`
(`PendingRoute.display`, `RouteDefinition.swift:87`); `ParamConstraint` is
`CustomStringConvertible` (`.slug` → `"slug"`). The #112 plan explicitly
left "the `App routes` command override and all formatting" to this issue
(`docs/plans/issue-112.md:51–56, 505`). So this issue is two thin layers —
a formatter + command in CumulusCore, a build-and-run command in the CLI —
plus tests and two doc touches.

**Interpretations, stated:**

1. **The issue's sample output is aspirational, not the spec.** It shows
   `GET / PostsController.index` for `Root`. ADR 0010 §6 settles that Swift
   cannot recover a method's name from a function value, so a `Resources`
   row prints its REST role (`PostsController#show`) and a `Root`/`Get` row
   prints the controller plus the declaration site captured by
   `#fileID`/`#line` (`PagesController (App/routes.swift:12)`). The ADR's
   own "The Vapor registrations this produces" table is the format this
   plan follows. The criterion "with the helper name if ADR 0010 generates
   helpers" resolves to *no helper column*: ADR 0010 §6 says "the helper's
   name (`Routes.posts`) is not printed" and the Consequences section says
   "#114 … has no helper column".
2. **"Columns aligned"** means fixed-width, left-aligned columns padded to
   the widest cell, two-space gutters, no box-drawing and no header row
   (the issue's sample has none; the output stays grep-friendly). Vapor's
   `outputASCIITable` is not reused: it draws `+---+` borders and knows
   nothing about controllers.
3. **"Exit non-zero with the build error"** means exactly what `cumulus db
   prepare` does today: `swift build` runs with stdout/stderr inherited so
   swiftc's `file:line:col: error:` lines reach the terminal verbatim, and
   the CLI exits 1 when the build fails. Nothing is captured or reformatted.
4. **`App routes` needs whatever `configure(_:)` needs.** The generated
   app's `configure` calls `app.cumulus.database.connect()` before
   `routes(_:)`, so `cumulus routes` in a generated app needs a reachable
   Mongo (as `cumulus db prepare` does). That is inherent to the mechanism
   the issue specifies ("build `App` and run it"); it is documented, not
   worked around (see Risks and Non-Goals).

## Milestone

**M1 — Public Prose, read-only** (PRD §5; PRD §4.6 lists `cumulus routes`
among the CLI commands). The Prose need: `prose-rails/config/routes.rb`
registers nine routes plus the `get ":slug" => "pages#show"` catch-all, and
port issues #124, #125 and #126 declare them through the ADR 0010 DSL one
page at a time — without a table to look at, a route shadowed by an
earlier literal or a `static let` that was never listed in `body` (ADR 0010
§7, "Declared twice") ships silently. `bin/rails routes` is what the port
author reaches for; this is its counterpart. Ledger: `docs/issues/m1/
README.md:106` (`- [ ] #114 — cumulus-routes`).

## ADR Coverage

**ADR 0010 §6** covers the whole app-developer-facing surface: "`routes(_:)`
also re-registers Vapor's `routes` command (`App routes`) to print
`routeTable`. #114 builds on that", and it fixes what each row can show
(REST role for `Resources`, controller + source location for `Root`/`Get`,
no helper name). `app.cumulus.routeTable` and `RouteEntry` are already
public under that ADR. The CLI command `cumulus routes [dir]` is a
`swift-argument-parser` subcommand like `cumulus db prepare` (#106) and
`cumulus dev` (#13), neither of which needed an ADR; PRD §4.6 names it.

**No new API surface** beyond what ADR 0010 already names. The exact
column layout is a presentation choice recorded in this plan and the PR
body, not an ADR matter. If a reviewer wants the ADR's "Param check" column
spelled differently, that is a PR-body decision, not an addendum.

## Files to Touch

- `Sources/CumulusCore/Routing/RouteTableCommand.swift` — **new**: `RouteTableFormat.lines(_: [RouteEntry]) -> [String]` (the pure formatter) and `struct RouteTableCommand: AsyncCommand` (empty `Signature`; prints the lines through `context.console`). Named `RouteTableCommand`, not `RoutesCommand`, because Vapor exports `public final class RoutesCommand` and a test file importing both would hit the same ambiguity memory records for `Routes`.
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — `routes(_:)` adds `application.asyncCommands.use(RouteTableCommand(), as: "routes")` after storing the table; `routeTable`'s doc comment drops the "(#114)" forward reference.
- `Sources/cumulus/CLI.swift` — delete the `Routes` stub struct (keep `Routes.self` in `subcommands`).
- `Sources/cumulus/Routes.swift` — **new**: `struct Routes: ParsableCommand` with `@Argument var directory = "."`, mirroring `Db.Prepare.run`: `Dev.applicationDirectory` → `Builder.build` (exit 1 on failure) → `Builder.binaryPath` → run `App routes` in the app directory via `runToCompletion` → propagate the status; `static let appArguments = ["routes"]` for the forwarding pin.
- `Sources/cumulus/Db.swift` — **optional, small**: if the implementer extracts the shared "build, locate, run `App <args>`, map status to `ExitCode`" sequence into one helper (suggested home: `Sources/cumulus/Subprocess.swift`, `func runApp(in app: URL, arguments: [String]) throws`), `Db.Prepare.run` calls it. Behaviour-identical; `DbCommandTests` unchanged.
- `Sources/cumulus/AppTemplate/README.md` — a short "Routes" section after "Database indexes": the two invocations (`…/cumulus routes` and `swift run App routes`), one sentence on what a row shows, and that it boots `configure` so it needs the database like `db prepare`.
- `.claude/skills/cumulus-conventions/SKILL.md` — one bullet in "Controllers and routing" (`cumulus routes` prints the table; what a `Root`/`Get` row vs. a `Resources` row shows) and one clause in the CLI section (`cumulus routes` = build + `App routes`, same subprocess rule).
- `Tests/CumulusCoreTests/RouteTableCommandTests.swift` — **new** suite: formatter pins, command registration, command output through a capturing console.
- `Tests/CumulusCLITests/RoutesCommandTests.swift` — **new** suite mirroring `DbCommandTests`: parse, forwarded arguments, non-application refusal.
- `Tests/CumulusCLITests/NewCommandTests.swift` — extend the `CUMULUS_GENERATOR_BUILD=1` test with a `routesInGeneratedApp(app:url:)` step (framework half, CLI half, and the build-failure exit).
- `docs/issues/m1/README.md` — tick line 106 (`- [x] #114 — cumulus-routes`). Do not add a box.

## Order of Operations

0. `git fetch origin` and confirm the branch is at `origin/master` (it was
   0/0 at planning time); rebase if not.

1. **Formatter** (`RouteTableCommand.swift`). `RouteTableFormat.lines(_:)`
   maps each `RouteEntry` to five cells, computes each column's width as
   the widest cell, left-pads every cell to that width, joins cells with
   two spaces, and trims trailing whitespace from each line (so empty
   trailing cells leave nothing behind). Cells:
   1. `entry.method.rawValue` — `GET`.
   2. `entry.path` — `/`, `/posts/:slug`, `/:slug`.
   3. action — `"\(controller)#\(action)"` when `action != nil`
      (`PostsController#show`); otherwise `"\(controller) (\(file):\(line))"`
      (`PagesController (App/routes.swift:12)`).
   4. filters — `entry.filters.joined(separator: ", ")`, empty when none.
   5. param check — empty for a collection route; `entry.parameter` alone
      (`String`) when there is no constraint; `"\(parameter), .\(constraint)"`
      (`String, .slug`) when there is — the ADR 0010 §6 table's spelling.
   An empty table returns `["no routes registered"]`, so the command never
   prints nothing (Rails: "You don't have any routes defined!").

2. **Command** (same file). `struct RouteTableCommand: AsyncCommand` with
   `struct Signature: CommandSignature { init() {} }`, `help: "Print the
   application's route table: method, path, controller#action or
   declaration site, filters, param check."`, and `run(using:signature:)`
   that does `for line in RouteTableFormat.lines(context.application.
   cumulus.routeTable) { context.console.print(line) }`. No `exit(_:)`:
   success returns normally and `Entrypoint` shuts down and exits 0
   (contrast `DatabasePrepareCommand`, which has non-zero outcomes; this
   command has none). Doc comment names the Rails analogue (`bin/rails
   routes`) and the ADR 0010 §6 reason a `Root`/`Get` row shows a location.

3. **Registration** (`Cumulus+Routes.swift`). After
   `application.storage[RouteTableKey.self] = entries`, add
   `application.asyncCommands.use(RouteTableCommand(), as: "routes")` with a
   comment: Vapor registers its stock `routes` command in `Application.init`
   (`Application.swift:166`), so this call — which runs later, from
   `configure` — replaces it; `use` is a dictionary set, so a second
   `routes(_:)` call is harmless. Update `routeTable`'s doc comment to
   "what `App routes` / `cumulus routes` prints".

4. **Core tests** (`RouteTableCommandTests.swift`) — see Test Strategy.
   `swift test --filter RouteTableCommandTests` green.

5. **CLI command** (`Routes.swift`, `CLI.swift`, optionally `Db.swift` +
   `Subprocess.swift`). Abstract: "Print the application's route table."
   Doc comment: Rails analogue `bin/rails routes`; the work happens inside
   the app binary (`App routes`), which is the only process that knows the
   app's routes; the CLI builds and runs it. `@Argument directory` uses the
   same help text as `Db.Prepare` ("Application directory; defaults to the
   current directory."). The child runs with stdio inherited (no pipe), cwd
   = the app directory, waited through `runToCompletion`;
   `terminationReason == .uncaughtSignal` → `ExitCode.failure`, non-zero →
   `ExitCode(status)`. Nothing is passed beyond `["routes"]`.

6. **CLI tests** (`RoutesCommandTests.swift`). `swift test --filter
   RoutesCommandTests` green.

7. **Generator-build test** (`NewCommandTests.swift`). Add
   `routesInGeneratedApp(app:url:)` and call it right after
   `prepareGeneratedDatabase` inside the `guard databaseReachable` region
   (the generated `configure` connects at boot). Then run
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` — this is
   mandatory per CLAUDE.md because the generated app's README (a template
   file) changes.

8. **Docs**: generated-app README section, skill bullets, ledger tick.

9. `bin/check`; state the result in the PR body. Also build CumulusCore
   and run `CumulusCoreTests` in a `swift:6.2-noble` container (the CLI
   test target is `#if !os(Linux)` in `Package.swift`, so Linux proof is
   the core half plus a clean build of the executable).

## Test Strategy

**`Tests/CumulusCoreTests/RouteTableCommandTests.swift`** — `@Suite("Route
table command")`, `@testable import CumulusCore`, `import Vapor`,
`import VaporTesting`, `import Synchronization`:

- `"formats the Prose table in registration order, columns aligned"` —
  hand-build the twelve `RouteEntry` values of ADR 0010's table (memberwise
  init is internal; `@testable` reaches it) with `file: "App/routes.swift"`
  and small fixed line numbers, and `#expect` the exact twelve strings. The
  expectation must include at least: the `Root` row (`GET  /  PostsController
  (App/routes.swift:3)  LoadSiteContext`), a `Resources` show row
  (`… /posts/:slug  PostsController#show  LoadSiteContext  String`), the
  constrained catch-all (`… /:slug  PagesController (App/routes.swift:11)
  LoadSiteContext  String, .slug`), and the filter-less `/up` row, whose
  line has no trailing whitespace. Pin that every line's `#`-row action
  cell starts at the same column (one `firstIndex(of:)` check across lines)
  — that is the "aligned" criterion.
- `"an empty table prints the no-routes line"` —
  `RouteTableFormat.lines([]) == ["no routes registered"]`.
- `"routes(_:) replaces Vapor's routes command"` — `withApp { app in
  #expect(app.asyncCommands.commands["routes"] is Vapor.RoutesCommand);
  try app.cumulus.routes(ProseRoutes.self); #expect(app.asyncCommands.
  commands["routes"] is RouteTableCommand) }`. `ProseRoutes` is the
  internal (non-private) table already declared in `RoutesTests.swift`, so
  it is visible to this file in the same test module; spell Vapor's class
  `Vapor.RoutesCommand` to be explicit.
- `"the command prints the table through the console"` — a
  `final class CapturingConsole: Console` in the test file (`Mutex<[String]>`
  for the lines, `Mutex<[AnySendableHashable: any Sendable]>` for
  `userInfo`; `size` = `(80, 24)`, `input` returns `""`, `clear` and
  `report(error:)` append or ignore, `output(_:newLine:)` appends
  `text.description`). Then `withApp` + `routes(ProseRoutes.self)`, build
  `var context = CommandContext(console: console, input:
  CommandInput(arguments: ["App", "routes"]))`, set `context.application =
  app` (Vapor's `CommandContext.application` setter writes `userInfo`), and
  `try await app.asyncCommands.commands["routes"]!.run(using: &context)`
  (`AnyAsyncCommand.run(using: inout CommandContext)`, which parses the
  empty signature). `#expect(console.lines == RouteTableFormat.lines(app.
  cumulus.routeTable))` and that the first line starts with `GET  /  ` and
  contains `CumulusCoreTests/RoutesTests.swift:` (the `#fileID` of the
  declaring file — do not pin the line number).

**`Tests/CumulusCLITests/RoutesCommandTests.swift`** — `@Suite("cumulus
routes command")`, mirroring `DbCommandTests`:

- `"the directory defaults to the current directory"` /
  `"the directory is the positional argument"` via
  `CumulusCLI.parseAsRoot(["routes", …]) as? Routes`.
- `"forwards only the subcommand to the app"` — `Routes.appArguments ==
  ["routes"]`.
- `"refuses a directory that is not an application"` — temp dir,
  `#expect(throws: DevError.notAnApplication(…))`.
- `"--help describes the table"` — `Routes.helpMessage(columns: 1000)`
  contains "route table".

**`Tests/CumulusCLITests/NewCommandTests.swift`** — in the existing
`CUMULUS_GENERATOR_BUILD=1` test, a new `routesInGeneratedApp(app:url:)`
static called after `prepareGeneratedDatabase`, with `["MONGO_URL": url]`
in the environment:

1. Framework half: `run([appBinary, "routes"], in: app, environment:)`
   exits 0 and some output line matches the regex
   `^GET  /  PagesController \(App/routes\.swift:[0-9]+\)$` (the template's
   single `Root(PagesController.home)` has no filter and no param, so the
   line has exactly three cells; the line number is not pinned because the
   template's doc comment may grow).
2. CLI half: `run(["swift", "build", "--product", "cumulus",
   "--package-path", repoRoot.path])` (incremental, so the binary under
   test is current — the bin-path copy can be stale otherwise), then
   `run([<repo bin path>/cumulus, "routes", app.path], environment:)` exits
   0 and its output contains the same line. The repo bin path comes from
   `swift build --show-bin-path --package-path repoRoot`, last line, as
   `prepareGeneratedDatabase` already does for the app.
3. Build-failure exit (criterion 2): append `let broken: Int = "x"` to
   `app/config/routes.swift`, run the CLI again, `#expect(status != 0)` and
   the output contains `error:` (swiftc's prefix). Do this last; the temp
   directory is removed afterwards so nothing else sees the broken file.

**Existing tests and goldens:** none change. `RoutesTests`' table pin
(`registrationIsDeterministicAndTheTableMatches`) is untouched; no golden
files are involved (no template-compiler behaviour). `DbCommandTests` stays
green whether or not the optional helper extraction happens.

**Linux:** `CumulusCLITests` does not compile on Linux (`Package.swift`
`#if !os(Linux)`), so container proof is `swift build` (all targets,
warnings-as-errors) plus `swift test --filter RouteTableCommandTests` in
`swift:6.2-noble`. `CapturingConsole` must compile on both: `Console` is
`AnyObject & Sendable`; use `Mutex` (Synchronization is already imported
by `RoutesTests.swift` on both platforms).

## Non-Goals

- **No filtering, `--grep`, `--expanded`, JSON, or middleware listing** —
  the issue's Out of scope. File a follow-up only when a port issue needs
  one.
- **No helper-name column and no attempt to recover `Routes.posts` or the
  method name** (`Mirror`, macros, a `name:` label): ADR 0010 §6 rejected
  all three. The declaration site is the substitute.
- **No header row, no box-drawing, no colour** (`ConsoleText` styles stay
  unused so output is identical when piped).
- **No reuse of Vapor's `Console.outputASCIITable`** (it is `internal` to
  Vapor anyway).
- **No change to `RouteEntry`, `RoutePath`, `ParamConstraint`, or
  `PendingRoute.display`** — the table already carries what the command
  prints. If the reviewer wants `ParamConstraint`'s printable name to be a
  `name:` label, that is an ADR addendum filed separately, not done here.
- **Do not make `App routes` skip `configure`'s database connect** (no
  "dry boot" mode, no `connect()` that tolerates an unreachable server, no
  catching `DatabaseError` in the command). The command runs inside the
  app's normal boot by design; the README states the dependency.
- **Do not capture the child's output in the CLI** to reformat or filter
  it; stdio is inherited so the table and swiftc's diagnostics stream as-is.
- **Do not touch `DevRunner`/`ChildProcess`** — `App routes` is a
  run-to-completion child like `App db prepare`, not a supervised server.
- **Do not generalise `DbCommandTests` or the CLI test harness**; do not
  add a `Process` extension for waiting (memory: a `runToCompletion`
  extension is a standing Non-Goal).
- **Do not edit ADR 0010** (accepted ADRs are not edited; PR body records
  the column spelling).

## Risks

- **`App routes` boots the whole app.** `Entrypoint.main` runs
  `configure(_:)` before `app.execute()`, and the generated/ported
  `configure` connects to Mongo first. With no server, `connect()` fails
  fast (refused: ~10 ms; unroutable host: ~10 s NIO bound), `configure`'s
  `catch` logs and rethrows, and the error escapes `main` as a trap
  ("Fatal error: Error raised at top level", exit 133 macOS / 132 Linux)
  with a backtrace — the same pre-existing shape `cumulus db prepare` has.
  `cumulus routes` then exits with that status. Acceptable and documented;
  improving `Entrypoint`'s top-level error shape is a separate issue if the
  port finds it painful.
- **The generated-app test is gated on Mongo** for the same reason, so on
  a machine without Mongo the `routes` step is skipped along with `db
  prepare`'s; the build still runs. State this in the PR body.
- **Stale `cumulus` binary in the bin path.** `swift test` does not
  necessarily leave a fresh `cumulus` executable; the test builds the
  product explicitly before invoking it (step 7.2). Omitting that build is
  the one way the CLI half can pass against old code.
- **Nested build cost.** Step 7.3 triggers an incremental `swift build` of
  the generated app that *fails*; expect tens of seconds, within the
  existing 30-minute limit. Keep it last.
- **`#fileID` of the generated app's routes file is `App/routes.swift`**
  (target `App`, file `app/config/routes.swift`); the fixture's is
  `CumulusFixtures/Routes.swift`; the core tests' is
  `CumulusCoreTests/RoutesTests.swift`. Pin the file, never the line, in
  anything that is not a hand-built `RouteEntry`.
- **Name collisions.** Vapor exports `RoutesCommand` and `Routes`; the
  CumulusCore type is `RouteTableCommand`, and the CLI's `Routes` struct
  lives in a target that does not import Vapor. In core test files that
  import both Vapor and `@testable CumulusCore`, spell `Vapor.RoutesCommand`.
- **Warnings-as-errors.** `CapturingConsole`'s `userInfo` must be a real
  get/set (a `Mutex`-backed computed property), and `output(_:newLine:)`
  must not discard `newLine` silently in a way that trips an unused-
  parameter lint (it does not; just note `_ = newLine` is unnecessary).

## Complexity Assessment

**medium** — agreed with the label, but it sits at the low edge: the
formatter is ~30 lines, the command ~20, the CLI command is a copy of
`Db.Prepare.run` with one argument, and no public type changes. What keeps
it medium is the gated generated-app test (three subprocess steps, one of
them a deliberate failed build) and the mandatory `CUMULUS_GENERATOR_BUILD=1`
run plus container proof.
