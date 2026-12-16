---
title: "Port: memberships admin (list, show, cancel), complimentary memberships, and the revenue dashboard"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [31-port-membership-tiers-and-stripe-sync, 28-port-traffic-and-growth-dashboards]
---
## Milestone & why now
M5, track D. The admin needs to see and cancel memberships, grant comps,
and read revenue before Rails can go. prose-swift's subscriber page
leaves the comp form out (`app/controllers/admin/SubscribersController.swift:10-11`,
`TODO(M5)`).

Prose's behaviour:
- **Memberships admin** (`admin/memberships_controller.rb`,
  `routes.rb:138`): index (newest first, `?status=` filter; the page
  links All, Active and Canceled, `memberships/index.html.erb:6-8`),
  show, destroy. Not gated on payments (`:2-3`).
- **Cancel** (`destroy`, `membership.rb:24-29`): when the membership has
  a Stripe subscription and payments are configured, cancel it at Stripe
  first; then `canceled` with `canceled_at` now. The show page hides the
  button once canceled (`show.html.erb:57`).
- **Comp** (`POST /admin/subscribers/:subscriber_id/memberships/comp`,
  `routes.rb:125`; `memberships_controller.rb:21-26`): `tier_id` from the
  form; `Membership.grant_complimentary!` makes an `active` membership
  with no Stripe ids, period now to now + 100 years (`membership.rb:14-22`).
  The subscriber page shows the form when any active tier exists
  (`admin/subscribers_controller.rb:24`, `subscribers/show.html.erb:50-64`).
  A comp is "complimentary" because it has no subscription id (`:31-33`).
- **Revenue** (`admin/revenue_controller.rb`): redirects to the admin
  root with the `not_configured` alert unless payments are configured
  (`:5,31-33`). Ranges 7d, 30d (default), 90d, all through
  `Admin::AnalyticsRangeable` (draft 28 ports it). It shows
  (`revenue/show.html.erb`): MRR, ARR, paid members, churn rate; new
  members, cancellations, net growth; and a month table of new and
  canceled.
- **Queries:** `revenue_query.rb`: MRR sums current memberships' tier
  prices, yearly ones as `round(price / 12)` (`:8-17`); ARR is MRR × 12;
  paid members counts current memberships; churn is canceled since the
  range start over memberships created before it, as a percentage to one
  decimal (`:27-31`, `time_bucketing.rb:25-29`).
  `membership_growth_query.rb`: new, cancellations, net, and by-month.
- **Prose defects**, fixed in the port (owner decision 2, 2026-12-15;
  Prose never ran in production, so no number has history to keep):
  MRR, ARR and "paid members" count comps (`current` includes them); the
  port counts only memberships with a Stripe subscription id. Churn keeps
  Prose's formula.
  `revenue_by_month` does not normalise yearly tiers (`:33-38`), but the
  page never renders `@revenue_by_month` (`revenue_controller.rb:21` is
  its only reader), so it is **not ported**.
- **Who:** any signed-in user today. The owner decided to fix this
  (owner decision 2, 2026-12-15): revenue, comps and cancel are
  admin-only.

## App-developer API
App code:
```swift
static let adminMemberships = Resources(in: admin, index: …, show: …, destroy: …)
static let compMembership = NestedResource(…)      // POST /admin/subscribers/:subscriber_id/memberships/comp
static let adminRevenue = Get("admin/revenue", Admin.RevenueController.show)

let mrr = try await RevenueQuery(on: req.db).monthlyRecurringRevenue()   // cents
```

## Rails analogue / deliberate divergence
Straight port. The SQL `CASE … SUM` becomes an aggregation over current
memberships joined to their tiers (`$lookup`, or two queries); the
choice is the implementer's, and the result must match Prose's integer
rounding.

## Acceptance Criteria
- [ ] The index lists memberships newest first with subscriber, tier and
      status; `?status=active` and `?status=canceled` filter; an unknown
      status shows none rather than erroring. Tests.
- [ ] The show page shows Prose's fields and hides "Cancel" for a
      canceled membership. Test.
- [ ] Cancelling a Stripe membership calls draft 30's
      `cancelSubscription` once, then marks it canceled. If Stripe
      answers an error the membership is unchanged and the admin sees
      an alert. Cancelling a comp makes no Stripe call. Tests (Stripe
      stubbed).
- [ ] Cancel and comp require the form token. Test.
- [ ] Granting a comp creates an active membership with no Stripe ids and
      the 100-year period; an inactive or unknown tier is refused (404).
      The subscriber page shows the form only when an active tier
      exists. Tests.
- [ ] The comped subscriber can read a `paid_only` post (draft 26). Test.
- [ ] Revenue redirects with the alert when payments are not configured.
      Test.
- [ ] Revenue numbers match Prose's formulas on a fixture of monthly,
      yearly, comped, canceled and past-due memberships across the
      range boundary: MRR (with yearly rounding, comps excluded), ARR, paid members (comps excluded),
      churn (0.0 when the denominator is zero), new, cancellations,
      net, and the month table. One test per number.
- [ ] Writers are refused on revenue, comp and cancel (owner decision
      2). Test.

## Tests
prose-swift `AppTests` against a real Mongo; Stripe stubbed.

## Out of scope
- `revenue_by_month` (computed, never shown).
- Charts: the revenue page has none (a table only).
- Refunds, proration, or changing a member's tier from the admin.
