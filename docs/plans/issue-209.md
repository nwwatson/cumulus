# Issue #209: Core: signed cookie sessions, secure tokens and flash through the render context

Planned against `origin/master` 0b8c0a8 (Vapor 4.122.1, swift-crypto 4.5.2,
Swift 6.4.2 macOS). Everything marked **probed** was run on that tree on
2026-12-04 in a throwaway test file that has since been deleted. Nothing here
was run on Linux.

## Understanding

Build the framework half of ADR 0029 (accepted): a secrets boot step, signed
cookies, `SecureToken`, and flash that reaches templates through
`RenderContext`. The app's `User`/`Session` models, sign-in controllers and
`cumulus g auth` are #212. CSRF (`StartFormToken`, `form_token`) is #210.

The title says "sessions", but ADR 0029 decision 1 makes the session an app
model. #209 ships no session type. The criterion "Session lookup is by
index" is a property of #212's `sessions.token` unique index; nothing in
this issue can implement or test it. The PR body says so.

Eight details are not fixed by ADR 0029 or the issue. Each is small, each has
one recommended answer, and the plan is written against those answers. They
are listed here so the reviewer can object before code exists.

1. **Reading a signed cookie.** The ADR and issue show `set` and `delete`
   only, but `Session.resume` (app code, #212) must read. Plan:
   `req.signedCookies["session_token"]`, a get-only subscript returning
   `String?`. It mirrors Vapor's `req.cookies["x"]` and Rails'
   `cookies.signed[:x]`. This is the only app-facing spelling the ADR does
   not show; record it in the PR body.
2. **Reads see this request's writes.** After `set("a", "1")`,
   `signedCookies["a"]` is `"1"` in the same request; after `delete`, nil.
   Rails' cookie jar does the same, and #210 needs it (`StartFormToken`
   creates the token, then `Rendered` reads it in the same request).
3. **Wire format.** `base64url(value) + "." + base64url(mac)`, no padding.
   The MAC is HMAC-SHA256 over the UTF-8 bytes of `<name as sent>=<value>`.
   Base64url keeps quotes, accents and `;` out of the header. The ADR fixes
   the MAC input but not the encoding.
4. **The flash cookie is named `flash`** (`__Host-flash` where `Secure` is
   on). Its value is JSON with `notice` and `alert`. An app that calls
   `req.signedCookies.set("flash", …)` itself will collide; the doc comment
   says the name is taken.
5. **Development and testing never read `SECRET_KEY_BASE`.** ADR: "Those two
   use a fixed, public key." Rails' local environments ignore the variable
   too. A set value is not an error there; it is unused.
6. **`App assets build` counts as configured.** ADR 0029 exempts it from the
   key requirement. If the exemption stopped there, `routes(_:)` would then
   throw for any app with a write route, and the Docker build stage would
   fail. So a skipped `configure()` records that it was called.
7. **`req.flash` has type `FlashMessages`**, get and set. No second type.
   Reading it returns what *this request* has set for the next page, never
   the incoming message (that is `context.flash`).
8. **Messages merge per field.** `render(page, alert:)` with an incoming
   `notice` shows both. `.redirect(notice:)` after `req.flash.alert = …`
   sends both. Where both sources set one field, the more specific call wins
   (`render`'s argument over the cookie; the outcome's argument over
   `req.flash`).

## Milestone

M2 (PRD §5: "write and publish a post through the Swift admin"). The Prose
need: `app/controllers/concerns/authentication.rb` keeps a signed
`session_token` cookie; every admin redirect carries `notice:` or `alert:`,
rendered by `layouts/shared/_flash.html.erb`; `admin/sessions_controller.rb`
uses `flash.now[:alert]` on a 422. #210, #212, #216 and #217 all build on
this issue.

## ADR Coverage

ADR 0029, accepted. No `/design-api` run is needed.

- Secrets, key length, boot refusal, the `assets` exemption, the non-GET
  check: decision 1.
- Flash, `FlashMessages`, `RenderContext.init(flash:)`,
  `render(page, notice:, alert:)`, middleware at `.beginning`: decision 2.
- `SecureToken.urlSafe(bytes:)`, passwords with no wrapper: decision 4.
- Cookie attributes and `__Host-`: decision 6.
- `RenderContext` growth: ADR 0006 and the type's own growth policy, which
  already names ADR 0029 for `flash`.
