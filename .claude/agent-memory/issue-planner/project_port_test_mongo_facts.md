---
name: port-test-mongo-facts
description: Measured facts about what the prose-swift test suite costs its mongod and how to measure it (planned #563, 2026-12-17) — collection drop/recreate churn is the memory driver, not connections or the WiredTiger cache; Swift Testing trait evaluation counts; TestScoping probe; running an existing test bundle without building
metadata:
  type: project
---

Measured 2026-12-17 on a private `mongo:8` (8.3.17, `--memory 6g`),
prose-swift `20ed37c`. Re-measure before citing numbers.

- **mongod memory grows with table create/drop churn, not data.** Dropping
  and recreating collections + indexes per test costs about 63 KB of
  resident memory per table pair and it is not returned during a run:
  stock `wiredTigerFileHandleCloseIdleTime=600`, `…CloseMinimum=2000`,
  `…CloseScanInterval=10` keep the data handles. 300 × (24 collections +
  67 indexes): drop/recreate 238 → 1,970 MB in 82 s; `deleteMany({})` +
  no-op `createIndexes` 228 → 237 MB in 9 s. `dropDatabase` frees nothing
  for at least 40 s. The WiredTiger cache held 30 MB at 812 MB resident,
  so `--wiredTigerCacheSizeGB` is the wrong lever. The three
  `--setParameter` handle flags (5 / 100 / 2) plateau the churn at
  ~580 MB: a container mitigation.
- **A suite-level `.enabled { … }` trait is evaluated once for the suite
  and once per test.** A suite of N tests whose trait connects made
  exactly 2N + 1 connections. Memoize anything a condition trait does.
- **`SuiteTrait & TestScoping` (non-recursive) is the suite-end hook**
  (probed, Swift 6.4 macOS): `provideScope` runs once per suite, a
  `@TaskLocal` bound there reaches every test, parameterized case and
  nested suite; a suite skipped by `.enabled` gets no scope. There is no
  run-end hook.
- **Running an existing test bundle without building** (so nothing is
  written into another session's worktree): `swiftpm-testing-helper
  --test-bundle-path <wt>/.build/out/Products/Debug/AppTests.xctest/Contents/MacOS/AppTests
  --testing-library swift-testing --filter X` from the toolchain's
  `usr/libexec/swift/pm/`, with `DYLD_FRAMEWORK_PATH` and
  `DYLD_LIBRARY_PATH` set to the MacOSX platform's
  `Developer/Library/Frameworks` and `Developer/usr/lib`; cwd a `git
  archive` of the same commit. `--filter Foo` is a substring/regex match
  (AdminPostsTests also ran its siblings).
- **mongosh facts:** each `docker exec … mongosh --eval` opens 5
  connections (use one long-lived shell for sampling); `serverStatus()`
  numbers are Long objects (`Number(x)`); `mem.resident` tracks `docker
  stats` within ~5%.
- **Keeping `../cumulus` off the shared checkout without editing
  Package.swift:** nest two worktrees as `<dir>/cumulus` and
  `<dir>/prose-swift`. See [[cumulus-port-repo-facts]].
- zsh trap: `$R:app/…` applies the `:a` modifier — write `${R}:app/…`.

**Why:** the issue's own candidate causes (pool size, cache size) were
all wrong; only the measurement found the churn.

**How to apply:** any plan about test-suite Mongo load, a new test
helper that resets state, or a suite-level setup/teardown in either repo.
