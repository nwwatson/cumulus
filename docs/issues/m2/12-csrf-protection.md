---
title: "Core: CSRF protection — per-session token, `context.csrfTokenField`, verification on non-GET"
labels: [complexity:high, area:core, area:view, kind:feature, needs-adr]
depends_on: [03-design-form-builder, 04-design-sessions-flash-auth, 11-sessions-and-flash]
---
## Milestone & why now
M2. The admin's forms change data under a cookie session, which is the
textbook CSRF target. Prose relies on Rails 8.1's default
`protect_from_forgery with: :exception`:
- every form embeds the token;
- layouts emit `csrf_meta_tags`;
- JS sends `X-CSRF-Token` (`app/javascript/lib/request.js`);
- Turbo reads the meta tag for `data-turbo-method` links.

`RenderContext` already fences `csrfTokenField` as an M2 member.

## App-developer API
Per ADRs 03 and 04. The placeholder:
```html
<head>{ context.csrfMetaTags }</head>
<form method="post" action={ … }>{ context.csrfTokenField } … </form>
```
```swift
app.cumulus.csrf = .enabled       // default on in generated apps; off in tests per ADR
```

## Rails analogue / deliberate divergence
`protect_from_forgery`, `csrf_meta_tags`, `form_authenticity_token` and
`authenticity_token` hidden fields. No divergence intended.

## Acceptance Criteria
- [ ] A POST, PATCH, PUT or DELETE without a valid token, from either
      the form field or the `X-CSRF-Token` header, is rejected with 422
      (Rails' `InvalidAuthenticityToken` status) and does not run the
      action. The test asserts the model was not written.
- [ ] GET and HEAD are never checked.
- [ ] A token from one session is rejected in another session.
- [ ] `context.csrfTokenField` renders a hidden input, and
      `context.csrfMetaTags` renders `csrf-param`/`csrf-token` meta tags
      in the names Turbo reads. Golden or render tests pin both.
- [ ] Token comparison is constant-time.
- [ ] Routes can opt out explicitly, as ADR 04 decides (for future
      webhooks). The default is on, and the generated app template
      enables it.
- [ ] How tests drive forms without a browser (a helper that fetches a
      token, or a test-environment switch) is decided in the ADR and
      used by draft 20's tests.

## Tests
- **VaporTesting request tests:** missing, wrong, cross-session and
  valid tokens, both header and field, plus the GET bypass.
- **Render test:** the two context members.

## Out of scope
- Per-form tokens.
- Origin-header checking, unless the ADR adds it.
- CORS.
