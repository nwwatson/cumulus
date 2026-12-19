# Issue #459: Port: public memberships — pricing page, Stripe Checkout, success page and the billing portal

Planned 2026-12-18 against cumulus `1accdf24` (origin/master) and prose-swift
`ede057a` (origin/master, worktree `../prose-swift-459`, branch
`issue-459-memberships`), with Prose read at
`/Users/nwwatson/Projects/full-stack-vapor/prose-rails` (`c176ff7`, a
checkout of the public `nwwatson/prose`). Swift paths are relative to the
prose-swift worktree unless they start with `docs/` or `Sources/`. I ran no
build, no test and no probe; every claim below about Swift code is from
reading it. Nothing here was tried against Stripe.

## Where the work happens

- All code lands in **prose-swift**, in the worktree
  `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-459`. Do not read,
  edit or build in the main prose-swift checkout or in the shared cumulus
  checkout (`/Users/nwwatson/Projects/full-stack-vapor/cumulus`).
- The **cumulus** side is a docs-only ledger PR from the worktree
  `/Users/nwwatson/Projects/full-stack-vapor/cumulus/.claude/worktrees/m5-flaky-tests-e10a08`
  (branch `issue-459-memberships`): this plan and the M5 checklist tick. Its
  body says `Closes #459`.
- prose-swift's `Package.swift:8` resolves cumulus at `../cumulus`, which is
  the shared checkout. A build reads it and writes nothing there. Do not
  change `Package.swift`. This port needs `FormOutcome.redirect(toExternal:)`
  (cumulus #482); if the build says `FormOutcome` has no such member, the
  shared checkout is behind: stop and tell the coordinator, who moves it.
- To read framework code, use the cumulus worktree above.

## Understanding

The reader's half of paid memberships: a pricing page, a POST that opens
Stripe's hosted Checkout, a static thank-you page and a GET that opens
Stripe's billing portal. Everything it stands on is already merged:

- `StripeClient.createCheckoutSession` and `createPortalSession`
  (`app/services/Stripe/StripeClient.swift:162`, `:181`), `StripeSession`
  with `url: URL`, `StripeError`, `req.stripe`, `app.stripe.isConfigured`
  and the test stub (`Tests/AppTests/Support/StubClient.swift`). #457, ADR 0083.
- `MembershipTier` (with `ordered`, `formattedPrice`, `intervalLabel`) and a
  `Membership` model with its indexes and `Membership.current`
  (`app/models/Membership.swift`), already in `app.cumulus.models`. #458.
- `FormOutcome.redirect(toExternal:)`
  (`Sources/CumulusCore/FormOutcome.swift:151`). #482, ADR 0077.
- `Viewer.isPaidMember`, read by `Post.isViewable(by:)`, always `false`
  today (`app/filters/ResumeIdentity.swift:38`). #453.

So this issue adds no model, no job, no index and no framework code.

### What Prose does (read, with line numbers)

`app/controllers/memberships_controller.rb`:

- `:2` every action runs `require_payments_configured`, which redirects to
  `root_path` with no alert when either key is blank
  (`concerns/payment_gating.rb:14-18`,
  `site_setting/payment_configuration.rb:14-16`).
- `:4-6` `index`: `MembershipTier.active.ordered`.
- `:8-27` `checkout`: `MembershipTier.active.find(params[:tier_id])` first
  (404 for an unknown, inactive or missing id, for every reader), then a
  reader who is not a confirmed subscriber is redirected to
  `memberships_path` with `flash.memberships.sign_in_required`, "Please sign
  in to subscribe to a membership." (`config/locales/en.yml:1019`). Then the
  session is created with `price_id`, `customer_email`, `customer_id`,
  `success_url: success_memberships_url(session_id: "{CHECKOUT_SESSION_ID}")`
  and `cancel_url: memberships_url`, and the answer is
  `redirect_to session.url, allow_other_host: true`.
- `:29-31` `success`: renders; reads nothing.
- `:33-49` `portal`: `current_subscriber&.stripe_customer_id`; blank
  redirects to `memberships_path` with `flash.memberships.no_subscription`,
  "No active subscription found." (`en.yml:1020`); otherwise a portal
  session with `return_url: memberships_url` and the same off-site redirect.

`app/services/payment_service/stripe.rb:12-23`: `mode: "subscription"`, one
line item `{ price:, quantity: 1 }`, `customer` when present, else
`customer_email`.

`app/models/subscriber/billable.rb`: `paid_member?` is "has a membership in
`Membership.current`" (`:8-14`; `current` is `active` or `trialing`, so a
complimentary membership counts); `stripe_customer_id` is the newest
membership with a customer id, of any status (`:20-22`).

`app/views/memberships/index.html.erb`: the three button states (`:20-26`),
the grid classes that depend on the tier count (`:9`), the description shown
only when present (`:17-19`). `success.html.erb`: a tick, "Welcome aboard!",
one paragraph and a "Continue reading" link home. Strings are in
`en.yml:157-167`.

`app/views/posts/_paywall.html.erb:12-14`: a paid-only post's paywall links
to `memberships_path` ("See membership options", `en.yml:143`) when payments
are configured. `app/models/post/accessible.rb:12`: a paid-only post is
readable when `subscriber.paid_member?`.

`config/routes.rb:59-65`: `GET /memberships`, `POST /memberships/checkout`,
`GET /memberships/success`, `GET /memberships/portal`.

`test/controllers/memberships_controller_test.rb` has five tests: index
renders, index redirects when unconfigured, checkout without a subscriber
redirects to `/memberships`, success renders, portal without a customer
redirects to `/memberships`. None reaches Stripe.

### Findings that differ from the issue text

