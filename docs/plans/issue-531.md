# Issue #531: Chore: Linux test runs can fail with ETXTBSY when a test runs a script it just wrote (DevRunnerTests, FakeVips)

## Understanding

On Linux, `execve` of a file fails with `ETXTBSY` while any process holds
that inode open for writing. The whole suite runs in one process, and many
tests spawn children. When test A has a script's write descriptor open and
test B's thread spawns a child at that moment, B's child holds a copy of the
descriptor until it closes it or execs. If A runs its script inside that
window, the exec fails. The issue asks for a test-only fix and proposes
`O_CLOEXEC` plus a retry in the test helpers.

Planning found three things that change the fix. All were checked, not
assumed.

**1. What corelibs and Foundation do (read from source, branch
`release/6.2`, fetched from GitHub; the worktree has no `.build/checkouts`).**

- `swift-corelibs-foundation/Sources/Foundation/Process.swift`: on Linux
  `Process.run()` uses `posix_spawn`. Before the spawn it lists every open
  descriptor from 3 to `findMaximumOpenFD()` (read from `/proc/self/fd`) and
  adds a *close* file action for each ("`POSIX_SPAWN_CLOEXEC_DEFAULT` is an
  Apple extension so emulate it"). So the child does close inherited
  descriptors, but only after the clone, one by one, before the exec. A
  descriptor opened by another thread after the list was made and before the
  clone is not on the list, and without `O_CLOEXEC` it survives into the
  exec'd program for that program's whole life.
- `swift-foundation/.../Data/Data+Writing.swift`: every write path opens with
  `open(path, flags, 0o666)` and no `O_CLOEXEC`. That covers
  `Data.write(to:)`, `String.write(to:atomically:)` and
  `FileManager.createFile` (which is an atomic `Data.write`). The atomic
  path's temp file is the same inode that is renamed into place, as the issue
  says.

**2. `O_CLOEXEC` alone does not close the window (probed).** A scratch
program in `swift:6.2-noble` (Swift 6.2.4, glibc 2.39, arm64, container
filesystem) wrote a two-line script and ran it with `Process`, while N
threads spawned `/bin/true` through `Process` in a loop:

| Writer | 4 spawners | 8 spawners | long run, 8 spawners |
|---|---|---|---|
| `String.write(atomically: true)` + `setAttributes` (DevRunnerTests today) | 9/600 ETXTBSY | 32/600 | |
| `FileManager.createFile(... 0o755)` (FakeVips today) | 4/600 | 40/600 | |
| `open(O_WRONLY\|O_CREAT\|O_TRUNC\|O_CLOEXEC)`, write, close, chmod | 0/600 | 0/600 | **142/30000** |
| a child `/bin/sh` writes the file; the test process never opens it for writing | 0/600 | 0/600 | **0/5000** |

`O_CLOEXEC` cuts the rate by about ten, and no more: a child cloned while the
descriptor is open holds it until its close action runs.

**3. The proposed retry has no place to live in test code.** The spawns that
fail are made by production code: `DevRunner` → `ChildProcess.start`
(`Sources/cumulus/Dev/ChildProcess.swift`), `VariantBuilder` →
`ChildCommand.run` (`Sources/CumulusCore/Storage/ChildCommand.swift`, which
turns the error into `.spawnFailed`), and `Tailwind.build`. A retry "in the
test helpers" would have to be a retry in those production files. That is not
test-only, and it would add an `ETXTBSY` branch to production code for a
state only the tests create.

**Decision: a structural fix, no retry.** The test process never holds a
write descriptor on a script it will run. A new helper in the shared test
plumbing target writes the script from a short-lived `/bin/sh` child (temp
name, `chmod 755`, `mv` into place) and returns when that child has exited.
The only write descriptor on the inode lived in that child, which no test
thread can fork from. When the helper returns the inode has no writers and
never gets one, so `ETXTBSY` cannot happen at any later exec. This does not
depend on timing, which is why it is preferred over `O_CLOEXEC` + retry.

Every site where a test runs a script the test process wrote gets the helper.
The issue names two; the grep
(`chmod|0o755|posixPermissions|copyItem` under `Tests/`) finds seven:

| # | Site | Who execs it |
|---|---|---|
| 1 | `Tests/CumulusCLITests/DevRunnerTests.swift:206-213` (`FakeApp`) | `ChildProcess.start` |
| 2 | `Tests/CumulusCoreTests/VipsTestSupport.swift:226-229` (`FakeVips.write`) | `ChildCommand.run` / `runBlocking` |
| 3 | `Tests/CumulusAssetsTests/TailwindTests.swift:158-164` (`stub`) | `Tailwind.build` |
| 4 | `Tests/CumulusAssetsTests/AssetBuildTests.swift:347-353` (`tailwindStub`) | `AssetBuild.run` → Tailwind |
| 5 | `Tests/CumulusCoreTests/AssetsTests.swift:592-595` (Tailwind stub) | `assets build` command |
| 6 | `Tests/CumulusCLITests/NewCommandTests.swift:759-773` (`copyItem` of `bin/docker-entrypoint`, and `writeStub` for `App`) | `/usr/bin/env`, then the entrypoint's `exec "$@"` |
| 7 | `Tests/CumulusCLITests/NewCommandTests.swift:1150-1153` (`bin/docker-healthcheck`, written in-process by `AppGenerator.generate()`) | `/usr/bin/env` |

Not sites (written with mode 0755 but only located, never run):
`VipsCommandTests.swift:84-87` (`findsVipsOnPath`) and
`TailwindTests.executable(at:)` (lines 166-172, used by the `locate` tests).
Leave them alone.

**Relation to the rest of the bundle (#556, #557, #530).** #531 is
semantically independent of all three. Textually:

- #530 (`MultipartRequestTests.swift`): disjoint file.
- #556 (`VariantBuilderTests.swift` lines 292, 327, 365): same file, disjoint
  lines. #531 adds `await` at lines 48 and 177 only. #556's plan does not
  touch `VipsTestSupport.swift`.
- #557 (`AttachmentBootTests.swift:155-207`): **same function, adjacent
  lines.** #531 adds `await` to the three `try fake.write(...)` calls at
  lines 177, 179 and 201; #557 rewrites the timeouts in that function and
  removes the wall-clock bound at lines 180-182. Do #557's edit first, then
  #531's `await` sweep, in separate commits.

Line numbers in this plan are those of `origin/master` at 1e478ea. While it
was being written the sibling fixes were already in the working tree
(#557 moved the three `fake.write` calls in `AttachmentBootTests.swift` to
lines 188, 190 and 211), so find each site by its text, not its number.

It is small and mechanical but not trivially small: one new helper file, one
new test file, seven call-site files. It is the widest change in the bundle.

**#562 (out of scope) overlap.** #562 is a SIGSEGV inside `Process.run()`
called from `ChildCommand.run`. This plan does not touch `ChildCommand` or
any file under `Sources/`. Two notes for whoever takes #562:

- This plan adds one short `Process.run()` per script write (through
  `TestSubprocess`), so the suite makes somewhat more spawns. The planning
  probe made several hundred thousand concurrent `Process.run()` calls from
  nine threads in the same container image without a crash, so plain
  concurrent spawning is not enough to reproduce #562 by itself.
- If a full Linux run in this issue's proof dies with signal 11 in
  `Process.run()`, that is #562. Record it there with the backtrace; do not
  fix it here.

## Milestone

M5. The Prose need is the variant builder (#438, featured and profile
images) and the ports that gate on it: with GitHub Actions disabled
(CLAUDE.md, Workflow), a full `swift test` in `swift:6.2-noble` is the only
Linux proof an M5 PR has, and a suite that fails by chance makes that proof
worthless. The issue was found running #438's suite.

## ADR Coverage

No new API surface. The change is confined to `Tests/`; the helper is
`package` access in `CumulusTestSubprocess`, a plain target that no product
exposes. No dependency is added.

## Files to Touch

- `Tests/CumulusTestSubprocess/TestScript.swift` — **new.** `package enum
  TestScript` with `write(_:to:)` and `rewrite(_:)`; the doc comment carries
  the reason (ETXTBSY, the probe numbers, why not `O_CLOEXEC`, why not a
  retry) so the next person does not undo it.
- `Tests/CumulusCLITests/TestScriptTests.swift` — **new.** Suite for the
  helper, including the opt-in spawn stress (`CUMULUS_SPAWN_STRESS=1`).
- `Tests/CumulusCLITests/DevRunnerTests.swift` — site 1: the `FakeApp` script
  goes through `TestScript.write`.
- `Tests/CumulusCoreTests/VipsTestSupport.swift` — site 2: `FakeVips.write`
  becomes `async throws` and ends in `TestScript.write`; its doc comment says
  why.
- `Tests/CumulusCoreTests/AttachmentBootTests.swift` — `await` on the three
  `fake.write` calls (lines 177, 179, 201). Shared with #557; see above.
- `Tests/CumulusCoreTests/AttachmentServingTests.swift` — `await` on
  `fake.write` (line 41).
- `Tests/CumulusCoreTests/VariantBuilderTests.swift` — `await` on
  `fake.write` (lines 48, 177). Shared file with #556, disjoint lines.
- `Tests/CumulusAssetsTests/TailwindTests.swift` — site 3: `stub(in:body:)`
  becomes `async` and uses the helper; its two callers (lines 112, 144, both
  already inside `async` closures) add `await`. `executable(at:)` is not
  changed.
- `Tests/CumulusAssetsTests/AssetBuildTests.swift` — site 4: `tailwindStub`
  becomes `async` and uses the helper; the caller at line 359 adds `await`.
- `Tests/CumulusCoreTests/AssetsTests.swift` — site 5: lines 592-595 become
  one `TestScript.write` call; add `import CumulusTestSubprocess` (the target
  already depends on it).
- `Tests/CumulusCLITests/NewCommandTests.swift` — site 6: the `copyItem` of
  `bin/docker-entrypoint` and the following `setAttributes` become
  `TestScript.write(script, to:)` (the test already holds the file's text in
  `script`); `writeStub` becomes `async` over the helper, and its "atomic
  rewrite drops the mode on Linux" comment goes because the helper sets the
  mode on every write. Site 7: one `try await TestScript.rewrite(...)` on
  `destination/bin/docker-healthcheck` after `generate()`.
- `docs/issues/m5/README.md` — tick `#531` (line 460) in the same PR.

Not touched: anything under `Sources/`, `Package.swift` (all four test
targets already depend on `CumulusTestSubprocess`), `bin/check`.

## Order of Operations

0. In the bundle, land #557's edit to `AttachmentBootTests.swift` first (see
   Understanding). #556 and #530 can come in any order.

1. **Add `Tests/CumulusTestSubprocess/TestScript.swift`.**

   ```swift
   package enum TestScript {
       /// Thrown when the writing child exits non-zero.
       package struct WriteFailed: Error, CustomStringConvertible { path, status, output }

       /// Writes `contents` to `url` as an executable (mode 0755), replacing
       /// any file there, without this process ever opening it for writing.
       package static func write(_ contents: String, to url: URL) async throws

       /// Replaces the file at `url` with a copy of itself made by `write`:
       /// for a script this process wrote by other means (a generator).
       package static func rewrite(_ url: URL) async throws
   }
   ```

   `write` calls the existing `TestSubprocess.run` with these arguments (the
   shell line is load-bearing; keep it byte for byte):

   ```
   ["/bin/sh", "-c",
    #"printf '%s' "$1" > "$2.tmp.$$" && /bin/chmod 755 "$2.tmp.$$" && /bin/mv -f "$2.tmp.$$" "$2""#,
    "sh", contents, url.path]
   ```

   and throws `WriteFailed` when the status is not 0. Points that matter:
   - `printf '%s'` writes the argument's bytes unchanged (quotes, `$`, `%`,
     backslashes, no added newline). `printf` is a shell builtin, so the
     redirect's descriptor lives in the `sh` child only.
   - Temp name then `mv`: a replacement is a new inode, as
     `FileManager.createFile` (atomic) gave before. `FakeVips.write` is
     called to replace a script whose old copy a hung child may still have
     open for reading (`AttachmentBootTests` 177-179).
   - `/bin/chmod` and `/bin/mv` by absolute path (both exist on macOS and on
     noble); `TestSubprocess.run` returns only after the child has exited.
   - The parent directory is the caller's job, as today.
   - `rewrite` is `write(String(contentsOf: url, encoding: .utf8), to: url)`.
   - The file's `///` comment states the rule: a test that runs a script
     writes it with this helper, and says that writing to a temp name and
     renaming in-process does not help (same inode).

   Verify: `swift build --build-tests` is clean (warnings are errors), and
   `swift format lint --strict --recursive Tests` passes.

