# prose-swift test suite: MongoDB footprint (#563)

A full prose-swift `bin/check` drove its `mongod` to 4-6 GiB, so parallel M5
sessions could not gate together on the 7.75 GiB Docker VM. This records the
cause, the fix (prose-swift test helpers only; nothing in cumulus `Sources/`
changed) and the measurements.

## Method

- Private `mongo:8` (8.3.17), `docker run -d --name mongo-563 -p 27049:27017
  --memory 6g mongo:8`, no other flags; a fresh container per measured run
  (idle server about 180-240 MB resident).
- `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27049/prose_swift_test`.
- Sampler: prose-swift `script/mongo-footprint <container> <outfile> 1`
  (one long-lived `mongosh`, so it costs a fixed 5 connections; one line per
  second: `totalCreated`, current connections, databases, collections,
  `mem.resident`, WiredTiger cache, active data handles; `docker stats`
  alongside). Peak current connections is a sample, a lower bound.
- Before: prose-swift `ace1337` (`origin/master`). After: that plus the
  `issue-563-mongo-footprint` branch.
- Small run: `swift test --skip-build --filter AdminPostsTests --filter
  AdminPagesTests --filter SubscribersTests` (161 tests, 3 suites).

## Cause

Every test dropped and recreated its collections and their indexes
(`SiteTestDatabase.withApp(database:dropping:)`, then the in-process
`App db prepare`). One prepared database is 24 collections and 67 indexes,
91 WiredTiger tables; about 1,300 tests is on the order of 100,000 table
create+drop pairs. `mongod` keeps a data handle per table for ten minutes
(`wiredTigerFileHandleCloseIdleTime=600`), longer than the run. The
WiredTiger cache was 30 MB while resident memory was 812 MB, so a cache bound
would change nothing; connections are closed at each app's shutdown and the
pool defaults to 1, so they are not the memory cause. A `mongosh` emulation
of one test's setup, 300 iterations: drop and recreate 238 -> 1,970 MB,
40,606 handles; `deleteMany` and a no-op `createIndexes` 228 -> 237 MB,
834 handles. `dropDatabase` afterwards frees nothing in the short term.

Connections: a suite of N tests created 2N + 1; the other N + 1 were
`TestDatabase.isReachable()`, which Swift Testing evaluates for the suite and
again for every test.

## Fix (prose-swift)

1. `withApp` empties collections (`deleteAll`) and keeps indexes;
   `recreating: true` drops them for a test that needs them gone (only
   `PostViewsTests`).
2. First use of a database name in a process drops the whole database.
3. A suite trait, `.testDatabases`, drops a database when the last suite
   using it ends.
4. `isReachable()` is evaluated once per process.

## Results, three-suite small run

| | before | after |
|---|---|---|
| tests / suites / skipped | 161 / 3 / 0 | 161 / 3 / 0 |
| total connections created (incl. 5-6 sampler) | 349 | 189 |
| peak current connections (sampled) | 9 | 9 |
| databases at end (excl. admin/config/local) | 3 | 0 |
| collections at end | 72 | 0 |
| peak `mem.resident` | 834 MB | 240 MB |
| peak `docker stats` | 1086 MiB | 390 MiB |
| WiredTiger cache, peak | 31 MB | 2 MB |
| peak data handles | 13,050 | 566 |

Planning-time figures for the same before run: resident 238 -> 812 MB,
data handles 571 -> 9,648, 4 databases / 96 collections / 268 indexes left.

## Results, full `bin/check`

To be filled in by the full before/after pair (not run with this change):

| | before | after |
|---|---|---|
| tests / suites / skipped | | |
| total connections created | | |
| peak current connections | | |
| databases / collections at end | | |
| peak `mem.resident` / `docker stats` | | |
| peak data handles | | |

Expected remainder after a full run: `prose_swift_test`, written by
`AppTests` and `ScopeTests` through `VaporTesting.withApp(configure:)`, which
never passes through `SiteTestDatabase`. A run interrupted before its suites
end leaves its databases until the next run with the same suffix drops them
on first use.

## Optional mitigation for branches not yet rebased onto the fix

`--setParameter wiredTigerFileHandleCloseIdleTime=5 --setParameter
wiredTigerFileHandleCloseMinimum=100 --setParameter
wiredTigerFileHandleCloseScanInterval=2` on the test `mongod` made the drop
emulation plateau at 577 MB instead of 1,970 MB. Mitigation, measured on an
emulation only, not used for any figure above.
