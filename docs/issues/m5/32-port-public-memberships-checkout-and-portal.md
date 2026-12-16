---
title: "Port: public memberships — pricing page, Stripe Checkout, success page and the billing portal"
labels: [complexity:high, area:port, kind:feature]
depends_on: [31-port-membership-tiers-and-stripe-sync, 26-port-post-visibility-and-paywall, 56-core-off-site-redirect-outcome]
---
## Milestone & why now
M5, track D. Track D closes on "a test-mode Stripe checkout grants a
membership that unlocks a paid post"; this is the reader's half of that
path. prose-swift has a `_pricing-card.css` component
(`app/assets/tailwind/components/_pricing-card.css`) but no page, route
or controller for it, and `Subscriber` has no membership methods
(`Subscriber.swift:33`).

Prose's behaviour (`memberships_controller.rb`, `routes.rb:59-65`):
- **Gate:** every action runs `require_payments_configured`, which
  redirects to the home page with no alert when the Stripe secret or
  publishable key is blank (`payment_gating.rb:14-18`,
  `site_setting/payment_configuration.rb:14-16`). The port reads the
  keys from `STRIPE_SECRET_KEY` and `STRIPE_PUBLISHABLE_KEY` (owner
  decision 5, 2026-12-15), so "configured" means both are set.
- **`GET /memberships`:** active tiers in `ordered` order
  (`memberships_controller.rb:4-6`). Each card's button depends on the
  reader (`memberships/index.html.erb:20-26`):
  - a paid member gets a "Manage" link to the portal;
  - a confirmed subscriber gets a POST "Subscribe" button to checkout
    with `tier_id`;
  - anyone else gets "Sign in to subscribe", a link to the home page.
- **`POST /memberships/checkout`:** the tier must be active (404
  otherwise). A reader who is not a confirmed subscriber is redirected
  to `/memberships` with the `sign_in_required` alert (`:12-15`). It
  creates a subscription-mode Checkout Session for the tier's price,
  with `customer` when the subscriber has one, else `customer_email`
  (`payment_service/stripe.rb:12-23`); `success_url` is
  `/memberships/success?session_id={CHECKOUT_SESSION_ID}` (Stripe fills
  the placeholder) and `cancel_url` is `/memberships`. It redirects to
  the session's `url` (`:26`).
- **`GET /memberships/success`:** a static thank-you page. It does not
  read `session_id` or check anything (`:29-31`). The membership is
  created by the webhook (draft 33), not here.
- **`GET /memberships/portal`:** with no Stripe customer id (the newest
  membership's `stripe_customer_id`, `subscriber/billable.rb:20-22`) it
  redirects to `/memberships` with the `no_subscription` alert;
  otherwise it creates a billing portal session returning to
  `/memberships` and redirects to it (`:33-49`).
- `Subscriber#paid_member?` is "has a current membership"
  (`billable.rb:8-14`); comps count.
- A paid member can still POST checkout for a second tier; Prose does
  not stop it. Ported as is.

## App-developer API
App code:
```swift
// Existing routing API: a singular Resource gives a token-checked POST.
static let memberships = Resources(param: "id", index: MembershipsController.index)
static let membershipsCheckout = Resource("memberships/checkout", create: MembershipsController.checkout)
static let membershipsSuccess = Get("memberships/success", MembershipsController.success)
static let membershipsPortal = Get("memberships/portal", MembershipsController.portal)

func checkout(_ req: Request) async throws -> FormOutcome {
    let form = try req.form(CheckoutForm.self)
    guard let tier = try await MembershipTier.active.find(form.tierID, on: req.db) else { throw Abort(.notFound) }
    guard let subscriber = Current.subscriber, subscriber.isConfirmed else {
        return .redirect(to: Routes.memberships.path(), alert: "Please sign in to subscribe.")
    }
    let session = try await req.stripe.createCheckoutSession(…)
    return .redirect(toExternal: session.url)        // does not exist yet; see below
}
```

## Rails analogue / deliberate divergence
`redirect_to session.url, allow_other_host: true`. `FormOutcome`'s
redirect takes only a `RoutePath` today (`Sources/CumulusCore/FormOutcome.swift:37,66`),
so the off-site 303 after checkout is a framework gap, drafted as 56
(`needs-adr`: it extends ADR 0027's outcome table). The portal is a GET and can return a plain Vapor
redirect. Divergence: a
tier with no `stripe_price_id` yet answers 404 like an inactive tier;
Prose sends `price: nil` to Stripe and answers 500.

## Acceptance Criteria
- [ ] With `STRIPE_SECRET_KEY` or `STRIPE_PUBLISHABLE_KEY` unset, the app
      boots and all four actions redirect to `/`. Test.
- [ ] The pricing page lists active tiers in Prose's order with the
      three button states above. Tests (one per reader state).
- [ ] Checkout by a non-confirmed or signed-out reader redirects with the
      alert and makes no Stripe call. Test.
- [ ] Checkout for an inactive, unknown or unsynced tier answers 404 and
      makes no Stripe call. Test.
- [ ] Checkout sends `mode=subscription`, one line item of the tier's
      price, `customer` or else `customer_email`, and the two URLs built
      from the site's public origin (ADR 0050), with the
      `{CHECKOUT_SESSION_ID}` placeholder left literal (not
      percent-encoded). Test on the stubbed request.
- [ ] Checkout and portal redirect (303) only to the `url` Stripe
      returned, and only if it is `https`; anything else is a 502 and
      a log line, never a redirect. Test.
- [ ] The checkout POST requires the form token. Test.
- [ ] Portal without a customer id redirects with the alert and makes no
      Stripe call; with one, it creates the session for that customer
      only. Tests.
- [ ] The success page renders without a session id and reveals nothing
      about the Stripe session. Test.
- [ ] A Stripe error (stubbed 4xx/5xx) answers an error page; no Stripe
      key or response body appears in the page or the log. Test.

## Tests
prose-swift `AppTests` against a real Mongo, Stripe stubbed through
draft 30's client.

## Out of scope
- Creating the membership (draft 33).
- Verifying the session on the success page (Prose does not).
- Stripe Elements or a publishable-key front end: Prose uses hosted
  Checkout only.
