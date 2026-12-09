---
title: "Core: form tokens on public forms and whatever the public-session ADR asks of the framework"
labels: [complexity:high, area:core, area:view, kind:feature]
depends_on: [03-design-public-sessions-and-signed-tokens]
---
## Milestone & why now
M3. The subscribe form sits in the layout of every public page
(`prose-rails/app/views/subscriptions/_form.html.erb`), and email
preferences is a public form too. ADR 0029 starts the `form_token`
cookie only where a filter asks and says "M3's public forms must decide
where their token starts". Today a POST from a public page that never
ran `StartFormToken` is refused. The ADR from draft 03 (questions 3–5)
picks the answer; this issue builds the framework part of it.

## App-developer API
One of these, as the ADR decides:
```swift
// (a) public pages start a token like admin pages do
Group(before: StartFormToken()) { …public routes… }

// (b) a named opt-out with its own defence
Group(formToken: .skip) { Resources(SubscriptionsController.self, only: [.create]) }

// (c) something new, e.g. a token fetched when the form is first focused
```

## Rails analogue / deliberate divergence
`protect_from_forgery` with a session cookie set on any page that
renders `csrf_meta_tags`. Divergence (ADR 0029): the token cookie is not
a session and is only started on request.

## Acceptance Criteria
- [ ] A visitor's first public GET sets exactly the cookies the ADR
      says it should (possibly none); test `publicPageCookies` asserts
      the `Set-Cookie` list.
- [ ] A subscribe POST from a page loaded in `TestBrowser` succeeds; the
      same POST with no prior GET is accepted or refused as the ADR
      says; a cross-site POST (no token, foreign `Origin`) has the
      outcome the ADR's threat table promises; tests for each.
- [ ] Routes under `Group(formToken: .skip)` accept a POST with no
      cookie at all (the one-click unsubscribe shape), and
      `cumulus routes` marks them (ADR 0032 follow-up already shipped;
      a test pins it for a `Resource`).
- [ ] If the ADR adds framework API for resuming a second identity kind
      or for cookie lifetime (question 5 and 6), it exists with `///`
      docs and tests; if it adds none, this criterion is struck with the
      ADR section cited.
- [ ] `cumulus new`'s layout and README match the decision, and
      `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
      passes.
- [ ] ADR 0029's and ADR 0032's affected sentences are amended in the
      same PR.

## Tests
`CumulusFixturesTests` through `TestBrowser`; unit tests for any new
type.

## Out of scope
- Rate limiting. CAPTCHA. Page caching itself (M4) — only what the
  token decision leaves cacheable.
