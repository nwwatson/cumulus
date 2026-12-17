# Issue #535: Gap: a slow-failing variant build holds build slots and the slot wait has no deadline

## Understanding

`VariantBuilder` (`Sources/CumulusCore/Storage/VariantBuilder.swift`, merged
with #438 / PR #532) runs at most two `vips` children at once and coalesces
requests for one variant onto one unstructured build task. Two faults follow
from reading it on `origin/master` 9ea4f40:

1. **A timed-out build is started again by the next request.** `perform`
   (lines 143-152) clears `inFlight` and remembers nothing. A variant whose
   child always runs to the 30 s kill holds a slot for 30 s out of every
   30 s while anyone asks for it. Two such variants hold both slots.
2. **A queued build waits for ever.** `acquireSlot` (lines 154-161) appends
   a continuation that only `releaseSlot` resumes. The 30 s timeout covers
   the child's run alone, so a request behind hung builds waits about 15 s
   per build ahead of it, with no bound.

What the plan does:

- **Slot-wait deadline, 10 s, on the build's place in the queue.** A build
  that has waited 10 s for a slot leaves the queue and fails with a new
  typed case; every request waiting on it gets a 503. The deadline is on the
  queued *build*, not on each *request*. This is the design choice that
  makes "no build orphaned or double-counted" hold by construction: there is
  never a state where a request has given up while its build still sits in
  the queue or holds a slot. A request's total wait is then at most
  10 s (queue) + 30 s (child) = 40 s.
- **Timeouts are remembered for 10 minutes, per variant.** A build that ends
  `timedOut` records its destination path (which is original key + spec +
  output extension, the same string `inFlight` is keyed by) with an expiry
  instant. Until then a request for that variant gets a 503 at once and no
  child is started. In memory, per process, at most 64 entries.
- **Only child timeouts are remembered.** Not a slot-wait failure (it says
  nothing about the variant), and not the other failures (non-zero exit,
  signal, vips gone, empty output, failed rename): the measured one is
  0.063 s (ADR 0084 probe A6), and `spawnFailed` / `storeFailed` are host
  faults that must clear the moment the host is fixed (the existing test
  `missingExecutableLeavesNoVariant` pins that). See Risks for the
  unmeasured case this leaves (a failure that takes seconds but not 30).

Interpretation flagged: the criterion says a request past the slot deadline
"gets the same typed timeout (a 503) as a timed-out build". The plan reads
that as "a typed `VariantBuildError` the middleware answers 503 for", with
**its own case**, not a reuse of `.timedOut`. Reusing `.timedOut` would make
the middleware log "vips ran past 30 seconds and was killed" for a build
that never started a child, which is false, and would put a queue failure in
the timeout memory.

The design was probed before planning: a scratch actor with this exact slot
queue, expiry and memory compiles under `-swift-version 6
-warnings-as-errors` and behaves as described on Swift 6.4.4 (macOS) and
6.2.4 (`swift:6.2-noble`). The sketch in step 2 is that probe's shape.

## Milestone

M5. The Prose need: Prose registers nine variants, and #449 (post editor
uploads) and #450 (featured images, avatars, OG images) put them in front of
every visitor. One upload whose variants time out must not stall every
other image on the site.

## ADR Coverage

**No new app-developer-facing API surface.** Everything here is internal
behaviour (two more 503 causes) and three fields on the `package`
`VariantBuilderSettings` test seam. No public type, method or setting
changes.

**Recorded as a dated amendment (2026-12-16) appended to ADR 0084, not a new
ADR.** Reasons: 0084 G6 is a measured verdict with its own trigger written
in ("file a gap if a failing … build takes over 1 s"), and this issue is
that gap, found for the one failure G6 did not measure (a timeout holds a
slot for 30 s; 0084's own failure table shows 30.02 s). The numbers are the
same kind 0084 G2 already holds as constants. 0069's design (lazy, CLI
child, bounded, coalesced, 503 on timeout) is unchanged. If the owner reads
"reverses G6" as a design change, the next free number is **0086** (0085 is
taken); the plan does not create it.

