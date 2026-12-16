---
title: "Design: inbound webhook signature verification"
labels: [complexity:high, area:core, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M5. Two providers post signed events to Prose (`routes.rb:23-24`):

- **Stripe** (`webhooks/stripe_controller.rb:3-19`, draft 33): reads the
  raw body and `Stripe-Signature`, calls `Stripe::Webhook.construct_event`
  with the webhook secret from site settings
  (`payment_service/stripe.rb:55-57`), enqueues `StripeWebhookJob` with
  the event type and object, answers 200, and answers 400 on a bad
  signature or bad JSON. Stripe's scheme: `t=<unix>,v1=<hex>[,v1=…]`,
  `HMAC-SHA256(secret, "<t>.<raw body>")`, with stripe-ruby's default
  300-second tolerance.
- **SendGrid** (`webhooks/sendgrid_controller.rb:3-33`, draft 41): an ECDSA
  signature over timestamp plus raw body, in
  `X-Twilio-Email-Event-Webhook-Signature` and `…-Timestamp`, checked
  against a public key from `SENDGRID_WEBHOOK_VERIFICATION_KEY`. **When the
  variable is blank the endpoint accepts anything** (`:16-17`), and the
  events it accepts can unsubscribe a subscriber (`spamreport`,
  `unsubscribe`) and inflate open counts
  (`email_service/sendgrid/webhook_processor.rb:24-38`). It answers 401 on a
  bad signature.

The exact Stripe and SendGrid algorithms above come from their published
schemes; stripe-ruby 19.6.2 and sendgrid-ruby 6.7.0 (`Gemfile.lock`) are
not installed locally, so the ADR re-reads `Stripe::Webhook::Signature` and
`SendGrid::EventWebhook` before fixing byte-level details.

What Cumulus has: `PostRoute` inside `Group(formToken: .skip)` serves these
routes and may answer 200 (ADR 0044, 0048). Bodies are collected
(`Cumulus+Routes.swift:49`), so `req.body.data` is the exact raw payload.
HMAC, SHA-256 and P-256 ECDSA are in swift-crypto, which Vapor re-exports
(`import Crypto` in Vapor's `Exports.swift`). There is no verification
helper. `FormToken.matches` (`FormToken.swift:56-59`) is the only
constant-time compare.

## App-developer API
A sketch from the two controllers. `/design-api` settles it.
```swift
// app/config/routes.swift
Group(formToken: .skip) {
    PostRoute("webhooks/stripe", to: StripeWebhooksController.create)
    PostRoute("webhooks/sendgrid", to: SendGridWebhooksController.create)
}

// StripeWebhooksController.create
func create(_ req: Request) async throws -> HTTPStatus {
    let secret = Environment.get("STRIPE_WEBHOOK_SECRET")  // owner decision 5: env, not settings
    let event = try WebhookSignature.stripe(secret: secret)
        .verify(req, tolerance: .seconds(300), now: req.application.cumulus.clock.now)
        // throws → 400, never says which check failed
    try await StripeWebhookJob(event).enqueue(on: req.application.cumulus.queue)
    return .ok
}

// SendGridWebhooksController.create
let events = try WebhookSignature.sendGridECDSA(publicKeyBase64: key).verify(req)
```

The ADR must decide:
1. **Framework or app.** A generic primitive in CumulusCore (HMAC over a
   timestamped payload, ECDSA P-256 over timestamp plus payload) with
   provider presets, or app code in prose-swift with Cumulus adding
   nothing. Two providers, one call site each: "more magic than it's
   worth" is a valid verdict. If app code, the ADR still fixes the
   threat rules below so drafts 33 and 41 follow them.
2. **Raw bytes.** Verification runs over `req.body.data` before any
   decoding, and the decoded value comes from those same bytes. Decide
   what happens to an empty or uncollected body.
3. **Constant time.** HMAC by `HMAC.isValidAuthenticationCode`, never
   `==` on hex strings. Several `v1=` entries: any may match.
4. **Replay.** Stripe: reject a timestamp outside the tolerance, both
   past and future. SendGrid: Prose checks only the signature, not the
   timestamp's age (confirm in sendgrid-ruby); decide whether Cumulus does. Handlers stay idempotent (ADR 0040
   decision 4) because providers retry.
5. **Missing configuration.** A blank secret or key: fail closed (refuse
   every event and log once) rather than Prose's accept-all on SendGrid.
   The owner decided to fix Prose's security defects (owner decision 2,
   2026-12-15), so the ADR records fail-closed, not a choice.
6. **Where secrets come from.** The environment: `STRIPE_WEBHOOK_SECRET`
   and `SENDGRID_WEBHOOK_VERIFICATION_KEY` (owner decision 5,
   2026-12-15). Prose reads the Stripe secret from encrypted site
   settings (`site_setting/payment_configuration.rb:9`); the port does
   not. The app boots without either; the route then fails closed (5).
   The ADR records how the value reaches the controller (read once at
   boot or per request).
7. **Answers.** Prose answers 400 (Stripe) and 401 (SendGrid). Decide
   whether to keep both, and that the body never states the reason.
8. **The clock.** An injectable `now` so tests can sign at a fixed time
   (ADR 0047's clock).
9. **ActivityPub.** Inbound HTTP Signatures (RSA-SHA256 over named headers
   plus a `Digest`, `activity_pub/signature.rb`) are a third scheme. Decide
   whether the primitive covers them or they stay in draft 46.
10. **Body size.** SendGrid posts batches; confirm the 1 MiB cap is
    enough or name the limit.

## Rails analogue / deliberate divergence
`Stripe::Webhook.construct_event` and `SendGrid::EventWebhook#verify_signature`,
both from provider gems, in controllers with `skip_forgery_protection`
(here `ActionController::API`). Divergences to weigh: no provider SDK
(Prime directive 3: no Swift Stripe or SendGrid package was assumed);
failure modes fixed in one place; fail closed.

## Acceptance Criteria
- [ ] An ADR is accepted that answers questions 1–10.
- [ ] The ADR shows both prose-swift controllers as they would be written.
- [ ] The ADR names the threats with a test for each: a forged signature,
      a body changed by one byte, a signature for another secret, a
      replayed Stripe event outside the tolerance, a future timestamp, a
      missing header, a missing secret (fails closed), and a valid event.
- [ ] Test vectors come from each provider's documentation or are
      generated with the provider gem in prose-rails, and the ADR says
      which.
- [ ] The ADR names the tests draft 14 must add.

## Tests
None. This is a design issue; draft 14 carries the tests.

## Out of scope
- Signing outgoing webhooks (`X-Prose-Signature`, draft 42).
- What the events do (drafts 33, 41).
- Rate limiting webhook routes (Prose has none).
