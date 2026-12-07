# Issue #210: Core: CSRF protection — `form_token` cookie, `context.csrfTokenField`, verification on non-GET

Planned against `master` at 340ce4d (#209 and #16 merged), then amended on
2026-12-06 to match the accepted ADR 0032
(`docs/adr/0032-form-token-test-browser-and-failure-page.md`, PR #239).
Every fact marked "probed" or "read" below was checked in the planning run;
the implementer does not need to repeat it unless a step says so.

## Understanding

Add Rails-style forgery protection to every non-GET route in the Cumulus
route table, using the design settled by ADR 0029 decision 7, ADR 0028
decision 4 and ADR 0032:

- A signed `form_token` cookie holds one random token per browser session.
  The `StartFormToken` before filter creates it on the routes it wraps, and
  nowhere else.
- `Rendered` hands the cookie's value to `RenderContext(csrfToken:)`, which
  fills two `SafeHTML` members: `csrfTokenField` and `csrfMetaTags`.
- Every POST, PATCH, PUT and DELETE route registered through
  `app.cumulus.routes(_:)` is checked before `_method` is read, before the
  param is parsed and before any filter runs. The submitted token comes from
  the `authenticity_token` field of a URL-encoded body or from the
  `X-CSRF-Token` header, and must equal the cookie's value.
- `req.resetFormToken()` replaces the token. `Group(formToken: .skip)` opts
  routes out.
- `TestBrowser`, in CumulusTesting, lets a test keep a page's cookies and
  send its token, because checks stay on in tests (ADR 0032 decision 1).
- A failed check answers a fixed 422 HTML page (ADR 0032 decision 2). That
  is the issue's last criterion, "decide what a failed check shows under
  Turbo": the decision is made and recorded, and this issue implements it.

Every app-facing API here is covered by an accepted ADR. Nothing is left to
design.

Interpretations this plan is written against:

1. **"Either carrier passes."** A request passes when the field *or* the
   header equals the cookie's token, as Rails'
   `any_authenticity_token_valid?` does. A wrong field with a right header
   passes. ADR 0029 says "from `authenticity_token` … or from
   `X-CSRF-Token`", which reads the same way.
2. **"No token" includes "no cookie".** A request with no `form_token`
   cookie and no submitted token is a 422. Two missing values never compare
   equal, and neither do two empty strings.
3. **HEAD and OPTIONS are unchecked by construction.** The check wraps the
   handler of each non-GET *route*. Vapor serves HEAD from the GET route, and
   the Cumulus table has no OPTIONS route. No runtime method test is needed.
4. **"No cookie's name begins with `authenticity_token`"** is about the
   cookies the framework itself sets (`form_token`, `flash`, with and without
   `__Host-`). Turbo reads `document.cookie`, which cannot see an `HttpOnly`
   cookie, and every `req.signedCookies` cookie is `HttpOnly`. So no guard on
   app-chosen cookie names is planned.
5. **"The test asserts the model was not written"** is taken literally: one
   real-MongoDB test writes the fixture's `Note` model from a `create`
   action. The other request tests use the in-memory `RouteLog` the routing
   suites already use.

## Milestone

**M2** (PRD §5: "write and publish a post through the Swift admin").

The Prose need: the admin's forms change data under a cookie session. Prose
relies on Rails 8.1's default `protect_from_forgery with: :exception`
(`ApplicationController` has no `skip_forgery_protection`), and uses every
part of it:

- `csrf_meta_tags` in `app/views/layouts/admin.html.erb:7`,
  `admin_auth.html.erb:7`, `application.html.erb:22` and
  `editor/_head.html.erb:5`;
- `app/javascript/lib/request.js`, which reads `meta[name='csrf-token']`
  and sends `X-CSRF-Token` on every `fetch`;
- the hidden `authenticity_token` field `form_with` writes into the sign-in,
  setup and post forms;
- `public/422.html` ("The change you wanted was rejected."), which is what
  a production Prose shows for `InvalidAuthenticityToken`.

#212 (`cumulus g auth`), #216, #217 and #218 are blocked on this.

## ADR Coverage

**Covered by accepted ADRs** (implement as written, do not redesign):

| API | ADR |
|---|---|
| `context.csrfTokenField`, `context.csrfMetaTags`, both `SafeHTML`, empty with no token, token escaped | 0028 decision 4 |
| `RenderContext.init(csrfToken: String? = nil)` | 0028 decision 4 |
| Field name `authenticity_token`; header `X-CSRF-Token`; meta names `csrf-param` and `csrf-token` | 0028 decision 4, 0029 decision 7 |
| `StartFormToken` (a `BeforeFilter`), the signed `form_token` cookie, no expiry | 0029 decision 7 |
| The check: every non-GET route in the table, before filters and before `_method`; 422; constant-time; plain `app.post` routes unchecked | 0029 decision 7 |
| `req.resetFormToken()` | 0029 decision 7 and its `startSession` / `endSession` samples |
| `Group(formToken: .skip)`, default on, combines with `before:`, inner groups cannot turn it back on | 0029 decision 7 |
| `StartFormToken` throws when `secrets.configure()` was not called | 0029 decision 1 |
| Checks stay on in tests | 0029 decision 7 |

**Covered by ADR 0032** (accepted 2026-12-06; it extends 0029 decision 7
and amends 0028 decision 4). The first version of this plan listed these as
gaps; all three are now closed, plus one change to the field's output:

| API | ADR 0032 |
|---|---|
| `TestBrowser` in CumulusTesting: `init()`, `cookies`, `formToken`, `absorb(_:body:)`, `headers`. Built on Vapor alone, sends no requests, reads the token from `<meta name="csrf-token">` and never from the cookie | decision 1 |
| A failed check returns a fixed 422 HTML page itself; no `Accept` negotiation, no cookie, no flash, a `.warning` log line | decision 2 |
| `public enum FormTokenCheck: Sendable, Hashable { case skip }`, taken as `formToken: FormTokenCheck? = nil` | decision 3 |
| `csrfTokenField` renders `<input type="hidden" name="authenticity_token" value="…" autocomplete="off">` | decision 4 |

What a failed check shows under Turbo is ADR 0032 decision 2, and is not
restated here: without Turbo the browser shows the page; with Turbo and a
layout that tracks its assets, the form page reloads silently with a fresh
token. There is no flash message. The implementer builds exactly that
record.

## Files to Touch

Source:

- `Sources/CumulusView/RenderContext.swift` — add `csrfTokenField` and
  `csrfMetaTags` as `public let` `SafeHTML`; add `csrfToken: String? = nil`
  to `init`; update the growth-policy comment, which says "#210 adds".
- `Sources/CumulusCore/Security/FormToken.swift` — new, internal: the cookie,
  field and header names; reading the submitted token; the constant-time
  comparison; the wrapper that guards a route handler; the 422 response.
- `Sources/CumulusCore/Security/StartFormToken.swift` — new, public
  `StartFormToken: BeforeFilter` and `Request.resetFormToken()`.
- `Sources/CumulusCore/Security/SecretsError.swift` — add
  `notConfigured(feature: String)`, thrown by `StartFormToken`; widen the
  type's doc comment, which today says the error is only a boot refusal.
- `Sources/CumulusCore/Routing/Group.swift` — add public `FormTokenCheck`
  and the `formToken:` parameter; mark the group's routes as unchecked.
- `Sources/CumulusCore/Routing/RouteDefinition.swift` — `PendingRoute` gains
  `checksFormToken = true`, beside `listed`.
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — `routes(_:)` wraps
  the handler of every non-GET route whose `checksFormToken` is true; doc
  comment says so.
- `Sources/CumulusCore/Rendered.swift` — pass the cookie's token into the
  render context.
- `Sources/CumulusCore/Assets/Application+Assets.swift` —
  `renderContext(for:flash:)` gains `csrfToken: String? = nil` and passes it
  to all three `RenderContext(...)` calls in it.
- `Sources/CumulusCore/Routing/MethodOverride.swift` — doc comment only: the
  form-token check runs before the pick.
- `Sources/CumulusCore/Security/SignedCookies.swift` — doc comment only: the
  name `form_token` is taken, as `flash` is.
- `Sources/CumulusCore/Security/Secrets.swift` — doc comment only:
  `configure()` also turns on form tokens.
- `Sources/CumulusTesting/TestBrowser.swift` — new: public `TestBrowser`,
  exactly ADR 0032 decision 1's surface. It imports `Vapor` only.
- `Package.swift` — `CumulusTesting` gains
  `.product(name: "Vapor", package: "vapor")` (the package already depends
  on it; `CumulusCore` is #211's to add). `CumulusCoreTests` gains
  `"CumulusTesting"`, so its suites can use `TestBrowser`.

Tests:

- `Tests/CumulusViewTests/RenderContextTests.swift` — the two members.
- `Tests/CumulusCoreTests/TestBrowserTests.swift` — new: `TestBrowser`'s
  unit tests (CumulusTesting has no test target of its own).
- `Tests/CumulusCoreTests/FormTokenTests.swift` — new: the request suite.
- `Tests/CumulusCoreTests/FormTokenTestSupport.swift` — new: a token page
  and a function that returns a `TestBrowser` that has loaded it, for suites
  that are not about tokens.
- `Tests/CumulusCoreTests/MethodOverrideTests.swift`,
  `CRUDRoutesTests.swift`, `FormRequestTests.swift`,
  `FormOutcomeTests.swift`, `FilterRedirectTests.swift`,
  `FlashTests.swift` — every non-GET request they send gains the token
  headers (see Test Strategy; about ten edit sites, because most go through
  a per-file `send` / `post` / `postUsers` helper).
- `Tests/CumulusCoreTests/SecretsTests.swift` — the new `SecretsError` case's
  description.
- `Tests/CumulusFixturesTests/FormTokenIntegrationTests.swift` — new: the
  real-MongoDB "model was not written" test, driven by `TestBrowser`.

Docs:

- `.claude/skills/cumulus-conventions/SKILL.md` — drop "(lands with #210)"
  at line 183; add the CSRF bullets to "Sessions, cookies and flash".
- `docs/PRD.md` — drop "(lands with #210)" at line 124.
- `docs/issues/m2/README.md` — tick #210 and correct its stale title
  ("per-session token").

## Order of Operations

0. `git fetch` and branch from an `origin/master` that contains ADR 0032
   (PR #239, branch `design-210-form-token-adr`); if #239 is not merged yet,
   branch from it. Confirm `docs/plans/issue-210.md` is still this plan
   (another run may have written to it).
1. **`TestBrowser`** (ADR 0032 decision 1), with `TestBrowserTests`. It
   needs nothing else in this plan, and every later test step uses it.
   - Add the `Vapor` product to `CumulusTesting` and `CumulusTesting` to
     `CumulusCoreTests` in `Package.swift`.
   - `absorb(_:body:)` applies every `Set-Cookie` header (name up to the
     first `=`, value up to the first `;`; a `Max-Age=0` cookie is dropped),
     as the test-local `CookieJar` in `SignedCookiesTests.swift:13` does.
     When the body contains `<meta name="csrf-token" content="…">` it stores
     the content, decoding `&amp;`, `&lt;`, `&gt;`, `&quot;` and `&#39;`. A
     body without the tag leaves the previous token.
   - `headers` is one `Cookie` header (cookies sorted by name, joined with
     `; `), plus `X-CSRF-Token` once a token is known; empty when there is
     neither.
   - It sends no requests and does not import `VaporTesting` or `Testing`.
     `TestDatabase`'s "kept free of `Testing`" comment stays true.
2. **`RenderContext`.** `csrfToken == nil` or `""` gives two empty members.
   Otherwise, with the token escaped through `HTMLBuffer.escape(_:)`:
   - `csrfTokenField`:
     `<input type="hidden" name="authenticity_token" value="…" autocomplete="off">`
     (ADR 0032 decision 4's exact text, which replaces ADR 0028's);
   - `csrfMetaTags`: `<meta name="csrf-param" content="authenticity_token">`,
     a newline, then `<meta name="csrf-token" content="…">`.
   Add the `RenderContextTests` cases. Verify: `swift test --filter
   RenderContextTests`.
3. **`FormToken` internals**, with unit tests for the comparison and for
   reading the submitted token:
   - Names: cookie `form_token`, field `authenticity_token`, header
     `X-CSRF-Token`.
   - Submitted tokens: the header's value, and the field's value only when
     `req.hasURLEncodedForm` is true and the body decodes (the way
     `MethodOverride.choice` reads `_method`). An unreadable body means "no
     field"; it is not a 400 here.
   - The cookie's token is `req.signedCookies.incoming("form_token")`: the
     verified value the browser sent, never a pending write.
   - Comparison: compare `SHA256.hash(data:)` of each side with `==`.
     `SHA256.Digest`'s `==` is swift-crypto's constant-time `safeCompare`
     (`.build/checkouts/swift-crypto/Sources/Crypto/Digests/Digest.swift:86`),
     and hashing hides the length. Never compare the strings or their bytes
     with `==`. A missing or empty value on either side is a mismatch before
     any comparison. Say why in a comment.
4. **`StartFormToken` and `resetFormToken()`.**
   - `StartFormToken.before`: when `secrets.state` is not `.ready`, throw
     `SecretsError.notConfigured(feature: "StartFormToken")`. It is not an
     `AbortError`, so `ErrorMiddleware` answers 500. Otherwise, when
     `incoming("form_token")` is nil (missing, or a signature that does not
     verify), call `req.signedCookies.set("form_token",
     SecureToken.urlSafe(bytes: 32))` with no `expires`. When a valid cookie
     arrived, do nothing: no `Set-Cookie`.
   - `resetFormToken()`: always sets a fresh token. The last `set` in a
     request wins, so it overrides `StartFormToken`'s.
   - `SignedCookiesMiddleware` already writes pending cookies and already
     gives them `HttpOnly`, `SameSite=Lax`, `Path=/`, and `Secure` plus
     `__Host-` outside development and testing. It needs no change.
5. **`Rendered`.** Pass `request.signedCookies["form_token"]` (the subscript
   answers a pending `set` first, so a page rendered in the request that
   created or reset the token shows the new one) through
   `renderContext(for:flash:csrfToken:)`. `RenderedXML` and `RenderedText`
   pass nothing.
6. **The check.**
   - `PendingRoute.checksFormToken = true`.
   - In `routes(_:)`, register
     `route.method != .GET && route.checksFormToken ? FormToken.guarding(route.handler) : route.handler`.
     This is outside the route's own handler, so it runs before
     `MethodOverride.handler` reads `_method`, before `RouteHandler.member`
     parses the param, and before the filters. It covers the hidden POST
     routes too, because they are `PendingRoute`s with `listed == false`.
   - On failure the wrapper returns ADR 0032 decision 2's response and
     throws nothing: status 422, `Content-Type: text/html; charset=utf-8`,
     and one fixed document with the title
     `The change you wanted was rejected (422)`, an `<h1>` reading
     `The change you wanted was rejected.` and the paragraph
     `This form has expired, or was opened before you signed in or out. Go back, reload the page and try again.`
     No stylesheet, no script, nothing from the request. It sets no cookie
     and writes no flash. It logs one `.warning` with the method and path,
     never the token or the cookie. On success it calls the wrapped handler.
7. **`Group(formToken:)`.**
   - `public enum FormTokenCheck: Sendable, Hashable { case skip }` (ADR
     0032 decision 3). There is no "on" case.
   - `init(before filters: any BeforeFilter..., formToken: FormTokenCheck? = nil, @RouteBuilder body:)`.
     Probed with stand-in types on Swift 6.4.2 (macOS) and 6.2.4
     (`swift:6.2-noble`), warnings as errors: `Group { }`,
     `Group(before: A()) { }`, `Group(before: A(), A()) { }`,
     `Group(formToken: .skip) { }` and
     `Group(before: A(), formToken: .skip) { }` all compile, and `.skip`
     resolves through the optional.
   - `collect(into:)`: note `registrar.routes.count` before collecting the
     body; afterwards, when `formToken == .skip`, set
     `checksFormToken = false` on every route from that index to the end.
     Inner groups fall inside the range, so they are skipped with no extra
     state, and nothing can set the flag back to true. Routes collected
     after the group are untouched.
8. **Existing suites.** Add `FormTokenTestSupport.swift` and send a
   `TestBrowser`'s headers with every non-GET request the six listed suites
   send (see Test Strategy for how they get a token page). Run the whole of
   `CumulusCoreTests`. Do steps 6 and 8 in one commit: step 6 alone turns
   those suites red.
9. **`FormTokenTests`** (the request suite; see Test Strategy).
10. **`FormTokenIntegrationTests`** in `CumulusFixturesTests`.
11. **Docs:** the doc comments listed under Files to Touch, `SKILL.md`,
    `PRD.md`, and the ledger tick.
12. **Gates.**
    - `bin/check`; state the result in the PR body.
    - Linux: build the whole test tree and run `CumulusCoreTests`,
      `CumulusViewTests` and `CumulusFixturesTests` in a named
      `swift:6.2-noble` container, from a `git archive` of the tree (not
      `tar` of the working directory), under a `timeout`. A hang with no
      diagnostic is the known 6.2.4 fault described under Risks.
    - `PublicTypeNameTests` passes for `StartFormToken`, `FormTokenCheck`
      and `TestBrowser`. Also run ADR 0023's "cannot find type" probe on
      each; ADR 0032 records a name check for `TestBrowser`, and a grep of
      `.build/checkouts` in the planning run found no type named
      `StartFormToken`, `FormTokenCheck` or `FormToken`, which is weaker
      evidence than the probe.
    - The CLI generator does not change, so
      `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` is not
      required.

## Test Strategy

All Swift Testing. No template-compiler behaviour changes, so **no golden
changes**: `{ context.csrfTokenField }` is an ordinary `SafeHTML`
interpolation, which `codegen-escaping-by-type` already pins. The issue asks
for "golden or render tests"; these are render tests.

**`RenderContextTests` (CumulusViewTests), new cases:**

- `csrfTokenField` equals the exact string
  `<input type="hidden" name="authenticity_token" value="tok" autocomplete="off">`
  for the token `tok`. This pins `autocomplete="off"` (ADR 0032 decision 4).
- `csrfMetaTags` equals the exact two-tag string, with `csrf-param`'s
  content `authenticity_token`.
- A token of `a"<&'b` appears escaped in both, and the raw text does not.
- `RenderContext()`, `RenderContext(csrfToken: nil)` and
  `RenderContext(csrfToken: "")` all give `SafeHTML(trusted: "")` for both.

**`TestBrowserTests` (CumulusCoreTests), suite "TestBrowser".** Pure unit
tests on `HTTPHeaders` and `ByteBuffer` values, no app:

- A new browser has no cookies, no token and empty `headers`.
- `absorb` stores each `Set-Cookie`; a second value for a name replaces the
  first; `Max-Age=0` removes it; a value containing `=` is kept whole.
- `headers` carries exactly one `Cookie` header, names sorted.
- The token is read from the meta tag, and `X-CSRF-Token` appears only then.
  A content of `a&quot;&lt;&amp;&#39;&gt;b` reads back as `a"<&'>b`.
- A body without the tag keeps the previous token; a body with a new tag
  replaces it.
- Round trip with the framework's own output: absorbing
  `RenderContext(csrfToken: t).csrfMetaTags.value` gives `formToken == t`,
  for a token containing each escaped character. This is the test that
  fails if step 2's output and `TestBrowser`'s reader drift apart.

**`FormTokenTests` (CumulusCoreTests), suite "Form token".** One private
route table: a form page (with both `csrfMetaTags` and `csrfTokenField`) and
write routes inside `Group(before: StartFormToken())`, a page outside it, a
filtered group, and skipped groups. Actions append to the existing
`RouteLog` so "did not run" is observable. Boot with `withCookieApp`. A
`TestBrowser` loads the form page and supplies the headers; a field-carrier
case puts `browser.formToken` in the body and sends only the browser's
`Cookie` header. Cases that need a forged or damaged cookie build their
headers by hand.

- *Issuing.* GET of the form page with no cookie sets exactly
  `form_token=<signed>; Path=/; HttpOnly; SameSite=Lax` (pin the whole
  attribute tail: no `Expires`, no `Max-Age`); the signed value verifies to a
  43-character token; the page's field and meta tag carry that token, and
  the field ends `autocomplete="off">`. A
  second GET with the cookie sets no `form_token` cookie and renders the
  same token. A tampered cookie is replaced.
- *Outside `StartFormToken`.* GET with no cookie: no `Set-Cookie` header at
  all, and both members empty. GET with a valid cookie: the token is
  rendered (ADR 0029's known gap, pinned so a change is deliberate).
- *The check,* parameterised over POST, PATCH, PUT and DELETE, and over both
  carriers (field, header). 422 with an empty log for: no cookie and no
  token; cookie and no token; token and no cookie; a wrong token; an empty
  header; a token that belongs to another `form_token` cookie; an unsigned
  cookie holding the raw token; a cookie whose signature has its **final**
  character changed, and one whose value half has (a first-character flip
  proves nothing about base64 aliases). Success with the action logged for:
  a valid field; a valid header; a wrong field with a valid header; a valid
  field with a wrong header.
- *Before `_method`.* POST with `_method=delete` and no token: 422, nothing
  logged. POST with `_method=bogus`: 422 with no token, 400 with one. POST
  to a path that has no `create` (the hidden route): 422 with no token, 404
  with one. An unreadable body: 422 with no header token, `FormError`'s 400
  with one.
- *Before filters.* A write route inside `Group(before: Note("A"))`: with no
  token the log is empty (the filter did not run); with one, the filter then
  the action.
- *Safe methods.* GET and HEAD of the form page with a wrong `X-CSRF-Token`
  are 200. OPTIONS is never 422 (pin the status Vapor gives).
- *Reset.* An action that calls `req.resetFormToken()` answers with a new
  `form_token` cookie. With the new cookie, the old token is 422 and the new
  one passes. A page rendered in the resetting request shows the new token.
- *Secrets not configured.* A GET-only table without `configure()`: the
  route inside `StartFormToken` is a 500 with no `Set-Cookie`, and calling
  the filter directly throws `SecretsError.notConfigured(feature:
  "StartFormToken")`.
- *Skip.* With no token: a route in `Group(formToken: .skip)` runs; a route
  in a `Group(before:)` nested inside it runs, and its filter ran; a route
  in `Group(before: Note("A"), formToken: .skip)` runs after its filter. A
  checked group declared **after** a skipped one is still 422. That last
  case is the one a leaking range would break.
- *Plain Vapor routes.* `app.post("raw")` with no token is not 422.
- *The failure response.* Status 422; `Content-Type` is
  `text/html; charset=utf-8`; the body equals the pinned document; no
  `Set-Cookie`; one warning is logged (`LogRecorder`) and it contains
  neither the token nor the cookie value.
- *Cookie names.* The wire names of `form_token` and `flash`, with and
  without `__Host-`, do not begin with `authenticity_token`; neither does
  any `Set-Cookie` name the flows above produced. In the production
  environment the cookie is
  `__Host-form_token=…; Path=/; Secure; HttpOnly; SameSite=Lax` and a
  request carrying it with its token passes.
- *Comparison,* as a unit test: equal values match; values differing in the
  first byte, the last byte, in length, and by being a prefix do not; an
  empty value never matches, including against another empty value.
  Constant time itself cannot be asserted by a test. The proof is the code
  comment naming swift-crypto's `safeCompare`, and review.

Before opening the PR, run three mutants against `--filter FormTokenTests`
and name the failing test for each in the PR body: the wrapper removed from
`routes(_:)`; the missing-value guard removed (so nil equals nil); the skip
range extended to the end of the table.

**Existing suites change, and that is not a regression.** They send write
requests to Cumulus routes with no token, which this issue makes a 422 by
design. They now send a real token through `TestBrowser` (decided; not
`Group(formToken: .skip)`, which would take every existing write-route test
off the default path).

`TestBrowser` reads its token from a rendered page, and these suites'
tables have no form page. `FormTokenTestSupport.swift` supplies one without
touching their tables:

- `addFormTokenPage(to app:)` registers a **plain Vapor** GET route (so it
  adds no row to `app.cumulus.routeTable`, which `CRUDRoutesTests` and
  `RouteTableCommandTests` pin exactly). Its handler runs
  `StartFormToken().before(req)` and then encodes a `Rendered` page whose
  template writes `context.csrfMetaTags`. The cookie and the token are the
  real ones.
- `formTokenBrowser(_ tester:)` GETs that page and returns the `TestBrowser`
  that absorbed it. It takes the tester the test already uses, so a
  `.running(port: 0)` test primes through its one running tester.

Call `addFormTokenPage` from the shared boot helpers (`withAdminRoutes` in
`CRUDRoutesTests.swift`, which `MethodOverrideTests`, `FormRequestTests` and
`FilterRedirectTests` also use; `withFlashApp`'s `setup`; `FormOutcomeTests`'
own configure closures). Send `browser.headers` at: `MethodOverrideTests`
(`send`, `post`, and its direct `.test` calls), `CRUDRoutesTests`,
`FormRequestTests` (`postUsers` and the PATCH/PUT cases),
`FormOutcomeTests`, `FilterRedirectTests` and `FlashTests` (the
`POST /entries` case; absorb the flash response into the same browser so
there is one `Cookie` header). Their assertions do not change. The token
goes in the header, so no request body changes either.

`RouteTableCommandTests` and `SecretsTests` only register write routes and
need no token. `FormObjectIDTests` uses plain `app.post`, which is unchecked.
`CumulusFixtures`, the `cumulus new` template and prose-swift are GET-only.

**`FormTokenIntegrationTests` (CumulusFixturesTests), real MongoDB**, gated
with `.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
TestDatabase.isReachable() }`. Its own private route table and controller in
the test file; the fixture app does not grow. The `create` action writes a
`Note` with a title unique to the test run.

- POST with no token: 422, and `Note.where(\.title == title).exists(on:)` is
  false.
- The positive control, without which the first case cannot fail: a
  `TestBrowser` absorbs the form page, the POST carries `browser.headers`,
  the answer is the 303, and `exists` is true.
- Clean up by deleting that one document. Never `deleteAll` on the shared
  `notes` collection.

No mocked driver anywhere. No generator test, because no generator changes.

## Non-Goals

- **Per-form tokens, per-page masking, Origin-header checks, CORS.** Out of
  scope in the issue; the first two are ADR 0029's recorded gaps.
- **Publishing `CumulusTesting` as a product, `RenderedForm`, or narrowing
  `TestDatabase` to `package`.** All #211.
- **Changing the `cumulus new` template.** Its layout does not gain
  `{ context.csrfMetaTags }` here. ADR 0032 leaves it as a follow-up for
  #212/#213.
- **Growing `CumulusFixtures`.** No form page, write route or layout edit
  there. `FixtureTemplateTests` pins its output byte for byte.
- **Showing the opt-out in `cumulus routes` / `RouteEntry`.** ADR 0032
  leaves it as a follow-up for #212/#213.
- **Refusing app cookie names that begin with `authenticity_token`.** See
  Understanding, point 4.
- **A flash alert, a redirect or a JSON body on a failed check, an
  app-supplied 422 page, or HTML error pages in general.** ADR 0032 rejected
  the first three; under Turbo the reload is silent, by decision.
- **A `TestBrowser` that sends requests, imports `VaporTesting`, or reads
  the token from the cookie or from the hidden field.** ADR 0032 rejected
  each. Reading a form's fields is #211's `RenderedForm`.
- **Splitting `TestBrowser` into a follow-up issue.** It lands here.
- **An "on" case for `FormTokenCheck`,** or any other attribute on the
  hidden field beyond `autocomplete="off"`.
- **A token on every page, or `StartFormToken` installed by default.**
  ADR 0029 rejected both.
- **Checking routes added with plain `app.post`**, and **reading the token
  from a multipart body** (M5).
- **Merging the `some` and `any` route initializers,** or any other change to
  a route value's public signature besides `Group`'s new parameter.
- **Editing ADR 0028, 0029 or 0032.** 0032 already answers the stale lines
  in the first two.
- **A `Group(middleware:)` argument.** ADR 0029 decision 7 rules it out.

## Risks

- **The Turbo reload was read from the vendored source, not run in a
  browser** (ADR 0032 says so; the #219 demo checks it). Nothing in this
  issue's tests can show it. If the demo disagrees, that is a new record,
  not a change here.
- **`TestBrowser`'s reader and `csrfMetaTags`' writer must agree byte for
  byte** (attribute order, double quotes, the five character references).
  The round-trip case in `TestBrowserTests` is the guard; write it first.
- **`var browser` is mutated inside VaporTesting's `afterResponse`
  closure.** ADR 0032 notes that `CookieJar` already compiles in that shape
  under strict concurrency; copy `FlashTests`' usage if a capture diagnostic
  appears.
- **The token page in `FormTokenTestSupport.swift` builds a `Rendered` by
  hand** (its memberwise initializer is internal, reached through
  `@testable import CumulusCore`). Return it as a concrete type; see the
  next risk.
- **Swift 6.2.4 hangs with no diagnostic** when an action returning
  `some AsyncResponseEncodable` over a file-private type is passed to a
  parameter typed `-> any AsyncResponseEncodable` (`Resources`, `Resource`;
  #194, #208). The new test files put templates and controllers in one
  file. Either register page actions with `Get` or `Root`, which have `some`
  overloads, or declare the action's return type concretely
  (`Rendered<FormPage>`). macOS does not show the fault; only the container
  build in step 12 does.
- **Step 6 breaks six suites at once.** Land it with step 8.
- **`response.cookies` is a dictionary** that rewrites every `Set-Cookie`
  when assigned. Tests read `response.headers[.setCookie]` and match by name
  prefix, as `FlashTests` does.
- **`Cookie` header merging.** Two separate `Cookie` headers on one request
  are not reliably both read. `TestBrowser.headers` produces one; a test
  that also holds a `CookieJar` must absorb into the browser instead of
  merging two header sets.
- **The check decodes the body a second time** (then `_method`, then
  `req.form`). ADR 0029's probe showed the body can be read before the
  action decodes it; the cost is three decodes of at most 1 MB.
- **An unauthenticated POST still buffers up to 1 MB** before the check
  runs, because Vapor collects the body before any handler. Existing
  behaviour (ADR 0027), unchanged.
- **Adding a case to `SecretsError`** breaks any exhaustive `switch` over it.
  None exists in this repo or in prose-swift.
- **`StartFormToken` on a request whose cookie fails to verify** issues a new
  token, so a browser holding a cookie signed with a rotated key recovers on
  the next form page. A POST from the stale page is one 422 first.

## Complexity Assessment

**high** — the code is small (three new source files, about eight edited), but it is
security-critical ordering inside the router, it changes the default for
every write route and so touches six existing suites, it adds a public test
helper those suites must then be moved onto, and it needs a Linux container
run for a compiler fault that has no error message.

## Amendment (2026-12-06, after review of PR #240)

The review approved with no blocking findings. Three small items go into a
build re-run on the same branch. Each is test or doc only; no behaviour changes.

1. **Pin which duplicate wins.** In `FormTokenTests`, add one row each
   that pins today's measured behaviour, so a Vapor upgrade that changes it
   fails loudly: two `authenticity_token` fields (the last counts), two
   `X-CSRF-Token` headers (the first counts), two `form_token` cookies (the
   last counts). Name the test so it reads as a pin of Vapor's behaviour,
   not a security property.
2. **Skipped group's hidden `_method` POST.** Extend the skip coverage: in a
   `Group(formToken: .skip)` holding a `Resources`/`Resource` with update and
   destroy, a tokenless `POST /…/:id` with `_method=patch` and with
   `_method=delete` reaches the action (it currently answers 303).
3. **Doc nit.** `StartFormToken`'s doc comment says it also sets the cookie
   on HEAD (a HEAD is served by the GET route).

Done when `bin/check` passes and each new test fails when its pinned
behaviour is reverted or mutated.
