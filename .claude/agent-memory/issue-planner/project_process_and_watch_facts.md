---
name: cumulus-process-and-watch-facts
description: Verified cross-platform facts for anything in the CLI that watches files, spawns/stops child processes, handles Ctrl-C, or locates SwiftPM build products — DispatchSource vnode absent on Linux, signal-source activation race, pthread_sigmask hang, show-bin-path layouts, --package-path chdir, Tailwind v4 CLI flags
metadata:
  type: project
---

Verified 2026-09-18, signal-disposition rows 2026-09-21, waitUntilExit rows 2026-09-23 (Swift 6.4 / Xcode 26 on macOS; `swift:6.2-noble`
arm64 in Docker for Linux; scratch program, not the repo). Re-verify on a
new toolchain before citing as current.

**File watching:**
- `DispatchSource.makeFileSystemObjectSource` **does not exist on Linux**
  — compile error under `swift:6.2-noble`, not a runtime no-op. The M0
  ledger's "DispatchSource/inotify" note for `cumulus dev` was a guess.
- On macOS a directory vnode source fires for direct children only;
  writes inside a subdirectory are not seen by the parent's source.
  Recursive watching needs one fd per directory.
- Polling is the portable answer: file mtimes have sub-second resolution
  on both platforms (writes 10 ms apart differ by ~12–17 ms); compare
  size too. The #13 plan chose a 500 ms poll + one-quiet-tick debounce.

**Signals and child processes (Foundation `Process`, both platforms):**
- `signal(SIG, SIG_IGN)` + `DispatchSource.makeSignalSource` fires on
  both — same pattern Vapor's `ServeCommand` uses for SIGINT/SIGTERM.
  The source must be *activated* before the signal arrives: `resume()`
  immediately followed by `kill(getpid(), …)` lost the signal on Linux
  (default action killed the process). Tests must pause after `resume()`.
- **Never block signals with `pthread_sigmask` in a parent** — children
  inherit the mask and a later `waitUntilExit` hung on Linux.
- **Dispositions and children (probed 2026-09-21, both platforms):**
  swift-corelibs-foundation does not reset dispositions in children, so
  `SIG_IGN` set in the parent is inherited on Linux (`trap 'exit 3' TERM`
  child exits 9); Darwin Foundation resets them. On Linux libdispatch
  replaces `SIG_IGN` with its own `sigaction` handler only when the
  source is *registered* — **asynchronously, ~1 ms after `resume()`**;
  `setRegistrationHandler` fires exactly then on both platforms and is
  the platform-neutral "safe to spawn / safe to self-signal" sync point.
  On macOS (kqueue) the disposition stays `SIG_IGN` forever and is
  *required* (without it the process dies of its own SIGINT).
- **libdispatch on Linux registers its handler once per signal per
  process.** A second `signal(sig, SIG_IGN)` + new source on the same
  signal leaves `SIG_IGN` permanently (signals lost, children inherit
  the ignore); restoring `SIG_DFL` in between does not help. `cancel()`
  leaves the handler (Linux) / `SIG_IGN` (macOS). ⇒ **at most one
  handler install per test process**; tests of the runner must be driven
  through an inbox seam, not by repeated installs or self-signals.
- `Process.terminate()` sends SIGTERM; `terminationHandler` runs;
  `kill(pid, SIGKILL)` + `waitUntilExit` completes. Assert on
  `terminationReason == .uncaughtSignal`, not the status number (it was
  not consistent across variants).
- **`Process.waitUntilExit()` as the first wait after `run()` hangs on
  Linux, and draining a pipe first does not help** (re-probed 2026-09-23,
  `swift:6.2-noble` arm64, container fs, 3 runs each under `timeout`):
  `bare-wait` hung 3/3; `run()` → `readDataToEndOfFile()` →
  `waitUntilExit()` hung 2/3 quick and 1/1 with a `sleep 1` child;
  `terminationHandler` + `DispatchSemaphore` then `waitUntilExit()`
  returned 3/3 with or without a drained pipe. The hang is
  timing-dependent: the same drain-then-wait shape passed the last green
  Linux CI run inside `swift test`, so do not plan a deterministic
  in-test "before" repro — the standalone probe is the evidence. The CLI
  waits through `runToCompletion` (a `Process` extension is a Non-Goal;
  `CumulusTemplatesTests` cannot import `cumulus-cli`, so a test helper
  there duplicates the handler-first wait in place).
- Printing to a pipe from a probe binary is fully buffered — a hang
  looks like "no output". `setvbuf(stdout, nil, _IONBF, 0)` first.
- Vapor 4.122.1 `serve` shuts down on SIGINT *or* SIGTERM and binds with
  `reuseAddress: true`, so a restarted child rebinds 8080 at once.

**SwiftPM invocation facts:**
- `swift build --show-bin-path` is `.build/out/Products/Debug` on macOS
  (swiftbuild) and `.build/<triple>/debug` on Linux. Never assume
  `.build/debug`.
- `swift run --package-path X …` **changes the working directory to X**
  before running the executable; a CLI meant to operate on "the current
  app" needs an explicit (absolute) directory argument when invoked this
  way. `cumulus` is not on `PATH` in M0, so this is the demo invocation.

**Tailwind:**
- v4 standalone CLI: `tailwindcss -i in.css -o out.css --watch[=always]`
  (`always` keeps watching after stdin closes — needed for a supervised
  child). No `tailwind.config.js` in v4; the config is the entry CSS.
- The `tailwindcss` on the dev machine's `PATH` is an rbenv shim that
  exits non-zero without output; the working binary is vendored inside
  the `tailwindcss-ruby` gem (`…/gems/tailwindcss-ruby-*/exe/*/tailwindcss`).
  Neither `swift:6.2-noble` nor a fresh macOS has it — the "binary
  absent" path is the common path.

**Why:** #13 planning spent most of its time establishing these; the
first three would have sent an implementer down a platform fork that
cannot compile on Linux, and CI is disabled so nothing would catch it.

**How to apply:** Cite when planning any `area:cli` command that
watches, spawns, or supervises (`cumulus dev` follow-ups, `cumulus test`,
the M3 in-process worker host, #27's demo script, #26's bench script).
Related: [[cumulus-swiftpm-consumer-facts]], [[cumulus-fixture-and-test-facts]].
