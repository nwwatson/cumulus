# Issue #557: Chore: bootRefusesWithoutVips gives every row a 0.3 s version timeout, which load trips

Planned against `1e478ea` (branch `automated/flake-gap-bundle-a09a3e`). This
issue ships in one PR with #556, #530 and #531. Nothing here was run: the
worktree had no `.build` and both gate slots were held by other sessions
while planning. Every claim below is from reading the code, except the
`Duration` printing, which was probed (see Understanding).

## Understanding

`bootRefusesWithoutVips`
(`Tests/CumulusCoreTests/AttachmentBootTests.swift:154-207`) is a table of
seven rows. One local helper, `settings(_:)` at lines 158-162, gives every
row `versionTimeout: .milliseconds(300)`.

What each row does with that timeout
(`AttachmentBootHandler.checkVips`,
`Sources/CumulusCore/Storage/AttachmentBootHandler.swift:121-145`, and
`ChildCommand.runBlocking`,
`Sources/CumulusCore/Storage/ChildCommand.swift:107-139`):

| Line | Row | Spawns a child? | Outcome under test | Timeout's role |
|---|---|---|---|---|
| 176 | `.absent` refusal | no (`resolveExecutable()` is `nil`) | "no executable named vips" | none |
| 178 | `.versionFails` | yes | "exited with status 1" | liveness guard only |
| 181 | `.versionHangs` | yes | "did not answer" | **the thing under test** |
| 186-190 | no variant set, `.absent` | no | boots | none |
| 191-195 | `assets build`, `.absent` | no | boots | none |
| 196-200 | `testing`, `.absent` | no | boots | none |
| 202-206 | `.copy()` (`--version` exits 0) | yes | boots | liveness guard only |

The fake (`FakeVips.write`, `Tests/CumulusCoreTests/VipsTestSupport.swift:139-229`)
is a `/bin/sh` script that forks `/usr/bin/env > env.last` before it reaches
its `--version` line. So two rows (178 and 202-206) race a 300 ms clock
against one `fork`+`exec` of `sh` and one of `env`. Under load the clock
wins, `runBlocking` kills the child and returns `.timedOut`, and:

- row 178 gets "did not answer within 0.3 seconds" where it expects "exited
  with status 1";
- rows 202-206 throw `vipsUnavailable` where the test expects a boot.

Line 182, `#expect(ContinuousClock.now - started < .seconds(5))`, is a
second wall-clock assertion. It covers the hang row's whole
`Application.make` + boot + shutdown, which load can stretch.

**Is this a real fix or a wider timeout?** It is a real fix. The answer
differs by row:

- **Rows 178 and 202-206: the long timeout is the honest bound.** These rows
  assert how the child *exited* (status 1, status 0). The timeout is not
  what they test. It is only a guard so a broken fake cannot hang the suite.
  With a guard far above any plausible `sh`+`env` start, the asserted
  outcome depends on the child's exit status alone, which is deterministic.
  A guard cannot be removed (`versionTimeout` is a required `Duration`), so
  "long" is the only honest value. 30 s is the right size: it matches the
  child `timeout: .seconds(30)` already on the same line, and it is 100
  times the value that failed. No finite guard is unreachable in principle;
  the plan says so rather than calling it impossible.
- **Row 181: the short timeout is deterministic already and stays.** The
  child is `exec /bin/sleep 600`. It never answers, so `ended.wait` times
  out for *any* timeout value and any load; load only makes the row slower,
  never wrong. `runBlocking` returns `.timedOut` from the wait branch
  whatever the child was doing when it was killed. 300 ms is the row's cost,
  not a race.
- **Line 182 is dropped, not widened.** `.timedOut` is the only outcome that
  produces "did not answer", and only the semaphore wait running out
  produces `.timedOut`. The reason string is the proof.

What dropping line 182 gives up, stated plainly: the reason text is built
from `settings.versionTimeout`, not from elapsed time. A future bug where
`runBlocking` waited longer than it was told would no longer fail fast. It
would still fail: a `sleep 600` that is never killed exits 0 after ten
minutes, the app boots, and `#expect(throws:)` fails. That is acceptable for
a chore; no replacement clock check is planned.

One small strengthening is planned inside the criteria: the hang row asserts
"did not answer within \(hangTimeout)", with the duration interpolated from
the same constant the row configures. That shows the row's own value reached
the message (a mix-up between the two timeouts would now fail), and it pins
no formatting. Probed while planning on the Mac toolchain:
`"\(Duration.milliseconds(300))"` prints `0.3 seconds` and
`"\(Duration.seconds(30))"` prints `30.0 seconds`. Do not write those
strings as literals in the test.

**Independence from #556, #530, #531.** #557 is independent and trivially
small: one test function in one file, about ten changed lines.

- #556 edits `Tests/CumulusCoreTests/VariantBuilderTests.swift` only.
- #530 edits `MultipartRequestTests`.
- #531 edits `FakeVips.write` in `Tests/CumulusCoreTests/VipsTestSupport.swift`
  and `Tests/CumulusCLITests/DevRunnerTests.swift`.
