# Issue #358: Test: two tests hard-code the cumulus_test database name, and the refused-host timing test fails under load

## Understanding

A test-only chore with two defects, both of which make `bin/check` fail for
reasons unrelated to the change under test.

**1. Two tests compare against the literal `"cumulus_test"`.** They connect
to `TestDatabase.url` (which reads `CUMULUS_TEST_MONGO_URL`) and then expect
the driver's database name to be the default's name:

- `Tests/CumulusDataTests/DatabaseTests.swift:64`, in
  `requestSeesTheConnectedDatabase`.
- `Tests/CumulusFixturesTests/FixtureAppTests.swift:125`, in
  `connectsWhenTheTestServerIsReachable`.

Both must compare against the database the URL names.

**2. `DatabaseTests.refusedHostFailsFast` bounds wall-clock time at 5 s.**
The plan drops the wall-clock bound and asserts on the failure's reason
instead (decision and evidence below).

### What was measured while planning

All of it on a scratch copy of this checkout (`git archive HEAD` plus an
APFS clone of `.build`), macOS, Swift 6.4, MongoKitten 7.16.3, a local
`mongo:8` on 27017. The machine's load average was 50 to 108 during these
runs, because other sessions were building.

*The name defect is exactly those two tests.* A whole `swift test
--skip-build` with
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_plan358`
failed with two issues and no others: the two lines above. Every other
occurrence of `cumulus_test` was read and is correct as it stands:

| Place | Verdict |
|---|---|
| `Sources/CumulusTesting/TestDatabase.swift:23` | The documented default. Correct. |
| `Tests/CumulusDataTests/DatabaseURLTests.swift:46,49` | A pure resolution table. It passes its own `variables` dictionary and never reads the process environment. Correct. |
| `Tests/CumulusQueueTests/QueueTestSupport.swift:41`, `Tests/CumulusMailTests/MailTestSupport.swift:229` | Scratch names `cumulus_test_queue_<12 hex>` and `cumulus_test_mail_<12 hex>`, on the host taken from `TestDatabase.url`. Unique per case, so they do not collide across sessions. Correct. |
| `Tests/CumulusCLITests/GeneratorTestSupport.swift` and its callers | Derive the generated app's database from `TestDatabase.url`'s host. Only run under `CUMULUS_GENERATOR_BUILD=1`. Correct. |
| `.github/workflows/ci.yml:38`, `Sources/cumulus/AppTemplate/.github/workflows/ci.yml:37` | Set the variable; they do not assert on the name. Correct. |
| `bin/check` | Does not mention the database. Correct. |

`git grep '"cumulus_test"' Tests` prints only the two defect lines today,
and will print nothing after this change.

*The timing failure is not the connect, and not machine load as such.* A
probe test with a capturing log handler timed the same refused connect
(`mongodb://u:s3cret@localhost:1/x`):

| Run | Elapsed around `Database.connect` |
|---|---|
| Alone (`--filter` on the probe), load average about 100 | 0.009 s, then 0.002 s |
| Alone, with every cooperative-pool thread blocked for 3 s by the probe | 3.002 s |
| Inside the whole `CumulusDataTests` run | 0.22 s for one case, 19.2 s for another |
| Unroutable host `10.255.255.1`, alone, for comparison | 10.00 s, reason `Connect timeout (10 s)` |

In the slow runs the driver logged "Creating new connection" within 4 ms
and the failure line only when the test resumed. The kernel refuses in
milliseconds; the test then waits for a thread to resume on.

The threads are held by this test target's own tests.
`CompileFailTests.swiftc` (`Tests/CumulusDataTests/CompileFailTests.swift:322`)
runs `swiftc` and blocks on `exited.wait()` and `process.waitUntilExit()`
from inside `@Test` functions. `CompileFailTests` and
`PublicTypeNameTests` have about 30 such tests, Swift Testing starts them
in parallel, and the pool has one thread per core (10 here). So every
async test in `CumulusDataTests` stalls until the compilers finish: in
the measured run, most `Database lifecycle` tests reported "passed after
21.082 seconds" and the `PublicTypeNameTests` cases 24.9 s. Machine load
makes `swiftc` slower, which is why the stall grew to 26.8 s on the
issue's PRs. On the plain baseline run the unchanged
`refusedHostFailsFast` took 15.4 s as a test and still passed, so in that
run the stall must have fallen outside its clock (an inference from the
two durations, not a separate measurement).

