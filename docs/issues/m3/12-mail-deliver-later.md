---
title: "Mail: deliverLater — mail sent through the queue"
labels: [complexity:medium, area:mail, area:queue, kind:feature]
depends_on: [01-design-queue, 02-design-mail, 04-queue-enqueue-claim-retry, 05-queue-worker-lifecycle, 09-mail-mailers-and-rendering]
---
## Milestone & why now
M3. Every Prose mail is `deliver_later`: a slow or failing SendGrid call
must not hold the subscribe request, and a newsletter is thousands of
deliveries. `CumulusMail` depends on CumulusCore and CumulusView only;
`Package.swift` gains the CumulusQueue edge here.

## App-developer API
As ADR 0042 (the mail ADR) (question 6) settles it — ADR 0042 supersedes the sketch below. Its sketch:
```swift
try await SubscriberMailer(site: site).confirmation(subscriber).deliverLater(on: req.queue)
try await mail.deliverNow(on: req.mail)
```

## Rails analogue / deliberate divergence
`deliver_later` / `ActionMailer::MailDeliveryJob`. Divergence as the ADR
records: Rails stores the mailer class, action and arguments and renders
in the job; if the ADR chose to store the rendered message, the mail
reflects the data at enqueue time.

## Acceptance Criteria
- [ ] `deliverLater` enqueues one job and returns without calling the
      delivery; test `deliverLaterDoesNotDeliverInline`.
- [ ] Running the job delivers a message equal in from, to, subject,
      headers, metadata and both parts to what `deliverNow` would have
      sent; test `queuedMailEqualsImmediateMail`.
- [ ] A retryable delivery error leaves the job to the queue's retry; a
      non-retryable one fails it without retry; tests for each using a
      delivery that throws.
- [ ] A declined mail (draft 09) enqueues nothing.
- [ ] The mail job is registered by the framework: an app does not list
      it in its job registry.
- [ ] In tests, the ADR's inline mode delivers `deliverLater` mail to
      the recording delivery without a worker.
- [ ] `Package.swift`'s target graph has no cycle and CumulusTemplates
      still has no dependencies.

## Tests
Mongo integration in `CumulusMailTests` (real queue, recording
delivery).

## Out of scope
- Rate limiting sends. Per-mail priority. `deliver_later(wait:)` unless
  the port's survey finds a caller (Prose has none).
