---
title: "Port: weekly and monthly digest mail"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [06-queue-recurring-jobs, 07-odm-atomic-update-and-batches, 24-port-mailing-lists-preferences-post-notifications]
---
## Milestone & why now
M3, weakest pull of the milestone. Draft 24 lets a subscriber choose
"weekly" or "monthly"; without this they then receive nothing. It is
also the only Prose need for a recurring job with an argument and a
calendar schedule (`0 8 * * 1`, `0 8 1 * *`), which is what justifies
that part of draft 06. If draft 24 is dropped from M3, drop this too
and reduce draft 06 to "every minute". Work happens in `../prose-swift`
via `/port`.

Rails sources: `jobs/send_digests_job.rb`, `mailers/digest_mailer.rb`,
`views/digest_mailer/*`, `subscriber/email_preferences.rb`
(`digest_window_start`), `config/recurring.yml`.

## App-developer API
```swift
struct SendDigestsJob: Job {
  var frequency: Subscriber.EmailFrequency        // .weekly | .monthly
  func perform(_ context: JobContext) async throws { … }
}
// configure.swift — the queue ADR's spelling
Cron("0 8 * * 1", SendDigestsJob(frequency: .weekly))
Cron("0 8 1 * *", SendDigestsJob(frequency: .monthly))
```

## Rails analogue / deliberate divergence
As the Rails files above. Decisions:
1. The frequency is a typed enum field, so `ArgumentError "Unknown
   digest frequency"` cannot happen; a stored job with an unknown value
   fails to decode and is parked by the queue.
2. The digest's featured image uses a resized variant in Prose. Image
   variants are M5: the port links the original, or omits the image if
   the original is WebP (mail clients do not render it). The test pins
   which.
3. Subjects are English strings (no i18n, PRD §8 Q3), with Prose's
   singular/plural wording.

## Acceptance Criteria
- [ ] A weekly subscriber on a list with two live posts in the window
      gets one digest listing both, newest first; test
      `digestListsWindowPosts`.
- [ ] The window starts at `lastDigestAt`, or one period back when it
      is nil, and ends at the run's instant; a post published exactly
      at the window start is included and one at the end is not.
- [ ] Only posts sent to a list the subscriber is on, and only active
      lists, count.
- [ ] A subscriber with no lists, or no posts in the window, gets no
      mail and keeps their `lastDigestAt`; test
      `emptyDigestKeepsCursor`.
- [ ] After a run, every mailed subscriber's `lastDigestAt` is the
      run's instant, set by one bulk update per batch.
- [ ] Running the job twice for the same instant mails nobody twice;
      test `rerunSendsNothing`.
- [ ] More than 20 posts: the mail lists 20 and states the total.
- [ ] A post unpublished between enqueue and delivery is absent; if
      none remain, no mail is sent (the mailer declines).
- [ ] An unsubscribed or unconfirmed subscriber is never mailed, and a
      subscriber who unsubscribes between enqueue and delivery is not
      mailed.
- [ ] `immediate` and `none` subscribers are untouched by either run.
- [ ] The mail has both parts, the unsubscribe and preferences links
      and the `List-Unsubscribe` headers.
- [ ] Both schedules are declared and listed with next-run times in
      UTC.

## Tests
prose-swift `AppTests`: the queue's test mode, recording delivery,
injected clock, real MongoDB.

## Out of scope
- Resized featured images (M5). Per-subscriber time zones. A digest
  preview in the admin.
