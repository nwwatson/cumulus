# Issue #563: Chore: shrink the prose-swift test suite's MongoDB footprint (connections, leftover databases, memory)

## Understanding

A full prose-swift `bin/check` drives its `mongod` to 4–6 GiB, so parallel
M5 sessions cannot gate at the same time on the 7.75 GiB Docker VM. The
issue asks for before/after measurements, a peak under about 1 GiB, the
same tests running (none skipped), and no test databases left behind.

**The cause, measured while planning (2026-12-17, private `mongo:8` =
8.3.17, `--memory 6g`, no other flags, prose-swift at `20ed37c`, which is
what `origin/master` `9efdba1` merged):**

The issue's three candidate causes are not the cause. The cause is that
every test drops and recreates its collections and their indexes.

- `SiteTestDatabase.withApp(database:dropping:)`
  (`Tests/AppTests/Support/SiteTestDatabase.swift`) calls
  `db.mongo[collection].drop()` for each listed model at the start of
  **every test**, and most helpers then run the in-process `App db prepare`,
  which recreates every index. One prepared database holds 24 collections
  and 67 secondary indexes = 91 WiredTiger tables. About 1,300 tests ⇒ on
  the order of 100,000 table create+drop pairs per run.
- `mongod` keeps a data handle for each of those tables. Stock settings
  (`wiredTigerFileHandleCloseIdleTime=600`, `…CloseMinimum=2000`,
  `…CloseScanInterval=10`, read from the server) hold them for ten minutes,
  longer than the run.
- Three suites (`--filter AdminPostsTests AdminPagesTests SubscribersTests`,
  161 tests, 41 s): resident 238 MB → 812 MB (`docker stats` 176 MiB →
  852 MiB), data handles 571 → 9,648, **WiredTiger cache 2 MB → 30 MB**,
  4 databases / 96 collections / 268 indexes left. 75 s idle later:
  792 MB, 8,117 handles. That is about 3.6 MB per test; × 1,301 tests ≈
  4.6 GiB, which is the issue's 4–6 GiB.
- A `mongosh` emulation of one test's setup, 300 iterations over the same
  24 collections and index specs, in a fresh container:
  - drop each collection, recreate its indexes: 238 MB → **1,970 MB**,
    40,606 handles, 82 s.
  - `deleteMany({})` each collection, `createIndexes` (a no-op): 228 MB →
    **237 MB**, 834 handles, 9 s.
- `dropDatabase` afterwards frees nothing in the short term (2,091 MB and
  25,897 handles 40 s later). Dropping databases at the end is hygiene, not
  the memory fix.
- With `--setParameter wiredTigerFileHandleCloseIdleTime=5 --setParameter
  wiredTigerFileHandleCloseMinimum=100 --setParameter
  wiredTigerFileHandleCloseScanInterval=2` the drop emulation plateaus at
  577 MB (630 MiB in `docker stats`) instead of 1,970 MB. That is a real
  mitigation of the test container, not a fix of the suite.

**What this rules out:**

- *Bounding the WiredTiger cache* (`--wiredTigerCacheSizeGB`): the cache
  held 30 MB when resident memory was 812 MB. It would change nothing, and
  it must not be used to meet the acceptance line.
