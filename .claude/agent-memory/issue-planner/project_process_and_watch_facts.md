---
name: cumulus-process-and-watch-facts
description: Verified cross-platform facts for anything in the CLI that watches files, spawns/stops child processes, handles Ctrl-C, or locates SwiftPM build products — DispatchSource vnode absent on Linux, signal-source activation race, pthread_sigmask hang, show-bin-path layouts, --package-path chdir, Tailwind v4 CLI flags; plus bin/-script facts for driving cumulus dev (no curl in swift:6.2-noble, & jobs ignore SIGINT so use TERM, portable mktemp, count-based anchor waits, disable-CI is per-workflow, pkill -f is ERE ⇒ fixed-string ps|awk sweep on a pwd -P path, SwiftPM canonicalises package paths, write-tree archive for pre-commit container runs)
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

**Driving `cumulus dev` from a `bin/` script (probed 2026-09-24, #27 planning):**
- `swift:6.2-noble` has **no `curl`, `nc`, or `lsof`**; it has `pkill`,
  `ps`, `timeout`, `git`, `tar`, bash 5.2. Any script that HTTP-probes
  needs `apt-get update -qq && apt-get install -y -qq curl` in the
  container recipe, and a `command -v curl` pre-flight. macOS has all of
  them (bash 3.2, no `timeout`).
- `curl -s -o /dev/null http://127.0.0.1:<port>/` exits **7** on a closed
  port (verified on macOS; GNU documents the same) — the portable
  "port is free" probe. `cumulus dev` has no port flag; Vapor's default
  is 127.0.0.1:8080, so a script checks 8080 is free and fails fast.
- A job started with `&` in a **non-interactive** shell has SIGINT
  (and SIGQUIT) set to SIG_IGN by POSIX; drive a supervised CLI with
  `kill -TERM $!` (`DevRunner` handles SIGTERM as "a script"), never
  `kill -INT`. `cumulus dev` acts on the signal only after a running
  synchronous `swift build` returns — bound the wait, then escalate to
  KILL plus a `pkill -f <unique temp leaf>` orphan sweep.
- `mktemp -d "${TMPDIR:-/tmp}/name.XXXXXX"` is the form that works on
  both BSD and GNU `mktemp` (`-t` semantics differ; GNU rejects a
  template with no X's).
- The anchors `built in ` / `rebuilt in ` overlap (`rebuilt in` contains
  `built in`); wait on `grep -c` **counts** taken per step, not presence,
  and poll `curl` for the expected markup rather than requesting once —
  the anchor prints *before* `.restartServer`, so the old server can
  still answer briefly.
- `gh workflow disable CI` disables the workflow *named* CI only; a new
  workflow file (e.g. a `workflow_dispatch` job) would be live and
  billable, not inert — with CI dark, the house answer is a
  `swift:6.2-noble` container recipe in the doc, not new YAML.

**Orphan sweeps and paths in `bin/` scripts (probed 2026-09-24, #27
amendment, macOS 27 + `swift:6.2-noble`):**
- `pkill -f` / `pgrep -f` patterns are **EREs on both platforms**; an
  unbalanced `(` exits 2 (a `|| true` then skips the sweep silently),
  `*`/`|` broaden. Never `pkill -f` a user-supplied string or a
  `basename` — a review calls it Blocking. Safe shape: fixed-string match
  via `ps -eo pid=,args= | NEEDLE=… awk 'index($0, ENVIRON["NEEDLE"])
  {print $1}'` then `kill -TERM`; needle via env so awk's argv can't
  match itself. `ps -eo pid=,args=` does not truncate when piped on
  either platform (`-ww` unnecessary); mawk is in the image.
- **SwiftPM canonicalises the package path**: `swift build
  --show-bin-path --package-path <symlinked /var/folders path>` prints
  the realpath. So `App serve` and swift-build workers carry
  `/private/var/…` in argv while `mktemp -d` returns `/var/folders/…/T//…`
  (the `//` is `TMPDIR`'s trailing slash). Any argv match on a temp path
  must canonicalise first (`cd … && pwd -P`, which also strips trailing
  slashes) and pass the canonical path to every child.
- A `cd "$(dirname "$0")/.."` at the top of a script makes relative
  env-var paths resolve against the repo root; capture `INVOKED_FROM=$PWD`
  before it and absolutise user paths against that.
- `trap 'exit 130' INT TERM` is deferred while a foreground `swift build`
  runs; Ctrl-C is still prompt (tty signals the whole group), only a
  `kill -TERM <script pid>` waits — narrow the doc rather than
  background the builds (TERM to swift-build does not reliably take its
  workers, and repo-path workers cannot be swept).
- `git archive --format=tar "$(git write-tree)"` (after explicit `git
  add`) is the pre-commit stand-in for the doc's `git archive HEAD`
  container recipe — same entry list; staging is not committing.
