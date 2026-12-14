# Issue #365: Test: CompileFailTests and PublicTypeNameTests block the cooperative pool while swiftc runs, stalling async tests in CumulusDataTests

## Understanding

`CompileFailTests.swiftc` (`Tests/CumulusDataTests/CompileFailTests.swift`,
line 433) runs `swiftc` and blocks the calling thread three times:
`readDataToEndOfFile()`, `exited.wait()` and `process.waitUntilExit()`. Its
callers are synchronous `@Test` bodies: 24 in `CompileFailTests` and 7 in
`PublicTypeNameTests` (through `typecheckProbe`). Swift Testing runs them in
parallel on the cooperative pool (10 threads on the development machine), so
every async test in the target waits for a free thread.

The issue asks for the `swiftc` runs to stop blocking pool threads, and for a
refused `Database.connect` inside the full `CumulusDataTests` run to finish
"well under 1 s".

**Planning found a second cause that the issue does not name, and the
acceptance criterion cannot be met without fixing it.** I measured on a
scratch copy of the repo (macOS, Swift 6.4.2, 10 cores, other sessions
keeping the load average between 6 and 10):

| Variant | `refusedHostFailsFast` reported duration | Whole `--filter CumulusDataTests` run |
|---|---|---|
| master (before) | 3.9 s, 6.9 s, 6.8 s (4.6 s at load 16-24) | 8.1-8.7 s |
| A: non-blocking `swiftc` wait only | 2.6 s, 4.0 s, 2.6 s | 7.8-8.9 s |
| A + B: also compile the scanner regex once per scan | 1.1-1.4 s | 3.1-3.3 s |
| A + B + C: also `.serialized` on both suites (**this plan**) | 0.21-0.22 s | 7.3-7.5 s |
| A + B + a 4-wide gate on `swiftc` instead of C | 0.52-0.58 s | 3.2-3.6 s |
| A + B + 4-wide gate + `.serialized` on `PublicTypeNameTests` only | 0.27-0.33 s | 4.5-4.6 s |
| Both suites skipped (the floor) | 0.15-0.19 s | 1.4-1.6 s |

The second cause is `PublicTypeNameTests.declaredTypeName(in:)` (line 42). It
calls `DriverBoundaryTests.regex(declarationPattern)`, which compiles a
`Regex`, once **per source line**. `publicTopLevelTypeNames` calls it for
every line of four to seven source directories, and eleven tests call
`publicTopLevelTypeNames`. Each call is about 5 s of synchronous CPU work on a
pool thread. The proof is the test "the scanner finds the known public
surface and no nested types": it runs no `swiftc`, and it takes 5.2 s on
master. With the regex compiled once per scan the whole suite drops from
6.3 s to 0.43 s.

The third row shows that A and B together still leave the connect above 1 s.
About 35 compilers then run at the same moment and starve the CPU, and the
scanning tests still occupy pool threads together. Hence C.

The plan is therefore three changes, all in test code:

- **A.** `swiftc` becomes `async` and waits through a continuation that
  `terminationHandler` resumes. Standard error goes to a temporary file, not
  a pipe, so nothing has to be drained and nothing can deadlock.
- **B.** `publicTopLevelTypeNames` compiles the declaration regex once per
  call.
- **C.** Both suites get `.serialized`.

**Interpretation, flagged:** B is outside the issue's title, which is about
process waits. I include it because criterion 2 is unreachable without it
(row 2 of the table).

**Scope, flagged:** the same blocking wait exists in
`Tests/CumulusTemplatesTests/SourceLocationTests.swift` (line 697, about 33
tests) and in `Tests/CumulusCLITests` (`runToCompletion` callers,
`DevRunnerTests`, `ChildProcessTests`). They are not in this plan. On macOS
`swift test` runs each test target as its own test run (the whole-run log
shows one "Test run with N tests" line per target), so they do not share a
pool with `CumulusDataTests`, and the whole-run baseline for the refused
connect (4.9 s) matched the filtered run. On Linux SwiftPM builds one test
bundle, so there they do share the pool. I did not measure that. See
Non-Goals for the follow-up issue.

## Milestone

