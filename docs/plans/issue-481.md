# Issue #481: Queue: public delayed enqueue — `enqueue(_:at:)` for ActivityPub's coalesced Update

## Understanding

Make delayed enqueue public. The queue can already store a job that is
claimable later: `JobQueue.enqueue(_:availableAt:on:)`
(`Sources/CumulusQueue/JobQueue.swift:264`) is `package`, used by retries'
tests and by the recurring scheduler. ADR 0040 §11 says it "becomes public
with the first caller"; the caller is draft 47 (#474), Prose's coalesced
ActivityPub Update.

What Prose does (read from source, not the issue's summary):

- `prose-rails/app/models/post/federatable.rb`: `UPDATE_DELAY = 2.minutes`;
  `federate_update` calls
  `FederatePostJob.set(wait: UPDATE_DELAY).perform_later("update", id, url, updated_at.to_f)`.
  Create and Delete are enqueued with no delay.
- `prose-rails/app/jobs/federate_post_job.rb`: an "update" job returns
  without sending when `post.updated_at.to_f > updated_at.to_f + 0.001`.
  Coalescing is inside the job; nothing is cancelled or rescheduled.
- `prose-rails/test/models/post/federatable_test.rb:21-23` asserts only that
  the enqueued job has an `at` (it is delayed), not the value.

So the framework need is exactly one thing: enqueue a job that no worker
claims before a given instant. Everything else is app code in #474.

**Spelling: `enqueue(_:at:)` with an absolute `Date`. No `after:`.**

```swift
/// Rails: FederatePostJob.set(wait: 2.minutes).perform_later(...)
try await req.queue.enqueue(
    FederatePostJob(postID: post.id, kind: .update, updatedAt: post.updatedAt),
    at: Date().addingTimeInterval(120))
// inside a job: at: job.now.addingTimeInterval(120)
```

Why `at:` and not `after:`, grounded in the code as it is:

1. The single implementation takes `availableAt: Date?`. `at:` forwards it
   unchanged, which is what acceptance box 6 ("thin wrapper") asks for.
   `after:` needs a `Duration` → `TimeInterval` conversion (today a private
   static in `JobRunner.swift:283`) and a clock read in the wrapper.
2. ADR 0040 §11 and draft 47 (`docs/issues/m5/47-…:53`) already write
   `enqueue(_:at:)`. The test calls are `performEnqueued(at:)` and
   `runRecurring(at:)`; a test that enqueues `at: due` drains with
   `performEnqueued(at: due)`, the same value, exactly.
3. With `after:` a test cannot know the stored instant (the wall clock at the
   call) and has to overshoot. With `at:` the app chooses the instant, so it
   can be a value the test also has.
4. Acceptance box 3 ("a time in the past is claimable at once") is a
   statement about an instant. A negative duration is a stranger thing to
   document.
5. `at:` covers both Rails spellings: `set(wait_until: t)` is `at: t`, and
   `set(wait: d)` is `at: now + d`. One method, per the issue.

Two things in the issue do not match the code. Neither blocks the work; both
are flagged for the owner at the plan gate.

- **The issue's sample `req.db.clock()` does not compile in an app.**
  `Database.clock` and `Database.withClock(_:)` are `package`
  (`Sources/CumulusData/Database.swift:27,39`), and so is `JobQueue.clock`
  (`JobQueue.swift:202`). App code has `Date()` in a request and `job.now`
  in a job. This plan does not widen any clock (see Non-Goals); the addendum
  says which "now" a caller uses.
- **"`enqueued` lists a delayed job with its `availableAt`"** is read as
  "lists a delayed job even though its `availableAt` is in the future".
  `enqueued(_:)` returns `[J]` and has no `availableAt` to show
  (`Sources/CumulusTesting/JobQueue+Enqueued.swift:26`); ADR 0047 §4 already
  says it does not filter on `availableAt`. Returning the instant would be a
  new public type with no ADR and no Prose need: the port proves the delay by
  behaviour (`performEnqueued()` does not run it, `performEnqueued(at: later)`
  does). The test in this PR checks the stored `availableAt` through the
  `package` `JobRecord`.

"The injected clock (ADR 0047)" is `queue.clock`, the package seam
`performEnqueued(at:)` sets for a drain; tests in this package set it with
`TestClock` (`Tests/CumulusQueueTests/QueueTestSupport.swift:160`). "The test
advances the clock" in an app test means passing a later instant to
`performEnqueued(at:)`. There is no other public clock control, and this plan
adds none.

## Milestone

M5 (PRD §5, "The long tail"), track E (integrations). Prose need:
`Post::Federatable#federate_update`'s `set(wait: 2.minutes)`, ported in #474
(draft 47), which lists this issue as a dependency.

## ADR Coverage

ADR 0040 §11 settles that delayed execution exists and that the method turns
public with its first caller. The public spelling is recorded in a new
addendum written in this PR: **ADR 0080**, "extends 0040 §11". No
`/design-api` run; the issue carries no `needs-adr`.

Number check (2026-12-16, master f8cddff): `docs/adr/` ends at 0077. 0078 is
taken by open PR #486 (`automated/adr-0078-mail-metadata`), 0079 by draft PR
#490 (`issue-436-core-multipart-form-decoding`). 0080 was free on every local
and remote branch. Parallel sessions are claiming numbers: the implementer
re-runs the check in step 1 and takes the next free number if 0080 is gone.

## Files to Touch

- `Sources/CumulusQueue/JobQueue.swift` — add
  `public func enqueue<J: Job>(_ job: J, at instant: Date) async throws`,
  forwarding to the `package` overload; share the "database connected" guard
  with `enqueue(_:)` through one private helper; fix the `package` overload's
  doc comment, which says there is no public delayed enqueue.
- `Sources/CumulusTesting/JobQueue+PerformEnqueued.swift` — doc comment only:
  one sentence in "Limits" that a job enqueued `at:` a later instant is left
  for a drain at or after it. No behaviour change.
- `Tests/CumulusQueueTests/QueueIntegrationTests.swift` — three cases for the
  public method (claim boundary, past instant, unregistered).
- `Tests/CumulusQueueTests/QueueTestHelperTests.swift` — two cases for
  `enqueued` and `performEnqueued` with a delayed job (the CumulusTesting
  helper tests live in this file; there is no `CumulusTestingTests` target).
- `docs/adr/0080-public-delayed-enqueue.md` — new addendum (content below).
- `docs/adr/README.md` — index line for 0080.
- `docs/adr/0040-queue.md` — one dated in-place note at the end of §11
  (line 484), in the form #435 used at line 299:
  `*Amended 2026-12-16 (#481): public as `enqueue(_:at:)`; ADR 0080.*`
  Nothing else in 0040 changes.
- `.claude/skills/cumulus-conventions/SKILL.md` — (a) owner's extra item 1,
  lines 461-462: the cadence list reads
  `[.everyMinute(…), .weekly(on: .monday, hour: 8, …), .monthly(on: 1, hour: 8, …)]`;
  insert `.daily(hour: 3, …)` after `.everyMinute(…)` (signature:
  `daily(hour:minute:_:)`, `Recurring.swift:95`). (b) In the Jobs bullet
  (line 453), after "enqueued with `try await req.queue.enqueue(…)`", one
  sentence: a job for later is `enqueue(_:at:)` (ADR 0080); it is an ordinary
  job record, and in a job the instant is built from `job.now`.
- `docs/issues/m5/README.md` — owner's extra item 2: tick line 433
  (`#481 (55-queue-public-delayed-enqueue)`) and line 434 (the "Follow-up to
  #435, fold into #481" box), appending "ADR 0080" to line 433.

## Order of Operations

1. **Claim the ADR number.** `git fetch origin`, then list
   `docs/adr/00[78]*` on every branch
   (`git for-each-ref refs/heads refs/remotes` + `git ls-tree`) and
   `gh pr list --state open`. Use 0080 if free, else the next free number,
   and use that number everywhere below.
2. **Write `docs/adr/0080-public-delayed-enqueue.md`**, copying the shape of
   0049 (`**Status:** accepted · 2026-12-16 · extends 0040 §11 and 0047`,
   "Pulling need (M5)", "The surface", "Decisions", "Rails analogue and the
   divergence", "Consequences"). It must state:
   - Pulling need: `post/federatable.rb`'s `set(wait: UPDATE_DELAY)`; first
     caller #474.
   - Surface: `public func enqueue<J: Job>(_ job: J, at instant: Date) async throws`
     on `JobQueue` (reached as `req.queue`, `app.cumulus.queue`, `job.queue`).
   - Decision 1, the spelling: absolute `at:`; the five reasons above;
     `after:` rejected.
   - Decision 2: the job is an ordinary `cumulus_jobs` record, `ready`, with
     `availableAt` = `instant` truncated to the millisecond and `enqueuedAt`
     = the queue's clock. Same claim, lease, retries, registry check and
     `QueueError.unregistered`. No scheduled-job table.
   - Decision 3: a past instant is stored as given, not clamped and not
     refused. It is claimable at once, and because claims go oldest
     `availableAt` first it is claimed ahead of jobs already waiting.
   - Decision 4: which "now". In a request `Date()`; in a job `job.now`
     (so a job run by `performEnqueued(at: x)` delays from `x`). The
     database and queue clocks stay `package`.
   - Decision 5, tests: `enqueued(_:)` lists the job (0047 §4, unchanged);
     `performEnqueued()` leaves it; `performEnqueued(at: t)` with
     `t >= instant` runs it. A delayed job enqueued during a drain is not
     run by that drain.
   - Limits: "not before", never "exactly at" (poll interval, worker load);
     at-least-once still holds; no cancel, no reschedule, no uniqueness.
   - Each rule names the test case that pins it (names in Test Strategy).
3. **Index and note.** Add the README line; add the dated note to 0040 §11.
4. **Add the method** in `JobQueue.swift`, directly after `enqueue(_:)`:
   - Extract the existing guard-and-clock expression of `enqueue(_:)` into a
     private helper that returns the `Database` to stamp with
     (`clock.map { db.withClock($0) } ?? db`), trapping with the existing
     message when the database is not connected. Both public methods call it.
   - `enqueue(_:at:)` is one line: `try await enqueue(job, availableAt: instant, on: <helper>)`.
     No second insert path, no change to the `package` overload's body.
   - `///` doc: what it does, the Prose-shaped example, `QueueError.unregistered`
     thrown and nothing written, past instant claimable at once and ahead of
     waiting jobs, "not before" wording, use `job.now` inside a job, the
     pre-`connect()` trap, Rails analogue `set(wait_until:)` /
     `set(wait:).perform_later`, and the divergence (no scheduled-job table;
     ADR 0080).
   - Rewrite the `package` overload's comment: it is the single
     implementation behind both public calls.
   Verify: `swift build` clean (warnings are errors).
5. **Tests** (Test Strategy). Verify:
   `timeout 600 swift test --filter CumulusQueueTests`.
6. **Doc sentence** in `JobQueue+PerformEnqueued.swift`.
7. **Skill**: the `.daily` insertion and the delayed-enqueue sentence.
8. **Ledger**: tick both boxes in `docs/issues/m5/README.md`.
9. `swift format` on the touched Swift files, then `bin/check`; state the
   result in the PR body. Stage the files listed above by explicit path
   (never `git add -A`). Commit body names M5.

## Test Strategy

Swift Testing, real MongoDB through the existing `withQueue(jobs:)` scratch
database helper; both suites already carry
`.enabled("MongoDB unreachable …") { await TestDatabase.isReachable() }`, so
they skip cleanly. No mocked driver. All new cases call the **public**
`enqueue(_:at:)`, never the `package` overload.

`QueueIntegrationTests` ("Queue store and runner"), under `// MARK: Enqueue`:

- `delayedJobIsNotClaimedBeforeItsInstant` — set
  `app.cumulus.queue.clock = TestClock().now` (starts at `t0`); enqueue
  `RecordingJob` `at: seconds(120)`. The stored record has `state == .ready`,
  `availableAt == seconds(120)`, `enqueuedAt == t0`, `attempts == 0`.
  `JobStore.claim(at: seconds(119.999))` is `nil`;
  `JobRunner.runNext(at: seconds(120))` is `.succeeded` and `runs(token)` has
  one run. Model: `retriedJobIsNotClaimedEarly` (line 171).
- `delayedJobInThePastIsClaimableAtOnce` — clock at `t0`; an ordinary job
  placed at `t0`, then `enqueue(_:at: seconds(-3600))`. No throw; stored
  `availableAt == seconds(-3600)`; the first `claim(at: t0)` returns the
  past-dated job (pins "ahead of waiting jobs"), the second the other.
- `unregisteredJobIsRefusedAtDelayedEnqueue` —
  `enqueue(NotListedJob(), at: seconds(120))` throws
  `QueueError.unregistered(name: "NotListedJob")` and
  `JobRecord.count(on: db) == 0`. Copy of line 77's case.

`QueueTestHelperTests` ("Queue test helpers"):

- `enqueuedListsADelayedJob` — no injected clock;
  `due = Date().addingTimeInterval(120)`; after `enqueue(job, at: due)`,
  `enqueued(RecordingJob.self) == [job]` and the stored `availableAt` equals
  `due.snappedToBSONMillisecond`.
- `performEnqueuedLeavesADelayedJobUntilItsInstant` — same setup;
  `performEnqueued()` runs nothing and the job is still listed;
  `performEnqueued(at: stored.availableAt - 0.001)` runs nothing;
  `performEnqueued(at: stored.availableAt)` runs it once with
  `Run.now == stored.availableAt`, and the collection is empty.

Do not use `t0` (2027-01-15) as "the future" in the two helper cases: a
default-instant drain would start running the job after that date. Use
`Date()`-relative instants as above.

No existing test or golden changes. The CLI generator is untouched, so the
`CUMULUS_GENERATOR_BUILD=1` run is not needed. Check that no policy test
pins the public surface of `Sources/CumulusQueue` by count before pushing
(`DriverBoundaryTests` scans for driver type names only; `Date` is fine).

## Non-Goals

- No `enqueue(_:after:)`, and no second spelling of any kind.
- No public clock: `Database.clock`, `withClock(_:)` and `JobQueue.clock`
  stay `package`. If #474 turns out to need an injectable request clock,
  that is its own gap issue.
- No change to what `enqueued(_:)` returns (no `availableAt`, no new type),
  and no behaviour change in `performEnqueued(at:)`.
- No cancel, reschedule, unique-job or dedup key; no cron; no new stored
  field, index or state.
- No change to the `package` overload's signature or body, and no rewrite of
  its many test call sites to the public method.
- No edit to ADR 0040 beyond the one dated note; no edit to ADR 0047.
- No `FederatePostJob`, no prose-swift code (that is #474).
- No clamping of past instants and no upper bound on future ones.
- In the skill, only the two edits named; no other tidying.

## Risks

- **ADR number collision.** Two numbers past master are already claimed by
  open PRs; a third session may take 0080 before this merges. Step 1
  re-checks; a late collision is a rename of one file, the README line, the
  0040 note, the skill sentence, the ledger line and the doc comments.
- **`docs/issues/m5/README.md` and `docs/adr/README.md` merge conflicts.**
  PRs #491 and #493 edit the same ledger, and every in-flight ADR PR appends
  to the index. Expect a rebase; keep the edits to single lines.
- **Overload resolution.** `enqueue(job, on: db)` (package, `availableAt`
  defaulted) and `enqueue(job, at:)` differ by label, so there is no
  ambiguity; the build proves it.
- **The owner may prefer `after:`** or want `enqueued` to return the
  instant. Either changes the addendum and the wrapper, not the storage.
  Settle at the plan gate, before the ADR is written.
- **Wall-clock tests.** The helper cases use `Date()`; they compare against
  the stored value, never against a second `Date()` reading, so they do not
  race.

## Complexity Assessment

low-to-medium; I would label it **low** for code (a one-line wrapper over an
existing, tested insert path, plus five tests in existing suites) and accept
the issue's `complexity:medium` only because the PR also carries an ADR
addendum, an ADR number that can collide, and four doc/ledger edits.

## Amendment 1 — review fixes (PR #505 review, owner-approved 2026-12-16)

The owner approved fixing the Blocking finding and the non-blockers from the
PR #505 review. Scope:

1. **Blocking: "ahead of jobs already waiting" is false.** Claims sort by
   `availableAt` ascending (`JobStore.claim`), so a past-dated job runs ahead
   of waiting jobs with a *later* `availableAt` and behind those with an
   earlier one. Reword in all three places:
   - `docs/adr/0080-public-delayed-enqueue.md` decision 3 (0080 is not yet
     accepted on master, so it is edited in place).
   - The `///` on `JobQueue.enqueue(_:at:)`.
   - The title of the `delayedJobInThePastIsClaimableAtOnce` test. Strengthen
     that test so it covers both sides: with one job waiting at an earlier
     `availableAt` and one at a later one, the past-dated job is claimed after
     the earlier and before the later.
2. **Pin ADR 0080 decision 4** with one case in
   `Tests/CumulusQueueTests/QueueTestHelperTests.swift`. A job, run by
   `performEnqueued(at: x)`, calls `job.queue.enqueue(_:at: job.now + d)`.
   Assert that the stored `availableAt` is `x + d`: a drain at `x` doesn't run
   the follow-up, and a drain at `x + d` does. Reuse existing test job types
   and helpers where they fit. Name the test in 0080 decision 4's "Pinned by".
3. **`JobQueue.clock` doc**: say it stamps both public enqueues, ``enqueue(_:)``
   and ``enqueue(_:at:)``.
4. **ADR index order**: already resolved in merge fd9a1c4 (0078 then 0080).
   No work.
5. **Draft 47 staleness**: not this PR's (it belongs to #474's plan). No
   work.

Nits, folded in because they are one-line wording fixes:
- Rewrap the sentence added to `Sources/CumulusTesting/JobQueue+PerformEnqueued.swift`
  to its paragraph's width.
- Rewrap the `.daily` cadence line in `.claude/skills/cumulus-conventions/SKILL.md`
  so it fits its neighbours.
- In ADR 0080, write "0047 decision 4" for "0047 §4".

No API change and no new public type. Gate: `bin/check` on `cumulus_test_481`.
