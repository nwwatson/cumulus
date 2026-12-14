# Issue #382: Test: TemplateCompilerToolTests and TailwindTests block on a child process or pipe in test bodies

## Understanding

Follow-up to #379 (PR #383, merge 9cb720a). Swift Testing runs every test
body, sync or async, on the cooperative pool. Two test files still do
something on that pool they should not:

1. `Tests/CumulusTemplateCompilerTests/TemplateCompilerToolTests.swift`,
   private helper `run(_:)` (lines 153-162 on 9cb720a). It calls
   `TemplateCompilerTool.run(arguments:standardError:)` in process with a
   `Pipe`'s write end as standard error, and reads the pipe only after the
   tool returns. Nobody drains the pipe while the tool writes, so output
   larger than the pipe buffer (64 KB on Linux; 16 KB growing to 64 KB on
   macOS) blocks the tool's `write` forever. The fix is to hand the tool a
   `FileHandle` on a temporary file and read the file afterwards. No child
   process is involved here; the tool runs in the test process.
2. `Tests/CumulusAssetsTests/TailwindTests.swift`, tests `buildRunsTheStub`
   and `buildFailureThrows`. They call production `Tailwind.build(in:path:)`,
   which spawns the stub `bin/tailwindcss` and waits for it with a semaphore
   and `waitUntilExit()` (`Sources/CumulusAssets/Tailwind.swift:76-97`). The
   production code must not change, so the tests run the call on a dedicated
   thread and suspend until it returns. This is #379's "group 2" fix.

Acceptance criteria (from the issue):

- Neither site blocks a cooperative-pool thread on a child process or a pipe
  read, and `TemplateCompilerToolTests` cannot deadlock on large tool output.
- No change under `Sources/`.
- `bin/check` passes.

Orchestrator additions: reuse #379's pieces rather than copy them; test the
deadlock fix; tick the #382 box in `docs/issues/m3/README.md`; verify on Linux
in a `swift:6.2-noble` container.

### Facts established while planning (probed on 9cb720a, macOS, Swift 6.4.2)

- **The dedicated-thread helper is not in the shared target.**
  `onBlockingThread` is an internal free function at the bottom of
  `Tests/CumulusCLITests/GeneratorTestSupport.swift` (lines 194-210).
  `Tests/CumulusTestSubprocess/TestSubprocess.swift` holds only
  `TestSubprocess.run`, the continuation-based child runner. Test targets
  cannot depend on each other, so `CumulusAssetsTests` cannot reach the
  helper where it is. Reuse therefore needs one generalization: **move**
  `onBlockingThread` into `CumulusTestSubprocess` as a `package` free
  function with the same name, signature and body. A move, not a second copy.
- **Package wiring.** `CumulusAssetsTests` depends on `["CumulusAssets"]`
  only (`Package.swift:213-215`); it gains `"CumulusTestSubprocess"`.
  `CumulusTemplateCompilerTests` depends on
  `["cumulus-template-compiler", "CumulusTemplates"]`
  (`Package.swift:263-267`) and needs no change (see the next point).
  `CumulusCLITests` already depends on `CumulusTestSubprocess`.
