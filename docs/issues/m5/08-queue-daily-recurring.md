---
title: "Queue: `.daily` recurring cadence"
labels: [complexity:low, area:queue, kind:feature]
depends_on: []
---
## Milestone & why now
M5. Prose runs `SyncStripeSubscriptionJob` "every day at 3am"
(`config/recurring.yml:25-27`): for each current membership with a Stripe
subscription id, it fetches the subscription and syncs it, logging and
skipping a failure (`sync_stripe_subscription_job.rb:4-13`). Draft 33
ports it.

`Recurring` has `everyMinute`, `weekly` and `monthly` only
(`Recurring.swift:55-59`). ADR 0040 decision 6 reserved this one:
"`.daily` arrives with M5's Stripe sync" (`0040-queue.md:299`). The
cadence is the reserved design, so no ADR is needed. prose-swift schedules
four jobs today (`app/config/configure.swift:34-39`).

## App-developer API
```swift
app.cumulus.queue.recurring = [
    .everyMinute(PublishScheduledPostsJob()),
    .everyMinute(SendScheduledNewslettersJob()),
    .daily(hour: 3, SyncStripeSubscriptionJob()),          // Rails: every day at 3am
    .weekly(on: .monday, hour: 8, SendDigestsJob(frequency: .weekly)),
    .monthly(on: 1, hour: 8, SendDigestsJob(frequency: .monthly)),
]
```

## Rails analogue / deliberate divergence
Solid Queue's `schedule: every day at 3am` in `config/recurring.yml`. The
divergences are ADR 0040's: a typed cadence, not a parsed string; UTC
only; a tick missed while the app was down runs once, late, where Solid
Queue drops it.

## Acceptance Criteria
- [ ] `Recurring.daily(hour:minute:_:)` exists, `minute` defaulting to 0,
      with a `///` doc naming the Rails analogue, in the style of
      `weekly` and `monthly`.
- [ ] `Cadence` gains `.daily(hour:minute:)`. `latestTick(atOrBefore:)`
      and `nextTick(after:)` compute it in UTC: the tick at or before an
      instant, and 86,400 seconds later.
- [ ] An `hour` outside 0–23 or a `minute` outside 0–59 traps, naming the
      job and the value, through the existing `validate`.
- [ ] The key is `"<JobName> daily HH:MM"`, for example
      `SyncStripeSubscriptionJob daily 03:00`. Existing keys do not change:
      they are stored (`Recurring.swift:126-130`).
- [ ] A daily schedule and a weekly one for the same job type boot
      together; two daily schedules with the same job type and time are
      refused at boot as duplicates.
- [ ] The scheduler and `runRecurring(at:)` need no change beyond the
      cadence: a missed daily tick runs once, late, and a new daily
      schedule does not run its past tick (ADR 0040 decision 6).
- [ ] ADR 0040's decision 6 line ("`.daily` arrives with M5's Stripe
      sync") and PRD §4.5's cadence list are updated to name `.daily`.
- [ ] `Recurring`'s doc example and `JobQueue.recurring`'s
      (`JobQueue.swift:81-82`) show a daily entry.

## Tests
Unit tests in `RecurringScheduleTests`, Swift Testing:
- `daily` ticks once a day at its time, across month, year and
  leap-February ends, and an instant exactly at a tick is its own latest
  tick;
- the bracketing property (`latest <= instant < next`) over the existing
  instant set, for `daily`;
- the key format, including a zero-padded minute;
- the hour and minute traps (exit tests, as for `weekly`);
- the duplicate-key refusal at boot.

One Mongo integration test in `QueueRecurringTests` (skips without
Mongo): a daily schedule enqueues one job per tick across two scheduler
passes.

## Out of scope
- The Stripe sync job itself (draft 33), including the Stripe 19.x field
  changes the ledger lists under owner decision 2.
- Hourly or cron cadences. Prose's `clear_solid_queue_finished_jobs`
  (hourly, production only) cleans Solid Queue's own tables; Cumulus
  deletes finished jobs (ADR 0040), so nothing pulls an hourly cadence.
- Public delayed enqueue (ActivityPub's only consumer, draft 47).
