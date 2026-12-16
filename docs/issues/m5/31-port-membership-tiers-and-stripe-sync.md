---
title: "Port: membership tiers admin, the Stripe product/price sync job, and its `membership_tiers` broadcast"
labels: [complexity:high, area:port, kind:feature]
depends_on: [30-design-stripe-integration, 13-core-websocket-turbo-streams, 20-port-site-settings-admin]
---
## Milestone & why now
M5, track D. Tiers are what a reader buys (draft 32) and what a comp
grants (draft 34). prose-swift has no tier, membership or Stripe code;
`Subscriber.swift:33` marks memberships `TODO(M5)`.

Prose's behaviour:
- **Model** (`membership_tier.rb`): `name`, `description`,
  `price_cents` (> 0), `currency`, `interval` (`month`, `year`),
  `active`, `position`, `stripe_product_id`, `stripe_price_id` (unique
  index, `db/migrate/20260313023240_create_membership_tiers.rb:17`).
  `ordered` is `position, price_cents`. `formatted_price` uses
  `Currency.format` (`app/models/currency.rb`), `interval_label` is
  `/mo` or `/yr`. `has_many :memberships, dependent: :restrict_with_error`.
- **Admin** (`admin/membership_tiers_controller.rb`): index, new, create,
  edit, update, destroy; no show. Not gated on payments being configured
  (`:2-4`). New tiers default to `SiteSetting#payments_currency` (`:14`).
  That currency setting is why this draft depends on 20, which ports it;
  the Stripe keys are not (they are environment variables, owner
  decision 5, 2026-12-15).
  Destroy with memberships fails with the `has_members` alert (`:38-43`).
  The index shows each tier's current member count (`:10`,
  `membership_tier.rb:16-18`) as a card (mobile) and a row (desktop),
  with a "Syncing" badge while payments are configured and the tier
  lacks Stripe ids (`_tier_card.html.erb:10-14`).
- **Sync** (`membership_tier/syncable.rb`, `sync_membership_tier_job.rb`):
  after create or update, when payments are configured and either Stripe
  id is blank, `SyncMembershipTierJob` creates the product, then the
  price, storing each id as it goes (`:9-22`). It then broadcasts two
  `replace`s on the `membership_tiers` stream: `membership_tier_<id>_card`
  and `membership_tier_<id>_row` (`:29-42`). The index subscribes with
  `turbo_stream_from "membership_tiers"` (`index.html.erb:4`). This is
  one of Prose's four broadcasts.
- **Who:** any signed-in user. Writers reach it too (`admin/base_controller.rb`
  has no `require_admin`). The owner decided to fix this (owner decision
  2, 2026-12-15): the port makes it admin-only.
- **A further Prose defect** (not in the ledger): the sync only runs while
  an id is blank (`syncable.rb:15`), so editing `price_cents`, `currency`
  or `interval` on a synced tier changes the price shown but not the
  Stripe price charged. The owner decided to fix this (owner decision 2,
  2026-12-15): the port refuses those three edits on a synced tier (a validation error) rather than copying
  the drift.

This issue also adds the `Membership` model's fields
(`membership.rb`, schema), because tier counts and the delete guard read
it. Drafts 32–34 add its behaviour.

## App-developer API
App code:
```swift
// app/config/admin_membership_routes.swift
static let membershipTiers = Resources(AdminMembershipTiersController.self,
    index: …, new: …, create: …, edit: …, update: …, destroy: …)

// create / update: no after-commit hooks in Cumulus (ADR 0040 decision 8)
try await tier.save(on: req.db)
if req.application.stripe.isConfigured, !tier.syncedToStripe {   // STRIPE_SECRET_KEY + STRIPE_PUBLISHABLE_KEY set
    try await req.queue.enqueue(SyncMembershipTierJob(tierID: tier.id))
}

// SyncMembershipTierJob, after storing the ids (draft 13's API)
try await job.broadcast(to: "membership_tiers") {
    $0.replace("membership_tier_\(tier.id.hexString)_card", with: TierCard(tier: tier, members: n))
    $0.replace("membership_tier_\(tier.id.hexString)_row", with: TierRow(tier: tier, members: n))
}
```

## Rails analogue / deliberate divergence
`after_commit` + `perform_later` becomes an explicit enqueue after the
write. `Turbo::StreamsChannel.broadcast_replace_to` becomes draft 13's
broadcast API. The Stripe calls go through draft 30's client.

## Acceptance Criteria
- [ ] `MembershipTier` and `Membership` models exist with Prose's fields;
      `stripePriceID` has a sparse unique index (ADR 0034). Test.
- [ ] Admin CRUD matches Prose: validation errors answer 422 with the
      form; the currency select lists Prose's supported currencies; new
      tiers default to the site's payments currency. Tests.
- [ ] Destroying a tier with any membership is refused with Prose's alert
      and leaves the tier. Test.
- [ ] The index shows current member counts (`active` or `trialing`) and
      the "Syncing" badge rules above. Test.
- [ ] Saving a tier with payments configured (`STRIPE_SECRET_KEY` and
      `STRIPE_PUBLISHABLE_KEY` set) and an id missing enqueues one
      `SyncMembershipTierJob`; with either variable unset it enqueues
      nothing, and the tier admin still works. Tests.
- [ ] The job creates the product only when `stripeProductID` is blank,
      and the price only when `stripePriceID` is blank, storing each as
      it goes, so a retry after a failed price call does not create a
      second product. Test with a stubbed Stripe client (draft 30).
- [ ] The job sends the price with draft 30's pinned API version,
      `recurring[interval]` from the tier, and the amount in cents. Test
      on the stubbed request.
- [ ] After syncing, the job broadcasts the two replaces on
      `membership_tiers`. Test with draft 13's test helper.
- [ ] Only signed-in admins can subscribe to `membership_tiers`; a
      writer, a subscriber or an anonymous socket is refused. Test
      (owner decision 2).
- [ ] Writers get 403 or Prose's not-authorized redirect on every tier
      action (owner decision 2). Test.
- [ ] Editing price, currency or interval on a synced tier is refused
      with a validation message (owner decision 2). Test.
- [ ] Manual check, recorded in the PR: with Stripe test keys, a new
      tier's "Syncing" badge clears without a reload.

## Tests
prose-swift `AppTests` against a real Mongo; Stripe through a stubbed
`Client`, never the network.

## Out of scope
- Syncing existing tiers when the Stripe keys are first set (Prose does
  not; a tier sync runs only on a tier save).
- Archiving Stripe products or prices on delete (Prose does not).
- The public pricing page (draft 32).
