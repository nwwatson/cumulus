---
title: "Design: Stripe integration — raw HTTP through Vapor's Client or a Swift Stripe library, with a pinned API version"
labels: [complexity:high, area:port, kind:api-design]
depends_on: [14-core-webhook-signature-verification]
---
## Milestone & why now
M5, track D (money). Drafts 31–34 all call Stripe, and none can start
until the port knows how it talks to Stripe and which API version it
reads. This is a port decision, not new Cumulus API: it is recorded in
prose-swift (the client's doc comment and the closing comment here),
and needs no Cumulus ADR unless the answer adds a framework dependency.

Prose's surface (`app/services/payment_service/stripe.rb`):
- `client.products.create`, `client.prices.create` (`:40-53`), used by
  `SyncMembershipTierJob` (draft 31);
- `client.checkout.sessions.create` (`:12-23`) and
  `client.billing_portal.sessions.create` (`:25-30`), used by
  `MembershipsController` (draft 32);
- `client.subscriptions.retrieve` and `.cancel` (`:32-38`), used by the
  webhook job, the daily sync (draft 33) and `Membership#cancel!` (34);
- `Stripe::Webhook.construct_event` (`:55-57`), draft 33;
- `create_customer` (`:8-10`) has no caller in `app/`. It is not ported.

The gem is `stripe (19.6.2)` (`Gemfile.lock:414`). It sends
`Stripe-Version: 2026-08-26.dahlia` (the gem's `lib/stripe/api_version.rb`,
the default at `stripe_configuration.rb:68`; Prose sets no other).
prose-swift has nothing for Stripe today.

**The 19.x field moves the ledger flags, verified against the installed
gem:**
- `current_period_start` / `current_period_end` are gone from
  `Subscription` (no `attr_reader` in `resources/subscription.rb`); they
  are on `SubscriptionItem` (`resources/subscription_item.rb:37,39`).
  `StripeObject#method_missing` raises `NoMethodError` for an absent key
  (`stripe_object.rb:444-449`), so `stripe_syncable.rb:52` raises for
  every retrieved subscription: checkout activation (after the row was
  created, `stripe_syncable.rb:30-37`) and every daily sync (rescued and
  logged, `sync_stripe_subscription_job.rb:11-12`). For a webhook
  payload Hash the key is just missing, so periods silently stay stale.
- `Invoice#subscription` moved to `invoice.parent.subscription_details.subscription`
  (`resources/invoice.rb:305-324`). `stripe_webhook_job.rb:41` reads
  `data["subscription"]`, gets `nil`, and does **not** raise:
  `Membership.find_by(stripe_subscription_id: nil)` matches the first
  complimentary membership and marks it `past_due`. That is worse than
  the ledger's "likely raises".

## App-developer API
App code in prose-swift. Starting sketch for the recommended option:
```swift
/// The calls Prose makes, and nothing else. Rails analogue: PaymentService::Stripe.
struct StripeClient: Sendable {
    static let apiVersion = "2026-08-26.dahlia"
    let secretKey: String
    let client: any Client          // Vapor's, so tests can stub it

    func createProduct(name: String, description: String?) async throws -> StripeProduct
    func createPrice(product: String, unitAmount: Int, currency: String,
                     interval: MembershipTier.Interval) async throws -> StripePrice
    func createCheckoutSession(price: String, customer: String?, customerEmail: String,
                               successURL: String, cancelURL: String) async throws -> StripeSession
    func createPortalSession(customer: String, returnURL: String) async throws -> StripeSession
    func subscription(_ id: String) async throws -> StripeSubscription
    func cancelSubscription(_ id: String) async throws -> StripeSubscription
}

struct StripeSubscription: Decodable, Sendable {
    let id: String, status: String, customer: String
    let canceledAt: Date?
    let items: List<Item>            // periods live on the item since basil
    struct Item: Decodable, Sendable { let price: StripePrice; let currentPeriodStart: Date; let currentPeriodEnd: Date }
}
```

The decision must answer:
1. **Raw HTTP or a library.** Checked on 2026-12-15 with `gh repo view`
   and `gh api`:
   - `vapor-community/stripe-kit` exists: MIT, not archived, release
     26.2.0 on 2026-11-06, 150 stars. Its dependencies (AsyncHTTPClient,
     swift-nio, swift-crypto) are already in Vapor's graph. But it
     hard-codes `Stripe-Version: 2022-11-15` (`StripeRequest.swift:47`)
     and its `Subscription` still carries `currentPeriodStart/End`
     (`Subscription.swift:20-22`). Using it means reading 2022 shapes,
     four API versions behind what Prose reads.
   - Raw HTTP is six form-encoded POST/GET calls and four small
     `Decodable` structs.
   - Recommendation: raw HTTP through Vapor's `Client`, no new
     dependency. Record why stripe-kit was rejected.
2. **The pinned version.** Recommendation: `2026-08-26.dahlia`, the
   current version, which Prose's gem also sends. Prose never ran in
   production (owner fact, 2026-12-15), so there are no live
   subscriptions or webhook endpoints to stay compatible with; the port
   targets the current API cleanly. Every request sends it.
3. **Webhook event shape.** A webhook event's body follows the
   *endpoint's* API version in the Stripe dashboard, not the request
   header. The endpoint is created fresh at the pinned version. Decide
   how the port checks it (the event's `api_version` field) and what it
   does on a mismatch (log and answer 400, so Stripe retries after the
   dashboard is fixed).
4. **Where the keys come from.** Environment variables:
   `STRIPE_SECRET_KEY`, `STRIPE_PUBLISHABLE_KEY` and
   `STRIPE_WEBHOOK_SECRET` (owner decision 5, 2026-12-15). This is a
   deliberate divergence: Prose stores them encrypted in `site_settings`
   (`site_setting/payment_configuration.rb:7-9`) and edits them on the
   settings page. "Payments configured" means `STRIPE_SECRET_KEY` and
   `STRIPE_PUBLISHABLE_KEY` are both set and non-empty, Prose's rule
   (`payment_configuration.rb:14-16`) over the environment. The keys are
   optional: the app boots without them, and payments are off. Decide
   whether they are read once at boot into a value on the application
   or per use; the client takes the key as a value either way.
5. **Errors.** A typed `StripeError` (HTTP status, Stripe `type`,
   `code`, `message`); never the secret key or the request body in a log
   line.
6. **Tests.** How tests stub `Client` (Vapor's `Client` protocol), and
   whether one opt-in test hits Stripe test mode with
   `STRIPE_TEST_SECRET_KEY`.

## Rails analogue / deliberate divergence
`PaymentService::Stripe` over the `stripe` gem. Divergences: no
`PaymentService::Base` abstraction (Stripe is the only provider; prime
directive 2), typed responses holding only the fields Prose reads, and
the current API's field locations instead of the broken ones (the owner
decided to fix Prose's defects, owner decision 2, 2026-12-15); keys from
the environment, not site settings (owner decision 5, 2026-12-15).

## Acceptance Criteria
- [ ] The decision is written down (in prose-swift, as the doc comment
      on `StripeClient`, and summarised in this issue's closing comment).
      It answers questions 1–6.
- [ ] It records the stripe-kit check above with the date, and states
      what would change the answer (stripe-kit moving to a current API
      version).
- [ ] It pins one Stripe API version and lists, for that version, the
      exact JSON paths drafts 31–33 read: product id, price id,
      checkout session `url`, `subscription`, `customer`,
      `customer_details.email`, subscription `status`, `canceled_at`,
      `items.data[0].price.id`, `items.data[0].current_period_start/end`,
      and invoice `parent.subscription_details.subscription`.
- [ ] It records the two Prose defects above (with this issue's file:line
      evidence) and the port's behaviour for each: fixed, per owner
      decision 2 (2026-12-15).
- [ ] If a library is chosen after all, the prose-swift `Package.swift`
      entry and its reason are part of the decision; Cumulus's graph is
      unchanged.

## Tests
None. This is a design issue; drafts 31–33 carry the tests.

## Out of scope
- Any payment provider other than Stripe.
- Stripe Connect, coupons, trials, taxes, one-off payments: Prose has none.
- A Cumulus framework Stripe module.
