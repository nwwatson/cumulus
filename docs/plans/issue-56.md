# Issue #56: Centralise the safe subprocess wait — Process.waitUntilExit() hangs on Linux

## Understanding

`swift-corelibs-foundation`'s `Process.waitUntilExit()` does not return
on Linux when nothing has waited on the child before it — the child is
reaped but the run loop `waitUntilExit` spins keeps polling. Waiting on
the `terminationHandler` first (a `DispatchSemaphore` the handler
signals) works on both platforms. `cumulus dev` (#13) carries the
workaround as `runToCompletion(_:whileRunning:)` in
`Sources/cumulus/Dev/ChildProcess.swift`; `ChildProcess.stop` waits the
same way by construction. The issue asks for three things: the helper
lives somewhere every CLI subsystem can reach and is documented with the
fault; every `waitUntilExit()` in the repo waits *after* the handler has
fired; the regression tests stay and pass on Linux as well as macOS.

**Audit of every `Process` / `waitUntilExit()` site as of `d1551b7`
(the codebase has not moved on since #13 here):**

| Site | Wait shape today | Verdict |
| --- | --- | --- |
| `Sources/cumulus/Dev/ChildProcess.swift:99` (`ChildProcess.stop`) | `waitUntilExit()` after `exitSignal.wait()` — the handler has fired | safe; stays, comment updated |
| `Sources/cumulus/Dev/ChildProcess.swift:118` (`runToCompletion`) | `waitUntilExit()` after `exited.wait()` | safe; this *is* the helper — moves |
| `Sources/cumulus/Dev/Builder.swift:24,41` | calls `runToCompletion` | safe; no change |
| `Tests/CumulusCLITests/NewCommandTests.swift:283–291` (`run`) | `run()` → `readDataToEndOfFile()` → **bare `waitUntilExit()`** | unsafe; route through the helper |
| `Tests/CumulusTemplatesTests/SourceLocationTests.swift:373–384` (`swiftc`) | `run()` → `readDataToEndOfFile()` → **bare `waitUntilExit()`** | unsafe; fix in place (see ADR Coverage / Files) |
| `Tests/CumulusCLITests/ChildProcessTests.swift:78–99` | regression tests for `runToCompletion` | move with the helper |

No `Process` use exists in `Plugins/`, `Sources/cumulus-template-compiler`,
the other framework targets, or the `AppTemplate` (its `bin/` files are
shell scripts). `AppGenerator` / `New.swift` do **not** spawn anything —
the issue's "AppGenerator spawns subprocesses too" refers to
`NewCommandTests`' nested `swift build`/`swift test`, which is the
`run` helper above.

**Two facts the issue does not state, established while planning
(probe: scratch program compiled with `swiftc` inside `swift:6.2-noble`
arm64 on the container's own filesystem, 2026-09-23, child =
`/bin/sh -c 'echo hi; exit 3'`, each variant run three times under
`timeout 8`):**

1. **Draining the pipe first does not avoid the hang.** `drain-wait`
   (`run()`, `readDataToEndOfFile()`, `waitUntilExit()` — the exact
   shape of both test helpers) hung 2 of 3 quick runs and 1 of 1 with a
   `sleep 1` child; `bare-wait` hung 3/3 and 1/1; `handler-sem` and
   `handler-sem-drain` (handler + semaphore, with and without a pipe
   drained while running) returned 3/3 with `status=3`. The issue's
   "both drain a pipe first" is a description, not a mitigation: both
   test helpers are genuine Linux hangs, so acceptance criterion 2 is
   load-bearing for them, not cosmetic.
2. **The hang is timing-dependent inside a test process.** The last
   green Linux CI run (master, 2026-09-18T03:01Z) ran
   `CumulusTemplatesTests` with the `SourceLocationTests.swiftc` helper
   already in this shape (it landed 2026-09-16), and one of the three
   quick `drain-wait` probe runs also returned. The implementer should
   not expect a deterministic "before" hang from `swift test` on Linux;
   the standalone probe is the reproduction, and the helper is adopted
   because of it, not because a test was seen to hang.

Interpretation planned against: **`runToCompletion` keeps its name and
signature and moves to a top-level file in the `cumulus-cli` module.**
The module is one target, so `internal` visibility already makes it
"usable from every CLI subsystem"; what the issue actually wants is for
it to stop living under `Dev/` where the next subsystem's author will
not look. `CumulusTemplatesTests` cannot import `cumulus-cli` (it
depends on `CumulusTemplates` only, and the compiler target stays
dependency-free) — that helper is fixed in place with the same
handler-first wait and a comment pointing at the canonical one. The
issue's acceptance criteria are satisfiable as written.

## Milestone

**M0 — the inner loop (`cumulus new` + `cumulus dev`, PRD §5).** Tracked
on `docs/issues/m0/README.md` under "Follow-ups filed during M0":
`- [ ] #56 — Centralise the safe subprocess wait: waitUntilExit() hangs
on Linux (from #13)`. The Prose need is the one that pulled #13: a Prose
developer on Linux runs `cumulus dev` and gets a server, not a parent
stuck in `poll` after `Build of product 'App' complete!`. With CI
disabled (CLAUDE.md), the same fault in `NewCommandTests` is a
hang-on-Linux for anyone running the generator gate there, and the M3
worker host / `cumulus db` / `cumulus test` will spawn processes next.

## ADR Coverage

**No new API surface.** `runToCompletion` is `internal` to the
`cumulus-cli` executable; no app developer ever sees it, it adds no
dependency (Foundation + Dispatch, both already used), and it changes no
command's behaviour or output. No ADR, no `/design-api`. I agree with
the issue on this; the only thing that would change the answer is
promoting the helper into a framework library target (a Non-Goal below).

## Files to Touch

- `Sources/cumulus/Subprocess.swift` — **new.** `runToCompletion(_:whileRunning:)` moved here verbatim (same name, same signature, same body). Doc comment expanded to: the fault (first wait after `run()` never returns on Linux, swift-corelibs-foundation), where it was reproduced (`swift:6.2-noble`, #13 four-variant probe, re-probed 2026-09-23), that draining a pipe first does **not** help, that `whileRunning` is where a pipe must be drained (buffer deadlock), and the rule: every subprocess in this executable waits through this function or `ChildProcess.stop`; never call `waitUntilExit()` before the termination handler has fired.
- `Sources/cumulus/Dev/ChildProcess.swift` — delete `runToCompletion` and its comment (lines 103–121); the `waitUntilExit()` in `stop` stays with its comment rephrased to say it is safe because `exitSignal.wait()` (the handler) preceded it, and to point at `Subprocess.swift` for the rule. Nothing else changes.
- `Sources/cumulus/Dev/Builder.swift` — **no change.** Already calls the helper; same module.
- `Tests/CumulusCLITests/SubprocessTests.swift` — **new** `@Suite("subprocess", .timeLimit(.minutes(1)))` holding the two `runToCompletion` tests moved from `ChildProcessTests` plus one new slow-child case (Test Strategy).
- `Tests/CumulusCLITests/ChildProcessTests.swift` — remove `runToCompletionReturnsTheStatus`, `runToCompletionDrainsOutput`, and the private `process(_:)` factory they alone use; the `ChildProcess` cases and `shell(_:)` stay.
- `Tests/CumulusCLITests/NewCommandTests.swift` — `run(_:)` helper (lines 281–292) becomes `let status = try runToCompletion(process) { data = pipe.fileHandleForReading.readDataToEndOfFile() }`; the bare `try process.run()` / `waitUntilExit()` pair goes. The file already `@testable import cumulus_cli`.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — `swiftc(_:in:)` helper (lines 368–386): install `terminationHandler = { _ in exited.signal() }` before `run()`, drain `errorPipe` as now, `exited.wait()`, then `waitUntilExit()`, then clear the handler. Comment states why it is duplicated rather than imported (this target cannot depend on `cumulus-cli`; `CumulusTemplates` stays dependency-free) and names `Sources/cumulus/Subprocess.swift` as the canonical copy. `import Dispatch` is not needed — Foundation re-exports it on both platforms, as `ChildProcess.swift` already relies on.
- `.claude/skills/cumulus-conventions/SKILL.md` — one bullet at the end of the `cumulus dev` item under "App layout" (or a new bullet under "Hard boundaries"): "Subprocesses in the CLI wait through `runToCompletion` (`Sources/cumulus/Subprocess.swift`) or `ChildProcess.stop`; a bare `Process.waitUntilExit()` hangs on Linux."
- `docs/issues/m0/README.md` — tick `#56`.

## Order of Operations

1. Create `Sources/cumulus/Subprocess.swift` with the function and the
   expanded doc comment; delete it from `ChildProcess.swift`; update the
   `stop` comment. `swift build --product cumulus` — `Builder` compiles
   unchanged, proving the move is name-preserving.
2. Create `Tests/CumulusCLITests/SubprocessTests.swift` (moved cases +
   the slow-child case); prune `ChildProcessTests.swift`.
   `swift test --filter CumulusCLITests` passes on macOS.
3. Route `NewCommandTests.run` through the helper. The non-gated
   `NewCommandTests` cases do not spawn, so the quick check is
   `swift build --build-tests`; the real proof is step 6's gated run.
4. Fix `SourceLocationTests.swiftc` in place.
   `swift test --filter SourceLocationTests` passes on macOS (13 swiftc
   cases; they skip only when `swiftc` is off `PATH`).
5. `bin/check` on macOS (format lint is part of it — run
   `swift format --in-place --recursive Sources Tests Plugins` first
   rather than hand-aligning).
6. `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` on
   macOS — CLAUDE.md requires it whenever the generator changes, and
   this changes the generator's *test* helper; ~3 minutes.
7. **Linux verification, container-native filesystem** (CLAUDE.md: probe
   Linux-only faults in `swift:6.2-noble`; the image is already pulled
   on the dev Mac, arm64 — do not use `--platform linux/amd64`). Commit
   first (a WIP commit is fine; `git clone` copies committed state only),
   then, from the worktree:

   ```
   docker run --rm -v "$PWD":/src:ro swift:6.2-noble bash -c '
     git config --global --add safe.directory /src &&
     git clone -q /src /work && cd /work &&
     swift build --build-tests 2>&1 | tail -3 &&
     for i in 1 2 3; do
       timeout 600 swift test --skip-build --filter "SubprocessTests|ChildProcessTests|SourceLocationTests" || echo "RUN $i FAILED rc=$?"
     done &&
     CUMULUS_GENERATOR_BUILD=1 timeout 1500 swift test --skip-build --filter CumulusCLITests'
   ```

   The bind mount is read-only and serves only as the clone source —
   `.build/` never crosses the boundary in either direction, so nothing
   built on macOS leaks in and nothing Linux-built lands in the
   worktree. Three passes of the unit filter because the fault is
   timing-dependent (Understanding, fact 2); a single pass proves less
   than the issue's "regression tests pass on Linux" implies. `timeout`
   exists in the container (GNU coreutils) even though it does not on
   macOS. Budget ~5 minutes for the framework's cold Linux build plus
   the generated app's nested build (#13 measured 5.8 s warm, minutes
   cold). Optional and cheap once the container is up: run the
   2026-09-23 probe shape (`bare-wait` vs `handler-sem`) as a
   before/after sanity check — but the *tests* are the deliverable.
8. Conventions-skill bullet; tick #56 in `docs/issues/m0/README.md`.
9. Stage explicit paths (never `git add -A`; `.claude/agent-memory/**`
   is versioned on purpose). Commit body names M0. PR body states the
   `bin/check` result, the macOS generator-gate result, and the Linux
   run verbatim (3× filter pass, generator pass).

## Test Strategy

**`Tests/CumulusCLITests/SubprocessTests.swift` — `@Suite("subprocess",
.timeLimit(.minutes(1)))`.** The time limit is what turns "hangs on
Linux" into a red test instead of a stuck runner; keep it.

- `runToCompletion returns the status without hanging` — moved
  unchanged (`exit 5` → 5, `exit 0` → 0).
- `runToCompletion drains the child's output while it runs` — moved
  unchanged (`echo hello` through a pipe, drained in `whileRunning`).
- **New:** `runToCompletion waits for a child that outlives the drain`
  — `/bin/sh -c 'sleep 0.3; echo late; exit 3'` with stdout piped and
  drained in `whileRunning`; expect status 3 and `"late\n"`. This is
  the shape the probe showed hanging under `drain-wait` even when a
  quick child sometimes slipped through: the child is still running
  when the drain starts and the pipe closes only at exit. Both moved
  tests use children that exit at once; the new one covers the timing
  the two test helpers actually have (a `swiftc`/`swift build` that
  runs for seconds).

**`ChildProcessTests`** — the five `stop`/`onExit` cases are untouched;
losing the two moved cases from this suite is a relocation, not a
regression (same test names, same assertions, new file). Test counts in
`bin/check` output change by +1 overall.

**`NewCommandTests`** — no new cases. The gated `generated app builds
and serves the page` case is the consumer of the rerouted `run` helper;
the `CUMULUS_GENERATOR_BUILD=1` run on both platforms in steps 6–7 is
its proof.

**`SourceLocationTests`** — no new cases; the 13 existing swiftc cases
(all `.enabled(if: swiftcRuns, …)`) exercise the fixed helper on every
`bin/check`, and the Linux step runs them three times. They already
skip cleanly without `swiftc`, which is unchanged.

**No goldens change** — nothing here touches the template compiler's
output. **No Mongo.** **Generators** — no generated code changes; the
generate-then-build test runs because its harness changed, not because
its subject did.

## Non-Goals

- **Do not put the helper in a framework library target** (`CumulusCore`
  or a new `CumulusSupport`/`CumulusTestSupport`). Nothing outside the
  CLI executable spawns a process; a shared target would be a
  speculative abstraction and, for a test-support target, a
  `Package.swift` change to share ~10 lines with one test file. When M3's
  worker host needs it, it will live in the CLI (ADR 0003 names
  `cumulus dev` as the worker host) and reach the helper as-is.
- **Do not make `CumulusTemplatesTests` depend on `cumulus-cli`** to
  import the helper. It would link ArgumentParser and the whole CLI
  into the compiler's tests for one wait. The in-place fix is the
  smaller change.
- **Do not refactor `ChildProcess` to call `runToCompletion`**, add a
  launcher protocol, an `async` wrapper, a `Subprocess` struct, a
  `Result`-returning variant, or a timeout parameter. The issue is a
  move plus two call-site fixes. A `Swift Subprocess` package
  (`swift-subprocess`) exists upstream — adopting it is a dependency and
  an ADR, and out of scope.
- **Do not touch `Builder.swift`.** It is already correct.
- **Do not rename `runToCompletion`.** Keeping the name is what lets
  `Builder` and the moved tests compile unchanged and keeps the diff
  reviewable.
- **Do not add a `Process` extension** (`process.runToCompletion()`).
  A free function is what exists; churn for style is not the ask.
- **Do not add a lint/grep guard in `bin/check`** for bare
  `waitUntilExit()` calls. Two of the three remaining call sites are
  legitimate (after the handler); a grep cannot tell them apart and
  would need an allowlist. The conventions-skill bullet is the guard.
- **Do not re-enable CI** or add a workflow step; CLAUDE.md's local-gate
  policy stands and the Linux run is the implementer's, recorded in the
  PR body.

## Risks

- **"Before" state may not reproduce in `swift test` on Linux**
  (Understanding, fact 2). A reviewer asking "show me the hang" should
  be pointed at the standalone probe, not at a test run; do not spend a
  cycle chasing a deterministic in-test repro.
- **Upstream may fix this** in a later swift-corelibs-foundation; the
  helper stays correct either way (the handler-first wait is valid on
  all platforms). The doc comment should carry the toolchain and date
  it was last observed so a future reader can re-probe rather than
  trust it forever.
- **Termination-handler thread.** `terminationHandler` runs on an
  arbitrary thread; the helper touches only the semaphore there, and
  clears the handler after the wait to break the retain cycle. The
  moved code already does both — keep it verbatim, including the
  `terminationHandler = nil` line, or `SourceLocationTests`' fix could
  leak a `Process` per case.
- **Strict concurrency at the new call sites.** `NewCommandTests.run`
  and `SourceLocationTests.swiftc` mutate a local `var data` from the
  non-escaping `whileRunning` closure — fine under Swift 6, exactly as
  `Builder.binaryPath` does. Do not make `whileRunning` `@escaping` or
  `@Sendable` to "fix" a warning that does not occur.
- **`FileHandle.nullDevice` on stdout plus a piped stderr**
  (`SourceLocationTests`) — unchanged from today and unrelated to the
  wait; if the Linux run shows anything odd there, it is pre-existing.
- **Cold Linux build time** inside the container (framework +
  `--build-tests`, then the generated app under the generator gate);
  the `timeout` values above are generous on purpose — a hit means a
  hang, not a slow build, unless the machine is under load.

## Complexity Assessment

**low — agreeing with `complexity:low`.** It is a verbatim move of one
20-line function, two ~5-line call-site rewrites, one relocated test
suite plus one new case, a comment, and a ledger tick; `Builder` and
`ChildProcess.stop` are untouched. What is not low is the *verification*
— the fault is Linux-only, timing-dependent, and invisible to the
macOS gate — which is why the container recipe above is spelled out and
run three times, and why the planning probe (drain-first does not help)
is recorded here rather than left for the implementer to rediscover.
