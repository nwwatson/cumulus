---
title: "Queue: recurring jobs — declared schedules enqueued once per tick across processes"
labels: [complexity:high, area:queue, kind:feature]
depends_on: [01-design-queue, 04-queue-enqueue-claim-retry, 05-queue-worker-lifecycle]
---
## Milestone & why now
M3. The acceptance line is a *scheduled* newsletter: something must wake
every minute and send what is due. Prose's `config/recurring.yml`:
`publish_scheduled_posts` and `send_scheduled_newsletters` "every
minute"; `send_weekly_digests` at `0 8 * * 1` and `send_monthly_digests`
at `0 8 1 * *`, both `SendDigestsJob` with an argument, in the server's
time zone (UTC in the image).

## App-developer API
As the queue ADR settles it. Its sketch:
```swift
app.cumulus.queue.recurring {
  Every(.minute, PublishScheduledPostsJob())
  Every(.minute, SendScheduledNewslettersJob())
  Cron("0 8 * * 1", SendDigestsJob(frequency: .weekly))
  Cron("0 8 1 * *", SendDigestsJob(frequency: .monthly))
}
```

## Rails analogue / deliberate divergence
Solid Queue recurring tasks (`config/recurring.yml`, Fugit schedules,
one `recurring_executions` row per task and run time). Divergence: the
schedule is a Swift declaration naming a job value, so a schedule for a
job type that no longer exists does not compile. Natural-language
schedules ("every day at 3am") are not parsed.

## Acceptance Criteria
- [ ] A schedule due at a tick enqueues its job once; test
      `dueScheduleEnqueuesOnce` (injected clock).
- [ ] Two schedulers on one database enqueue one job per tick between
      them, enforced by a unique key on (schedule, tick), not by timing;
      test `twoSchedulersEnqueueOneJob`.
- [ ] A tick missed while no scheduler ran is handled as the ADR says
      (run late once, or dropped); test names the rule.
- [ ] If the ADR keeps cron strings: five-field expressions with `*`,
      numbers, lists, ranges and steps compute the next run correctly,
      including day-of-month/day-of-week interaction and month ends; an
      invalid expression is refused at boot naming the expression and
      the field; tests `cronNextRun…`, `invalidCronIsRefusedAtBoot`. If
      the ADR chose typed schedules instead, the same boundaries are
      tested through them.
- [ ] Schedules are evaluated in the ADR's time zone, and a test crosses
      a daylight-saving boundary if that zone can have one.
- [ ] The same job type can be scheduled twice with different arguments
      (the two digests) without sharing a key; test
      `sameJobTwoSchedules`.
- [ ] The scheduler runs wherever the ADR says (with the workers) and
      stops on shutdown without enqueuing a partial tick.
- [ ] `cumulus routes`-style visibility: the ADR's way to list declared
      schedules prints each with its next run, or the ADR records that
      none is needed.

## Tests
Unit tests for schedule arithmetic; Mongo integration for the
once-per-tick guarantee.

## Out of scope
- Schedules edited at runtime or stored in the database.
- Seconds-resolution schedules.
- Pruning of the tick records beyond what the ADR says.
