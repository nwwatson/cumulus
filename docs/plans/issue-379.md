# Issue #379: Test: SourceLocationTests and the CLI test helpers block the cooperative pool while a child process runs

## Understanding

Follow-up to #365 (PR #380, commit e363a81). Swift Testing runs every test
body, `async` or not, on the cooperative pool. A test that waits for a child
process with a blocking call holds one of the pool's threads (10 on the
development machine) until the child exits, and every other test in the same
process waits behind it. #365 fixed this in `CumulusDataTests`. The same defect
remains in `Tests/CumulusTemplatesTests/SourceLocationTests.swift` and in
`Tests/CumulusCLITests`.

The acceptance criteria in the task text are authoritative (the GitHub body is
not yet updated):

1. No test body waits on a child process in a way that blocks a
   cooperative-pool thread. Covers `SourceLocationTests.swiftc` and the
   CumulusCLITests helpers: the `runToCompletion` callers, `DevRunnerTests`,
   `ChildProcessTests`.
2. The #365 helper is reused or shared where the targets allow it; any third
   copy says why sharing was not possible.
3. `Sources/cumulus/Subprocess.swift` and the `CumulusTesting` target are
   unchanged.
4. The PR records wall-clock times for full `CumulusTemplatesTests` and
   `CumulusCLITests` runs before and after, and the result of running them in
   a `swift:6.2-noble` container (or why not).
5. `bin/check` and `CUMULUS_GENERATOR_BUILD=1 swift test --filter
   CumulusCLITests` pass.
6. The #379 box is ticked in `docs/issues/m3/README.md`.

### Two kinds of call site, two fixes

The blocking sites fall into two groups, and criterion 1's "continuation-based
exit wait, with output sent to a temporary file" can only apply literally to
the first.

**Group 1: the test spawns the child itself.** `SourceLocationTests.swiftc`,
`GeneratorTestSupport.run`, `NewCommandTests.run`. These get the #365 shape:
the exit is awaited through a continuation the `terminationHandler` resumes,
and output goes to a temporary file, so there is no pipe to drain.

**Group 2: the test's subject is production code that blocks by design.**
`runToCompletion` (`SubprocessTests`), `ChildProcess.stop`
(`ChildProcessTests`, `DevRunnerTests`), `DevRunner.loop` and
`DevRunner.installSignalHandlers` (`DevRunnerTests`). The production code must
not change, so the test cannot replace the wait. **Interpretation this plan is
written against (flagged for the user):** these tests run the blocking call on
a dedicated `Thread`, and the test body suspends on a continuation until that
thread finishes. No pool thread blocks. The words `DispatchSemaphore.wait` and
`readDataToEndOfFile` therefore stay in three test files, inside closures that
run off the pool:

- `SubprocessTests`: `readDataToEndOfFile` inside `whileRunning` is the
  contract under test ("drain here").
- `DevRunnerTests.childrenSpawnedAfterInstallHonourSIGTERM`: two
  `DispatchSemaphore.wait(timeout:)` calls. Their timeouts turn a lost signal
  into a failure rather than a hang, so they are kept, not converted to
  continuations.

If the user reads criterion 1's parenthetical as "these three spellings must
not appear in the named test files at all", that is not achievable for
`SubprocessTests` without changing what it tests; say so in the PR body.

### Every blocking site in the named files (grep on master 1ce640a)

`grep -rnE "waitUntilExit|readDataToEndOfFile|DispatchSemaphore|\.wait\(|Thread\.sleep" Tests/CumulusTemplatesTests Tests/CumulusCLITests --include='*.swift'`

