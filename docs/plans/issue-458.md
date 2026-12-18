# Issue #458: Port: membership tiers admin, the Stripe product/price sync job, and its `membership_tiers` broadcast

Planned 2026-12-17 against cumulus `6b657ae` (origin/master), prose-swift
`42164bb` (origin/master, worktree `../prose-swift-458`, branch
`issue-458-membership-tiers`) and prose-rails `c176ff7`. Rails paths below are
relative to `~/Projects/full-stack-vapor/prose-rails`; Swift paths are
relative to the prose-swift worktree unless they start with `docs/`.

## Understanding

Port Prose's membership tiers to prose-swift: two models, an admin-only CRUD
screen, a job that creates the Stripe product and price, and the first
Turbo Stream broadcast in the port. All code lands in prose-swift. The
cumulus side is this plan and a ledger tick.

**The three blockers are merged and usable.**
- #457: `app/services/Stripe/` (`StripeClient.createProduct`, `createPrice`,
  `StripePrice.Interval`), `app/config/StripeSettings.swift`
  (`app.stripe.isConfigured`, `app.stripe.client(over:)`), and the test stub
  `stubStripe(_:answers:)` in `Tests/AppTests/Support/StubClient.swift` with
  fixtures `product.json` (`prod_TestGold`) and `price.json`
  (`price_TestGoldMonthly`).
- #447: `SiteSetting.paymentsCurrency` (default `"usd"`), `Currency.names`,
  `Currency.symbol`, `Currency.options`.
- #440: `Broadcasts`, `StreamName`, `StreamSubscription`,
  `TurboStreamSource`, `app.cumulus.streams.broadcast` and
  `streams.record` are in cumulus. prose-swift uses none of them yet: it has
  no `Broadcasts` route, no `app/streams/` and no `StreamName` extension.
  This issue creates them.

