# Issue #556: Chore: theSlotQueueDeadlineFires reads the fake's count line before a loaded child writes it

## Understanding

Planned against this worktree at 1e478ea (master with #536 merged, so the
reference test `aPurgeWhileABuildWaitsStartsNoChild` is present at
`Tests/CumulusCoreTests/VariantBuilderTests.swift:523`). The issue's line
numbers are still exact.

The fault is in the tests, not in the builder. The `hangOn` fake
(`Tests/CumulusCoreTests/VipsTestSupport.swift:163-176`) appends its pid to
`pids` in the script's **prologue**. The shared script body (lines 214-222)
then forks `/usr/bin/env > env.last` and only after that appends its
arguments to `count`. So "the pid is in `pids`" does not imply "the line is in
`count`": between the two sits a fork and exec, which under load can take
longer than anything the tests wait for afterwards.

Three assertions in `VariantBuilderTests.swift` wait on `pids` and then read
an exact `count` total that includes a hung child's line:

| Line | Test | Assertion today | What it means |
|---|---|---|---|
| 327 | `theSlotQueueDeadlineFires` | `count == 1` | no child ran for b, c, d |
| 365 | `aTimedOutVariantIsNotRebuiltWithinThePeriod` | w100 lines `== 1` | no second child for a |
| 292 | `aHungVariantDoesNotStallOthersPastTheDeadline` | `count == 2` | no child ran for c |

The issue names the first two. **Line 292 is the same fault and is not in the
issue**: the test waits for two pids, waits one 50 ms slot wait, and reads
`count == 2`, where both lines belong to hung children that may not have
written yet. It is included here (one line, same form) because the issue's
fourth criterion, "`VariantBuilderTests` passes in 5 gated runs and in 2 side
by side", is not honestly met with it left in. Flag for the reviewer: this is
one assertion beyond the issue's list. If the reviewer wants it out, drop
step 3 and file it as a follow-up; nothing else depends on it.

The fix is a change of what is asserted, not a wait and not a wider timeout.
Each assertion is rewritten to say the thing it means, which is a fact that
holds at every instant regardless of how slow the hung child is:

- Lines 327 and 292: "no `count` line for the specs that must not have had a
  child". A child that never started never writes a line, so there is nothing
  to wait for. This is the form the #536 test uses at line 544.
- Line 365: "at most one `count` line for a". Here the child is **killed**
  after the 1 s build timeout, so it may die before writing its line at all:
  0 is a correct reading and waiting for 1 would be wrong. `<= 1` is the
  honest bound. That exactly one child ran is already pinned by
  `fake.lines("pids").count == 1` on lines 353 and 364.

No timeout or duration in any of the three tests changes.

Why the `contains` filter is sound: the `count` line is the child's `$*`,
which includes the scratch output path `tmp/variants/<key>.<spec>.<token>.<ext>`
(`Sources/CumulusCore/Storage/VariantBuilder.swift:268`). The specs in play
are `limit-w100-webp80` (a), `limit-w200-webp80` (b), `limit-w300-webp80` (c)
and a `fill` spec (d); none is a substring of another.

Other exact `count` reads in the file were checked and are **not** affected,
so they stay as they are: line 84, 106, 156, 449 (`copy` mode, read after the
build returned, so the child has exited); line 230-234 (polls `count` itself);
line 490 (`hold` mode, read after the request the child's exit answers).

### Independence within the bundled PR (#556, #557, #530, #531)

- #556 edits three assertion lines (and their comments) in
  `Tests/CumulusCoreTests/VariantBuilderTests.swift` and nothing else in
  code. It is trivially small: about three changed assertions plus comments.
- #557 (`bootRefusesWithoutVips`) is in `Tests/CumulusCoreTests/AttachmentBootTests.swift`.
- #530 (`nameFree`) is in `Tests/CumulusCoreTests/MultipartRequestTests.swift`.
- #531 (ETXTBSY) concerns how a just-written script is run: `DevRunnerTests`
  and the `FakeVips` writer in `Tests/CumulusCoreTests/VipsTestSupport.swift`.

#556 does **not** edit `VipsTestSupport.swift` (criterion 3 forbids moving the
`count` write), so it is disjoint from #531 by file, and from #557 and #530 by
file. The only shared file across the bundle is the ledger
`docs/issues/m5/README.md` (adjacent lines 459-464, one tick each): make the
four ticks in one edit to avoid a self-conflict. One ordering note: if #531
changes how the fake script is written or launched, run the stress proof
below **after** #531's change is in the tree, since it exercises the fake.