2. **Add `Tests/CumulusCLITests/TestScriptTests.swift`** (cases under Test
   Strategy). Verify with `swift test --filter TestScriptTests`.

3. **Site 1, `DevRunnerTests.swift:206-213`.** Replace the
   `String.write(atomically:)` + `setAttributes` pair with
   `try await TestScript.write("""…""", to: script)`, the script text
   unchanged. The file already imports `CumulusTestSubprocess`.

4. **Site 2, `FakeVips.write`.** Signature `func write(_ mode: Mode) async
   throws`; replace the `createFile` guard (lines 226-229) with
   `try await TestScript.write(script, to: URL(fileURLWithPath: path))`. Add
   `await` at the six call sites (`AttachmentBootTests` 177, 179, 201;
   `AttachmentServingTests` 41; `VariantBuilderTests` 48, 177). All six are
   in `async` functions already. Leave `release()` and the record files
   alone: they are never executed.

5. **Sites 3-5, the Tailwind stubs.** `TailwindTests.stub` and
   `AssetBuildTests.tailwindStub` become `async throws`; keep their
   `createDirectory` calls, replace write + `setAttributes` with the helper,
   add `await` at the callers. In `AssetsTests.swift` replace the
   `writeAsset` + `setAttributes` pair at 592-595 with `createDirectory` for
   `bin/` (if `writeAsset` was what created it) and one `TestScript.write`.