The amendment is one new section at the end of
`docs/adr/0084-variant-builder-spellings-and-libvips-probe.md`, plus two
one-sentence italic pointer notes appended (nothing reworded) to the ends of
G5's and G6's text, in the form 0040 and 0069 already use
(`*Amended 2026-12-16 (#535): … see the amendment at the end.*`). Without
the pointers, G6 still reads "none is needed" to anyone who stops there. If
the coordinator wants a strictly end-of-file change, drop the two pointers;
nothing else depends on them.

The amendment section must state:

- **Slot-wait deadline: 10 s**, counted from the moment a build joins the
  queue. Past it: the build leaves the queue, holds no slot, and every
  request on it gets a 503. Why 10 s: the slowest measured healthy build is
  0.33 s p50 (24 MP at 1536), so about 60 healthy builds drain two at a time
  in 10 s; and 10 + 30 = 40 s keeps a request under the 60 s many proxies
  allow. Not remembered as a failure.
- **Timeout memory: 10 minutes per variant** (original key + spec + output
  type), from the moment the child was killed. In memory, per process, lost
  at restart (which is also how an operator clears it). At most **64**
  entries: expired entries are dropped whenever one is recorded, and if 64
  live entries remain the one that expires soonest is dropped. With the
  standard numbers at most 2 × (600 / 30) = 40 entries can be live, so the
  cap is a backstop. Why 10 minutes: a variant that always times out then
  costs one slot 30 s in every 630 s (under 5 %); a transient overload
  clears itself in 10 minutes without a restart.
- **Only child timeouts are remembered**, with the reasons in Understanding,
  and the unmeasured case from Risks named as not covered.
- **G5's table gains two rows:** "waited 10 s for a build slot" → 503,
  `warning` log; "timed out within the last 10 minutes" → 503, no child
  started, `debug` log (the `error` line was written when it timed out).
- **G2 addendum:** constants, no public knob; the `package` seam gains
  `slotWait`, `retryAfterTimeout` and `rememberedTimeouts`.
- **What was not measured:** nothing was run against real vips for this
  amendment; the behaviour is the builder's own and is proven with the fake
  vips on macOS and in `swift:6.2-noble`. The residual from Risks (several
  variants of one original) is stated.

## Files to Touch

