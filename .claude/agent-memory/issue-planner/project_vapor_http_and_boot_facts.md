---
name: cumulus-vapor-http-and-boot-facts
description: Verified Vapor facts for planning anything that sets Cache-Control, streams files, hooks application boot (LifecycleHandler), needs a production-environment test, or reads the invoked command at boot — CacheControl.serialize order is random, FileMiddleware.CachePolicy spellings, asyncStreamFile ETag/304, boot precedes command dispatch, app.testing() runs sync boot, Environment.production arguments are process args, app.directory is settable, template compiler accepts string literals inside attribute interpolation
metadata:
  type: project
---

Verified 2026-10-07 while planning #116 (vapor 4.122.x checkout under
`.build/checkouts/vapor`; file:line cited). Re-check on a Vapor bump.

- **`HTTPHeaders.CacheControl.serialize()` directive order is per-process
  random**: it filters two `[String: WritableKeyPath]` dictionaries
  (`HTTP/Headers/HTTPHeaderCacheControl.swift:160–193`). Any test that pins
  a multi-directive `Cache-Control` string must have the code write the
  header as a literal via `replaceOrAdd(name: .cacheControl, value:)`.
  Single-directive policies (`.noCache` → `no-cache`) are safe.
  `FileMiddleware(publicDirectory:cachePolicy:)` has `.browserDefault`
  (no header), `.noCache`, `.cacheUpToDuration(_:)`, `.custom(...)`
  (`Middleware/FileMiddleware.swift:199–226`).
- **`req.fileio.asyncStreamFile(at:chunkSize:mediaType:advancedETagComparison:onCompleted:)`**
  sets `ETag` (mtime-size) and answers `If-None-Match` with 304 itself
  (`Utilities/FileIO.swift:485–530`); content type comes from the
  extension. It throws on a missing file — check existence first for a
  typed 404.
- **Boot precedes command dispatch**: `Application.startup()` calls
  `asyncBoot()` (willBoot/didBoot handlers) *then* `console.run(commands)`
  (`Application.swift:232–243`), so a `LifecycleHandler` cannot know which
  subcommand runs except by reading `app.environment.arguments` — the full
  array including the executable at index 0, with `--env`/`--log` already
  stripped by `Environment.detect`, so the subcommand is at index 1.
  (`commandInput.arguments` drops the executable, shifting indices by one.) `LifecycleHandler`'s
  async hooks default to the sync ones (`Utilities/LifecycleHandler.swift`).
- **`app.testing()` calls the sync `boot()`** (`VaporTesting/
  TestingApplicationTester.swift:14`), so didBoot runs in tests and a
  throwing didBoot surfaces as `try app.testing()` throwing.
- **`withApp` is `.testing` only.** A production-environment test does
  `Application.make(Environment(name: "production", arguments: ["App"]))`
  + `defer asyncShutdown`. `Environment.production`'s default `arguments`
  are `ProcessInfo.processInfo.arguments` (`Environment/Environment.swift:
  94,157`) — under `swift test` that is the runner's command line; pass
  arguments explicitly. `Application.make(_, logger:)` exists for a
  capturing `LogHandler` (swift-log is re-exported by Vapor,
  `Exports.swift:8`).
- **`app.directory` is settable** (`Core/Core.swift:70–73`):
  `DirectoryConfiguration(workingDirectory:)` with a slash-terminated path
  points an app at a temp root; `publicDirectory` stays capital-P.
- **Template compiler + string literal in an attribute interpolation**:
  `href={ context.assetPath("x.css") }` compiles (probed with
  `.build/debug/cumulus-template-compiler <in> <out> <views>`) to
  `raw("… href=\"")` / `text(context.assetPath("x.css"))` / `raw("\" …")`.
  The compiler binary in `.build/debug` is the cheapest codegen probe.
- **Vapor `AsyncCommandGroup`** (console-kit): `commands: [String: any
  AnyAsyncCommand]`, optional `defaultCommand`; register with
  `app.asyncCommands.use(group, as: "name")`; a `CommandInput(arguments:
  ["App", "group", "sub"])` run through the group dispatches to `sub`.

**Why:** #116 needed every one of these to make its acceptance criteria
(pinned header strings, "loaded once at serve start", two log messages)
testable without wrapping Vapor's `serve`.

**How to apply:** cite for #117 (importmap boot check has the same
boot-before-dispatch shape), #119 (production boot in Docker), any
middleware that sets cache headers, and any plan that needs a production
or log-capturing test. Related: [[cumulus-vapor-command-facts]],
[[cumulus-fixture-and-test-facts]], [[cumulus-swiftpm-consumer-facts]].
