# 0032 — Form tokens: the test browser, the failure page and the opt-out type

**Status:** accepted · 2026-12-06 · extends 0029 decision 7; amends 0028
decision 4 (the field's exact output); extended by 0041 decisions 3 and 4
(public pages start the token; `.skip` for one-click unsubscribe)

Issue #210. ADR 0029 settled CSRF protection: `StartFormToken`, the signed
`form_token` cookie, the check before filters and `_method`, `resetFormToken()`
and `Group(formToken: .skip)`. Planning #210 (`docs/plans/issue-210.md`) found
three things it left open, and one it pinned too tightly:

1. the CumulusTesting helper that "loads a form page, keeps its cookies and
   sends its token" had no name or signature;
2. what a failed check answers was a "known gap";
3. the type behind `.skip` had no name;
4. the hidden field lacks the `autocomplete="off"` Rails gives it.

## The Prose need (M2)

Prose turns forgery protection off in tests
(`config/environments/test.rb`: `allow_forgery_protection = false`), so its
admin tests post straight at the controller:

```ruby
post admin_posts_path, params: { post: { title: "New Test Post" } }
```

ADR 0029 keeps the check on in Cumulus's tests. #218's port of
`test/controllers/admin/posts_controller_test.rb`, and the tests
`cumulus g auth` (#212) generates, need a short way to act like a browser:
load the page, keep its cookies, send its token. Every M2 form also needs a
defined answer for a forged or stale submit.

## The surface

```swift
// Tests/AppTests/AdminPostsTests.swift (#218)
import CumulusTesting
import Testing
import VaporTesting

@Test func createMakesADraft() async throws {
    try await withApp { app in
        var browser = TestBrowser()
        try await app.testing().test(.GET, "admin/posts/new", headers: browser.headers) { res in
            browser.absorb(res.headers, body: res.body)  // Set-Cookie + <meta name="csrf-token">
        }
        try await app.testing().test(
            .POST, "admin/posts", headers: browser.headers,
            beforeRequest: { try $0.content.encode(["post[title]": "New"], as: .urlEncodedForm) }
        ) { res in
            #expect(res.status == .seeOther)
            browser.absorb(res.headers, body: res.body)
        }
    }
}
```

```swift
// config/routes.swift
Group(formToken: .skip) {                       // FormTokenCheck.skip
    Post("webhooks/stripe", to: StripeWebhooks.receive)
}
```

*(ADR 0041 decision 4 adds a second use: the one-click unsubscribe resource.)*

*(ADR 0044 builds `Post`, spelled `Post("webhooks/stripe", StripeWebhooks.receive)`,
with no `to:`. It boots only inside `Group(formToken: .skip)`.)*

## Decisions

### 1. `TestBrowser`: a cookie jar and a token, built on Vapor alone

```swift
public struct TestBrowser: Sendable {
    public init()
    public private(set) var cookies: [String: String]
    public private(set) var formToken: String?
    public mutating func absorb(_ headers: HTTPHeaders, body: ByteBuffer)
    public var headers: HTTPHeaders   // Cookie, plus X-CSRF-Token once a token is known
}
```

- `absorb` applies every `Set-Cookie` header (a `Max-Age=0` cookie is dropped)
  and, when the body holds `<meta name="csrf-token" content="…">`, reads the
  token from it, decoding the character references Cumulus writes (`&amp;`,
  `&lt;`, `&gt;`, `&quot;`, `&#39;`). A page without the tag leaves the
  previous token. This reads the one string ADR 0028 decision 4 pins; it is
  not an HTML scanner.
- **The token comes from the page, never from the cookie.** A layout that
  forgets `{ context.csrfMetaTags }`, or a `Rendered` that doesn't pass the
  token, fails the test as it would fail in a browser.
- **It sends no requests.** Driving `app.testing()` would need `VaporTesting`,
  which imports `Testing`, and `CumulusFixtures` (a plain library) links
  CumulusTesting. The test passes `browser.headers` and calls `absorb`; the
  `afterResponse` capture is the shape `SignedCookiesTests`' `CookieJar`
  already compiles under Swift 6 strict concurrency. It works the same with
  `app.testing(method: .running(port: 0))`.
- **Split with #211.** `TestBrowser` covers the header path, which is what
  Turbo and Prose's `request.js` use. A form *field* comes from #211's
  `RenderedForm` (`form["authenticity_token"]`). Neither reads what the other
  reads.
- CumulusTesting gains a dependency on the `Vapor` product, which the package
  already depends on, so no new package. #211 adds CumulusCore as ADR 0028
  decision 2 says.
- **Name check (ADR 0024):** no `TestBrowser` type exists in Vapor,
  VaporTesting, Testing, MongoKitten or Cumulus.
- **Timing:** it lands in #210 for Cumulus's own tests. Apps reach it when
  #211 publishes the CumulusTesting product; #218 already waits on #211.

### 2. A failed check answers a fixed 422 HTML page

Replaces ADR 0029's known gap ("a failed CSRF check returns Vapor's JSON
error").

- The check returns the response itself and throws nothing, so Vapor's
  `ErrorMiddleware` and its JSON body never take part.
- Status 422, `Content-Type: text/html; charset=utf-8`. The body is one fixed
  document with nothing from the request in it: the title
  `The change you wanted was rejected (422)`, an `<h1>` reading
  `The change you wanted was rejected.`, and the paragraph
  `This form has expired, or was opened before you signed in or out. Go back, reload the page and try again.`
  It links no stylesheet and no script.
- No `Accept` negotiation. No cookie set, no flash written. A `.warning` log
  line records the method and path, never the token or the cookie.
- **Without Turbo** the browser shows the page.
- **With Turbo** (read from vendored Turbo 8.0.23's source, not run in a
  browser): a 4xx HTML answer is rendered only if its tracked elements match
  the current page. A Cumulus layout tracks its stylesheet and importmap
  (`data-turbo-track="reload"`) and this page tracks nothing, so Turbo reloads
  the form page with a full GET. The reloaded form carries the current token
  and the next submit works. What was typed is lost and no message explains
  the reload; Rails with a static `public/422.html` does the same. An app
  whose layout tracks nothing sees the page in place.
- Rails analogue: `protect_from_forgery with: :exception` and
  `public/422.html`, which Prose ships.

### 3. `FormTokenCheck` has one case

```swift
public enum FormTokenCheck: Sendable, Hashable { case skip }
// Group(before: …, formToken: FormTokenCheck? = nil) { … }
```

There is no "on" case, so an inner group cannot turn the check back on. ADR
0029's rule becomes unwritable rather than checked.

### 4. The hidden field gains `autocomplete="off"`

`context.csrfTokenField` renders
`<input type="hidden" name="authenticity_token" value="…" autocomplete="off">`.
This changes the exact output in ADR 0028 decision 4. Rails adds the attribute
because Firefox restores hidden values when a page is reloaded; here a
restored token from before `resetFormToken()` would fail the check after
sign-in or sign-out.

## Rails analogue and the divergence

| Rails | Cumulus | Why it differs |
|---|---|---|
| `ActionDispatch::IntegrationTest` keeps cookies across requests implicitly | `TestBrowser` held by the test, passed and fed by hand | No runtime hook into VaporTesting; keeping `Testing` out of CumulusTesting |
| `protect_from_forgery with: :exception` → `public/422.html` | the check returns the fixed page | Same page, without an exception round trip through JSON middleware |
| `skip_forgery_protection`, undone by `protect_from_forgery` | `FormTokenCheck.skip`, no undo | An enum with no "on" case makes undoing a compile error |
| `allow_forgery_protection = false` in tests | checks on in tests (ADR 0029) | Unchanged; `TestBrowser` is the cost |

## Rejected

- **The helper sends requests** (`browser.get(app, …)`). Shorter tests, but it
  pulls `Testing` into CumulusFixtures, which is not a test target.
- **The helper reads the token from the signed cookie.** Simpler, but it skips
  the rendered page, so a missing `csrfMetaTags` never fails a test. More
  magic than it's worth.
- **A flash alert on failure.** A cross-site page could plant a message in the
  victim's browser.
- **Redirect back on failure.** The only "back" is the `Referer`, which the
  attacker controls.
- **JSON for `Accept: application/json`.** No M2 caller needs it; Prose's
  autosave (M3) decides then.
- **`checksFormToken: Bool = true`.** `true` on an inner group would look
  meaningful and could not be honoured.

## Consequences

- #210 implements all four decisions; its plan's "proposed decision" is now
  this record.
- #211 must not add a second token reader; `RenderedForm` reads fields only.
- #212's generated tests and #218's port tests use `TestBrowser`.
- Not probed: Turbo's reload in a real browser. The #219 demo checks it.
- Not decided here: the `cumulus new` layout gaining `{ context.csrfMetaTags }`
  and `cumulus routes` showing the opt-out. Both are follow-ups for #212/#213.
  *(Both shipped: the layout in #212, the routes marker in ADR 0033 decision 7.
  ADR 0041 decision 3 then put public pages behind `StartFormToken`; #302 pins
  that with `TestBrowser` and pins the marker for a `Resource`.)*
