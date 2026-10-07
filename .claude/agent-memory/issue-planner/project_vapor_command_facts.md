---
name: cumulus-vapor-command-facts
description: Verified facts for planning any framework-registered `App <subcommand>` (Vapor/ConsoleKit AsyncCommand) and its `cumulus <x>` CLI wrapper — where Vapor registers stock commands, that `use(as:)` overrides, how to run a command in-process in a test with a capturing Console, the `App <cmd>` boots-configure (needs Mongo) consequence, and the CLI-binary-freshness trap in generator-build tests
metadata:
  type: project
---

Verified 2026-10-06 while planning #114 (vapor 4.122.x, console-kit per
`Package.resolved`; checkout reads, file:line cited).

- **Vapor registers its stock commands in `Application.init`**
  (`Application.swift:166`: `asyncCommands.use(RoutesCommand(), as:
  "routes")`; `serve`, `boot` likewise). `AsyncCommands.use(_:as:)` is a
  plain dictionary set (`AsyncCommands.swift:52–53`), so a framework call
  made from `configure` (`app.cumulus.routes(_:)`, `connect()`) replaces a
  stock command by name with no unregister step and is idempotent.
- **Name shadowing:** Vapor exports `public final class RoutesCommand` and
  `Routes`; CumulusCore types that a test file sees alongside `import
  Vapor` need distinct names (`RouteTableCommand`) or `Vapor.` prefixes.
- **Running an `AsyncCommand` in-process in a test:** `var context =
  CommandContext(console: capturing, input: CommandInput(arguments:
  ["App", "cmd"]))`, `context.application = app` (Vapor's
  `CommandContext+Application.swift` setter writes `userInfo["application"]`;
  the getter `fatalError`s if unset), then `try await
  app.asyncCommands.commands["cmd"]!.run(using: &context)`
  (`AnyAsyncCommand.run(using: inout)` parses the `Signature` first). A
  capturing console is a `final class: Console` (protocol is `AnyObject &
  Sendable`; members: `size`, `input(isSecure:)`, `output(_:newLine:)`,
  `clear(_:)`, `report(error:newLine:)`, `userInfo` get/set) backed by
  `Mutex`. `console.print(_:)` is a ConsoleKit extension over `output`.
  ConsoleKit ships no `TestConsole`; `Terminal` is the only conformer.
- **`App <cmd>` boots the whole app:** the generated `Entrypoint` runs
  `configure(_:)` (which `connect()`s to Mongo first) before
  `app.execute()`, so every framework subcommand — `db prepare`, `routes`
  — needs a reachable database, and a generator-build test step that runs
  one must sit inside the `databaseReachable` gate with `MONGO_URL` set.
  A failed connect escapes `main` as a trap (exit 133 macOS / 132 Linux).
- **CLI-binary freshness in `CumulusCLITests`:** `swift test` relinks
  products (probed in #114's review), so the `cumulus` binary is current;
  it is stale only under `--skip-build`. A test running inside `swift test`
  must NOT run `swift build` / `--show-bin-path` on the same package — the
  outer run holds `.build/.lock` and the nested call hangs. Use
  `.build/debug/cumulus` instead.
  **`CumulusCLITests` is NOT Linux-excluded** (corrected 2026-10-07 from
  master's `Package.swift`): only `CumulusDataMacrosTests` sits under
  `#if !os(Linux)` — its comment explains that a macro-target dependency
  would move Linux's test product to the tool destination and break
  `@testable import cumulus_cli`. So a container run of
  `CumulusCLITests` is a valid and expected Linux proof for CLI issues.

**Why:** #114's planning re-derived all of this from checkouts; the
`application` setter and the `use(as:)` override semantics are the two
facts an implementer would otherwise guess at.

**How to apply:** cite for any `area:cli` issue that adds a `cumulus <x>`
→ `App <x>` pair (M3 worker host, `cumulus test`, assets build), and for
any test that exercises a framework-registered command without spawning
the app. Related: [[cumulus-process-and-watch-facts]],
[[cumulus-routes-dsl-facts]], [[cumulus-database-boot-facts]].