1. **The alert text.** The issue's sample says "Please sign in to
   subscribe."; Prose's string is "Please sign in to subscribe to a
   membership." The port uses Prose's.
2. **The form field.** ADR 0077's sample names the hidden field `tierID`;
   Prose's parameter is `tier_id`. The port sends `tier_id` and maps it with
   `CodingKeys`, as `Subscriber.Signup` does for `source_post_id`. The ADR's
   sample is illustration, not a decision.
3. **`MembershipTier.active` does not exist** in prose-swift. The issue's
   sample calls it. Step 2 adds it.
4. **`{CHECKOUT_SESSION_ID}` and "not percent-encoded".** On the wire the
   value is form-encoded like every other value: `StripeForm.escape` writes
   `%7BCHECKOUT_SESSION_ID%7D`, and `StripeClientTests.checkoutWithoutCustomer`
   already pins those bytes. That is correct: Stripe form-decodes the body
   and then sees the literal braces (the stripe gem's `CGI.escape` sends the
   same bytes for Prose). What must not happen is encoding the braces
   *before* the form encoder runs, which would send `%257B…` and Stripe would
   substitute nothing. `RoutePath.query(_:)` would do exactly that
   (`Sources/CumulusCore/Routing/RoutePath.swift:26`, `encodeSegment`), and
   so would building the URL through `URL`/`URLComponents`. I read the
   criterion as: the `success_url` Stripe decodes holds the literal
   placeholder. **No fix to `StripeForm` is needed.** The controller appends
   the query as a string literal (step 5), and a test decodes the stubbed
   request's body and compares the value (Test Strategy).
5. **Two `TODO`s on master name this issue but its criteria do not list
   them:** `Viewer.isPaidMember` is hard-coded `false` "until memberships
   are ported (TODO(M5), #459)" (`ResumeIdentity.swift:12`,
   `Viewer.swift:16`), and the paywall's upgrade link "arrives with
   memberships, cumulus #459" (`app/views/components/paywall.html:12`). See
   OD1; this plan builds both.
6. **`redirect(toExternal:)` does less than the criterion asks, by design.**
   It allows `http`, throws `OffSiteRedirectRefused` (which carries the URL
   in a public field) and logs only the Turbo warning. The "https only, else
   502 and a log line" rule is app code (below). Uncaught, the refusal would
   be logged by Vapor with `String(reflecting:)`, URL included, so the app
   must never let it escape.

### Decisions this plan makes

**Who may start what, for whom.** The only request input either action reads
is `tier_id`. The Stripe `customer`, the `customer_email` and the portal's
customer all come from `Current.subscriber`, which
`ResumeSubscriberSession` loads from the signed `subscriber_id` cookie and
only for a confirmed, still-subscribed subscriber. No action takes a
customer id, an email, a price id or a return URL from the request. The
success and cancel URLs are built from `app.cumulus.baseURL` (ADR 0050),
never from the `Host` header.

**The redirect rule (checkout and portal).** One private helper in the
controller turns a `StripeSession` into the destination: the URL passes only
if its scheme, lower-cased, is `https` and its host is non-empty. Anything
else logs one `error` line that names the action and does **not** contain
the URL (a Checkout or portal URL is a bearer link), then
`throw Abort(.badGateway)`. Checkout then returns
`FormOutcome.redirect(toExternal:)` inside a `do`/`catch` that maps
`OffSiteRedirectRefused` to the same 502 (it cannot fire after the check;
the catch exists so the URL can never reach the log). The portal is a GET,
so it returns Vapor's `req.redirect(to: url.absoluteString)`, a 303
(ADR 0077 decision 7), after the same helper. No host allow-list: ADR 0077
decision 1 rejected it.

**A Stripe failure is a 502.** A thrown `StripeError` is caught in the
action, logged once at `error` level as its `description` (status, `type`,
`code`; never the message, the body or the key, ADR 0083 decision 5) and
answered with `throw Abort(.badGateway)` carrying no custom reason. The
reason matters: an `Abort`'s reason is put in Vapor's JSON error body in
every environment, so passing the description would show Stripe's `type` and
`code` to any client that asks for JSON. See OD2 for the page.