6. **Sites 6-7, `NewCommandTests.swift`.** As listed in Files to Touch. After
   site 6 the `work/bin/docker-entrypoint` file has the same bytes as the
   generated one (the test read them into `script` a few lines above), so the
   test still "runs the real script".

7. **Re-run the grep** `grep -rnE "posixPermissions: 0o755|chmod\(|copyItem" Tests --include='*.swift'`
   and confirm every remaining hit is a non-site (located, not run) or a
   fixture copy that is never executed. List the remaining hits in the PR
   body.

8. `bin/check`, then the proofs in Test Strategy. Tick `#531` in
   `docs/issues/m5/README.md`.

## Test Strategy

**New suite `TestScriptTests`** (`Tests/CumulusCLITests/TestScriptTests.swift`,
Swift Testing; CumulusCLITests runs on Linux and macOS). No Mongo.

- `writesTheBytesUnchanged`: contents with `'`, `"`, `$HOME`, `%s`, `\n`
  written as two characters, a backslash at a line end, non-ASCII text, and
  no trailing newline; read back equal.
- `theScriptIsExecutableAndRuns`: mode is `0o755`; running it through
  `TestSubprocess.run([path])` gives its exit status and output.
- `aRewriteIsANewFileAndLeavesNoScratch`: write twice to one path; the
  second content wins, `st_ino` differs between the two, and the directory
  holds exactly the one file (no `*.tmp.*`).
