---
title: "Port: newsletters — compose, preview, send now, schedule; the send job and the every-minute scheduler"
labels: [complexity:high, area:port, kind:feature]
depends_on: [06-queue-recurring-jobs, 07-odm-atomic-update-and-batches, 12-mail-deliver-later, 20-port-unsubscribe, 21-port-admin-subscribers-labels-segments]
---
## Milestone & why now
M3. This is the acceptance line: "a scheduled newsletter reaches a real
inbox". Work happens in `../prose-swift` via `/port`.

Rails sources: `models/newsletter.rb`, `newsletter/sendable.rb`,
`newsletter/templatable.rb`, `concerns/publishable.rb`,
`models/newsletter_delivery.rb`, `admin/newsletters_controller.rb`,
`views/admin/newsletters/*`, `jobs/send_newsletter_job.rb`,
`jobs/send_scheduled_newsletters_job.rb`, `mailers/newsletter_mailer.rb`,
`views/newsletter_mailer/*`, `views/layouts/newsletter_mailer.html.erb`,
`services/email_service*`.

## App-developer API
```swift
struct SendScheduledNewslettersJob: Job {           // Every(.minute, …)
  func perform(_ context: JobContext) async throws {
    for var newsletter in try await Newsletter.readyToSend.all(on: context.db) {
      try await newsletter.send(on: context.db, queue: context.queue)   // claims: scheduled → sending
    }
  }
}

struct SendNewsletterJob: Job {
  var newsletterID: ObjectID
  func perform(_ context: JobContext) async throws {
    // for each pending recipient: insert the delivery row (unique), then deliverLater
  }
}
```

## Rails analogue / deliberate divergence
As the Rails files above. Decisions:
1. **One delivery path.** Prose branches on `EmailService.provider`
   (SMTP via `deliver_later`, or SendGrid inline in the job). The port
   has one path: every campaign mail is `deliverLater` through the
   configured delivery, with `newsletter_id` and `subscriber_id` as
   message metadata.
2. **Claim before enqueue.** `send_newsletter!` does a plain update and
   then enqueues; two schedulers a minute apart, or a double click, can
   enqueue twice. The port moves `draft|scheduled → sending` with a
   conditional update (draft 07) and enqueues only if it matched. The
   unique (newsletter, subscriber) delivery index stays as the backstop
   Prose already has.
3. **Body.** The body is sanitized HTML stored on the newsletter and
   edited in the textarea the post form uses (ADR 0031, ADR 0038); the
   Lexxy editor is #255. Autosave is not ported: the HTML form branch
   only, as #218 did.
4. **Templates.** `minimal`, `editorial` and `branded` are ported with
   `Templatable`'s fallbacks to site settings.
5. **No analytics.** `show` lists deliveries; `NewsletterAnalyticsQuery`
   (opens, clicks) is M5.
6. **A failed send.** Prose leaves a newsletter in `sending` forever if
   the job dies. The port relies on the queue's retry and the
   job's idempotence, and `mark_sent!` counts delivery rows, not loop
   iterations, so a retried job reports the true total.

## Acceptance Criteria
- [ ] Admin can create, edit and delete a draft newsletter; a blank
      title, an unknown template, a malformed accent colour or a
      preheader over 150 characters is a 422 with the error shown.
- [ ] A script tag in the body is removed on save and absent from the
      preview and the sent mail; test `newsletterBodyIsSanitized`.
- [ ] Preview renders the campaign in the mail layout with the chosen
      template and a `#` unsubscribe link.
- [ ] "Send now" on a draft moves it to `sending` and enqueues one
      `SendNewsletterJob`; posting it twice enqueues one; on a `sent`
      newsletter it redirects with the cannot-send alert; tests
      `sendNowEnqueuesOnce`, `sentNewsletterCannotBeResent`.
- [ ] "Schedule" with a future time stores it and sets `scheduled`; a
      blank or past time is refused with the cannot-schedule alert;
      tests for each.
- [ ] `SendScheduledNewslettersJob` with the clock before
      `scheduledFor` does nothing; at or after, it sends; run twice in
      the same minute it enqueues one send job; test
      `dueNewsletterIsSentOnce`.
- [ ] `SendNewsletterJob` records one mail per target subscriber and
      one delivery row each; unconfirmed and unsubscribed subscribers
      get none; test `campaignReachesExactlyTheAudience`.
- [ ] With a segment, only the segment's subscribers receive it; with
      no segment, every confirmed subscriber does.
- [ ] Running the job twice, or killing it halfway and retrying, sends
      no subscriber a second mail; test `retriedSendDoesNotDuplicate`.
- [ ] After the job, status is `sent` and `recipientsCount` equals the
      number of delivery rows.
- [ ] A newsletter deleted before its job runs makes the job finish
      without retrying forever.
- [ ] Each campaign mail has the newsletter title as subject, both
      parts, the subscriber's own unsubscribe link, and the
      `List-Unsubscribe` headers; test pins one message.
- [ ] The newsletter list filters by status and searches by title as
      Prose's index does.
- [ ] The recurring schedule is declared in `configure.swift` and is
      listed by the queue ADR's way of listing schedules.
- [ ] Every framework gap met is filed here as `kind:gap` and added to
      the M3 ledger.

## Tests
prose-swift `AppTests`: `TestBrowser` for the admin, the queue's test
mode and the recording delivery for the jobs, real MongoDB, injected
clock.

## Out of scope
- Mailing-list targeting (draft 24 adds the list picker and
  `mailing_list.recipients`).
- Autosave and the editor layout's live preview. Lexxy (#255).
- Open/click analytics, the SendGrid webhook, newsletter settings admin
  beyond the fields the templates read.
