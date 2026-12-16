---
title: "Core: an off-site 303 from a form action — `FormOutcome.redirect(toExternal:)` for Stripe Checkout"
labels: [complexity:medium, area:core, kind:gap, needs-adr]
depends_on: []
---
## Milestone & why now
M5, track D. Found while drafting 32 (public memberships).

Prose's checkout is a POST form. It creates a Stripe Checkout Session
and answers `redirect_to session.url, allow_other_host: true`
(`prose-rails/app/controllers/memberships_controller.rb:8-27`).

Cumulus form actions answer with `FormOutcome`. Its redirect takes only
an internal `RoutePath` (`Sources/CumulusCore/FormOutcome.swift:37,66`),
so a form action cannot send the browser to `checkout.stripe.com`. The
billing portal is a GET and can return a plain Vapor redirect. Checkout
is a POST behind the form-token check, so it needs the outcome.

Two things matter beyond the status code:
- **Turbo.** A Turbo form submission that gets a 303 to another origin
  makes `fetch` follow it cross-origin and fail on CORS. Turbo then
  falls back to a full navigation only in some versions. The ADR must
  check what the vendored Turbo 8.0.23 does (read
  `Sources/CumulusAssets/…/turbo` or prose-swift's vendored copy). If
  Turbo can't follow it, the outcome needs `data-turbo="false"` on the
  form or a Turbo-aware answer, and the API documents which.
- **Open redirects.** The destination must not come from request input.
  Stripe's URL is from Stripe's API response. The API should make
  "redirect to a URL the user typed" hard to write by accident.

## App-developer API
```swift
func checkout(_ req: Request) async throws -> FormOutcome {
    let session = try await req.stripe.createCheckoutSession(…)   // draft 30/32
    return .redirect(toExternal: session.url)                      // URL, not String
}
```
Questions the ADR (extending ADR 0027's outcome table) must answer:
1. The spelling: `redirect(toExternal: URL)`, or an allow-listed host
   (`.redirect(to: .external(url, allowedHosts: ["checkout.stripe.com"]))`)?
2. Turbo behaviour, verified in a browser against the vendored Turbo
   (see above).
3. Does `notice`/`alert` make sense off-site? The flash would show on the
   next page of this app, after the visitor returns. The recommendation
   is no flash parameters.
4. The JSON twin: when the request asks for JSON, does it answer
   `{ "url": … }` with 200, as `FormOutcome.redirect`'s JSON twin does?

## Rails analogue / deliberate divergence
`redirect_to url, allow_other_host: true`. Rails 7+ refuses other hosts
unless that flag is passed. The divergence is a distinct case that takes
a `URL` built by the app, so an off-site redirect is visible in the type,
not in a flag.

## Acceptance Criteria
- [ ] An accepted ADR (extends 0027) settles questions 1–4.
- [ ] A form action returning the new outcome answers 303 with
      `Location` equal to the given absolute URL. Request test.
- [ ] Only `http`/`https` URLs are accepted. A `javascript:` or relative
      URL is refused at construction or by a typed error. Test.
- [ ] The form-token check still runs before the action. A POST without
      a token gets 422 and no redirect. Test.
- [ ] With Turbo on, the browser lands on the off-site page. This is a
      manual check recorded in the PR, using prose-swift's checkout form
      in test mode or a stand-in page.
- [ ] The JSON twin behaves as the ADR decides. Test.
- [ ] Documented with `///`, naming the Rails analogue.

## Tests
- Request tests in `Tests/CumulusCoreTests`.
- A manual browser check.

## Out of scope
- Off-site redirects from GET actions; plain Vapor `req.redirect` covers
  them.
- A general open-redirect guard for `return_to` parameters: no Prose
  caller.