- #557 edits `Tests/CumulusCoreTests/AttachmentBootTests.swift:155-207`.
  None of the other three touches that file.

Two points of contact, neither a conflict:

- All four tick adjacent lines (459, 460, 463, 464) of
  `docs/issues/m5/README.md`. In one PR that is one hunk; whoever edits
  second must re-read the file first.
- This test calls `fake.write` three times and runs the script right after
  each write, which is #531's Linux `ETXTBSY` pattern. If that hit here it
  would show as a `spawnFailed` reason, not a timeout. #531 fixes it inside
  `FakeVips.write`; #557 must not add a retry or change how the script is
  written. The implementer of #531 should not need to touch
  `AttachmentBootTests.swift` either.

## Milestone

M5. The Prose need is the attachment and image-variant work (#437, #438,
#535, #536 and the upload ports #447-#450): their PRs are gated by
`bin/check`, and CI is disabled, so a suite that fails under gate load makes
the only merge gate unreliable. The flake was found building #536 (PR #551)
and failed again in that PR's review run.

## ADR Coverage

No new API surface. The change is test-only. `VariantBuilderSettings` and
its `versionTimeout` are `package` and are not changed. ADR 0069 decision 11
and ADR 0084 (the boot check) are untouched.

## Files to Touch

- `Tests/CumulusCoreTests/AttachmentBootTests.swift` — in
  `bootRefusesWithoutVips` only: give `settings` and `expectRefusal` a
  `versionTimeout` parameter defaulting to 30 s, pass the short value on the
  `.versionHangs` row alone, delete the `started` clock and the
  `< .seconds(5)` expectation, and make the hang row's reason carry the
  interpolated duration.
- `docs/issues/m5/README.md` — tick the `#557` box (line 464) in the same
  PR, per the CLAUDE.md ledger rule.

No file under `Sources/` changes. `VipsTestSupport.swift` does not change
for this issue.

## Order of Operations

1. Read `docs/plans/issue-556.md`, `issue-530.md` and `issue-531.md` if
   present, and confirm none of them plans an edit to
   `AttachmentBootTests.swift`. If one does, stop and reconcile before
   editing.
2. Build once so the loops can skip the build:
   `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_bundle /Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 557-build swift build --build-tests`.
3. **Control run, before any edit** (Test Strategy, "Control"). Record how
   often the unfixed test fails under the stress recipe. This is what makes
   the later green loops mean something.
4. Edit `bootRefusesWithoutVips`:
   - Add `let hangTimeout: Duration = .milliseconds(300)` near the top, with
     a comment saying why this row alone is short: the child never answers,
     so any value fires and load cannot change the outcome.
   - `settings(_ executable:, versionTimeout: Duration = .seconds(30))`.
     Comment on the default: it is a liveness guard for rows that assert an
     exit status, and the fake forks `/usr/bin/env` before `--version`, so a
     short value races process start (#557).
   - `expectRefusal(_ executable:, _ reason:, versionTimeout: Duration = .seconds(30))`
     passes it through to `settings`.
   - Hang row: `expectRefusal(.path(fake.path), "did not answer within \(hangTimeout)", versionTimeout: hangTimeout)`.
   - Delete `let started = ContinuousClock.now` and the
     `#expect(ContinuousClock.now - started < .seconds(5))` line.
   - Leave every other row's call as it is; they take the 30 s default.
     The `.absent` rows never spawn, so the value does not matter there, and
     the default keeps the criterion "only the hang row is short" literally
     true.
5. `swift format --in-place Tests/CumulusCoreTests/AttachmentBootTests.swift`,
   then `swift format lint --strict` on it. Do not hand-align.
6. Rebuild through the gate (`swift build --build-tests`), then run the
   stress proof (Test Strategy).
7. Tick line 464 of `docs/issues/m5/README.md`.
8. The bundle's single `bin/check` run through the gate covers this issue;
   state its result and the loop counts (control and fixed) in the PR body.
   Do not commit until the bundle's owner says to.

## Test Strategy

No new test and no new suite. `AttachmentBootTests` ("Attachment boot")
keeps its five cases; only `bootRefusesWithoutVips` changes. It needs no
MongoDB and no real `vips`. No golden changes.

The one existing assertion that is removed (`< .seconds(5)`) is not a
regression: Understanding says what it covered and what still catches that
fault. The one that is tightened ("did not answer" becomes "did not answer
within 0.3 seconds", interpolated) accepts strictly fewer messages.

Every `swift test` below goes through
`/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> <cmd…>`
with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_bundle`
exported. Use the type name in the filter: `--filter AttachmentBootTests`.
Wrap a whole loop in one `sh -c '…'` so it holds one gate slot from start to
end. Keep logs in a scratch directory, not in the repository.

**The loop** (one gated command; `N` runs, counts failures, exits non-zero
on any):

```
run-gated.sh 557-a sh -c 'i=0; f=0; while [ $i -lt 25 ]; do i=$((i+1));
  swift test --skip-build --filter AttachmentBootTests >"$LOGS/a.$i.log" 2>&1 || { f=$((f+1)); echo "FAIL a.$i"; };
done; echo "loop a: $f of 25 failed"; [ $f -eq 0 ]'
```

**Side by side needs two build directories.** `swift test` holds
`.build/.lock` for its whole run, so two loops in one worktree against one
`.build` run one after the other while looking concurrent. A log line "Another
instance of SwiftPM is already running" means the run was waiting, and such
a pair proves nothing. Give loop B its own copy:
`cp -cR .build "$SCRATCH/build-b"` (APFS clone) after step 6's rebuild, and
run loop B with `--scratch-path "$SCRATCH/build-b"`. This was not tried
while planning. If `--skip-build` refuses the clone, drop `--skip-build`
for loop B's first run and let it rebuild inside its slot. Confirm overlap
from the logs' timestamps, not from having started both.

**Load.** The two loops take both gate slots, so each is the other's load.
That alone may not be enough to trip a 300 ms window on a 10-core Mac. Add
a bounded CPU burner for the duration of the loops only: start
`sysctl -n hw.ncpu` copies of `yes >/dev/null`, record each pid, and kill
exactly those pids when the loops end (also on failure). Never `pkill yes`.
Other sessions share this machine, so keep the burner inside the gated
window and as short as the loops.

**Control (before the edit).** Run the side-by-side pair with the burner
against the unfixed test. Expected: at least one failure, with "did not
answer within 0.3 seconds" on the `exited with status 1` row or a thrown
`vipsUnavailable` on the last row. Record `failed / total`. If the control
never fails, the load is too light to prove anything: raise the burner
count once and try again. If it still never fails, say so in the PR body
and report the fixed loops as "passed" without claiming the flake was
reproduced.

**Proof (after the edit).** Same recipe, same load:

1. Five gated runs in a row with no burner (the issue's first criterion).
2. Loop A and loop B side by side, 25 runs each, with the burner: 50 runs,
   0 failures, 5 tests passed in each log.
3. Check the logs for the two old signatures: no "did not answer within 0.3
   seconds" outside the hang row's own expectation, no `vipsUnavailable`
   issue.
4. One timing glance: the suite should take well under 30 s per run. A run
   near 30 s means a non-hang row hit its guard and the fake is broken,
   which is a finding to report, not something to tune.

Linux: the edit changes two `Duration` values and removes a clock read;
nothing in it is platform-specific, and `Duration` prints from the standard
library on both. No container run is required for #557. If the bundle runs
a `swift:6.2-noble` loop for #531, add `AttachmentBootTests` to its filter
at no extra cost.

Gate: the bundle's `bin/check`, through `run-gated.sh`, result stated in
the PR body.

## Non-Goals

- No change to `Sources/`: not `ChildCommand.runBlocking`, not
  `checkVips`, not the standard 5 s `versionTimeout`
  (`VariantBuilder.swift:62`). The production value is a design number, not
  a test flake.
- No change to `FakeVips` or its script. Do not move `/usr/bin/env` after
  the `--version` branch to make the fake faster: `env.last` is recorded on
  every run by contract, and #531 owns that file in this bundle.
- No `ETXTBSY` retry here; that is #531.
- Do not raise the hang row's timeout "to be safe", and do not replace the
  dropped bound with a larger one (30 s, 60 s). A wall-clock bound is the
  fault being removed.
- Do not raise `versionTimeout: .seconds(5)` in `useFakeVips`
  (`VipsTestSupport.swift:266`) or in `AttachmentServingTests.swift:202`.
  The second is `.absent` and never spawns. The first is used by the
  development availability check (`VariantBuilder.swift:161`) and is 17
  times the value that failed; no failure has been seen. If the stress runs
  for #556 show one, file a follow-up issue instead of widening this PR.
- Do not split the test into one `@Test` per row or parameterize it. It
  would be a reasonable tidy-up; it is not needed for the criteria.
- Do not edit ADR 0069 or ADR 0084.

## Risks

- **A false "side by side" proof.** The `.build/.lock` serialisation above
  is the main way this issue could be closed without being proven.
- **A control that never fails.** Then the green loops are weak evidence.
  The fix is still correct by construction (the two rows no longer depend
  on a clock), and the PR body must say which of the two it is reporting.
- **The burner slows other sessions' gated runs** and could trip their own
  timing-sensitive tests. Keep it short and kill it by pid.
- **Shared ledger hunk** with #556, #530 and #531 in
  `docs/issues/m5/README.md`.
- **A slower failure mode.** A fake that truly hangs on a non-hang row now
  costs 30 s per row before it fails, where it used to cost 0.3 s. That is
  the price of a guard that load cannot reach.

## Complexity Assessment

low — one test function in one file, about ten lines, no production code,
no API, and disjoint from the three issues it ships with; the only real
work is running the stress proof honestly.

## Amendment (2026-12-17, after review of PR #569)
- Hoist the 30 s default into one local constant beside `hangTimeout` (e.g. `let guardTimeout: Duration = .seconds(30)`), used by both `settings` and `expectRefusal` defaults.
- `swift format --in-place` then `swift format lint --strict` must be clean on every changed file.
