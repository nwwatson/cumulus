# 0077 — `FormOutcome.redirect(toExternal:)`: an off-site 303 from a form action, on a form Turbo does not drive

**Status:** accepted · 2026-12-15 · extends 0027
decision 4 (the outcome table, as amended by 0063 decision 3)

Issue #482. M5 track D closes on "a test-mode Stripe checkout grants a
membership that unlocks a paid post" (`docs/issues/m5/README.md`, track
table). The reader's half is #459 (public memberships). Its checkout is a
POST that must send the browser to Stripe's hosted Checkout page, and no
`FormOutcome` can say that today: the redirect holds a `RoutePath`
(`Sources/CumulusCore/FormOutcome.swift:37`, `:65-69`), an app path. #459
is blocked by this issue.

## What Prose actually does

- **Checkout** (`prose-rails/app/controllers/memberships_controller.rb:8-27`):
  find the active tier, redirect a reader who is not a confirmed subscriber
  back to `/memberships` with an alert (`:12-15`), create a Checkout Session
  with `success_url`/`cancel_url` built from the app's own URL helpers
  (`:17-24`), then `redirect_to session.url, allow_other_host: true` (`:26`).
  The destination is the `url` field of Stripe's API response, never request
  input.
- **The form** is `button_to … checkout_memberships_path(tier_id: tier.id)`
  (`app/views/memberships/index.html.erb:23`): a plain POST form with no
  `data-turbo` attribute, so Turbo drives it (`config/importmap.rb:4`,
  turbo-rails 2.0.23 at `Gemfile.lock:437`).
- **The portal** is a GET (`config/routes.rb:63`, `link_to` at
  `index.html.erb:21`) and answers the same `redirect_to … allow_other_host:
  true` (`memberships_controller.rb:48`).
- No flash rides on either off-site redirect. The only flashes in the
  controller are on the redirects back to `/memberships` (`:13`, `:38`).
- Nothing else in `prose-rails/app` redirects off-site from a form.

