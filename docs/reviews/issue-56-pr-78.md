# Review: PR #78 — Centralise the safe subprocess wait (issue #56)

Branch `issue-56-centralise-safe-subprocess-wait` against `master`, reviewed
at `257e166` (one commit on `d1551b7`).

## Verdict

**Approve.** All three acceptance criteria are met and were verified by
running the code, not by reading the diff. The helper is a verbatim move
with a fuller doc comment, every remaining `waitUntilExit()` in the repo
now sits after a termination-handler wait, and the regression suite passes
three times in a row on Linux from a clean archive of `HEAD` extracted onto
the container's own filesystem. There are no Blocking findings.

Probes run (all from this worktree; tree left clean apart from this file):

- **Linux regression run, independent of the implementer's.** `git archive
  HEAD` → `tar -x` into `/work` inside `swift:6.2-noble` arm64 (Swift
  6.2.4, container overlay fs — no bind-mounted sources, no clone of a
  worktree). `swift build --build-tests` 281 s, then three passes of
  `swift test --skip-build --filter
  "SubprocessTests|ChildProcessTests|SourceLocationTests|NewCommandTests"`:
  33 tests / 4 suites passed, 3/3. The 13 `swiftc`-backed Source location
  cases ran (not skipped), so the in-place fix in `CumulusTemplatesTests`
  is exercised on Linux, not merely compiled.
- **The doc comment's load-bearing claim.** `Subprocess.swift` asserts that
  draining the pipe first does *not* avoid the hang — that claim is what
  justifies rewriting the two test helpers. Standalone probe in the same
  image (`/bin/sh -c 'echo hi; exit 3'`, stdout piped, under `timeout 8`):
  `run()` → `readDataToEndOfFile()` → `waitUntilExit()` hung 3/3 quick
  and 1/1 with a `sleep 1` child (rc 124); `terminationHandler` +
  `DispatchSemaphore` then `waitUntilExit()` returned 4/4 with `status=3`
  and the drained output intact. The claim is accurate — in this run it
  was deterministic, stronger than the plan's "timing-dependent".
- `swift format lint --strict` on the six changed Swift files: clean.
- Grep for `waitUntilExit`, `Process()`, `terminationHandler` across
  `Sources/`, `Tests/`, `Plugins/`, `bin/`, and the `AppTemplate`: every
  site is listed under criterion 2 below; no others exist.
- Grep for `runToCompletion` across `*.md`/`*.swift`: no stale pointer to
  `Dev/ChildProcess.swift` remains in the repo's docs or skills (the one
  hit outside the code is in the reviewer's own agent memory, updated
  alongside this review).
- The gated `CUMULUS_GENERATOR_BUILD=1` run on Linux was **not** repeated
  here; the implementer's pass is accepted for it. The helper path it
  exercises (`NewCommandTests.run` → `runToCompletion`) is the same one the
  probe and the un-gated suite proved above.

## Acceptance Criteria

- [x] **One shared helper, usable from every CLI subsystem, documented
  with the Linux fault it exists to avoid** —
  `Sources/cumulus/Subprocess.swift:23` (`runToCompletion(_:whileRunning:)`,
  `internal` at the top level of the `cumulus-cli` module, so `Dev/`,
  `New`/`AppGenerator`, and any future `cumulus db`/`test`/worker code
  reach it without an import). Doc comment names the fault (first wait
  after `run()` never returns on `swift-corelibs-foundation`), where and
  when it was reproduced (`swift:6.2-noble`, #13 probe, re-probed
  2026-09-23), that a pipe drain does not help (verified above), that
  `whileRunning` is where a pipe must be drained, and the rule every
  subprocess follows. `Builder.swift:24,41` compile unchanged against the
  moved name — the move is name- and signature-preserving as planned. The
  `cumulus-conventions` skill carries the rule
  (`.claude/skills/cumulus-conventions/SKILL.md:247-249`).
- [x] **No `waitUntilExit()` call site remains that waits before the
  termination handler has fired** — the three remaining sites:
  `Sources/cumulus/Subprocess.swift:29` (after `exited.wait()`, handler
  signals it), `Sources/cumulus/Dev/ChildProcess.swift:101` (after
  `exitSignal.wait()` at lines 96/98, which the handler signals last at
  line 72), and `Tests/CumulusTemplatesTests/SourceLocationTests.swift:395`
  (after `exited.wait()` at line 394). `Tests/CumulusCLITests/NewCommandTests.swift:290`
  no longer calls it at all — it goes through the helper with the drain in
  `whileRunning`. Nothing in `Plugins/`, `bin/`, or the generated
  `AppTemplate` spawns a `Process`.
- [x] **Regression tests pass on Linux (`swift:6.2-noble`, container-native
  filesystem) as well as macOS** — Linux: 3/3 passes of the four suites
  above from a `git archive` extracted onto the container fs (this
  review). macOS: `bin/check` passed per the orchestrator (53 tests / 8
  suites). `Tests/CumulusCLITests/SubprocessTests.swift` keeps the two
  moved cases verbatim and adds `runToCompletionWaitsForAChildThatOutlivesTheDrain`
  (`sleep 0.3; echo late; exit 3`, drained in `whileRunning`, expects
  status 3 and `"late\n"`) — the shape both test helpers actually have.
  The suite's `.timeLimit(.minutes(1))` is what turns a Linux hang into a
  red test rather than a stuck runner.

## Tests as code

The tests spawn real `/bin/sh` children and assert on exit status and
drained bytes; nothing is mocked. A wrong helper fails them in a
detectable way: drop the semaphore wait and the suite hangs into its time
limit on Linux (probe above); return the wrong status and the `exit 5` /
`exit 3` assertions catch it; drain after the wait instead of during and
the slow-child case's `"late\n"` assertion still passes but a full pipe
would deadlock a chatty child — that last gap is inherent to a unit test
without a >64 KiB writer and is covered by the doc comment, not by a test.
`ChildProcessTests` lost only the two relocated cases and their private
factory; the five `stop`/`onExit` cases are untouched.

## Blocking

None.

## Non-blocking

None. The implementer's two Linux-recipe deviations (copying changed
files over a clone of `d1551b7`; read-only bind mount of the repo root)
do not affect the result and are superseded by this review's archive-based
run. No follow-ups are named in the PR body, so there is nothing unfiled
to chase. `docs/issues/m0/README.md:127` is ticked in the same commit.

## Nits

- `Sources/cumulus/Dev/ChildProcess.swift:15-16` — the type doc still
  says "the lock is never held while waiting for the child to exit", but
  `stop` ends with `state.withLock { $0.process.waitUntilExit() }`
  (line 101). It is safe (the handler has already fired and released its
  own `withLock` before `exitSignal.signal()`, so the call returns at
  once — the Linux probe confirms a post-handler `waitUntilExit()`
  returns), and it is pre-existing, but the PR rewrote the comment on
  that exact line without reconciling the two. Either hoist the
  `waitUntilExit()` out of the lock or soften the class doc to "never
  held while *blocking* on the child". Not worth a round trip on its own.
- `Sources/cumulus/Subprocess.swift:8-9` — the reproduction note names
  the image (`swift:6.2-noble`) and date; naming the toolchain version
  observed (6.2.4 in this review) would make the plan's "re-probe on a
  new toolchain" advice actionable without a container start.