| Site | What blocks | Counts? | Fix |
|---|---|---|---|
| `SourceLocationTests.swift:697-716` `swiftc(_:in:)` | `readDataToEndOfFile`, `exited.wait()`, `waitUntilExit()`; called 3 times per test (two stub modules, one typecheck) by 29 `@Test`s (35 cases) | Yes | Group 1 |
| `SourceLocationTests.swift:19-22` `static let swiftcRuns` | Runs `swiftc -version` through the same helper the first time a trait reads it | Yes | Becomes a `Task` probe, as in `CompileFailTests` |
| `GeneratorTestSupport.swift:56-74` `run` | `runToCompletion` + `readDataToEndOfFile` on a pipe. Callers: `GenerateAuthCommandTests` (4), `GenerateScaffoldCommandTests` (4), `GeneratedJobAndMailerBuildTests` (4). All inside `CUMULUS_GENERATOR_BUILD=1` tests, each a `swift build` of minutes | Yes | Group 1 |
| `NewCommandTests.swift:1781-1802` `run` | Same shape. Callers: `entrypointPreparesTheDatabaseOnlyForServe` (4), `healthcheckIsHealthyOnlyFor200` (3), `generatedAppBuildsAndServesThePage` (2) and its five private helpers (`missingMongoURLFailsCleanly`, `prepareGeneratedDatabase`, `seedGeneratedDatabase`, `sendGridBootInGeneratedApp`, `routesInGeneratedApp`) | Yes | Group 1 |
| `SubprocessTests.swift` (3 tests) | Calls `runToCompletion` directly; two drain a pipe in `whileRunning` | Yes (sync test bodies run on the pool) | Group 2 |
| `ChildProcessTests.swift` `stopTerminatesACooperativeChild`, `stopEscalatesToSIGKILL`, `stopIsIdempotent` | `child.stop` (semaphore wait inside production code), `Thread.sleep(0.3)` | Yes | Group 2 |
| `ChildProcessTests.swift` `stopBeforeStartIsANoOp`, `onExitFiresWhenTheChildExitsOnItsOwn` | `stop` on a child that never started or already exited returns before any wait (`guard let pid`); the second test already awaits a continuation | No | Unchanged |
| `DevRunnerTests.swift` six tests that call `.loop(inbox)` (`shutdownDuringTheBuildEndsTheLoop`, `shutdownDuringShowBinPathIsQuiet`, `missingBinaryWithoutShutdownStillThrows`, `sourceSavedDuringTheBuildQueuesOneMoreBuild`, `packageResolvedWrittenDuringTheBuildDoesNotRebuild`, `restartLetsTheOldServerFinishStopping`) | `loop` polls with `Thread.sleep` and, in the last, stops a real child | Yes | Group 2 |
| `DevRunnerTests.swift:124-164` `childrenSpawnedAfterInstallHonourSIGTERM` | `installSignalHandlers` (waits up to 1 s per signal), `Thread.sleep`, `stop`, two semaphore waits | Yes | Group 2 |
| `DevRunnerTests.swift:196` `Thread.sleep` in `waitForStarts` | Runs on the loop's thread (through the scripted builder) and on a `Thread.detachNewThread` | Off the pool once the loop is | No separate change |
| `DevRunnerTests` `packageResolvedChangedByTheBuildIsAbsorbed`, `defaultGraceOutlastsTheWorstCaseStop` | Nothing | No | Unchanged |
| `NewCommandTests.swift:132` `OneShotServer.request()` | `done.wait(timeout: .now() + 10)` on the accept thread, not on a child. It is called after the healthcheck script has exited, so the server has already answered | No | Unchanged; name it in the PR body |
| `RoutesCommandTests`, `DbCommandTests`, `DevCommandTests` `command.run()` | Each throws `DevError.notAnApplication` before any process is spawned | No | Unchanged |
| `DevLoopTests` | Pure state machine | No | Unchanged |

Found while grepping, outside the named files, **not in this plan** (see
Non-Goals): `Tests/CumulusTemplateCompilerTests/TemplateCompilerToolTests.swift:155-161`
(a pipe read after an in-process tool call) and
`Tests/CumulusAssetsTests/TailwindTests.swift` (`Tailwind.build`, production
code with its own private blocking `runToCompletion`).

### Sharing decision (criterion 2)

**Recommended: one new internal support target, `CumulusTestSubprocess`, at
`Tests/CumulusTestSubprocess/`, that `CumulusDataTests`,
`CumulusTemplatesTests` and `CumulusCLITests` depend on.** It holds the one
implementation of the continuation wait. `CompileFailTests.swiftc`,
`SourceLocationTests.swiftc`, `GeneratorTestSupport.run` and
`NewCommandTests.run` become thin wrappers over it, so there is no second or
third copy.

Reasons:

- Three test targets need it now, and none can import another (test targets
  cannot depend on test targets). `CumulusTesting` is excluded by the issue.