- `rewriteKeepsTheContents`: a file made with `Data.write` and mode 0644
  comes back byte-equal with mode 0755.
- `aMissingDirectoryThrows`: `WriteFailed` whose `output` is not empty.
- `aScriptRunsAtOnceWhileOtherThreadsSpawn` — **opt-in**,
  `.enabled(if: ProcessInfo.processInfo.environment["CUMULUS_SPAWN_STRESS"] == "1", …)`,
  the spelling `CUMULUS_GENERATOR_BUILD` uses in
  `GenerateAuthCommandTests.swift:403`. Eight `Thread.detachNewThread`
  spawners loop `/usr/bin/true` through `Process` (termination handler +
  semaphore; never `waitUntilExit()` first, it hangs on Linux) until a
  `Mutex<Bool>` stop flag is set. The test body does 300 rounds of
  `TestScript.write` to a fresh path and `TestSubprocess.run([path])`, counts
  rounds whose status is not 0, sets the flag, and expects the count to be 0
  (the failure message carries the first bad output, which reads "Text file
  busy" for this fault). It is opt-in because nine threads of spawning load
  every other suite in the process; this bundle exists because of load
  flakes. It has no wall-clock bound.

**Mutant check for the stress test (Linux, once, reported in the PR body, not
committed).** In the container, change `TestScript.write` to the old shape
(`FileManager.createFile(atPath:contents:attributes: 0o755)`) and run the
stress test: it must fail. At eight spawners the old writers failed 5-7% of
rounds in the planning probe, so 300 rounds failing zero times has a chance
below one in a million. Restore the helper and run it again: 0 failures.
Without this pair the stress test proves nothing.

**Existing tests.** No assertion changes. Every edited test keeps its script
text and expectations; only how the bytes reach the disk changes. No goldens
are involved. No generator output changes, so no
`CUMULUS_GENERATOR_BUILD=1` run is required for #531 (site 7 changes a test's
set-up, not `AppGenerator`).

