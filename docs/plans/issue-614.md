# Issue #614: Chore: the gate passes when MongoDB is unreachable (every Mongo suite skips; found re-gating #470)

## Understanding

Every Mongo-touching suite carries
`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }`
(50 uses across `Tests/`, all through `Sources/CumulusTesting/TestDatabase.swift`).
A skipped suite is not a failure, so `swift test` exits 0 with no ODM or
queue test run. That is right for a contributor without Mongo and wrong for
the merge gate. The issue asks the gate scripts, and only them, to treat an
unreachable Mongo as a failure: fast, before anything is built, and again
from the test output in case Mongo dies after the first check.

Three things in the issue do not match the code. The plan is written
against the code.

1. **`bin/check-docker` is not the Linux gate.** It is the Docker deploy
   proof (#119): it runs no `swift test`, brings up its own compose Mongo,
   and stops that Mongo on purpose to assert `/up` answers 503
   (`bin/check-docker` line 255). There is nothing in it to fix. The script
   that runs the tests in a Linux container, and the one #470's false green
   came from, is **`bin/linux-check`** (#564). Every acceptance criterion
   that names `bin/check-docker` is planned against `bin/linux-check`.
   `bin/check-docker` is not touched.
2. **The flag is read by the scripts, not by Swift.** The acceptance
   criteria say `TestDatabase` behaviour is unchanged "apart from
   documenting the flag". So `isReachable()` keeps returning `false` and
   suites keep skipping under any environment. The scripts decide what a
   skip means. `CUMULUS_TEST_REQUIRE_MONGO=1 swift test` by hand therefore
   changes nothing; the doc comment says so.
3. **The flag needs an off value.** The issue calls it opt-in and says the
   scripts set it. Two existing callers need a full gate run that does not
   require Mongo: `bin/setup` (it runs `bin/check` to verify a new machine
   and already warns that integration tests will skip without Mongo), and
   `Tests/CumulusCLITests/GateScriptTests.swift` (it runs the real
   `bin/check` with a stub `swift` inside `swift test`, which must keep
   passing on a machine without Mongo). So: the scripts default
   `CUMULUS_TEST_REQUIRE_MONGO` to `1`; the value `0` turns the requirement
   off and the script says so in its last line. Any other value means
   required.

### Chosen design

Two checks, both in bash, both only when the requirement is on.

- **Early probe (fast, weak).** Parse host and port out of
  `CUMULUS_TEST_MONGO_URL` and open a TCP connection with bash's
  `/dev/tcp`, with a 5-second watchdog. In `bin/check` it runs right after
  the docs-only decision and before lint. In `bin/linux-check` it runs
  inside the container, first thing, before the build, so it sees the same
  network the tests will. A refusing URL fails in under a second.
- **Output check (authoritative).** The test step's output goes through
  `tee` to a file. After the step, any line matching
  `MongoDB unreachable (at |\()CUMULUS_TEST_MONGO_URL` fails the run and
  names the URL. This catches what a TCP probe cannot: a port that accepts
  connections but is not a working Mongo, and a Mongo that died between the
  probe and the test step (the #470 case: it was killed during the build).

Why not make `TestDatabase` fail under the flag: `CumulusTesting` is kept
free of `Testing` (its doc comment says why), so the only loud failure
available there is `fatalError`, and `isReachable()` is not throwing, so a
throwing version means editing 50 call sites. The acceptance criteria also
ask for the output check by name. The script design changes no Swift
behaviour and forces no rebuild semantics on the parallel sessions.

Why the regex has two spellings: prose-swift has its own `TestDatabase`
and skips with `"MongoDB unreachable (CUMULUS_TEST_MONGO_URL)"`.
`bin/linux-check --app` runs prose-swift's tests, so its output check must
match both. A bare `MongoDB unreachable` is not usable: a cumulus test's
display name begins "with MongoDB unreachable the worker logs…" and is
printed on every run.

The pattern also matches the `CumulusFixtures` notice
(`"MongoDB unreachable at CUMULUS_TEST_MONGO_URL; booting without a database"`,
`Sources/CumulusFixtures/CumulusFixtures.swift` line 28). That is wanted:
it is only logged when the fixture app could not connect.

Probed on 2026-12-18 (macOS `/bin/bash` 3.2.57 and `swift:6.4-noble`, bash
5.2): the shell block in "Order of Operations" step 1 runs unchanged in
both under `set -euo pipefail`. `127.0.0.1:1` and
`host.docker.internal:1` are refused in 0 s; an unroutable address gives
up at 5 s; `localhost:27017` and `host.docker.internal:27017` connect.
The real skip lines look like
`➜ Suite "updateAll and batches traps" skipped: "MongoDB unreachable at CUMULUS_TEST_MONGO_URL"`.

## Milestone

M5 (#22). The need: every M5 port merges on `bin/check` (CI is disabled),
and on 2026-12-18 `bin/linux-check` reported green for #470 with every
Mongo suite skipped after the Docker VM killed two Mongo containers.

## ADR Coverage

No new API surface. The change is to the repo's own gate scripts, their
tests and their docs. No app-developer-facing type, function or generated
file changes.

## Files to Touch

- `bin/check` — default `CUMULUS_TEST_REQUIRE_MONGO` to `1`; add the shared
  "mongo gate" shell block; on the full gate, probe before lint and check
  the output of the test step and of the soak step; say in the last line
  when the requirement was off; update the header comment (line 14-15
  "without MongoDB the suite skips itself" is no longer true for the gate).
- `bin/linux-check` — pass `CUMULUS_TEST_REQUIRE_MONGO` (default `1`) into
  the container; put the same shell block in the in-container `RUN`
  script; probe before the build; `tee` the test command and check its
  output; rewrite the header's knob note (lines 44-47, "Mongo suites skip
  themselves when it is unreachable").
- `bin/setup` — run the gate with `CUMULUS_TEST_REQUIRE_MONGO=0`, with a
  comment: setup verifies a machine and already warns when Mongo is
  missing; it is not the merge gate.
- `Tests/CumulusCLITests/GateScriptTests.swift` — the fixture runs with
  the requirement off by default (so existing cases are unchanged and pass
  without Mongo); new cases for the failure paths; a pin that the shell
  block is identical in the two scripts.
- `Sources/CumulusTesting/TestDatabase.swift` — doc comment only: name the
  flag and say the scripts enforce it, not this type.
- `CLAUDE.md` — Testing bullet: the gate requires Mongo.
- `.claude/commands/preflight.md` (line 17-18),
  `.claude/agents/issue-implementer.md` (line 36-37),
  `.claude/commands/implement-issue.md` (line 100) — each tells the reader
  to "note Mongo suites that skipped because MongoDB isn't running". After
  this change a gate run with skipped Mongo suites fails. Reword each to
  one clause: the gate fails when MongoDB is unreachable; a run made with
  `CUMULUS_TEST_REQUIRE_MONGO=0` must be reported as such.
- `docs/issues/m5/README.md` — tick the `#614` line (line 471 today; find
  it by text, the file is edited by many parallel PRs).

Not touched: `bin/check-docker`, `Sources/cumulus/AppTemplate/bin/check`
(the generated app's gate), `.github/workflows/ci.yml`, any test's
`.enabled` trait.

### prose-swift (separate repo, separate PR, not part of this change)

prose-swift has the same hole in its own gate.
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift/bin/check`
(`origin/master` 37de3cc) is lint, build, `swift test --skip-build` with
no Mongo check, and its tests use their own
`Tests/AppTests/Support/TestDatabase.swift` (not
`CumulusTesting.TestDatabase`, which is a target, not a product) with the
skip string `"MongoDB unreachable (CUMULUS_TEST_MONGO_URL)"` on about 100
suites. Its `CLAUDE.md` asks for "`bin/check` (with MongoDB up…)" but
nothing enforces it.

- Its **Linux** run is `bin/linux-check --app <dir>` from cumulus, so this
  issue's `bin/linux-check` change covers it with no prose-swift change.
- Its **macOS** gate needs a small prose-swift PR: copy the same shell
  block into prose-swift's `bin/check`, probe before lint, `tee` and check
  the test step, default URL `mongodb://localhost:27017/prose_swift_test`,
  and one sentence in its `CLAUDE.md`. Its `bin/setup` already says
  "bin/check will fail at its test step without one", so setup needs no
  opt-out there. File it as a follow-up issue from this PR; do not edit
  prose-swift from this worktree.

## Order of Operations

1. **Add the shell block to `bin/check`**, at top level after the
   `docs_only` function and before `if docs_only; then`. Use this text
   exactly, markers included (it was run in both shells; step 6 pins that
   the two copies stay identical):

   ```bash
   # >>> mongo gate (#614): identical in bin/check and bin/linux-check; GateScriptTests pins it
   MONGO_SKIP_PATTERN='MongoDB unreachable (at |\()CUMULUS_TEST_MONGO_URL'
   mongo_shown() { # <url> with any credentials replaced
     printf '%s' "$1" | sed -E 's#://[^@/]*@#://***@#'
   }
   mongo_endpoint() { # <url>; sets MONGO_HOST and MONGO_PORT, 1 when there is no single host:port to try
     local rest="$1"
     case "$rest" in
       mongodb://*) rest="${rest#mongodb://}" ;;
       *) return 1 ;;
     esac
     rest="${rest%%[/?]*}"
     rest="${rest##*@}"
     rest="${rest%%,*}"
     case "$rest" in
       \[*\]:*)
         MONGO_HOST="${rest%%\]*}"
         MONGO_HOST="${MONGO_HOST#\[}"
         MONGO_PORT="${rest##*\]:}"
         ;;
       \[*\])
         MONGO_HOST="${rest#\[}"
         MONGO_HOST="${MONGO_HOST%\]}"
         MONGO_PORT=27017
         ;;
       *:*)
         MONGO_HOST="${rest%:*}"
         MONGO_PORT="${rest##*:}"
         ;;
       *)
         MONGO_HOST="$rest"
         MONGO_PORT=27017
         ;;
     esac
     case "$MONGO_PORT" in
       '' | *[!0-9]*) return 1 ;;
     esac
     [ -n "$MONGO_HOST" ]
   }
   mongo_tcp_open() { # <host> <port>; gives up after 5 s (no timeout(1) on macOS)
     (exec 3<>"/dev/tcp/$1/$2") 2>/dev/null &
     local pid=$! ticks=0
     while kill -0 "$pid" 2>/dev/null; do
       if [ "$ticks" -ge 50 ]; then
         kill -KILL "$pid" 2>/dev/null || true # TERM may be ignored, inherited from the caller
         wait "$pid" 2>/dev/null || true
         return 1
       fi
       sleep 0.1
       ticks=$((ticks + 1))
     done
     wait "$pid"
   }
   mongo_listening() { # <url>; 1 when nothing accepts a TCP connection there
     if ! mongo_endpoint "$1"; then
       echo "note: $(mongo_shown "$1") has no single host:port to probe; the test output check still applies."
       return 0
     fi
     if mongo_tcp_open "$MONGO_HOST" "$MONGO_PORT"; then
       echo "MongoDB is listening at $(mongo_shown "$1")."
       return 0
     fi
     echo "error: MongoDB is unreachable at $(mongo_shown "$1"): nothing accepts a connection on $MONGO_HOST port $MONGO_PORT." >&2
     echo "hint: start MongoDB there, or set CUMULUS_TEST_REQUIRE_MONGO=0 for a run that is not a gate run." >&2
     return 1
   }
   mongo_skips() { # <test output file> <url>; 1 when a Mongo suite skipped or ran without a database
     local count
     count="$(grep -Ec "$MONGO_SKIP_PATTERN" "$1" || true)"
     [ "${count:-0}" -gt 0 ] || return 0
     echo "error: $count line(s) of the test output say MongoDB was unreachable at $(mongo_shown "$2"); the gate does not pass on skipped Mongo suites:" >&2
     grep -E "$MONGO_SKIP_PATTERN" "$1" | head -n 5 >&2 || true
     echo "hint: start MongoDB there and rerun, or set CUMULUS_TEST_REQUIRE_MONGO=0 for a run that is not a gate run." >&2
     return 1
   }
   # <<< mongo gate
   ```

2. **Wire it into `bin/check`'s full gate.** All of this sits after the
   fast path's `exit 0`, so the fast path never probes.
   - After `echo "== full gate: $gate_reason =="`: set
     `require_mongo="${CUMULUS_TEST_REQUIRE_MONGO:-1}"` and
     `mongo_url="${CUMULUS_TEST_MONGO_URL:-mongodb://localhost:27017/cumulus_test}"`
     (the same default as `TestDatabase.url`). Print a
     `== MongoDB (#614) ==` header. If `require_mongo` is `0`, print
     `skipped: CUMULUS_TEST_REQUIRE_MONGO=0 (not a gate run; Mongo suites may skip)`.
     Otherwise `mongo_listening "$mongo_url" || exit 1`, then create the
     log with `mktemp "${TMPDIR:-/tmp}/cumulus-gate.XXXXXX"` and remove it
     in an `EXIT` trap.
   - Test step: when required, run
     `swift test --skip-build 2>&1 | tee "$gate_log"` then
     `mongo_skips "$gate_log" "$mongo_url" || exit 1`; when not required,
     run the command exactly as today (no pipe). `pipefail` is already on,
     so a failing `swift test` still stops the script before the check.
   - Soak step: the same treatment for
     `CUMULUS_QUEUE_SOAK=1 swift test --skip-build --filter QueueSoakTests`
     (`QueueSoakTests` carries the same Mongo trait). `CUMULUS_SKIP_SOAK=1`
     is unchanged.
   - Last line: `Gate passed.` when required; when not,
     `Gate passed (MongoDB not required: CUMULUS_TEST_REQUIRE_MONGO=0; Mongo suites may have skipped).`
   - The four `swift` invocations and their arguments must not change;
     `GateScriptTests.fullGateCalls` pins them.
   - Header comment: replace "without MongoDB the suite skips itself" and
     add a short paragraph on the Mongo requirement, the two checks, the
     `0` value, and that it is local only like the fast path (ci.yml has
     no equivalent).
   Verify: `CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:1/cumulus_test bin/check`
   exits 1 in about a second naming the URL, before `== swift format lint ==`.

3. **`bin/setup`**: change the gate line to
   `CUMULUS_FULL_GATE=1 CUMULUS_TEST_REQUIRE_MONGO=0 bin/check` and extend
   the comment above it.

4. **`bin/linux-check`**:
   - Where `ENVARGS` is built (line 331-339): add
     `-e "CUMULUS_TEST_REQUIRE_MONGO=${CUMULUS_TEST_REQUIRE_MONGO:-1}"` and
     add `CUMULUS_TEST_REQUIRE_MONGO` to the `case` arm that skips
     `CUMULUS_LINUX_* | CUMULUS_TEST_MONGO_URL`, so it is passed once.
   - In the quoted `RUN` heredoc, paste the shell block from step 1 at the
     very top (before `jobs="$1"` is fine, or directly after the `shift`).
     Then, before the toolchain-stamp logic, when
     `"${CUMULUS_TEST_REQUIRE_MONGO:-1}" != 0`:
     `echo "== MongoDB (#614) =="` and
     `mongo_listening "$CUMULUS_TEST_MONGO_URL" || exit 1`. When it is `0`
     print the same "skipped" line as `bin/check`. The URL here is the
     rewritten one (`host.docker.internal`), which is the one to name.
   - Test step: replace `"$@"` / `status=$?` with
     `"$@" 2>&1 | tee /tmp/linux-check-test.log` and
     `status=${PIPESTATUS[0]}` (the surrounding `set +e` / `set -e` stay).
     After `echo "test=$SECONDS" >>"$times"`, when required: if
     `mongo_skips /tmp/linux-check-test.log "$CUMULUS_TEST_MONGO_URL"`
     returns 1 and `status` is 0, set `status=1`. Run the check whatever
     the status, so a run that both failed and skipped says why.
   - Header: rewrite the `CUMULUS_*` knob note to say the run fails when
     Mongo is unreachable before the build or any Mongo suite skips, that
     `CUMULUS_TEST_REQUIRE_MONGO=0` turns that off (for example for
     `-- swift build`), and that it applies to `--app` runs too.
   Do not move the lock, the sync, the OOM handling or the cleanup trap.

5. **`Sources/CumulusTesting/TestDatabase.swift`**: add one paragraph to
   the type's doc comment. Content: `bin/check` and `bin/linux-check` set
   `CUMULUS_TEST_REQUIRE_MONGO=1` and fail when the server is unreachable
   or any suite skipped with this reason (#614); this type does not read
   the variable, so plain `swift test` skips as before; the skip reason
   string is matched by those scripts, so a suite that words it
   differently is invisible to the gate. No code change.

6. **`Tests/CumulusCLITests/GateScriptTests.swift`** (see Test Strategy
   for the cases). In `Fixture.make`, set
   `environment["CUMULUS_TEST_REQUIRE_MONGO"] = "0"` and
   `environment["CUMULUS_TEST_MONGO_URL"] = nil` after the existing key
   scrub. The outer gate exports nothing new, but an agent's shell may
   have either set.

7. **Docs**: `CLAUDE.md` Testing bullet (after "Tests that need Mongo
   skip cleanly when it's absent."): the gate does not —
   `bin/check` and `bin/linux-check` fail when MongoDB is unreachable or
   a Mongo suite skipped (#614); `CUMULUS_TEST_REQUIRE_MONGO=0` turns that
   off and a PR body that reports such a run says so. Then the three
   `.claude/` one-clause rewordings, and tick `#614` in
   `docs/issues/m5/README.md`.

8. **Gate and evidence.** Run `bin/check` (full gate: `bin/` and `Tests/`
   changed) with Mongo up. Run the by-hand demos in Test Strategy and
   paste their output in the PR body. File the prose-swift follow-up
   issue and add its box to `docs/issues/m5/README.md`.

9. **Commit** only the files in Files to Touch, staged by explicit path
   (never `git add -A`; `.claude/agent-memory/` is versioned and other
   sessions write there). Subject imperative, body names M5, for example:

   ```
   Fail the gate when MongoDB is unreachable

   bin/check and bin/linux-check probe CUMULUS_TEST_MONGO_URL before
   building and fail on any "MongoDB unreachable" skip in the test
   output. Plain swift test still skips. Serves M5 (#22), closes #614.
   ```

## Test Strategy

**Swift Testing, `GateScriptTests` (script-level, stub `swift`, no Mongo
and no Docker touched).** The suite already copies the real `bin/check`
into a throwaway repository with a stub `swift` on `PATH`. New cases, each
making a non-docs change (`Sources/a.swift`) unless stated:

- `aRefusingMongoFailsBeforeAnythingIsBuilt` — requirement unset (remove
  the key from the environment), `CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:1/cumulus_test`.
  Expect status 1, output contains that URL, `swiftCalls() == nil`.
- `credentialsInTheUrlAreNotPrinted` — URL
  `mongodb://user:secret@127.0.0.1:1/cumulus_test`. Expect status 1,
  output contains `mongodb://***@127.0.0.1:1/cumulus_test` and not
  `secret`.
- `aMongoSkipInTheTestOutputFailsTheGate` — URL
  `mongodb+srv://gate.invalid/cumulus_test` (no host:port, so the probe
  is skipped with its note and no listener is needed), and a second stub
  `swift` ahead on `PATH` (the suite's `check(_:path:)` already supports
  this) that logs its arguments and prints a skip line. Three scenarios
  as an enum, like `FastCase`: the line printed by the main `test` call
  (expect status 1, URL named, calls are lint, build, test only), the
  line printed only by the `--filter QueueSoakTests` call (status 1, all
  four calls), and prose-swift's `(CUMULUS_TEST_MONGO_URL)` spelling
  (status 1).
- `aReachableRunIsUnchanged` — requirement unset, the `mongodb+srv` URL,
  the quiet stub. Expect status 0, `swiftCalls() == fullGateCalls`, last
  line `Gate passed.`
- `withTheRequirementOffNothingIsChecked` — `CUMULUS_TEST_REQUIRE_MONGO=0`,
  the refusing URL, the skip-printing stub. Expect status 0, all four
  calls, output contains `CUMULUS_TEST_REQUIRE_MONGO=0`.
- `theFastPathNeverProbes` — docs-only change, requirement unset, the
  refusing URL. Expect status 0, `docs-only fast path` in the output,
  no `== MongoDB` header, `swiftCalls() == nil`.
- `theMongoGateBlockIsTheSameInBothScripts` — read `bin/check` and
  `bin/linux-check` from `repoRoot`, take the text between the
  `# >>> mongo gate` and `# <<< mongo gate` lines in each, expect them
  equal and non-empty.

One rule for these tests: **the skip string must never appear in a
`@Test` display name or as a parameterized argument's description.**
Swift Testing prints both, the real gate would read them in its own
output and fail itself. Use an enum for scenarios (its description is the
case name) and keep the string inside the stub script's text.

Existing cases need no edits: the fixture default of `0` keeps
`everythingElseRunsTheFullGate` and the rest on today's path, and that is
not a regression because `aReachableRunIsUnchanged` pins the
default-required path's four calls.

No golden files, no ODM tests and no generator output change. No test
mocks the driver; the tests above never connect to Mongo at all.

**By hand, output pasted in the PR body.** `bin/linux-check` cannot run
inside `swift test` (it needs Docker and a multi-minute build).

Safety rule for every demo: **never stop, kill or restart
`cumulus-test-mongo` (port 27017) or any container this session did not
create** (other sessions run `mongo-459`, `mongo-603` and similar). Use a
closed port, or a throwaway container on its own port, stopped and removed
by its exact name.

1. `CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:1/cumulus_test bin/check`
   — exits 1 in about a second, before lint, naming the URL.
2. `bin/check` with Mongo up — passes (this is the PR's gate run).
3. `CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:1/cumulus_test bin/linux-check`
   — exits 1 after the sync and before the build, naming
   `mongodb://host.docker.internal:1/cumulus_test`.
4. `bin/linux-check` with Mongo up — passes. This is a cold build in a new
   volume (`-j 1`, 6g): run it through
   `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh` and
   check `docker system df` first.
5. Mongo dying during a run, after step 4 has warmed the volume:
   `docker run -d --name cumulus-614-mongo --memory 512m -p 127.0.0.1:27614:27017 mongo:8`,
   start `CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:27614/cumulus_test bin/linux-check`,
   and run `docker stop cumulus-614-mongo` when `== build` prints. Expect
   a non-zero exit with the "test output say MongoDB was unreachable"
   error. Stopping it before starting the run repeats demo 3 against a
   stopped container. Finish with `docker rm -f cumulus-614-mongo` and
   `bin/linux-check --drop` from the worktree.

## Non-Goals

- Changing `TestDatabase.isReachable()`, any `.enabled` trait, or what
  plain `swift test` does without Mongo.
- Making Swift read `CUMULUS_TEST_REQUIRE_MONGO` (no `fatalError`, no
  sentinel test). If a later need wants `swift test` itself to fail, that
  is its own issue.
- A real Mongo `ping` from bash, `mongosh`, or a new helper binary. The
  output check is what makes the weak probe safe.
- Touching `bin/check-docker`, the generated app's
  `Sources/cumulus/AppTemplate/bin/check`, or `.github/workflows/ci.yml`.
- Retrying, waiting for, or starting Mongo; Docker VM memory sizing.
- Memoizing cumulus's `isReachable()` (prose-swift did, cumulus#563). It
  would cut connection count but is a behaviour change to the helper.
- Requiring Mongo for
  `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`, which
  is run outside `bin/check`. Its tests read `isReachable()` into a local
  and quietly skip the generated app's own tests; worth a follow-up issue
  if it bites, not this change.
- Extracting the shell block into a shared `bin/` file. `bin/linux-check`
  runs it inside a container from a heredoc and `--cumulus <dir>` may name
  an older checkout; the pinned duplicate is the smaller change.
- Editing prose-swift from this worktree.

## Risks

- **The gate gets stricter for every parallel session the moment this
  merges.** Cumulus's `isReachable()` is not memoized: each suite's trait
  connects once for the suite and once per test. A single connect that
  fails under load used to skip one suite silently; it now fails the gate.
  That is the correct result, but expect reports. The error prints the
  first five matching lines so the suite is visible; a rerun is the
  remedy, and a repeat offender is the case for the memoizing follow-up.
- **`tee` takes the terminal away from `swift test`** in `bin/check`, so
  colour and symbols may be plainer in an interactive run. Agents already
  run it without a terminal.
- **Output coupling.** The check depends on the two skip spellings. A new
  suite that words its reason differently is invisible to it. The
  `TestDatabase` doc comment says so; the early probe still covers a
  server that is simply down.
- **Self-inflicted match.** A test that prints the skip string (display
  name, argument, or a `print`) fails the real gate. See the rule in Test
  Strategy.
- **`bin/linux-check -- <command>` with no Mongo** (a build-only probe)
  now fails at the probe unless run with `CUMULUS_TEST_REQUIRE_MONGO=0`.
  The header must say so.
- **`localhost` on a machine with Mongo bound to one address family
  only.** bash tries each address `getaddrinfo` returns; probed fine here
  (`cumulus-test-mongo` publishes on both). If it ever misfires the probe
  fails closed, which is the safe direction.
- **`docs/issues/m5/README.md` and the three `.claude/` files are edited
  by many PRs**; expect a rebase. Keep each edit to one line or clause.
- **The cold `bin/linux-check` run for demo 4** is the kind of run that
  caused the incident (it shares the Docker VM's memory with every
  session's Mongo). Use the machine gate wrapper.

## Complexity Assessment

low to medium — no Swift behaviour changes and the shell block is already
probed in both shells, but it is three scripts, a duplicated block that
must stay identical, six new script tests with one sharp rule, and a
by-hand Linux demo that costs a cold container build; that is a little
more than the `complexity:low` label suggests.

## Amendment 1: review findings 1–3 (owner approved, 2026-12-21)

Source: the review comment on cumulus#624. Findings 4 and 5 and the nits
stay out of this PR. Files: `bin/check` and
`Tests/CumulusCLITests/GateScriptTests.swift` only. `bin/linux-check` and
the marked shell block do not change.

### A1. `bin/check` names Mongo when tests fail and suites also skipped

This replaces the step 2 wiring that let `pipefail` stop the script before
`mongo_skips`. Add one function next to the Mongo setup in the full gate,
outside the marked block, and use it for both the test and soak steps:

- It runs `"$@" 2>&1 | tee "$gate_log"` and captures the pipeline's status
  with `|| status=$?`. `pipefail` stays on, so a failing `tee` (for
  example, a full disk) still fails the gate.
- It always runs `mongo_skips "$gate_log" "$mongo_url"` afterwards. If that
  returns 1 and `status` is 0, `status` becomes 1.
- A non-zero `status` ends the gate with that status, so a failing
  `swift test` keeps its own exit code.
- The soak passes its variable as `env CUMULUS_QUEUE_SOAK=1 swift test ...`.

The `CUMULUS_TEST_REQUIRE_MONGO=0` branches and the four `swift`
invocations (`fullGateCalls`) do not change.

Test: a stub `swift` that prints the skip line and exits 3 on
`test --skip-build`. Expect status 3, the URL in the output, and no soak
call. Write it first and see it fail on the missing URL.

### A2. Test `bin/linux-check`'s in-container script without Docker

Extract the text between `read -r -d '' RUN <<'EOF' || true` and the
closing `EOF`, then run it as the real script does:
`bash -c <text> linux-check 1 swift test --skip-build`, with a stub `swift`
first on `PATH`.

**Safety.** That text runs `rm -rf /work/cumulus/.build` and writes
`/work/.linux-check-*` and `/tmp/linux-check-*`. The suite also runs inside
that very container, where those paths are real. So the helper must:

- rewrite every `/tmp/` and then every `/work/` to directories inside the
  fixture root (that order, because the root is under `/tmp` on Linux);
- check, before running anything (a thrown error, not `#require`, so a test
  can assert the refusal), that both prefixes were found, that
  every remaining `/work/` occurrence is preceded by the fixture root, and
  that the root holds no whitespace and no `/work/` of its own.

Cases:

| Mongo URL | Stub's test step | Expect |
|---|---|---|
| refusing | not reached | status 1, URL named, no `build` call |
| unprobed | prints skip line, exit 0 | status 1, URL named |
| unprobed | prints skip line, exit 7 | status 7, URL named |
| unprobed | quiet, exit 0 | status 0 |
| refusing, requirement `0` | prints skip line, exit 0 | status 0 |

Prove the tests bite: with the probe line removed, and separately with the
output check removed, in a scratch copy of the script text (not in
`bin/linux-check`), the matching case must fail. Report that result.

### A3. Test the successful probe and the 5-second give-up

- **Listening:** open a listener on `127.0.0.1`, port 0, in the test (reuse
  an existing test helper if there is one; no new dependency) and run
  `bin/check` with its URL. Expect `MongoDB is listening at <url>`, status
  0, and `fullGateCalls`.
- **Give-up:** no address hangs reliably on every network, so make the
  probe hang instead. Run the marked block in `bash`, define a shell
  function `exec() { while :; do command sleep 0.1; done; }`, and call
  `mongo_tcp_open` on the listener's port. The connection succeeds, the
  subshell never returns, and only the watchdog can end it. Expect status
  1. Bound the test with `.timeLimit`; do not assert elapsed wall-clock
  time, which is what made #582 flaky.

### Verification

Targeted `GateScriptTests`, then full `bin/check` with Mongo up. Then one
`bin/linux-check` run: the script is unchanged, but the new tests use
bash 5, Glibc sockets and the live `/work` there. It needs the
coordinator's Linux slot.

### A4. The watchdog kills with SIGKILL (found by the Linux run, 2026-12-21)

The first Linux run of A1-A3 hung until its 45-minute timeout. The
watchdog in `mongo_tcp_open` sent SIGTERM and then waited. DevRunner's
tests set SIGTERM to `SIG_IGN` for a moment, a child spawned then inherits
that on Linux, and the wait never returned. Reproduced on macOS with
SIGTERM ignored. The marked block now uses `kill -KILL` in both scripts, so
this amendment does change `bin/linux-check`, by that one line. The give-up
test ignores SIGTERM on purpose and bounds its stand-in `exec` to about
30 s; the stand-in prints a word if it reaches its end, which fails the test.