- The helper is short but carries history: the Linux `waitUntilExit` hang, a
  continuation that must resume exactly once, and the full-pipe deadlock. The
  repo already has two drifting copies of the older blocking form
  (`Sources/cumulus/Subprocess.swift` and a private one in
  `Sources/CumulusAssets/Tailwind.swift`), plus the one in
  `SourceLocationTests` whose comment apologises for the duplication.
- It is not app-facing: a `.target` with no product cannot be imported by an
  app, and a consumer's build does not compile it. Its declarations are
  `package`, not `public`.
- It lives under `Tests/`, so the source-scanning policy tests that walk
  `Sources/**` (`PublicTypeNameTests`, `DriverBoundaryTests`) do not see it,
  and `swift format lint` (which covers `Tests`) does.
- `CumulusTemplates` stays dependency-free. The rule in CLAUDE.md is about the
  library target, which runs inside the build plugin. Only
  `CumulusTemplatesTests` gains a dependency, and it is Foundation-only.
- No ADR: CLAUDE.md requires one for a new package dependency or app-facing
  API. This is neither.

Probed in a scratch package (Swift 6.4.2 on macOS and `swift:6.2-noble` on its
native filesystem, Swift 6 mode, `treatAllWarnings(as: .error)`): a `.target`
with `path: "Tests/<Name>"`, `package` access, used by two test targets,
builds and runs on both.