**Consequence for the fix.** The stall has no upper limit: it lasts as
long as 30 compiler runs take on a loaded machine. So no wall-clock bound
in this target is safe, including one "well below 30 s" (26.8 s was
already observed). The issue's first suggestion is therefore rejected and
its second is taken.

**A correction to the issue's wording.** There is no 30 s driver timeout
on the boot connect path. `Database.connect` makes one attempt
(`MongoCluster(connectingTo:)` calls `_getConnection()` once). The slow
outcome on that path is NIO's 10 s connect timeout for an unroutable
host, whose reason reads `Connect timeout (10 s)`. The 30 s figure is the
driver's query timeout, which does not apply here. The test should prove
"refused surfaces as a refusal, not as a timeout".

### The decision: assert on the reason, not the clock

`refusedHostFailsFast` keeps its name, title, and its existing
assertions (`.unreachable`, redacted URL present, `s3cret` absent). The
clock goes. Two assertions on the `.unreachable` reason replace it:

- the reason contains `Connection refused`;
- the reason does not contain `timeout`, compared case-insensitively.

Why this proves the property: the reason is the driver's description of
what ended the attempt. "Connection refused" is the kernel's answer to
the TCP connect (`ECONNREFUSED`); it cannot be produced by waiting out a
timer. The timer path produces `Connect timeout (10 s)`, which fails both
assertions. So the test still distinguishes "failed at once" from
"waited for a timeout", and it does so from the cause instead of from a
duration that the test process cannot measure reliably.

The measured reason on macOS, for reference (do not pin the whole
string):

```
Connection errors: SingleConnectionFailure(target: [IPv6]localhost/::1:1, error: connection reset (error set): Connection refused) (errno: 61)), SingleConnectionFailure(target: [IPv4]localhost/127.0.0.1:1, error: connection reset (error set): Connection refused) (errno: 61))
```

The words `Connection refused` come from `strerror` (swift-nio
`Sources/NIOCore/IO.swift`, `reasonForError`), so Linux prints the same
words with errno 111. That was read in the source, not run on Linux; see
Risks.

What this gives up, stated plainly: a future retry loop with back-off
that ends in a refusal would no longer be caught by this test. Nothing in
the framework or the pinned driver does that today, and a timing test
that could catch it has to run alone in its own process (see Non-Goals
for why that is not added here).

This approach was run on the scratch copy: with both name fixes and the
new assertions, `swift test --skip-build` exited 0 against
`cumulus_test_plan358` (the refused-host test took 8.05 s in that run,
which the old 5 s bound could have failed, and passed), and so did the
soak step (`CUMULUS_QUEUE_SOAK=1 swift test --skip-build --filter
QueueSoakTests`). The two edited suites also passed with the variable
unset. `swift format lint --strict` was clean on both files.

## Milestone