- **Site 1 does not use `CumulusTestSubprocess`. Flagged as a judgment
  call.** `TestSubprocess.run` spawns a child through `/usr/bin/env`; site 1
  has no child. The only overlap is the idiom "create a temp file, open a
  `FileHandle` for writing, read the file back", six lines inline in
  `TestSubprocess.run`. Sharing them would mean rewriting `TestSubprocess.run`
  (merged in #383, probed on Linux with 40 concurrent children) around an
  extracted closure helper and adding a target dependency, for six lines.
  This plan writes those lines in the test's private helper instead. If the
  orchestrator reads "no new copies" as covering this idiom, the alternative
  is a `package static func` on `TestSubprocess` that creates the file and
  yields a handle; say so before implementing rather than doing both.
- **Large stderr is cheap to produce.** `Diagnostic.render()` echoes the
  source line the diagnostic points at as a snippet. A one-line template
  `"<h1>{ post.title" + String(repeating: "x", count: 200_000)` makes the
  tool exit 1 with the single diagnostic
  `<input>:1:5: error: Unterminated '{ … }' interpolation` and 200,124 bytes
  of standard error (measured with the built tool; 0.08 s). The tool writes
  the whole block with one `FileHandle.write`.
- **The deadlock is real.** Running the built tool on that input with an
  unread pipe as standard error hung until killed (4 s timeout probe).
- **Which Tailwind tests spawn.** Only `buildRunsTheStub` and
  `buildFailureThrows`. `buildWithoutEntryIsFalse` returns before locating a
  binary and `buildWithoutBinaryThrows` throws before spawning; both stay
  synchronous and unchanged.
- **`onBlockingThread`'s rule on expectations** (from #379, still true): an
  `#expect` that fails on a detached thread is reported against "«unknown»"
  on Swift 6.2.4 and the test itself passes. Every `#expect`/`#require` stays
  on the test's task; the closure passed to `onBlockingThread` only returns a
  value or throws.

## Milestone

M3 (PRD §5). The need is the local gate: CI is disabled, `bin/check` gates
every M3 merge, and the Prose M3 work (jobs, mail, subscribers) lands through
it. #358, #365 and #379 repaired the same defect class on that gate; #382 is
the last two sites #379's plan found and left out of scope. There is no Prose
feature behind it; the issue itself says "close if it's judged not worth it".
The case for doing it: one site is a latent hang of the gate (a hang, not a
failure, so it would cost a debugging session), and the change is small.

## ADR Coverage

No new API surface. Nothing app-facing changes: no product, no `public`
declaration, no file under `Sources/`. `onBlockingThread` becomes `package`
inside a target no product reaches. No package dependency is added, so
CLAUDE.md's "adding a dependency requires an ADR" does not apply.

## Files to Touch

- `Tests/CumulusTestSubprocess/BlockingThread.swift` (new) — the moved
  `package func onBlockingThread<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T`,
  body unchanged (`withCheckedThrowingContinuation` +
  `Thread.detachNewThread { continuation.resume(with: Result { try body() }) }`).
  Keep the existing doc comment's three points (why a `Thread` and not
  `DispatchQueue.global()`; keep expectations out of `body`; #379) and add
  `Tailwind.build` (#382) to the list of blocking subjects. `import Foundation`
  only.
- `Tests/CumulusCLITests/GeneratorTestSupport.swift` — delete the
  `onBlockingThread` function and its doc comment (lines 194-210). Nothing
  else in the file changes; it already imports `CumulusTestSubprocess`.
- `Tests/CumulusCLITests/ChildProcessTests.swift`,
  `Tests/CumulusCLITests/SubprocessTests.swift`,
  `Tests/CumulusCLITests/DevRunnerTests.swift` — add
  `import CumulusTestSubprocess` (none of the three imports it today; each
  calls `onBlockingThread`). Keep imports in swift-format's sorted order. No
  other change.
- `Package.swift` — `CumulusAssetsTests` dependencies become
  `["CumulusAssets", "CumulusTestSubprocess"]`. Extend the comment above the
  `CumulusTestSubprocess` target (lines 163-174) by one sentence: it also
  holds `onBlockingThread`, for tests whose subject is production code that
  blocks by design (#379, #382).
- `Tests/CumulusAssetsTests/TailwindTests.swift` — `import
  CumulusTestSubprocess`; `buildRunsTheStub` and `buildFailureThrows` become
  `async throws` and call `Tailwind.build` through `onBlockingThread`; add an
  async overload of the private `withTemporaryDirectory`.
- `Tests/CumulusTemplateCompilerTests/TemplateCompilerToolTests.swift` —
  replace the `Pipe` in `run(_:)` with a temporary file; `run` becomes
  `throws`, so its seven call sites gain `try` and
  `rejectsAWrongArgumentCount` gains `throws`; add one test for large
  diagnostic output.
- `docs/issues/m3/README.md` — tick the #382 box (line 153).
- `docs/plans/issue-382.md` — this plan.
- `.claude/agent-memory/issue-planner/` — the planner's memory note updated
  while planning; it goes into the PR as in earlier PRs.

Not touched: anything under `Sources/`; `Tests/CumulusTestSubprocess/TestSubprocess.swift`.

## Order of Operations

0. Branch from `origin/master` (9cb720a or later; rebase first if master
   moved). Confirm the two sites are as described:
   `grep -n "Pipe()\|readDataToEndOfFile" Tests/CumulusTemplateCompilerTests/TemplateCompilerToolTests.swift`
   and `grep -n "Tailwind.build" Tests/CumulusAssetsTests/TailwindTests.swift`.

1. **Move `onBlockingThread`.** Create
   `Tests/CumulusTestSubprocess/BlockingThread.swift` with the function made
   `package`; delete it from `GeneratorTestSupport.swift`; add
   `import CumulusTestSubprocess` to `ChildProcessTests.swift`,
   `SubprocessTests.swift` and `DevRunnerTests.swift`.
   Verify: `grep -rn "func onBlockingThread" Tests` prints exactly one line,
   in `Tests/CumulusTestSubprocess/`; `swift build --build-tests` is clean;
   `swift test --skip-build --filter CumulusCLITests` passes with the same
   test count as before the change (231 without the generator build at the
   time of #379).

2. **Wire `CumulusAssetsTests`.** Edit `Package.swift` as listed. Verify with
   `swift build --build-tests`.

3. **`TailwindTests`.** Add the async overload beside the sync helper:

   ```swift
   private static func withTemporaryDirectory(_ body: (URL) async throws -> Void) async throws
   ```

   Same body as the sync one with `try await body(directory)`. Overload
   selection is by the closure body: a body containing `await` picks the
   async overload, a body without picks the sync one (probed on 6.4.2 and
   6.2 for #379), so the seven tests that stay synchronous keep compiling
   unchanged. If either toolchain reports an ambiguity, name the async one
   `withTemporaryDirectoryAsync` instead; do not convert the sync tests.

   `buildRunsTheStub` (now `async throws`): inside
   `try await Self.withTemporaryDirectory { app in … }`, replace
   `let built = try Tailwind.build(in: app, path: "")` with
   `let built = try await onBlockingThread { try Tailwind.build(in: app, path: "") }`.
   `#expect(built)` and every other expectation stay where they are, on the
   test's task. `URL` is `Sendable`, so capturing `app` is fine.

   `buildFailureThrows` (now `async throws`):

   ```swift
   await #expect(throws: AssetError.tailwindFailed(status: 3)) {
       try await onBlockingThread { try Tailwind.build(in: app, path: "") }
   }
   ```

   `onBlockingThread` rethrows the closure's own error through the
   continuation, so the equality check sees the same `AssetError`.

   Verify: `swift test --skip-build --filter CumulusAssetsTests` passes with
   the same test count as before, and
   `grep -n "Tailwind.build(in: app" Tests/CumulusAssetsTests/TailwindTests.swift`
   shows the two spawning calls inside `onBlockingThread` and the two
   non-spawning ones (`buildWithoutEntryIsFalse`, `buildWithoutBinaryThrows`)
   direct.

4. **`TemplateCompilerToolTests`: write the new test first, against the old
   helper, and watch it hang.** Add:

   ```swift
   /// More standard error than a pipe holds (64 KB): the snippet echoes the
   /// 200 KB source line. With a pipe nobody drains, the tool's write never
   /// returns (#382).
   @Test("diagnostics larger than a pipe buffer are captured whole")
   func capturesDiagnosticsLargerThanAPipeBuffer() throws
   ```

   Body, inside `Self.withTemporaryDirectory`: write
   `"<h1>{ post.title" + String(repeating: "x", count: 200_000)` to
   `input.html`; run with `[input.path, output.path, "posts/show.html"]`;
   expect `status == 1`, `run.stderr.utf8.count > 200_000`, the first line
   has prefix `"\(input.path):1:5: error: "`, and the output file does not
   exist. Run it once with a kill timer, since macOS has no `timeout`:
   `perl -e 'alarm 90; exec @ARGV' swift test --skip-build --filter capturesDiagnosticsLargerThanAPipeBuffer`.
   Expected: killed by the alarm (the hang). Record that in the PR body as
   the red proof. If it does not hang, stop and re-read the helper; the
   premise of the fix is wrong.

5. **Replace the pipe.** New `run`:

   ```swift
   /// Runs the tool with a temporary file as standard error and returns its
   /// status and everything it wrote there. A file, not a pipe: the tool
   /// runs in this process and nothing drains a pipe while it writes (#382).
   private static func run(_ arguments: [String]) throws -> (status: Int32, stderr: String)
   ```

   Steps in the body: a file URL
   `FileManager.default.temporaryDirectory` +
   `"cumulus-template-tool-stderr-\(UUID().uuidString).txt"`;
   `FileManager.default.createFile(atPath:contents: nil)` guarded, throwing
   `CocoaError(.fileWriteUnknown)` on failure (`FileHandle(forWritingTo:)`
   needs the file to exist, on Linux as well); `defer` removes the file;
   `let handle = try FileHandle(forWritingTo: file)`; call the tool;
   `try handle.close()`; return
   `String(decoding: try Data(contentsOf: file), as: UTF8.self)`. This is
   the same sequence `TestSubprocess.run` uses.
   Add `try` at the seven call sites; `rejectsAWrongArgumentCount` becomes
   `throws`. The helper and every test stay synchronous: there is no child
   and no pipe, only the tool's own in-process work and local file I/O.
   Verify: `swift test --skip-build --filter CumulusTemplateCompilerTests`
   passes, one test more than before, and the new test finishes in well
   under a second.

6. **Sweep.**
   - `grep -rnE "Pipe\(\)|readDataToEndOfFile|waitUntilExit|DispatchSemaphore" Tests/CumulusTemplateCompilerTests Tests/CumulusAssetsTests`
     prints nothing.
   - `git diff --stat origin/master -- Sources` prints nothing.
   - `ls "$TMPDIR" | grep -c "cumulus-template-tool-stderr"` prints 0 after a
     run (no leaked capture files).

7. **Docs.** Tick the #382 box in `docs/issues/m3/README.md`.

8. **Gate.** `bin/check` with `CUMULUS_TEST_MONGO_URL` unset; state the
   result in the PR body. The CLI generator itself does not change, so
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` is not
   required by CLAUDE.md's rule; the generator-build tests do not call
   `onBlockingThread`, and step 1's build already compiles their file.

9. **Linux.** In a `swift:6.2-noble` container on its native filesystem (copy
   the tree in; do not bind-mount):

   ```
   git archive --format=tar HEAD | docker run --rm -i swift:6.2-noble bash -c '
     mkdir /w && cd /w && tar xf - &&
     timeout 3600 swift build --build-tests &&
     for t in CumulusTemplateCompilerTests CumulusAssetsTests; do
       timeout 900 swift test --skip-build --filter $t 2>&1 | grep -E "Test run with|✘|error" ; done'
   ```

   `git archive HEAD` needs the work committed on the branch first. The
   harmless `Internal Error: dataCorrupted … "Corrupted JSON"` line from the
   `@Model` macro plugin may appear (ADR 0017). The whole-package
   `swift build --build-tests` also proves the moved helper and the three new
   imports compile on Linux. Expected platform differences, none of which the
   tests depend on: the temp directory is `/tmp`; `/bin/sh` is dash (the
   stub uses only `echo "$@"`, `dirname`, `printf` and `exit`);
   `error.localizedDescription` wording differs, and the unreadable-input
   test asserts only on `error: cannot read`. Record the result in the PR
   body.

## Test Strategy

Swift Testing throughout; no golden changes, no Mongo, no generator output.

- **New: `TemplateCompilerToolTests.capturesDiagnosticsLargerThanAPipeBuffer`**
  (step 4). It proves the deadlock fix: 200 KB of standard error, more than
  three times the largest pipe buffer on either platform, arrives whole and
  the tool returns. Its red state is a hang, not a failed expectation, so
  the red proof is the alarm-killed run in step 4, quoted in the PR body. A
  `.timeLimit` trait is deliberately not added: the granularity is one
  minute and a thread blocked in `write` does not respond to cancellation,
  so the trait would report an issue while the process still hung.
- **Existing `TemplateCompilerToolTests` cases (8 functions, 10 cases; 7 call `run`)** keep
  every assertion; only `try` is added. They prove the file capture returns
  the same bytes the pipe did: empty on success, the `file:line:col: error:`
  first line, the warning prefix, the usage text.
- **Existing `TailwindTests.buildRunsTheStub` and `buildFailureThrows`** keep
  every assertion (return value, recorded argv, written CSS, the thrown
  `AssetError.tailwindFailed(status: 3)`). They changing from sync to async
  is not a regression: the subject, the stub and the expectations are the
  same; only the thread the blocking call runs on differs.
- **Existing `CumulusCLITests` users of `onBlockingThread`**
  (`ChildProcessTests`, `SubprocessTests`, `DevRunnerTests`) are the
  regression test for the move: same count, all passing.
- **No direct test that the pool is free during `Tailwind.build`.** The stub
  runs for milliseconds, so a ticker-task measurement would be noise.
  `onBlockingThread` itself was probed for #379 (40 concurrent children with
  a 10 ms ticker); the evidence here is structural, by the grep in step 6.
- Gate: `bin/check` (Mongo URL unset), plus the container run in step 9.

## Non-Goals

- Changing `Tailwind.build`, its private `runToCompletion`, or
  `TemplateCompilerTool` (out of scope in the issue; `Sources/` is frozen).
- Making `TemplateCompilerToolTests` async or moving the in-process tool run
  onto a dedicated thread. It is short synchronous CPU work with no child and
  no pipe after this change; the issue asks only for the pipe to go.
- Rewriting `TestSubprocess.run` around a shared temp-file helper, or adding
  `CumulusTestSubprocess` to `CumulusTemplateCompilerTests`.
- Renaming `onBlockingThread`, nesting it under `TestSubprocess`, or renaming
  the `CumulusTestSubprocess` target now that it holds a non-subprocess
  helper. The CLI call sites stay byte-identical apart from the import.
- Converting the seven synchronous `TailwindTests` (`locate…`,
  `watchCommand…`, `configuration…`, `buildCommand…`,
  `buildWithoutEntryIsFalse`, `buildWithoutBinaryThrows`) to async; they
  spawn nothing.
- Adding `.serialized` to either suite.
- Sweeping other test targets for blocking sites. If the step 6 grep, widened
  to all of `Tests/`, shows new ones outside closures passed to
  `onBlockingThread`, file a follow-up issue; do not fix them here.

## Risks

- **Import visibility after the move.** Top-level functions need the import
  in each file that calls them. Missing one is a compile error, caught in
  step 1; there is no silent failure mode.
- **Overload selection for `withTemporaryDirectory`.** Covered by the #379
  probe, with a rename fallback in step 3.
- **Warnings are errors.** An `await` on a call that resolves to the sync
  overload is an error ("no 'async' operations occur within 'await'
  expression"). Both converted test bodies contain a real `await`
  (`onBlockingThread`), so the async overload is selected.
- **Swift 6.2 vs 6.4.** The local toolchain is 6.4.2 and the container is
  6.2. The async `withTemporaryDirectory` overload was not compiled on 6.2
  while planning; the container build in step 9 is the proof.
- **Linux build time.** A clean container `swift build --build-tests` took
  about 12 minutes for #380's review; budget for it.
- **Master drift.** If another PR touches `GeneratorTestSupport.swift` or the
  `Package.swift` test targets first, rebase before step 1.

## Complexity Assessment

low — two test helpers change shape, one helper moves between targets with
its body unchanged, and one test is added; no production code, no new API, and
the only cross-file effect is three import lines. Agrees with the issue's
`complexity:low` label.

## Amendment 1 — review of PR #384 (approved by the user: "Apply both fixes")

The issue-reviewer found two should-fix items. Both are applied on the same
branch; nothing else changes.

1. **A third site in the same target: `AssetBuildTests.buildsTailwindFirst`**
   (`Tests/CumulusAssetsTests/AssetBuildTests.swift`, about line 347). It
   reaches the stub `bin/tailwindcss` wait through `AssetBuild.run` →
   `Tailwind.build`, synchronously on the pool. It is the only test in that
   file that spawns the stub (`missingBinaryWritesNothing` fails before
   spawning; the others have no entry stylesheet). Fix it the same way as
   `TailwindTests`:
   - add `import CumulusTestSubprocess`;
   - add a private file-scope async overload of `withAppRoot` next to the
     sync one (same body, `async throws`, `try await body(root)`); the
     other tests keep the sync one;
   - make `buildsTailwindFirst` `async throws`, call
     `try await withAppRoot { root in … }`, and replace the build with
     `let report = try await onBlockingThread { try AssetBuild.run(appRoot: root, path: "") }`
     (`AssetBuild.Report` is `Sendable`). Every `#expect`/`#require` stays
     outside the closure.
   - Update the consumer list in the doc comment of
     `Tests/CumulusTestSubprocess/BlockingThread.swift` to name
     `AssetBuild.run` alongside `Tailwind.build`, and the target list in
     `Tests/CumulusTestSubprocess/TestSubprocess.swift`'s header comment
     if it enumerates consuming test targets (add `CumulusAssetsTests`).
   - Out of reach, mention only: `Tests/CumulusCoreTests/AssetsTests.swift`
     reaches the same wait through production `AssetsBuildCommand`; not
     changed here.
2. **`Package.swift` line length.** The `CumulusAssetsTests` `.testTarget`
   line is 127 columns (limit 110). Break it like the neighbouring targets
   (`name:` / `dependencies:` / `swiftSettings:` on their own lines) and
   confirm `swift format lint --strict Package.swift` is clean.

Verification: `swift format lint --strict Package.swift`;
`swift test --filter "CumulusAssetsTests|CumulusTemplateCompilerTests"`;
then the orchestrator re-runs `bin/check` and the `swift:6.2-noble`
container run.