**macOS (host), through the gate, with
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_bundle`:**

1. `…/.m5-gate/run-gated.sh 531-check bin/check` once.
2. Affected suites, 10 runs in one gated loop:
   `run-gated.sh 531-loop sh -c 'for i in 1 2 3 4 5 6 7 8 9 10; do swift test --filter "TestScriptTests|DevRunnerTests|VariantBuilderTests|AttachmentBootTests|AttachmentServingTests|TailwindTests|AssetBuildTests|NewCommandTests|Assets" || exit 1; done'`.
   Confirm with `swift test list` that the filter reaches the `AssetsTests.swift`
   suite holding `buildCommandRunsTailwind`; `--filter` matches type names.
3. The same filter twice side by side (two gate slots), once, since #556 and
   #557 ask for side-by-side runs of their suites and this covers them.
4. `CUMULUS_SPAWN_STRESS=1 swift test --filter TestScriptTests` once. On
   macOS this is a smoke test of the test, not a proof: the fault is a Linux
   one.

**Linux proof: one `swift:6.2-noble` container.** The Docker VM is shared
(8.3 GB, other sessions' containers running), so use one container, one
build, and keep it for every step. Shape as in
`docs/demos/m5/image-variants/probe` (`start_container`): uid 1000, work
directory on a fresh named volume (never a bind mount of the Mac's
filesystem), `--memory 2800m --memory-swap 2800m` as in the issue's runs.

```
docker volume create cumulus-531
docker run -d --name cumulus-531 --memory 2800m --memory-swap 2800m -u 1000:1000 \
  -w /work -v cumulus-531:/work \
  -e CUMULUS_TEST_MONGO_URL=mongodb://host.docker.internal:27017/cumulus_test_bundle_linux \
  swift:6.2-noble sleep infinity