**No `Idempotency-Key` on checkout or portal** (#549 left this to #459):

- A key guards an automatic retry after a lost answer. Nothing retries
  these calls: they run in a request, and a failure is a 502 the reader
  sees. The next click is a new attempt the reader chose.
- An unused Checkout Session costs nothing. It takes no money until the
  reader pays on Stripe's page, and it expires by itself. A portal session
  changes nothing by existing.
- A key that is stable across clicks would do harm. Stripe replays the
  saved answer for at least 24 hours (docs/plans/issue-549.md, rules 1-3).
  The reader would be sent again to a session they already completed or
  that expired (subscribe, cancel in the portal, subscribe again the same
  day), and a saved `500` would lock that reader out of that tier for a day.
- A per-click random key protects nothing, because nothing resends it.

So `createCheckoutSession` and `createPortalSession` keep passing
`scope: nil`, and ADR 0083's amended sentence "The session calls still send
none" stays true. A double click makes two sessions; one is used and the
other expires.

**Unsynced tier.** A tier with no `stripePriceID` answers 404 at checkout,
with the unknown and inactive cases and before the subscriber check (the
issue's stated divergence; Prose sends `price: nil` and answers 500).

## Milestone

M5, track D (wave 4, "money"). The Prose need is the reader's path to a
paid membership: `MembershipsController` and its two views, which track D's
exit line ("a test-mode Stripe checkout grants a membership that unlocks a
paid post") runs through. #460 (the webhook) creates the membership this
page sells.

## ADR Coverage

**No new app-developer-facing API in cumulus.** Everything is prose-swift
app code on accepted records:

- **ADR 0077** (accepted, built by #482): `FormOutcome.redirect(toExternal:)`,
  `data-turbo="false"` on the form and the portal link, the hidden form
  token, plain Vapor for the GET, and "the manual check is recorded in
  #459's PR". The plan follows each decision.
- **ADR 0083** (accepted): Stripe is app code; `try req.stripe`; a thrown
  `StripeError` is caught; tests go through `stubStripe`. Its idempotency
  amendment of 2026-12-18 is unchanged by this plan.
- **ADR 0050**: `app.cumulus.baseURL` is the origin of the three URLs.
- **ADR 0032 / 0028**: the form token check on the POST; the hidden field.
- **ADR 0010**: `Resources` takes `/memberships` from the controller's name.
- **Owner decision 5 (2026-12-15)**: the keys are `STRIPE_SECRET_KEY` and
  `STRIPE_PUBLISHABLE_KEY`; already built as `StripeSettings.isConfigured`.

No ADR is amended and no ADR number is taken. (The next free number is
0092 on every ref I could list on 2026-12-18; this plan does not need it.)

**No framework gap found.** Checked against the cumulus worktree:
`Resource("memberships/checkout", create:)` splits its name on `/` and gives
a token-checked POST (`Routing/Resource.swift:57`); a `Get` action may
return `Response`; the form token check wraps the filters
(`Routing/Cumulus+Routes.swift:90-91`), so an unconfigured POST without a
token is a 422 and with one is the gate's redirect, as in Rails;
`Abort(.badGateway)` reaches `ErrorPagesMiddleware`, which serves
`public/502.html` or its built-in page. If the implementer finds a gap,
the rule in prose-swift's `CLAUDE.md` applies: stop and file it in cumulus.

## Owner Decisions

Each has a recommendation, and the plan is written for the recommended
answer. **Owner approved the plan 2026-12-18 with all three recommendations
(OD1 yes, OD2 add `public/502.html`, OD3 keep Prose's text). Built on
prose-swift `be08665` (master after #546), not `ede057a`.**

- **OD1. Wire `Viewer.isPaidMember` and the paywall's upgrade link here?**
  Both are `TODO`s on master that name #459 (finding 5), and both are Prose
  behaviour (`post/accessible.rb:12`, `posts/_paywall.html.erb:12-14`), but
  neither is in the issue's criteria.
  **Recommended: yes, both.** Without the first, a membership unlocks
  nothing and track D's exit line cannot pass even after #460. Without the
  second, no page links to `/memberships`. The pricing page needs the
  paid-member answer anyway. Cost: one indexed query per public HTML request
  made by a signed-in subscriber, two template props, and edits to nine test
  call sites. If declined: drop steps 4 and 7 and their tests, and
  `MembershipsController.index` asks `isPaidMember(on:)` itself.
- **OD2. The page a reader sees when Stripe fails.** Prose answers 500 with
  its `public/500.html`. The port answers 502 (the criterion fixes that for
  a bad URL, and a Stripe failure is the same kind of fault). prose-swift
  has no `public/502.html`, so the framework's built-in page would show a
  bare "502 Bad Gateway".
  **Recommended: add `public/502.html`**, a copy of `public/500.html` with
  the title and message changed to say the payment provider could not be
  reached, nothing was charged, and to try again. One static file. The
  alternative is the bare built-in page (no new file).
- **OD3. The success page's wording.** Prose says "Your membership is now
  active. You have full access to all content." The membership is created
  by the webhook (#460), which may arrive seconds later, and does not exist
  at all until #460 merges.
  **Recommended: keep Prose's text** (the issue says the page is static and
  checks nothing) and record the gap in the README. The alternative is
  softer copy, which is a divergence the owner would have to word.

## Files to Touch

### prose-swift (`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-459`)

New:

- `app/controllers/MembershipsController.swift` — `index`, `checkout`,
  `success`, `portal`, the `CheckoutForm` decodable, the private
  https-destination helper and the private Stripe-failure mapper. The type
  name gives `/memberships` (ADR 0010); do not rename it.
- `app/filters/RequirePaymentsConfigured.swift` — a `BeforeFilter` that
  throws `Abort.redirect(to: Routes.root.path())` with no flash unless
  `req.application.stripe.isConfigured`. Rails `require_payments_configured`.
- `app/config/memberships_routes.swift` — the four route values in an
  `extension Routes`, as the other per-resource route files do.
- `app/models/Subscriber+Billable.swift` — `isPaidMember(on:)` and
  `stripeCustomerID(on:)`. Rails `Subscriber::Billable`.
- `app/views/memberships/index.html` — the pricing page.
- `app/views/memberships/success.html` — the thank-you page.
- `public/502.html` — OD2.
- `Tests/AppTests/MembershipsTests.swift` — the request suite.
- `Tests/AppTests/SubscriberBillableTests.swift` — the two model methods.
- `Tests/AppTests/Support/MembershipsTestDatabase.swift` — the suite's
  database helper (subscribers who can sign in, tiers, memberships, an
  outbox).

Changed:

- `app/config/routes.swift` — **shared conflict spot.** One block of six
  lines in `body`, inside the existing `Group(before: StartFormToken())`:
  a `Group(before: RequirePaymentsConfigured())` holding the four routes.
  Nothing else in the file changes.
- `app/models/MembershipTier.swift` — add `static var active` (finding 3).
- `app/filters/ResumeIdentity.swift` — set `isPaidMember` from
  `Subscriber.isPaidMember(on:)`; fix the doc comment (OD1).
- `app/models/Viewer.swift` — doc comments only: remove the `TODO`, and
  say the pricing page reads it too.
- `app/views/components/paywall.html` — a `paymentsConfigured: Bool` prop
  and the upgrade link in place of the HTML comment (OD1).
- `app/views/posts/show.html` — a `paymentsConfigured: Bool` prop, passed
  to `<Paywall>` (OD1). It is a prop, not `Current.paymentsConfigured`:
  that local is set only by the admin's `LoadAdminLayout`, and reading an
  unset `RequestLocal` traps the process.
- `app/controllers/PostsController.swift` — pass
  `paymentsConfigured: request.application.stripe.isConfigured` to
  `PostsShow` (`:123`).
- `app/models/Subscriber.swift`, `app/models/Membership.swift` — doc
  comments only: the "lands with cumulus#459 to #461" sentences name what
  is now here.
- `app/services/Stripe/StripeClient.swift` — doc comment only: the
  "Idempotency" section's sentence "they have no caller yet and no retry
  wraps them" becomes the reason above (a caller exists; no retry; a stable
  key would replay a used session).
- `Tests/AppTests/PostsViewTests.swift` — the seven `Paywall(` and one
  `PostsShow(` call sites gain the prop; the paywall test gains the
  configured case.
- `Tests/AppTests/PostVisibilityTests.swift` — new cases for a paid member
  (OD1). Existing cases are unchanged: test apps boot with payments off, so
  "paid-only has no upgrade link" still holds.
- `README.md` — **shared conflict spot.** A "Memberships" section after
  "Membership tiers" (about line 735), and one sentence at line 95
  ("nobody yet: memberships are M5").

Not touched, on purpose: `app/config/configure.swift` (no new model or
job), `SeedsTests`' seeded lines and `bin/demo-m1`'s `EXPECTED` (no new
collection), the admin sidebar and its pins, `Page.reservedSlugs`,
`StubClient.swift`, `StripeForm`, `.env.example`, `compose.yaml`,
`Package.swift`.

### cumulus (`.claude/worktrees/m5-flaky-tests-e10a08`, docs only)

- `docs/plans/issue-459.md` — this plan.
- `docs/issues/m5/README.md` — tick the `#459` box (line 520) and append
  the prose-swift PR in the form its neighbours use
  (`— nwwatson/prose-swift#<n>`).

## Order of Operations

1. **Baseline.** In the prose-swift worktree confirm `git status` is clean
   on `issue-459-memberships`, then `git fetch` and
   `git merge --ff-only origin/master` if master moved. Start a Mongo
   container of your own (Test Strategy) and run
   `swift test --filter "Stripe"` and `swift test --filter PostVisibilityTests`
   to see them pass before any edit. A compile error about
   `redirect(toExternal:)` at any later step means the shared cumulus
   checkout is behind: stop.

2. **Model pieces** (`MembershipTier.swift`, `Subscriber+Billable.swift`).
   - `MembershipTier.active`: `MembershipTier.where(\.active == true)`.
     Rails `scope :active`. The pricing page composes it with the order:
     active tiers sorted by `position`, `priceCents`, then `id`, as
     `ordered` sorts.
   - `Subscriber.isPaidMember(on db:) async throws -> Bool`:
     `Membership.current.where(\.subscriberID == id).exists(on: db)`.
   - `Subscriber.stripeCustomerID(on db:) async throws -> String?`: the
     newest membership of this subscriber, of any status, whose
     `stripeCustomerID` is not `nil`: sorted by `createdAt` descending,
     then `id` descending so two made in the same millisecond have a stable
     answer. A blank stored id counts as none.
   - Do not add `activeMembership`, `isFreeMember`, a delete cascade, or
     anything that writes a membership: they belong to #460 and #461.
   - `///` on each with the Rails line it ports.
   - Verify: `swift build`, then step 8's `SubscriberBillableTests`.

3. **The gate** (`RequirePaymentsConfigured.swift`). Model it on
   `app/filters/RequireAIConfigured.swift`, without the flash: Prose passes
   `alert: nil`.

4. **Paid members read paid posts** (OD1; `ResumeIdentity.swift`,
   `Viewer.swift`). When `Current.subscriber.value` is set, ask
   `isPaidMember(on: req.db)`; otherwise `false` with no query. Keep the
   assignment to `Current.viewer` before the early return (the comment
   there says why). `Viewer.anonymous` is unchanged.

5. **Routes and controller.**
   - `memberships_routes.swift`:
     `memberships = Resources(index: MembershipsController.index)`,
     `membershipsCheckout = Resource("memberships/checkout", create: MembershipsController.checkout)`,
     `membershipsSuccess = Get("memberships/success", MembershipsController.success)`,
     `membershipsPortal = Get("memberships/portal", MembershipsController.portal)`.
     Each `///` names its Rails route (`routes.rb:59-65`).
   - `routes.swift`: the group described under Files to Touch. It sits
     inside `StartFormToken` so the pricing page's form has a token, and
     inside the outer public group so `Current.subscriber` and
     `Current.viewer` are set.
   - `index`: the active tiers in order; the reader's state is one of
     three, decided once for the page: paid member
     (`Current.viewer.value.isPaidMember`), confirmed subscriber
     (`Current.subscriber.value != nil`), or anyone else (signed-out
     readers, and staff with no subscriber cookie).
   - `checkout`, in this order:
     1. `req.form(CheckoutForm.self)`; `tier_id` is an optional string. A
        missing, blank or non-hex id is a 404, like an unknown one (Rails
        `find`), not the 400 a failed `ObjectID` decode would give.
     2. The active tier with that id, with a non-blank `stripePriceID`;
        else `Abort(.notFound)`.
     3. `Current.subscriber.value` must be set; else
        `.redirect(to: Routes.memberships.path(), alert: "Please sign in to subscribe to a membership.")`.
     4. `customer = subscriber.stripeCustomerID(on:)`. The URLs:
        `baseURL.absolute(Routes.membershipsSuccess.path()) + "?session_id={CHECKOUT_SESSION_ID}"`
        and `baseURL.absolute(Routes.memberships.path())`, with
        `baseURL = req.application.cumulus.baseURL`. Do not use
        `RoutePath.query`, `URL` or `URLComponents` for the first
        (finding 4); say so in a comment.
     5. `try req.stripe.createCheckoutSession(price:customer:customerEmail:successURL:cancelURL:)`,
        with `customerEmail: subscriber.email`. The client already sends
        `customer` or else `customer_email`.
     6. The destination helper, then `.redirect(toExternal:)` in its
        `do`/`catch`.
     A paid member is not stopped from a second checkout (Prose does not;
     the issue says ported as is).
   - `success`: renders the page. It does not read the query.
   - `portal`: no subscriber or no customer id redirects to
     `/memberships` with `req.flash.alert = "No active subscription found."`
     (`throw Abort.redirect(to:)` after setting the flash, as
     `RequireIdentity` does); otherwise `createPortalSession(customer:returnURL:)`
     with the absolute `/memberships`, the destination helper, and
     `req.redirect(to: url.absoluteString)`.
   - Both Stripe calls go through one `do`/`catch` shape that maps
     `StripeError` to the logged 502. Log texts are fixed strings plus the
     error's `description`, for example
     `Stripe checkout session failed: Stripe answered 402 (type: card_error, code: card_declined)`
     and `Stripe returned a checkout URL that is not https; not redirecting`.
     Never interpolate the session, its URL, the subscriber's email or the
     customer id.
   - The controller's `///` names the Rails analogue, the three decisions
     above (who/for whom, the redirect rule, no idempotency key) and the
     unsynced-tier divergence.
   - Verify: `swift build`; `swift run App routes` lists the four routes
     with `RequirePaymentsConfigured`, and the POST without
     `formToken: .skip`.

6. **Views.**
   - `memberships/index.html`, in `Layouts.Public(title: "Membership")`:
     the heading "Membership", the subtitle "Support <site name> with a paid
     membership.", and the grid whose classes follow the tier count as
     Prose's `:9` does (compute the class string in Swift, not in the
     template). Per tier a `.pricing-card` with the name, `formattedPrice`,
     `intervalLabel`, the description only when not blank, and one of:
     - paid member:
       `<a href={ Routes.membershipsPortal.path() } class="pricing-card__cta" data-turbo="false">Manage subscription</a>`;
     - confirmed subscriber:
       `<form id={ "checkout_" + tier.id.hexString } method="post" action={ Routes.membershipsCheckout.path() } data-turbo="false">`
       with `{ context.csrfTokenField }`,
       `<input type="hidden" name="tier_id" value={ tier.id.hexString }>` and
       `<button type="submit" class="pricing-card__cta">Subscribe</button>`;
     - anyone else:
       `<a href={ Routes.root.path() } class="pricing-card__cta">Sign in to subscribe</a>`.
     The form's `id` lets a test read it with `RenderedForm`. With no
     active tier the page is the heading and an empty grid, as in Prose.
   - `memberships/success.html`, in `Layouts.Public(title: "Welcome aboard!")`:
     Prose's markup and strings (`success.html.erb`), the link going to
     `Routes.root.path()`. No dynamic value on the page.
   - Tier names and descriptions are admin-entered and go through the
     template's default escaping; do not mark them safe.
   - `_pricing-card.css` already exists and is imported; no CSS change.
     The utility classes on these pages are picked up by the image build's
     Tailwind run (there is no local Tailwind v4).

7. **Paywall link** (OD1; `paywall.html`, `posts/show.html`,
   `PostsController.swift`). In the paid branch:
   `@if paymentsConfigured { <a href={ Routes.memberships.path() } class="paywall__cta">See membership options</a> }`.
   Remove the HTML comment.

8. **Tests** (Test Strategy). Then update the nine existing call sites.

9. **`public/502.html`** (OD2), and the README:
   - the "Memberships" section: the four URLs; that all four redirect home
     unless both keys are set; the three button states; that the customer
     and email always come from the signed-in subscriber; that Checkout and
     the portal are Stripe's hosted pages; that the success and return URLs
     use `APP_URL`; that a Stripe failure or a non-https URL is a 502; that
     no idempotency key is sent and why; that the membership is created by
     the webhook (cumulus#460), so until it lands a completed test checkout
     grants nothing; that Stripe's customer portal must be switched on in
     the Dashboard before the portal link works; the unsynced-tier 404.
   - line 95: a paid member is a subscriber with an `active` or `trialing`
     membership.

10. **Gate.** `swift format --in-place --recursive app Tests`, then
    `bin/check` with `CUMULUS_TEST_MONGO_URL` on your own container so the
    Mongo suites run. Do not set `STRIPE_TEST_SECRET_KEY`. Check the three
    mutants in Test Strategy by hand, then restore.

11. **The owner's manual check** (below). Its result goes in the
    prose-swift PR body. The PR is not ready for review without it.

12. **PRs.** prose-swift: imperative subject, body says M5 and
    cumulus#459, the `bin/check` result, that no test reaches Stripe, and
    the manual check's result. Then the cumulus ledger PR: tick `#459`,
    stage the two paths by name, run `bin/check` (docs-only fast path; say
    so), body with `Closes #459`. Merge prose-swift first.

### The owner's manual check (real Stripe, test mode)

Needs a Stripe test-mode account. Nothing here is automated, and the
implementer cannot do it without the owner's keys.

1. In `.env` set `STRIPE_SECRET_KEY=sk_test_…` and
   `STRIPE_PUBLISHABLE_KEY=pk_test_…`. Leave `APP_URL` unset (development
   uses `http://localhost:8080`, which Stripe's test mode accepts for
   return URLs). Run the app with `cumulus dev` (see prose-swift's
   `CLAUDE.md` for the command).
2. Sign in to `/admin`, create a tier at `/admin/membership_tiers`, and
   wait for its "Syncing…" badge to clear. Confirm the product and price
   exist in the Stripe Dashboard (test mode).
3. In a private window, subscribe on the home page with a test address and
   open the mailed link from `tmp/mail/` to sign in.
4. Open `/memberships`. Expect the tier's card with a "Subscribe" button.
   Press it. **Expect to land on `checkout.stripe.com`** showing the tier's
   name and price, with the email filled in.
5. Press the back arrow on Stripe's page. Expect `/memberships`.
6. Subscribe again and pay with card `4242 4242 4242 4242`, any future
   date, any CVC. **Expect `/memberships/success?session_id=cs_test_…`**
   with a real id in place of the placeholder, and the thank-you page.
   (No membership is created yet: that is #460.)
7. **The Turbo half of ADR 0077.** In the browser's inspector remove
   `data-turbo="false"` from the Subscribe form and press the button.
   Expect nothing to happen, `TypeError: Failed to fetch` in the console,
   and the server log line
   `off-site redirect answered a Turbo form submission (POST /memberships/checkout) …`.
8. **The portal.** Switch on the customer portal in the Dashboard (test
   mode: Settings, Billing, Customer portal, save). Copy the `cus_…` id
   Stripe made in step 6. Until #460 exists, store a membership by hand in
   `mongosh` on `prose_swift_development`:
   `db.memberships.insertOne({ subscriberID: <the subscriber's _id>, membershipTierID: <the tier's _id>, stripeCustomerID: "cus_…", status: "active", createdAt: new Date(), updatedAt: new Date() })`.
   (Written from reading the model, not run.) Reload `/memberships`: expect
   "Manage subscription". Follow it: **expect `billing.stripe.com`** with
   that customer's subscription, and its return link to come back to
   `/memberships`. Also open a paid-only post: expect its body.
9. Delete that membership document. Reload a paid-only post: expect the
   paywall with "See membership options" linking to `/memberships`.
10. Unset one key and restart. Expect `/memberships` to redirect to `/`.
11. Cancel the test subscription in the Dashboard.

Record in the PR body: the browser used, and pass or fail for steps 4, 6,
7 and 8.

## Test Strategy

Swift Testing only. Every Stripe request goes to `StubClient` through
`stubStripe(_:answers:)`; with its queue empty the stub fails the request,
so nothing can reach Stripe, and "makes no Stripe call" is
`stub.requests.isEmpty`. The opt-in live test
(`StripeLiveTests.missingSubscription`) is not touched and stays disabled.
No golden files, no generators, no framework tests.

**Mongo.** Run against a container you start and remove, never a shared
`mongod`, for example
`docker run -d --rm --name prose-459-mongo -p 127.0.0.1:27459:27017 mongo:8`
with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27459/prose_swift_test`.
Stop only that container. Both new suites carry
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }`
and `.testDatabases` (`TestDatabasesTests.everyMongoSuiteIsScoped` pins
that), and skip cleanly without Mongo.

**`MembershipsTestDatabase`** follows `CommentsTestDatabase.withApp`: the
content models plus `User`, `Session`, `Subscriber`, `MailingList`,
`MembershipTier` and `Membership` emptied, `configureTestServices` (payments
**off**, whatever `.env` holds), the in-process `db prepare`, the fixture
site, an empty queue and a recording outbox. Databases:
`prose_swift_memberships_test` and `prose_swift_subscriber_billable_test`.
A test that wants payments on calls `stubStripe(app, answers:)` first.
Reuse `SubscriberBrowser.signIn`, `AdminBrowser.get/post`,
`MembershipTiersTestDatabase.tier(...)` and `RecordingLog`. Add one helper
that stores a membership for a given subscriber, status, customer id and
`createdAt` (the existing `membership(_:of:)` invents the subscriber id).

**What the stub proves.** The request the port sends and what the port does
with Stripe's answer. It cannot prove Stripe accepts the request or fills
the placeholder; the manual check does.

### `SubscriberBillableTests` ("Subscriber billing", Mongo-gated)

- `isPaidMember` is true with an `active` membership and with a `trialing`
  one, including one with no Stripe ids (a comp); false with none, with
  only `past_due`, `canceled` or `incomplete`, and for another subscriber's
  membership. Parameterised over `Membership.Status.allCases`.
- `stripeCustomerID` is `nil` with no membership and with only memberships
  that have no customer id; it is the newest one's id when several have
  one, whatever their status (a `canceled` newest wins over an `active`
  older); another subscriber's is never returned.
- `MembershipTier.active` leaves out an inactive tier.

### `MembershipsTests` ("Memberships", `.serialized`, Mongo-gated)

Gate:
- With payments off, `GET /memberships`, `GET /memberships/success`,
  `GET /memberships/portal` and a token-carrying `POST /memberships/checkout`
  each answer 303 with `Location: /`, and the home page then shows no
  alert. Repeated with only the secret key set and with only the
  publishable key set (`app.stripe = StripeSettings(…)`). Parameterised.

Pricing page (payments on; no Stripe call in any of these):
- Signed out: active tiers only, in `position`, then price order (three
  tiers inserted out of order, one inactive); each card has the name,
  `$10.00`, `/mo` or `/yr`; a blank description prints no description
  element; every card's CTA is `<a href="/" …>Sign in to subscribe</a>`;
  the page has no `<form` posting to checkout and no portal link.
- Confirmed subscriber: each card has a form whose `action` is
  `/memberships/checkout`, `method` post, `data-turbo="false"`, a hidden
  `authenticity_token` (read through `RenderedForm(page.body, id:)`) and
  `tier_id` equal to that tier's id; no portal link.
- Paid member (an `active` membership, and again a comp with no customer
  id): each card has
  `<a href="/memberships/portal" class="pricing-card__cta" data-turbo="false">Manage subscription</a>`
  and no checkout form.
- A signed-in admin with no subscriber cookie gets the signed-out state.
- A tier name containing `<b>&` is escaped.
- One tier: the grid has `max-w-md mx-auto`; two: `sm:grid-cols-2`; three:
  also `lg:grid-cols-3`.

Checkout:
- Signed out, with a valid token and a synced tier: 303 to `/memberships`,
  the next page shows "Please sign in to subscribe to a membership.", no
  Stripe call. The same for a subscriber whose cookie names an unconfirmed
  or unsubscribed subscriber (the session filter drops them).
- 404 and no Stripe call, for a confirmed subscriber, parameterised:
  unknown id, inactive tier, active tier with no price id, missing
  `tier_id`, blank, `not-an-id`. And one case signed out with an unknown
  id: 404, not the redirect (Prose's order).
- No form token: 422, no Stripe call. A wrong token: the same.
- The request, first-time buyer: exactly one request,
  `POST https://api.stripe.com/v1/checkout/sessions`; its form decoded
  (split on `&` and `=`, percent-decoded) is, in order, `mode=subscription`,
  `line_items[0][price]=<the tier's price id>`,
  `line_items[0][quantity]=1`,
  `success_url=https://prose.test/memberships/success?session_id={CHECKOUT_SESSION_ID}`,
  `cancel_url=https://prose.test/memberships`,
  `customer_email=<the subscriber's email>`; no `customer`. The raw body
  contains `%7BCHECKOUT_SESSION_ID%7D` and does not contain `%257B`. No
  `Idempotency-Key` header. The test sets
  `app.cumulus.baseURL = try BaseURL("https://prose.test")` and sends
  `Host: evil.test`, so the origin is proved to be the configured one.
- The request, returning customer (a `canceled` membership with
  `cus_Old`, and an older one with `cus_Older`): `customer=cus_Old`, no
  `customer_email`.
- Another subscriber's membership with a customer id does not change the
  first subscriber's request.
- Success: 303 with `Location` exactly
  `https://checkout.stripe.com/c/pay/cs_test_a1#fid1` (the fixture's URL,
  fragment kept), and no `Set-Cookie` writing a flash.
- A paid member's checkout still goes through (one Stripe call, 303).

Portal:
- Signed out; a subscriber with no membership; a subscriber whose only
  membership is a comp: each 303 to `/memberships`, the next page shows
  "No active subscription found.", no Stripe call.
- With a customer id: one request,
  `POST https://api.stripe.com/v1/billing_portal/sessions`, body exactly
  `customer=cus_TestReader&return_url=https%3A%2F%2Fprose.test%2Fmemberships`,
  no `Idempotency-Key`; 303 with `Location`
  `https://billing.stripe.com/p/session/test_1`.
- With two subscribers each holding a customer id, each one's portal
  request names only their own.

The redirect rule (checkout and portal, parameterised over both actions
and over the URLs `http://checkout.stripe.com/x`, `javascript:alert(1)`,
`/relative`, `//evil.test/x`, `https:///nohost`, `ftp://h/x`, made by
replacing the fixture's `"url"`):
- the answer is 502 with no `Location` header;
- `RecordingLog` holds an `error` entry for it, and no entry's text
  contains the URL.
- `HTTPS://CHECKOUT.STRIPE.COM/x` (mixed case) redirects.

Stripe failures (checkout and portal, parameterised over
`.response(.paymentRequired, error_card_declined fixture)`,
`.response(.internalServerError, "<html>upstream sk_live_leak</html>")`,
`.failure(LostAnswer())` and a 200 whose `url` is `null`):
- 502, an HTML page, no `Location`;
- neither the page nor any log text contains `StubClient.secretKey`,
  `StubClient.publishableKey`, the fixture's message
  ("Your card was declined, reader@example.com."), `sk_live_leak`, or the
  subscriber's email;
- the log has one `error` entry with the `StripeError` description (for
  the 402: `type: card_error, code: card_declined`).
- The same 402 asked for with `Accept: application/json`: the JSON body
  does not contain `card_declined` (pins the plain `Abort`).

Success page:
- `GET /memberships/success` with no query, and with
  `?session_id=cs_test_<script>x`: both 200 with "Welcome aboard!" and a
  link to `/`; the body does not contain `cs_test_` or `session_id`; no
  Stripe call.

Route table:
- the four rows exist with `RequirePaymentsConfigured` among their filters,
  and the POST checks the form token.

### `PostVisibilityTests` (existing suite, new cases; OD1)

- A confirmed subscriber with an `active` membership reads a paid-only
  post's body; with a `trialing` one too; with only a `canceled` or
  `past_due` one gets the paywall; with none gets the paywall (existing).
- With payments on (`stubStripe`), the paid-only paywall holds
  `<a href="/memberships" class="paywall__cta">See membership options</a>`;
  the members-only paywall is unchanged.

### `PostsViewTests` (existing; OD1)

- **Changed, not a regression:** the seven `Paywall(` and one `PostsShow(`
  call sites pass `paymentsConfigured: false`; the component gained a
  required prop. Their assertions do not change.
- **New case in the paywall test:** `paymentsConfigured: true` renders the
  link for `.paidOnly` and no such link for `.membersOnly`.

### Mutants the tests must kill (check by hand once, then restore)

| Mutant | Killed by |
| --- | --- |
| the https check accepts `http` | the redirect-rule cases |
| the customer id is read without the subscriber filter | "another subscriber's membership", the two-subscriber portal case |
| `success_url` built with `RoutePath.query` | the decoded-value and `%257B` assertions |
| `data-turbo="false"` dropped from the form or the link | the two pricing-page cases |
| the `Abort` carries the error's description | the JSON-accept case |
| the gate removed from one route | the gate cases and the route-table case |

## Non-Goals

- **Creating, updating or cancelling a membership**, the webhook route,
  `STRIPE_WEBHOOK_SECRET`, `StripeWebhookJob`, the daily sync: #460.
- **The memberships admin, complimentary memberships, revenue**, the
  sidebar's "Members" link, and deleting a subscriber's memberships with
  the subscriber (`has_many :memberships, dependent: :destroy`): #461.
- **`activeMembership`, `isFreeMember`** and any other `Billable` method
  with no caller here.
- **Verifying the Checkout Session on the success page**, or showing the
  tier there. Prose does neither.
- **Stripe Elements, Stripe.js, or any use of the publishable key in a
  page.** It only takes part in "configured".
- **An `Idempotency-Key`, a retry, or a rate limit** on checkout or
  portal. (Prose has none of the three.)
- **A host allow-list** for Stripe's URLs (ADR 0077 decision 1).
- **Relaxing https in development or tests.** The fixtures are https.
- **Stopping a paid member from buying a second tier**, or a fourth button
  state for an unsynced tier. Ported as Prose has them; the 404 is the only
  divergence.
- **Adding `memberships` to `Page.reservedSlugs`.** Prose's list does not
  have it and `AdminPagesTests` pins the list to Prose's. A page with that
  slug is shadowed by the route in both apps.
- **A link to `/memberships` in the navigation, footer or seeds.** Prose
  links to it only from the paywall. No tier is seeded.
- **Any change to `StripeClient`'s code, `StripeForm`, `StripeError`,
  `StubClient`, `configure.swift`, `Package.swift`, or any cumulus source
  or ADR.**
- **Changing `bin/demo-m1`.** The demo runs without Stripe keys.

## Risks

- **The build reads the shared cumulus checkout.** See "Where the work
  happens". If it lacks #482, nothing here compiles.
- **Until #460 merges, paying grants nothing**, and the success page says
  "Your membership is now active" (OD3). The portal and the paid-member
  states can be reached only with a hand-stored membership. The README says
  so. Do not ship keys to a real deployment between the two merges.
- **Stripe's behaviour is read, not tried**: that it form-decodes
  `%7B…%7D` into the placeholder, accepts `customer_email` with
  `mode=subscription`, and serves Checkout and the portal over https from
  hosts a browser can follow. The manual check is the proof and gates the
  PR.
- **The customer portal is off by default in a Stripe account.** Until the
  owner saves its settings in the Dashboard, the portal call answers 400
  and the reader gets the 502 page. Documented, not handled.
- **The portal is a GET with a side effect** (one Stripe session per
  request), as in Prose and as ADR 0077 decision 7 accepts. A cross-site
  link or a prefetch can make a signed-in member's browser create a portal
  session and land on their own portal. It exposes nothing to the other
  site. `data-turbo="false"` stops Turbo from running it twice.
- **A confirmed subscriber can create Checkout Sessions without limit**
  (each a Stripe API call with the site's key). Prose has no limit either;
  Stripe's own rate limit is the only one. A follow-up issue could put
  ADR 0070's `RateLimit` on the POST if the owner wants it.
- **A reader with a `past_due` or `canceled` membership** is not a paid
  member, so the page offers "Subscribe", not "Manage subscription", and a
  second subscription for the same Stripe customer is possible. Prose's
  behaviour, ported as is; worth an issue once #460 and #461 are in.
- **One more query on public pages** for a signed-in subscriber (OD1),
  indexed on `subscriberID`.
- **Bearer URLs.** Stripe's session URLs are never logged, never put in a
  flash, a page or a JSON body. `OffSiteRedirectRefused` holds the URL in a
  public field, so it must not escape the action. The framework's Turbo
  warning names only the method and path.
- **Secrets.** The secret key appears only in `StripeClient`'s
  `Authorization` header. No template receives `StripeSettings`. The log
  lines are fixed text plus `StripeError.description`.
- **CSRF.** The POST is token-checked by the route (ADR 0032); because the
  form opts out of Turbo, the hidden field is the only carrier, and a test
  pins it. The token check runs before the gate and the action.
- **Open redirect.** No redirect target comes from the request. The
  off-site targets come from Stripe's authenticated answer and must be
  https with a host; the on-site ones are route values.
- **Shared files.** `routes.swift` and `README.md` are edited by parallel
  ports (the worktrees `prose-swift-470`, `-477`, `-546` all change the
  README). Keep each edit to one block and expect a rebase. The cumulus
  ledger line is one line.
- **Tailwind.** The two pages' utility classes are compiled only in the
  image build. A class Prose uses that prose-swift's theme lacks (for
  example `text-charcoal`, `font-display`) would render unstyled; both
  already appear in `_pricing-card.css`, so the theme has them.

## Complexity Assessment

medium — one controller, one filter, two views, two small model methods and
a wide request suite, all on merged building blocks (#457, #458, #482) with
no framework, model or job work; it sits below the `complexity:high` label,
which predates those merges, and what keeps it from low is the
security-adjacent redirect and error handling and a manual check that needs
the owner's Stripe account.
