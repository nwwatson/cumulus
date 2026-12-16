# Issue #457: Design: Stripe integration — raw HTTP through Vapor's Client or a Swift Stripe library, with a pinned API version

Planned 2026-12-16 against cumulus `origin/master` dc381ad, prose-swift
`origin/master` f46546b, prose-rails c176ff7. Everything marked "probed" was
run in this planning session; everything marked "read" was read, not run.

## Understanding

#457 is a design issue for the port. It decides how prose-swift talks to
Stripe, so that #458–#461 (drafts 31–34) can start. It adds no Cumulus API.

**Three owner choices are open. The plan picks one answer for each; the owner
confirms them when accepting the ADR.**

1. **The pinned version. The issue's premise is out of date.** The issue
   recommends `2026-08-26.dahlia` as "the current version, which Prose's gem
   also sends". The second half is true; the first is not. On 2026-12-16
   Stripe's current version is `2026-11-18.endive` (stripe-ruby `master`
   `lib/stripe/api_version.rb`; v20.0.0 of 2026-09-30 moved the gem to the
   `endive` major). The ledger's owner rule is "Stripe on the current API"
   (`docs/issues/m5/README.md:203`).
   **This plan pins `2026-11-18.endive`.** Reasons:
   - Prose never ran in production, so nothing needs the older version.
   - Every JSON path the port reads is the same in both versions (table
     below).
   - None of endive's breaking changes touches the six calls (evidence below).
   - Stripe's Dashboard can only create a webhook endpoint at the latest
     version; any other version has to be set through the API
     (docs.stripe.com/webhooks/versioning, read 2026-12-16). A dahlia pin
     would refuse every event from a Dashboard-made endpoint.

   The alternative is the issue's `2026-08-26.dahlia`. Switching is one
   constant (`StripeClient.apiVersion`) and one line of the ADR; nothing else
   in this plan changes.
2. **How much code #457 lands.** The issue says "Tests: None". This plan
   lands the client, its `Decodable` types, the boot settings and a stubbed
   `Client` test suite in prose-swift. Reasons:
   - The acceptance criteria put the decision in the doc comment on
     `StripeClient`, and a doc comment needs its declaration.
   - The decision makes checkable claims (the header set, indexed form keys,
     eleven JSON paths, an error text with no secret in it). Unchecked, they
     would be the same kind of claim that turned out wrong in the issue.
   - #458, #459, #460 and #461 each say "Stripe stubbed through draft 30's
     client". Without it here, the first of them invents the stub and the
     others wait on it.
   - This repo does not land untested code.

   "Tests: None" is read as "no feature tests": what a tier sync, a checkout
   or a webhook does stays with drafts 31–33.
   **Fallback if the owner wants decision-only:** steps 3–7 below move
   unchanged into #458, and #457 lands only the ADR, the ledger tick and the
   closing comment. The doc-comment criterion would then be met by #458.
3. **The decision is also an ADR** (coordinator instruction, 2026-12-16):
   `docs/adr/0083-…`, status Proposed until the owner accepts. ADR 0074 is
   the precedent for an ADR whose verdict is "app code, Cumulus unchanged".

**Citations checked.** Every `file:line` in the issue was checked against
prose-rails and against stripe-ruby `v19.6.2` (read from
raw.githubusercontent.com; the gem is not installed here). All hold except:

- The concern is `app/models/membership/stripe_syncable.rb`, not
  `app/models/concerns/`. The issue cites it by basename only, and its line
  numbers (`:30-37`, `:52`) are right.
- "`2026-08-26.dahlia`, the current version" is false today (choice 1).
- "answer 400, so Stripe retries after the dashboard is fixed" is wrong about
  the mechanism. An event's `data` is rendered once and never changes (Stripe
  API reference, Event `api_version`: "the contents of `data` never change"),
  and an endpoint's version cannot be edited: the upgrade guide creates a new
  endpoint. A retry therefore arrives in the same shape. 400 is still the
  right answer, for a different reason (question 3).
- `stripe_object.rb:444-449`: the lookup is `:444-445`, and the raise comes
  from `super` at `:448-449`. Close enough; the ADR cites `:444-449` and says
  which line does what.
- "matches the first complimentary membership": `find_by` has no order, so it
  is *a* complimentary membership, whichever the database returns first.

## Milestone