- `Sources/CumulusCore/Storage/VariantBuilder.swift` — `VariantBuilderSettings`
  gains `slotWait`, `retryAfterTimeout`, `rememberedTimeouts` (defaulted
  `init` parameters, so the three existing call sites compile unchanged;
  `standard` = 10 s, 10 min, 64). The actor gains: identified slot waiters
  with an expiry timer, a timeout memory, the memory check in `build`, the
  failed-acquire arm in `perform`, and an internal `load` snapshot for
  tests. The type's doc comment is corrected ("Not cached as a failure" no
  longer holds for timeouts; "wait their turn" gains the deadline).
  **`runChild` (lines 182-226) is not edited** (#536 owns it).
- `Sources/CumulusCore/Storage/VariantBuildError.swift` — two cases,
  `slotWaitTimedOut` and `timedOutRecently`, with one-line descriptions; the
  header comment names all three 503 cases.
- `Sources/CumulusCore/Storage/AttachmentMiddleware.swift` — two more typed
  `catch` arms answering 503 with truthful log lines; the `.timedOut` line
  says the variant is not tried again for the period; the doc comment's
  "the next request tries again" is corrected.
- `Tests/CumulusCoreTests/VipsTestSupport.swift` — `FakeVips.Mode.hangOn(specs:)`
  (hang for named specs, copy for the rest, pids appended to `pids`);
  `useFakeVips` passes the three new settings through with defaults.
- `Tests/CumulusCoreTests/VariantBuilderTests.swift` — `withFake` takes the
  new settings; five new tests; `hungVipsIsKilled` loses its last four
  lines (see Test Strategy); `failedBuildLeavesNoVariant` gains one
  assertion.
- `docs/adr/0084-variant-builder-spellings-and-libvips-probe.md` — the
  appended amendment and the two pointer notes (ADR Coverage).
- `docs/issues/m5/README.md` — a ticked line after the `#531` line in
  #438's group: `- [x] #535 — Gap: a slow-failing variant build holds build
  slots and the slot wait has no deadline (found reviewing #532; ADR 0084
  amended 2026-12-16)`.
- `.claude/skills/cumulus-conventions/SKILL.md` (line ~1204) — **outside
  the scope the coordinator listed; flagged.** Its sentence "A timeout is a
  503 … and the next request tries again" becomes false for timeouts. One
  sentence to add: a timed-out variant answers 503 for 10 minutes without a
  rebuild, and a build that waits 10 s for a slot is a 503. If the
  coordinator refuses the file, file a docs chore instead and say so in the
  PR body; do not leave it silently stale.

Not touched: `ChildCommand.swift`, `AttachmentStore.swift`,
`AttachmentBootHandler.swift`, `AttachmentBootTests.swift`,
`AttachmentServingTests.swift`, ADR 0069, `docs/demos/m5/image-variants/`
(a record of what the probe measured then).

## Order of Operations

Heavy commands (`swift build`, `swift test`, `bin/check`, container builds)
go through `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 535 <cmd…>`.
The Docker VM is shared: name every container and volume `cumulus-535-…`,
remove only those, never restart Docker.

0. `git fetch origin && git rebase origin/master` on `issue-535-variant-slots`.
   *Verify:* `VariantBuilder.swift` still has `perform` / `acquireSlot` /
   `releaseSlot` as described above. If #536 has landed and changed them,
   stop and report.

1. **Settings and error cases.** Add the three settings fields (doc
   comments cite the ADR 0084 amendment) and the two error cases:
   - `slotWaitTimedOut` — "no build slot came free in time, so vips was not started"
   - `timedOutRecently` — "vips timed out building this variant recently, so it was not started again"

   *Verify:* `swift build`.

2. **The slot queue with a deadline** (`VariantBuilder`). The probed shape:

   ```swift
   private struct Waiter { let id: UInt64; let continuation: CheckedContinuation<Bool, Never> }
   private var waiting: [Waiter] = []
   private var nextWaiter: UInt64 = 0

   private func acquireSlot() async -> Bool {
       if running < settings.concurrency { running += 1; return true }
       let id = nextWaiter
       nextWaiter += 1
       let timer = Task { [slotWait = settings.slotWait] in
           do { try await Task.sleep(for: slotWait) } catch { return }
           self.expire(waiter: id)
       }
       let granted = await withCheckedContinuation { waiting.append(Waiter(id: id, continuation: $0)) }
       timer.cancel()
       return granted
   }

   private func expire(waiter id: UInt64) {
       guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
       waiting.remove(at: index).continuation.resume(returning: false)
   }

   private func releaseSlot() {
       if waiting.isEmpty { running -= 1 } else { waiting.removeFirst().continuation.resume(returning: true) }
   }
   ```

   The rules the implementer must keep, whatever the final spelling:
   - A waiter is **removed from `waiting` before its continuation is
     resumed**, in both `expire` and `releaseSlot`, in one synchronous
     actor step. So each continuation is resumed exactly once, and a waiter
     that expired can never be handed a slot.
   - `expire` does not touch `running` (the waiter never had a slot).
     `releaseSlot` hands its slot to the first waiter without touching
     `running`, or decrements it when nobody waits. Invariant: `running`
     equals the number of builds between a `true` from `acquireSlot` and
     their `releaseSlot`.
   - Waiter ids are never reused, so a timer that fires after its waiter was
     granted finds nothing and does nothing.
   - `perform` calls `releaseSlot()` **only** after `acquireSlot()` returned
     `true`. On `false` it clears `inFlight[destination]` and returns
     `.failure(.slotWaitTimedOut)`.
   - The build task stays unstructured and is never cancelled; requests
     still only `await task.value`. A request that goes away changes
     nothing in the builder.

   *Verify:* `swift build`; the existing suite still passes
   (`swift test --filter VariantBuilderTests`).

3. **The timeout memory** (`VariantBuilder`).
   `private var timedOutUntil: [String: ContinuousClock.Instant] = [:]`,
   keyed by destination path.
   - In `perform`, after `releaseSlot()` and before clearing `inFlight`: if
     the result is `.failure(.timedOut)`, record. Recording: drop every
     entry whose instant is not after now; while the count is at or above
     `rememberedTimeouts`, drop the entry with the earliest instant; then,
     if `rememberedTimeouts > 0`, store `now + retryAfterTimeout`.
   - In `build`, in the "no build in flight" arm, **after** the
     `isRegularFile(destination)` early return and before starting a task:
     if an entry exists and now is before it, `throw .timedOutRecently`;
     if it has passed, remove it and go on.
   - The order in `build` stays: join an in-flight build → file already
     there → remembered timeout → start. A file on disk always wins.
   - Add `var load: (running: Int, waiting: Int, inFlight: Int, rememberedTimeouts: Int)`
     (internal, doc comment "for the builder's tests").

   *Verify:* `swift build`.

4. **Middleware.** Two arms beside `catch .timedOut`, each returning
   `Response(status: .serviceUnavailable)`:
   - `.timedOut` (`error`, existing line plus the period): "Variant <spec>
     of attachment <key> was not built: vips ran past <timeout> and was
     killed; it is not tried again for <retryAfterTimeout>"
   - `.slotWaitTimedOut` (`warning`): "Variant <spec> of attachment <key>
     was not built: no build slot came free within <slotWait> (<concurrency>
     run at once)"
   - `.timedOutRecently` (`debug`): "Variant <spec> of attachment <key> was
     not built: vips timed out on it within the last <retryAfterTimeout>"

   Durations come from `builder.settings`, as the existing line does.
   No test pins these strings today (grep `ran past` in `Tests/`: none).
   Correct the doc comments in the three source files.

   *Verify:* `swift build`, `swift format lint --strict` on the three files.

5. **Fake vips.** `case hangOn(specs: [String])`: after the `count` line,
   if the output's basename starts with one of `specs` followed by `.`, the
   script appends `$$` to `$D/pids` and `exec /bin/sleep 600`; otherwise it
   copies as `.copy()` does. Its `description` is `"hangOn"`. `useFakeVips`
   and `withFake` gain `slotWait`, `retryAfterTimeout`, `rememberedTimeouts`
   parameters defaulting to the standard values. New tests never rewrite
   the script mid-test (that is what #531's ETXTBSY needs).

6. **Tests** (Test Strategy). *Verify:* `swift test --filter VariantBuilderTests`
   three times in a row, then `swift test --filter "Variant|Vips|Attachment"`.

7. **Mutant check** (not committed): each row of the table in Test Strategy
   must fail the named test with `--filter VariantBuilderTests`. Report the
   table in the PR body.

8. **ADR 0084 amendment and pointer notes; ledger line; SKILL sentence.**
   *Verify:* `git diff docs/adr/0084*` shows only added lines.

9. **Gates.** `bin/check` (state the result in the PR body). Then the
   container run: `swift:6.2-noble`, source from
   `git archive "$(git write-tree)"` after staging (never macOS `tar`),
   extracted on the container's own filesystem or a named volume
   `cumulus-535-src`, then
   `timeout 3600 swift build --build-tests -j 3` (the Swift 6.2 existential
   hang, #194, is why the timeout is there) and
   `swift test --skip-build --filter "Variant|Vips|Attachment|ImageSniffer"`.
   No vips is installed there: the real-vips tests skip, which is expected
   and must be said in the PR body. The `Corrupted JSON` line is harmless
   (ADR 0017). A 500 with "Text file busy" from a fake-vips test is #531:
   re-run and say so.

10. Commit (imperative subject; body says M5), PR against `master`.

## Test Strategy

Swift Testing, in the existing suite `VariantBuilderTests` ("Variant
builder"), all through the fake vips; none needs real vips or Mongo. Typed
cases are asserted by calling the builder directly
(`try #require(app.cumulus.attachments.configuration).builder`, then
`await #expect(throws: VariantBuildError.slotWaitTimedOut) { try await builder.build(…) }`);
the 503 mapping is asserted through `app.testing().sendRequest`.

