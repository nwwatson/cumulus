# 0029 — Sessions, flash and auth: small framework tools, generated app code

**Status:** accepted · 2026-12-02 · extends 0006, 0010, 0026, 0027 and 0028;
amends PRD §4.3 and §4.7

Issue #202. M2's goal is to publish a post through the Swift admin. That needs
Prose's first-user setup, sign-in, sign-out and flash messages. #209, #210 and
#212 build this.

## The surface

```swift
// app/config/configure.swift, before routes
try app.cumulus.secrets.configure()        // SECRET_KEY_BASE

// app/config/routes.swift
Group(before: StartFormToken()) {
    adminSetup
    adminSession
    Group(before: RequireAuthentication()) { adminRoot; adminPosts }
}
```

```swift
// Admin.SessionsController
func create(_ req: Request) async throws -> FormOutcome {
    let login = try req.form(Login.self)
    guard let user = try await User.authenticate(login, on: req) else {
        return .invalid(render(AdminSessionsNew(), alert: "Invalid email or password."))
    }
    try await startSession(user, req)
    return .redirect(to: Routes.adminRoot.path(), notice: "Signed in successfully.")
}
```

```swift
// Generated app code
enum Current {
    static let session = RequestLocal<Session>()
    static let user = RequestLocal<User>()
}

func startSession(_ user: User, _ req: Request) async throws {
    var session = Session(userID: user.id, request: req)
    try await session.create(on: req.db)
    req.signedCookies.set("session_token", session.token, expires: session.expiresAt)
    req.resetFormToken()
}

struct RequireAuthentication: BeforeFilter {
    func before(_ req: Request) async throws {
        guard let (session, user) = try await Session.resume(req) else {
            guard try await User.where().exists(on: req.db) else {
                throw Abort.redirect(to: Routes.adminSetup.newPath())
            }
            req.flash.alert = "Please sign in to continue."
            throw Abort.redirect(to: Routes.adminSession.newPath())
        }
        Current.session.value = session
        Current.user.value = user
    }
}
```

```html
@if let notice = context.flash.notice { <p>{ notice }</p> }
@if let alert = context.flash.alert { <p>{ alert }</p> }
```

`adminSetup`, `Session.resume`, `User.authenticate` and the `Session`
initializer are app code. The samples have not been compiled.

## Decisions

### 1. The session is an app model, found by a signed cookie

- `session_token` holds a random token. The `sessions` collection holds the
  rest. `token` has a unique index.
- Cookies are **signed, not encrypted**. A user may read their own token.
- The signature is HMAC-SHA256 over the cookie's name and value. A value can't
  be moved to a cookie with another name. A bad signature reads as nil.
- `SECRET_KEY_BASE` must be at least 32 bytes. HKDF derives a key for each use.
- Every environment except development and testing refuses to boot without it,
  as with `MONGO_URL`. Those two use a fixed, public key.
- `App assets build` is exempt, through ADR 0018's check. Docker runs it with
  no secrets.
- If any route isn't GET and `configure()` was not called, `routes(_:)` throws.
- Changing the key signs everyone out. There is no key rotation.

*Rejected:* Vapor's `SessionsMiddleware` with a Mongo driver. It would be a
second session store beside Prose's.

### 2. Flash is its own signed cookie

- It holds `notice` and `alert`, the only two Prose uses.
- `req.flash` and `FormOutcome.redirect` write it. `Rendered` fills
  `context.flash`, so no action signature changes.
- The next rendered page shows it and deletes it. Redirects and assets in
  between leave it alone.
- `render(page, notice:, alert:)` shows a message on that page only, like
  `flash.now`. A failed form uses `alert:`. This replaces the `alert` prop in
  ADRs 0027 and 0028.
- **Cookies are written outside `ErrorMiddleware`.** Inside it, a thrown
  redirect loses them (probed). `configure()` installs the middleware at
  `.beginning`.
- A page fetched early by the browser can use up a message. Rails has the same
  limit.

*Rejected:* storing flash on the session. Signed-out visitors need it too.

### 3. Identity belongs to the app

`Current.user` and `Current.session` are generated. The framework has no user
type. PRD §4.7's `req.identity` and `Authenticatable` are dropped.

`Current.user` is set only inside `RequireAuthentication`. Reading it on a
public page traps. No M2 public page needs it.

*Rejected:* a framework identity protocol. It is more magic than it's worth
for one user type.

### 4. Tokens and passwords

- `SecureToken.urlSafe(bytes: 32)` uses `SystemRandomNumberGenerator`, and gives
  43 base64url characters with no padding.
- Passwords use Vapor's `req.password.async`, which runs off the event loop.
  Bcrypt cost is 12, and 4 in tests. There is no new dependency.
- **Over 72 bytes is a validation error.** Bcrypt ignores the rest (probed).
  Rails rejects it too.
- An unknown email still runs one password check against a dummy digest of the
  same cost. Response time then doesn't reveal which emails exist. Prose
  doesn't do this.

*Rejected:* a Cumulus password type. Vapor already has one.

### 5. What `cumulus g auth` creates

| Kind | Files |
|---|---|
| Models | `User`, `Session`, `Current` |
| Filter | `RequireAuthentication`, with `startSession` and `endSession` |
| Controllers | `Admin.SessionsController`, `Admin.SetupController` |
| Views | sign-in, setup, auth layout, error box |
| Tests | request tests, and a round-trip test for each form |