M3 (PRD §5: jobs, mail, subscribers). The need is the gate, not a Prose
feature: CI is disabled and `bin/check` gates every merge to `master`
(CLAUDE.md § Workflow). It failed on PRs #341, #343, #356 and #357, all
M3 work, for these two reasons. The remaining M3 port issues (#310,
#312, #313) run through the same gate with several sessions sharing one
MongoDB server.

## ADR Coverage

No new API surface. The change is confined to two test files and the M3
ledger. It uses `DatabaseURL.settings(from:)`, which is already
`package`, and adds nothing to `CumulusTesting`.

## Files to Touch

- `Tests/CumulusDataTests/DatabaseTests.swift` — in
  `requestSeesTheConnectedDatabase`, compare `req.db.mongo.name` with the
  database named by `TestDatabase.url`; in `refusedHostFailsFast`, remove
  the `ContinuousClock` measurement and the `elapsed < .seconds(5)`
  expectation, bind the `.unreachable` reason, add the two reason
  assertions, and replace the "cannot flake" comment.
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — in
  `connectsWhenTheTestServerIsReachable`, compare
  `app.cumulus.database.current?.mongo.name` with the database named by
  `TestDatabase.url`.
- `docs/issues/m3/README.md` — add a ticked box for #358 under
  "Progress — suggested order of work" (CLAUDE.md: a follow-up filed
  against the milestone gets a box, ticked in the PR that completes it).

No file under `Sources/` changes.

## Order of Operations

1. **Name check in `DatabaseTests.swift`.** Replace line 64 with:

   ```swift
   let named = try DatabaseURL.settings(from: TestDatabase.url).targetDatabase
   #expect(req.db.mongo.name == named)
   ```

   `DatabaseURL` is `package` in `CumulusData`, which this file already
   imports with `@testable`. `settings(from:)` throws
   `DatabaseError.invalidURL` when the URL names no database, so `named`
   is never nil in a passing run. This is the framework's own parser, the
   one `Database.connect` uses; do not hand-parse the URL with
   `URLComponents`.

2. **Name check in `FixtureAppTests.swift`.** Replace line 125 the same
   way:

   ```swift
   let named = try DatabaseURL.settings(from: TestDatabase.url).targetDatabase
   #expect(app.cumulus.database.current?.mongo.name == named)
   ```

   The file already imports `CumulusData` and `CumulusTesting`; `package`
   access reaches it because the test target is in the same package. The
   closure passed to `withApp` is already `async throws`.

3. **`refusedHostFailsFast`.** Keep the function name and the `@Test`
   title. The body becomes:

   ```swift
   let error = await #expect(throws: DatabaseError.self) {
       try await Database.connect(
           to: "mongodb://u:s3cret@localhost:1/x", logger: Logger(label: "test"))
   }

   guard case .unreachable(_, let reason) = error else {
       Issue.record("expected .unreachable, got \(String(describing: error))")
       return
   }
   #expect(error?.description.contains("localhost:1/x") == true)
   #expect(error?.description.contains("s3cret") == false)
   #expect(reason.contains("Connection refused"))
   #expect(!reason.localizedCaseInsensitiveContains("timeout"))
   ```

   Above the two new expectations, write a short comment that says: the
   reason proves the attempt ended on the kernel's refusal and not on
   NIO's 10 s connect timeout (whose reason is `Connect timeout (10 s)`);
   no clock is read because this target's compile-fail tests block the
   cooperative pool, so elapsed time here measures them (#358). Delete
   the old "Observed 0.01 s; the bound is generous so the assertion
   cannot flake" comment.

4. **Ledger.** In `docs/issues/m3/README.md`, add after the #322 line:

   ```
   - [x] #358 — Test: two tests hard-coded the `cumulus_test` database name, and the refused-host test's 5 s wall-clock bound failed under load (asserts on the refusal reason instead; found on the gates of #341, #343, #356 and #357)
   ```

5. **Verify.** Run the checks in Test Strategy, in that order.

## Test Strategy

No new suite or case; three existing cases change. None of the changes
is a regression: the two name checks assert the same fact for the
default URL and a true fact for any other, and the refused-host case
keeps every assertion except the clock.

Changed cases:

- `@Suite("Database lifecycle")` / `requestSeesTheConnectedDatabase`
  ("a request sees the connected database").
- `@Suite("Fixture app")` / `connectsWhenTheTestServerIsReachable`
  ("configure connects when the test server is reachable").
- `@Suite("Database lifecycle")` / `refusedHostFailsFast` ("a refused
  host fails fast with the redacted URL").

The first two are real-MongoDB tests and keep their
`.enabled(...) { await TestDatabase.isReachable() }` gate. The third
needs no server.

Checks, with MongoDB running:

1. `git grep '"cumulus_test"' Tests` prints nothing.
2. `swift build --build-tests`, then
   `swift test --skip-build --filter 'DatabaseTests|FixtureAppTests'`
   twice: once with `CUMULUS_TEST_MONGO_URL` unset, once with
   `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_x`.
   Both pass.
3. One mutant by hand, then revert: change the refused-host URL to
   `mongodb://10.255.255.1:27017/x`. The case must fail. On the planning
   machine it fails on both new expectations after about 10 s (reason
   `Connect timeout (10 s)`); a network that answers "no route" at once
   fails the first expectation only. Either way this shows the reason
   assertions tell a refusal from anything else.
4. `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_x bin/check`
   prints `Gate passed.` State this result in the PR body. Use a suffix
   of your own if another session may be using `cumulus_test_x`.
5. `bin/check` with the variable unset also passes (the default name
   still works).
6. Afterwards, drop the database the gate created:
   `mongosh --quiet mongodb://localhost:27017/cumulus_test_x --eval 'db.dropDatabase()'`.
   Do not drop `cumulus_test` or any `cumulus_test_queue_*` or
   `cumulus_test_mail_*` database; other sessions may be using them.

No golden file changes. No generator change, so
`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` is not
required.

## Non-Goals

- **Do not move `CompileFailTests.swiftc` off the cooperative pool.** It
  is the root cause of the stall and worth fixing, but it changes how
  about 30 tests in two suites run and is not needed for these
  acceptance criteria. File it as a follow-up: "Test: `CompileFailTests`
  and `PublicTypeNameTests` block the cooperative pool while `swiftc`
  runs, stalling every async test in `CumulusDataTests` for 15 to 25 s".
  Add its unticked box to the M3 ledger if it is filed in this PR.
- **Do not replace the 5 s bound with a larger one** (20 s, 60 s). The
  stall is unbounded; see Understanding.
- **Do not add an opt-in timing suite or a new `bin/check` step.** A
  refused connect measured 0.009 s alone at load 100, so such a suite
  would pass, but it needs an environment gate, a new `--filter` in
  `bin/check`, and matching edits to the gate's header comment and
  `.github/workflows/ci.yml`. That is more machinery than this chore
  warrants. Revisit only if boot ever gains a retry loop.
- **Do not add `TestDatabase.name` or any helper to `CumulusTesting`.**
  Two call sites do not justify it, and `CumulusTesting` is a product
  apps link.
- **Do not pin the whole reason string, the errno, or the driver's debug
  log lines.** They differ by platform (errno 61 on macOS, 111 on Linux)
  and by driver version.
- **Do not change `TestDatabase.url`'s default, `DatabaseURLTests`, the
  queue and mail scratch-name helpers, either `ci.yml`, CLAUDE.md, or
  the doc comments in `TestDatabase.swift`, `Database.swift` and
  `DatabaseError.swift`.** Their timing statements (0.01 s refused, 10 s
  unroutable) were re-measured and still hold.
- **Do not touch prose-swift.** Its per-suite database names are
  prose-swift#20.
- **Do not rename `refusedHostFailsFast`.** The issue's criteria name
  it.

## Risks

- **Linux wording is read, not run.** `Connection refused` comes from
  `strerror(ECONNREFUSED)` through swift-nio's `reasonForError`, which is
  the same code on Linux, and glibc uses the same words. CI is disabled,
  so nothing checks this automatically. If a `swift:6.2-noble` container
  is already built for other work, run
  `swift test --filter DatabaseTests/refusedHostFailsFast` in it (the
  case needs no MongoDB). Otherwise say in the PR body that the Linux
  wording was not run.
- **Hosts without IPv6 loopback.** `localhost` then resolves to
  `127.0.0.1` only and the reason has one `SingleConnectionFailure`. The
  assertion uses `contains`, so it still holds.
- **A driver or NIO upgrade may reword the reason.** The test would then
  fail loudly on a dependency bump, with the new reason printed by
  `#expect`. That is an acceptable signal, and the fix is one string.
- **`cumulus_test_x` may be in use by another session** on the shared
  server. Pick a unique suffix for the verification run.
- **The stall remains.** Async tests in `CumulusDataTests` will still
  take 15 to 25 s each under load until the follow-up lands. Nothing in
  the target bounds wall-clock time after this change (`git grep -n
  'ContinuousClock' Tests/CumulusDataTests` prints nothing afterwards),
  so the stall no longer fails the gate.

## Complexity Assessment

low — three assertions in two test files and one ledger line, with the
replacement already run green on a scratch copy against a non-default
database name.