- `FormOutcome.redirect(to:notice:alert:)` already exists (ADR 0027, #207);
  this issue makes its two arguments do something.
- New public names go through ADR 0024's test. **Probed:** `SecureToken`,
  `FlashMessages`, `SignedCookies`, `SecretsError` and `Flash` all report
  `cannot find type` in a file importing Foundation, Vapor, VaporTesting,
  CumulusCore and CumulusView (`Session` resolved, as a control). No checkout
  under `.build/checkouts` declares any of them.
  `Tests/CumulusDataTests/PublicTypeNameTests.swift` scans the sources, so it
  picks the new names up with no edit.

Gaps, none blocking: the eight items in Understanding. Item 1 (the read
subscript) is the only one a template or action author types.

The issue and the ADR do not conflict. The issue body already says "next
rendered page", which is the ADR's wording.

## Files to Touch

New, in `Sources/CumulusCore/Security/`:

- `Secrets.swift` — `Application.Cumulus.secrets`, `Secrets.configure()`,
  the stored state, key derivation.
- `SecretsError.swift` — the typed boot error.
- `SignedCookies.swift` — `Request.signedCookies`, the `SignedCookies`
  struct, signing and verifying, the pending-write jar.
- `SignedCookiesMiddleware.swift` — writes pending cookies and flash onto
  the response; installed at `.beginning`.
- `SecureToken.swift` — `SecureToken.urlSafe(bytes:)` and the internal
  base64url encode/decode both files use.
- `Request+Flash.swift` — `Request.flash`, the incoming-flash read, the
  "consumed" mark.

Changed:

- `Sources/CumulusView/FlashMessages.swift` (new) — the two-string value
  type.
- `Sources/CumulusView/RenderContext.swift` — `public let flash`, the
  `init` parameter, doc comments.
- `Sources/CumulusCore/Rendered.swift` — stores `notice`/`alert`; fills
  `context.flash`; marks the incoming flash consumed; `render` gains
  `notice:` and `alert:`.
- `Sources/CumulusCore/FormOutcome.swift` — `.redirect` writes its
  messages to `request.flash`; stale "#209" comments go.
- `Sources/CumulusCore/Assets/Application+Assets.swift` —
  `renderContext(for:flash:)` passes the flash through (all three
  `RenderContext(` call sites).
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — the non-GET check.
- `Sources/CumulusCore/Routing/RouteError.swift` — one new case.
- `Sources/CumulusCore/Cumulus.swift` — the namespace doc comment lists
  `app.cumulus.secrets`.

Tests:

- `Tests/CumulusCoreTests/SecretsTests.swift` (new)
- `Tests/CumulusCoreTests/SignedCookiesTests.swift` (new)
- `Tests/CumulusCoreTests/SecureTokenTests.swift` (new)
- `Tests/CumulusCoreTests/FlashTests.swift` (new)
- `Tests/CumulusViewTests/RenderContextTests.swift` — two cases for `flash`.
- `Tests/CumulusCoreTests/CRUDRoutesTests.swift` — `withAdminRoutes` calls
  `secrets.configure()` (this covers `MethodOverrideTests` and
  `FilterRedirectTests`, which use it).
- `Tests/CumulusCoreTests/FormOutcomeTests.swift`,
  `FormRequestTests.swift`, `RouteErrorTests.swift`,
  `RouteTableCommandTests.swift`, `RoutesTests.swift` — the same one line
  wherever a table with a write route is registered. See Test Strategy.

Docs:

- `.claude/skills/cumulus-conventions/SKILL.md` — a "Sessions, cookies and
  flash (ADR 0029)" block under "Controllers and routing"; remove
  "`notice`/`alert` wait on #209".
- `docs/issues/m2/README.md` — tick the #209 box.

Not touched: `HTMLSanitizer` or any sanitizer file (a parallel session owns
#16), `Package.swift`, `Sources/cumulus/AppTemplate`, `Sources/CumulusFixtures`,
`Sources/CumulusData`, `Sources/CumulusTesting`, any ADR.

## Order of Operations

Each step compiles and its tests pass before the next starts.

### 1. `FlashMessages` and `RenderContext.flash` (CumulusView)

```swift
/// The one-time messages a page shows. Rails analogue: `flash`.
public struct FlashMessages: Sendable, Equatable {
    public var notice: String?
    public var alert: String?
    public init(notice: String? = nil, alert: String? = nil)
}
```

- `RenderContext` gains `public let flash: FlashMessages`, documented
  "Pulled by M2, ADR 0029", and
  `init(assetPaths:importmapTags:flash: FlashMessages = FlashMessages())`.
  The new parameter goes last, so every existing call compiles.
- Update the growth-policy line "ADR 0029 settled `flash`, which #209 adds"
  to say it is there, and the `init` doc comment to name flash.
- CumulusView still imports nothing.

### 2. `SecureToken` and base64url

```swift
public enum SecureToken {
    /// Rails analogue: `SecureRandom.urlsafe_base64`.
    public static func urlSafe(bytes: Int) -> String
}
```

- Fill `bytes` bytes from `SystemRandomNumberGenerator` (the system CSPRNG
  on macOS and Linux), then base64url-encode with no padding.
  `precondition(bytes > 0)`.
- `Data` has no `base64URLEncodedString` through `import Vapor`
  (**probed:** "has no member"). Write an internal `Base64URL` enum with
  `encode(_ bytes:) -> String` (standard base64, then `+`→`-`, `/`→`_`, drop
  `=`) and `decode(_:) -> [UInt8]?` (reverse, re-pad, nil on junk).
- **Probed:** 32 bytes gives 43 characters.

### 3. Secrets

```swift
extension Application.Cumulus {
    public var secrets: Secrets { Secrets(application: application) }

    public struct Secrets: Sendable {
        public let application: Application
        /// Rails analogue: `secret_key_base`.
        public func configure() throws
    }
}
```

- `configure()` calls an internal
  `configure(reading value: String?)` with
  `Environment.get("SECRET_KEY_BASE")`. Tests call the internal one through
  `@testable`, so no test sets a process environment variable (that would
  race with parallel suites).
- Stored in `application.storage` under a private key:

  ```swift
  enum SecretsState: Sendable {
      case ready(key: SymmetricKey, secure: Bool)
      case skipped          // App assets build
  }
  ```

- Rules, in this order:
  1. Already stored: return. A second call does nothing.
  2. `AssetBootHandler.isAssetsCommand(application.environment.arguments)`:
     store `.skipped`, log one `.debug` line, return. No key is read and no
     middleware is installed (ADR 0018's predicate, as
     `database.connect()` uses it).
  3. Development or testing (`environment == .development || == .testing`):
     the fixed key, `secure: false`. The variable is not read. The fixed key
     is a literal of at least 32 bytes, with a comment saying it is public
     on purpose.
  4. Anything else (production, `staging`, …): an unset or empty value
     throws `SecretsError.missing`; fewer than 32 UTF-8 bytes throws
     `SecretsError.tooShort`; otherwise `secure: true`.
- Key derivation, the same for both keys:
  `HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: Data(base.utf8)),
  info: Data("cumulus signed cookie".utf8), outputByteCount: 32)`. `Crypto`
  comes through `import Vapor` (`Exports.swift:4`); nothing is added to
  `Package.swift`. **Probed:** this call and
  `HMAC<SHA256>.isValidAuthenticationCode` compile and run with only
  `import Vapor`.
- On `.ready`, install
  `application.middleware.use(SignedCookiesMiddleware(), at: .beginning)`.
- `SecretsError`:

  ```swift
  public enum SecretsError: Error, Equatable, CustomStringConvertible {
      case missing(variable: String, environment: String)
      case tooShort(variable: String, bytes: Int)
  }
  ```

  Both descriptions name `SECRET_KEY_BASE`, say "at least 32 bytes" and
  give `openssl rand -hex 64`. Neither contains the value.
- **Probed:** `Environment(name: "production", arguments: ["App"]) ==
  .production` is true, so comparing against the two static values is safe.

### 4. Signed cookies and the middleware

```swift
extension Request {
    /// Rails analogue: `cookies.signed`.
    public var signedCookies: SignedCookies { SignedCookies(request: self) }
}

public struct SignedCookies: Sendable {
    public subscript(name: String) -> String? { get }
    public func set(_ name: String, _ value: String, expires: Date? = nil)
    public func delete(_ name: String)
}
```

- **Name on the wire:** `secure ? "__Host-" + name : name`. Reads use only
  that name; there is no fallback to the short one.
- **Read:** a pending write for `name` in this request answers first (value,
  or nil for a delete). Otherwise take `request.cookies[wireName]?.string`,
  split at the last `.`, base64url-decode both halves, and check the MAC
  with `HMAC<SHA256>.isValidAuthenticationCode(_:authenticating:using:)`
  over `Data("\(wireName)=\(value)".utf8)`. That call is swift-crypto's
  constant-time comparison; never compare MAC bytes with `==`. Any failure
  (no dot, bad base64, bad UTF-8, bad MAC) is nil. Nothing throws.
- **Write:** `set` and `delete` record `.set(value, expires)` or `.delete`
  in a `[String: PendingCookie]` in `request.storage`, keyed by the short
  name, so the last call for a name wins.
- **Not configured** (`storage` has no state, or `.skipped`): reads return
  nil; `set` and `delete` call `request.logger.error` with a message naming
  `app.cumulus.secrets.configure()` and record nothing. The log happens in
  `set`, not at flush, because no middleware exists in that case.
- **`SignedCookiesMiddleware`** (an `AsyncMiddleware`): `let response = try
  await next.respond(to: request)`, then, in this order:
  1. Flash (step 5): if the request's pending flash is not empty, treat it
     as `.set("flash", json, expires: nil)`; else if the flash was consumed
     and the request carried a flash cookie, treat it as `.delete("flash")`.
  2. For each pending entry, sorted by name, append one header with
     `response.headers.add(name: .setCookie, value: cookie.serialize(name:
     wireName))`. Appending leaves any cookie the app set itself alone;
     assigning through `response.cookies` would reparse and rewrite them.
- Cookie values:
  - set: `HTTPCookies.Value(string: signed, expires: expires, maxAge: nil,
    domain: nil, path: "/", isSecure: secure, isHTTPOnly: true,
    sameSite: .lax)`;
  - delete: the same with `string: ""`,
    `expires: Date(timeIntervalSince1970: 0)`, `maxAge: 0`.
- **Probed** (production environment, middleware at `.beginning`, route
  throws `Abort.redirect`): the 303 carried
  - `__Host-flash=abc-_x.def-_y; Path=/; Secure; HttpOnly; SameSite=Lax`
  - `gone=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/; Secure; HttpOnly; SameSite=Lax`
  - `dated=v; Expires=Fri, 15 Jan 2027 08:00:00 GMT; Path=/; HttpOnly; SameSite=Lax`

  and a request with `Cookie: __Host-flash=abc-_x.def-_y` read back that
  exact string from `req.cookies`. Vapor's attribute order is fixed, so the
  tests may pin whole header strings.

### 5. Flash

- `Request.flash: FlashMessages { get set }` reads and writes a
  `FlashMessages` in `request.storage` (the pending flash). `Request` is a
  class, so `req.flash.alert = "…"` works on a `let req` (plain `set`; never
  `nonmutating set` on a class). When secrets are not `.ready`, the setter
  logs the same error as `signedCookies.set` and stores nothing.
- Internal `Request.incomingFlash: FlashMessages`: decode
  `signedCookies`' verified value for `flash` **from the request cookie
  only** (not the pending jar) as JSON; empty on any failure.
- Internal `Request.consumeFlash()`: sets a `Bool` in `request.storage`.
- The JSON shape is a private `Codable` struct in CumulusCore with two
  optional strings; `FlashMessages` itself does not become `Codable`.
- `Assets.renderContext(for:flash:)` gains
  `flash: FlashMessages = FlashMessages()` and passes it to all three
  `RenderContext(` calls. `RenderedXML` and `RenderedText` keep calling it
  without the argument, so they neither show nor consume flash.
- `Rendered` gains two internal stored properties, `notice` and `alert`.
  `encodeResponse(for:)`:
  1. `let incoming = request.incomingFlash`;
  2. `request.consumeFlash()`;
  3. render with `FlashMessages(notice: notice ?? incoming.notice,
     alert: alert ?? incoming.alert)`.

  It never reads `request.flash`, which is why a message set in the same
  request does not show.
- `Controller.render` becomes
  `render<Page: Template>(_ page: Page, status: HTTPStatus = .ok,
  notice: String? = nil, alert: String? = nil) -> Rendered<Page>`. Existing
  calls compile unchanged. The XML and text overloads do not change.
- `FormOutcome.encodeResponse`, `.redirect` arm: if `notice` or `alert` is
  set, `request.flash = FlashMessages(notice: notice ?? request.flash.notice,
  alert: alert ?? request.flash.alert)`, then return the 303 as today. The
  `.invalid` arm is unchanged: it encodes the `Rendered`, which already
  carries `render`'s messages.
- Update the doc comments in `FormOutcome.swift` ("Nothing reads them until
  #209", "have no effect until flash arrives") and `Rendered.swift` ("M2
  CSRF/flash fill it in").

The resulting table, which `FlashTests` pins row by row:

| This request | Page shows | Cookie on the response |
|---|---|---|
| redirect with `notice:` | — | set, no `Expires`, no `Max-Age` |
| page rendered, flash cookie present | the message | deleted |
| page rendered, no cookie | nothing | none |
| redirect, asset, XML or text, cookie present | — | none (cookie stays) |
| `req.flash` set, then page rendered, no cookie | nothing | set |
| `req.flash` set, then page rendered, cookie present | the old message | set to the new one (no delete) |
| `render(page, alert:)`, no cookie | the alert | none |
| filter sets `req.flash`, throws `Abort.redirect` | — | set, on the 303 |

### 6. The non-GET check in `routes(_:)`

- In `Application.Cumulus.routes(_:)`, right after
  `RouteValidation.validate` and before the first `application.on`: if the
  secrets state is absent and `registrar.routes` has a route whose method is
  not `.GET`, throw
  `RouteError.secretsNotConfigured(method:path:)` for the first one.
  `.ready` and `.skipped` both pass.
- The hidden POST handlers for `_method` are in `registrar.routes`, so they
  count.
- Description: `"POST /posts needs signed cookies; call try
  app.cumulus.secrets.configure() before app.cumulus.routes(_:)"`.
- Nothing is registered when it throws, as with the other cases.

### 7. Fix the suites the check breaks

Add `try app.cumulus.secrets.configure()` before `routes(_:)` wherever a
test registers a table with a write route. Run `swift test --filter
CumulusCoreTests`; every remaining failure is a
`RouteError.secretsNotConfigured` naming the route. Known places:
`withAdminRoutes` in `CRUDRoutesTests.swift`, `FormOutcomeTests`,
`FormRequestTests`, the write-route cases in `RouteErrorTests`, `AdminRoutes`
in `RouteTableCommandTests`.

In `FormOutcomeTests`, the case "a notice and an alert do not change the
response" encodes a redirect directly, with no middleware. Rename it to say
what is now true (the 303 itself carries no cookie; the middleware adds it)
and configure secrets in it so the write does not log an error.

### 8. Docs and ledger

- SKILL.md block, short: `try app.cumulus.secrets.configure()` before
  routes; `req.signedCookies` set/read/delete; `SecureToken.urlSafe(bytes:
  32)`; `.redirect(to:notice:)`, `render(page, alert:)`, `req.flash` in a
  filter; `context.flash.notice` in a layout; passwords use
  `req.password.async` directly, with
  `if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }`
  in `configure.swift`. Say there is no Cumulus password wrapper.
- The same bcrypt line goes in `Secrets.configure()`'s doc comment, so it is
  in the API docs too.
- Tick `- [ ] #209` in `docs/issues/m2/README.md`.

### 9. Gate

- `bin/check`; state the result in the PR body.
- `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`. The
  generator does not change, but this builds an unmodified generated app
  (GET routes only, no `secrets.configure()`) against the branch. With
  `CumulusFixturesTests` passing untouched, it is the in-repo evidence for
  "prose-swift builds unmodified". prose-swift's `configure.swift` has only
  GET routes and is not edited.
- If Docker is reachable, run the four new suites in `swift:6.2-noble` on
  its native filesystem (pipe `git archive` in; do not mount the worktree).
  If not, say "not run on Linux" in the PR body.
- Commit message body: "Serves M2."

## Test Strategy

Swift Testing, VaporTesting's in-memory tester, no Mongo. Requests carry
cookies by hand: a file-local helper takes a response's `Set-Cookie` headers
and builds the next request's `Cookie` header, dropping any cookie the
response deleted. Production-environment apps are made with
`Application.make(Environment(name: "production", arguments: ["App"]))` and
shut down in the test; `withApp` is testing-only. Log capture reuses
`CapturingLogHandler` and `LogRecorder` from `AssetsTests.swift` (internal
to the test target).

**`SecretsTests`** — suite "Secrets"

- testing and development boot with no value; a second `configure()` adds no
  second middleware (one `Set-Cookie` per write).
- production and `staging`, parameterised over `nil`, `""`, 31 bytes: throws
  the matching `SecretsError`. 32 bytes boots.
- the error text names `SECRET_KEY_BASE` and `openssl rand -hex 64`, and
  does not contain the short value.
- the key matters: two production apps with different 64-byte values; a
  cookie signed by one reads nil on the other, and reads back on a second
  app with the same value.
- `["App", "assets", "build"]` in production with no value: no throw, and a
  table with a write route then registers.
- a write route without `configure()`: `routes(_:)` throws
  `RouteError.secretsNotConfigured`, and `routeTable` is still empty.
- GET routes only, no `configure()`: boots; a well-formed signed cookie
  reads nil; `set` logs one error and the response has no `Set-Cookie`; the
  same for `req.flash`.

**`SignedCookiesTests`** — suite "Signed cookies"

- round trip, parameterised over values: plain, quotes, accents, `a;b=c`,
  the empty string.
- tampering, parameterised: value half changed, MAC half changed, MAC
  truncated, no dot, junk, the value sent under another cookie name. Each
  answers 200 and reads nil.
- the whole header in testing:
  `session_token=<v>; Expires=<date>; Path=/; HttpOnly; SameSite=Lax`, with
  no `Domain` and no `Secure`.
- the whole header in production:
  `__Host-session_token=<v>; Path=/; Secure; HttpOnly; SameSite=Lax`; a
  valid value sent under the short name reads nil.
- delete: the header shown in step 4, in both environments.
- a read after `set` or `delete` in the same request.
- `set` then `delete` of one name sends one header.
- a filter that sets a cookie and `req.flash`, then throws
  `Abort.redirect`: the 303 carries both.
- a cookie the action set through `response.cookies` survives beside a
  signed one.

**`SecureTokenTests`** — 32 bytes gives 43 characters; 1, 2, 3 and 16 bytes
give 2, 3, 4 and 22; only `A–Z a–z 0–9 - _`; 1,000 tokens are distinct. The
CSPRNG is a fact of the code (`SystemRandomNumberGenerator`), not something a
test can show.

**`FlashTests`** — suite "Flash". One test per row of the table in step 5,
plus:

- three requests: redirect, page (shows, deletes), page (nothing, no
  `Set-Cookie`);
- each in-between kind (redirect, `RenderedXML`, `RenderedText`, a
  `/assets/` request) with the cookie attached leaves it alone, and the page
  after still shows the message;
- `.invalid(render(page, alert:))` is a 422 showing the alert, with no flash
  cookie;
- `render(page, alert:)` with an incoming `notice` shows both;
- `.redirect(notice:)` after `req.flash.alert = …` delivers both;
- a tampered flash cookie shows nothing and is deleted by the next page;
- the test template escapes the message (`a<b` arrives as `a&lt;b`).

**`RenderContextTests`** — `RenderContext().flash == FlashMessages()`; a
context built with `flash:` returns it.

**Existing tests that change**, and why that is not a regression: the
suites in step 7 gain one `secrets.configure()` line because the ADR makes
write routes require it; no assertion in them changes. The one renamed
`FormOutcomeTests` case keeps its assertions. No golden changes: the
template compiler is not touched.

**Not testable here:** constant-time comparison (review checks that the
only MAC comparison is `isValidAuthenticationCode`), and "session lookup is
by index" (#212).

## Non-Goals

- No `User`, `Session`, `Current`, `RequireAuthentication`, `startSession`
  or sign-in controller. #212.
- No `StartFormToken`, `form_token`, `resetFormToken`, CSRF check or
  `csrfToken` in `RenderContext`. #210.
- No change to `Sources/cumulus/AppTemplate` or the generator. `cumulus g
  auth` prints the `secrets.configure()` and bcrypt lines (#212); `cumulus
  new` apps have only GET routes and boot without it.
- No change to `CumulusFixtures`. A flash line in its layout would touch
  every fixture page assertion. The template spelling
  `@if let notice = context.flash.notice { … }` is an ordinary `@if let`
  over a `context` member, which the compiler goldens already cover, and
  ADR 0029's review compiled it. #217 renders it through the plugin.
- No new template golden, and no template compiler change.
- No edit to `HTMLSanitizer` or any sanitizer file.
- No password type, helper or wrapper; no 72-byte check (that is a model
  validation in #212).
- No encrypted cookies, key rotation, `SECRET_KEY_BASE_DUMMY`, remember-me,
  or `X-Forwarded-Proto`.
- No flash keys beyond `notice` and `alert`; no `flash.keep`.
- No public unsigned-cookie API; `req.cookies` is Vapor's.
- No size check on cookie values. See Risks; file a follow-up if a real
  message hits it.
- No `Vapor.SessionsMiddleware`.
- No edit to ADR 0029. The eight choices in Understanding go in the PR
  body.
- Do not gitignore or drop `.claude/agent-memory`; stage explicit paths.

## Risks

- **The boot check reaches every write-route test.** Step 7 is mechanical
  but wide. A missed site fails loudly with the route's name.
- **Middleware order.** `.beginning` puts the middleware outside
  `ErrorMiddleware` only because `configure()` runs after Vapor installs its
  defaults. An app that later replaces `app.middleware` wholesale loses it.
  Document on `configure()`; do not defend against it.
- **HEAD requests.** Vapor answers HEAD with the GET handler, so a HEAD to
  a page would consume the flash. Not probed. ADR 0029 already accepts that
  an early fetch can use up a message.
- **Cookie size.** Browsers drop a cookie over about 4 KB without telling
  anyone. Base64 adds a third. Flash messages are a sentence, so this is
  noted, not handled.
- **`__Host-` and plain HTTP.** In production over plain HTTP the browser
  refuses the cookies. ADR decision 6 accepts this; the M2 demo (#219) must
  run behind TLS or in development.
- **Linux is unprobed.** swift-crypto uses BoringSSL there and
  `Date.rfc1123` is Vapor's own formatter, so no difference is expected.
  Step 9 checks.
- **A parallel session edits CumulusView** (#16). This plan adds one file
  there and edits `RenderContext.swift`; a merge conflict is possible only
  in `RenderContext.swift`'s doc comment.
- **`Rendered` has no public initializer**, so adding stored properties
  breaks no caller. Keep the new ones internal.

## Complexity Assessment

high — about six new source files and four new suites across two targets,
security-sensitive signing code, a boot check that touches most existing
route suites, and a request-spanning lifecycle with eight pinned cases;
no single part is hard, but the surface and the number of ways to get the
flash table subtly wrong match the `complexity:high` label.

## Amendment 1 — canonical base64url (review of PR #235)

Appended 2026-12-04 after the review of PR #235. The plan above is
implemented and committed (`83e9743`). This amendment covers one review
finding and nothing else. Do not rewrite earlier sections.

### The finding

`Base64URL.decode` (`Sources/CumulusCore/Security/SecureToken.swift:39-53`)
accepts text that `Base64URL.encode` would never produce. When the byte
count is not a multiple of three, the final character carries bits that
belong to no byte, and Foundation's decoder ignores them. So several
different final characters decode to the same bytes:

| Text | Characters | Unused bits in the final character | Other final characters that decode the same |
|---|---|---|---|
| The MAC (32 bytes) | 43 | 2 | 3 |
| A one-byte value | 2 | 4 | 15 |
| A two-byte value | 3 | 2 | 3 |
| A value whose length is a multiple of 3 | multiple of 4 | 0 | 0 |

`SignedCookies.verify` (`Sources/CumulusCore/Security/SignedCookies.swift:96-104`)
decodes both halves and checks the MAC over the decoded bytes, so each of
those alternative cookies verifies and reads back the genuine value.

Nothing is forgeable: every accepted text decodes to bytes the server
signed. But the issue's criterion says "a cookie whose value or signature
was altered reads as nil", and an altered final character is an altered
cookie. The existing tamper test does not see it:
`Tamper.macChanged` (`Tests/CumulusCoreTests/SignedCookiesTests.swift:168-170`)
flips only the first MAC character, and the test's value `"secret-token"`
is 12 bytes, which has no unused bits at all.

Probed on 2026-12-04 with a scratch copy of `Base64URL`, on Swift 6.4
(macOS) and in `swift:6.2-noble` (Linux), with the same result on both:
the counts in the table are what the current `decode` accepts, and a
decode that also requires `encode(decode(text)) == text` accepts none of
them. That stricter decode still round-trips every length from 0 to 39
bytes, still answers `[]` for `""`, and still answers `nil` for `"a"`.

### The fix

`Base64URL.decode` answers `nil` unless the text is exactly what
`Base64URL.encode` produces for the decoded bytes. After the existing
`Data(base64Encoded:)` call, re-encode the bytes and compare:

```swift
guard let bytes = Data(base64Encoded: standard).map({ [UInt8]($0) }),
    encode(bytes).utf8.elementsEqual(text.utf8)
else { return nil }
return bytes
```

Compare through `.utf8` because `text` is `some StringProtocol` (the caller
passes `Substring`). Use the round-trip rather than a hand-written check
of the final character's low bits: it is one line, it needs no alphabet
table, and it also makes the result independent of how strict Foundation
is on either platform. The cost is one extra encode of a cookie value per
read, which is negligible.

Update the `///` comment on `decode` to say it refuses any text that is
not the canonical encoding of its bytes, and why (a signed cookie must
have exactly one accepted spelling).

No change to `SignedCookies.swift`, to `encode`, or to the wire format.
Every cookie the framework has ever written is canonical, so no browser's
existing cookie stops verifying.

### Files to Touch

- `Sources/CumulusCore/Security/SecureToken.swift` — `Base64URL.decode`
  (lines 39-53) gains the round-trip check and the doc comment change.
- `Tests/CumulusCoreTests/SecureTokenTests.swift` — new unit test that
  non-canonical text decodes to `nil` (beside `base64URLRoundTrips`,
  line 37).
- `Tests/CumulusCoreTests/SignedCookiesTests.swift` — new final-character
  tamper tests on the MAC and on the value (beside
  `tamperedCookieReadsNil`, line 203), plus one small file-level helper.
- `docs/plans/issue-209.md` — this amendment (already written).

### Tests to add

All in Swift Testing, in the existing suites. No Mongo, no goldens.

1. **`SecureTokenTests.base64URLRefusesNonCanonicalText`** ("SecureToken"
   suite). For each byte count 1, 2, 4, 5 and 32, encode fixed bytes, then
   for every character of the base64url alphabet other than the genuine
   final one, replace the final character and expect that `decode` either
   refuses it or returns bytes whose encoding is exactly that text:
   `#expect(Base64URL.decode(variant).map(Base64URL.encode) ?? variant == variant)`.
   Some swaps are the canonical encoding of *different* bytes and must still
   decode; only aliases (same bytes) are refused. Also assert the alias count
   per length is refused: 15 for 1 and 4 bytes, 3 for 2, 5 and 32 bytes.
   (Corrected during build: the first version expected nil for all 63 swaps,
   which a correct decoder cannot satisfy.) Add two literal pins so the reader sees one case without
   running the loop: `Base64URL.decode("YQ") == [97]` and
   `Base64URL.decode("YR") == nil` (`YR` is `YQ` with one unused bit set;
   today it decodes to `[97]`). Also keep a control that lengths 3 and 6
   (no unused bits) still decode every one of the 64 final characters to
   *some* bytes, so the test cannot pass by refusing everything.

2. **`SignedCookiesTests.finalCharacterTamperReadsNil`** ("Signed
   cookies" suite), parameterized over the values `"x"` (one byte), `"xy"`
   (two bytes) and `"secret-token"` (twelve bytes, no unused value bits).
   For each: get the genuine cookie with `signedValue(_:on:)`, then for
   every alternative final character of the **MAC** send the altered
   cookie to `/read` and expect status 200 and body `"<nil>"`; then do the
   same for every alternative final character of the **value** half. That
   is 63 + 63 requests per value on one app, which is fast with the
   in-memory tester. Follow it, in the same test, with the genuine cookie
   and expect the value back, so the test proves the app was reading
   cookies at all.

   The one-byte value is the case the review names; `"secret-token"` is
   kept because its value half has no aliases, which shows the test does
   not depend on them.

3. **Helper.** One file-level function in `SignedCookiesTests.swift`,
   for example `finalCharacterVariants(of: Substring) -> [String]`, that
   answers the text with its final character replaced by each of the other
   63 alphabet characters. Use it from the cookie test. The unit test in
   `SecureTokenTests.swift` may use the same function (both files are in
   one test target) rather than a second copy.

Do not add cases to the `Tamper` enum for this. Its `apply(to:)` works on
the fixed value `"secret-token"`, whose value half cannot show the fault,
and one enum case can name only one alternative character.

**Existing tests do not change.** `base64URLRoundTrips`, every `Tamper`
case and `FlashTests.tamperedFlash` (line 290) build their text with
`Base64URL.encode`, so they stay canonical and stay green. If any existing
test goes red after the fix, that is a real finding: stop and report it
rather than editing the test.

### Order of Operations

Red first.

1. Add the helper and the two new tests. Change no source.
2. Run `swift test --filter "SecureTokenTests|SignedCookiesTests"` and
   confirm the new tests fail for the right reason:
   - the unit test reports `Base64URL.decode("YR")` as `[97]`, and
     reports failures for lengths 1, 2, 4, 5 and 32;
   - the cookie test reports the genuine value where `"<nil>"` was
     expected — for 3 MAC variants on every value, for 15 value variants
     on `"x"`, for 3 on `"xy"`, and for no value variant on
     `"secret-token"`.
   If the counts differ, stop and work out why before touching the source.
   Record the red result (failure counts) for the PR body.
3. Apply the fix to `Base64URL.decode` and update its doc comment.
4. Run the same filter: both suites green. Then run
   `swift test --filter CumulusCoreTests` to confirm `FlashTests` and the
   rest are unaffected.
5. Run `swift format` over the three touched files, then `bin/check`.
6. Linux: run the two suites in a `swift:6.2-noble` container on its
   native filesystem (pipe `git archive "$(git write-tree)"` in; do not
   bind-mount the worktree). The planner's scratch probe already matched
   on both platforms, so this is confirmation, not discovery. If Docker is
   not reachable, say so in the PR body.
7. Commit on `issue-209-signed-cookie-sessions-flash` as a new commit on
   top of `83e9743` (no amend, no force-push), staging the three files and
   this plan by explicit path. The body says it serves M2 and cites this
   amendment. Add a line to the PR #235 body naming the finding, the two
   new tests and the red and green results.

### Non-Goals

This amendment fixes one finding. The implementer must not touch any
other finding from the review of PR #235, including:

- the missing section in `.claude/skills/cumulus-conventions/SKILL.md`;
- a HEAD request consuming the flash;
- cookie size limits (the 4 KB browser drop);
- validation of cookie names;
- any other nit in the review.

Each of those is either declined or goes to its own issue; that decision
is the user's and is not made here.

Also out of scope:

- Changing the wire format, the MAC input or the key derivation.
- Accepting padded (`=`) input or standard-alphabet (`+`, `/`) input.
  Both are refused today and stay refused.
- Replacing `Data(base64Encoded:)` with a hand-written decoder.
- Making `Base64URL` public or moving it to its own file.
- Adding cases to `Tamper` or restructuring `tamperedCookieReadsNil`.

### Risks

- **A caller that relies on loose decoding.** There is none: the only
  callers of `Base64URL.decode` in `Sources/` are the two lines in
  `SignedCookies.verify` (98 and 99). #210's form token will reuse this
  code and gets the strict behaviour for free.
- **Line numbers** are from commit `83e9743`. If the branch has moved,
  find the code by name (`Base64URL.decode`, `Tamper`,
  `tamperedCookieReadsNil`).

### Complexity

low — one guard in one function and two tests; the behaviour before and
after was probed on both platforms.