M5, track D (money), PRD §5. The Prose need: `PaymentService::Stripe`
(`app/services/payment_service/stripe.rb`) is called by
`SyncMembershipTierJob` (#458), `MembershipsController` (#459),
`StripeWebhookJob` and `SyncStripeSubscriptionJob` (#460) and
`Membership#cancel!` (#461). None of them can be ported until the port has a
Stripe client and knows which API version it reads.

## ADR Coverage

- **No new Cumulus API surface, and no Cumulus dependency.** Cumulus's
  `Package.swift` is not touched.
- **No framework gap found.** Checked:
  - a job can build the client: `JobContext.application` is public
    (`Sources/CumulusQueue/JobContext.swift:22`), so
    `context.application.client` is reachable;
  - the webhook signature is ADR 0072's `WebhookSignature.stripe(secret:)`
    and `WebhookTestSignature.stripe`, built in #441 (48b0b51). #460 uses
    them; #457 adds nothing to them;
  - the off-site redirect is ADR 0077's `.redirect(toExternal:)`; that is why
    `StripeSession.url` is a `URL`;
  - a shared outbound-HTTP stub in `CumulusTesting` is **not** a gap: ADR 0074
    decision 7 already settled that each app owns its small stub.
- **The decision is recorded as ADR 0083** (0082 is taken by #437),
  `docs/adr/0083-stripe-integration-is-app-code.md`, status
  `**Status:** proposed · 2026-12-16` until the owner accepts. It records an
  app-level port decision. Take the next free number at commit time (step 1).
- **No accepted ADR is edited.** ADR 0072's sample `configureWebhooks` and
  ADR 0077's sample `req.stripe.createCheckoutSession(…)` both still compile
  against this design.

### ADR 0083 outline (the implementer writes it from this)

Title: `0083 — Stripe is app code: raw HTTP through Vapor's Client, pinned to
one API version, keys from the environment`. Sections, after ADR 0074's
shape:

1. **Status and verdict.** App code in prose-swift; Cumulus changes nothing.
2. **What Prose actually does.** The surface list from the issue with its
   line numbers, `create_customer` unported (no caller in `app/`), the gem
   and its version header, and the two defects (below).
3. **What exists.** The stripe-kit check and the Vapor facts (below).
4. **The surface.** The Swift under "The design" below.
5. **Decisions 1–6**, one per issue question, as answered below.
6. **The JSON-path table.**
7. **The two Prose defects and the port's behaviour.**
8. **Rejected.** stripe-kit; a `PaymentService` protocol; keys in
   `site_settings`; a stub server; an exact-string version check; answering
   200 on a version mismatch.
9. **Rails analogue and divergence.** From the issue.
10. **What would change the answer.** stripe-kit sending a current version
    and dropping `Subscription.currentPeriodStart/End`.
11. **Consequences for #458–#461** (step 9's list).
12. **Out of scope.** From the issue.

### The six answers

**1. Raw HTTP or a library: raw HTTP through Vapor's `Client`. No new
dependency.** stripe-kit re-checked on 2026-12-16 with `gh repo view
vapor-community/stripe-kit` and `gh api`:

| Fact | Found |
| --- | --- |
| License, state | MIT, not archived, 150 stars |
| Latest release | 26.2.0, 2026-11-06 (before it: 26.1.0 on 2026-03-10, 26.0.0 on 2024-10-20) |
| Last commit on `main` | 7d3bbe5, 2026-11-06, a swift-crypto bump |
| Dependencies | async-http-client, swift-nio, swift-crypto: all already in Vapor's graph |
| Version header | `"Stripe-Version": "2022-11-15"`, hard-coded, `Sources/StripeKit/StripeRequest.swift:47` |
| `Subscription` | still has `currentPeriodEnd` (`:20`) and `currentPeriodStart` (`:22`) in `Billing/Subscriptions/Subscription.swift` |
| `Invoice` | still has the top-level `subscription` (`Billing/Invoices/Invoice.swift:42`) |

Every item matches the issue's 2026-12-15 check. stripe-kit is rejected
because it reads 2022 shapes: the two fields whose move broke Prose are
exactly the ones it still models in the old place. What would change the
answer: stripe-kit sending a version in the current major and moving those
fields.

**2. The pinned version: `2026-11-18.endive`**, sent as `Stripe-Version` on
every request. Evidence, all read on 2026-12-16:

- stripe-ruby tags: v19.6.2 → `2026-08-26.dahlia`; v20.0.0 →
  `2026-09-30.endive`; v21.0.0 → `2026-10-28.endive`; v21.1.0 and `master` →
  `2026-11-18.endive`.
- docs.stripe.com/changelog/endive lists 28 breaking changes in
  `2026-09-30.endive` (22 to the API, 6 to Stripe.js). Three of
  the API ones name Billing, Invoicing or Checkout Sessions:
  - "Removes the payment method types parameter from Checkout Sessions": the
    port never sends `payment_method_types` (`stripe.rb:13-20`);
  - "Unifies the billing cycle anchor format": changes
    `Subscription#update`, `#resume` and invoice previews, none of which the
    port calls;
  - "Adds Failed Tax Calculation error": a new error code on tax paths; the
    port has no tax.

  The first was judged from its title and Prose's parameters; the pages
  for the other two were read.
- Nothing has been sent to Stripe at either version. The opt-in test
  (question 6) is the first live check.

**3. Webhook event shape: compare the major release; on a mismatch, log and
answer 400.**

- A webhook body follows the *endpoint's* version, not the request header.
- The check is on the event's `api_version`. The event is accepted when its
  major release (the text after the last `.`, here `endive`) equals the
  pin's. Stripe's monthly releases inside a major are additive
  (docs.stripe.com/webhooks/versioning: "You can safely upgrade your webhook
  endpoints to any API version in the same major release"). An exact-string
  check would refuse a Dashboard-made endpoint a month after the pin.
- A missing or `null` `api_version`, or one with no `.`, is a mismatch.
- On a mismatch the action logs one `error` line (event id, type, the event's
  version, the pinned version; never the body), answers 400 and enqueues
  nothing.
- Why 400 and not Stripe's own "ignore it with a 200": a 200 hides the
  fault. A 400 shows as a failed delivery in Stripe and triggers its failure
  mails. Retries do not fix it (see Understanding). Recovery is a new
  endpoint in the pinned major, then re-sending the missed events.
  **Not probed:** that a re-sent event is rendered at the new endpoint's
  version. #460 carries that as an owner-run check.
- #457 lands the rule as `StripeClient.reads(eventVersion:)`; #460 calls it.
- README: create the endpoint through the API with `api_version` set to the
  pin, because the Dashboard only offers the latest version.

**4. Keys: read once at boot, into a value on the application.**

- `STRIPE_SECRET_KEY` and `STRIPE_PUBLISHABLE_KEY`, read by
  `configureStripe(_:environment:)` through the existing trimming
  `setting(_:in:)` helper (`app/config/configure.swift`), stored as
  `app.stripe`. This is the shape `configureWebhooks` and
  `app.webhookSignatures` already have.
- Why boot and not per use: one place decides "configured"; a pasted
  trailing newline is trimmed once (untrimmed, it reaches the `Authorization`
  header, and AsyncHTTPClient's error for that header prints the key); tests
  set a value instead of the process environment.
- "Configured" is Prose's rule over the environment: both keys set and
  non-blank (`payment_configuration.rb:14-16`).
- The keys are optional in every environment. With neither set the app boots
  and logs nothing. With exactly one set it boots and logs one warning naming
  the missing variable and saying payments are off.
- `app.stripe.client(over:)` throws `StripeError.notConfigured` unless both
  are set. The client takes the key as a value.
- `STRIPE_WEBHOOK_SECRET` is **not** read here. It belongs to
  `configureWebhooks` and `WebhookSignatures.stripe`, which #460 adds (ADR
  0072; the two follow-up comments on #460). A boot warning about a webhook
  route that does not exist yet would be a false message.
- Divergence from Prose: it stores the keys encrypted in `site_settings`
  (`payment_configuration.rb:7-9`); owner decision 5.

**5. Errors: a typed `StripeError` whose printed form cannot carry a
secret.**

- Cases: `.notConfigured`; `.api(status:type:code:message:)`, from Stripe's
  `{"error": {…}}` body; `.transport(String)`, holding only the *type name* of
  the underlying error; `.undecodable(status:path:)`, holding only the coding
  path.
- `description` and `debugDescription` are the same text and print status,
  `type` and `code`, never `message`. Reasons:
  - Vapor's `ErrorMiddleware` logs a non-Abort error with
    `String(reflecting:)` (`Vapor/Logging/Logger+Report.swift:33`), which
    would print every associated value of a plain enum;
  - Stripe's `message` can repeat request values, such as an email address.
- `message` stays a field for a caller that needs it. No caller logs it.
- The request body, the `Authorization` header and the key are never passed
  to a logger. The client logs nothing itself.
- Divergence from Prose, which logs `e.message`
  (`sync_stripe_subscription_job.rb:12`).

**6. Tests: a `Client` conformer installed with `app.clients.use`; one opt-in
live test.**

- `StubClient` conforms to Vapor's `Client`, records every `ClientRequest`
  and answers from a queue. `app.clients.use { _ in stub }` puts it behind
  both `app.client` and `req.client` (probed: `delegating(to:)` and
  `logging(to:)` keep the stub). Controllers and jobs in #458–#461 are tested
  through it with no production-only seam such as a `baseURL`.
- Why not ADR 0074's stub server: that client uses AsyncHTTPClient directly,
  so a server was its only seam. Stripe goes through Vapor's `Client`, which
  has a provider hook. The tests pin what the port owns (method, URL, three
  headers, the form bytes, decoding); the wire is Vapor's.
- One opt-in test, enabled only when `STRIPE_TEST_SECRET_KEY` is set and
  starts with `sk_test_`: it asks for a subscription that does not exist and
  expects `.api(404, "invalid_request_error", "resource_missing")`. It writes
  nothing to the Stripe account. It proves the key form, that Stripe accepts
  the pinned version string, and the error decoding. `bin/check` never runs
  it. **The owner runs it once before accepting the ADR.**

### The JSON paths, for `2026-11-18.endive`

Read from stripe-ruby v21.1.0's generated classes; the same paths exist in
v19.6.2 (`2026-08-26.dahlia`), at the line numbers in the last column.

| What | Object | JSON path | v21.1.0 `lib/stripe/resources/` | v19.6.2 |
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

`Checkout Session.url` "is only present when the session is active"
(`session.rb:2434`), so a create answer has it; the type keeps it
non-optional and a missing one is `.undecodable`.

### The two Prose defects, and the port's behaviour

Both are fixed, per owner decision 2 (2026-12-15).

1. **Subscription periods.** `current_period_start/end` left `Subscription`
   (no `attr_reader` in v19.6.2 `resources/subscription.rb`) for
   `SubscriptionItem` (`resources/subscription_item.rb:37,39`).
   - For a retrieved `Stripe::Subscription`, `stripe_value` calls
     `public_send(:current_period_start)`
     (`membership/stripe_syncable.rb:42`, `:52`); `StripeObject#method_missing`
     finds no key and falls to `super`, which raises `NoMethodError`
     (`stripe_object.rb:444-449`). So checkout activation raises after the
     row was created (`stripe_syncable.rb:30-37`), and every daily sync
     raises, is rescued and logged (`sync_stripe_subscription_job.rb:11-12`).
   - For a webhook payload Hash the key is simply absent, so
     `stripe_syncable.rb:52-58` leaves the stored periods stale.
   - **Port:** both paths read `items.data[0].current_period_start/end`.
2. **A failed invoice's subscription.** `Invoice#subscription` moved to
   `parent.subscription_details.subscription`
   (`resources/invoice.rb:305-324`). `stripe_webhook_job.rb:41` reads
   `data["subscription"]`, gets `nil` and does not raise:
   `Membership.find_by(stripe_subscription_id: nil)` (`:42`) matches a
   complimentary membership (`membership.rb:31-33`: complimentary means a
   blank subscription id) and `:45` marks it `past_due`.
   - **Port:** read the new path; when it is `null` or absent, do nothing.
     A lookup is never made with a missing id.

### The design (probed)

A scratch package holding the code below built clean under
`.treatAllWarnings(as: .error)` in Swift 6 mode against Vapor 4.122.1 on
macOS (Swift 6.4.4) and ran: the stub received the request, every type
decoded, the errors printed as shown. **Linux (6.2) is not probed.**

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
```

| Method | Request | Form pairs, in this order |
| --- | --- | --- |
| `createProduct` | `POST /v1/products` | `name`; `description` only when non-empty (`stripe.rb:40-44`) |
| `createPrice` | `POST /v1/prices` | `product`, `unit_amount`, `currency`, `recurring[interval]` (`:46-53`) |
| `createCheckoutSession` | `POST /v1/checkout/sessions` | `mode=subscription`, `line_items[0][price]`, `line_items[0][quantity]=1`, `success_url`, `cancel_url`, then `customer` when non-empty, else `customer_email` (`:12-23`) |
| `createPortalSession` | `POST /v1/billing_portal/sessions` | `customer`, `return_url` (`:25-30`) |
| `subscription` | `GET /v1/subscriptions/<id>` | none |
| `cancelSubscription` | `DELETE /v1/subscriptions/<id>` | none (`:32-34`) |

- Every request: `Authorization: Bearer <key>`, `Stripe-Version`, a 30 s
  `ClientRequest.timeout`; `Content-Type:
  application/x-www-form-urlencoded` when there is a form.
- **The form is hand-built** from an ordered list of pairs (`StripeForm`),
  percent-encoding everything outside `A-Z a-z 0-9 - . _ ~`. Vapor's
  `URLEncodedFormEncoder` has no indexed-array spelling (`line_items[0][…]`),
  and an ordered list makes the body bytes pinnable. Probed body:
  `mode=subscription&line_items%5B0%5D%5Bprice%5D=price_1&line_items%5B0%5D%5Bquantity%5D=1&success_url=https%3A%2F%2Fx.test%2Fmemberships%2Fsuccess%3Fsession_id%3D%7BCHECKOUT_SESSION_ID%7D&cancel_url=https%3A%2F%2Fx.test%2Fmemberships&customer_email=a%2Bb%40example.com`
- A subscription id is percent-encoded as a path segment.
- No idempotency key and no retry: Prose has neither, and the jobs that call
  this are already safe to run twice (ADR 0040 decision 4).

```swift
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
```

`status` stays a `String`: mapping it to a membership status, with Prose's
"anything else is `incomplete`" (`stripe_syncable.rb:4-15`), is #460's.

```swift
// app/services/Stripe/StripeError.swift
enum StripeError: Error, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    case notConfigured
    case api(status: HTTPResponseStatus, type: String?, code: String?, message: String?)
    case transport(String)
    case undecodable(status: HTTPResponseStatus, path: String)
}
// Probed texts:
//   Stripe answered 402 (type: card_error, code: card_declined)
//   Stripe's 200 answer did not decode at items.data.Index 0.currentPeriodStart
```

```swift
// app/config/StripeSettings.swift
struct StripeSettings: Sendable {
    var secretKey: String?
    var publishableKey: String?
    var isConfigured: Bool { secretKey != nil && publishableKey != nil }
    func client(over client: any Client) throws(StripeError) -> StripeClient
}
extension Application { var stripe: StripeSettings }   // stored; traps if configureStripe never ran
extension Request { var stripe: StripeClient { get throws } }   // application.stripe.client(over: client)

// app/config/configure.swift
func configureStripe(_ app: Application, environment: (String) -> String? = { Environment.get($0) })
```

## Files to Touch

**cumulus** (this repo):

- `docs/adr/0083-stripe-integration-is-app-code.md` — new; the decision, from the outline above; status proposed.
- `docs/adr/README.md` — one index line for 0083.
- `docs/issues/m5/README.md` — tick `#457 (30-design-stripe-integration)` with `— ADR 0083; nwwatson/prose-swift#NN`; correct line 398's "pinned to `2026-08-26.dahlia`" to the accepted pin.
- `.claude/agent-memory/…` — only if a session's memory changed; stage explicit paths.

**prose-swift** (the app repo; its own branch and PR):

- `app/services/Stripe/StripeClient.swift` — new; the client, `StripeForm`, and the decision as the doc comment on `StripeClient` (six answers in short form, the path table, the two defects, the stripe-kit check with its date, a pointer to cumulus ADR 0083).
- `app/services/Stripe/StripeObjects.swift` — new; the five `Decodable` types.
- `app/services/Stripe/StripeError.swift` — new; the error and its two descriptions.
- `app/config/StripeSettings.swift` — new; `StripeSettings`, `Application.stripe`, `Request.stripe`.
- `app/config/configure.swift` — add `configureStripe(_:environment:)` and call it in `configureServices` beside `configureWebhooks`.
- `Tests/AppTests/Support/StubClient.swift` — new; the recording `Client` and a `stubStripe(_:answers:)` helper that installs it and sets `app.stripe` to test keys.
- `Tests/AppTests/StripeClientTests.swift` — new; the suites under Test Strategy.
- `Tests/AppTests/Fixtures/stripe/*.json` — new; one answer per object, used by this suite and by #458–#461 (`Fixtures` is already excluded in `Package.swift`).
- `Tests/AppTests/ProductionSettingsTests.swift` — pin that `compose.yaml` passes both keys with `${…:-}` and that neither is in `required`.
- `.env.example`, `compose.yaml`, `README.md` — the two variables, optional; README gains the settings-table rows and a short "Stripe" paragraph (payments off without both; endpoint made through the API at the pinned version, a line #460 completes).

`Package.swift` in both repos is unchanged.

## Order of Operations

1. **Rebase and claim the number.** `git fetch`; plan against current
   `origin/master` in both repos. List `docs/adr/` on `origin/master` and the
   files of every open PR (`gh pr list --state open`, then
   `gh pr view <n> --json files`) and take the next free ADR number; 0083 is
   expected. Use it everywhere below.
2. **Re-check the facts that can go stale**: `gh repo view
   vapor-community/stripe-kit` and `StripeRequest.swift:47`; stripe-ruby
   `master`'s `api_version.rb`. If Stripe's current version is no longer in
   the `endive` major, stop and ask the owner before pinning.
3. **prose-swift worktree**: a sibling worktree `../prose-swift-457` on
   branch `issue-457-stripe-client` from `origin/master` (never the main
   checkout; other sessions share it).
4. **Types and error**: `StripeObjects.swift`, `StripeError.swift`, the
   fixtures, and the decoding and error-text tests. Verify: the suite passes.
5. **Client**: `StripeClient.swift` with `StripeForm`, `StubClient.swift`,
   and the request tests. Verify: the suite passes.
6. **Settings**: `StripeSettings.swift`, `configureStripe`, the boot tests,
   `.env.example`, `compose.yaml`, README, `ProductionSettingsTests`.
7. **The doc comment** on `StripeClient`, written last so it states what the
   tests proved. Then the Linux build (`swift:6.2-noble`, native filesystem)
   and prose-swift's `bin/check`. Open the prose-swift PR.
8. **ADR 0083** in cumulus from the outline, with the index line. Dry-run
   every `file:line` it cites.
9. **Consequences for the dependants**, as one comment each on #458, #459,
   #460 and #461 (their bodies are not edited):
   - #458: `StripePrice.Interval` exists; map or reuse it for the tier's
     interval. `req.application.stripe.isConfigured` is the gate.
   - #459: `try req.stripe` is the client; a thrown `StripeError` must be
     caught and answered as its error page.
   - #460: call `StripeClient.reads(eventVersion:)`; the invoice path and the
     "no id, no lookup" rule; the re-send check; `STRIPE_WEBHOOK_SECRET`
     stays with `configureWebhooks`.
   - #461: `cancelSubscription`.
   - All four: test apps read the developer's real environment through
     `configureServices`, so a suite sets `app.stripe` itself (the
     `stubStripe` helper) and never relies on the keys being unset.
10. **Cumulus PR**: the ADR, the index line, the ledger tick and line 398.
    Run `bin/check` through
    `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 457-check bin/check`
    with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_457`
    and state the result in the PR body.
11. **Owner gate**: the owner runs the opt-in test with a test-mode key,
    confirms the three choices in Understanding, and accepts the ADR (status
    line becomes accepted in the same PR before merge).
12. **Close #457** with a comment summarising the six answers, the pin, the
    two defects, the stripe-kit check and its date, and links to ADR 0083 and
    the prose-swift PR.

## Test Strategy

All in prose-swift `AppTests`, Swift Testing. No Mongo is needed for any of
it; nothing here mocks a database.

- **`StripeClientTests`, suite "Stripe requests"** — one case per method
  against `StubClient`, each asserting the method, the full URL, the
  `Authorization` and `Stripe-Version` headers, the content type and the
  exact body bytes. Extra cases:
  - checkout sends `customer` and no `customer_email` when a customer id is
    given, and the reverse when it is `nil` or empty;
  - `{CHECKOUT_SESSION_ID}` reaches the body percent-encoded;
  - `createProduct` omits an empty description;
  - the two reads send no body and no content type.
- **Suite "Stripe answers"** — each fixture decodes to the values in the path
  table; `canceled_at` both `null` and set; a session whose `url` is `null`
  throws `.undecodable`; a subscription without the item periods throws
  `.undecodable` naming the path.
- **Suite "Stripe errors"** — a 402 with an error body, a 500 with an HTML
  body and a stub that fails the future map to `.api`, `.api` with `nil`
  fields and `.transport`. For every case, `String(describing:)` and
  `String(reflecting:)` contain neither the test key, nor the message text,
  nor an email address placed in the message.
- **Suite "Stripe event versions"** — a table for `reads(eventVersion:)`: the
  pin, an earlier and a later `endive` date (true); `2026-08-26.dahlia`,
  `2022-11-15`, `""`, `nil` (false).
- **Suite "Stripe settings"** — through `configureStripe(app) { settings[$0] }`
  on a fresh app, with `RecordingLog`: both set (configured, no log line);
  neither (not configured, no log line); each one alone (not configured, one
  warning naming the missing variable); blank or newline-only counts as
  unset; a key with a trailing newline is stored trimmed;
  `client(over:)` throws `.notConfigured` when not configured.
- **`ProductionSettingsTests`** — the compose pins above.
- **One opt-in test**, `.enabled(if:)` on `STRIPE_TEST_SECRET_KEY` starting
  with `sk_test_`, using the real `app.client` (question 6).
- **Mutants to run once by hand** (suite-filtered): drop the `Stripe-Version`
  header; put `message` back into `description`; make `reads` an exact-string
  compare. Each must fail a named test.
- **Existing tests that change:** only `ProductionSettingsTests` gains cases.
  No cumulus test or golden changes; the cumulus PR is docs only.

## Non-Goals

- No Cumulus Stripe module, no `CumulusTesting` HTTP stub, no dependency in
  either `Package.swift`.
- No `PaymentService` protocol or provider abstraction; Stripe is the only
  provider.
- No `createCustomer`: Prose's has no caller.
- No `MembershipTier`, `Membership`, routes, controllers, jobs or views; they
  are #458–#461.
- No `StripeEvent` type, no webhook route, no `STRIPE_WEBHOOK_SECRET`
  handling, no `WebhookSignatures.stripe`: #460.
- No status mapping, no handling of a subscription with zero items beyond the
  decode error: #460.
- No idempotency keys, retries, pagination, expansion, request ids on the
  error, or Connect headers.
- No admin settings page for the keys (owner decision 5).
- No edit to ADR 0072, 0074 or 0077, to the issue body, or to drafts 30–34.
- Do not remove the 2022-shaped fields "for symmetry" from anywhere: there
  are none in the port.

## Risks

- **The pin is an owner choice that differs from the issue's text.** If the
  owner prefers dahlia, change the constant, the ADR line and the event-version
  table; the dahlia endpoint must then be created through the API.
- **Nothing has talked to Stripe.** The version string, the form spellings
  and the error envelope are from the gem and the docs. The opt-in test
  covers the first and third; the form spellings are first exercised live by
  M5's demo. A wrong spelling is a one-line fix with a pinned test.
- **Linux is unprobed** for the typed throws and the `Client` conformer.
  Build in the container before opening the PR (memory: 6.2.4 has hung on
  some existential shapes; give the build a timeout).
- **Parallel sessions** edit `configure.swift`, `README.md`, `.env.example`
  and `compose.yaml` in prose-swift (#460, #469 and others). Keep the
  additions to whole new lines and expect a rebase.
- **A developer's `.env` with real Stripe keys** makes every test app
  "configured". Suites must set `app.stripe` themselves; the stub answers
  with a failure when its queue is empty, so a stray call cannot reach
  Stripe once the stub is installed, but a suite that forgets the stub would.
  `stubStripe` is therefore the only way the dependants' tests should build
  an app that touches payments.
- **The ADR number** can be taken between planning and commit (step 1).

## Complexity Assessment

medium — the decision is settled by evidence gathered here and the code is
six small request builders with a probed sketch, but it spans two repos, an
owner-gated ADR and a version choice that departs from the issue's text; the
`complexity:high` label fits the research more than the remaining work.
