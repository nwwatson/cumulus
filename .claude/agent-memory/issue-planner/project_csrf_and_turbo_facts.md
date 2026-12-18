---
name: cumulus-csrf-and-turbo-facts
description: Facts read or probed while planning #210 (CSRF form token) — what vendored Turbo 8.0.23 does with a failed form response (JSON shows nothing; an HTML 4xx without the page's tracked elements triggers a full reload, not a render), how Turbo finds the token, swift-crypto's constant-time Digest ==, the Group variadic+optional-parameter probe, CumulusTesting's "free of Testing" constraint, and how to handle an issue whose ADR leaves one API undesigned
metadata:
  type: project
---

Planning #210, 2026-12-05 (master 340ce4d). Turbo facts are **read from the minified vendored file**
`Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`, never run in a browser.

- **Turbo, failed form submission (4xx/5xx).** `formSubmissionFailedWithResponse` awaits
  `responseHTML`, which is `undefined` unless Content-Type matches
  `/^(?:text\/([^\s;,]+\b)?html|application\/xhtml\+xml)\b/` — so Vapor's JSON `ErrorMiddleware`
  body shows nothing. With HTML: 5xx → `view.renderError` (replaces head+body, no checks); 4xx →
  `view.renderPage`, whose `shouldRender` is `isVisitable && trackedElementsAreIdentical`. A page
  that lacks the current page's `data-turbo-track="reload"` elements (stylesheet link, the
  importmap script `ImportmapTags` emits) is NOT rendered: Turbo calls `pageInvalidated` →
  `reload()` → `window.location.href = current location`, a full GET of the page the form was on.
  Any framework-owned bare HTML error page therefore reloads rather than shows under Turbo.
- **Turbo's token lookup:** `getCookieValue(getMetaContent("csrf-param")) || getMetaContent("csrf-token")`,
  header `X-CSRF-Token`, only when the request is not GET. `getCookieValue` does
  `document.cookie…find(c => c.startsWith(name))`, so it cannot see `HttpOnly` cookies — every
  `req.signedCookies` cookie is invisible to it.
- **Minified JS:** `grep -oE ".{0,200}pat.{0,400}"` fails here (ugrep "exceeds complexity limits");
  slice with a python `str.find` loop instead.
- **Constant-time compare:** swift-crypto's `safeCompare` is internal, but `Digest ==`
  (`Sources/Crypto/Digests/Digest.swift:86`) calls it. Comparing `SHA256.hash` of both sides is a
  constant-time, length-hiding compare with no hand-rolled loop.
- **Probed on 6.4.2 macOS and 6.2.4 `swift:6.2-noble`, stand-in types, warnings as errors:**
  `init(before: any P..., formToken: E? = nil, @Builder body:)` accepts `G { }`, `G(before: A()) { }`,
  `G(formToken: .skip) { }`, `G(before: A(), formToken: .skip) { }`; `.skip` resolves through the
  Optional. A one-case enum taken as Optional makes "turn it back on" unwritable.
- **`CumulusTesting` is deliberately free of `Testing`** (TestDatabase doc comment) because
  `CumulusFixtures`, a non-test library, links it; `VaporTesting` imports `Testing`. Any helper
  that drives `app.testing()` from CumulusTesting collides with that. It is in no product until #211.
- **Blast radius of a default-on write check:** existing suites send write requests through
  per-file helpers (`send`/`post` in MethodOverrideTests, `postUsers` in FormRequestTests), so the
  edit count is ~10 sites, not one per test. `FormObjectIDTests` uses plain `app.post` (outside the
  Cumulus table). `RouteLog`/`withAdminRoutes` (CRUDRoutesTests) and `CookieJar`/`withCookieApp`
  (SignedCookiesTests) are internal and reusable across CumulusCoreTests.
- **Wrap point for anything that must run before `_method`, param parsing and filters:** the
  `application.on(...)` loop in `routes(_:)` (`Cumulus+Routes.swift`); hidden `_method` routes are
  ordinary `PendingRoute`s with `listed == false`, so a per-route flag there covers them.
  A `Group` can flag "its" routes by index range over `registrar.routes` — no registrar state.
- **Prose ships `public/422.html`** and has no `skip_forgery_protection`; `csrf_meta_tags` is in
  four layouts including the public one.

**Process:** the caller asked that an API the ADR names but does not spell (ADR 0029's CumulusTesting
helper) be flagged in ADR Coverage and NOT designed in the plan. The shape that worked: step 1 = a
new extends-record through `/design-api`, the plan lists the facts that design must respect, every
other step is independent of the spelling, and Risks names the split fallback. A decision the ADR
explicitly defers to the issue ("#210 must look at this") gets a concrete proposal in the plan plus
the record it lands in.

