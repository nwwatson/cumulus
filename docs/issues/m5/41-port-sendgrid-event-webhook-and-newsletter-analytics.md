---
title: "Port: SendGrid event webhook (ECDSA-verified) and newsletter open/click/bounce analytics"
labels: [complexity:high, area:port, kind:feature]
depends_on: [14-core-webhook-signature-verification, "#370"]
---
## Milestone & why now
M5, track E. prose-swift records one `NewsletterDelivery` per recipient
but nothing about what happened to the mail. Its `TODO(M5)` markers that
this draft resolves:
- `app/models/NewsletterDelivery.swift:12-13`: `opened_at`, `clicked_at`
  and `bounced_at` are not ported;
- `app/jobs/SendNewsletterJob.swift:26-28`: the `newsletter_id` /
  `subscriber_id` metadata is not sent (#370);
- `app/controllers/admin/NewslettersController.swift:31-33` and
  `app/models/Newsletter.swift:20-21`: the show page lacks the opens,
  clicks and bounces `NewsletterAnalyticsQuery` counts;
- `app/models/Segment.swift:13-15` and `:141-143`: the `engagement`
  criterion is not ported;
- `Tests/AppTests/AdminAudienceTests.swift:460`: the test asserting the
  segment form has no engagement control flips.

Prose's behaviour:
- **Sending** (`app/services/email_service/sendgrid.rb:16,27-28`): each
  campaign mail carries `newsletter_id` and `subscriber_id` as SendGrid
  `custom_args`. #370 adds the `Mail` field.
- **Route** (`config/routes.rb:23`): `POST /webhooks/sendgrid`, no
  session, no CSRF (`ActionController::API`).
- **Verification** (`webhooks/sendgrid_controller.rb:15-33`): ECDSA P-256
  over `timestamp + raw body`, SHA-256, with the base64 DER signature in
  `X-Twilio-Email-Event-Webhook-Signature` and the timestamp in
  `X-Twilio-Email-Event-Webhook-Timestamp`; the public key is
  `ENV["SENDGRID_WEBHOOK_VERIFICATION_KEY"]` (base64 DER). **If the
  variable is blank, every request is accepted** (`:17`). No timestamp
  age is checked. Any verification error is 401; bad JSON is 400.
- **Processing** (`email_service/sendgrid/webhook_processor.rb`): the
  body is an array of events (a lone object is accepted). Each event's ids
  are read from `unique_args` or the top level; an unknown pair is
  skipped. `open` sets `opened_at` once and increments `open_count`;
  `click` sets `clicked_at` once; `bounce` and `dropped` set
  `bounced_at`; `spamreport` and `unsubscribe` unsubscribe the
  subscriber (which also fires `subscriber.deleted`, draft 42).
- **Analytics** (`app/queries/newsletter_analytics_query.rb`): recipients,
  opens, clicks, bounces and their rates, shown as four stat cards and
  three delivery-log columns (`admin/newsletters/show.html.erb:28-41`).
  `NewsletterOverviewQuery` has no caller.
- **Segments** (`app/queries/segment_subscribers_query.rb:57-75`):
  `engagement` `active` keeps subscribers with a delivery opened or
  clicked and sent in the last 90 days; `inactive` keeps the rest.

**Prose defect (new; owner decision 2, which now leans to fixing):** the
fail-open check when the key is unset. The port fails closed.

## App-developer API
App code. The verifier is draft 14's; the ECDSA primitives are swift-crypto
`P256.Signing.PublicKey(derRepresentation:)`,
`P256.Signing.ECDSASignature(derRepresentation:)` and
`isValidSignature(_:for:)` (checked in `swift-crypto` 4.5.2,
`Sources/Crypto/Signatures/ECDSA.swift:90,197,216`), reachable through
Vapor's `@_exported import Crypto`. No new dependency.
```swift
static let sendgrid = PostRoute("webhooks/sendgrid", SendGridWebhooksController.create) // ADR 0044/0048

func create(_ req: Request) async throws -> HTTPStatus {
    try SendGridSignature(key: req.cumulus.config.sendGridVerificationKey)   // draft 14's shape
        .verify(body: req.rawBody, headers: req.headers, now: .now)
    for event in try SendGridEvent.decodeBatch(req.rawBody) { try await event.apply(on: req.db) }
    return .ok
}
```

## Rails analogue / deliberate divergence
The sendgrid-ruby gem's `EventWebhook` becomes draft 14's verifier over
swift-crypto. Counters use `.increment` (ADR 0066) instead of a
read-modify-write. Divergences: fail closed without a key, and draft 14's
timestamp tolerance rejects old signed payloads.

## Acceptance Criteria
- [ ] `SendNewsletterJob` sends `newsletter_id` and `subscriber_id` (hex
      ObjectIDs) through #370's `Mail` metadata. Test with the file
      delivery that the outbox shows them.
- [ ] `NewsletterDelivery` gains `openedAt`, `clickedAt`, `bouncedAt` and
      `openCount` (default 0). The `TODO(M5)` markers above are removed.
- [ ] A request signed with the configured key is accepted (200). A bad
      signature, a body changed after signing, a missing header or a
      timestamp outside draft 14's tolerance is 401 and changes nothing.
      Tests with a key pair generated in the test.
- [ ] With no verification key configured, the route answers 401 and
      boot logs a warning when the mail provider is SendGrid (owner
      decision 2: fix). Test.
- [ ] Malformed JSON is 400. A lone event object is accepted as a batch
      of one. Tests.
- [ ] `open` sets `openedAt` only if unset and increments `openCount`
      atomically; two concurrent opens count 2. `click` sets `clickedAt`
      once. `bounce` and `dropped` set `bouncedAt`. Tests per event.
- [ ] `spamreport` and `unsubscribe` unsubscribe the subscriber through
      the existing `Subscriber.unsubscribe` (once). Test.
- [ ] Events with unknown, missing or non-ObjectID ids, or an unknown
      event type, are skipped and the batch still answers 200. Test.
- [ ] The newsletter show page has Prose's four stat cards (recipients;
      opens, clicks, bounces with a rate rounded to one decimal, 0.0 with
      no deliveries, as `time_bucketing.rb:25-29`) and the
      opened/clicked/bounced columns.
      Test.
- [ ] Segments gain `engagement` (`active` / `inactive`, 90 days by
      `sentAt`), in the form and in the resolver. The flipped
      `AdminAudienceTests` case and a resolver test cover both values.
- [ ] Manual check, recorded in the PR: a SendGrid test event posted
      from the SendGrid console updates a delivery.

## Tests
prose-swift `AppTests` against a real Mongo, with request fixtures signed
in the test. Cumulus tests for draft 14's verifier live there, not here.

## Out of scope
- `NewsletterOverviewQuery` (no caller in Prose).
- Click-through URLs per link, and event storage beyond the four fields.
- Other providers' event webhooks.
