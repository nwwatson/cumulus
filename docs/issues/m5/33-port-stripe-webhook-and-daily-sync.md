---
title: "Port: the Stripe webhook, `StripeWebhookJob`'s four events, and the daily `SyncStripeSubscriptionJob`"
labels: [complexity:high, area:port, kind:feature]
depends_on: [14-core-webhook-signature-verification, 08-queue-daily-recurring, 32-port-public-memberships-checkout-and-portal]
---
## Milestone & why now
M5, track D. A Checkout (draft 32) creates nothing in Prose: the
membership appears when Stripe calls the webhook. This draft closes
track D's demo, "a test-mode Stripe checkout grants a membership that
unlocks a paid post". prose-swift has no webhook route of any kind yet.

Prose's behaviour:
- **Route:** `post "webhooks/stripe"` (`routes.rb:24`), an
  `ActionController::API` with no CSRF (`webhooks/stripe_controller.rb:2`).
- **Verify:** `Stripe::Webhook.construct_event(payload, header, secret)`
  (`payment_service/stripe.rb:55-57`): the `Stripe-Signature` header's
  `t=` and `v1=` values, HMAC-SHA256 of `"<t>.<raw body>"` with the
  webhook secret, any `v1` matching in constant time, and `t` within 300
  seconds (the gem's `webhook.rb:5,118-147`). A bad signature or bad JSON
  answers 400 (`stripe_controller.rb:14-18`).
- **Enqueue, then 200:** `StripeWebhookJob.perform_later(event.type, event.data.object)`
  (`:12-13`).
- **`StripeWebhookJob`** (`stripe_webhook_job.rb`), other types ignored:
  - `checkout.session.completed` (`:19-24`): only `mode == "subscription"`.
    Retrieves the subscription, then `Membership.activate_from_checkout!`
    (`membership/stripe_syncable.rb:19-39`): subscriber by
    `customer_details.email` or `customer_email`, lowercased (none: do
    nothing); tier by the first item's price id (none: do nothing);
    `find_or_create_by!(stripe_subscription_id:)` with subscriber, tier,
    `stripe_customer_id` and mapped status; then `sync_from_stripe!`.
  - `customer.subscription.updated` (`:26-31`): `sync_from_stripe!(data)`.
  - `customer.subscription.deleted` (`:33-38`): `canceled`, `canceled_at` now.
  - `invoice.payment_failed` (`:40-46`): `past_due`.
- **`sync_from_stripe!`** (`stripe_syncable.rb:49-64`): status through
  the map (`active`, `past_due`, `canceled`, `incomplete`, `trialing`;
  anything else is `incomplete`, `:4-15`); period start/end when present;
  `canceled_at` always overwritten, including back to nil.
- **Daily sync:** `SyncStripeSubscriptionJob` at 03:00
  (`config/recurring.yml:25-27`): every current membership with a
  subscription id is retrieved and synced; one failure is logged and the
  loop continues (`sync_stripe_subscription_job.rb:8-13`).

**Broken in Prose with stripe 19.6.2** (evidence in draft 30): periods
are no longer on `Subscription`, so checkout activation raises after
creating the row and the daily sync never updates anything; and
`invoice.payment_failed` reads a moved field, gets nil, and marks a
**complimentary** membership `past_due`. The owner decided to fix
Prose's defects (owner decision 2, 2026-12-15): the port reads draft 30's
pinned shapes instead of copying either bug.

The webhook secret is `STRIPE_WEBHOOK_SECRET` from the environment, not
an encrypted site setting as in Prose (owner decision 5, 2026-12-15).

## App-developer API
App code:
```swift
Group(formToken: .skip) {
    PostRoute("webhooks/stripe", StripeWebhooksController.create)   // ADR 0044/0048
}

func create(_ req: Request) async throws -> Response {
    let event = try req.verifyStripeSignature(secret: Environment.get("STRIPE_WEBHOOK_SECRET"))  // draft 14's API
    try await req.queue.enqueue(StripeWebhookJob(type: event.type, object: event.dataObject))
    return Response(status: .ok)
}

app.cumulus.queue.recurring.append(.daily(hour: 3, SyncStripeSubscriptionJob()))  // draft 08
```

## Rails analogue / deliberate divergence
A straight port, with draft 14's verifier in place of the gem's and
draft 08's `.daily` in place of `every day at 3am`. Divergences: the
current API's fields (above), and a missing webhook secret answers 400
(Prose builds the provider with a nil secret).

## Acceptance Criteria
- [ ] A valid signed event answers 200 and enqueues exactly one job; the
      route takes no form token. Test.
- [ ] Rejected with 400 and nothing enqueued: missing header, no `v1`,
      wrong secret, a body changed by one byte, a timestamp older than
      300 s (replay), malformed JSON, and `STRIPE_WEBHOOK_SECRET` unset
      (the app still boots).
      One test each. The compare is draft 14's constant-time one.
- [ ] An event whose `api_version` differs from draft 30's pinned version
      is handled per draft 30's decision (logged, and refused if it says
      so). Test.
- [ ] `checkout.session.completed` in subscription mode creates one
      membership with subscriber, tier, customer id, status and both
      periods (from the subscription item). Payment mode, an unknown
      email or an unknown price creates nothing. Tests.
- [ ] Two deliveries of the same checkout event, including two at once,
      leave one membership (a sparse unique index on
      `stripeSubscriptionID`, the duplicate-key error read as "exists").
      Test.
- [ ] `customer.subscription.updated` maps status, updates periods from
      the item, and sets or clears `canceledAt`. Unknown status maps to
      `incomplete`. Tests.
- [ ] `customer.subscription.deleted` cancels with `canceledAt` now.
      Test.
- [ ] `invoice.payment_failed` finds the membership through
      `parent.subscription_details.subscription`; an invoice with no
      subscription changes nothing, and a complimentary membership is
      never touched. Test (the regression for the Prose bug, owner
      decision 2).
- [ ] The daily job is registered at 03:00 (in the app's configured
      time zone, as Prose's cron is); it syncs only current memberships
      with a subscription id; one stubbed Stripe failure is logged and
      the rest still sync. With payments not configured it does nothing,
      as Prose's does (`sync_stripe_subscription_job.rb:5`). Tests.
- [ ] Log lines carry the event type and membership id, never the
      secret, the signature or the customer's email. Test on the log.
- [ ] Manual check, recorded in the PR: with Stripe test keys and the
      Stripe CLI forwarding to the dev server, a test-mode checkout
      creates the membership and a `paid_only` post (draft 26) opens
      for that subscriber. This is track D's demo.

## Tests
prose-swift `AppTests` against a real Mongo; signed payloads built in
the test with a known secret; Stripe retrieval stubbed through draft 30.

## Out of scope
- Event-id deduplication or ordering by `created` (Prose has neither;
  every handler above is idempotent).
- Events beyond Prose's four.
- Mail on payment failure (Prose sends none).