**No test asserts an upper wall-clock bound.** Async tests in this package
share a cooperative pool that other suites stall for seconds. Order is
proven by state instead: "C was answered while A was still in flight" is
`load.inFlight == 1` and one line in `pids`, not a stopwatch. Polling loops
(waiting for `pids` to have N lines) give up after 30 s with a failed
`#require`, so a broken build fails instead of hanging. Hung children are
ended by the test with `kill(pid, SIGKILL)` (the build then fails
`signalled`, a 500), with the child timeout left at 30 s so it cannot fire
mid-test; only the tests about the timeout memory use a short real timeout.

New tests:

1. `aHungVariantDoesNotStallOthersPastTheDeadline` — criterion 1.
   Concurrency 2, `hangOn` specs a and b, `slotWait` 50 ms. Start requests
   for a and b; wait for two `pids` lines. `GET` variant c → 503. Then:
   `count` has two lines (no child ran for c); `load` is running 2, waiting
   0, inFlight 2 (a and b were still building when c was answered). Kill
   both pids; a and b answer 500; `load` is all zeros. `GET` c again → 200
   (a slot-wait failure is not remembered, and both slots came back).
2. `theSlotQueueDeadlineFires` — criterion 3 and the accounting. Concurrency
   1, `hangOn` a, `slotWait` 50 ms. With a hung: three different variants
   and a second request for one of them, concurrently, straight on the
   builder → all four throw `.slotWaitTimedOut`; `count` has one line;
   `load` is running 1, waiting 0, inFlight 1. Kill a → `.signalled`;
   `load` is running 0 (not −1), waiting 0, inFlight 0. Then two variants
   in sequence build (200 through HTTP).
