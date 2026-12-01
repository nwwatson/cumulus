---
title: "Core: signed cookie sessions, secure tokens and flash through the render context"
labels: [complexity:high, area:core, area:view, kind:feature, needs-adr]
depends_on: [04-design-sessions-flash-auth, 10-form-decoding-and-outcomes]
---
## Milestone & why now
M2. Admin login keeps a signed `session_token` cookie. Every admin
redirect carries a flash, which Prose renders with
`layouts/shared/_flash.html.erb`, `notice`/`alert` only. Sign-in failure
uses `flash.now` on a 422 re-render. None of this exists yet.

This issue builds the framework primitives draft 04's ADR assigns to
Cumulus. The app-level `Session`/`User` models are draft 14.

## App-developer API
Per ADR 04. The placeholder:
```swift
req.cookies.signed["session_token"] = SignedCookie(value: token, httpOnly: true, sameSite: .lax)
let token: String? = req.cookies.signed["session_token"]       // nil when tampered
SecureToken.urlSafe(bytes: 32)
return .redirect(to: Routes.admin.root, notice: "Signed in successfully.")
```
```html
<!-- in a layout -->
@if let notice = context.flash.notice { <div class="flash flash--notice">{ notice }</div> }
```

## Rails analogue / deliberate divergence
`cookies.signed`, `SecureRandom.urlsafe_base64`, `flash`/`flash.now`.
The divergence: flash reaches templates through `RenderContext`, so
actions never pass it (ADR 0006).

## Acceptance Criteria
- [ ] Signed cookie round-trip:
  - a value set on one response reads back on the next request;
  - a cookie whose value or signature was altered reads as nil, not as
    an error page;
  - the signing key comes from configuration (ADR 04), and the app
    refuses to boot in production without one.
- [ ] Cookie attributes:
  - HttpOnly and SameSite=Lax are set as requested;
  - `Secure` follows ADR 04's production rule;
  - a test asserts the `Set-Cookie` header.
- [ ] `SecureToken.urlSafe(bytes:)` returns base64url text with no
      padding, of the right length, drawn from a CSPRNG.
- [ ] Token comparison used for session lookup is not short-circuiting
      if ADR 04 says compare in memory. If the lookup is by indexed
      equality in Mongo, the ADR records why timing is moot.
- [ ] Flash:
  - a redirect's `notice`/`alert` is readable via `context.flash` on
    exactly the next request, and gone on the one after;
  - `flash.now` is readable in the same response only;
  - a test covers both.
- [ ] `RenderContext` gains the members ADR 04 names, with its doc
      comment updated. No existing action or template signature
      changes; prose-swift builds unmodified.
- [ ] Bcrypt is reachable from app code as ADR 04 decides (Vapor's
      `Bcrypt`), with a test-speed cost setting documented.

## Tests
VaporTesting request tests, covering:
- cookie round-trip, tampering and attributes;
- flash lifetime across two and three requests;
- `flash.now`;
- production boot without a key.

## Out of scope
- User and Session models, and login controllers (14).
- CSRF (12), although it may store its token in this session.
- Remember-me.
- Encrypted cookies, unless ADR 04 requires them.
