# Issue #435: Queue: `.daily` recurring cadence

Planned 2026-12-16 against `master` at `e898a5e` (the worktree was level
with `origin/master`). Step 0 of the Order of Operations re-checks that.

## Understanding

`Recurring` (`Sources/CumulusQueue/Recurring.swift`) has three cadences:
`everyMinute`, `weekly` and `monthly`. Prose schedules a fourth kind of
job, `SyncStripeSubscriptionJob`, "every day at 3am"
(`prose-rails/config/recurring.yml:24-26`; the server time zone is UTC,
`config/application.rb` leaves `config.time_zone` commented out). The M5
port of that job (#460, draft 33) needs to write
`.daily(hour: 3, SyncStripeSubscriptionJob())`.

The issue asks for exactly that one cadence:

- a public constructor `Recurring.daily(hour:minute:_:)`, `minute`
  defaulting to 0;
- a `Cadence.daily(hour:minute:)` case with its UTC tick arithmetic, its
  key `"<JobName> daily HH:MM"`, and the existing hour and minute traps;
- doc and ADR/PRD wording that names `.daily`;
- unit tests and one Mongo integration test.

Everything else about schedules is cadence-agnostic and already built. I
checked this rather than trusting the issue:

- `Recurring.Cadence` is switched on in three places only, all inside
  `Recurring.swift`: `key`, `latestTick(atOrBefore:)` and
  `nextTick(after:)`. `grep -rn "cadence\|\.everyMinute\|\.weekly\|\.monthly" Sources`
  finds no other use outside doc comments.
- The scheduler (`RecurringScheduler.swift`), the store
  (`RecurringStore.swift`), the boot check
  (`JobQueue.checkSchedules()`, `JobQueue.swift:307-319`) and
  `runRecurring(at:)` (`Sources/CumulusTesting/JobQueue+RunRecurring.swift`)
  read only `schedule.key`, `schedule.job`, `schedule.jobType`,
  `latestTick` and `nextTick`. So "missed tick runs once, late", "a new
  schedule does not run its past tick" and "duplicate key refused at
  boot" hold for `.daily` with no change to those files. The tests below
  prove it; the implementer must not edit them.

Two interpretations I am planning against, both flagged:

1. **"ADR 0040's decision 6 line is updated" means an appended, dated
   amendment note, not a rewrite.** `docs/adr/README.md` says records are
   "never edited after acceptance". ADR 0040 already carries the house
   form for the cases where a later issue changes a fact in it: an italic
   `*Amended YYYY-MM-DD (#NNN): …*` note placed directly after the
   sentence it amends (see lines 371-374 and 475-477 of
   `docs/adr/0040-queue.md`). The plan uses that form. The original
   sentence stays.
2. **The cumulus-conventions skill is not touched.**
   `.claude/skills/cumulus-conventions/SKILL.md:461-462` also lists the
   three cadences. The issue does not name it, and the brief for this plan
   confines the change to the schedule code, docs and tests the issue
   names because #481 (public delayed enqueue) is waiting on this and
   will edit the same queue paragraph of the skill. It is left stale on
   purpose and called out under Non-Goals as a one-line follow-up. If the
   reviewer wants it in this PR instead, it is one clause; do not do it
   without being asked.

The issue is implementable as written. No prerequisite is missing.

## Milestone

M5 (PRD §5). The Prose need: `SyncStripeSubscriptionJob` runs "every day
at 3am" (`config/recurring.yml:24-26`), ported by #460 (draft 33), which
lists #435 as a dependency in `docs/issues/m5/README.md` (line 540).
prose-swift cannot declare that schedule today.

## ADR Coverage

ADR 0040 (`docs/adr/0040-queue.md`), decision 6, covers it: "Schedules are
values … `.daily` arrives with M5's Stripe sync" (line 299), and the same
decision fixes the rules a new cadence inherits — UTC only, typed value,
key = stored job name + cadence, duplicates refused at boot, missed ticks
run once late, first sight records and does not run. The constructor has
the same shape as the two the ADR lists at lines 158-159
(`hour: Int, minute: Int = 0, _ job: some Job`). No `/design-api` run is
needed and no new ADR is written.

## Files to Touch

Source (one file of behaviour, one of doc comment):

- `Sources/CumulusQueue/Recurring.swift` — add `Cadence.daily(hour:minute:)`;
  add `public static func daily(hour:minute:_:)` with a `///` doc; add the
  `.daily` arm to `key`, `latestTick(atOrBefore:)` and `nextTick(after:)`;
  add a `day` constant beside `minute` and `week`; add a daily line to the
  type's doc example and a daily example to `key`'s doc comment.
- `Sources/CumulusQueue/JobQueue.swift` — doc comment only: add a daily
  entry to the `recurring` property's example (lines 79-83). No code
  changes in this file.

Tests:

- `Tests/CumulusQueueTests/RecurringScheduleTests.swift` — new arithmetic,
  key, trap and boot cases for `daily`; three daily schedules added to the
  existing bracketing test; the header comment's "three cadences" becomes
  "four".
- `Tests/CumulusQueueTests/QueueRecurringTests.swift` — one new Mongo
  case for a daily schedule.

Docs:

- `docs/adr/0040-queue.md` — an appended `*Amended … (#435): …*` note after
  the "`.daily` arrives with M5's Stripe sync." sentence in decision 6
  (line 299). Nothing else in the record changes.
- `docs/PRD.md` — §4.5 (line 168): the cadence list
  "(`.everyMinute`, `.weekly`, `.monthly`, in UTC)" gains `.daily`.
- `docs/issues/m5/README.md` — tick the box on line 431,
  `- [ ] #435 (08-queue-daily-recurring)` → `- [x] …`, in the same PR
  (CLAUDE.md progress-tracking rule). Leave the "Queue:" gap bullet at
  lines 59-62 and the table rows alone: they record the state M5 started
  from.
- `docs/plans/issue-435.md` — this file (already written).

Not touched, deliberately: `RecurringScheduler.swift`,
`RecurringStore.swift`, `QueueError.swift`, `QueueBootHandler.swift`,
`Sources/CumulusTesting/*`, `QueueTestSupport.swift`,
`QueueSchedulerTests.swift`, `Sources/cumulus/AppTemplate/**` (its README
does not list cadences), `.claude/skills/cumulus-conventions/SKILL.md`.
`git diff --stat master` for the finished branch must list exactly the
seven changed files above plus this plan.

## Order of Operations

0. **Start level with master.** `git fetch origin master` and rebase if
   `git log --oneline HEAD..origin/master` prints anything. If the rebase
   touches `Recurring.swift`, `JobQueue.swift` or either test file, re-read
   them before continuing: other sessions are working near the queue.

1. **Add the cadence case.** In `Recurring.Cadence`, add
   `case daily(hour: Int, minute: Int)` between `everyMinute` and
   `weekly`. The file will not compile until steps 2-4 fill the three
   switches; that is the compiler listing the work.

2. **Add the constructor.** `public static func daily(hour: Int, minute: Int = 0, _ job: some Job) -> Recurring`,
   placed between `everyMinute` and `weekly`. Its body is the shape of
   `weekly`'s: call the existing private
   `validate("daily", type(of: job), hour: hour, minute: minute)`, then
   build the value. Do not change `validate`: with `"daily"` it already
   produces the required messages,
   `Recurring.daily for <JobName>: hour must be 0–23, got <n>` and
   `Recurring.daily for <JobName>: minute must be 0–59, got <n>` (en
   dashes, as in the existing messages). The `///` doc follows `weekly`'s:
   one sentence ("Enqueues `job` once a day, at `hour`:`minute` UTC."), a
   one-line example `.daily(hour: 3, SyncStripeSubscriptionJob())`, the
   trap sentence, and the Rails analogue:
   `schedule: every day at 3am` in `config/recurring.yml`.

3. **Add the key arm.** `"\(name) daily \(Self.clock(hour, minute))"`,
   giving `SyncStripeSubscriptionJob daily 03:00`. The other three arms
   must stay byte-for-byte: keys are the `_id` of stored
   `cumulus_recurring` documents. Add `SendDigestsJob daily 03:00`-style
   wording to the `key` doc comment's list of examples.

4. **Add the arithmetic.** Add `private static let day: TimeInterval = 86_400`.
   - `latestTick(atOrBefore:)`: the anchor is the first tick after the
     epoch, `hour * 3_600 + minute * 60` seconds; the result is
     `anchor + floor((seconds - anchor) / day) * day`. This is the weekly
     arm's method with a one-day period and no weekday offset. `floor`
     (`.rounded(.down)`), not truncation, so instants before 1970 work —
     the bracketing test covers December 1969.
   - `nextTick(after:)`: `latest.addingTimeInterval(Self.day)`.
   No `Calendar` is needed: UTC has no daylight saving, and `Date` has no
   leap seconds, so every UTC day is 86,400 seconds. Do not rewrite
   `week` in terms of `day` or otherwise tidy the existing arms.

5. **Update the two doc examples.** In the `Recurring` type doc
   (`Recurring.swift:6-10`) and in `JobQueue.recurring`'s doc
   (`JobQueue.swift:79-83`), add the line
   `.daily(hour: 3, SyncStripeSubscriptionJob()),` after the `everyMinute`
   line. Verify: `swift build` is clean (warnings are errors).

6. **Unit tests** in `RecurringScheduleTests.swift` (see Test Strategy for
   each case and its pinned values). Verify:
   `swift test --filter RecurringScheduleTests`.

7. **Integration test** in `QueueRecurringTests.swift`. Verify with Mongo
   up: `swift test --filter QueueRecurringTests`. Confirm the new case ran
   and was not skipped.

8. **Mutant check (do it, then undo it; record the result in the PR
   body).** Each of these one-line mutations of the `.daily` arithmetic
   must fail at least one new test; restore the code after each:
   - period 86,400 → 3,600 (an hourly cadence) — killed by `nextTickDaily`
     and by the integration case's "one hour later, still one job" check;
   - period 86,400 → 7 × 86,400 (weekly) — killed by `nextTickDaily` and by
     the integration case's "one day later, two jobs" check;
   - drop `minute * 60` from the anchor — killed by `nextTickDailyWithMinute`;
   - `.rounded(.down)` → `.rounded(.towardZero)` — killed by the bracketing
     test's 1969 instants;
   - key `"daily"` → `"weekly"` or dropping the zero pad — killed by
     `scheduleKeys`.

9. **Docs.**
   - `docs/adr/0040-queue.md`, decision 6: directly after the sentence
     "`.daily` arrives with M5's Stripe sync." insert, in the paragraph's
     flow, a note of this shape (use the date the change is made):
     `*Amended 2026-12-16 (#435): it has. `.daily(hour:minute:)` ticks once a day at that UTC time; its key is `<JobName> daily HH:MM`.*`
     Re-wrap the paragraph if needed; change no other sentence.
   - `docs/PRD.md` line 168: `(`.everyMinute`, `.weekly`, `.monthly`, in UTC)`
     → `(`.everyMinute`, `.daily`, `.weekly`, `.monthly`, in UTC)`. Change
     nothing else on that (very long) line; check with
     `git diff --word-diff docs/PRD.md`.
   - `docs/issues/m5/README.md` line 431: tick the box.

10. **Gate.** `swift format` the two Swift source files and two test files
    (`swift format -i`, never hand-align), then `bin/check` with MongoDB
    reachable, and state the result in the PR body. The CLI generator is
    not touched, so `CUMULUS_GENERATOR_BUILD=1` is not needed. Stage
    explicit paths only. Commit message: imperative subject, body says it
    serves M5 (#435, pulled by Prose's daily Stripe sync, #460).

## Test Strategy

All Swift Testing. `daily` is pure arithmetic plus the existing scheduler,
so there are no goldens and no generator tests. The helpers named here
already exist in the two files: `utc(y, m, d, h, mi, s)`, `TickCase`,
`check(_:_:)`, `TickJob`, `DigestJob`, `RenamedJob` in
`RecurringScheduleTests.swift`; `t0` (`2027-01-15 08:00:00 UTC`, a Friday,
`Date(timeIntervalSince1970: 1_800_000_000)`), `seconds(_:)`, `withQueue`,
`RecordingJob`, `newToken()`, `lastRunAt(_:on:)`, `recurringDocument(_:on:)`
and `storedJobs(_:)` in the queue tests.

### `RecurringScheduleTests` (suite "Recurring schedules", no database)

New cases, placed with their neighbours under the existing `MARK`s:

1. `nextTickDaily` — "daily at 03:00 ticks once a day, across month, year
   and leap-February ends". `check(.daily(hour: 3, TickJob()), …)` with
   these rows (instant → latest, next), all computed and checked while
   planning:

   | instant | latest | next |
   |---|---|---|
   | 2027-01-15 02:59:59 | 2027-01-14 03:00 | 2027-01-15 03:00 |
   | 2027-01-15 03:00:00 (exactly a tick) | 2027-01-15 03:00 | 2027-01-16 03:00 |
   | 2027-01-15 03:00:00.25 | 2027-01-15 03:00 | 2027-01-16 03:00 |
   | 2027-01-31 12:00 (month end) | 2027-01-31 03:00 | 2027-02-01 03:00 |
   | 2026-12-31 23:59:59 (year end) | 2026-12-31 03:00 | 2027-01-01 03:00 |
   | 2028-02-28 03:00 (leap year) | 2028-02-28 03:00 | 2028-02-29 03:00 |
   | 2028-02-29 02:59:59 | 2028-02-28 03:00 | 2028-02-29 03:00 |
   | 2028-02-29 12:00 | 2028-02-29 03:00 | 2028-03-01 03:00 |
   | 2027-02-28 12:00 (non-leap) | 2027-02-28 03:00 | 2027-03-01 03:00 |

2. `nextTickDailyWithMinute` — "daily with a minute ticks at that minute".
   `.daily(hour: 23, minute: 59, TickJob())`:

   | instant | latest | next |
   |---|---|---|
   | 2027-01-15 23:58 | 2027-01-14 23:59 | 2027-01-15 23:59 |
   | 2027-01-15 23:59 | 2027-01-15 23:59 | 2027-01-16 23:59 |
   | 2027-01-16 00:00 | 2027-01-15 23:59 | 2027-01-16 23:59 |

   Add one row for `.daily(hour: 0, TickJob())` (midnight, the anchor-zero
   edge): instant 2027-01-15 00:00 → latest 2027-01-15 00:00, next
   2027-01-16 00:00.

3. `nextTickBracketsTheInstant` (existing, extended) — add
   `.daily(hour: 3, TickJob())`, `.daily(hour: 0, minute: 0, TickJob())`
   and `.daily(hour: 23, minute: 59, TickJob())` to its `schedules` array.
   The existing instant set (400 steps of 26,597.5 s from 2026-11-01 and
   from 1969-12-20) and its five expectations then cover `daily`
   unchanged, including pre-epoch instants. This edits an existing test by
   adding rows only; no existing expectation changes.

4. `scheduleKeys` (existing, extended) — add:
   - `Recurring.daily(hour: 3, TickJob()).key == "TickJob daily 03:00"`
   - `Recurring.daily(hour: 3, minute: 5, TickJob()).key == "TickJob daily 03:05"` (zero-padded minute)
   - `Recurring.daily(hour: 23, minute: 30, RenamedJob()).key == "LegacyName daily 23:30"` (stored name, not type name)

   The existing eight expectations stay as they are; they are the pin that
   stored keys did not change.

5. `dailyHourOutOfRangeTraps` and `dailyMinuteOutOfRangeTraps` — exit
   tests in the exact form of `hourOutOfRangeTraps` /
   `minuteOutOfRangeTraps`:
   `await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) { _ = Recurring.daily(…) }`,
   with the stderr text checked inside `#if DEBUG` and `_ = (…)` in the
   `#else` (a `preconditionFailure` message is debug-only). Values and
   pinned text:
   - `daily(hour: 24, TickJob())` → `Recurring.daily for TickJob: hour must be 0–23, got 24`
   - `daily(hour: -1, RenamedJob())` → `Recurring.daily for LegacyName: hour must be 0–23, got -1`
   - `daily(hour: 3, minute: 60, TickJob())` → `Recurring.daily for TickJob: minute must be 0–59, got 60`
   - `daily(hour: 3, minute: -1, TickJob())` → `Recurring.daily for TickJob: minute must be 0–59, got -1`

   Write them as new test functions; do not add arms to the existing
   weekly/monthly trap tests (their titles say "on monthly and on weekly").

6. `dailyBootsBesideOtherCadences` — "a daily schedule boots beside a
   weekly one for the same job type". In `withApp`, set
   `recurring = [.daily(hour: 3, DigestJob(frequency: "daily")), .weekly(on: .monday, hour: 3, DigestJob(frequency: "weekly")), .daily(hour: 3, minute: 30, DigestJob(frequency: "later"))]`
   and `try await app.asyncBoot()`. The weekly entry shares the hour on
   purpose: the keys differ only by cadence word. The second daily shows
   two daily schedules at different times are distinct.

7. `duplicateDailyIsRefusedAtBoot` — "two daily schedules with the same
   job type and time are refused at boot". `recurring = [.daily(hour: 3, DigestJob(frequency: "a")), .daily(hour: 3, minute: 0, DigestJob(frequency: "b"))]`
   (one spelled with the default minute, one explicit — same key), then
   `#require(throws: QueueError.self) { try await app.asyncBoot() }` and
   expect it equal to
   `.duplicateSchedule(key: "DigestJob daily 03:00", first: "recurring[0] \(type)", second: "recurring[1] \(type)")`
   with `type = String(reflecting: DigestJob.self)`, as
   `duplicateScheduleIsRefusedAtBoot` does.

Also change the file's header comment "the UTC arithmetic of the three
cadences" to "four".

### `QueueRecurringTests` (suite "Queue recurring ticks", real MongoDB)

One new case under `// MARK: One scheduler`. The suite already carries
`.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }`,
so it skips cleanly without Mongo; `withQueue` gives the case its own
scratch database. No driver mock, no sleeping: instants are passed in.

`dailyScheduleEnqueuesOncePerDay` — "a daily schedule records its past
tick, then enqueues one job per daily tick, and once for several missed
days". Schedule: `Recurring.daily(hour: 8, RecordingJob(token: newToken()))`
(08:00 so that `t0` is a tick). Every pass is
`queue.runDueSchedules(at:unseen: .recordOnly, on: db)`, the scheduler's
own pass:

| pass at | expect |
|---|---|
| `seconds(-1)` (first sight) | 0 jobs; the document's `_id` is `"RecordingJob daily 08:00"`; `lastRunAt == seconds(-86_400)` |
| `t0` | 1 job, `availableAt == t0`; `lastRunAt == t0` |
| `seconds(3_600)` and `seconds(86_399)` | still 1 job; `lastRunAt == t0` |
| `seconds(86_400)` | 2 jobs; `lastRunAt == seconds(86_400)` |
| `seconds(4 * 86_400 + 5)` (three days missed) | 3 jobs, not 5; `lastRunAt == seconds(4 * 86_400)` |

This is the "one job per tick across two scheduler passes" test the issue
asks for (the `t0` and `t0 + 1 day` passes), with the first-sight and
missed-tick criteria pinned in the same case since they cost two more
passes and no new setup.

### Existing tests

No existing expectation changes and no existing test is deleted. Two
existing tests gain rows (`nextTickBracketsTheInstant`, `scheduleKeys`).
`QueueSchedulerTests`, the `runRecurring` cases and the soak are
untouched and must pass unchanged — that is the proof that the scheduler
and `runRecurring(at:)` needed no change.

## Non-Goals

- **No change to the scheduler, store, boot check, `QueueError`,
  `runRecurring(at:)` or `QueueTestSupport.swift`.** If something there
  seems to need a change for `.daily`, stop and report it: it means this
  plan's reading is wrong.
- **No hourly, cron, "every N", time-zone or day-of-week-set cadences**,
  and no generalising `Cadence` into period + anchor. One case.
- **No refactor of the existing arms** (`week` as `7 * day`, sharing an
  anchor helper between weekly and daily, moving `clock`). Existing keys
  and arithmetic stay byte-for-byte.
- **No public delayed enqueue** (`enqueue(_:at:)`) — that is #481, held
  until this lands. Do not touch `enqueue`, `JobStore` or ADR 0040 §11.
- **No `SyncStripeSubscriptionJob`**, no Stripe code, nothing in
  prose-swift. #460 adds the schedule to
  `app/config/configure.swift` when it ports the job.
- **No new ADR and no rewrite of ADR 0040's text.** One appended amendment
  note. Do not update the ADR's API sketch (lines 157-159), its Prose
  inventory (line 29) or its "PRD §4.5 now says" bullet (line 506): they
  record what was decided on the day.
- **No edit to `.claude/skills/cumulus-conventions/SKILL.md`** (lines
  461-462 list the three cadences). Left for a follow-up so this PR does
  not collide with #481's edit to the same paragraph; mention it in the PR
  body as a known one-clause follow-up (natural home: #460, the first
  port that writes `.daily`, or #481's doc pass).
- **No change to the generated app template** or its README.
- **No migration.** Nothing stored changes; a `.daily` schedule's document
  is created on first sight like any other.

## Risks

- **Stored keys.** A slip in the `key` switch that changes an existing arm
  would orphan every deployed schedule's `cumulus_recurring` document (the
  schedule would be "seen for the first time" and skip a tick). The
  untouched expectations in `scheduleKeys` and the literal `_id` checks in
  `QueueRecurringTests` guard it; do not edit them.
- **Exit tests cost wall-clock time.** Each `#expect(processExitsWith:)`
  spawns the test process again. Four more are in line with the six
  already in this suite; keep them to the four listed.
- **Debug-only trap text.** `preconditionFailure` prints its message only
  in debug builds; the stderr assertions must sit inside `#if DEBUG`, as
  the existing ones do, or a release test run fails.
- **Parallel sessions.** `JobQueue.swift` is the file #481 will change.
  This plan touches only five lines of one doc comment there, so a
  conflict is unlikely and trivial; step 0 handles drift. Keep the diff in
  that file to the doc example.
- **The ADR-edit reading.** If the reviewer reads "updated" as "rewrite
  the sentence", point to the amendment precedents in the same record
  (#335, #345, #303) and `docs/adr/README.md`.
- **PRD line 168 is one very long line.** An editor that re-wraps it makes
  the diff unreadable; change the one parenthesis only.
- **Linux.** Nothing here is platform-specific (no `Calendar`, no paths,
  no process handling beyond the existing exit-test form), so a
  `swift:6.2-noble` container run is not required for this issue.

## Complexity Assessment

low — one enum case, one constructor and three switch arms in a single
file whose other callers are cadence-agnostic, with the design already
reserved by ADR 0040; the bulk of the diff is tests.

## Amendment — review fixes (PR #488 review, 2026-12-16)

The review found no blocking issues. The owner approved fixing the non-blocking findings in the same PR:

1. `docs/issues/m5/README.md:59-60`: the Queue paragraph still says `Recurring` has
   "no `.daily`". Reword it so it says `.daily` landed with #435 (cadences:
   `everyMinute`, `daily`, `weekly`, `monthly`). Leave the delayed-enqueue sentences
   unchanged.
2. `docs/issues/m5/README.md`: after the `#481` line, add an unticked box for the
   follow-up: `.claude/skills/cumulus-conventions/SKILL.md`'s cadence list should name
   `.daily`, to be folded into #481, which edits the same paragraph.
3. `Sources/CumulusQueue/Recurring.swift` `key` doc comment: rewrap the example list so
   that no line is longer than the surrounding ones. Change only the wording's line
   breaks.
4. Commit the planner and reviewer agent-memory notes under `.claude/agent-memory/`
   (an orchestrator step).
5. In the PR body, change "daily beside weekly/monthly boots" to "daily beside weekly
   boots" (an orchestrator step).