3. `aTimedOutVariantIsNotRebuiltWithinThePeriod` — criterion 2. `hangOn` a,
   timeout 300 ms, `retryAfterTimeout` 60 s. First request → 503 and
   `.timedOut` path; `pids` has one line. Then one request and eight
   concurrent ones for a → all 503, and a direct call throws
   `.timedOutRecently`; `pids` and the a-lines of `count` are still one;
   `load.running == 0`, `rememberedTimeouts == 1`. Variant b of the same
   original → 200 (the memory is per variant, and the slots are free).
4. `aTimedOutVariantIsTriedAgainAfterThePeriod` — timeout 200 ms,
   `retryAfterTimeout` 100 ms. a → `.timedOut`; `Task.sleep` 150 ms (a
   lower bound is all that matters); a → `.timedOut` again and `pids` has
   two lines.
5. `rememberedTimeoutsAreBounded` — concurrency 1, `hangOn` a, b, c,
   timeout 200 ms, `retryAfterTimeout` 60 s, `rememberedTimeouts` 2. a, b,
   c time out in turn; `load.rememberedTimeouts == 2`; b and c throw
   `.timedOutRecently`; a (the oldest, dropped) starts a child again
   (`pids` has four lines).

Existing tests that change, and why that is not a regression:

- `hungVipsIsKilled` — delete its last four lines ("Not cached as a
  failure: with a working vips the same URL builds"). That pinned ADR 0084
  G6 for a timeout, which the amendment reverses; tests 3 and 4 replace it.
  Retitle to drop nothing else; the kill, the 503 and the cleanup stay.
- `failedBuildLeavesNoVariant` — add `load.rememberedTimeouts == 0` after
  the loop. Its existing `count == attempt` already pins "other failures
  are tried again"; it must keep passing untouched otherwise.
- `buildsAreBoundedToTheLimit` — add `load` all zeros at the end (the
  granted-waiter path leaves nothing behind).

Mutants for step 7 (each must fail the named test):

| Mutant | Fails |
|---|---|
| `perform` calls `releaseSlot()` after a failed `acquireSlot()` | 2 (`running == 0`) |
| `expire` resumes without removing the waiter | 2 (double resume traps) or 1 |
| `expire` decrements `running` | 1 (`running 2`) |
| failed acquire leaves `inFlight[destination]` set | 1 (`inFlight`, then c never builds) |
| every failure is recorded, not only `.timedOut` | `failedBuildLeavesNoVariant` |
| `.slotWaitTimedOut` is recorded | 1 (c → 200) |
| memory keyed by attachment key, not destination | 3 (b → 200) |
| expired entries never dropped | 4 |
| no cap | 5 |
| memory check removed from `build` | 3 |

No goldens change. No generator changes, so no
`CUMULUS_GENERATOR_BUILD` run.

## Non-Goals

- **Per-request deadlines** (racing each request's `await task.value`
  against a timer). The queue deadline already bounds every request at
  40 s, and per-request timers are exactly what creates "requester gone,
  build still counted" states.
- **A cap on the queue's length.** Coalescing bounds it at one entry per
  distinct variant (stored images × registered variants), and the deadline
  bounds each entry's stay at 10 s.
- **Remembering non-timeout failures**, or keying the memory by original
  instead of by variant. See Risks; either is a follow-up with a
  measurement, not part of this.
- **`Retry-After` on the 503**, or any `Cache-Control` on it.
- **Persisting or sharing the memory** (Mongo, disk, across processes).
  Prose runs one server process.
- **An injected clock type.** Durations in the settings are enough to make
  every test fast and one-sided; a clock parameter is unused surface.
- **Any public setting** for the three numbers (0084 G2 stands).
- **Editing `runChild`, the rename, scratch cleanup, the purge race or
  stale `*.tmp.*` sweeping**: all #536.
- **A warm-up job** (the issue's own out-of-scope; 0069 decision 6 stands).
- **Fixing #531** (ETXTBSY) or changing `ChildCommand`.
- **Re-running the container probe or editing
  `docs/demos/m5/image-variants/`**, and editing ADR 0069.

## Risks

- **Several variants of one bad original.** The memory is per variant, as
  required. An original whose every variant times out can still take
  9 × 30 s = 270 slot-seconds per 10 minutes if all nine Prose variants are
  requested, and can hold both slots for up to 135 s at a stretch; builds
  queued in that stretch get a 503 after 10 s, then succeed on a later
  request. That is bounded and far better than today, but not zero. The
  amendment states it. Follow-up if it is ever seen: remember the original
  after two of its variants time out.
- **Failures that take seconds but not 30 s** are not remembered and are
  retried per request. None has been measured (the truncated 24 MP JPEG
  fails in 0.063 s); a corrupt large PNG that fails late might take longer.
  0084 G6's own 1 s rule is the trigger for a follow-up; the amendment
  names the case as unmeasured. Storing the error with the entry is the
  small extension if it is needed.
- **Development.** The memory also applies in development and testing: a
  developer whose vips hung waits 10 minutes or restarts the server. The
  `error` log line says so.
- **Test determinism.** The slot tests depend on a hung child staying hung;
  that is why they keep the 30 s child timeout and kill by pid. The memory
  tests depend only on lower bounds. If a test still flakes under
  `bin/check`'s full parallel run, the fix is a state check, never a longer
  sleep or a time bound.
- **Leftover `sleep 600` children.** A test that fails between starting a
  hung child and killing it leaves the child until the 30 s timer fires (or
  for 10 minutes if the test process exits first). Kill the pids in a
  `defer`-style cleanup in the two slot tests.
- **#531 on Linux.** Every fake-vips test runs a script it just wrote; a
  spurious "Text file busy" 500 is possible in the container run. New tests
  add no mid-test rewrite. Re-run, cite #531.
- **#536 overlap.** It edits `runChild` near line 209 and may add an
  original re-check. This plan's edits are in `build`, `perform`,
  `acquireSlot`, `releaseSlot` and new members only; whichever merges
  second rebases with no shared hunk expected.
- **Log volume.** Each coalesced request on a timed-out build logs its own
  `error` line (existing behaviour). Remembered hits log at `debug` so a
  hot URL does not write an `error` line per request for 10 minutes.

## Complexity Assessment

**medium** (the issue's `complexity:high` is one step too high). About 80
source lines in one actor plus two enum cases and two `catch` arms, no new
API, no ADR beyond an amendment, no migration, and the concurrency shape is
already probed on both toolchains. What keeps it above low is that the slot
accounting must be exactly right under actor reentrancy and that the tests
must prove ordering without wall-clock bounds. It would be high only if
per-request deadlines were chosen.

## Amendment after review (2026-12-16, PR #542)

The owner approved fixing the review's non-blocking findings and nits (review: https://github.com/nwwatson/cumulus/pull/542#issuecomment-7795471259). No behaviour changes.

1. In `docs/adr/README.md`, change the index title for 0084: replace "no negative cache" with "timeouts remembered and the slot wait bounded (amended 2026-12-16)". This is the index, not the ADR body.
2. In `Tests/CumulusCoreTests/VariantBuilderTests.swift`, add a committed test, `grantsAndExpiriesMixWithoutLosingASlot`. It uses a `.copy(milliseconds: 20)` fake vips, concurrency 2, 40 stored PNGs with 2 coalesced requests each, and `slotWait` values of 0, 1, 20, 40, 80 and 160 ms, three rounds each. It asserts that:
   - every outcome is a success or `.slotWaitTimedOut`;
   - `builder.load` returns to all zeros after each round;
   - the fake's `count` lines equal the variant files on disk.
   It must not assert any wall-clock bound, and it should run in about 1 s. If it proves flaky or slow under the parallel gate, cut the rounds or the counts rather than add timing assertions.
3. Reflow the long doc line at `Sources/CumulusCore/Storage/VariantBuildError.swift:3`.
4. Add a one-line comment at `VariantBuilder.swift` where the timer `Task` is created (about line 213). It says the timer is isolated to the actor, so it cannot run until `acquireSlot` suspends, which is after the waiter is appended.
5. **Flaky `pids` counts (found while verifying items 1–4).** `aTimedOutVariantIsNotRebuiltWithinThePeriod`, `aTimedOutVariantIsTriedAgainAfterThePeriod` and `rememberedTimeoutsAreBounded` give the builder a 200–300 ms child timeout. Under gate load the builder can kill the fake vips shell before it reaches `echo $$ >> "$D/pids"`, so the count comes up short: 3 failures in 7 gated runs, with or without the new test. The fix is in the tests only:
   - raise those three tests' child timeout to 1 s;
   - in the `hangOn` fake, record the pid as the first command of the script (before the env dump), so the window before the record is as small as possible;
   - wherever a test counts `pids` after a `.timedOut` outcome, first wait for the expected count with the existing `waitForPids` helper (bounded), rather than reading the file once. `waitForPids` must not hide a regression: a count *above* the expected value still fails.
   Builder code is unchanged.
