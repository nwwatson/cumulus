---
title: "Design: sessions, flash and auth primitives — what the framework owns vs what `cumulus g auth` generates"
labels: [complexity:high, area:core, area:cli, kind:api-design, needs-adr]
depends_on: [01-design-odm-writes, 02-design-form-requests-and-responses]
---
## Milestone & why now
M2. The admin requires a signed-in user. PRD §4.7 sets the line: auth
is generated into the app (Rails 8 style), and the framework supplies
primitives only: a secure session store, token generation and
`req.identity`. Nothing exists yet. There is no session middleware, no
cookie store and no identity, and bcrypt is unreferenced (Vapor ships
`Bcrypt`). ADR 0010 §5 leaves open "whether M2 also needs a Vapor
`middleware:` argument (sessions)".

What Prose actually does (`concerns/authentication.rb`,
`models/session.rb`, `models/user/authenticatable.rb`):
- **The cookie:** `cookies.signed.permanent[:session_token]`, HttpOnly,
  SameSite=Lax, with no explicit `secure` flag.
- **Sessions in the database:** each session is a row with a random
  32-byte token, `expires_at` 14 days out, IP and user agent. Every
  request runs `resume_session`. An expired session is destroyed and
  its cookie deleted.
- **`Current`:** `Current.session` and `Current.user` are set per request.
- **Flash:** only `notice` and `alert`, delivered on the next request.
- **Login checks:** `require_authentication` redirects to setup when
  there are no users, or to login with the alert "Please sign in to
  continue."
- **No login rate limiting, no password reset, passkeys optional.**

## App-developer API
A sketch to confirm or replace:
```swift
// Framework (CumulusCore)
app.cumulus.sessions = .cookie(secret: Environment.require("SECRET_KEY_BASE"))  // signed; encrypted? decide
req.cookies.signed["session_token"] = .init(value: token, httpOnly: true, sameSite: .lax, secure: app.environment == .production)
let token = SecureToken.urlSafe(bytes: 32)
req.flash.notice = "Signed in successfully."        // read by the next render via RenderContext
@RequestLocal var currentUser: User?                  // existing RequestLocal (ADR 0010) carries identity

// Generated into the app by `cumulus g auth` (draft 14)
struct Authenticate: BeforeFilter { … resume session, set Current.user … }
struct RequireAuthentication: BeforeFilter { … throw Abort.redirect(to: Routes.adminSession.new) … }
```

Questions the ADR must answer:
1. **Cookie session store.**
   - Is it Vapor's `SessionsMiddleware` with a Mongo-backed
     `SessionDriver`, or Prose's design (only a signed token cookie,
     with the session as an app model)?
   - Is signing enough, or is encryption needed too?
   - Where does the key come from? `SECRET_KEY_BASE` versus a new
     variable. Generated apps must not boot in production without one.
2. **Flash.**
   - How it is stored (session or its own cookie).
   - How it reaches `RenderContext` without changing action signatures
     (ADR 0006).
   - Whether it supports `flash.now` for a 422 re-render.
3. **Identity.** Which part is the framework's (`req.identity`, a
   protocol?) and which is the generated app's (`Current.user`), given
   PRD §4.7 "generated, not hidden".
4. **Token generation and password hashing:**
   - `SecureToken` sourced from `SystemRandomNumberGenerator` or
     Vapor's `[UInt8].random`.
   - Bcrypt via Vapor's `Bcrypt`, which is not a new dependency.
   - The cost factor, and how tests keep it fast.
5. **The `cumulus g auth` file list.** Which files it emits, which of
   Prose's behaviours it reproduces (setup-when-no-users, expiry,
   sign-out), and which it fences out (rate limiting, password reset,
   passkeys).
6. **Production cookie flags.** Whether `Secure` is forced in
   production when TLS terminates at the host (Dockerfile: "TLS is the
   host's").

## Rails analogue / deliberate divergence
The Rails 8 `bin/rails generate authentication`, `cookies.signed`,
`flash`/`flash.now`, `has_secure_password` and `Current` attributes. The
expected divergence is that `Current` is TaskLocal-backed
(`@RequestLocal`, ADR 0010), not thread-local.

## Acceptance Criteria
- [ ] ADR `docs/adr/00NN-sessions-flash-auth.md` is accepted and answers
      all six questions above, each with a rejected alternative.
- [ ] The ADR lists the threat model it covers: session fixation, cookie
      tampering, token guessing, timing-safe comparison and CSRF. CSRF
      is cross-referenced to draft 03 rather than solved twice.
- [ ] The ADR names every Prose auth behaviour as ported or fenced, with
      the milestone it is fenced to.
- [ ] `needs-adr` is removed from drafts 11, 12 and 14 once accepted.

## Tests
None. This is a design issue.

## Out of scope
- Subscriber magic-link sessions (M3).
- Passkeys and API tokens (M5).
- Password reset: Prose has none.
- Login rate limiting: Prose has none on the admin. Record it as a
  known gap, not a feature.
