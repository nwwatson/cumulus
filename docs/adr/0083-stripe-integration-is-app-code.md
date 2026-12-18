# 0083 — Stripe is app code: raw HTTP through Vapor's Client, pinned to one API version, keys from the environment

**Status:** accepted · 2026-12-16

Issue #457 (draft 30). Verdict: **app code in prose-swift; Cumulus changes
nothing.** prose-swift talks to Stripe through Vapor's `Client` with no new
dependency, sends one pinned API version (`2026-11-18.endive`) on every
request, and reads its two keys from the environment at boot. The client,
its `Decodable` types, the boot settings and a stubbed `Client` test suite
land in prose-swift (`app/services/Stripe/`, `app/config/StripeSettings.swift`).
The doc comment on `StripeClient` carries this decision in short form. #458,
#459, #460 and #461 (drafts 31–34) build on it.

Cumulus's `Package.swift` is not touched, and no accepted ADR is edited:
ADR 0072's sample `configureWebhooks` and ADR 0077's sample
`req.stripe.createCheckoutSession(…)` both still compile against this design.

## What Prose actually does

`PaymentService::Stripe` (`app/services/payment_service/stripe.rb`), over the
stripe gem 19.6.2 (`Gemfile.lock:414`):

- `create_product` and `create_price` (`:40-53`), called by
  `SyncMembershipTierJob` (#458);
- `create_checkout_session` (`:12-23`) and `create_portal_session`
  (`:25-30`), called by `MembershipsController` (#459);
- `cancel_subscription` and `retrieve_subscription` (`:32-38`), called by the
  webhook job, the daily sync (#460) and `Membership#cancel!` (#461);
- `construct_webhook_event` (`:55-57`), #460, over ADR 0072's
  `WebhookSignature.stripe`;
- `create_customer` (`:8-10`) has no caller in `app/`. It is not ported.

The gem sends `Stripe-Version: 2026-08-26.dahlia` (its
`lib/stripe/api_version.rb` at v19.6.2); Prose sets no other. The keys are
stored encrypted in `site_settings`
(`app/models/site_setting/payment_configuration.rb:7-9`), and "configured"
means the secret and publishable keys are both present (`:14-16`).

Prose has two defects at that version (below, "The two Prose defects").

## What exists

- **stripe-kit** (`vapor-community/stripe-kit`), checked on 2026-12-16 with
  `gh repo view` and `gh api`:

  | Fact | Found |
  | --- | --- |
  | License, state | MIT, not archived, 150 stars |
  | Latest release | 26.2.0, 2026-11-06 (before it: 26.1.0 on 2026-03-10, 26.0.0 on 2024-10-20) |
  | Last commit on `main` | 7d3bbe5, 2026-11-06, a swift-crypto bump |
  | Dependencies | async-http-client, swift-nio, swift-crypto: all already in Vapor's graph |
  | Version header | `"Stripe-Version": "2022-11-15"`, hard-coded, `Sources/StripeKit/StripeRequest.swift:47` |
  | `Subscription` | still has `currentPeriodEnd` (`:20`) and `currentPeriodStart` (`:22`) in `Billing/Subscriptions/Subscription.swift` |
  | `Invoice` | still has the top-level `subscription` (`Billing/Invoices/Invoice.swift:42`) |

  Every item matches the issue's 2026-12-15 check.
- **Vapor's `Client`** has a provider hook: `app.clients.use { _ in … }` puts
  any `Client` conformer behind both `app.client` and `req.client`. A job
  reaches it through `JobContext.application`
  (`Sources/CumulusQueue/JobContext.swift:22`).
- **Vapor's `ErrorMiddleware`** logs a non-Abort error with
  `String(reflecting: error)` (`Vapor/Logging/Logger+Report.swift:33`).
- **Vapor's `URLEncodedFormEncoder`** has no indexed-array spelling, so it
  cannot write Stripe's `line_items[0][price]`.
- **The webhook signature** is ADR 0072's `WebhookSignature.stripe(secret:)`
  and `WebhookTestSignature.stripe`, built in #441. #460 uses them.
- **The off-site redirect** is ADR 0077's `.redirect(toExternal:)`; that is
  why `StripeSession.url` is a `URL`.

## The surface (prose-swift)

```swift
// app/services/Stripe/StripeClient.swift
struct StripeClient: Sendable {
    static let apiVersion = "2026-11-18.endive"
    static let decoder: JSONDecoder   // .convertFromSnakeCase, .secondsSince1970
    let secretKey: String
    let client: any Client

    func createProduct(name: String, description: String?) async throws(StripeError) -> StripeProduct
    func createPrice(product: String, unitAmount: Int, currency: String,
                     interval: StripePrice.Interval) async throws(StripeError) -> StripePrice
    func createCheckoutSession(price: String, customer: String?, customerEmail: String,
                               successURL: String, cancelURL: String) async throws(StripeError) -> StripeSession
    func createPortalSession(customer: String, returnURL: String) async throws(StripeError) -> StripeSession
    func subscription(_ id: String) async throws(StripeError) -> StripeSubscription
    func cancelSubscription(_ id: String) async throws(StripeError) -> StripeSubscription
    /// Whether an event at `eventVersion` has the shapes this client reads.
    static func reads(eventVersion: String?) -> Bool
}

// app/services/Stripe/StripeObjects.swift
struct StripeList<Element: Decodable & Sendable>: Decodable, Sendable { let data: [Element] }
struct StripeProduct: Decodable, Sendable { let id: String }
struct StripePrice: Decodable, Sendable {
    let id: String
    enum Interval: String, Sendable { case month, year }   // membership_tier.rb:4
}
struct StripeSession: Decodable, Sendable { let id: String; let url: URL }   // ADR 0077
struct StripeSubscription: Decodable, Sendable {
    let id: String, status: String, customer: String
    let canceledAt: Date?
    let items: StripeList<Item>
    struct Item: Decodable, Sendable {
        let price: StripePrice
        let currentPeriodStart: Date
        let currentPeriodEnd: Date
    }
}

// app/services/Stripe/StripeError.swift
enum StripeError: Error, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    case notConfigured
    case api(status: HTTPResponseStatus, type: String?, code: String?, message: String?)
    case transport(String)
    case undecodable(status: HTTPResponseStatus, path: String)
}

// app/config/StripeSettings.swift
struct StripeSettings: Sendable {
    var secretKey: String?
    var publishableKey: String?
    var isConfigured: Bool { secretKey != nil && publishableKey != nil }
    func client(over client: any Client) throws(StripeError) -> StripeClient
}
extension Application { var stripe: StripeSettings }        // stored; traps if configureStripe never ran
extension Request { var stripe: StripeClient { get throws } } // application.stripe.client(over: client)

// app/config/configure.swift, called in configureServices beside configureWebhooks
func configureStripe(_ app: Application, environment: (String) -> String? = { Environment.get($0) })
```

| Method | Request | Form pairs, in this order |
| --- | --- | --- |
| `createProduct` | `POST /v1/products` | `name`; `description` only when non-empty (`stripe.rb:40-44`) |
| `createPrice` | `POST /v1/prices` | `product`, `unit_amount`, `currency`, `recurring[interval]` (`:46-53`) |
| `createCheckoutSession` | `POST /v1/checkout/sessions` | `mode=subscription`, `line_items[0][price]`, `line_items[0][quantity]=1`, `success_url`, `cancel_url`, then `customer` when non-empty, else `customer_email` (`:12-23`) |
| `createPortalSession` | `POST /v1/billing_portal/sessions` | `customer`, `return_url` (`:25-30`) |
| `subscription` | `GET /v1/subscriptions/<id>` | none |
| `cancelSubscription` | `DELETE /v1/subscriptions/<id>` | none (`:32-34`) |

- Every request sends `Authorization: Bearer <key>`, `Stripe-Version` and a
  30-second `ClientRequest.timeout`; a request with a form also sends
  `Content-Type: application/x-www-form-urlencoded`.
- The form is hand-built from an ordered list of pairs (`StripeForm`),
  percent-encoding every byte outside `A-Z a-z 0-9 - . _ ~`. A subscription
  id is encoded the same way as one path segment.
- No idempotency key and no retry: Prose has neither, and the jobs that call
  this are already safe to run twice (ADR 0040 decision 4).
  *Amended 2026-12-18 (#549): `createProduct` and `createPrice` now send an
  `Idempotency-Key` made of the tier's id and a SHA-256 of the request, so a
  queue retry after a lost answer gets the object Stripe already made. "Safe
  to run twice" did not hold for a lost answer. The session calls still send
  none. See docs/plans/issue-549.md.*

## Decisions

1. **Raw HTTP through Vapor's `Client`. No new dependency.** stripe-kit is
   rejected because it reads 2022 shapes: the two fields whose move broke
   Prose (`Subscription.currentPeriodStart/End`, the top-level
   `Invoice.subscription`) are exactly the ones it still models in the old
   place, and it hard-codes `2022-11-15`. Raw HTTP is six form-encoded calls
   and five small `Decodable` types. Neither repo's `Package.swift` changes.
2. **The pinned version is `2026-11-18.endive`**, sent as `Stripe-Version` on
   every request. The issue recommended `2026-08-26.dahlia` as "the current
   version"; on 2026-12-16 it no longer is. Evidence, all read on
   2026-12-16:
   - stripe-ruby tags: v19.6.2 → `2026-08-26.dahlia`; v20.0.0 →
     `2026-09-30.endive`; v21.0.0 → `2026-10-28.endive`; v21.1.0 and
     `master` → `2026-11-18.endive` (`lib/stripe/api_version.rb`).
   - The ledger's owner rule is "Stripe on the current API"
     (`docs/issues/m5/README.md:203`), and Prose never ran in production, so
     nothing needs the older version.
   - Every JSON path the port reads is the same in both versions (the table
     below).
   - docs.stripe.com/changelog/endive lists 28 breaking changes in
     `2026-09-30.endive` (22 to the API, 6 to Stripe.js). Three of the API
     ones name Billing, Invoicing or Checkout Sessions, and none touches the
     six calls: "Removes the payment method types parameter from Checkout
     Sessions" (the port never sends `payment_method_types`,
     `stripe.rb:13-20`; judged from its title); "Unifies the billing cycle
     anchor format" (changes `Subscription#update`, `#resume` and invoice
     previews, which the port does not call); "Adds Failed Tax Calculation
     error" (tax paths; the port has no tax).
   - Stripe's Dashboard creates a webhook endpoint only at the latest
     version; any other version has to be set through the API
     (docs.stripe.com/webhooks/versioning). A dahlia pin would refuse every
     event from a Dashboard-made endpoint.
   - Nothing has been sent to Stripe at either version yet; the opt-in test
     (decision 6) is the first live check.

   Switching to dahlia is the one constant `StripeClient.apiVersion`, this
   line, and the event-version test table.
3. **Webhook events: compare the major release; on a mismatch, log and
   answer 400.**
   - An event's body follows its *endpoint's* version, not the request
     header. The check is on the event's `api_version`: it is read when its
     major release (the text after the last `.`, `endive`) equals the pin's.
     Releases inside a major are additive (docs.stripe.com/webhooks/versioning:
     "You can safely upgrade your webhook endpoints to any API version in
     the same major release"), so an exact-string check would refuse a
     Dashboard-made endpoint a month after the pin.
   - A missing or `null` `api_version`, or one with no `.`, is a mismatch.
   - On a mismatch the webhook action (#460) logs one `error` line (event
     id, type, the event's version, the pinned version; never the body),
     answers 400 and enqueues nothing.
   - Why 400 and not Stripe's own "ignore it with a 200": a 200 hides the
     fault, while a 400 shows as a failed delivery and triggers Stripe's
     failure mails. Retries do not fix it, contrary to the issue's text: an
     event's `data` is rendered once and never changes (Stripe API
     reference, Event `api_version`), and an endpoint's version cannot be
     edited. Recovery is a new endpoint in the pinned major, then re-sending
     the missed events. That a re-sent event is rendered at the new
     endpoint's version is **not probed**; #460 carries it as an owner-run
     check.
   - #457 lands the rule as `StripeClient.reads(eventVersion:)`; #460 calls
     it. prose-swift's README says to create the endpoint through the API
     with `api_version` set to the pin.
4. **Keys: read once at boot, into a value on the application.**
   - `STRIPE_SECRET_KEY` and `STRIPE_PUBLISHABLE_KEY` are read by
     `configureStripe(_:environment:)` through the existing trimming
     `setting(_:in:)` helper and stored as `app.stripe`, the shape
     `configureWebhooks` and `app.webhookSignatures` already have.
   - Why boot and not per use: one place decides "configured"; a pasted
     trailing newline is trimmed once (untrimmed, it would reach the
     `Authorization` header); tests set a value instead of the process
     environment.
   - "Configured" is Prose's rule over the environment: both keys set and
     non-blank (`payment_configuration.rb:14-16`).
   - The keys are optional in every environment. With neither set the app
     boots and logs nothing; with exactly one set it boots and logs one
     warning naming the missing variable. `compose.yaml` passes both with
     `${…:-}`.
   - `app.stripe.client(over:)` (and so `req.stripe`) throws
     `StripeError.notConfigured` unless both are set. The client takes the
     key as a value.
   - `STRIPE_WEBHOOK_SECRET` is not read here. It belongs to
     `configureWebhooks` and `WebhookSignatures.stripe`, which #460 adds
     (ADR 0072). A boot warning about a webhook route that does not exist
     yet would be a false message.
5. **Errors: a typed `StripeError` whose printed form cannot carry a
   secret.**
   - `.api` comes from Stripe's `{"error": {…}}` body, with `nil` fields when
     the body is not one; `.transport` holds only the *type name* of the
     underlying error; `.undecodable` holds only the coding path.
   - `description` and `debugDescription` are the same text and print the
     status, `type` and `code`, never `message`, because `ErrorMiddleware`
     logs with `String(reflecting:)` and Stripe's message can repeat request
     values such as an email address. Texts: `Stripe answered 402 (type:
     card_error, code: card_declined)`; `Stripe's 200 answer did not decode
     at items.data.Index 0.currentPeriodStart`.
   - `message` stays a field for a caller that needs it. The request body,
     the `Authorization` header and the key are never passed to a logger;
     the client logs nothing itself. Prose logs `e.message`
     (`sync_stripe_subscription_job.rb:12`); the port does not.
6. **Tests: a `Client` conformer installed with `app.clients.use`; one
   opt-in live test.**
   - `StubClient` (prose-swift `Tests/AppTests/Support/StubClient.swift`)
     records every `ClientRequest` and answers from a queue; with the queue
     empty it fails the request, so a stray call never reaches Stripe.
     `stubStripe(_:answers:)` installs it and sets `app.stripe` to test
     keys. Controllers and jobs in #458–#461 are tested through it, with no
     production-only seam such as a `baseURL`. The fixtures in
     `Tests/AppTests/Fixtures/stripe/` are Stripe's answers at the pin.
   - The tests pin what the port owns: method, URL, the three headers
     *(amended 2026-12-18, #549: and `Idempotency-Key` on the two create
     calls)*, the exact form bytes, decoding and the error texts. The wire
     is Vapor's.
   - ADR 0074's stub server is not used: that client calls AsyncHTTPClient
     directly, so a server was its only seam; this one goes through Vapor's
     `Client`, which has a provider hook. A shared outbound-HTTP stub in
     `CumulusTesting` is not a gap: ADR 0074 decision 7 settled that each
     app owns its small stub.
   - One opt-in test runs only when `STRIPE_TEST_SECRET_KEY` is set and
     starts with `sk_test_`. It asks for a subscription that does not exist
     and expects `.api(404, "invalid_request_error", "resource_missing")`.
     It writes nothing to the account, and proves the key form, that Stripe
     accepts the pinned version string, and the error decoding. `bin/check`
     never runs it. The owner runs it once before accepting this ADR.

## The JSON paths, for `2026-11-18.endive`

Read from stripe-ruby v21.1.0's generated classes; the same paths exist in
v19.6.2 (`2026-08-26.dahlia`), at the line numbers in the last column. Paths
are under `lib/stripe/resources/`.

| What | Object | JSON path | v21.1.0 | v19.6.2 |
| --- | --- | --- | --- | --- |
| product id | Product | `id` | — | — |
| price id | Price | `id` | — | — |
| checkout URL | Checkout Session | `url` | `checkout/session.rb:2455` | `:2435` |
| portal URL | Billing Portal Session | `url` | `billing_portal/session.rb:277` | `:232` |
| session's subscription | Checkout Session (event) | `subscription` | `checkout/session.rb:2443` | `:2423` |
| session's customer | Checkout Session (event) | `customer` | `:2349` | `:2329` |
| payer's email | Checkout Session (event) | `customer_details.email`, else `customer_email` | `:2355`, `:2361` | `:2335`, `:2341` |
| session mode | Checkout Session (event) | `mode` | `:2387` | `:2367` |
| status | Subscription | `status` | `subscription.rb:923` | `:805` |
| cancelled at | Subscription | `canceled_at` (unix seconds or `null`) | `:849` | `:731` |
| customer | Subscription | `customer` (an id; never expanded) | `:859` | `:741` |
| price | Subscription | `items.data[0].price.id` | `subscription.rb:881`, `subscription_item.rb:84` | `:763`, `:65` |
| period | Subscription | `items.data[0].current_period_start`, `…current_period_end` (unix seconds) | `subscription_item.rb:56`, `:54` | `:39`, `:37` |
| invoice's subscription | Invoice (event) | `parent.subscription_details.subscription` (`parent` and `subscription_details` can be `null`) | `invoice.rb:1104`, `:324` | `:1019`, `:324` |
| event version | Event | `api_version` | `event.rb:63` | `:63` |
| error | any non-2xx | `error.type`, `error.code`, `error.message` | — | — |

A Checkout Session's `url` "is only present when the session is active"
(`checkout/session.rb:2454` in v21.1.0, `:2434` in v19.6.2), so a create
answer has it; the type keeps it non-optional and a missing one is
`.undecodable`. `status` stays a `String`: mapping it to a membership status,
with Prose's "anything else is `incomplete`"
(`membership/stripe_syncable.rb:4-15`), is #460's.

## The two Prose defects, and the port's behaviour

Both are fixed, per owner decision 2 (2026-12-15). Prose paths are under
prose-rails `app/`; gem paths are stripe-ruby v19.6.2.

1. **Subscription periods.** `current_period_start/end` left `Subscription`
   (no `attr_reader` in `lib/stripe/resources/subscription.rb`) for
   `SubscriptionItem` (`resources/subscription_item.rb:37,39`).
   - For a retrieved `Stripe::Subscription`, `stripe_value` calls
     `public_send(:current_period_start)`
     (`models/membership/stripe_syncable.rb:42`, `:52`).
     `StripeObject#method_missing` finds no such key (the lookup is
     `lib/stripe/stripe_object.rb:444-445`) and falls to `super` (`:448-449`),
     which raises `NoMethodError`. So checkout activation raises after the
     membership row was created (`stripe_syncable.rb:30-37`), and every daily
     sync raises, is rescued and logged
     (`jobs/sync_stripe_subscription_job.rb:11-12`).
   - For a webhook payload Hash the key is simply absent, so
     `stripe_syncable.rb:52-58` leaves the stored periods stale.
   - **Port:** both paths read `items.data[0].current_period_start/end`;
     `StripeSubscription.Item` requires them, and a subscription without
     them is `.undecodable` naming the path.
2. **A failed invoice's subscription.** `Invoice#subscription` moved to
   `parent.subscription_details.subscription`
   (`resources/invoice.rb:305-324`). `jobs/stripe_webhook_job.rb:41` reads
   `data["subscription"]`, gets `nil` and does not raise:
   `Membership.find_by(stripe_subscription_id: nil)` (`:42`) matches a
   complimentary membership (`models/membership.rb:31-33`: complimentary
   means a blank subscription id), whichever the database returns first,
   and `:45` marks it `past_due`.
   - **Port:** #460 reads the new path; when it is `null` or absent, it does
     nothing. A lookup is never made with a missing id.

## Rejected

- **stripe-kit.** It reads 2022 shapes (decision 1).
- **A `PaymentService` protocol or provider abstraction.** Stripe is the only
  provider (prime directive 2).
- **Keys in `site_settings`.** Owner decision 5 (2026-12-15): the
  environment.
- **ADR 0074's stub server.** Vapor's `Client` has a provider hook
  (decision 6).
- **An exact-string version check on events.** It would refuse a
  Dashboard-made endpoint a month after the pin (decision 3).
- **Answering 200 on a version mismatch.** It hides the fault (decision 3).

## Rails analogue and divergence

`PaymentService::Stripe` over the stripe gem. Divergences: no
`PaymentService::Base` abstraction; typed responses holding only the fields
Prose reads; the current API's field locations instead of the broken ones
(owner decision 2); keys from the environment, not site settings (owner
decision 5); an error whose printed form omits Stripe's message.

## What would change the answer

stripe-kit sending a version in the current major release (`endive` or
later) and modelling `current_period_start/end` on the subscription item and
the invoice's subscription under `parent.subscription_details`. Then a
library would save the hand-written types, and the choice would be revisited
with a prose-swift `Package.swift` entry and its reason; Cumulus's graph
would still be unchanged.

## Consequences for #458–#461

- **#458:** `StripePrice.Interval` exists; map or reuse it for the tier's
  interval. `req.application.stripe.isConfigured` is the gate.
- **#459:** `try req.stripe` is the client; a thrown `StripeError` must be
  caught and answered as its error page.
- **#460:** call `StripeClient.reads(eventVersion:)`; read the invoice's
  subscription at `parent.subscription_details.subscription` and make no
  lookup without an id; the owner-run re-send check; `STRIPE_WEBHOOK_SECRET`
  stays with `configureWebhooks`.
- **#461:** `cancelSubscription`.
- **All four:** test apps read the developer's real environment through
  `configureServices`, so a suite sets `app.stripe` itself (the `stubStripe`
  helper) and never relies on the keys being unset.

## Out of scope

- Any payment provider other than Stripe.
- Stripe Connect, coupons, trials, taxes, one-off payments: Prose has none.
- A Cumulus framework Stripe module, and a `CumulusTesting` HTTP stub.
- `createCustomer`, a `StripeEvent` type, the webhook route, idempotency
  keys, retries, pagination, expansion and an admin settings page for the
  keys.
  *Amended 2026-12-18 (#549): the two create calls now send one; see
  above.*
