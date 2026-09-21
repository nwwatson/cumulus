# Issue #13: cumulus dev: build, serve, watch, restart

## Understanding

Replace the `Dev` placeholder in `Sources/cumulus/CLI.swift` with the M0
inner loop: `cumulus dev [directory]` run against an app that `cumulus new`
(#12) generated. It builds the app's `App` product with `swift build`,
launches `<bin-path>/App serve`, polls the app's source tree for changes,
debounces bursts, rebuilds, and — only if the build succeeded — replaces
the serving process. A failed build prints swiftc's diagnostics and leaves
the old server up. Every cycle prints the build's wall time. When
`app/assets/tailwind/application.css` exists it also runs the Tailwind
standalone CLI in watch mode, or prints one line and carries on when the
binary is not installed. Ctrl-C (or SIGTERM from a script) stops the
server and Tailwind and waits for both before exiting.

Criterion by criterion, with the interpretation this plan takes:

| Criterion | State on master | Interpretation / remaining |
|---|---|---|
| Builds, launches, restarts on source or template change | Placeholder prints "lands in M0/M1" | `swift build --product App` in the app directory, then `<swift build --show-bin-path>/App serve`. Template changes need no special path: the plugin declares `.html` inputs, so `swift build` re-runs exactly the changed template's command (verified for #10). "Source" = everything under `app/` except `app/assets/`, plus `Package.swift` and `Package.resolved` |
| Debounces bursts; failed build leaves previous process serving, prints diagnostics | — | Poll-based watcher with a quiet-tick debounce (below); build output is passed straight through to the terminal; on failure the loop prints `build failed after N.Ns — still serving the previous build` and keeps the old child |
| Runs Tailwind standalone CLI in watch mode when a config is present; degrades when absent | — | Config = `app/assets/tailwind/application.css` (what #12 ships; Tailwind v4 is CSS-first, no `tailwind.config.js`). Binary = `bin/tailwindcss` in the app, else `tailwindcss` on `PATH`. Absent → one printed line, loop continues |
| Ctrl-C shuts down every child cleanly | — | `SIG_IGN` + `DispatchSource.makeSignalSource` for SIGINT and SIGTERM (verified both platforms); supervisor stops each child with SIGTERM, waits ≤ 5 s, escalates to SIGKILL, and `waitUntilExit`s before the parent exits |
| Prints rebuild duration each cycle | — | `built in 84.2s` on the first build, `rebuilt in 2.9s` thereafter (draft 04's demo script asserts on this line; keep the format stable) |
| Replaces the placeholder | — | `Dev` moves to `Dev.swift`; `Generate` and `Routes` placeholders stay |

**Interpretation flagged: the app-directory argument.** The issue shows a
bare `cumulus dev`, assuming the binary is on `PATH` and run from inside
the app. In M0 nothing installs it (#12's decision), so the demo runs it
as `swift run --package-path <cumulus> cumulus dev <app>` — and
`--package-path` **changes the working directory** (verified from
`swift run --help`: "This changes the working directory before any other
operation"). A bare `cumulus dev` would therefore look for `Package.swift`
inside the *framework* checkout. The command takes an optional positional
`directory` (default `.`) resolved to an absolute path before anything
else, and every child process runs with that directory as its cwd. This is
one argument, not a flag zoo; it is the difference between the M0 demo
being runnable and not.

**Verified during planning (macOS Swift 6.4 / Xcode 26; Linux in
`swift:6.2-noble` via Docker, scratch program):**

1. **`DispatchSource.makeFileSystemObjectSource` does not exist on Linux**
   — it is a compile error ("type 'DispatchSource' has no member
   'makeFileSystemObjectSource'"), not a runtime no-op. The M0 ledger's
   "DispatchSource/inotify" sizing note was a guess. On macOS a directory
   vnode source fires for direct children only; a write inside a
   subdirectory is **not** seen by the parent's source (probed), so a
   recursive watch needs one fd per directory and a re-scan on every
   directory add. Raw `inotify` via Glibc would be a second, Linux-only
   code path that the dev machine cannot exercise (CI is disabled). **This
   plan uses a polling watcher** (Foundation `FileManager` enumeration,
   mtime + size snapshot, 500 ms period). The tree is a few dozen files;
   one walk per half-second is negligible, and it is the same code on
   both platforms. Sub-second mtime resolution is real on both (probed:
   two writes 10 ms apart differ by ~12–17 ms), and size is compared too
   so a same-tick edit that keeps the mtime still registers.
2. **Signal sources work on both platforms** — `signal(SIGINT, SIG_IGN)`
   followed by `DispatchSource.makeSignalSource(signal:queue:)` fires on
   macOS and Linux. Two Linux-specific cautions: the source must be
   *activated* before a signal arrives (a `resume()` immediately followed
   by `kill()` lost the signal and the default action killed the process;
   real Ctrl-C never races this, but a test must not either), and
   **do not block signals with `pthread_sigmask`** — that variant hung a
   later `waitUntilExit` on a child (children inherit the mask). Vapor
   itself does exactly the `SIG_IGN` + source pattern
   (`ServeCommand.swift`, 4.122.1), so the parent and child cannot
   conflict.
3. **`Process.terminate()` delivers SIGTERM, `terminationHandler` runs,
   `kill(pid, SIGKILL)` + `waitUntilExit` works** on both platforms; a
   child ended by a signal reports `terminationReason == .uncaughtSignal`.
   The `terminationStatus` number after escalation was not consistent
   across the probe variants — assert on the reason, never the number.
4. **Vapor's `serve` shuts down gracefully on SIGINT or SIGTERM**
   (`ServeCommand` installs both) and binds with `reuseAddress: true` by
   default, so a restarted child rebinds `127.0.0.1:8080` immediately
   after the old one exits.
5. **`swift build --show-bin-path`** prints `.build/out/Products/Debug` on
   macOS (swiftbuild) and `.build/<triple>/debug` on Linux — never assume
   `.build/debug`. Run it once per build (it is cheap) and launch
   `<bin-path>/App`.
6. **Tailwind v4 standalone CLI** (probed on the binary vendored by the
   `tailwindcss-ruby` gem, v4.2.4): `tailwindcss -i <in> -o <out>
   --watch[=always]`; `always` keeps watching when stdin is closed, which
   is what a supervised child without a tty needs. The `tailwindcss` on
   this machine's `PATH` is an rbenv shim that exits non-zero without
   printing — "on `PATH`" is not "works"; the runner must treat a child
   that exits non-zero as "Tailwind stopped (status N)" and keep the loop
   alive, not as a fatal error. Neither the `swift:6.2-noble` image nor a
   fresh macOS has the binary: the degrade path is the common path.
7. **`.build/` is gitignored in the generated app**, so Tailwind v4's
   automatic content detection (which honours `.gitignore`) will not scan
   the build directory. `public/` must be excluded from the *rebuild*
   watcher, or Tailwind's own output would trigger a Swift rebuild loop.

Nothing makes the issue unimplementable; the plan proceeds. The in-process
job worker is M3 (issue "Out of scope"; ADR 0003 names `cumulus dev` as
the worker host, later).

## Milestone

**M0 — Compiler + skeleton.** PRD §5's M0 acceptance line is literally
this command: "clone → `bin/setup` → `cumulus dev` → edited template
rebuilds and renders", and PLAN.md's ladder row repeats it. The Prose need
is PRD §3 / PLAN.md "The Prose port": every page of the port is written
inside this loop, and PRD §6 names "the inner loop dies" as the risk the
compiled-template bet must survive — the per-cycle duration print is how
#26 and the M0 exit ritual see it. #27 (the demo script) is blocked on
this.

## ADR Coverage

**No new app-developer-facing API is introduced.** `cumulus dev` is a CLI
entry point named in PRD §4.6 and the issue; it adds no type, protocol,
macro or signature that app code compiles against. The repo has never
ADR'd a CLI command (#12's `cumulus new … --path` was not), and the #12
plan's gate accepted that reading. What the command *runs* is all
existing surface: SwiftPM (`swift build`), Vapor's `serve` command, the
Tailwind standalone CLI (locked in PRD §4.4 and ADR 0002's "no Node"
stance), and the generated app's own layout (`app/`, `public/`, the
Tailwind entry file) decided by #12 and recorded in the conventions skill.

Deliberately **not** introduced because it would need an ADR: a
`cumulus.toml`/`Procfile`-style config for extra dev processes, a
`Dev.Process` API apps register with, a `--workers` flag (ADR 0003's
in-process worker is M3 and will arrive with the queue's own design), and
any asset-pipeline behaviour beyond running the Tailwind binary
(CumulusAssets, M1). If the gate wants any of these, that is
`/design-api` first. **No `needs-adr`; the pipeline continues.**

## Files to Touch

- `Sources/cumulus/CLI.swift` — delete the `Dev` placeholder struct;
  `subcommands:` keeps `Dev.self`. `Generate` and `Routes` untouched. The
  root stays `ParsableCommand` (the loop below is synchronous).
- `Sources/cumulus/Dev.swift` (new) — `struct Dev: ParsableCommand`:
  `@Argument var directory: String = "."` (help: "Application directory;
  defaults to the current directory"), `run()` resolves it to an absolute
  `URL`, validates it is an app (`Package.swift` and `app/` exist, else
  `DevError.notAnApplication`), then hands off to `DevRunner`. `///` doc
  names `bin/dev`/Foreman and the divergence (a real compile per save,
  duration printed as a feature). `enum DevError: Error,
  CustomStringConvertible, Equatable` — `notAnApplication(String)`,
  `swiftNotFound`, `binaryNotFound(String)` (product built but
  `<bin-path>/App` missing).
- `Sources/cumulus/Dev/DevLoop.swift` (new) — the **pure** state machine
  the unit tests target. `struct DevLoop` with `enum Phase { idle,
  building, serving, failed }`-style state plus `dirty: Bool`, fed
  `enum Event { tick(changes: [String]), buildFinished(succeeded: Bool,
  duration: Duration), serverExited(status: Int32), shutdownRequested }`
  and returning `[Effect]` where `enum Effect: Equatable { startBuild,
  restartServer, print(String), stopChildren }`. Rules: a tick with
  changes marks dirty and prints nothing; a tick with **no** changes while
  dirty and not building emits `startBuild` (the debounce is "one quiet
  tick"; at a 500 ms period that is the 0.5–1 s bursts editors produce);
  changes during a build set dirty again so the loop rebuilds once more
  when the build finishes — bursts coalesce into at most one extra build;
  `buildFinished(true)` → `print("rebuilt in …")` + `restartServer`;
  `buildFinished(false)` → `print("build failed after … — still serving
  the previous build")` and no restart; `serverExited` while serving →
  print and wait for the next change (no automatic relaunch loop — a
  crash-looping server would spam); `shutdownRequested` → `stopChildren`
  and the loop ends. No `Foundation`, no clocks, no processes in this
  file.
- `Sources/cumulus/Dev/FileSnapshot.swift` (new) — `struct FileSnapshot:
  Equatable` mapping relative path → `(modified: Date, size: Int)`;
  `static func take(root: URL, watching: [String], excluding: [String])
  throws -> FileSnapshot` walks `watching` (`app/`, `Package.swift`,
  `Package.resolved`) with `FileManager.enumerator`, skipping any path
  whose first component is in `excluding` (`app/assets`, `.build`,
  `.swiftpm`, `.git`, `public`); `static func changes(from old:
  FileSnapshot, to new: FileSnapshot) -> [String]` returns added,
  removed and modified paths, sorted. Pure diff, testable without a
  clock; `take` is tested against a temp dir.
- `Sources/cumulus/Dev/ChildProcess.swift` (new) — `final class
  ChildProcess: Sendable` wrapping Foundation `Process` (mutable state
  behind a `Mutex` from `Synchronization`; the package already requires
  macOS 15): `init(label:, executable: URL, arguments:, currentDirectory:
  URL)`, `func start(onExit: @Sendable (Int32) -> Void) throws`
  (stdout/stderr inherited — the app's and Tailwind's logs go straight to
  the terminal, prefixed by nothing; Vapor's own logger already labels
  its lines), `func stop(gracePeriod: Duration)` — `terminate()`
  (SIGTERM), wait up to the grace period, then `kill(pid, SIGKILL)`, then
  `waitUntilExit()`; idempotent (a second `stop` or a stop after the
  child already exited is a no-op), `var isRunning: Bool`. Doc comment
  states why no `pthread_sigmask` and why stopping is always
  wait-for-exit (port reuse and #27's "always kills the child
  processes").
- `Sources/cumulus/Dev/Builder.swift` (new) — `struct Builder` with
  `func build() -> (succeeded: Bool, duration: Duration)`: runs
  `/usr/bin/env swift build --product App` with cwd = app dir, stdio
  inherited (so `file:line:col: error:` lines print exactly as swiftc
  emits them, including the plugin tool's stderr which arrives as the
  first line), timed with `ContinuousClock`; `func binaryPath() throws ->
  URL` runs `swift build --show-bin-path` (captured) and appends `App`,
  throwing `DevError.binaryNotFound` if missing. `swift` missing on
  `PATH` → `DevError.swiftNotFound`.
- `Sources/cumulus/Dev/Tailwind.swift` (new) — `struct Tailwind`:
  `static func configuration(in app: URL) -> URL?` (the entry CSS if
  present), `static func locate(in app: URL, path: String) -> URL?`
  (`bin/tailwindcss` under the app first, then each `PATH` entry —
  resolved by hand so absence is a clean `nil`, not `/usr/bin/env`'s exit
  127), `static func command(binary: URL, input: URL, output: URL) ->
  [String]` = `[binary, "-i", input, "-o", output, "--watch=always"]`.
  Output is `public/tailwind.css` (the #12 layout links `/tailwind.css`
  and `.gitignore` already ignores it).
- `Sources/cumulus/Dev/DevRunner.swift` (new) — the impure driver, kept
  thin: builds the initial `FileSnapshot`, installs the two signal sources
  (`SIG_IGN` first, then `makeSignalSource`, `resume()`, on a private
  serial queue) that push `.shutdownRequested` into a `Mutex`-guarded
  inbox, starts Tailwind (or prints the degrade line), runs the first
  build synchronously (`built in …`; if it fails, print and keep
  watching — there is nothing to serve yet, say so), launches the server,
  then loops: sleep 500 ms, take a snapshot, diff, drain the inbox, feed
  events to `DevLoop`, execute effects. `startBuild` runs the build
  synchronously on the loop thread (the process is idle otherwise, and a
  synchronous build is what makes "changes during a build set dirty"
  trivially correct: the next tick sees them). Exits with status 0 after
  `stopChildren` has waited for every child; a child that will not die
  after SIGKILL is not a case that exists.
- `Tests/CumulusCLITests/DevLoopTests.swift` (new) — Test Strategy.
- `Tests/CumulusCLITests/FileSnapshotTests.swift` (new) — Test Strategy.
- `Tests/CumulusCLITests/ChildProcessTests.swift` (new) — Test Strategy.
- `Tests/CumulusCLITests/TailwindTests.swift` (new) — Test Strategy.
- `Tests/CumulusCLITests/DevCommandTests.swift` (new) — parse and
  `notAnApplication` cases.
- `Sources/cumulus/AppTemplate/README.md` — replace the "`cumulus dev`
  … is not available yet — it lands with #13" paragraph with the M0
  invocation: from the app directory, `<cumulus>/$(cd <cumulus> && swift
  build --show-bin-path)/cumulus dev`, or `swift run --package-path
  <cumulus> cumulus dev "$PWD"` (absolute, because `--package-path`
  changes the working directory); what it prints; that Tailwind is
  optional and how to install the standalone CLI. Keep `swift run App
  serve` as the no-watch alternative. (`Tests/CumulusCLITests/NewCommandTests.swift`'s
  `generatedTree` is unaffected — same file, new text.)
- `.claude/skills/cumulus-conventions/SKILL.md` — one bullet under "App
  layout (`cumulus new`, #12)": `cumulus dev [dir]` builds `App`,
  serves `<bin-path>/App serve`, polls `app/**` (minus `app/assets`) +
  `Package.swift`, runs `tailwindcss --watch=always` into
  `public/tailwind.css` when the entry CSS exists; it is Foundation-only
  and polling on purpose (no `DispatchSource` vnode on Linux).
- `docs/issues/m0/README.md` — tick `#13 — cumulus dev`.
- `docs/plans/issue-13.md` — this file.

Not touched: `Package.swift` (no new target, product or dependency —
`Synchronization` and `Dispatch` are toolchain modules), `bin/check`,
`Sources/CumulusCore/**`, `Sources/CumulusView/**`,
`Sources/CumulusTemplates/**`, `Plugins/**`,
`Sources/cumulus-template-compiler/**`, `Sources/cumulus/New.swift`,
`Sources/cumulus/AppGenerator.swift`, every other file under
`Sources/cumulus/AppTemplate/`, every golden, `docs/adr/**`,
`docs/issues/m0/04-m0-demo-script.md` (#27 reads this plan's output
format; do not edit the draft here).

## Order of Operations

1. **`DevLoop.swift` + `DevLoopTests`** first, red then green. The
   reducer has no I/O, so this is where debounce, coalescing, keep-serving
   -on-failure and shutdown ordering get pinned before any process exists.
   Verify: `swift test --filter DevLoopTests`.
2. **`FileSnapshot.swift` + `FileSnapshotTests`.** Pure diff cases, then
   the temp-dir `take` cases (exclusions honoured, nested files seen, a
   same-size rewrite detected via mtime, a rewrite within the same mtime
   tick detected via size — write different lengths).
3. **`ChildProcess.swift` + `ChildProcessTests`** using `/bin/sh -c`
   children (present on both platforms; the Linux probe used it). Verify
   graceful stop, SIGKILL escalation on a `trap '' TERM` child, idempotent
   stop, `onExit` for a child that exits by itself.
4. **`Tailwind.swift` + `TailwindTests`.** Pure: `locate` against a
   synthetic `PATH` string built from temp dirs (an executable file in
   one, nothing in another), `bin/tailwindcss` precedence, `command`
   argument shape, `configuration(in:)` present/absent.
5. **`Builder.swift`, `DevRunner.swift`, `Dev.swift`**; delete the
   placeholder in `CLI.swift`. `DevCommandTests`: `Dev.parseAsRoot([])`
   yields `directory == "."`, `parseAsRoot(["/x"])` yields `"/x"`, and
   `run()` against an empty temp dir throws `DevError.notAnApplication`
   before spawning anything. `swift format lint --strict --recursive
   Sources Tests Plugins`.
6. **Manual end-to-end on macOS** (this is the issue's own test plan —
   the demo script #27 automates it later): `swift run cumulus new
   /tmp/x/hello --path .`, then from `/tmp/x/hello` run the built
   `cumulus dev`. Expect: `built in …`, Vapor's "Server started on
   http://127.0.0.1:8080", `curl localhost:8080` shows the page; edit
   `app/views/pages/home.html`, expect `rebuilt in …` and the change on
   reload; introduce a syntax error, expect the plugin diagnostic and
   "still serving the previous build" with the page still up; fix it,
   expect a rebuild; Ctrl-C, expect both children gone (`pgrep -f "App
   serve"` empty). With the Tailwind binary absent expect exactly one
   degrade line; with it on `PATH` (the vendored gem binary works:
   `~/.rbenv/versions/*/lib/ruby/gems/*/gems/tailwindcss-ruby-*/exe/*/tailwindcss`)
   expect `public/tailwind.css` to appear and styles to apply.
7. **Linux run of the same loop** in `swift:6.2-noble` on the container's
   native filesystem (not a bind mount of the macOS tree — case
   sensitivity and mtime behaviour must be the container's): mount the
   checkout read-only, `cumulus new` into `/tmp` inside the container,
   run `dev` there, `curl`, edit, `kill -INT` the parent, confirm no
   orphans (`ps`). This replaces the `generator-linux` CI job the repo no
   longer runs. Note the cold build is ~2.5 min on an M-series Mac and
   slower under emulation; budget for it.
8. **Docs**: README template paragraph, conventions-skill bullet, tick
   #13 in `docs/issues/m0/README.md`.
9. **Gate and PR.** `bin/check`; also `CUMULUS_GENERATOR_BUILD=1 swift
   test --filter CumulusCLITests` because the README template changed
   (CLAUDE.md: "when the CLI generator changes"). Stage files explicitly
   (never `git add -A`; `.claude/agent-memory/**` is versioned). Commit
   body names M0. PR body states the `bin/check` result, the macOS and
   Linux manual-loop results with the printed durations (they are #26's
   first data points), the `directory` argument interpretation for the
   gate, and the hand-off to #27: the exact lines the demo script should
   grep (`built in `, `rebuilt in `, `still serving the previous build`).

## Test Strategy

All Swift Testing in the existing `Tests/CumulusCLITests` target
(`@testable import cumulus_cli`). No goldens (nothing in the template
compiler changes), no Mongo (nothing here touches it), no nested
`swift build` in the new tests — the existing gated
`generatedAppBuildsAndServesThePage` still covers "the generated app
builds", and the dev loop's end-to-end proof is the manual run in
steps 6–7 and, once #27 lands, `bin/demo-m0`. The issue's Tests section
asks for exactly this split.

**`@Suite("cumulus dev loop")` — `DevLoopTests`, pure, always runs:**
- `a change followed by a quiet tick starts one build` — `[tick([a]),
  tick([])]` → `[[], [.startBuild]]`.
- `a burst of changes across ticks starts one build` — `[tick([a]),
  tick([b]), tick([c]), tick([])]` → only the last emits `.startBuild`.
- `changes during a build queue exactly one more build` — `tick([a])`,
  `tick([])` (build starts), `tick([b])`, `tick([c])`,
  `buildFinished(true)` → effects contain `.restartServer` and then, on
  the next quiet tick, one `.startBuild`; a second quiet tick emits
  nothing.
- `a failed build keeps the previous server` — after a serving state,
  `buildFinished(false, …)` emits a `.print` containing "still serving"
  and no `.restartServer`; the phase is still serving.
- `a failed first build serves nothing and says so` — from idle, no
  server yet: the print differs ("nothing to serve yet") and there is no
  `.restartServer`.
- `the duration is printed every cycle` — `.print("built in 84.2s")` for
  the first success, `.print("rebuilt in 2.9s")` after; assert the exact
  format `%.1fs` because #27 greps it.
- `a server exit is reported and waits for a change` — `serverExited(1)`
  → a `.print`; a following quiet tick emits nothing; a change then a
  quiet tick emits `.startBuild`.
- `shutdown stops children and ends the loop` — `shutdownRequested` →
  `[.stopChildren]` and `isFinished == true`; events after that produce
  no effects.

**`@Suite("file snapshot")` — `FileSnapshotTests`:**
- `diff reports added, removed and modified paths sorted` — pure, three
  literal snapshots.
- `take walks nested directories and honours exclusions` — temp dir with
  `app/views/pages/home.html`, `app/assets/tailwind/application.css`,
  `public/tailwind.css`, `.build/x`, `Package.swift`; only the first and
  last appear.
- `a rewrite with the same size is detected by mtime` and `a rewrite in
  the same instant is detected by size` — write, snapshot, rewrite,
  snapshot, diff non-empty.

**`@Suite("child process")` — `ChildProcessTests`, real processes,
`/bin/sh`:**
- `stop terminates a cooperative child and waits` — `sh -c 'trap "exit
  3" TERM; while true; do sleep 0.1; done'`; after `stop(gracePeriod:
  .seconds(5))`, `isRunning == false` and `onExit` saw status 3.
- `stop escalates to SIGKILL after the grace period` — `sh -c 'trap ""
  TERM; …'`, `gracePeriod: .milliseconds(300)`; returns within ~1 s with
  the child gone (assert `isRunning == false`; do not assert the raw
  status number — read `terminationReason` if anything).
- `stop is idempotent` — call twice; second returns immediately.
- `onExit fires when the child exits on its own` — `sh -c 'exit 7'`,
  wait via a `DispatchSemaphore`/`confirmation`, status 7.
`.timeLimit(.minutes(1))` on the suite; no `pthread_sigmask` anywhere in
tests or code (Understanding point 2).

**`@Suite("tailwind")` — `TailwindTests`:**
- `locate prefers bin/tailwindcss in the app` (temp app with an
  executable `bin/tailwindcss`, plus a `PATH` dir holding another) → the
  app one.
- `locate falls back to PATH` and `locate returns nil when absent`
  (synthetic `PATH` of two temp dirs; the function takes the `PATH`
  string as a parameter, never reads the real environment in tests).
- `command uses watch=always into public/tailwind.css`.
- `configuration is the v4 entry css or nil`.

**`@Suite("cumulus dev command")` — `DevCommandTests`:** the two parse
cases and `refuses a directory that is not an application`.

**Existing tests and goldens:** none change. `NewCommandTests.generatedTree`
lists `README.md` by path only, so the README text change is invisible to
it; the gated nested build still passes because no Swift in the template
moves. `CumulusTemplatesTests/Goldens/`, `CumulusViewTests`,
`CumulusFixturesTests` are untouched. The lint step now covers five new
Swift files under `Sources/cumulus/Dev/`, which is new coverage, not a
regression.

**Linux, with CI disabled:** the unit suites above run under `swift test`
inside `swift:6.2-noble` as part of step 7 (mount the checkout, `swift
test --filter CumulusCLITests` — no Mongo needed). The two Linux-specific
faults this issue can hit are the case-sensitive `public/`/`app/`
spellings (all lowercase in this plan, matching #12's fix) and Glibc
imports for `kill`, `SIGKILL`, `SIGTERM`, `SIGINT` (`#if canImport(Glibc)`
exactly as `AppGenerator.swift` already does).

## Non-Goals

- **No native file-system events** — no `DispatchSource` vnode tree, no
  `FSEvents`, no raw `inotify`, no `kqueue`. Polling is the decision
  (Understanding point 1). If the poll ever shows up in a profile, file
  a follow-up with the number; do not add a platform fork here.
- **No state-preserving hot reload** — PRD §8 open question 1; the loop
  is build → restart, full stop.
- **No job worker, no `--workers`** — M3 (ADR 0003 names `cumulus dev`
  as the future host; the queue does not exist yet).
- **No `Procfile`/config file, no user-registered extra processes, no
  `cumulus dev` plugin API** — would need an ADR; M0 has one server and
  one optional Tailwind child.
- **No `--port`, `--hostname`, `--env`, pass-through arguments after
  `--`, `--product`, `--skip-tailwind`, `--release`** — the server runs
  Vapor's defaults (`127.0.0.1:8080`, development), the product is `App`
  because #12 fixed the module name for every generated app. Anyone
  wanting a different port runs `swift run App serve --port` themselves;
  file follow-ups when the port needs one.
- **No auto-relaunch of a crashed server** — a server that exits is
  reported and relaunched on the next successful build, not in a loop.
- **No log prefixing/colouring/multiplexing of child output** — stdio is
  inherited; Vapor's logger and swiftc already label their lines.
- **No `swift build` output parsing** — the diagnostics are printed as
  emitted; do not build a "pretty diagnostics" layer or count errors.
- **No installing `cumulus` on `PATH`, no `bin/dev` wrapper in the
  generated app** — the README documents the two M0 invocations; a
  `bin/dev` that hard-codes a framework path would be wrong for the
  Prose port's committed tree. If the gate wants `bin/dev`, it is a
  one-line shell file in `AppTemplate/bin/` plus a `generatedTree` entry —
  a follow-up, not this PR.
- **No Tailwind installation, download, or version pinning** — the CLI
  is found or it is not (PRD: no Node; CumulusAssets M1 decides how the
  binary is provisioned for release builds).
- **No `.env` loading, no `Environment` juggling** — the child inherits
  the parent's environment, nothing more.
- **No async rewrite of the CLI root** (`AsyncParsableCommand`) — the
  loop is synchronous on purpose; do not convert `CumulusCLI` "while in
  there".
- **No edits to `docs/issues/m0/04-m0-demo-script.md`** — #27 will read
  this plan's output lines; note them in the PR body instead.
- **No `bin/bench-rebuild`, no `docs/perf/inner-loop.md`** — #26 owns
  the baseline; this PR only reports its two manual-run durations in the
  PR body.

## Risks

- **Polling latency vs. the debounce.** One quiet tick at 500 ms means a
  save is noticed within ≤ 0.5 s and the build starts ≤ 1 s after the
  last write. If the implementer shortens the period, the "one quiet
  tick" debounce shortens with it and editor write-then-rename sequences
  (Vim, VS Code atomic saves) may split into two builds; keep 500 ms
  unless a measurement says otherwise.
- **First build is slow and silent-looking.** A cold `swift build` of a
  generated app is ~2.5 min on an M-series Mac (memory: #12's number);
  the loop must print `building App…` *before* the first build so the
  demo reader does not think it hung. swiftc's output is passed through,
  which also helps.
- **`--package-path` chdir.** Anyone invoking through `swift run
  --package-path` must pass an absolute app directory; the README says
  so. A relative `directory` is resolved against the cwd *the CLI
  sees*, which is the framework checkout in that invocation. The
  `notAnApplication` error message should print the absolute path it
  checked so this mistake is legible.
- **Ctrl-C reaches children twice.** The terminal sends SIGINT to the
  whole foreground process group, so `App` and `tailwindcss` get it
  directly *and* the supervisor sends SIGTERM. Vapor handles both
  idempotently (its sources are cancelled after the first shutdown);
  Tailwind exits on either. Harmless, but the supervisor must tolerate
  `terminate()` on an already-exited process (Foundation throws an
  Objective-C exception on macOS if `terminate()` is called on a process
  that never launched — guard on `isRunning` and on "started" state).
- **`Process` + `Mutex` + Swift 6.** `Process` is not `Sendable`; keep
  it inside the `Mutex` and never let it escape a `withLock` closure.
  `terminationHandler` runs on an arbitrary thread — it may only push an
  event into the inbox.
- **Same-instant mtime and swiftbuild.** On macOS the bin path lives under
  `.build/out/`; on Linux under `.build/<triple>/`. Both are under the
  excluded `.build`, so the build's own writes never re-trigger the
  watcher. `Package.resolved` is rewritten by `swift build` on first
  resolve — that is *inside* the watched set and would cause one extra
  rebuild after the first build on a fresh app. Acceptable, but the
  implementer should re-snapshot immediately after each build completes
  (before the next tick) so build-side writes to watched files are
  absorbed rather than counted as changes.
- **Tailwind exit is not fatal, but its absence of output is confusing.**
  When the binary is a broken shim (this machine), Tailwind "starts" and
  exits non-zero at once. Print `tailwind exited (status N); continuing
  without it` and do not relaunch.
- **No CI.** Everything Linux is on the implementer's Docker run in step
  7; the PR body must show it happened. A `swift:6.2-noble` cold build of
  the generated app inside emulation on Apple silicon (`--platform
  linux/amd64`) is much slower than native arm64 — use the arm64 image
  the machine already pulled.
- **`Synchronization.Mutex` on Linux** ships with the Swift 6 toolchain
  (`swift:6.2-noble`), but this repo has not used it yet; if the
  implementer hits an import problem, `NSLock` is the fallback and needs
  no plan change.

## Complexity Assessment

**high — agreeing with `complexity:high`, for different reasons than the
ledger gave.** The ledger sized it high for "cross-platform file watching
with no new dependency (DispatchSource/inotify)"; planning showed that
fork is a dead end (no vnode source on Linux, nested-directory blindness
on macOS) and replaced it with a polling watcher that is ~60 lines of
portable Foundation. What keeps it high is process supervision under
strict concurrency with real signals on two platforms and no CI: the
Linux behaviours had to be probed in Docker (three variants failed before
one passed), `Process`/`Mutex`/`DispatchSource` interplay in Swift 6 mode
is where subtle hangs live (one was reproduced during planning), and the
end-to-end proof is manual on both platforms. Roughly ~400 lines of
implementation across six small files plus five test suites; the reducer
design confines the tricky logic to pure, fully testable code, which is
what keeps this from being higher.

## Amendment — review findings (PR #55) — 2026-09-21

Review: the PR #55 review of commit `f8d09c4` on
`issue-13-cumulus-dev-build-serve-watch-restart` (verdict mergeable; three
Should Fix items the maintainer accepted to fold into the PR). Every
section above stands as the record of what shipped; this section is the
whole delta. The review's Nits (the `ChildProcess` class-doc wording, the
pid-reuse narrowing in `stop`, the late `tailwind exited` line, the
empty-`PATH`-component split) are **not** in scope — file them if they
ever bite.

### What the amendment plans

1. **Ctrl-C during `swift build --show-bin-path` must shut down quietly**
   (review Should Fix 1, `Builder.swift:29-46`, `DevRunner.swift:96-98`).
2. **The signal-disposition invariant gets a comment, an enforced sync
   point, and a test** (Should Fix 2, `DevRunner.swift:172-185`).
3. **`DevRunner` glue gets a unit seam** (Should Fix 3): the generation
   filter moves into `DevLoop`; the post-build `Package.resolved`
   absorption becomes a pure static; the shutdown-during-effect skip is
   delegated to `DevLoop.isFinished` and driven from a runner entry point
   that takes the inbox and the builder, so it is testable without
   signals or a real build.

### Probe evidence this amendment rests on (planner-run, 2026-09-21)

Scratch programs replaying the exact `installSignalHandlers` sequence,
macOS (Xcode 26) and `swift:6.2-noble` arm64 in Docker. These change the
picture from the review in three ways:

- **`resume()` does not replace `SIG_IGN` synchronously on Linux.** Read
  with `sigaction(sig, nil, &cur)` immediately after `resume()` the
  disposition is still `SIG_IGN`; libdispatch's handler appears ~1 ms
  later. The invariant is therefore *not* "no child between
  `signal(SIG_IGN)` and `resume()`" but "no child before the source is
  **registered**". Today `startTailwind` runs straight after
  `installSignalHandlers` returns — `Process.run()` takes longer than
  1 ms so it has never lost, but it is a race, not an ordering.
- **`setRegistrationHandler` is a reliable, platform-neutral sync point.**
  On both platforms it fires once the source is registered (≈20–300 µs);
  on Linux the disposition is the libdispatch handler by then and a
  `kill(getpid(), sig)` issued immediately afterwards is delivered (five
  of five trials on the first install of each signal). This is the seam
  that turns the invariant into code.
- **libdispatch on Linux installs its `sigaction` handler once per signal
  per process.** A second `signal(sig, SIG_IGN)` + new source on the same
  signal in the same process leaves `SIG_IGN` in place permanently: the
  self-signal is lost and children inherit the ignore (`trap 'exit 3'
  TERM` child exits 9 instead of 3). Restoring `SIG_DFL` in between does
  not help. Consequence: **at most one `installSignalHandlers` per test
  process, and it must be the only thing that ever ignores those
  signals.** This rules out the review's implied design of several tests
  that each install the handlers, and it is why the runner-loop tests
  below never touch signals.
- `cancel()` leaves the libdispatch handler in place on Linux and
  `SIG_IGN` on macOS (kqueue never changes the disposition; without
  `SIG_IGN` on macOS the probe was killed by its own SIGINT, exit 130 —
  so `SIG_IGN` stays required and cannot be made Linux-only).
- Darwin Foundation resets dispositions in children (`SIG_IGN`-only
  parent's `trap` child still exited 3 on macOS); corelibs does not
  (exited 9). Confirms the review.

### Files to Touch (delta)

- `Sources/cumulus/Dev/Builder.swift` — add
  `protocol AppBuilding { func build() throws -> (succeeded: Bool, duration: Duration); func binaryPath() throws -> URL }`
  with a `///` doc ("what `DevRunner` needs from a build; `Builder` is the
  only production conformer, tests script it") and `extension Builder:
  AppBuilding {}` (or conform inline). No behaviour change in `Builder`.
- `Sources/cumulus/Dev/DevLoop.swift` — the generation moves here.
  `private(set) var generation = 0` ("incremented per launch; a server
  exit tagged with an older value is one the runner itself replaced").
  `Effect.restartServer` becomes `restartServer(generation: Int)`;
  `Event.serverExited(status:)` becomes `serverExited(generation: Int,
  status: Int32)`. In `.buildFinished(succeeded: true)`: `generation += 1`
  before returning `[.print(…), .restartServer(generation: generation)]`.
  In `.serverExited(let exited, let status)`: `guard serverRunning,
  exited == generation else { return [] }`. Doc on the event: "carries
  the generation the runner launched with; mismatches are ignored".
  Nothing else in the reducer changes.
- `Sources/cumulus/Dev/DevRunner.swift` — the seam and the two fixes:
  - `Message` and `Inbox` lose `private` (internal, still nested; tests
    construct an `Inbox` and push to it). `Inbox.shutdownPending` is
    deleted (nothing uses it after the restructure below).
  - Stored `let builder: any AppBuilding`; explicit
    `init(app: URL, builder: (any AppBuilding)? = nil)` defaulting to
    `Builder(app: app)`. `pollInterval`/`gracePeriod` stay `var` with
    their defaults. `Dev.swift`'s `DevRunner(app: app).run()` is
    unchanged.
  - `run()` shrinks to: create the `Inbox`, `installSignalHandlers
    { inbox.push(.shutdown) }`, `defer` cancel, `try loop(inbox)`.
  - New `func loop(_ inbox: Inbox) throws` — the current body of `run()`
    from `let builder …` onward, with these changes:
    - the runner's own `generation` variable is deleted; `.restartServer
      (let launched)` uses the effect's value for the `serverExited` tag;
    - a local `func dispatch(_ messages: [Message]) -> [DevLoop.Effect]`
      replaces lines 117–131: `.shutdown` → `loop.handle
      (.shutdownRequested)`; `.serverExited(g, s)` →
      `loop.handle(.serverExited(generation: g, status: s))` (no `where`
      filter — `DevLoop` owns it now); `.tailwindExited(s)` → `say(…)`
      and `[]`. The per-poll section becomes `pending +=
      dispatch(inbox.drain())` followed by the snapshot tick as today;
    - `.startBuild`: after `builder.build()` returns, `pending +=
      dispatch(inbox.drain())` **before** re-snapshotting and feeding
      `.buildFinished`. A shutdown that arrived during the build thus
      finishes the loop first and `DevLoop` drops `buildFinished`
      (already pinned by `shutdownStopsChildrenAndEnds`); this also
      removes the ≤ 500 ms wait before Ctrl-C-during-build was acted on,
      and a server that crashed during a build is now reported before
      the build result rather than one poll after (resolves the review
      nit about the stale "still serving" line as a side effect — note
      it in the PR body, do not otherwise chase it);
    - `changedDuringBuild` uses the new static (next bullet);
    - `.restartServer(let launched)`: `server?.stop(…)`, then
      `let binary: URL; do { binary = try builder.binaryPath() } catch {
      pending += dispatch(inbox.drain()); if loop.isFinished { continue };
      throw error }`. Comment: "Ctrl-C reaches `swift build
      --show-bin-path` through the process group too; a failure while
      shutdown is pending is not news." This is **Should Fix 1**. The
      review's literal suggestion (`if inbox.shutdownPending { continue }`
      after `binaryPath()`) cannot work as written because `binaryPath()`
      throws before any check can run; the `catch` is the seam. The
      residual race — the child dies from SIGINT before the parent's
      signal source has pushed `.shutdown` — is the same one
      `.startBuild` has always had (child exit + reap + handler dispatch
      is milliseconds, signal delivery is microseconds); accept it.
  - `static func changesDuringBuild(before: FileSnapshot, after:
    FileSnapshot) -> [String]` — `FileSnapshot.changes(from:to:)
    .filter { $0 != "Package.resolved" }`, with the existing comment
    (lines 82–85) moved onto it: `swift build` rewrites `Package.resolved`
    on first resolve, so a change to it *during a build* is the build's
    own; a change to it between polls is still a user edit and still
    rebuilds. Internal, pure, tested directly.
  - `installSignalHandlers` becomes internal
    `static func installSignalHandlers(onSignal: @escaping @Sendable () -> Void) -> [any DispatchSourceSignal]`
    (the `Inbox` coupling goes; `run()` passes `{ inbox.push(.shutdown) }`).
    After `resume()` on each source, wait for its registration:
    `let registered = DispatchSemaphore(value: 0);
    source.setRegistrationHandler { registered.signal() }` (set before
    `resume()`), then `_ = registered.wait(timeout: .now() + .seconds(1))`
    — bounded so a libdispatch that never calls it cannot hang startup;
    on timeout proceed (today's behaviour). **Should Fix 2's enforced
    half.** Replace the doc comment with the invariant, stated exactly:

    > SIGINT (Ctrl-C) and SIGTERM (a script) request shutdown. `SIG_IGN`
    > is set first so a signal arriving before the source is registered
    > does not kill the process (on macOS the kqueue source never changes
    > the disposition, so the ignore is what keeps us alive). On Linux
    > swift-corelibs-foundation does not reset dispositions in children,
    > so a child spawned while `SIGTERM` is ignored ignores it too and
    > every `stop()` would escalate to SIGKILL. What saves us is that
    > libdispatch on Linux installs its own `sigaction` handler when the
    > source is *registered* (asynchronously, ~1 ms after `resume()`),
    > and handlers reset to default on exec. Hence the two rules this
    > function enforces and `DevRunnerTests` pins: (1) it returns only
    > after every source is registered, so nothing spawned afterwards
    > inherits `SIG_IGN`; (2) it must be the first thing `run()` does —
    > no child before it. Also: never block signals with
    > `pthread_sigmask` (children inherit the mask), and never install
    > these twice in one process (libdispatch registers its handler once
    > per signal; a second `SIG_IGN` sticks).
- `Tests/CumulusCLITests/DevLoopTests.swift` — mechanical signature
  updates plus one new case (Test Strategy).
- `Tests/CumulusCLITests/DevRunnerTests.swift` (new) — Test Strategy.
- `Tests/CumulusCLITests/ChildProcessTests.swift` — drop `private` from
  `static func shell(_:)` so `DevRunnerTests` reuses it (no other change).
- `docs/plans/issue-13.md` — this amendment.

Not touched: `Sources/cumulus/Dev.swift`, `ChildProcess.swift`,
`FileSnapshot.swift`, `Tailwind.swift`, `CLI.swift`, `Package.swift`,
`docs/issues/m0/README.md` (no new issue; #13 stays ticked), the
conventions skill, `AppTemplate/**`, every golden.

### Order of Operations (delta)

1. **`DevLoop` generation.** Make the enum changes, update the eight
   existing `DevLoopTests` references (`.restartServer` →
   `.restartServer(generation: N)` with N = 1 for the first success, 2/3
   for later ones; `.serverExited(status:)` → `.serverExited(generation:
   1, status:)`; `failedBuildKeepsThePreviousServer`'s
   `!effects.contains(.restartServer)` is already implied by the exact
   `effects == [.print(…)]` assertion above it — delete the line rather
   than writing a pattern-match `contains`), add
   `replacedServerExitIsIgnored`. `swift test --filter
   DevLoopTests` green.
2. **`AppBuilding` + the runner seam.** Protocol in `Builder.swift`;
   `DevRunner` init/`builder`/`loop(_:)`/`dispatch`/`changesDuringBuild`;
   `run()` reduced to install + `loop`. Behaviour-preserving except for
   the two intended changes (immediate shutdown handling after a build,
   the `.restartServer` catch). Build clean under strict concurrency —
   `Inbox` is `Sendable`, the `dispatch` local function captures `loop`
   non-escapingly; if the compiler objects to a nested func mutating the
   captured `var loop`, inline the three call sites instead of adding a
   type.
3. **`DevRunnerTests` loop cases** (Test Strategy, cases 1–5). All pure
   or scripted; no signals; `pollInterval: .milliseconds(20)`.
4. **`installSignalHandlers`**: `onSignal:` closure, registration wait,
   the doc comment above, and the single signal test (case 6). Run
   `swift test --filter CumulusCLITests` three times on macOS for
   stability.
5. `swift format` on the touched files; `bin/check`; then the Linux run
   and PR body update (Test Strategy, last paragraph).

### Test Strategy (delta)

**`DevLoopTests` (existing suite; updated, not regressed):** the
signature changes make the existing cases pin the generation count as
well — `changesDuringABuildQueueOneMoreBuild` asserts
`finished.contains(.restartServer(generation: 2))`,
`durationIsPrintedEveryCycle` sees generations 1, 2, 3. New case
`@Test("an exit of a replaced server is ignored")
replacedServerExitIsIgnored`: from `serving()` (generation 1) a change,
a quiet tick, `buildFinished(true)` → `[.print("rebuilt in …"),
.restartServer(generation: 2)]`; then `.serverExited(generation: 1,
status: 15)` → `[]` and `phase == .serving`; then `.serverExited
(generation: 2, status: 1)` → the "server exited (status 1)…" print.
This is the generation filter, now in the pure seam.

**`@Suite("cumulus dev runner", .timeLimit(.minutes(1)))` —
`DevRunnerTests` (new).** A `ScriptedBuilder: AppBuilding` in the test
file holding two closures (`build`, `binaryPath`) and `Mutex<Int>` call
counters; a temp app dir with `Package.swift` and `app/` per case; the
`Inbox` created by the test and passed to `runner.loop(inbox)`.

1. `Package.resolved changed by the build is absorbed` — pure: two
   literal snapshots where only `Package.resolved` differs →
   `changesDuringBuild == []`; where `Package.resolved` and
   `app/a.swift` differ → `["app/a.swift"]`; and the same two snapshots
   through `FileSnapshot.changes` still list `Package.resolved`
   (proving the filter is post-build only).
2. `shutdown during the build ends the loop without launching` —
   `build` pushes `.shutdown` into the inbox and returns
   `(succeeded: true, duration: .seconds(1))`; `loop` returns without
   throwing; `binaryPath` call count is 0. (Was hand-tested only.)
3. `shutdown during --show-bin-path is quiet` — `build` succeeds;
   `binaryPath` pushes `.shutdown` then throws
   `DevError.binaryNotFound("/x/App")`; `loop` returns normally.
   **Pins Should Fix 1.**
4. `a missing binary without shutdown is still an error` — as 3 but no
   push; `#expect(throws: DevError.binaryNotFound("/x/App"))`. The
   negative control that the swallow is conditional.
5. `a source saved during the build queues exactly one more build` —
   first `build` writes `app/a.swift` into the temp app and returns
   `(succeeded: false, …)` (deliberately failed so nothing launches);
   the second `build` pushes `.shutdown`; `loop` returns with build count
   2. Companion `only Package.resolved written during the build does not
   rebuild`: first build writes only `Package.resolved`, the test pushes
   `.shutdown` from `DispatchQueue.global().asyncAfter(300 ms)`; build
   count is 1 (at a 20 ms poll a spurious rebuild would have started by
   ~40 ms). These two are the `changedDuringBuild` wiring end to end.
6. `children spawned after the signal handlers are installed still
   honour SIGTERM` — **the one and only test in the process that calls
   `installSignalHandlers`**; comment says so and why (Linux registers
   once). Install with an `onSignal` that signals a semaphore; without
   any sleep spawn `ChildProcessTests.shell(#"trap "exit 3" TERM; while
   true; do sleep 0.1; done"#)`, pause 0.3 s for the trap, `stop` →
   `onExit` saw `[3]`; spawn `shell("kill -TERM $$; echo survived; exit
   9")`, wait for exit → `terminationReason == .uncaughtSignal`; then
   `kill(getpid(), SIGTERM)` → the semaphore fires within 1 s (the
   registration wait is what makes this immediate self-signal safe —
   without it the memory's "lost signal" race applies). `defer`: cancel
   both sources and `signal(SIGINT, SIG_DFL); signal(SIGTERM, SIG_DFL)`
   so the test process is left as found. On Linux this test fails
   with status 9 / `.exit` if `SIG_IGN` ever leaks into children; on
   macOS it passes regardless (Darwin resets dispositions) — which is
   exactly why the Linux run below is mandatory. **Pins Should Fix 2.**
   Do not add a "second install" case; it would break itself and every
   later signal test on Linux.

**Existing tests and goldens:** `ChildProcessTests`, `FileSnapshotTests`,
`TailwindTests`, `DevCommandTests`, `NewCommandTests` unchanged (the
`shell` visibility change is not behavioural). No goldens, no Mongo, no
nested `swift build` in the new cases (case 6 spawns `/bin/sh` only).

**Linux, with CI disabled:** mount the checkout into `swift:6.2-noble`
(arm64, container-native filesystem) and run `swift test --filter
CumulusCLITests` — case 6 is the Linux-sensitive one; cases 2–5 must
pass identically. Then one scripted e2e (the reviewer's recipe in the
issue-reviewer memory): `cumulus dev` on a generated app, `kill -INT`
the parent during `swift build` → exit 0, no orphans; a Ctrl-C landing
inside the sub-second `--show-bin-path` window is not scriptable
reliably — case 3 is its proof. Record both runs in the PR body next to
the existing verification block, and re-run `bin/check` (it is the
merge gate).

### Non-Goals (delta)

- **No launcher injection** (no protocol over `ChildProcess`, no
  `serverCommand` parameter). The loop tests stop short of a launch by
  design (cases 2–5); a real launch is `ChildProcessTests`' job and the
  manual e2e's. If a future change needs it, it is one more protocol —
  not now.
- **No output capture seam.** The loop tests print `building App…` etc.
  to the test log via `say`; that is fine. Do not thread an output sink
  through `DevRunner`.
- **No `.buildFinished(changes:)`** — `DevLoop`'s event stays as is; the
  runner still feeds a `.tick` for changes seen during the build.
- **No restoring `SIG_DFL` in production `run()`** — the process exits
  right after; and a restore would not make a second install work on
  Linux anyway.
- **No Linux-only `sigaction` polling** in `installSignalHandlers`; the
  registration handler is the platform-neutral sync point.
- **Not the review Nits** listed at the top of this amendment.
- **No auto-relaunch, no `--port`** etc. — the original Non-Goals stand.

### Risks (delta)

- **Case 6 on Linux depends on the test host not having its own signal
  source on SIGINT/SIGTERM.** If the Linux `swift test` runner had
  already registered one, our install would be the "second" and case 6
  would fail on Linux only with status 9. Neither Swift Testing nor
  corelibs XCTest is known to do this, but it is unprobed; if the Linux
  run shows exactly that failure (and `stopTerminatesACooperativeChild`
  still passes), the fallback is to drop the self-signal assertion and
  keep the two child assertions — and if those fail too, report it and
  keep only the comment (Should Fix 2's documentation half) rather than
  shipping a red test.
- **Swift Testing parallelism.** Case 6 mutates process-global
  dispositions while other suites spawn children in parallel. On macOS
  that is invisible; on Linux the only exposure is the sub-millisecond
  `SIG_IGN` → registered window, identical to production's. Acceptable;
  do not add `.serialized` (it would not help across suites).
- **Timing in case 5's companion** (300 ms shutdown vs a 20 ms poll) is
  generous but wall-clock based; if it ever flakes, raise the delay
  rather than shrinking the poll.
- **Strict concurrency on the seam:** `any AppBuilding` need not be
  `Sendable` (`DevRunner` is used from one thread); `ScriptedBuilder`'s
  closures capture the `Sendable` `Inbox` and `Mutex` counters only.

### Complexity Assessment (delta)

**medium** — three contained changes to shipped code (~60 lines of
source, ~150 of tests), but the signal test's design is constrained by a
once-per-process libdispatch rule that only shows on Linux where nothing
automated runs, so the Docker run is part of the definition of done.