M3 (jobs, mail, subscribers; `docs/PRD.md` §5). This is a `kind:chore` on the
M3 ledger (`docs/issues/m3/README.md` line 151), found planning #358. The
need is the local gate itself: CI is disabled, `bin/check` gates every M3
merge, and the stall made a timing assertion in this target fail on the gates
of #341, #343, #356 and #357. No Prose feature pulls it directly; it serves
the M3 work by keeping the gate fast and its timings honest.

## ADR Coverage

No new API surface. Every change is inside `Tests/CumulusDataTests`. No
dependency is added.

## Files to Touch

- `Tests/CumulusDataTests/CompileFailTests.swift` — `swiftc` becomes
  `async throws` with a non-blocking wait; `swiftcRuns` becomes an async
  property backed by a `Task`; the three `expect…` helpers become `async`;
  all 24 tests become `async throws` and change their skip trait; the suite
  gets `.serialized`; doc comments updated.
- `Tests/CumulusDataTests/PublicTypeNameTests.swift` — `typecheckProbe`
  becomes `async throws`; its 7 tests become `async throws` and change their
  skip trait; `publicTopLevelTypeNames` compiles the regex once per call
  through a new `declaredTypeName(in:matching:)` overload; the suite gets
  `.serialized`.
- `Tests/CumulusDataTests/DatabaseTests.swift` — comment only, lines 34-37:
  it says the compile-fail tests block the pool, which stops being true. No
  assertion changes.
- `docs/issues/m3/README.md` — tick the #365 box (line 151); add a box for
  the follow-up issue filed in step 7.

## Order of Operations

1. **Record the "before" numbers on `master`** (see Test Strategy,
   "Measurement"). Do this first; after the change there is nothing left to
   measure against.