The shared cumulus checkout that prose-swift builds against was at `f41194c`,
seven commits behind origin/master. The only `Sources/` difference is
`Sources/CumulusCore/Storage/Variant*` and `AttachmentMiddleware.swift`
(#535), which this issue does not touch. Nothing here needs a pull. I did not
run a build.

**Prose behaviour the issue body leaves out** (read in the source, planned
against):
- `stripe_product_id` has a unique index too
  (`db/migrate/20260313023240_create_membership_tiers.rb:18`).
- There is no delete button for a tier in any view
  (`app/views/admin/membership_tiers/`). Destroy is reachable only by a
  hand-made request. The port keeps the route and adds no button.
- `dependent: :restrict_with_error` (`membership_tier.rb:6`) refuses the
  delete when the tier has a membership of **any** status, canceled included.
  The alert text says "active members"; it is ported as written.
- `currency` is validated for presence only (`membership_tier.rb:10`), not
  for being in the list.
- The index subscribes when any tier is unsynced, whether or not payments
  are configured (`index.html.erb:3-5`).
- The broadcast runs whenever payments are configured, even when the job
  created nothing (`sync_membership_tier_job.rb:24`).
- The sidebar shows a "Memberships" section only when payments are
  configured (`app/views/layouts/_admin_sidebar_content.html.erb:49-58`).
  Its "Tiers" link asks for the icon `"collection"`, which is not in
  `AdminHelper::ICONS` (`app/helpers/admin_helper.rb:2-24`), so the link
  renders with no icon (`admin_helper.rb:113`).
- `ApplicationJob` has no `retry_on` (`app/jobs/application_job.rb`), so a
  failed sync is not retried in Prose. A Cumulus job retries five times by
  default. The port keeps the Cumulus default, which the "retry after a
  failed price call" criterion assumes.

**Interpretations I am planning against. Each is flagged for the owner.**

1. **"Only signed-in admins can subscribe" is enforced by the page that
   signs, as ADR 0071 decision 6 settles it.** `Routes.adminStreams` sits
   under `RequireAuthentication` only, because #466 needs writers on the
   same route. The index page, behind `RequireAdmin`, is the only place a
   `membership_tiers` subscription is signed. So: an anonymous browser and a
   reader are redirected by the filter even when they hold a valid token; a
   writer is never handed a token, and a request without one answers 403.
   **Residual:** a writer who obtains an admin's signed URL can subscribe
   with it for up to a day. ADR 0071 decision 6 considered binding the token
   to its viewer and rejected it. If the owner wants the criterion to hold
   against that case too, tokens are bound to their route (ADR 0071's
   2026-12-16 amendment), so a second `Broadcasts` route under `RequireAdmin`
   would do it with no framework change. That departs from the ADR's sample
   and from this issue's "subscribe with `Routes.adminStreams`", so it is
   not planned. It is a question for the owner, not a gap.
2. **"Synced" for the edit refusal means the stored tier has a
   `stripePriceID`.** The price is what Stripe charges, and the product is
   always stored before it, so this equals "both ids present" in every
   reachable state. The rule reads the stored document, not the form's copy.
3. **The sidebar link is in scope**, though no criterion names it. No draft
   (31 to 34) owns the "Memberships" section, and without it the page is
   reachable only by typing its URL. It is step 9, and it can be cut without
   touching any criterion.
4. **Both Stripe ids get a sparse unique index**, as Prose has. The
   criterion names only `stripePriceID`.

## Milestone

M5, track D (money). The Prose need: a tier is what a reader buys (#459) and
what a comp grants (#461). `app/models/Subscriber.swift:36` marks memberships
`TODO(M5)`. Tier counts and the delete guard read `Membership`, so its fields
land here.

## ADR Coverage

**No new framework API. No framework gap found. ADR 0087 is not needed.**

Every framework call the port makes is already covered:

| Need | ADR |
|---|---|
| `Routes.adminStreams = Broadcasts("streams", in: admin)`, `subscription(to:on:)`, `<TurboStreamSource>`, `streams.broadcast(to:_:)`, `streams.record` | 0071 and its 2026-12-16 amendment |
| Stripe over Vapor's `Client`, pinned version, keys from the environment, stubbed `Client` in tests | 0083 (app code) |
| Sparse unique index on an optional field | 0034 decision 2 |
| Explicit enqueue after the write, no after-commit hook | 0040 decision 8 |
| `readonlyFields` so a form save never writes the Stripe ids | 0061 |
| Conditional `updateAll` as a claim | 0046 |
| `.custom` validation that queries `write.db` | 0030 decision 5 |
| `count(groupedBy:on:)` for member counts | existing (`Category.postCounts` uses it) |
| `FormOutcome.invalid` (422) and `.redirect(to:notice:)` / `alert:` | existing |

One thing looks like a gap and is not. A prose-swift test cannot watch an
admitted subscription: `streams.close()` and `subscriberCount` are `package`,
and the in-memory tester collects the whole body, so a `GET` of the stream by
an admitted user never returns. ADR 0071 decision 10 chose this ("it does not
cover the HTTP wire, which is the framework's job to test"). App tests pin the
refusals and read broadcast content with `streams.record`.

## Files to Touch

### prose-swift (worktree `../prose-swift-458`)

New app files:
- `app/models/MembershipTier.swift` — `@Model("membership_tiers")`: fields, `Interval`, indexes, `readonlyFields`, validations, `ordered`, `isSyncedToStripe`, `formattedPrice`, `intervalLabel`.
- `app/models/MembershipTier+Write.swift` — the blank initializer, `Draft`, `apply(_:)`, `currentMemberCounts(on:)`, the guarded `destroy(on:)`.
- `app/models/MembershipTier+Syncable.swift` — the enqueue rule and the two conditional id writes the job uses.
- `app/models/Membership.swift` — `@Model("memberships")`: fields, `Status`, indexes, `current`. No behaviour.
- `app/jobs/SyncMembershipTierJob.swift` — the sync and the broadcast.
- `app/streams/StreamName+Prose.swift` — `StreamName.membershipTiers` only; #466, #467 and #470 add theirs.
- `app/config/admin_streams_routes.swift` — `Routes.adminStreams`.
- `app/config/admin_membership_routes.swift` — `Routes.adminMembershipTiers`.
- `app/controllers/admin/MembershipTiersController.swift` — `Admin.MembershipTiersController` and the `AdminTierListing` row value.
- `app/views/admin/membership_tiers/index.html`, `new.html`, `edit.html` — the three pages.
- `app/views/components/admin/tier_card.html`, `tier_row.html` — `AdminTierCard` and `AdminTierRow`, used by the index and by the broadcast.
- `app/views/components/admin/tier_fields.html` — `AdminTierFields`, the shared form body.
- `app/views/components/admin_nav_text_link.html` — a sidebar link with no icon, as Prose renders "Tiers" (step 9).

Changed app files:
- `app/models/Currency.swift` — add `format(_:_:)`; drop the "waits for the tiers" sentence.
- `app/models/Subscriber.swift` — line 36's `TODO(M5)` becomes a pointer to `Membership` and to #459 to #461 for its behaviour.
- `app/models/Current.swift` — add `Current.paymentsConfigured` (step 9).
- `app/filters/LoadAdminLayout.swift` — set `Current.paymentsConfigured` from `req.application.stripe.isConfigured` (step 9).
- `app/views/components/admin_sidebar.html` — the "Memberships" section (step 9).
- `app/config/configure.swift` — add both models to `app.cumulus.models` and the job to `app.cumulus.queue.jobs`.
- `app/config/routes.swift` — list `adminStreams` and `adminMembershipTiers` in `body`; update the comment above the admin group.
- `README.md` — a "Membership tiers" section under Admin.
- `bin/demo-m1` — `EXPECTED` gains `, membership_tiers 0, memberships 0`.

New test files:
- `Tests/AppTests/Support/MembershipTiersTestDatabase.swift` — the suites' databases and fixtures.
- `Tests/AppTests/MembershipTierModelTests.swift` — model, validations, guard, counts, `Currency.format`.
- `Tests/AppTests/AdminMembershipTiersTests.swift` — the admin through the routes, the enqueue rule, the stream refusals.
- `Tests/AppTests/SyncMembershipTierJobTests.swift` — the job against the stubbed `Client`, and the broadcast.

Changed test files:
- `Tests/AppTests/ModelDeclarationTests.swift` — the two models' index descriptions.
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite` gains the four tier write routes.
- `Tests/AppTests/SeedsTests.swift` — `seededLine` and `productionSeededLine` gain `, membership_tiers 0, memberships 0`.
- `Tests/AppTests/Support/AdminScope.swift` — set `Current.paymentsConfigured` (step 9).
- `Tests/AppTests/AdminLayoutTests.swift` — the sidebar section's three cases (step 9).

### cumulus (this worktree)

- `docs/plans/issue-458.md` — this plan.
- `docs/issues/m5/README.md` — tick `#458 (31-port-membership-tiers-and-stripe-sync)` with the prose-swift PR number, and add an unticked box for the follow-up in Risks (Stripe `Idempotency-Key`).
- `.claude/agent-memory/issue-planner/` — the planner's notes; versioned on purpose, staged by explicit path.

No file under `Sources/` or `Tests/` in cumulus changes.

## Order of Operations

Each step ends with `swift build --build-tests` in the prose-swift worktree.
Run the tests with
`CUMULUS_TEST_MONGO_URL=mongodb://localhost:27045/prose_swift_test`.

**0. Check the ground.** In the worktree, `git fetch && git status`: rebase on
origin/master if it moved past `42164bb`. Do not modify `../cumulus`. If the
build fails on a cumulus symbol, tell the coordinator; do not edit
`Package.swift`.

**1. `Currency.format`.** `static func format(_ cents: Int, _ code: String) -> String`:
the symbol, then `cents / 100` with two decimals (`currency.rb:25-27`). Build
it from integer division and remainder, so no float rounding is involved:
`1000` gives `$10.00`, `1999` and `"eur"` give `€19.99`, `5` gives `$0.05`,
an unknown code gives `$`.

**2. The models.**

`MembershipTier`:

| Field | Type | Rails |
|---|---|---|
| `id` | `ObjectID` | |
| `name` | `String` | `name`, not null |
| `description` | `String?` | `description` |
| `priceCents` | `Int` | `price_cents`, not null |
| `currency` | `String` | `currency`, default `"usd"` |
| `interval` | `Interval` | `interval`, default month |
| `stripePriceID` | `String?` | `stripe_price_id` |
| `stripeProductID` | `String?` | `stripe_product_id` |
| `active` | `Bool = true` | `active` |
| `position` | `Int = 0` | `position` |
| `createdAt`, `updatedAt` | `Date` | timestamps |

- `enum Interval: String, Codable, Sendable, CaseIterable { case month, year }`
  with `label` (`"Month"`, `"Year"`, Rails `interval.capitalize`) and
  `stripe` (the matching `StripePrice.Interval`).
- `indexes`: `Index(\.active)`, `Index(\.stripePriceID, unique: true, sparse: true)`,
  `Index(\.stripeProductID, unique: true, sparse: true)`.
- `readonlyFields`: `[\.stripeProductID, \.stripePriceID]`. Only the job
  writes them, with `updateAll`. Without this, an admin saving a copy read
  before the job finished would write `nil` back over the ids, and the next
  save would create a second product.
- `validations`, in Prose's order (`membership_tier.rb:8-11`):
  `.presence(\.name)`; a `.custom` adding `"must be greater than 0"` to
  `\.priceCents` when it is `<= 0`; `.presence(\.currency)`; then the
  owner-decision rule below. `interval` is an enum, so its presence rule has
  nothing to check.
- **The synced-edit rule** (owner decision 2), a `.custom`: when
  `write.operation == .update`, load the stored tier with
  `MembershipTier.where(\.id == tier.id).first(on: write.db)`. If it has a
  `stripePriceID`, add `"cannot be changed once the tier is synced to Stripe"`
  to each of `\.priceCents`, `\.currency`, `\.interval` whose value differs
  from the stored one. The messages read "Price cents cannot be changed
  once the tier is synced to Stripe", and likewise "Currency …" and
  "Interval …".
- `ordered`: `MembershipTier.where().sort(\.position).sort(\.priceCents).sort(\.id)`
  (`membership_tier.rb:14`; the `_id` tie-break makes the order stable).
- `isSyncedToStripe`: both ids non-blank (`syncable.rb:8-10`). The spelling
  is ADR 0071's; the issue's sketch says `syncedToStripe`.
- `formattedPrice`: `Currency.format(priceCents, currency)`. `intervalLabel`:
  `/mo` or `/yr` (`membership_tier.rb:24-30`).

`Membership` (`db/migrate/20260313023241_create_memberships.rb`):
`id`, `subscriberID: ObjectID`, `membershipTierID: ObjectID`,
`stripeSubscriptionID: String?`, `stripeCustomerID: String?`,
`status: Status = .active`, `currentPeriodStart: Date?`,
`currentPeriodEnd: Date?`, `canceledAt: Date?`, `createdAt`, `updatedAt`.
- `enum Status: String, Codable, Sendable, CaseIterable` with raw values
  `active`, `past_due`, `canceled`, `incomplete`, `trialing` (Stripe's own
  spellings, so #460 can map without a table; case names `active`,
  `pastDue`, `canceled`, `incomplete`, `trialing`).
- `indexes`: `Index(\.subscriberID)`, `Index(\.membershipTierID)`,
  `Index(\.stripeSubscriptionID, unique: true, sparse: true)`,
  `Index(\.stripeCustomerID)`, `Index(\.status)`.
- `current`: `Membership.where(.in(\.status, [.active, .trialing]))`
  (`membership.rb:11`). Nothing else from `membership.rb`.

Add both to `app.cumulus.models`, after `WebhookDelivery.self`, in the order
`MembershipTier.self, Membership.self`. Update the three seeded-line strings
(`SeedsTests.seededLine`, `productionSeededLine`, `bin/demo-m1` `EXPECTED`)
in the same commit. Update the `Subscriber.swift` comment.

**3. `MembershipTier+Write.swift`.**
- `init(currency:now:)`: a new, unsaved tier: blank name, `priceCents` 0,
  the given currency, `.month`, active, position 0, no ids
  (`membership_tiers_controller.rb:13-15`).
- `Draft: Decodable, Sendable`: `name: String?`, `description: String?`,
  `priceCents: Int?`, `currency: String?`, `interval: Interval?`,
  `active: Bool`, `position: Int?` (`:52-54`). The form's field names are
  these property names, flat, as every other admin form in the port.
- `apply(_:)`: `name = draft.name ?? ""`; a blank description is `nil`;
  `priceCents = draft.priceCents ?? 0`; `currency = draft.currency ?? ""`;
  `interval = draft.interval ?? interval`; `active = draft.active`;
  `position = draft.position ?? 0`. It never touches the Stripe ids.
- `static func currentMemberCounts(on:) -> [ObjectID: Int]`:
  `Membership.current.count(groupedBy: \.membershipTierID, on: db)`, one
  aggregation (`membership_tier.rb:16-18`; Prose's own test pins "a single
  grouped query").
- `func currentMemberCount(on:) -> Int` for the job's one tier.
- `func destroy(on:) async throws -> Bool`: `false` without deleting when
  `Membership.where(\.membershipTierID == id).exists(on: db)`; otherwise
  delete and return `true`.

**4. `MembershipTier+Syncable.swift`.**
- `func enqueueStripeSync(ifConfigured stripe: StripeSettings, queue: JobQueue) async throws`:
  enqueue `SyncMembershipTierJob(tierID: id)` when `stripe.isConfigured` and
  `!isSyncedToStripe` (`syncable.rb:14-20`). Both write actions call it after
  the save (ADR 0040 decision 8).
- `storeStripeProductID(_:on:) -> Bool` and `storeStripePriceID(_:on:) -> Bool`:
  `MembershipTier.where(\.id == id, \.stripeProductID == nil).updateAll(.set(\.stripeProductID, to: value), on: db) == 1`,
  and the same for the price. Rails analogue: `update_columns` (`:11`, `:21`).
  The condition makes a second job that lost a race keep the stored id
  instead of overwriting it.

**5. `SyncMembershipTierJob`.** `struct SyncMembershipTierJob: Job { var tierID: ObjectID }`,
default attempts and backoff. `perform`:
1. Return when `!job.application.stripe.isConfigured`
   (`sync_membership_tier_job.rb:5`): no request, no broadcast.
2. Load the tier; return when it is gone.
3. `let stripe = try job.application.stripe.client(over: job.application.client)`.
4. If `stripeProductID` is blank: `createProduct(name:description:)`, then
   `storeStripeProductID`. Re-read the tier.
5. If `stripePriceID` is blank: `createPrice(product: tier.stripeProductID!, unitAmount: tier.priceCents, currency: tier.currency, interval: tier.interval.stripe)`
   (guard the optional; do not force-unwrap), then `storeStripePriceID`.
   Re-read the tier.
6. Broadcast once, both streams in one message (ADR 0071's sample):
   ```swift
   job.application.cumulus.streams.broadcast(
       to: .membershipTiers,
       .replace("membership_tier_\(tier.id.hexString)_card",
                AdminTierCard(tier: tier, memberCount: count, paymentsConfigured: true)),
       .replace("membership_tier_\(tier.id.hexString)_row",
                AdminTierRow(tier: tier, memberCount: count, paymentsConfigured: true)))
   ```
A `StripeError` propagates, so the queue retries. Log nothing that carries
Stripe's message (`StripeError`'s own description is safe). Register the job
in `app.cumulus.queue.jobs`. Add `StreamName.membershipTiers`
(`StreamName("membership_tiers")`) in `app/streams/StreamName+Prose.swift`.

**6. Components.** `AdminTierCard` and `AdminTierRow` take
`(tier: MembershipTier, memberCount: Int, paymentsConfigured: Bool)` and
port `_tier_card.html.erb` and `_tier_row.html.erb` line for line: the root
ids `membership_tier_<hex>_card` and `membership_tier_<hex>_row`, the Active
or Inactive badge with Prose's classes, the yellow `Syncing…` badge when
`paymentsConfigured && !tier.isSyncedToStripe`, the count, the edit link
(`Routes.adminMembershipTiers.editPath(tier.id)`).
**They must not read `Current.*`**: the job renders them with no request, and
an unset `RequestLocal` traps the process. `AdminTierFields` ports
`_form.html.erb`: name, description (3 rows), "Price (cents)" as a number
input with `min="1"`, placeholder `1000` and the help line (an unsaved 0
renders as an empty value), an Interval `<select>` over `Interval.allCases`,
a Currency `<select>` over `Currency.options`, Position (`min="0"`), the
Active checkbox (`value="1"`), Cancel and the submit button. When the tier
has a `stripePriceID`, show one line under the price row: "Price, interval
and currency cannot be changed once the tier is synced to Stripe." Plain
`<select>`s, as Prose uses here, not `AdminCustomSelect`.

**7. Controller, pages, routes.** `Admin.MembershipTiersController`
(`membership_tiers_controller.rb`):
- `index`: `ordered` tiers and `currentMemberCounts` zipped into
  `[AdminTierListing]` (`tier`, `memberCount`);
  `paymentsConfigured: req.application.stripe.isConfigured`; and
  `updates: tiers.contains { !$0.isSyncedToStripe } ? try Routes.adminStreams.subscription(to: .membershipTiers, on: req) : nil`.
- `new`: `MembershipTier(currency: Current.site.value.paymentsCurrency)`.
- `create`: apply the draft, `create(on:)`; on `ValidationFailed` answer
  `.invalid` with the new page; else `enqueueStripeSync`, then redirect to
  the index with "Tier created."
- `edit(id:)`, `update(id:)`: the same with `save(on:)` and "Tier updated."
- `destroy(id:)`: "Tier deleted." on `true`; on `false` redirect to the index
  with the **alert** "Cannot delete a tier with active members."
- An unknown id is a 404 (`MembershipTier.find(\.id, id, on:)`).

Pages: `index.html` ports `index.html.erb` (title "Membership Tiers", the
"New Tier" button, the mobile cards, the desktop table with headers Name,
Price, Interval, Status, Members, the empty state "No membership tiers" /
"Create your first tier to start accepting paid memberships."), with
`@if let updates { <TurboStreamSource subscription={ updates } /> }` first.
`new.html` and `edit.html` are the headings "New Tier" and "Edit Tier" over a
form holding `{ context.csrfTokenField }` and `AdminTierFields`; submit
labels "Create Membership tier" and "Update Membership tier" (Rails'
defaults; no locale overrides them).

Routes:
- `admin_membership_routes.swift`: `static let adminMembershipTiers = Resources(in: admin, index:, new:, create:, edit:, update:, destroy:)`
  over `Admin.MembershipTiersController`'s actions, keyed by id, no `show`
  (`config/routes.rb:137`). `Resources` takes its path segment from the
  controller's type name, underscored
  (`Sources/CumulusCore/Routing/Resources.swift:97-99`), so the type must be
  named `MembershipTiersController` to give `/admin/membership_tiers`.
- `admin_streams_routes.swift`: `static let adminStreams = Broadcasts("streams", in: admin)`.
- `routes.swift`, inside `Group(before: LoadAdminSite(), StartFormToken())`:
  a new sibling group `Group(before: RequireAuthentication()) { adminStreams }`
  (no `LoadAdminLayout`: the stream renders no page), and
  `adminMembershipTiers` in a `Group(before: RequireAdmin())` inside the
  authenticated group, after the settings group, with a comment naming owner
  decision 2.
- Add the four write routes to `AdminPostsTests.onlyThePostsRoutesWrite` at
  their registration position.

**8. Tests** (see Test Strategy). Write each suite beside the step it
covers; this step is the point where all of them pass.

**9. Sidebar** (separable; see Understanding 3).
- `Current.paymentsConfigured = RequestLocal<Bool>()`, set by
  `LoadAdminLayout` and by `AdminScope.run` (a new parameter,
  default `false`).
- `admin_sidebar.html`: between Audience and System,
  `@if Current.paymentsConfigured.value && Current.user.value.role == .admin`,
  a section headed "Memberships" with one `AdminNavTextLink` labelled
  "Tiers". `AdminNavTextLink(label:path:)` is `AdminNavLink`'s two branches
  without the `<svg>`. #461 adds "Members" and "Revenue" to the section.
- The four whole-document sidebar pins do not move: they render through
  `AdminScope` with payments off.

**10. Docs and gate.** README: a "Membership tiers" section under Admin
(admin-only, the fields, the sync and when it runs, the three fields locked
after sync, the delete guard, that the badge clears over the stream, that a
failed sync retries five times and then waits for the next save). Run
`swift format`, then `bin/check` with Mongo up. Do the manual check and
record it in the PR. Then the cumulus ledger PR.

## Test Strategy

Swift Testing, real MongoDB, Stripe only through `StubClient`. Every
Mongo suite is `.serialized` and gated with
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`.

**`MembershipTiersTestDatabase`** (model on `WebhooksTestDatabase`): three
databases, one per suite (`prose_swift_membership_tiers_test`,
`prose_swift_membership_tier_model_test`, `prose_swift_membership_tier_sync_test`).
`withApp` drops `User`, `Session`, `Identity`, `SiteSetting`, `Subscriber`,
`MembershipTier`, `Membership`; runs `configureServices`; then
**`configureStripe(app) { _ in nil }`**, so a developer's keys in `.env`
cannot turn payments on; runs the in-process `db prepare`; inserts the
fixture site; resets the queue. A test that wants payments on calls
`stubStripe(app, answers:)`. Helpers: `tier(...)` and `membership(...)`
stored with `insert` (so a test can store ids and any status).

**`MembershipTierModelTests`** ("Membership tier model"):
- `Currency.format` cases from step 1 (no database).
- `formattedPrice`, `intervalLabel`, `isSyncedToStripe` for none, one and
  both ids.
- validations: blank name, price 0, blank currency give Prose's messages in
  Prose's order; a valid tier saves.
- `ordered` sorts by position, then price.
- after `db prepare`, two tiers with no Stripe ids both save, and a second
  tier with a stored `stripePriceID` already in use is refused by the server
  (insert throws). The same for `stripeProductID`.
- a form save leaves stored Stripe ids alone: store ids with the `store…`
  methods, save a copy read before them, re-read, ids still there.
- `storeStripeProductID` returns `false` and keeps the stored id when one is
  already there; the same for the price.
- the synced-edit rule: with a stored `stripePriceID`, changing price,
  currency or interval is refused with the three messages and the document
  is unchanged; changing name, description, position or active saves; with
  no stored price id all three edits save.
- `currentMemberCounts`: memberships in all five statuses on one tier count
  2 (`active`, `trialing`); a tier with none has no key.
- `destroy` returns `false` and leaves the tier when it has one canceled
  membership; returns `true` and deletes when it has none.

**`ModelDeclarationTests`**: `MembershipTier.indexes.map(\.description)` and
`Membership.indexes.map(\.description)` equal the declared lists, including
`unique sparse` on the three Stripe id indexes.

**`AdminMembershipTiersTests`** ("Admin membership tiers"), through the
routes with `AdminBrowser` and `TestBrowser`:
- anonymous: `GET /admin/membership_tiers` redirects to sign-in.
- **writer, every action** (index, new, create, edit, update, destroy):
  303 to `/admin` with "You are not authorized to perform this action.";
  no tier is created, changed or deleted, and no job is enqueued.
- new: the currency select lists exactly `USD ($)`, `EUR (€)`, `GBP (£)`,
  `CAD ($)`, `AUD ($)` in that order; with the site's `paymentsCurrency`
  set to `eur`, `eur` is selected. Read with `RenderedForm`.
- create: redirects with "Tier created." and stores the fields; an invalid
  form (blank name, price 0) answers 422 with the form, the messages and
  the typed name, and stores nothing.
- update: redirects with "Tier updated."; an invalid one answers 422.
- synced tier: `PATCH` changing the price answers 422 with the message and
  the stored price is unchanged; `PATCH` changing only the name redirects.
  The edit page shows the locked-fields line only for a synced tier.
- destroy: a tier with a membership redirects with the alert "Cannot delete
  a tier with active members." and the tier remains; one without is deleted
  with "Tier deleted."
- index: the count shown in a tier's card and row is its `active` plus
  `trialing` memberships; the empty state when there are none.
- badge matrix, in both card and row: payments on and unsynced shows
  `Syncing…`; payments on and synced does not; payments off and unsynced
  does not.
- stream source: `<turbo-stream-source src="/admin/streams?s=` is present
  when any tier is unsynced (payments on or off) and absent when all are
  synced or there are none.
- enqueue rule: with `stubStripe`, a create leaves exactly one
  `SyncMembershipTierJob` whose `tierID` is the new tier's
  (`queue.enqueued(SyncMembershipTierJob.self).only`); an update of an
  unsynced tier enqueues one; an update of a synced tier enqueues none.
  With only the secret key set, and with neither, create and update enqueue
  nothing and still redirect.
- stream refusals. Take a real token from an admin's index page first, so
  the refusals are not vacuous:
  - a fresh browser with that token is redirected to sign-in;
  - a signed-in reader (`SubscribersTestDatabase.signIn`) with that token is
    redirected to sign-in;
  - a writer's `GET /admin/streams` with no `s`, and with a tampered `s`,
    answers 403; the writer's index answer carries no `turbo-stream-source`.
  - **Never request the stream with a valid token as a signed-in staff
    user.** It is admitted and the in-memory tester does not return.

**`SyncMembershipTierJobTests`** ("Sync membership tier job"), each with
`stubStripe` and `queue.performEnqueued`:
- full sync: answers `[product, price]`; two requests, in order
  `POST https://api.stripe.com/v1/products` then `POST …/v1/prices`; both
  carry `Stripe-Version: \(StripeClient.apiVersion)` and the stub's bearer
  key; the price body is exactly
  `product=prod_TestGold&unit_amount=1000&currency=usd&recurring%5Binterval%5D=month`;
  the tier stores both ids; the queue is empty.
- a yearly tier sends `recurring%5Binterval%5D=year`.
- a description is sent only when the tier has one.
- **retry after a failed price call**: answers `[product, 500]`; the first
  drain throws (wrap it); the product id is stored and the price id is not.
  Then `stub.enqueue(price)` and drain at `start + 3 s` (the first retry
  delay; copy `DeliverWebhookJobTests.start()`). Exactly one request ever
  went to `/v1/products`; both ids are stored.
- product id already stored: one request, to `/v1/prices`, naming that
  product.
- both ids stored: no request; the broadcast still happens.
- payments off (`app.stripe = StripeSettings()` after enqueueing): no
  request, no id, no broadcast, the queue is empty.
- the tier was deleted: no request, no error.
- broadcast: `let recording = app.cumulus.streams.record(.membershipTiers)`
  before the drain; `received()` has actions `["replace", "replace"]` and
  targets `membership_tier_<hex>_card`, `membership_tier_<hex>_row`; neither
  stream's HTML contains `Syncing`; the card shows `$10.00/mo`; with two
  current memberships the row shows `2`.

**Existing tests that change, and why none is a regression:**
- `AdminPostsTests.onlyThePostsRoutesWrite`: four new write routes exist.
- `SeedsTests.seededLine`, `productionSeededLine`, `bin/demo-m1` `EXPECTED`:
  two more models are counted, both at 0.
- `AdminScope.run`: one more `RequestLocal` set. Its callers are unchanged.
- `AdminLayoutTests` (step 9), three new cases: an admin with payments on
  sees "Memberships" and a "Tiers" link to `/admin/membership_tiers` with no
  `<svg>`; an admin with payments off does not; a writer with payments on
  does not.

**Manual check, recorded in the prose-swift PR:** with `STRIPE_SECRET_KEY`
and `STRIPE_PUBLISHABLE_KEY` set to test-mode keys, run `cumulus dev`, create
a tier, and watch the `Syncing…` badge clear without a reload. Record the
product and price ids shown in the Stripe test dashboard, without the keys.

**Linux:** prose-swift master does not type-check on Swift 6.2 until cumulus
#543 lands. A container run is out of scope; say so in the PR.

## Non-Goals

- **No change under cumulus `Sources/` or `Tests/`.** A need found while
  building is a gap issue, not a workaround.
- **No second `Broadcasts` route** and no viewer-bound token
  (Understanding 1). Raise it with the owner; do not build it.
- **No `Membership` behaviour**: no `grant`, `cancel`, `isComplimentary`,
  `byRecency`, no `Subscriber` membership methods, no `paidMember`. Those are
  #459 to #461.
- **No `MembershipTier.active` scope** until a caller exists (#459, #461).
- **No sync when the keys are first set**, no archiving of Stripe products or
  prices on delete, no pushing a changed name or description to Stripe.
  Prose does none of them.
- **No currency inclusion rule.** Prose validates presence only.
- **No delete button** on any tier page.
- **No "Members" or "Revenue" sidebar links**, no revenue or members pages
  (#461), no public pricing page (#459), no Stripe webhook (#460).
- **No seeded tiers.** Prose's `db/seeds.rb` has none.
- **No `Idempotency-Key` on the Stripe calls** and no change to
  `StripeClient` (follow-up below).
- **No change to `configureStripe`**, `AdminNavLink` or `AdminIcon`.
- **No `turbo-stream-source` on any other page**, and no stream names for
  #466, #467 or #470.
- **No refactor of the other admin controllers** toward shared row or form
  helpers.

## Risks

- **Broadcast components and `Current`.** A component the job renders that
  reads `Current.site` or any other `RequestLocal` traps and ends the whole
  test process, not one test. The sync suite's broadcast test is the guard;
  run it early.
- **A hanging test.** One `GET` of the stream by an admitted user blocks the
  suite forever. The rule is stated in Test Strategy.
- **Shared files with parallel sessions.** `routes.swift`, `configure.swift`
  (`prose-swift-450` edits it and `SeedsTests`), `admin_sidebar.html`,
  `Current.swift`, `AdminPostsTests`, `README.md`. Rebase late and keep both
  sides' lines. The seeded-line strings must list models in
  `app.cumulus.models` order after the merge.
- **A lost Stripe answer.** If `POST /v1/products` succeeds at Stripe but
  the answer is lost, the retry creates a second product and the first is an
  orphan. Prose has the same exposure on a manual re-save. Stripe's
  `Idempotency-Key` header would close it. Follow-up for the ledger:
  "prose-swift: `StripeClient` create calls send no `Idempotency-Key`; a
  retried tier sync after a lost answer can leave an orphan product (found
  planning #458)."
- **Two jobs for one tier.** Two quick saves enqueue two jobs. The
  conditional id writes keep one stored id; the loser's Stripe object is an
  orphan. Accepted, as in Prose.
- **Edit during sync.** An admin who changes the price while the job is
  between its read and the price call gets a Stripe price at the old amount.
  The re-read before the price call narrows this to one HTTP call. It is not
  closed.
- **Delete guard race.** A membership created between the guard's check and
  the delete is left pointing at no tier. Rails has a foreign key; Mongo
  does not. #459 to #461 must tolerate a missing tier.
- **Parked jobs.** After five failed attempts the job is parked and the
  badge stays until the next save of that tier, which enqueues again. This
  is Prose's behaviour after its single attempt.
- **Blank or non-numeric price.** A blank price shows "Price cents must be
  greater than 0" where Rails shows "can't be blank" and "is not a number";
  a non-numeric one is refused by form decoding before validation. A
  browser's number input sends neither.
- **An unknown `interval` value** is refused by form decoding; Rails raises
  `ArgumentError` (a 500).
- **The route path comes from the controller's type name.** Renaming
  `MembershipTiersController` moves every tier URL; the route-table pin in
  `AdminPostsTests` catches it.
- **First SSE in production.** Whether the TLS proxy buffers
  `text/event-stream` is #477's named check (ADR 0071), not this issue's.
  The manual check here runs without a proxy.

## Complexity Assessment

high — no framework work and no new API, but about thirty files: two models,
a job with retry and race rules, the port's first broadcast route and
stream-authorization tests, an owner-decided validation that reads stored
state, and six shared files and pins that parallel sessions also edit.

## Amendment 2026-12-17: review fixes (owner approved "Fix them")

Fixes for the non-blocking findings and nits from the review comment on prose-swift#60. All in prose-swift; no framework change.

1. **Sync race.** In `SyncMembershipTierJob` and `MembershipTier+Syncable.swift`, the conditional write that stores `stripePriceID` must also match the `priceCents`, `currency` and `interval` that were sent to Stripe, not only `stripePriceID == nil`. When the claim loses because an admin edited those fields mid-call, the tier stays unsynced and the job ends without error. A later save enqueues a fresh sync, which creates a new price on the same product; the orphan price is accepted and covered by #549. Test: change the tier's price between the stubbed product/price calls (or before the claim) and assert the tier is left without a `stripePriceID`, and the broadcast still shows it unsynced, or no broadcast is sent; choose one and document it. Update the job's doc comment and the README.
2. **Stripe env leak in admin suites.** Neutralise Stripe (`configureStripe(app) { _ in nil }` or equivalent) in the shared test-database setup that admin suites use, so no admin suite reads the developer's `STRIPE_*` variables. Tests that need payments on opt in explicitly. Verify by running the gate once with placeholder `STRIPE_SECRET_KEY` and `STRIPE_PUBLISHABLE_KEY` exported.
3. **Stream wording.** README's tiers section and the PR body: a writer is refused because no page signs them a token; a writer replaying an admin's signed URL is admitted until it expires (ADR 0071 decision 6, owner-approved).
4. **Nits.**
   - Change "retried five times" to "tried up to five times (four retries)" in `README.md` and `SyncMembershipTierJob.swift`.
   - Add a route-level test for the half-synced tier (product id set, no price id): the badge shows, and a save enqueues one job.
   - The `destroy` test asserts that the refusal is an alert flash, not a notice.