**Outcome (2026-12-06):** ADR 0032 accepted the proposal unchanged and settled the helper as
`TestBrowser` (CumulusTesting, Vapor-only, `absorb(_:body:)` + `headers`, token read from the
`csrf-token` meta tag, sends no requests), `FormTokenCheck: Sendable, Hashable { case skip }`, and
`autocomplete="off"` on the hidden field (amends ADR 0028 d4). Consequence worth remembering: a
page-reading test helper means suites without a form page need one — a plain `app.get` route that
runs `StartFormToken().before(req)` and encodes a `Rendered` keeps `routeTable` pins unchanged.
`RenderedForm` (#211) reads fields only; no second token reader.

**Why:** the Turbo reload behaviour inverts the obvious answer ("return HTML and Turbo shows it"),
and it applies to every future framework error page (404/500 HTML, M3+).

**How to apply:** cite for #212/#216–#218 (forms under the check), any HTML error-page design, M3
autosave (JSON clients get the HTML 422), M4 Turbo Streams. Related:
[[cumulus-cookie-and-secrets-facts]], [[cumulus-form-decoding-facts]],
[[cumulus-swift62-existential-hang]], [[cumulus-hotwire-vendoring-and-docker-facts]].

**Public form tokens (#302, ADR 0041, probed 2026-12-09 on macOS 6.4, master b907cc8):**
- The framework already did everything ADR 0041 decisions 3-4 promise; #302 was tests, doc
  comments, README and ADR pointer notes. An issue labelled `complexity:high` before its ADR
  landed can shrink to medium once the ADR says "no new API": run the ADR-shaped probe first.
- Probe recipe: `git archive HEAD` into the scratchpad, one `ZZProbe*Tests.swift` in
  `Tests/CumulusFixturesTests` with its own `RouteDefinition` (boot with `secrets.configure()` +
  `routes(_:)`, not `CumulusFixtures.configure`), cold `swift build --build-tests` about 4 min.
  A foreground `swift test --filter` blocks on SwiftPM's build lock, which is how to wait for a
  background build. The fixture's compiled `FeedsNotes`/`SitemapsNotes`/`RobotsIndex` can be
  routed from a test file, so cookie tests need no change to the fixture's pinned table/layout.
- Observed: first public GET sets exactly `form_token=…; Path=/; HttpOnly; SameSite=Lax`;
  feeds set nothing even when sent the cookie; no-token POST is 422 with no `Set-Cookie`; the
  framework never reads `Origin`. A cookie-less POST under `Group(formToken: .skip)` inside a
  `StartFormToken` group runs the action AND gets a `form_token` Set-Cookie (filters still run);
  any `.redirect(notice:)` 303 also carries a `flash` cookie. Pin cookie lists on GETs and 422s only.
- ADR 0041's `Resource(show:, create:)` sample is not valid Swift (name is the first argument;
  `create:` precedes `show:`).
- **Gap for #308:** `Resource`/`Resources` write actions must return `FormOutcome` (303 or 422
  only, ADR 0027 d4) and there is no `Post(...)` route value, so ADR 0041 d4's "POST renders the
  done page" has no spelling. Planned as a follow-up `needs-adr` issue, not designed in #302.
- "Amend ADR X in this PR" means appended italic pointer notes (`*(ADR N decision K: …)*`,
  precedents ADR 0029 line 256 and ADR 0026 line 269). Check `git log -- docs/adr/X` first: the
  new ADR's own PR may already have added some. If the older ADR has no contradicted sentence
  (ADR 0032 here), say so in the plan and add forward pointers only.

**Turbo Stream responses (#394, ADR 0063, planned 2026-12-15 on master d779901):**
- Read from the vendored 8.0.23 file: `FormSubmission.prepareRequest` prepends
  `text/vnd.turbo-stream.html` to `Accept` for every non-GET (or `data-turbo-stream`);
  `StreamObserver.inspectFetchResponse` takes any response whose content type starts with that
  string, at any status, and `preventDefault`s the form's own handling.
- `HTTPMediaType ==` (Vapor) ignores parameters and treats `*` as a wildcard, so
  `contentType == .turboStream` does not pin the charset and must not be the Accept test. Pin the
  raw header string; match Accept on type/subtype by hand.
- `PublicTypeNameTests` pins CumulusTesting's public names as a literal list in two places; any
  new public type there edits both. CumulusView/Core names are scanned with no list.
- The fixture app is a library and cannot be served: a "verify by hand in the fixture app"
  criterion means a scratch `cumulus new --path` app or prose-swift, and a plan should say what
  the PR writes when no browser is available.
- An issue's `vendor/README.md` is `Sources/cumulus/AppTemplate/vendor/README.md`; editing it is a
  generator change (extra CLI test run), so check whether the criterion is already met first.
- Probed on 6.4.2 and 6.2.4 with stand-in types: passing a `Rendered<Page>` to a variadic
  `TurboStream...` parameter says `cannot convert value of type 'Rendered<Page>' to expected
  argument type 'TurboStream'`; a `RandomAccessCollection` with a labelled-tuple `Element` is
  `Sendable` and supports `map(\.action)`.
- `CumulusCoreTests` has module-level `CommentsController`/`LovesController`
  (NestedRoutesTests.swift); new test files there need private or distinct names.
- An issue labelled `complexity:high` before its design ADR can come out medium once the ADR
  cuts scope (same pattern as #302); list each ADR-vs-criteria disagreement in a table.

**Adding a `TurboStream` action (#568, planned 2026-12-17):**
- ADR 0063 decision 1 pre-authorises `remove`, `prepend`, `update`, `before`, `after` as "one
  more case": no ADR, no `/design-api`. `refresh`, custom actions and a `dom_id` helper are out.
- `FormOutcome.stream` and `Streams.broadcast` only loop over `TurboStream.render`; a new action
  touches `TurboStream.swift` plus the `RenderedTurboStreams` scanner, which hard-codes the
  `"><template>` shape and does not validate action names.
- Vendored Turbo 8.0.23 `remove` never reads the `<template>` and is a no-op for a missing
  target; turbo-rails writes it with no `<template>` child.
- Docs that list the available actions: the `TurboStream` type comment and
  `.claude/skills/cumulus-conventions/SKILL.md` (the "Only `TurboStream.append…`" sentence).
- CumulusQueueTests does not link CumulusView (text broadcasts only); broadcast tests with
  templates go in CumulusCoreTests/BroadcastsTests.