**Prose's checkout button is broken under Turbo.** The probe below shows
the vendored Turbo 8.0.23 cannot follow a POST's 303 to another origin; the
button does nothing and the console logs `TypeError: Failed to fetch`.
turbo-rails 2.0.23 ships the same Turbo 8.0.x line. Prose never ran in
production (owner's decisions), and decision 2 there says to fix Prose's
defects, so the port does not copy the bare `button_to` (decision 2 below).

## What Turbo 8.0.23 does (read, then probed in a browser)

**Read** from the vendored file (`Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`,
identical by SHA-1 to prose-swift's `origin/master:vendor/javascript/turbo.min.js`,
`992e4f59…`):

1. `FetchRequest`'s options are `credentials: "same-origin", redirect:
   "follow"` (offset ~9923), and `fetchWithTurboHeaders` adds an
   `X-Turbo-Request-Id` header to every request (~8825). That custom header
   makes the request non-simple, so a cross-origin hop needs a CORS
   preflight.
2. `FetchRequest.perform` catches the fetch's rejection, dispatches the
   cancelable `turbo:fetch-request-error`, and calls `requestErrored`
   (~10798, ~12089).
3. For a Drive form, `FormSubmission.requestErrored` sets `result =
   {success: false, error}` and calls `Navigator.formSubmissionErrored`,
   which is only `console.error(t)` (~17439, ~64907). **There is no
   fallback navigation for a form.**
4. For a Drive **visit** (a GET link), `Visit.requestErrored` records
   `networkFailure`, and `BrowserAdapter.visitRequestFailedWithStatusCode`
   answers that with `reload()`: `window.location.href` = the link's URL
   (~53375, ~55145). The GET is then repeated as a full navigation.
5. The eight stream actions are `after, append, before, prepend, remove,
   replace, update, refresh` (`StreamActions`, ~96291). **None navigates**,
   and there is no `redirect`/`visit` action in 8.0.23. A streamed
   `<template>`'s `<script>` elements are activated (`importStreamElements`,
   ~13561).
6. Turbo intercepts a form unless `data-turbo="false"` is on the form, the
   submitter, or an ancestor (`submissionIsNavigatable` /
   `elementIsNavigatable`).

**Probed** on 2026-12-15 in the desktop app's Browser pane (Chromium) with
the vendored file served from `http://localhost:8471` and a stand-in
"Stripe" on `http://127.0.0.1:8472` (another origin). The POST answered
`303 Location: http://127.0.0.1:8472/landing`. Script and log in the
session scratchpad, not committed.

| Case | Server saw | Browser result |
|---|---|---|
| Turbo form, POST → 303 off-site | POST with `Accept: text/vnd.turbo-stream.html, text/html, application/xhtml+xml` and `X-Turbo-Request-Id`; then `OPTIONS /landing` (preflight) | Stayed on the form page. Console: "blocked by CORS policy: Response to preflight request doesn't pass access control check"; `turbo:fetch-request-error` and `turbo:submit-end` with `success=false`, `TypeError: Failed to fetch` |
| Same, destination sends `Access-Control-Allow-Origin: *` on its GET | Same `OPTIONS` preflight, which fails | Same failure: the preflight, not the GET, is what fails |
| Form with `data-turbo="false"` | POST with the browser's own `Accept`, no `X-Turbo-Request-Id`; then `GET /landing` with `Sec-Fetch-Mode: navigate` | **Landed on the other origin** |
| Turbo **link**, GET → 303 off-site | GET with `X-Turbo-Request-Id`, failed preflight, then a **second** GET without it | Landed on the other origin, via `reload()`; the action ran twice |

Not probed: Safari and Firefox, and the real `checkout.stripe.com`. Both
browsers run the same fetch/CORS rules, and Stripe's Checkout page is not a
CORS endpoint, but #459's manual check (decision 6) is the real
confirmation.

## The surface

### The outcome (CumulusCore)

```swift
extension FormOutcome {
    /// Sends the browser to `url`, on another site, with a 303. Rails analogue:
    /// `redirect_to url, allow_other_host: true, status: :see_other`.
    /// Throws if `url` is not an absolute `http` or `https` URL with a host.
    public static func redirect(toExternal url: URL) throws(OffSiteRedirectRefused) -> FormOutcome
}

/// Why `FormOutcome.redirect(toExternal:)` refused a URL.
public struct OffSiteRedirectRefused: Error, Sendable, Equatable {
    public enum Reason: Sendable, Equatable { case scheme, noHost }
    public let url: URL
    public let reason: Reason
}
```

### Checkout (prose-swift, #459)

Routes as #459 sketches them. `StripeSession.url` is a `URL` (decoded from
Stripe's JSON; see Consequences for #457).

```swift
struct MembershipsController: Controller {
    func checkout(_ req: Request) async throws -> FormOutcome {
        let form = try req.form(CheckoutForm.self)
        guard let tier = try await MembershipTier.active.find(form.tierID, on: req.db),
            let priceID = tier.stripePriceID
        else { throw Abort(.notFound) }
        guard let subscriber = Current.subscriber, subscriber.isConfirmed else {
            return .redirect(to: Routes.memberships.path(), alert: "Please sign in to subscribe.")
        }
        let session = try await req.stripe.createCheckoutSession(
            price: priceID, customer: subscriber.stripeCustomerID, customerEmail: subscriber.email,
            successURL: req.publicURL(Routes.membershipsSuccess.path()) + "?session_id={CHECKOUT_SESSION_ID}",
            cancelURL: req.publicURL(Routes.memberships.path()))
        guard session.url.scheme == "https" else {  // #459's own, stricter rule
            req.logger.error("Stripe returned a non-https checkout URL")
            throw Abort(.badGateway)
        }
        return try .redirect(toExternal: session.url)
    }
}
```

(`req.publicURL` stands for whatever #459 builds from ADR 0050's public
origin; it is not this ADR's API.)

`app/views/memberships/index.html`, the "Subscribe" state:

```html
<form method="post" action={ Routes.membershipsCheckout.path() } data-turbo="false">
  { context.csrfTokenField }
  <input type="hidden" name="tierID" value={ tier.id.hexString }>
  <button class="pricing-card__cta">Subscribe</button>
</form>
```

The portal link gets `data-turbo="false"` too (decision 7).

### A request test (#482)

```swift
try await app.testing().test(
    .POST, "checkout", headers: browser.headers,
    beforeRequest: { try $0.content.encode(["tierID": "t1"], as: .urlEncodedForm) }
) { res in
    #expect(res.status == .seeOther)
    #expect(res.headers.first(name: .location) == "https://checkout.stripe.test/c/pay/cs_test_1")
}
```

## Decisions

### 1. Spelling: `redirect(toExternal: URL)`, a throwing factory, no host allow-list (question 1)

- **A distinct case taking a `URL`.** `.redirect(to:)` keeps taking only a
  `RoutePath`, so an internal redirect cannot leave the site by accident,
  and an off-site one is visible at the call site by its label.
  There is no `String` overload: a form field or query value decodes as a
  `String`, and `RoutePath` cannot hold another origin.
- **Validated at construction, by a typed throw.** `URL(string:)` accepts
  `javascript:alert(1)`, `data:…` and relative references, so the type
  alone does not keep them out. The factory throws
  `OffSiteRedirectRefused` unless `url.scheme`, compared without case, is
  `http` or `https` and `url.host` is non-empty. The check runs when the
  action builds the outcome, so the action can catch it (as #459's 502
  does), and a request test of a bad URL sees the error, not a response.
  Uncaught, it is an ordinary non-`Abort` error: a 500 through
  `ErrorPagesMiddleware`.
- **`http` is allowed.** A local stand-in for Stripe, as in the probe and in
  tests, is `http`. Production apps that need `https` only say so in the
  action, as #459 does; one Prose caller does not justify a scheme
  parameter.
- **The `Location` header is `url.absoluteString`.** It is not resolved
  against the request, and the query and fragment are kept (Stripe's
  Checkout URL carries a fragment).
- **What the type does not promise.** A `URL` can still come from input:
  `req.form` will decode a `URL` field. The guard against open redirects is
  that the app has to write `toExternal:` around a value it built, and the
  doc comment says the URL must come from the app or a server it called,
  never from the request. A host allow-list would catch more, but see the
  rejected alternatives.

*Rejected:*
- `.redirect(to: .external(url, allowedHosts: ["checkout.stripe.com"]))`.
  The allow-list copies Stripe's host into app code for a URL that already
  came from Stripe's authenticated API response, and breaks if Stripe
  serves Checkout from another host. With one caller, whose URL is never
  input, it adds a moving part and no safety.
- A `URL`-taking overload of `.redirect(to:)`. The off-site case would differ
  only by argument type, which a reader cannot see at the call site.
- An `ExternalURL` wrapper type with a failable init. It is the same check
  with one more type to learn and import. The throwing factory puts the
  check where the redirect is written.
- Refusing at `encodeResponse` time. The action could not catch it, and a
  test would see a 500, not the reason.

### 2. Under Turbo, the form must carry `data-turbo="false"`; documented, not automated (question 2)

The probe settles it: with Turbo 8.0.23 driving the form, an off-site 303
cannot reach the browser's address bar, and nothing in 8.0.23 can
navigate the page from a form response without app JavaScript. So:

- **The outcome answers every request the same way: 303 with `Location`.**
  There is no Turbo-specific answer.
- **The form opts out of Turbo:** `data-turbo="false"` on the `<form>` (or
  on its submit button). The browser then posts natively and follows the 303
  as a top-level navigation, which the probe shows landing off-site.
- **A form that opts out must include `{ context.csrfTokenField }`.** Turbo's
  `X-CSRF-Token` header is gone with Turbo (ADR 0028 decision 4), so the
  form token check (ADR 0032) reads the hidden field. Every Cumulus POST
  form already writes it; the doc comment says why it matters here.
- **The doc comment on `redirect(toExternal:)` names both rules** and the
  failure mode (button does nothing, `TypeError: Failed to fetch` in the
  console), and cites this ADR.
- **A log line catches the mistake.** When the request carries Turbo's
  stream `Accept` (`Request.acceptsTurboStream`, internal,
  `Sources/CumulusCore/TurboStreamNegotiation.swift`), which Turbo adds to
  every form it drives and a native form post never sends, the outcome
  still answers 303 and logs at `warning` level:
  `off-site redirect answered a Turbo form submission (POST /memberships/checkout); Turbo cannot follow it, add data-turbo="false" to the form`.
  The URL is not logged; Stripe's Checkout URL is a bearer link to the
  session. This costs one header check and needs no new API.

*Rejected:*
- **A 200 Turbo Stream whose `<template>` holds a `<script>` setting
  `window.location`.** 8.0.23 would run it, but it is inline script under
  any future `script-src` policy, it bypasses Turbo rather than using it, and
  it makes the outcome's answer depend on the request in a way the form
  author cannot see. More magic than it's worth.
- **A custom `visit` stream action registered in app JavaScript**
  (`Turbo.StreamActions.visit = …`). Turbo would then treat the cross-origin
  URL as not visitable and set `window.location.href`, so it would work, but
  it needs framework-owned JavaScript in every generated app for one Prose
  button. A form attribute does the same with no code.
- **Answering a Turbo request with a 4xx page carrying
  `turbo-visit-control: reload` or a meta refresh.** `reload()` reloads the
  form's page, not Stripe's, and a meta refresh inserted by Turbo's head
  merge is not reliably honored. An error status for a success is wrong.
- **Refusing a Turbo request (an error instead of the 303).** It turns a
  missing attribute into a page error for readers instead of a log line for
  the developer, and the 303 is the correct answer for any non-Turbo client.

### 3. No `notice:`/`alert:` (question 3)

The off-site page does not read Cumulus's flash. A notice written now would
show on the next page of this app the reader renders, which for checkout is
the success page or the pricing page after cancelling, out of context and
possibly much later. Prose writes none. So the factory takes no flash
parameters, and it does not touch `req.flash`: a flash the browser already
carries stays for the next page, as with `.stream` (ADR 0063 decision 4).

*Rejected:* accepting them for symmetry with `.redirect(to:)`. They would
compile and appear at the wrong time.

### 4. No JSON twin (question 4)

The premise in #482 is not quite how the twin works. `.redirect(to:)` has no
automatic `{ "url": … }` answer. Its JSON twin is opt-in, an app-built value
passed as `json:` (`FormOutcome.swift:88-94`, ADR 0063 decision 6), and
autosave (#403) is its only caller. No Prose client posts to checkout
asking for JSON. So `redirect(toExternal:)` has no `json:` overload, and a
request whose `Accept` prefers JSON gets the same 303 as any other.
If a JSON client needs it later, the overload is
`redirect(toExternal:json:)`, built the same way as the internal one.

*Rejected:* an automatic `{ "url": … }` 200 for JSON requests. It would
send a Stripe session URL, which is a bearer link, to any script that
asked, for a client that does not exist.

### 5. The outcome table

ADR 0027 decision 4's table, as amended by ADR 0063 decision 3, becomes:

| Outcome | Turbo Stream request | Other requests | JSON-preferring request |
|---|---|---|---|
| `.redirect(to:notice:alert:)` | 303 | 303 | 303, or 200 `json:` if given |
| `.redirect(toExternal:)` | 303, plus a `warning` log (decision 2) | 303 | 303 |
| `.invalid(rendered page)` | 422 page | 422 page | 422 page, or 422 `json:` if given |
| `.stream(_:orRedirect:notice:alert:)` | 200 stream | 303 | 303 |

The `FormOutcome` doc comment's table gains the row.
`FormOutcome.Kind` gains `case external(URL)`; `encodeResponse` answers it
before the JSON check, since it has no twin.

### 6. The form token check is unchanged

The check runs in the route, before the action (ADR 0032), so a POST without
a valid token gets the fixed 422 page and the action never runs, never
calls Stripe, and never redirects. This ADR adds nothing; #482 adds a test
that pins it for an action returning the new outcome.

### 7. GET redirects stay plain Vapor, and the portal link opts out of Turbo too

The portal is a GET, so it is not a `FormOutcome`: it returns
`req.redirect(to: session.url.absoluteString)`
(`vapor/Sources/Vapor/Request/Redirect.swift:36`, default `.normal`, a 303).
The probe shows a Turbo-driven GET link to an off-site 303 does land, but
only by `reload()` after a failed fetch, which **runs the action twice**:
two Stripe portal sessions per click. #459's portal link therefore also
carries `data-turbo="false"`. No framework change.

## Rails analogue and the divergence

`redirect_to url, allow_other_host: true` (Rails 7's
`raise_on_open_redirects` refuses other hosts without the flag). The
differences:

- **Off-site is a separate case, not a flag.** `.redirect(to:)` takes a
  `RoutePath` and cannot name another site; `toExternal:` takes a `URL` and
  checks its scheme and host when the outcome is built.
- **Rails accepts a `String`.** Cumulus takes a `URL`, so a raw form value
  needs a visible conversion first.
- **No flash and no JSON twin** on the off-site case.
- **Turbo is stated, not hoped.** Rails leaves `button_to` Turbo-driven and
  the redirect silently fails; Cumulus documents `data-turbo="false"` and
  logs a warning when it is missing.

## What the implementation touches (#482)

- **CumulusCore, `FormOutcome.swift` only:** `Kind.external(URL)`,
  `redirect(toExternal:)`, `OffSiteRedirectRefused`, the warning, the doc
  table row. `///` docs name the Rails analogue, the two template rules and
  this ADR. No new target, type outside CumulusCore, dependency or
  migration. CumulusTesting needs nothing: `TestBrowser.headers` and
  `.turboStreamHeaders` already cover both requests.
- **Tests, `Tests/CumulusCoreTests/OffSiteRedirectTests.swift`:**
  - a POST through a token-checked `Resource` create: 303 with `Location`
    exactly the absolute URL, query and fragment kept;
  - `http` and `HTTPS` (mixed case) accepted; `javascript:alert(1)`,
    `data:text/html,x`, `ftp://h/x`, `mailto:a@b`, a relative `URL(string: "/x")`
    and `https:///path` (no host) each throw `OffSiteRedirectRefused` with
    the right reason;
  - no token: 422 page, the action does not run (a counter stays 0), no
    `Location`;
  - `turboStreamHeaders`: still 303 with the same `Location`, and the
    warning logged (a capturing `LogHandler`, as `ErrorPagesTests` uses),
    without the URL in it;
  - `Accept: application/json`: 303;
  - an incoming flash cookie is not consumed or rewritten.
- **Named check for the implementer:** confirm a `URL` cannot put a raw CR
  or LF into `absoluteString` (Foundation percent-encodes, or `URL(string:)`
  returns `nil`), with a test that a URL built from
  `"https://h/a%0D%0ASet-Cookie:x"` is written percent-encoded. If either
  toolchain (6.4 macOS, 6.2 Linux) lets a raw control character through,
  the factory refuses it as a third `Reason`.
- **Manual check, recorded in #459's PR** (it has the real page): with Turbo
  on, the Subscribe form with `data-turbo="false"` lands on Stripe's test
  Checkout page; without the attribute the button does nothing and the
  server logs the warning. #482's own PR records the stand-in probe above,
  re-run against a scratch app's route.

## Out of scope

- A general open-redirect guard for `return_to`-style parameters: no Prose
  caller (#482's own list).
- Off-site redirects from GET actions: plain Vapor (decision 7).
- A Turbo `visit` stream action, or any framework JavaScript.
- `json:` on the off-site case (decision 4) and a scheme parameter
  (decision 1) until a caller pulls them.

## Consequences

- **#482** implements this ADR; `needs-adr` comes off. Its acceptance
  criteria stand, read as: "the JSON twin behaves as the ADR decides" = a
  JSON-preferring request gets the 303; "with Turbo on, the browser lands on
  the off-site page" = with `data-turbo="false"` on the form, per decision 2.
- **#459** (public memberships): the Subscribe form and the portal link
  carry `data-turbo="false"` and the form writes `{ context.csrfTokenField }`;
  add a criterion that a rendered pricing page's checkout form and portal
  link have the attribute (a `RenderedForm`/markup test). Its "https only,
  else 502" criterion stays app code, around `try .redirect(toExternal:)`.
- **#457** (Stripe integration design): `StripeSession.url` should be a
  `URL`, decoded from Stripe's JSON, so checkout passes it straight in.
- ADR 0027 decision 4's table is extended by decision 5; the rest of 0027
  and 0063 stands.