docker exec -u 0 cumulus-531 chown 1000:1000 /work
git add <the explicit paths>   # staging, not committing
git archive --format=tar "$(git write-tree)" | docker exec -i cumulus-531 tar -x -C /work
docker exec cumulus-531 swift build --build-tests 2>&1 | grep -E "error|warning: |Build complete|Compiling|Internal Error"
```

The database name differs from the host's so the two do not write the same
collections. If the host Mongo cannot be reached the Mongo suites skip; say
so in the PR body and give the test count. The build may print `Internal
Error: dataCorrupted … "Corrupted JSON"` from the `@Model` macro plugin; that
line is harmless (ADR 0017). Run the container commands through
`run-gated.sh` as well; they are heavy.

Then, in order, in that container:

1. **Stress and mutant:** `CUMULUS_SPAWN_STRESS=1 swift test --filter TestScriptTests`,
   the mutant run, and the restored run, as above.
2. **Affected-suite loop, 20 runs:** the filter from the macOS step, each
   run's last line kept. This is where the fault was most likely before the
   fix, per run-minute.
3. **Five consecutive full runs:** `swift test` with no filter, five times,
   each log saved. This is the issue's acceptance and is not replaced by the
   cheaper steps: the fault needs the whole suite's spawners to be present.
   The pass rule for #531: all five pass, and `grep -c "Text file busy"`
   over the five logs is 0.
4. `docker rm -f cumulus-531; docker volume rm cumulus-531`, and drop the
   `cumulus_test_bundle_linux` database.

**Honest reporting.** The baseline rate was about one failure in four full
runs, so five clean runs is evidence, not proof; the proof is the argument in
Understanding plus the mutant pair. If a full run fails for another reason,
record it verbatim in the PR body, with its issue: signal 11 in
`Process.run()` is #562; `HTTPClientError.deadlineExceeded` in
`SendGridDeliveryTests` is the observation in #531's body (comment on #531
that it recurred, and file it alone). Such a run does not count toward the
five; do not report "5 consecutive passes" unless five in a row passed.

## Non-Goals

- **No change under `Sources/`.** No `ETXTBSY` retry in `ChildProcess`,
  `ChildCommand` or `Tailwind`; no `O_CLOEXEC` changes in production writes.
  Production does not write a script and run it.
- **No retry anywhere.** With the helper there is nothing to retry. A retry
  loop left in "for safety" would hide a site that was missed.
- **No fix for #562** (the `Process.run()` SIGSEGV) and no change to how
  `ChildCommand` spawns.
- **No change to the SendGrid tests' deadline.** One observation; the issue
  records it and asks for nothing.
- **No conversion of non-sites.** `VipsCommandTests.findsVipsOnPath` and
  `TailwindTests.executable(at:)` write executables that are only located.
- **No change to `TestSubprocess.run`** and no new sync variant of the
  helper. Every caller is already `async`.
- **No rewrite of `FakeVips`** into a static checked-in script, and no change
  to its modes or record files (#556 and #557 rely on them).
- **No policy-scan test** that forbids `posixPermissions: 0o755` under
  `Tests/`, and no `bin/check` step for the stress test. If a new site brings
  the flake back, a scan can be filed then.
- **`AppGenerator` keeps writing its `bin/` scripts in-process.** Site 7 is
  fixed in the test.

## Risks

- **A missed site.** The fault only shows by chance, so a script written
  in-process somewhere the grep did not look (a new test, a helper in another
  target) would bring it back at a low rate. Step 7's grep and its list in
  the PR body are the guard.
- **`AttachmentBootTests.swift` overlap with #557** in the same PR: sequence
  the commits as in step 0 or the second edit will not apply cleanly.
- **`FakeVips.write` going `async`** changes six call sites. A caller added
  by a sibling branch after this plan (another `fake.write`) will fail to
  compile, which is the safe direction.
- **More spawns per test** (one `sh` per script write, about 10 ms under
  load in the probe). `VariantBuilderTests` writes one script per test; the
  cost is small, but it is more `Process.run()` calls for #562 to hit.
- **Shell differences.** `/bin/sh` is dash on noble and bash-as-sh on macOS;
  the line uses only POSIX `printf '%s'`, `>`, `&&`, and `$$`. The helper's
  own tests run on both.
- **Argument size.** The script text travels as one `argv` entry; Linux
  caps one argument at 128 KiB. The largest script here is under 1 KiB.
- **The five full Linux runs are long** (a cold test build plus five whole
  suites in a 2800 MB container on a shared VM) and can be interrupted by
  other sessions' load or by #562. Budget for a repeat.
- **Not probed:** whether macOS can return `ETXTBSY` for this pattern. The
  fix is the same code path on both platforms, so nothing depends on it.

## Complexity Assessment

low — one 30-line helper, one small test file and mechanical call-site edits
in seven test files, with no production change; the cost is in the Linux
proof, not the code.

## Amendment (2026-12-17, after review of PR #570)
- `TestScriptTests` stress test: add `defer { stop.withLock { $0 = true } }` right after the stop `Mutex` is created, so a throw inside the 300-round loop cannot leave the eight spawner threads running for the rest of the process.
- `TestScript` doc comment: state the input limits (a NUL in the contents truncates it; Linux refuses one argument over about 128 KB) and reword "which a test-only state does not justify" to "which a test-only fault does not justify".