2. **A: rewrite `CompileFailTests.swiftc`.** New signature:
   `static func swiftc(_ arguments: [String]) async throws -> (status: Int32, stderr: String)`.
   This shape was built under the target's `-warnings-as-errors` Swift 6
   settings on 6.4.2, and compiled and run on `swift:6.2-noble` (5 runs, plus
   40 concurrent children, a child writing 820 KB to stderr, and a killed
   child):

   ```swift
   let errorFile = FileManager.default.temporaryDirectory
       .appending(path: "cumulus-swiftc-stderr-\(UUID().uuidString).txt")
   guard FileManager.default.createFile(atPath: errorFile.path, contents: nil) else {
       throw CocoaError(.fileWriteUnknown)
   }
   defer { try? FileManager.default.removeItem(at: errorFile) }
   let errorHandle = try FileHandle(forWritingTo: errorFile)
   defer { try? errorHandle.close() }
   let status: Int32 = try await withCheckedThrowingContinuation { continuation in
       let process = Process()
       process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
       process.arguments = ["swiftc"] + arguments
       process.currentDirectoryURL = FileManager.default.temporaryDirectory
       process.standardError = errorHandle
       process.standardOutput = FileHandle.nullDevice
       process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
       do { try process.run() } catch {
           process.terminationHandler = nil
           continuation.resume(throwing: error)
       }
   }
   return (status, String(decoding: try Data(contentsOf: errorFile), as: UTF8.self))
   ```

   Points the implementer must keep:
   - The `Process` is created inside the continuation closure and never
     leaves it. `Process` is not `Sendable`; this is what keeps the code
     clean without `@unchecked Sendable`. Do not add one.
   - The continuation is resumed exactly once: by the handler if `run()`
     succeeded, by the `catch` if it threw (the handler never fires for a
     process that did not launch).
   - No `waitUntilExit()`, no `DispatchSemaphore`, no `readDataToEndOfFile()`
     remain. `terminationStatus` is read inside the handler; that works on
     both platforms (probed).
   - Replace the "Drain while the child runs" comment with one that says why
     stderr goes to a file (no drain, so no blocking read and no full-pipe
     deadlock) and why the wait is a continuation (#365).

3. **A: make the callers async.**
   - `swiftcRuns` cannot stay a synchronous `static let`. Replace it with:
     ```swift
     private static let swiftcProbe = Task { (try? await CompileFailTests.swiftc(["-version"]))?.status == 0 }
     static var swiftcRuns: Bool { get async { await swiftcProbe.value } }
     ```
     The `Task` runs `swiftc -version` once per process; every trait awaits
     the same value. Probed on both toolchains.
   - Every `.enabled(if: swiftcRuns, "swiftc is not available")` (24 sites)
     and `.enabled(if: CompileFailTests.swiftcRuns, "swiftc is not available")`
     (7 sites in `PublicTypeNameTests`) becomes
     `.enabled("swiftc is not available") { await CompileFailTests.swiftcRuns }`.
     The `if:` overload takes a synchronous autoclosure; the closure overload
     is the one `DatabaseTests` already uses.
   - `expectCompileFailure`, `expectCompiles`, `expectCompilesWithoutWarnings`
     and `PublicTypeNameTests.typecheckProbe` become `async throws`; add
     `await` at their `swiftc` calls.
   - The 24 + 7 test functions become `async throws`; add `await` at each
     helper call. The six `PublicTypeNameTests` tests that only scan source
     stay synchronous.
   - Verify: `swift build --build-tests` is clean (warnings are errors).

4. **B: compile the scanner regex once per scan** in
   `PublicTypeNameTests.swift`:
   - Add `static func declaredTypeName(in line: String, matching regex: Regex<AnyRegexOutput>) -> String?`
     holding the current body.
   - Keep `declaredTypeName(in:)` (the test `scannerMatchesDeclarationShapes`
     calls it); it forwards with a freshly compiled regex.
   - `publicTopLevelTypeNames` compiles
     `DriverBoundaryTests.regex(declarationPattern)` once, before its loops,
     and passes it down.
   - The regex stays a local value. `Regex` is not `Sendable`, so do not make
     it a `static let`.
   - Verify: `swift test --skip-build --filter PublicTypeNameTests` reports
     the suite in under 1 s (0.43 s measured; 6.3 s before).

5. **C: add `.serialized`** to `@Suite("Compile-fail fixtures")` and
   `@Suite("Public type names")`. Add one sentence to each suite's doc
   comment giving the reason: at most one compiler per suite runs at a time,
   so the compilers do not starve the other tests' CPU, and the scanner tests
   do not hold several pool threads together (#365).

   The trade-off, to state in the PR: `.serialized` makes the two suites
   themselves take about 7.4 s (the target's run is then 7.3-7.5 s, still
   below the 8.1-8.7 s on master), and gives the best timing for everything
   else (refused connect 0.21 s, median test 0.16-0.20 s against 3.8-6.9 s).
   A 4-wide async gate brought the run to 3.2 s but left the connect at
   0.52-0.58 s and adds an actor to maintain. The issue asks for honest
   timings first, and four seconds do not matter in a gate that takes
   minutes.

6. **Comment in `DatabaseTests.swift`** (lines 34-37). Keep the first
   sentence about the kernel's refusal and NIO's 10 s timeout. Replace the
   second with a statement that stays true: no clock is read, because
   elapsed time in a parallel test run measures the machine's load and not
   the connect (#358). Do not add a time assertion.

7. **Follow-up and ledger.** File one issue (`kind:chore`, `area:templates`,
   `complexity:low`, M3) for the same blocking wait in
   `SourceLocationTests.swiftc` and the CLI test helpers, noting that it
   shares a pool with `CumulusDataTests` on Linux only and is unmeasured
   there. In `docs/issues/m3/README.md` tick the #365 box and add a box for
   the new issue, in the same PR.

8. **Record the "after" numbers**, run `swift format lint --strict --recursive Sources Tests Plugins`
   (the probed versions of both files lint clean), then `bin/check`. State
   all results in the PR body.

## Test Strategy

No new test is added; the change is to how existing tests run. What proves
it:

- **The two suites still pass and still mean the same thing.**
  `swift test --skip-build --filter CompileFailTests` and
  `--filter PublicTypeNameTests`: 24 and 13 tests, all passing. No fixture
  under `Tests/CumulusDataTests/CompileFail/` changes, and no assertion
  changes. Every negative keeps its positive control, so a harness that
  stopped capturing stderr would fail (the negatives assert on stderr text).
- **The harness still fails when it should.** Mutant check by the
  implementer, not committed: change one `naming:` string in one
  `CompileFailTests` test and confirm the test fails with the compiler's
  stderr in the message. This proves the file-backed stderr reaches the
  assertions. Revert it.
- **The skip path** (no `swiftc` on `PATH`) is not run: `swift test` itself
  needs the toolchain. It rests on probed behaviour: `/usr/bin/env` exits
  non-zero for a missing program, the handler delivers that status,
  `swiftcRuns` is false, and the tests skip. Say in the PR that this path
  was not run.
- **`scannerMatchesDeclarationShapes` and `scannerFindsTheKnownSurface`**
  (existing) pin that B did not change what the scanner matches.
- **Linux.** CI is disabled, so run the target in a `swift:6.2-noble`
  container on its native filesystem:
  `swift build --build-tests && swift test --skip-build --filter CumulusDataTests`
  under `timeout`. The Mongo tests skip there; the compile suites run. The
  `Internal Error: dataCorrupted … "Corrupted JSON"` line is harmless
  (ADR 0017).
- **`bin/check` passes.**

**Measurement (criterion 2).** Nothing is committed for it. Swift Testing
prints each test's duration, and `refusedHostFailsFast` is one `await` on the
connect, so its duration is the number:

```
swift build --build-tests
for i in 1 2 3; do
  uptime
  swift test --skip-build --filter CumulusDataTests 2>&1 \
    | grep -E 'refused host fails fast.*passed after|Test run with'
done
```

Run it on `master` (step 1) and on the branch (step 8), three runs each, and
put both sets and the load averages in the PR. Use a private database so
other sessions do not interfere, and drop it after:
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_<suffix>`.
The planning figures to compare against are in the table in Understanding
(before 3.9-6.9 s, after 0.21-0.22 s, at load 6-10).

If a number for the connect call alone is wanted, wrap the `#expect(throws:)`
in `refusedHostFailsFast` in a `ContinuousClock` and `print` the difference,
uncommitted. In planning this read 0.19 s where the test reported 0.21 s.

Existing tests and goldens: none change their expectations. The test
functions gain `async`, which is not a regression.

## Non-Goals

- **No wall-clock bound in `refusedHostFailsFast`.** The issue excludes it,
  and #358 asserts on the reason on purpose.
- **No change to `SourceLocationTests` or `Tests/CumulusCLITests`.** Same
  defect, other targets; the follow-up issue in step 7 owns it. Do not move
  the helper into `CumulusTesting` to share it: that module is a product
  apps link, and a `swiftc` runner is not app-facing.
- **No change to `Sources/cumulus/Subprocess.swift` (`runToCompletion`).** It
  is production code for a synchronous CLI.
- **No concurrency gate (actor or semaphore).** Measured and not chosen; see
  step 5.
- **No caching of scan results** across tests. After B a scan costs about
  0.2 s and the suite is serialized; a cache is not needed to meet the
  criterion.
- **No rewrite of `DriverBoundaryTests`.** It also scans source
  synchronously, but skipping it moved the connect by 0.04 s.
- **No timeout or cancellation handling** in the new `swiftc`. The old
  helper had none.
- **No change to `bin/check`, `Package.swift`, or any file under `Sources/`.**

## Risks

- **Machine load.** All figures were taken at load 6-10. The issue's 19-21 s
  were taken under heavier load. The change removes the stall's causes, but
  any duration grows on a starved machine; report the load beside the
  numbers and do not promise a fixed figure.
- **Linux shares one process across test targets.** There
  `SourceLocationTests` and the CLI tests still block the pool during a
  whole `swift test`. Criterion 2 is worded for the `CumulusDataTests` run,
  which this plan meets; the whole-run figure on Linux is not measured and
  belongs to the follow-up.
- **Mechanical edit across 31 tests.** A test left synchronous fails to
  compile (`'async' call in a function that does not support concurrency`),
  so a miss cannot pass silently.
- **`.serialized` scope.** It serializes tests inside each suite only; the
  two suites still run beside each other and beside the rest of the target.
  That is what was measured.
- **Temporary stderr files.** One file per `swiftc` run in the system
  temporary directory, removed in a `defer`. A crashed test process leaves
  its file behind; the names carry a UUID, so a leftover cannot collide.

## Complexity Assessment

low — two test files change mechanically around one probed 25-line helper,
with no API, fixture or assertion change; the only judgement is the
serialization trade-off, which is measured above.