**Fallback if the user does not want a new target:** per-target copies.
`CompileFailTests.swiftc` stays as it is, `SourceLocationTests` and
`GeneratorTestSupport` each get a copy, and each copy carries a comment saying
"test targets cannot depend on each other, and `CumulusTesting` is a product
apps link (#379)". `NewCommandTests.run` calls `GeneratorTestSupport`'s. The
rest of this plan is unchanged under the fallback except steps 1 and 2.

### Measured in planning (macOS 6.4.2, 10 cores, load 3-11)

`swift test --skip-build --filter CumulusTemplatesTests` (439 tests, 34 suites),
"Test run … passed after":

| Variant | Run | When the pure suites (`Lexer`, `Parser errors`) finish |
|---|---|---|
| master | 3.0-3.5 s | about 2.7 s (stalled behind the compilers) |
| non-blocking `swiftc`, suite still parallel (**this plan**) | 4.1-4.2 s | 0.10-0.25 s |
| non-blocking + `.serialized` on the suite | 17.4-23.3 s | 0.05-0.07 s |
| non-blocking + stub modules built once per process | 1.2 s | 0.05 s |

So `.serialized`, which #365 chose for `CompileFailTests`, is wrong here: each
test runs three compilers, and serializing 35 cases costs 14 to 20 seconds.
The plan leaves the suite parallel. The run gets about one second slower on
macOS, because about 35 compiler chains now start at once instead of at most
ten; the pool is free from the first instant. State this in the PR. The last
row is a possible follow-up, not part of this plan (Non-Goals).

`swift test --skip-build --filter CumulusCLITests` on master (231 tests, 19
suites, no generator build): 2.5-2.8 s. Most suites report about 0.6 s, the
stall behind the blocking tests. With the Group 2 change applied to four tests
in a scratch copy, `ChildProcessTests`, `DevRunnerTests` and `SubprocessTests`
passed 3 of 3 runs.

## Milestone

M3 (PRD §5). The need is the local gate: CI is disabled, `bin/check` gates
every M3 merge, and the Prose M3 work (jobs, mail) lands through it. #358 and
#365 were both found on that gate. This issue finishes the same repair in the
two remaining test targets, so that durations the gate reports are the code's
and not a blocked pool's. On Linux all test targets share one process, so
these sites also stall `CumulusDataTests`, `CumulusQueueTests` and
`CumulusMailTests` there; that effect is unmeasured.

## ADR Coverage

No new API surface. Nothing app-facing changes: no product, no `public`
declaration, no file under `Sources/`. The new target is internal test support
and adds no package dependency, so CLAUDE.md's "adding a dependency requires an
ADR" does not apply.

## Files to Touch

- `Package.swift` — add `.target(name: "CumulusTestSubprocess", path:
  "Tests/CumulusTestSubprocess", swiftSettings: strictWarnings)` under
  `// MARK: Test support`, with a comment (no product, Foundation-only, why it
  is not in `CumulusTesting`); add `"CumulusTestSubprocess"` to the
  dependencies of `CumulusDataTests`, `CumulusTemplatesTests` and
  `CumulusCLITests`.
- `Tests/CumulusTestSubprocess/TestSubprocess.swift` — new. The one
  continuation-based runner (moved from `CompileFailTests.swiftc`, widened
  with a working directory, an environment and a capture mode).
- `Tests/CumulusDataTests/CompileFailTests.swift` — `swiftc(_:)` keeps its
  signature and becomes a call to the shared runner; its doc comment points
  there. `PublicTypeNameTests` calls it and does not change.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — `swiftc(_:in:)`
  becomes an `async` wrapper over the shared runner; `swiftcRuns` becomes a
  `Task` probe with an `async` getter; the 29 traits, the 29 test functions
  and the four private helpers become `async`. No `.serialized`.
- `Tests/CumulusCLITests/GeneratorTestSupport.swift` — `run` becomes `async`
  over the shared runner (combined stdout and stderr); add `async` overloads
  of `withTemporaryDirectory` and `withApp`; add `onBlockingThread`.
- `Tests/CumulusCLITests/NewCommandTests.swift` — private `run` becomes
  `async` over the shared runner (keeps `unsetting:`); add an `async` overload
  of the private `withTemporaryDirectory`; the two always-on tests and the
  generator-build test with its five helpers become `async`.
- `Tests/CumulusCLITests/GenerateAuthCommandTests.swift`,
  `Tests/CumulusCLITests/GenerateScaffoldCommandTests.swift`,
  `Tests/CumulusCLITests/GeneratedJobAndMailerBuildTests.swift` — `try await`
  at each `GeneratorTestSupport.run` call; the private helpers that contain
  one (`skipOverASafeHTMLModelFailsAtTheControl` and any other the compiler
  names) become `async`.
- `Tests/CumulusCLITests/SubprocessTests.swift` — the three tests run their
  bodies through `onBlockingThread`.
- `Tests/CumulusCLITests/ChildProcessTests.swift` — three tests run the
  blocking part through `onBlockingThread`.
- `Tests/CumulusCLITests/DevRunnerTests.swift` — the six `loop` tests and the
  signal test run the blocking part through `onBlockingThread`.
- `docs/issues/m3/README.md` — tick the #379 box (line 152).

Not touched: everything under `Sources/` (including
`Sources/cumulus/Subprocess.swift` and `Sources/CumulusTesting/`), `bin/check`,
CLAUDE.md, the conventions skill, every golden and fixture.

## Order of Operations

0. **Branch from current `origin/master`** (planned against 1ce640a). Build
   once: `swift build --build-tests`.

1. **Take the "before" timings on master** (Test Strategy, Measurement). Do
   this first; it cannot be recovered after the edits without a second
   checkout.

2. **Add the shared target.** `Package.swift` as listed, and
   `Tests/CumulusTestSubprocess/TestSubprocess.swift` with this shape, which
   was compiled and run on both toolchains in planning:

   ```swift
   import Foundation

   package enum TestSubprocess {
       package enum Capture: Sendable { case standardError, combined }

       package static func run(
           _ arguments: [String], in directory: URL? = nil, environment: [String: String]? = nil,
           capturing capture: Capture = .combined
       ) async throws -> (status: Int32, output: String) {
           let file = FileManager.default.temporaryDirectory
               .appending(path: "cumulus-test-subprocess-\(UUID().uuidString).txt")
           guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
               throw CocoaError(.fileWriteUnknown)
           }
           defer { try? FileManager.default.removeItem(at: file) }
           let handle = try FileHandle(forWritingTo: file)
           defer { try? handle.close() }
           let status: Int32 = try await withCheckedThrowingContinuation { continuation in
               let process = Process()
               process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
               process.arguments = arguments
               if let directory { process.currentDirectoryURL = directory }
               if let environment { process.environment = environment }
               process.standardError = handle
               process.standardOutput = capture == .combined ? handle : FileHandle.nullDevice
               process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
               do {
                   try process.run()
               } catch {
                   process.terminationHandler = nil
                   continuation.resume(throwing: error)
               }
           }
           return (status, String(decoding: try Data(contentsOf: file), as: UTF8.self))
       }
   }
   ```

   Rules that must survive any restyling:
   - `arguments` runs through `/usr/bin/env`; `environment`, when given,
     replaces the child's whole environment (callers merge).
   - `.combined` passes the **same** `FileHandle` as stdout and stderr. The
     child's two descriptors then share one file offset, so the streams
     interleave in order. Two separate handles on one file would overwrite
     each other.
   - No `waitUntilExit`, no pipe, no semaphore.
   - Move the doc comment from `CompileFailTests.swiftc` here (why a
     continuation, why a file), and add: not in `CumulusTesting` because apps
     link that product; a plain target because test targets cannot depend on
     each other (#379).

   Verify: `swift build --build-tests`.

3. **`CompileFailTests.swiftc`** becomes:
   `let run = try await TestSubprocess.run(["swiftc"] + arguments, in:
   FileManager.default.temporaryDirectory, capturing: .standardError)` and
   returns `(run.status, run.output)`. Signature, `swiftcProbe`, `swiftcRuns`
   and `.serialized` stay. Add `import CumulusTestSubprocess`. Verify:
   `swift test --skip-build --filter "CompileFailTests|PublicTypeNameTests"`
   after a build; same test counts as before, all passing.

4. **`SourceLocationTests`.** The transformation below compiled warning-free
   at the first attempt in planning.
   - `swiftcRuns`: copy `CompileFailTests`' shape —
     `private static let swiftcProbe = Task { (try? await
     SourceLocationTests.swiftc(["-version"], in:
     FileManager.default.temporaryDirectory))?.status == 0 }` and
     `static var swiftcRuns: Bool { get async { await swiftcProbe.value } }`.
   - All 29 traits: `.enabled(if: swiftcRuns, "swiftc is not available")` →
     `.enabled("swiftc is not available") { await SourceLocationTests.swiftcRuns }`.
     (`enabled(if:)` takes a synchronous condition only.) The two
     parameterised tests keep their `arguments:`.
   - Every test function: `throws` → `async throws`; `try Self.x(` →
     `try await Self.x(`.
   - `compileToObjects`, `typecheck`, `expectTypeError`, `buildStubModules`:
     `async throws`, with `try await` on their inner calls.
   - `swiftc(_:in:)`: `async throws`, body is
     `TestSubprocess.run(["swiftc"] + arguments, in: directory, capturing:
     .standardError)` mapped to `(status, stderr)`. Keep the `in:` parameter:
     the callers pass relative file names (`generated.swift`) that resolve
     against it. Replace the doc comment (it describes the semaphore wait and
     calls `Subprocess.swift` the canonical copy).
   - Do **not** add `.serialized` (measured: 17 to 23 s). Say why in the
     suite's doc comment, with a pointer to this issue.
   - Do not build the stub modules once (Non-Goals).

   Verify: `swift test --skip-build --filter SourceLocationTests`, then the
   whole target.

5. **`GeneratorTestSupport`.**
   - `run`: `async throws`; computes the merged environment exactly as now
     (`nil` when `environment` is empty) and calls
     `TestSubprocess.run(arguments, in: directory, environment: merged)`.
   - Add overloads beside the existing synchronous ones (keep those; most
     callers are synchronous):
     `static func withTemporaryDirectory(_ body: (URL) async throws -> Void) async throws`
     and `static func withApp(_ body: (URL) async throws -> Void) async throws`.
     Remove the directory after the body, as the synchronous one does (a
     `defer` works in an `async` function).
   - Add `onBlockingThread` (in this file or a new `BlockingThread.swift`
     beside it; compiled in planning against this target):

     ```swift
     /// Runs blocking production code off the cooperative pool (#379).
     func onBlockingThread<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
         try await withCheckedThrowingContinuation { continuation in
             Thread.detachNewThread {
                 continuation.resume(with: Result { try body() })
             }
         }
     }
     ```

     A `Thread`, not `DispatchQueue.global()`: on Linux Swift's default
     executor is built on libdispatch's global queues, so a global-queue
     thread is not provably outside the pool.

6. **Group 1 callers in `CumulusCLITests`.** `NewCommandTests.run` becomes
   `async` (keep its `unsetting:` handling, then call the shared runner).
   Add the `async` overload of its private `withTemporaryDirectory`. Then let
   the compiler list the rest: every caller needs `try await`, every enclosing
   function `async`. Expected set: `entrypointPreparesTheDatabaseOnlyForServe`,
   `healthcheckIsHealthyOnlyFor200`, `generatedAppBuildsAndServesThePage` and
   its five helpers (including the nested `binary()` functions) in
   `NewCommandTests`; the three generator-build tests and their helpers in the
   other three files.

   Overload rule, probed on both toolchains: with the synchronous and `async`
   `withTemporaryDirectory` side by side, the **closure body** picks the
   overload. A body that contains `await` selects the `async` one and the
   call needs `try await`. A body with no `await` selects the synchronous one
   even inside an `async` test, and writing `await` on that call is an error
   under warnings-as-errors ("no 'async' operations occur within 'await'
   expression"). So only the calls whose closures run a subprocess change.

7. **Group 2 tests.** Rule for all of them: **the blocking closure returns
   values; every `#expect` and `#require` stays in the test body, on the test's
   task.** Probed: on Swift 6.2.4 (Linux) an expectation that fails on a
   detached thread is reported against "«unknown»" and the test itself is
   marked passed; on 6.4 it is attributed correctly. Do not rely on the 6.4
   behaviour.
   - `SubprocessTests` (3): build the `Process` and `Pipe` inside the closure
     (`Process` is not `Sendable`), call `runToCompletion` there, return the
     status and the drained `Data`, assert outside. `Self.process` is callable
     from the closure.
   - `ChildProcessTests`: `stopTerminatesACooperativeChild`,
     `stopEscalatesToSIGKILL`, `stopIsIdempotent`. `ChildProcess` is
     `Sendable`, so it can be made outside and captured. Put `start`, the
     `Thread.sleep(0.3)` and `stop` inside. Keep each `ContinuousClock().measure`
     **inside** the closure, around the same `stop` call as today, and return
     the `Duration`, so thread start-up is not timed (`stopIsIdempotent`
     asserts under 100 ms). A `Mutex` of statuses is created inside the
     closure and its contents returned. Shape that compiled and passed:

     ```swift
     let elapsed = try await onBlockingThread {
         try child.start { _ in }
         Thread.sleep(forTimeInterval: 0.3)
         return ContinuousClock().measure { child.stop(gracePeriod: .milliseconds(300)) }
     }
     #expect(!child.isRunning)
     ```
   - `DevRunnerTests`, the six `loop` tests: `DevRunner` is **not**
     `Sendable` (it stores `any AppBuilding`), so construct the runner inside
     the closure: `try await onBlockingThread { try Self.runner(app: app,
     builder: builder).loop(inbox) }`. `ScriptedBuilder` and `DevRunner.Inbox`
     are `Sendable` and are captured. In
     `restartLetsTheOldServerFinishStopping` the `var runner` with its two
     settings moves inside the closure. The throwing case becomes
     `await #expect(throws: DevError.binaryNotFound("/x/App")) { try await
     onBlockingThread { … } }`. The `defer { removeItem(at: app) }` lines stay
     in the test body.
   - `DevRunnerTests.childrenSpawnedAfterInstallHonourSIGTERM`: the whole
     sequence (install, the `defer` that cancels the sources and restores
     `SIG_DFL`, both children, `kill(getpid(), SIGTERM)`, both semaphore
     waits with their timeouts) moves inside one closure, in the same order,
     and returns `(statuses: [Int32], exitedInTime: Bool, reason:
     Process.TerminationReason?, signalledInTime: Bool)`; four `#expect`s
     follow. The sources are not `Sendable` and must not leave the closure.
     Keep every comment, above all "the one and only test in this process
     that calls `installSignalHandlers`". Probed on both platforms (5 of 5 on
     Linux): a signal source installed from a detached thread still receives a
     process-directed SIGTERM, and children still honour theirs.
   - Keep `.timeLimit(.minutes(1))` on the three suites.

   Verify: `swift test --skip-build --filter
   "SubprocessTests|ChildProcessTests|DevRunnerTests"` three times.

8. **Format and gate.** `swift format --in-place --recursive Sources Tests
   Plugins`, then `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` (the
   Group 1 callers run only there).

9. **"After" timings and the Linux run** (Test Strategy).

10. **Tick #379** in `docs/issues/m3/README.md` in the same PR. If the user
    wants the two out-of-scope sites handled (Non-Goals), file the follow-up
    and add its box there.

11. **PR body:** the before and after tables with load averages; the Linux
    result; the site table from Understanding with each site's outcome; the
    Group 2 interpretation; that `SourceLocationTests` is about a second
    slower on macOS and why it is not serialized; the mutant checks; `bin/check`
    and generator-build results.

## Test Strategy

No new test suite: the change is to test plumbing, and the proof is that the
existing tests keep their meaning while the pool stays free.

- **Counts do not move.** `CumulusTemplatesTests`: 439 tests in 34 suites.
  `CumulusCLITests`: 231 tests in 19 suites without the generator build.
  `CompileFailTests` and `PublicTypeNameTests`: unchanged. No assertion, golden
  or fixture changes. Test functions gain `async`; that is not a regression.
- **Captured output still reaches the assertions** (mutant checks, not
  committed; report them in the PR):
  1. In `SourceLocationTests`, change one `naming:` string. The test must fail
     and its message must contain swiftc's stderr.
  2. In `NewCommandTests.entrypointPreparesTheDatabaseOnlyForServe`, change one
     expected status or output. It must fail with the script's output shown.
     This covers the combined capture.
  3. In `ChildProcessTests.stopTerminatesACooperativeChild`, change `[3]` to
     `[4]`. The failure must be attributed to that test by name, which proves
     the expectation runs on the test's task.
- **The pool is free.** In the `CumulusTemplatesTests` run, the pure suites
  (`Lexer`, `Parser errors`) report about 2.7 s on master and should report
  well under 0.5 s after. In the `CumulusCLITests` run, the suites that spawn
  nothing (`cumulus dev loop`, `Generator names`, `file snapshot`) report about
  0.6 s on master. Record both; do not turn either into an assertion (no
  wall-clock bounds in tests, #358).
- **Measurement (criterion 4).** After `swift build --build-tests`, on master
  (step 1) and on the branch (step 9), three runs each after one discarded
  warm-up run (the first run after a build measured 12 s against 5 s):

  ```
  for target in CumulusTemplatesTests CumulusCLITests; do
    for i in 1 2 3; do
      uptime
      /usr/bin/time -p swift test --skip-build --filter $target 2>&1 \
        | grep -E 'Test run with|^real|Suite "(Lexer|Parser errors|cumulus dev loop)" passed'
    done
  done
  ```

  Report "Test run … passed after" and `real` for each, with the load
  average. Use a private database so other sessions do not interfere, and
  drop it after: `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_<suffix>`.
  Planning figures to compare against are in Understanding.
- **Linux.** CI is disabled. In a `swift:6.2-noble` container on its native
  filesystem (copy the tree in; do not bind-mount):

  ```
  git archive --format=tar HEAD | docker run --rm -i swift:6.2-noble bash -c '
    mkdir /w && cd /w && tar xf - &&
    timeout 3600 swift build --build-tests &&
    for t in CumulusTemplatesTests CumulusCLITests; do
      timeout 900 swift test --skip-build --filter $t 2>&1 | grep -E "Test run with|✘|error" ; done'
  ```

  Commit first, or use `git archive "$(git write-tree)"` after `git add`.
  Mongo tests skip there. The `Internal Error: dataCorrupted … "Corrupted
  JSON"` line is harmless (ADR 0017). Record pass or fail and the "Test run"
  durations. A master run in the container for comparison is optional (it is a
  second cold build); if skipped, say so. If the container cannot be run, say
  why in the PR; the planning probes (shared target, runner with combined
  capture and 40 concurrent children, the signal sequence on a detached
  thread) passed there on 6.2.4.
- **Gates.** `bin/check`, and `CUMULUS_GENERATOR_BUILD=1 swift test --filter
  CumulusCLITests` (about three minutes or more; it is the only run that
  executes `GeneratorTestSupport.run`, the generator-build half of
  `NewCommandTests.run`, and their `async` overloads).
- **Skip path** (no `swiftc` on `PATH`): not run, as in #365. `/usr/bin/env`
  exits non-zero for a missing program (probed through the shared runner), so
  `swiftcRuns` is false and the suite skips.

## Non-Goals

- **No change under `Sources/`.** Not `Subprocess.swift`, not
  `ChildProcess`, not `DevRunner`, not `Tailwind.swift`'s private copy, and
  nothing in `CumulusTesting`. Do not make `DevRunner` or `AppBuilding`
  `Sendable` to ease a capture; build the runner inside the closure.
- **No `.serialized` on `SourceLocationTests`** and no concurrency gate.
  Measured in planning; see Understanding.
- **No shared stub modules in `SourceLocationTests`.** Building the stub
  `CumulusView` and `CumulusData` modules once per process took the run from
  4.2 s to 1.2 s in planning, but it changes test isolation and leaves a
  temporary directory behind. Offer it to the user as a follow-up.
- **`TemplateCompilerToolTests` and `TailwindTests` are not touched.** Both
  block a pool thread briefly and neither is named by the issue. Report them
  in the PR and let the user decide on a follow-up issue.
- **No conversion of `OneShotServer`** to a continuation.
- **No merge of `NewCommandTests.run` into `GeneratorTestSupport.run`**, and no
  removal of the synchronous `withTemporaryDirectory`/`withApp`.
- **No timeout or cancellation handling in the runner.** #365's has none; the
  suites' time limits stand.
- **No product for the new target, nothing `public` in it, and no `import
  Testing` in it.**
- **No edit to CLAUDE.md, the conventions skill, or `bin/check`.** The
  production rule ("subprocesses in the CLI wait through `runToCompletion`")
  is unchanged. The `Package.swift` comment documents the target.
- **No wall-clock assertion** added to any test.

## Risks

- **Scope is larger than `complexity:low` suggests.** About 45 test functions
  across eight files change shape, and the Group 2 tests need restructuring so
  values come back to the task. Compile errors find every missed `await`; they
  do not find an `#expect` left inside a blocking closure. Review each closure
  for that by eye (`grep -n "#expect\|#require"` inside `onBlockingThread`
  bodies must be empty), and run mutant 3.
- **`SourceLocationTests` gets slower on macOS** (about 3.2 s to 4.2 s) while
  everything beside it gets faster. On Linux, where the bundle is shared, 35
  compiler chains starting at once may slow `CumulusDataTests`' timings; the
  container run only covers the two filtered targets. If a whole-run Linux
  figure is wanted, it is one more command in the same container
  (`swift test --skip-build`); report it if taken.
- **A file is read at child exit; a pipe was read until every writer closed
  it.** A grandchild that outlives its parent and keeps writing would have
  its late output lost. No current caller depends on that (`swift build`,
  `swift test`, the app binary, and the two shell scripts all finish before
  they exit).
- **The signal test is the most delicate.** It may install handlers once per
  process, and its order matters. Move it whole; do not split it across two
  closures. Run `DevRunnerTests` in the container, not only on macOS.
- **Generator-build tests take minutes and need the network-free local
  checkout.** Their callers change mechanically, but only the
  `CUMULUS_GENERATOR_BUILD=1` run proves it; do not skip it.
- **Linux test product.** A test target that depends on a `.macro` target
  moves Linux's test product to the tool destination (see the comment at the
  foot of `Package.swift`). A plain Foundation-only target does not; the
  scratch probe confirmed a plain target under `Tests/` on 6.2.4, but the
  real package has not been built there with it. The container run is the
  check.
- **Machine load.** Planning figures were taken at load 3 to 11. Report load
  with every number.

## Complexity Assessment

medium — the runner itself is settled and probed, but about 45 tests in eight
files change shape, the tests of blocking production code need a second
mechanism (a dedicated thread) with a rule about where expectations may run,
and the proof needs a generator build and a Linux container run.

## Amendment: review follow-ups (user-approved 2026-12-14)

The independent review of PR #383 found no blockers. The user asked for its two Should Fix items to land before merge. Both are comment-only; no behaviour changes.

1. **`Package.swift`, the `CumulusTestSubprocess` comment.** Add that the target lives under `Tests/`, which the cumulus build context strips via `.dockerignore` for a generated app's image build. That is safe only because no product reaches the target: SwiftPM does not validate targets no product depends on. If anything under `Sources/` ever depends on it, loading fails with `invalid custom path`. Verify with `bin/check-docker`, run once against this manifest.
2. **`SourceLocationTests` suite doc.** Record the fan-out. Freeing the pool removed the accidental cap on parallel compilers: a peak of about 68 `swiftc`/`swift-frontend` processes was sampled on 10 cores. On Linux every test target runs in one process, so the burst runs beside the wall-clock-sensitive queue and data tests. If a Linux flake appears there, the first fix to reach for is "stub modules built once" (see Non-Goals).
3. **Nit, issue-planner memory.** In `project_fixture_and_test_facts.md`, the "blocking sites nobody has an issue for" line now points at #382.

Gates: `swift format lint`, `bin/check`, and one `bin/check-docker`.
