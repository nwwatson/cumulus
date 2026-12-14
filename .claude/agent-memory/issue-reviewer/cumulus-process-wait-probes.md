---
name: cumulus-process-wait-probes
description: How PR #380 (issue #365, non-blocking swiftc wait in CompileFailTests / PublicTypeNameTests) was verified — standalone helper replica on macOS and swift:6.2-noble, the five behaviours to probe, and what #379 will need
metadata:
  type: project
---

PR #380 (issue #365, 2026-12-14) had no Blocking findings. It made
`CompileFailTests.swiftc` async (continuation resumed by
`terminationHandler`, stderr to a temp file), hoisted a per-line `Regex`
compile in `PublicTypeNameTests`, and marked both suites `.serialized`.

**Why:** #379 will apply the same helper to `SourceLocationTests` and the
CLI test helpers, and the review questions repeat.

**How to apply:** for any "wait for a child without blocking the pool" PR:

- **Replica probe, not an in-tree scratch test.** Copy the helper into
  `<scratchpad>/probe/main.swift` with the tool name and cwd as
  parameters, build with `swiftc -swift-version 6 -warnings-as-errors`,
  and run the same file in `swift:6.2-noble` (mount read-only, `cp` to
  `/w`). About 10 s per platform. Five cases, all passed on both:
  missing tool (`env` exits 127, so the skip trait reads false);
  `run()` failure via a non-existent `currentDirectoryURL` (throws once,
  no double resume trap); 1 MB of stderr (file, so no pipe deadlock);
  `kill -9 $$` (status 9, non-zero); 40 concurrent `sleep 1` with a
  10 ms ticker task (total about 1.04 s, ticker overshoot under 60 ms —
  the direct proof that pool threads are free).
- **Timing criterion:** `swift test --filter CumulusDataTests` three
  times and grep `refused host fails fast`; reviewer saw 0.19-0.29 s at
  load 4-12, target run 8.3-10.9 s, 361 tests, no skips. Grep
  `skipped` too: an async `.enabled` trait that read false would pass
  the gate silently.
- **Temp-file leak check:** `ls "$TMPDIR" | grep -c cumulus-swiftc-stderr`
  after a run must print 0.
- `.serialized` serializes inside one suite only; a comment saying "at
  most one compiler at a time" on one of two serialized suites is
  loose (two can run). Nit, not a finding.
- Not done by anyone on #380: the test target built and run in the
  Linux container (about 12 min). Linux is where the cross-target
  effect lives, so ask for it on #379.

Related: [[cumulus-database-boot-probes]], [[cumulus-codegen-probes]],
[[cumulus-dev-supervisor-probes]].

## PR #383 (issue #379, 2026-12-14) — no Blocking

Moved the #365 runner into a plain target `Tests/CumulusTestSubprocess`
(`package` access, no product) used by three test targets, and added
`onBlockingThread` (a `Thread` + continuation) for tests of production code
that blocks by design. Checks that paid off:

- **`.dockerignore` drops `Tests/`, and the new target lives there.** A
  generated app's image build ships the checkout without `Tests/`. Probed
  with a two-package replica (dependency with a non-product `.target(path:
  "Tests/Helper")` whose directory is missing): builds on 6.4.2 and in
  `swift:6.2-noble`, because SwiftPM does not validate a dependency's
  targets that no product reaches. Control: make a product target depend on
  it and loading fails with `invalid custom path`. So the rule is "nothing
  under `Sources/` may ever depend on a target under `Tests/`". Re-run this
  probe for any new non-test target placed under `Tests/`. About 20 s.
- **Un-blocking the pool removes the accidental cap on compilers.** Sample
  `pgrep -f 'swift-frontend|swiftc' | wc -l` every 50 ms during the run:
  peak 68 processes (about 34 compilers) on 10 cores, where the blocked
  pool used to cap it near the core count. Not a failure on macOS (3.2-3.6
  s, `Lexer` done at 0.07-0.14 s), but on Linux everything shares one
  process. Ask for the figure whenever a parallel compiler suite goes
  non-blocking.
- **Expectations inside thread closures:** `grep -A14 onBlockingThread |
  grep '#expect\|#require\|Issue.record'` must be empty; also read the
  `ScriptedBuilder` closures, which run on that thread too.
- **Transitive callers:** `command.run()` in the Routes/Db/Dev command
  tests reaches `runToCompletion` in production, but every such test
  refuses (`notAnApplication`) before spawning. Read them, do not assume.
- `ls "$TMPDIR" | grep cumulus-` is noisy (thousands of old entries, SwiftPM
  lock files); date the entries with `ls -ldT` before calling a leak.
- Timings reproduced within load noise: Templates 3.2-3.6 s, CLI 2.67-2.74
  s, compile-fail suites 37 tests in 7.1 s.
- Left open by the PR, disclosed: `OneShotServer.request()` semaphore wait
  on the pool; #382 for `TemplateCompilerToolTests` and `TailwindTests`.
  Not run by the reviewer: `bin/check`, the generator build, `bin/check-docker`.

## PR #384 (issue #382, 2026-12-14) — no Blocking

Moved `onBlockingThread` into `Tests/CumulusTestSubprocess` (body
byte-identical; prove with a `sed`-extracted `diff` against the base
commit), wrapped two `TailwindTests`, and gave the in-process
`TemplateCompilerTool.run` helper a temp file as stderr. Checks that paid
off:

- **A grep for `Process()|Pipe()|waitUntilExit|DispatchSemaphore` in the
  test target proves nothing when the blocking is inside `Sources/`.** It
  printed nothing, yet `AssetBuildTests.buildsTailwindFirst` (same target)
  still spawns the stub synchronously through `AssetBuild.run` ->
  `Tailwind.build`, and `CumulusCoreTests/AssetsTests.buildCommandRunsTailwind`
  does it through `AssetsBuildCommand`. Find such sites by grepping the
  tests for the *fixture* (`bin/tailwindcss`, `#!/bin/sh`) and by grepping
  `Sources/` for callers of the blocking function. The AC named two sites,
  so this was Should Fix, not Blocking; the PR body's "last follow-up"
  claim was the thing to correct.
- **`bin/check` does not lint `Package.swift`** (`--recursive Sources Tests
  Plugins`). Run `swift format lint --strict Package.swift` by hand on any
  PR that edits the manifest; this one added a 127-column line (limit 110).
  Linting a copy outside the repo needs `--configuration .swift-format`, or
  the default 2-space config reports hundreds of false errors.
- **Cheap red proof for a "cannot deadlock on large output" test**, no
  rebuild: run the built `.build/out/Products/Debug/cumulus-template-compiler`
  on a 200 KB one-line template as `( perl -e 'alarm 5; exec @ARGV' tool in
  out view 2>&1 >/dev/null; echo $? >&2 ) | sleep 8` -> 142; with `2>file`
  it exits 1 with 200,148 bytes. About 10 s.
- Targeted run: `swift test --filter
  "CumulusAssetsTests|CumulusTemplateCompilerTests"` is 9 + 44 tests, under
  0.2 s, three runs green; no new `cumulus-template-tool*` or
  `cumulus-tailwind-*` entries in `$TMPDIR`.