- *Capping each app's connection pool*: MongoKitten's
  `ConnectionSettings.maximumNumberOfConnections` already defaults to 1.
  Current connections stayed at 5 (the server's own) between runs.
- *Connections as a memory cause*: they are closed at each app's shutdown.

**Connections, measured:** a suite of N tests creates exactly 2N + 1
connections (N = 2, 4, 10 gave 5, 9, 21). One per test is the test's own
app. The other N + 1 are `TestDatabase.isReachable()`: Swift Testing
evaluates a suite's `.enabled` trait for the suite and again for every
test in it, and each evaluation boots an app and connects. So about half
of the run's connections are the reachability check.

**The fix lives in prose-swift's test helpers only.** No cumulus source
changes: `cumulus new` generates no test-database helper (`grep -rn
isReachable Sources/cumulus` is empty), CumulusTesting's `TestDatabase` is
`package` and unused by prose-swift, and `CumulusData.Database` needs
nothing new (`db.mongo` already reaches `deleteAll(where:)` and `drop()`).
The cumulus PR is docs only: the measurement record and the ledger tick.
This departs from step 3 of the issue's plan ("a cumulus change gets its
own PR; prose-swift then picks it up"), honestly: there is no cumulus
change for prose-swift to pick up.

**Planned fix, four parts (all in prose-swift):**

1. Per test, empty the collections instead of dropping them, so indexes
   survive and `App db prepare` finds nothing to do.
2. The first time a process uses a database name, drop the whole database
   once, so indexes left by an interrupted run or another branch cannot
   leak in (the per-test drop used to guarantee that).
3. When the last suite using a database finishes, drop the database
   (acceptance line 4), through a suite-scoped Swift Testing trait.
4. Evaluate reachability once per process.

**Not measured while planning:** a full `bin/check`, before or after (the
gate queue was busy; the caller allowed small runs only). The "before"
figures above are three suites and an emulation; the implementer records
the full-run numbers. The predicted "after" peak is 500–650 MB (about
4,500–6,200 table creations and as many drops at suite ends, at the
measured ≈ 63 KB per pair, on a 230 MB idle server). That is a prediction,
with less than 2× margin; see Risks.

## Milestone

M5 (docs/PRD.md §5). The Prose need is the M5 port itself: the open port
issues (#474 and its siblings in `docs/issues/m5/README.md`) are ported by
several sessions at once, and each must pass a full prose-swift `bin/check`
with MongoDB up. The gate is what this chore unblocks.

## ADR Coverage

No new API surface. Nothing changes under `Sources/`; the changes are
test helpers in the prose-swift app and documentation in cumulus. No ADR
is contradicted: `db.mongo` is the documented escape hatch (ADR 0013 §12),
already used by `SiteTestDatabase.drop`.

## Files to Touch

**prose-swift** (PR 1; paths relative to the prose-swift worktree):

- `Tests/AppTests/Support/TestDatabases.swift` — new. Three things:
  - `actor TestDatabases` (one `shared` instance, plus an `init` so tests
    can make their own): `begin(_ name: String, scope: TestDatabaseScope.Scope?, on db: Database)`
    and `end(_ scope:)`. It holds `[String: Task<Void, Error>]` of
    first-use drops (every caller of `begin` awaits the same task, so the
    drop happens once and no test body starts before it finishes), and
    `[String: Set<ObjectIdentifier>]` of the scopes using each name.
    `end` removes the scope from every name; a name whose set becomes
    empty is dropped (`db.mongo.drop()` on a connection `end` opens and
    closes itself, through `Application.make(.testing)` +
    `app.cumulus.database.connect(to: SiteTestDatabase.url(named:))`, as
    `LovesTestDatabase.withConnections` does) and its first-use task is
    forgotten. A `begin` for a name whose end-drop is in flight awaits
    that drop first; an actor alone does not give this (it is reentrant
    across `await`), so keep the in-flight drop as a stored task too.
  - `struct TestDatabaseScope: SuiteTrait, TestScoping` with a nested
    `final class Scope: Sendable` and `@TaskLocal static var current: Scope?`.
    `provideScope(for:testCase:performing:)` binds a new `Scope`, runs
    the suite, and calls `TestDatabases.shared.end(scope)` on both the
    returning and the throwing path. `isRecursive` stays `false` (the
    default), so the scope is the whole suite.
  - `extension Trait where Self == TestDatabaseScope { static var testDatabases: Self }`.
- `Tests/AppTests/Support/SiteTestDatabase.swift` —
  - add `empty(_ models:on:)`: `db.mongo[model.collection].deleteAll(where: [:])`
    per model (a missing collection is not an error and is not created);
  - `withApp(database:dropping:recreating:_:)`: new parameter
    `recreating: Bool = false`. After connecting it calls
    `TestDatabases.shared.begin(name, scope: TestDatabaseScope.current, on: db)`,
    then `empty(models, on: db)`, or `drop(models, on: db)` when
    `recreating` is true. **The `dropping:` label stays** (see Non-Goals);
    rewrite its doc comment to say the models' documents are removed and
    the collections and indexes are kept unless `recreating`;
  - keep `drop(_:on:)` as it is; update the type's header comment (it
    says the helper "drops its collections").
- `Tests/AppTests/Support/TestDatabase.swift` — memoize: a
  `private static let reachable = Task<Bool, Never> { … the current body … }`
  and `isReachable()` returns `await reachable.value`. Update the doc
  comment: evaluated once per process, because Swift Testing asks once per
  suite and once per test.
- `Tests/AppTests/PostViewsTests.swift` — pass `recreating: true` in its
  `withApp`. Three of its tests need collections without indexes: `indexes()`
  expects `App db prepare` to print `create     post_views.createdAt_1 …`,
  and `failingInsertStillAnswers()` prepares a test-only model
  (`OneViewPerPost`) whose unique `post_views.postID_1` index must not
  survive into the next test. Add a comment saying so.
- `Tests/AppTests/SiteSettingValidationTests.swift` — line 112
  `SiteTestDatabase.drop([SiteSetting.self], on: db)` becomes
  `SiteTestDatabase.empty(…)`; the test only needs the document gone.
- Every test file whose `@Suite` carries
  `.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`
  (66 suite declarations on `origin/master` `9efdba1`; list them with
  `git grep -l 'TestDatabase.isReachable()' -- Tests/AppTests ':!Tests/AppTests/Support'`)
  — add `.testDatabases` to the `@Suite` trait list. One line each; let
  `swift format` wrap (line length is 110).
- `Tests/AppTests/TestDatabasesTests.swift` — new suite, see Test Strategy.
- `script/mongo-footprint` — new, executable. The sampler in Order of
  Operations step 2, so "after" can be re-measured by anyone. `script/`
  already holds `rails-oracle`.
- `CLAUDE.md` — under the MongoDB bullet of the commands/testing section,
  three lines: a Mongo-gated suite carries `.testDatabases`; `withApp`
  empties collections and keeps indexes, `recreating: true` is for a test
  that needs them gone; `script/mongo-footprint` measures. Not `README.md`
  (every port session edits it).

**cumulus** (PR 2, docs only; opened after PR 1 has its "after" numbers):

- `docs/perf/prose-swift-mongo-footprint.md` — new. The record acceptance
  line 1 asks for: method (container flags, sampler, commit hashes), the
  before table and the after table (total connections created, peak
  current connections, databases/collections/indexes at the end, peak
  resident memory from `docker stats` and from `serverStatus().mem.resident`,
  peak data handles, test and suite count, skipped count), the cause
  (the Understanding section's findings, with the emulation numbers), the
  remainder database named and justified, and one paragraph on the
  optional `--setParameter` flags for a branch that has not yet rebased
  onto the fix, marked "mitigation, measured on an emulation only, not
  used for the figures above".
- `docs/issues/m5/README.md` — insert `- [x] #563 — shrink the prose-swift test suite's Mongo footprint`
  on its own line directly after the line that starts
  `- [ ] #474 (47-port-activitypub-post-federation)` (Wave 5 list). Keep
  that placement: sibling PRs insert elsewhere in the file. Append the
  prose-swift PR reference to the line (`— nwwatson/prose-swift#<n>`).
- `docs/plans/issue-563.md` — this file.

## Order of Operations

0. **Worktrees.** Do not use the shared checkouts
   (`/Users/nwwatson/Projects/full-stack-vapor/cumulus`,
   `…/prose-swift`, `…/prose-swift-<n>`). prose-swift's `Package.swift`
   says `.package(name: "cumulus", path: "../cumulus")`; never edit that
   line. Make `../cumulus` resolve to a private cumulus worktree by
   nesting both under one directory:

   ```sh
   G=/Users/nwwatson/Projects/full-stack-vapor/gate-563 && mkdir -p "$G"
   git -C /Users/nwwatson/Projects/full-stack-vapor/cumulus fetch origin
   git -C /Users/nwwatson/Projects/full-stack-vapor/cumulus worktree add -b issue-563-mongo-footprint "$G/cumulus" origin/master
   git -C /Users/nwwatson/Projects/full-stack-vapor/prose-swift fetch origin
   git -C /Users/nwwatson/Projects/full-stack-vapor/prose-swift worktree add -b issue-563-mongo-footprint "$G/prose-swift" origin/master
   ```

   `$G/cumulus` doubles as the branch for PR 2. `Package.swift` and
   `Package.resolved` in `$G/prose-swift` stay unmodified. Copy this plan
   into `$G/cumulus/docs/plans/issue-563.md` (it was written in another
   worktree). Every heavy command (build, `bin/check`, full `swift test`)
   goes through
   `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 563 <cmd>`.

1. **Private Mongo.** `docker run -d --name mongo-563 -p 27049:27017 --memory 6g mongo:8`
   (no other flags; check the port is free first), and
   `export CUMULUS_TEST_MONGO_URL=mongodb://localhost:27049/prose_swift_test`.
   Restart the container (`docker rm -f` + `docker run`) before each
   measured run so both start from an idle server (about 205 MB resident).

2. **Write `script/mongo-footprint`** in `$G/prose-swift`. Usage:
   `script/mongo-footprint <container> <outfile> [seconds]`. One
   long-lived `mongosh` inside the container, so the sampler costs a
   fixed 5 connections for the whole run (a `mongosh` per sample costs 5
   each: measured). Every interval (default 2 s) it prints one line:
   ISO time, `connections.totalCreated`, `connections.current`,
   database count (excluding `admin`, `config`, `local`), collection
   count, `mem.resident` (MB),
   `wiredTiger.cache["bytes currently in the cache"]` (MB),
   `wiredTiger["data-handle"]["connection data handles currently active"]`.
   `serverStatus()` returns Long values in mongosh 2: wrap every number in
   `Number(…)`. A second loop appends `docker stats --no-stream --format '{{.MemUsage}}' <container>`.
   The script ends when the container is gone or on `TERM`; stop it by
   the pid you started. A final `--summary <outfile>` mode prints maxima
   and the last line. Peak current connections is a 2 s sample, so it is a
   lower bound; say so in the record.

3. **Before run.** On unmodified `origin/master`: fresh container, start
   the sampler, then
   `run-gated.sh 563 bin/check 2>&1 | tee before.log` from `$G/prose-swift`.
   Record from the log: the `Test run with N tests in M suites` line and
   `grep -c 'skipped' before.log` (must be 0 for Mongo-gated suites; quote
   any skip line). Record from the sampler: the maxima, the final
   database/collection counts, and `totalCreated` minus the sampler's 5
   and minus the server's own baseline. If the container is OOM-killed
   (`docker inspect -f '{{.State.OOMKilled}}' mongo-563`), record that as
   the before result and the memory at the last sample; do not raise the
   limit.

4. **Memoize reachability** (`Support/TestDatabase.swift`). Verify with
   one suite: `swift test --skip-build --filter AdminTagsTests` creates
   N + 1 + (drops) connections instead of 2N + 1 (10 tests: 21 before).

5. **`TestDatabases.swift` and `SiteTestDatabase` changes**, then
   `PostViewsTests` (`recreating: true`) and
   `SiteSettingValidationTests` (`empty`). Build.

6. **Add `.testDatabases` to the 66 suites.** Mechanical; then
   `swift format --in-place --recursive app Tests`.

7. **Add `TestDatabasesTests`.** Run it alone, then the three suites from
   Understanding (`--filter AdminPostsTests --filter AdminPagesTests --filter SubscribersTests`)
   on a fresh container: resident growth should be tens of MB, not
   570 MB, and `listDatabases` afterwards shows none of their databases.

8. **Full run, find what breaks.** `run-gated.sh 563 bin/check`. A test
   that fails because an index or collection now survives from the
   previous test is handled in this order: (a) if it asserts on
   `db prepare` output or installs indexes of its own, give its helper
   `recreating: true` with a comment naming the assertion; (b) otherwise
   fix the test's assumption. List every `recreating: true` site in the
   PR body. Do not make `recreating` the default to get green.

9. **After run.** Fresh container, sampler, `bin/check` through the gate,
   same readings as step 3. Then
   `docker exec mongo-563 mongosh --quiet --eval 'db.adminCommand({listDatabases:1,nameOnly:true}).databases.forEach(d=>print(d.name))'`.
   Expected remainder: only `prose_swift_test` (written by `AppTests` and
   `ScopeTests` through `VaporTesting.withApp(configure: configure)`,
   which connects by the app's own `configure` and never passes through
   `SiteTestDatabase`). Any other remaining database is a suite without
   the trait or a helper that bypasses `SiteTestDatabase.withApp`: fix it,
   or name and justify it.

10. **If the after peak is not under about 1 GiB**, find the remaining
    churn before anything else: run the sampler per suite and rank by
    data-handle growth. Do not add `--wiredTigerCacheSizeGB` or the
    `--setParameter` flags to the measured container. If the suite cannot
    get under the line without them, stop and report on the issue with
    the numbers.

11. **PR 1 (prose-swift).** Commit, push `issue-563-mongo-footprint`,
    open the PR against `master`. Body: before/after table, the
    `bin/check` result, the test counts, the skip check, the
    `recreating: true` list, the remainder. Subject is imperative; body
    says it serves M5.

12. **PR 2 (cumulus).** In `$G/cumulus`: write
    `docs/perf/prose-swift-mongo-footprint.md`, tick the ledger line,
    add this plan. Run `run-gated.sh 563 bin/check` in `$G/cumulus` and
    state the result in the PR body (CLAUDE.md requires it for every PR,
    docs included). Open against `master`.

13. **Clean up.** Stop the sampler by pid, `docker rm -f mongo-563`.
    Remove the worktrees only after both PRs merge.

## Test Strategy

prose-swift idioms: Swift Testing, real MongoDB, suites gated by
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`
and skipping cleanly without it. Never a mocked driver.

New suite `TestDatabasesTests` ("Test database lifecycle", `.serialized`,
Mongo-gated, **without** `.testDatabases`: it drives its own
`TestDatabases()` instance and cleans up after itself). Each case uses a
database name of its own (`prose_swift_tdb_<case>_test` through
`SiteTestDatabase.url(named:)`), so no other suite shares it:

- `firstUseDropsLeftovers` — through `db.mongo`, insert a document into a
  collection and create a stray index; `begin` the name; the database's
  `listCollections()` is empty.
- `secondUseKeepsWhatTheFirstMade` — `begin` twice in one scope with a
  document inserted in between; the document survives the second `begin`
  (the first-use drop runs once).
- `endDropsTheDatabase` — `begin` in scope A, insert, `end(A)`; a fresh
  connection sees no collections.
- `sharedDatabaseOutlivesTheFirstScope` — `begin` in A and B, `end(A)`;
  the document is still there; `end(B)`; it is gone.
- `reuseAfterEndStartsClean` — `begin`, `end`, `begin` again; works and is
  empty.
- `emptyingKeepsIndexes` — `SiteTestDatabase.withApp(database:dropping: [Tag.self])`
  twice; in the first body run `App db prepare` and insert a `Tag`; in the
  second body `Tag.count == 0` and `db prepare --check` prints
  `nothing to do` (the spelling `PostViewsTests.indexes()` already pins).
- `recreatingDropsIndexes` — same, second call with `recreating: true`;
  `db prepare --check` no longer prints `nothing to do`.
- `everyMongoSuiteIsScoped` — reads `Tests/AppTests/*.swift` beside
  `#filePath` (the repo's existing source-reading idiom) and expects
  every file that contains `TestDatabase.isReachable()` to contain
  `.testDatabases`, excluding this file by name. Its failure message names
  the file and says "add `.testDatabases` to the `@Suite`". This is the
  pin that catches a suite a sibling session adds after this lands. Not
  Mongo-gated; put it in a second, ungated suite in the same file.

Probed while planning (Swift 6.4 on macOS, a scratch package): a
non-recursive `SuiteTrait & TestScoping` has `provideScope` called once
per suite (`test.isSuite == true`, `testCase == nil`); a `@TaskLocal`
bound there is visible in every test of the suite, in parameterized
cases and in nested suites; a suite skipped by `.enabled` gets no scope;
a suite without the trait sees `nil`; a `Task`-backed static evaluates
once. Not probed on 6.2/Linux: prose-swift's tests are not built there
(its image builds the `App` target only).

Existing tests that change, and why that is not a regression:

- `PostViewsTests` gains `recreating: true`: it keeps exactly the setup
  it has today.
- `SiteSettingValidationTests.defaultsValidate` empties instead of drops:
  its assertions are about documents.
- 66 `@Suite` declarations gain a trait that only adds a drop after the
  suite.
- No assertion is weakened or deleted. If step 8 finds a test whose
  assertion must change, say which and why in the PR body.

**Test count.** Acceptance line 3 says "same test count as before". The
before count is what step 3 records (1,301 `@Test` declarations in 113
suites on `9efdba1`; the run line counts differently, quote the run
line). After = before + the cases of the two new suites, and nothing
else. State both numbers and the difference; zero skipped in both logs.

No reachability-memo test: counting server connections from inside a
parallel run is racy. Step 4's single-suite reading and the after run's
`totalCreated` are its proof.

cumulus PR 2 changes no code and no test; `bin/check` there is the
standing gate only. The generator is untouched, so
`CUMULUS_GENERATOR_BUILD=1` is not needed.

## Non-Goals

- **No cumulus source change.** No pool-size option on
  `DatabaseConfiguration`, no shared-connection seam for test apps, no
  collection-drop or bulk-delete API on the ODM, no change to
  `CumulusTesting.TestDatabase` (cumulus's own suite is a different
  footprint; file a follow-up if someone measures it).
- **No WiredTiger cache bound** anywhere, and no `--setParameter` flags
  on the measured container. The flags appear once, in the perf record,
  as an optional mitigation for branches that have not rebased.
- **Do not rename `dropping:`** at the 28 call sites, even though the
  models are now emptied. `Tests/AppTests/Support/*TestDatabase.swift`
  are edited by every port session (each adds models to those lists), and
  a rename would conflict with all of them. The doc comment carries the
  meaning. Suggest a follow-up issue to rename it to `emptying:` once the
  M5 port sessions have landed.
- **Do not share one `Application` or one connection across tests.** One
  app per test is how the suites isolate state; connections are not the
  memory cause.
- **Do not skip the per-test `App db prepare`.** With indexes in place it
  is 24 `listIndexes` calls; caching it per database is an optimisation
  nobody has measured a need for.
- **Do not merge or rename the 68 per-suite databases**, and do not
  change `.serialized` on any suite.
- **Do not route `AppTests`/`ScopeTests` through `SiteTestDatabase`** to
  eliminate the `prose_swift_test` remainder; name it in the record.
- **Do not change `bin/check`** in either repo (no cleanup step, no
  `mongosh` dependency on the host), and do not change
  `.m5-gate/run-gated.sh` or the number of gate slots; the coordinator
  decides that once the after figure is known.
- **Do not edit `README.md`** in prose-swift.

## Risks

- **The after peak is a prediction.** 500–650 MB from a per-table cost
  measured on an emulation; real suites also hold data and the
  `recreating: true` suites still churn. If more suites than
  `PostViewsTests` need `recreating`, the margin shrinks. Step 10 says
  what to do; it does not include moving the goalposts.
- **Tests that silently relied on a fresh collection.** Only
  `PostViewsTests` was found by reading (`app.cumulus.models =` appears in
  no other test; no other test asserts on `prepare` output), but 1,300
  tests were not run against the change. Likely shapes: a unique index
  that now exists where a helper never prepared one (only if two helpers
  share a database name with different setups), or documents in a
  collection a helper does not list (unchanged from today: unlisted
  collections were never dropped either).
- **Stale state on a long-lived server.** The shared `cumulus-test-mongo`
  on 27017 holds databases from earlier runs. The first-use drop handles
  it; a run interrupted before its suites end leaves its databases until
  the next run with the same suffix. That is the only leftover path;
  write it in the record.
- **Two processes on one database name** (two sessions with the same
  `CUMULUS_TEST_MONGO_URL`) now drop each other's whole database rather
  than each other's collections. Already unsupported; the suffix rule in
  `SiteTestDatabase.url(named:)` is the isolation. Unchanged, but the
  failure is louder.
- **Drop/begin race inside one process.** Two suites share a name; one
  ends as the other begins. The registry must make `begin` wait for an
  in-flight end-drop (actor reentrancy makes a naive version wrong).
  `sharedDatabaseOutlivesTheFirstScope` and `reuseAfterEndStartsClean`
  cover the sequential shapes only; reason about the interleaving in the
  code comment.
- **Sibling sessions.** After this merges, a sibling branch that adds a
  Mongo suite fails `everyMongoSuiteIsScoped` on rebase (one-line fix,
  message says so), and its new helpers get emptying instead of dropping
  without any edit. Announce both in the PR body. The 66 one-line `@Suite`
  edits can conflict with a sibling that edits the same attribute line;
  rare, trivial.
- **`MongoKitten` member calls without importing it.** `db.mongo.drop()`,
  `listCollections()` and `deleteAll(where: [:])` are called from files
  that import only `CumulusData`; `db.mongo[…].drop()` and `.updateOne`
  already compile that way in this test target, the others were not
  compiled while planning. If one needs the import, check whether
  `AppTests` may import MongoKitten (it is not a declared dependency of
  the target) before adding it; prefer a spelling that needs none.
- **Before run may not finish.** A 6 GiB container can be OOM-killed by
  the unfixed suite on a busy VM; step 3 says how to record that.
- **Measurement cost.** Two full gated runs of prose-swift plus one of
  cumulus on a queue with two slots.

## Complexity Assessment

medium — the code is one small actor, one trait and a changed default in
a single helper, but it alters the setup of about 1,300 tests that could
not be run while planning, needs two full measured gate runs, and lands
across two repositories while other sessions edit the same helper files.

## Amendment: review fixes (owner-approved 2026-12-17)

From the review on prose-swift#66 (https://github.com/nwwatson/prose-swift/pull/66#issuecomment-7825835941). Both changes land in prose-swift's test support:

1. **Duplicate-database-name hang.** In `Tests/AppTests/Support/TestDatabases.swift`, `begin` loops `while let pending = ending[name] { await pending.value }`. Awaiting a finished task does not suspend, so the loop never ends. `begin` must clear (or re-check by identity) the entry it awaited, so a suite beginning while another's end is in flight waits once and proceeds. Add a test that calls `begin` for a name whose `end` is in flight and completes.
2. **Per-suite trait guard.** `TestDatabasesTests`' pin test checks files, not suites. Make it check each `@Suite` declaration that uses a Mongo test database carries `.testDatabases`, so a file with two suites and one trait fails, and a mention in a comment does not count.

The 1 GiB result stands as the perf doc reads it (owner-accepted 2026-12-17); no perf-doc change is required beyond that note.