## Milestone

M5. The Prose need is image attachments (variants built by `vips`, ADR 0084,
#438/#535/#536). This chore keeps the local gate `bin/check` trustworthy for
the remaining Storage PRs; with CI disabled the gate is the only check, and a
test that fails under two side-by-side gate runs makes its result unreliable.

## ADR Coverage

No new API surface. Test-only change; ADR 0084 is not touched.

## Files to Touch

- `Tests/CumulusCoreTests/VariantBuilderTests.swift` — rewrite the `count`
  assertions at lines 327, 365 and 292 and their comments, as below.
- `docs/issues/m5/README.md` — tick `#556` (line 463) in the same PR.

Not touched: `Tests/CumulusCoreTests/VipsTestSupport.swift`, anything under
`Sources/`.

## Order of Operations

1. `theSlotQueueDeadlineFires`, line 327. Replace

   ```swift
   #expect(fake.lines("count").count == 1)
   ```

   with

   ```swift
   // No child ran for b, c or d: each would have written a `count` line.
   // a's line is not counted: the fake records its pid before it writes
   // `count`, so a loaded child may not have written it yet (#556).
   #expect(fake.lines("count").filter { !$0.contains("limit-w100-webp80") }.isEmpty)
   ```

2. `aTimedOutVariantIsNotRebuiltWithinThePeriod`, line 365. Change `== 1` to
   `<= 1` and say why above it:

   ```swift
   // At most one: a child killed under load can die before it writes its
   // `count` line. `pids` above is what proves a single child (#556).
   #expect(fake.lines("count").filter { $0.contains("limit-w100-webp80") }.count <= 1)
   ```

3. `aHungVariantDoesNotStallOthersPastTheDeadline`, line 291-292 (same fault,
   not named in the issue; see Understanding). Replace the assertion and keep
   the comment's second half true:

   ```swift
   // No child ran for c. a's and b's lines are not counted: a loaded child
   // may not have written its line yet (#556). That a and b were still
   // building when c was answered is the `load` below.
   #expect(fake.lines("count").filter { $0.contains("limit-w300-webp80") }.isEmpty)
   ```

4. `swift format lint` on the file (line length: the step 1 line is within the
   limit at the existing indentation; let swift-format wrap it if not).
5. Run the proofs in Test Strategy.
6. Tick `#556` in `docs/issues/m5/README.md`.

## Test Strategy

No new test; three existing cases in the Swift Testing suite
`VariantBuilderTests` (`@Suite("Variant builder")`) change their assertion.
The suite does not use Mongo (it stores to a disk root and runs a fake
`vips` script), so it is not Mongo-gated; `CUMULUS_TEST_MONGO_URL` is still
set as below because the bundle's runs and `bin/check` share it. Every
`swift test` goes through the gate script:

```
G=/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh
export CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_bundle
```

**A. Deterministic proof that the race is closed (do this first; it does not
depend on luck or load).** Temporarily, uncommitted, add a line
`/bin/sleep 2` immediately before `echo "$*" >> "$D/count"` in the script
body in `VipsTestSupport.swift` (line 222). This forces the window the issue
describes: every child records its pid two seconds before its `count` line.

- With the **old** assertions (check by `git stash`-free means: run before
  making steps 1-3, or revert them by hand), the three tests fail every time:
  327 and 292 read 0, and 365 reads 0 because the 1 s timeout kills the child
  first.
- With the new assertions, all three pass:
  `$G 556-mutant swift test --filter VariantBuilderTests/theSlotQueueDeadlineFires`
  and likewise for the other two (or one run with `--filter VariantBuilderTests`,
  accepting that the copy-mode tests are slower with the sleep).
- **Revert the sleep.** `git diff -- Tests/CumulusCoreTests/VipsTestSupport.swift`
  must be empty before committing (criterion 3: the fake is unchanged).

**B. The assertions still catch what they are for.** Temporarily change
`concurrency: 1` to `concurrency: 2` in `theSlotQueueDeadlineFires`: b now
gets a slot and builds, and the test must fail (on the `waited` check and on
the new `count` filter, which sees a `limit-w200-webp80` line because b's
child ran to completion before `outcome` returned). Revert. This shows the
filter form is not vacuous.

**C. Stress under load (the issue's fourth criterion).**

1. Five gated runs in sequence, all must pass:

   ```
   for i in 1 2 3 4 5; do $G 556-run$i swift test --filter VariantBuilderTests || break; done
   ```

2. Two loops side by side, from two shells (the gate allows two heavy runs at
   once, which is exactly the load under which the flake was seen). Build
   once first so the two do not fight over `.build`; then in each shell:

   ```
   for i in 1 2 3 4 5; do $G 556-pair-A$i swift test --skip-build --filter VariantBuilderTests || break; done
   ```

   (`556-pair-B$i` in the second shell.) If `--skip-build` is refused because
   two `swift test` processes contend for the build directory lock, run the
   second loop from a second worktree or sibling copy of the built tree
   instead; the point is two concurrent executions of the suite. All ten runs
   must pass. Report the counts in the PR body ("5/5 sequential, 10/10 in two
   side-by-side loops"), and say that proof A failed before and passed after.

3. `bin/check` through the gate before the PR is pushed, result in the PR
   body (CLAUDE.md workflow). No generator change, so no
   `CUMULUS_GENERATOR_BUILD` run. No Linux-specific code path changes, so no
   container probe is required for #556 alone (the bundle's #531 needs one;
   if that container run happens, `VariantBuilderTests` rides along).

No goldens change. The changed assertions are weaker only where the old ones
asserted something that was never guaranteed (that a hung or killed child has
already written its line); what each test is for — no child for the other
variants, no second child for a remembered timeout — is asserted as before,
and for line 365 the exact count stays pinned by `pids`.

## Non-Goals

- Do not move the `count` write into the fake's prologue, reorder it before
  `env`, or otherwise edit `VipsTestSupport.swift`. `count` stays a
  `thumbnail`-only record (criterion 3); a prologue write would also count
  `--version` runs and break lines 84, 106, 156 and 449.
- Do not add a poll or sleep that waits for a's `count` line before asserting.
  It would work for 327 and 292 but is wrong for 365 (the killed child may
  never write), and it reintroduces a wait where none is needed.
- Do not change `slotWait`, `timeout` or any other duration in these tests.
- Do not touch the other exact `count` reads (84, 106, 156, 230-234, 449,
  490): they read after the child has exited or poll for the line.
- Do not change `Sources/CumulusCore/Storage/VariantBuilder.swift`; the
  builder is correct.
- Do not fold #558 (request racing a purge answers 500) in; it is a product
  fault with its own issue.

## Risks

- The side-by-side run needs two concurrent suite executions against one
  build directory; SwiftPM may serialise or refuse on the build lock. The
  fallback is in Test Strategy C.2.
- `VariantBuilderTests` itself uses no Mongo, so the paired loops do not
  contend on a database. If a different failure appears in the paired loops,
  record it and file it rather than widening this change.
- Proof A edits the fake temporarily; committing that sleep would slow every
  vips test by two seconds per child and violate criterion 3. The empty-diff
  check in A guards it.
- Other suites that use `FakeVips` (`AttachmentServingTests`,
  `AttachmentBootTests`) were not audited for the same read pattern; only
  `VariantBuilderTests` waits on `pids` (the helper `waitForPids` is private
  to it). If the stress runs of the whole bundle show one, it is a new issue.

## Complexity Assessment

low — three assertion lines in one test file, no source change, no API, and a
deterministic forced-race proof that fails before and passes after.

## Amendment (2026-12-17, after review of PR #569)
- Line ~294 (`aHungVariantDoesNotStallOthersPastTheDeadline`): replace the positive `contains("limit-w300-webp80")` filter with the negated form, so it cannot pass vacuously if c's transform string drifts. Assert that no `count` line is for anything other than a's or b's specs: `fake.lines("count").filter { !$0.contains(<a's spec>) && !$0.contains(<b's spec>) }.isEmpty`, using the exact spec strings the test's variants produce.
