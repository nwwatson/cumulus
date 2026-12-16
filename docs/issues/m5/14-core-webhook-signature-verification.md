---
title: "Core: inbound webhook signature verification — Stripe HMAC and SendGrid ECDSA (per the ADR from draft 04)"
labels: [complexity:high, area:core, kind:feature]
depends_on: [04-design-webhook-signature-verification]
---
## Milestone & why now
M5. This implements the ADR from draft 04. Prose has two signed inbound
webhooks.

**Stripe** (`webhooks/stripe_controller.rb:3-19`) runs
`Stripe::Webhook.construct_event` on the raw body and `Stripe-Signature`.
A failure is a 400. stripe-ruby 19.6.2 (`lib/stripe/webhook.rb`) works
like this:
- it signs `"#{t}.#{payload}"` with HMAC-SHA256, using the secret
  string, as hex (`:76-86`);
- any matching `v1` signature passes, compared with `secure_compare`
  (`:147`);
- it refuses a timestamp older than `DEFAULT_TOLERANCE = 300` seconds
  (`:5,154`), and does not check future timestamps.

**SendGrid** (`webhooks/sendgrid_controller.rb:15-33`) verifies ECDSA.
`X-Twilio-Email-Event-Webhook-Signature` is base64 DER, checked over
SHA-256 of `timestamp + payload` with a base64 DER public key
(sendgrid-ruby 6.7.0, `eventwebhook.rb:12-30`). A failure is a 401.
- **Defect:** when `SENDGRID_WEBHOOK_VERIFICATION_KEY` is blank,
  verification is skipped and every request is accepted (`:17`).
- SendGrid's timestamp is never checked for freshness.

Cumulus already serves these routes: `PostRoute` in
`Group(formToken: .skip)` (ADR 0044/0048), with the body collected, so
`req.body` holds the raw bytes. There is no verifier. swift-crypto
4.5.2 comes through Vapor and is already used for HMAC
(`Security/SignedMessage.swift:77,103`). It has
`P256.Signing.PublicKey(derRepresentation:)`,
`ECDSASignature(derRepresentation:)` and `isValidSignature(_:for:)` over
a digest (`Crypto/Signatures/ECDSA.swift:90,197`). No dependency is
added.

First port consumer: draft 41 (the SendGrid event webhook), then draft
33 (the Stripe webhook).

## App-developer API
As the ADR from draft 04 settles it. The shape below is illustrative:
```swift
// routes
Group(formToken: .skip) {
    PostRoute("webhooks/stripe", to: StripeWebhookController.create)
    PostRoute("webhooks/sendgrid", to: SendGridWebhookController.create)
}

func create(_ req: Request) async throws -> HTTPStatus {
    let secret = Environment.get("STRIPE_WEBHOOK_SECRET")   // owner decision 5: env, not settings
    let body = try req.verifiedWebhook(.stripe(secret: secret))   // throws → 400
    try await StripeWebhookJob(event: body).enqueue(on: req)
    return .ok
}

let events = try req.verifiedWebhook(.sendGrid(publicKey: key))   // throws → 401
```

## Rails analogue / deliberate divergence
`Stripe::Webhook.construct_event` and `SendGrid::EventWebhook#verify_signature`,
each from its vendor's gem. Cumulus has neither gem. Each scheme is a
small typed value in the framework, built on swift-crypto, so it is
tested against vectors made by the gems.

## Acceptance Criteria
- [ ] **Stripe.**
      - `t=…,v1=…` headers are parsed with any number of `v1` (and
        ignored `v0`) entries, in any order.
      - The signature is HMAC-SHA256 of `"\(t).\(raw body)"`, keyed by
        the secret's UTF-8 bytes.
      - Any matching `v1` passes, compared in constant time (swift-crypto's
        `isValidAuthenticationCode` over the decoded bytes, not `==` on
        strings).
      Test `stripeVectorsFromStripeRuby` uses fixtures that stripe-ruby
      19.6.2's `generate_header` produced, committed with the command
      that made them.
- [ ] **Replay.** A Stripe timestamp older than 300 s is refused. The
      clock is injectable. How a future timestamp is handled follows the
      ADR. Test `stripeToleranceWindow`.
- [ ] The raw bytes are verified exactly as received, before any
      decoding. A 600 KB payload with CRLF and non-ASCII text verifies,
      and one changed byte fails. Test `verifiesExactRawBytes`.
- [ ] **SendGrid.** The base64 DER P-256 public key and the base64 DER
      signature are checked over SHA-256 of `timestamp + payload`.
      Test `sendGridVectors` uses a key pair and signatures made with
      OpenSSL, committed with the commands that made them.
- [ ] **No fail-open.** With no SendGrid key or no Stripe secret
      configured, the request is refused (401 or 400), not accepted
      unverified. Prose accepts it (`sendgrid_controller.rb:17`). The
      owner decided to fix this defect (owner decision 2, 2026-12-15).
      The secrets are `STRIPE_WEBHOOK_SECRET` and
      `SENDGRID_WEBHOOK_VERIFICATION_KEY`, read from the environment
      (owner decision 5, 2026-12-15); the app boots without them.
      Test `unconfiguredSecretRefuses`.
- [ ] **SendGrid replay.** First check SendGrid's documentation on
      whether retried events are signed again. Only if they are does a
      freshness window apply. Otherwise there is no window (Prose
      parity), and the ADR records the exposure: a replayed event
      re-marks a delivery opened or clicked.
- [ ] Malformed input is always a refusal and never a 500 or a trap:
      a missing header, a non-numeric `t`, no `v1`, bad hex or base64,
      bad DER, an empty body. Test `malformedSignatureHeaders` runs a
      table of cases, plus a property test on random headers.
- [ ] Errors are a typed `enum`. The log line names the scheme and the
      reason, and never the secret, the signature or the payload. Test
      captures the logs.
- [ ] A request test through `PostRoute` in `Group(formToken: .skip)`
      shows that an unsigned request is refused by the verifier, not by
      the form-token check, and that a signed one reaches the action.
- [ ] `///` docs name the Rails analogue (the vendor gems) and say that
      verification runs before the body is parsed.

## Tests
Unit tests with committed vectors, a property test, and request tests
through `TestBrowser`.

## Out of scope
- ActivityPub HTTP signatures (RSA through `_CryptoExtras`). Draft 46
  owns them unless the ADR from draft 04 takes them.
- Outgoing webhook signing (`X-Prose-Signature`, draft 42).
- Parsing Stripe events, and the Stripe client (drafts 30 and 33).
- Idempotency of event handling. That belongs to the jobs in drafts 33
  and 41.