- It **prints** the lines to add for routes, models and config. It edits no
  existing file.
- `User` has `displayName`. Prose keeps the name on `Identity`, so #216 changes
  the port to use its existing `Identity`. The port will differ from the
  generated code there.
- The session cookie expires with its record, after 14 days. Prose's cookie
  lasts 20 years, though its session also ends at 14 days.

*Rejected:* editing the routes file. Swift source has no safe place to insert
lines automatically.

### 6. Secure cookies

`Secure` is on everywhere except development and testing. It never depends on
the request, because TLS ends at the host and forwarded headers can be faked.
Every framework cookie is also `HttpOnly`, `SameSite=Lax` and `Path=/`.

Signing in over plain HTTP in production will not work.

*Rejected:* reading `X-Forwarded-Proto`.

### 7. CSRF tokens start only where forms are

- `StartFormToken` creates a signed `form_token` cookie with a random value, if
  there isn't one. Public routes outside it give visitors no cookie.
- `Rendered` passes that value to `RenderContext(csrfToken:)` (ADR 0028). With
  no cookie, both CSRF members are empty.
- **Every non-GET route in the Cumulus table is checked,** before filters run.
  HEAD and OPTIONS are not checked. Routes added with plain `app.post` are not
  checked either.
- The token comes from `authenticity_token` in a URL-encoded body, or from
  `X-CSRF-Token`. It must match the cookie. The comparison takes constant time.
- A failure is a 422, and the action does not run.
- `resetFormToken()` replaces the value at sign-in and sign-out. Forms open in
  other tabs then fail, until reloaded.
- `Group(formToken: .skip)` opts out, for webhooks. The default is on.
- Checks stay on in tests. CumulusTesting gains a helper that loads a form page,
  keeps its cookies and sends its token.

*Rejected:* a token on every page. It gives every public visitor a cookie and
makes page caching harder. M3's public forms must decide where their token
starts.

## Threats

| Threat | Answer |
|---|---|
| Session fixation | Sign-in always makes a new session token and form token. |
| Cookie tampering | HMAC signature, bound to the cookie's name. |
| Token guessing | 32 random bytes. |
| Timing | Signatures and form tokens compare in constant time. Session lookup is by index. Its timing gives no useful help against a 32-byte random token inside a signed cookie. |
| CSRF | Decision 7, with the fields from ADR 0028. |
| Finding valid emails | Dummy password check. |

**Known gaps:**

- no sign-in rate limit;
- two setup requests at the same moment can both create an admin;
- a hostile sibling subdomain could plant its own valid form-token cookie;
- behind a proxy, the stored IP address is the proxy's.

Prose also has the first two.

## Prose's behaviour

| Behaviour | Result |
|---|---|
| Signed cookie, random token, 14-day session | ported |
| IP address, and user agent cut to 500 characters | ported |
| Expired session deleted | ported; Prose's active-only lookup hides expired rows, so its delete never runs |
| Setup when there are no users; first user is admin | ported |
| Sign-in and setup pages redirect when not needed | ported |
| Sign-in required alert; sign-out | ported |
| Password rules; email trimmed and lowercased | ported |
| Resuming the session on public pages | fenced to M3 |
| Magic-link sessions | fenced to M3 |
| Passkeys, API tokens, `require_admin` sections | fenced to M5 |
| Password reset, rate limiting | not in Prose; no milestone |

## Evidence

Probe, 2026-12-02: Vapor 4.122.1, Swift 6.4.2, macOS, strict warnings, stand-in
code in a copy of this repo.

- A thrown redirect kept both cookies with the middleware outside
  `ErrorMiddleware`, and none with it inside.
- Signing: a round trip with quotes and accents worked. A changed value, a
  different cookie name and junk all read as nil.
- The token could be read from a form body before the action decoded it.
- Bcrypt hash plus verify took 0.58 s at cost 12 and 0.003 s at cost 4, in a
  debug build. A different 73rd byte still verified.
- **Not probed:** Linux, browsers, Mongo, `_method`, the boot checks, and the
  samples above.

## Rails analogue and the divergence

`bin/rails generate authentication`, `cookies.signed`, `flash`,
`has_secure_password`, `protect_from_forgery` and `Current`. The differences:

- `Current` is typed and lasts one request. Reading an unset value traps.
- A filter redirects by throwing.
- Each cookie does one job. Rails keeps many values in one encrypted cookie.
- CSRF tokens start on chosen routes, not on every page.

## Consequences

- **#209:** secrets, signed cookies, `SecureToken`, flash and
  `render(notice:alert:)`. Its "exactly the next request" becomes "the next
  rendered page". Bcrypt needs no wrapper.
- **#210:** `StartFormToken`, the check, `resetFormToken`, the opt-out and the
  test helper.
- **#212:** the generator. ADR 0026 leaves it to design where the plain
  password is kept before hashing.
- **#216:** replaces `displayName` with the port's `Identity`.
- `needs-adr` comes off #209, #210 and #212.
- **CumulusCore, CumulusView, CumulusTesting and the CLI.** No new dependencies.
  Apps that use it gain `users` and `sessions`, with unique indexes on `email`
  and `token`.
