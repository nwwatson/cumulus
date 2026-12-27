# 0041 — Public sessions and signed tokens: `SignedMessage`, a form token on every public page, subscriber sessions in app code

**Status:** accepted · 2026-12-09 · extends 0029 (decisions 1, 3, 4 and 7)
and 0035; amends 0029 decision 7 ("Rejected: a token on every page") and its
"fenced to M3" rows

Issue #291. Implemented by #301 (`SignedMessage`) and #302 (the public form
token, and the amendments to ADRs 0029 and 0032), in the framework. Ported by
#307 (subscriber signup, magic link and session) and #308 (unsubscribe), as
app code in prose-swift.

## Pulling need (M3)

M3 is "subscriber signup / magic-link sessions / unsubscribe" (PRD §5). ADR
0029 fenced three things to it: resuming a session on public pages,
magic-link sessions, and "where M3's public forms start their token". What
prose-rails does:

- **Subscribe form** (`views/subscriptions/_form.html.erb`). It is on the post
  listing, on every post page (in the comment area, for visitors who are not
  signed in) and on the reading list. It is not in the layout, but it is on
  nearly every public page. `SubscriptionsController#create` calls
  `Subscriber.subscribe_or_sign_in!`, which mails a magic link to a new or a
  known address.
- **Magic link** (`subscriber/authenticatable.rb`,
  `subscriber_sessions_controller.rb`). `auth_token` is 32 random bytes,
  stored in plain text, valid for 15 minutes. `GET /subscriber_session?token=`
  uses it up, confirms the subscriber and sets the cookie.
- **Subscriber session** (`concerns/subscriber_authentication.rb`). A signed
  `subscriber_id` cookie: permanent (20 years), `httponly`, `same_site: :lax`.
  There is no session row. Every public request looks up the subscriber with
  `Subscriber.confirmed` and deletes the cookie when none is found.
- **Signed links** (`application_mailer.rb`, `subscriber/email_preferences.rb`,
  `unsubscribes_controller.rb`, `email_preferences_controller.rb`).
  `message_verifier("unsubscribe")` and `("email_preferences")` sign the
  subscriber id. Each token lasts 30 days and is stored nowhere.
- **One-click unsubscribe.** Mail is sent with
  `List-Unsubscribe-Post: List-Unsubscribe=One-Click`, so mail providers POST
  to the unsubscribe URL with no cookie and no form token (RFC 8058).

Today Cumulus has `SignedCookies`, whose sign and verify are internal and have
no purpose or expiry, and `SecureToken`. It also has a `form_token` cookie that
`StartFormToken` sets on admin routes only. A POST from a public page is
refused with a 422.

M4's comments and loves are also public forms, and they are authenticated by
the subscriber cookie. That decides question 3 (decision 3).

## The surface

```swift
// prose-swift: app/models/Subscriber+Links.swift
import CumulusCore

/// The token in every list mail's unsubscribe link.
/// Rails: `message_verifier("unsubscribe").generate(id, expires_in: 30.days)`.
struct UnsubscribeLink: SignedMessage {
    static let purpose = "unsubscribe"                 // part of the key: never rename it
    static let lifetime: Duration = .seconds(30 * 86_400)
    let subscriberID: ObjectID
}

/// The token in the email-preferences link of post mails.
struct EmailPreferencesLink: SignedMessage {
    static let purpose = "email_preferences"
    static let lifetime: Duration = .seconds(30 * 86_400)
    let subscriberID: ObjectID
}
```

```swift
// in a mailer, run by a job: JobContext.application (ADR 0040)
let token = try UnsubscribeLink(subscriberID: subscriber.id).sign(with: job.application.cumulus.secrets)

// UnsubscribesController
func show(_ req: Request) async throws -> any AsyncResponseEncodable {
    guard let subscriber = try await subscriber(req) else { return invalidLink(req) }
    return Rendered(UnsubscribesShow(subscriber: subscriber, token: req.query["token"] ?? ""))
}

private func subscriber(_ req: Request) async throws -> Subscriber? {
    guard let token: String = req.query["token"],
        let link = req.application.cumulus.secrets.verify(token, as: UnsubscribeLink.self)
    else { return nil }
    return try await Subscriber.find(link.subscriberID, on: req.db)
}
```

```swift
// CumulusCore: the whole new public surface (#301)
public protocol SignedMessage: Codable, Sendable {
    /// The name the signing key is derived from. Tokens of one purpose never
    /// verify as another. Renaming it invalidates every token in flight.
    static var purpose: String { get }
    /// How long a token is valid after it is signed. Required: there are no
    /// tokens that never expire.
    static var lifetime: Duration { get }
}

extension SignedMessage {
    /// Signs this message: URL-safe text, valid for `Self.lifetime` from `now`.
    /// Throws `SecretsError.notConfigured` when secrets were not configured.
    public func sign(with secrets: Application.Cumulus.Secrets, now: Date = .now) throws -> String
}

extension Application.Cumulus.Secrets {
    /// The message `token` carries, or `nil` when it is expired, altered,
    /// truncated, signed for another purpose or under another key, or does
    /// not decode as `M`. Never throws. Also `nil` when secrets were not
    /// configured.
    public func verify<M: SignedMessage>(_ token: String, as: M.Type, now: Date = .now) -> M?
}
```

```swift
// prose-swift: app/config/routes.swift (#307, #308)
static var body: some RouteContent {
    Group(before: LoadSiteContext(), ResumeSubscriberSession(), StartFormToken()) {
        root; posts; authors; categories; tags
        subscriptions          // Resources(create: SubscriptionsController.create)
        subscriberSession      // Resource(show:, create:, destroy:)
        emailPreferences       // Resource(show:, update:): a signed link, or the cookie
        Group(formToken: .skip) {
            unsubscribe        // Resource(show:, create:): the signed link is the credential
        }
        page
    }
    Group(before: LoadSiteContext()) {   // XML and text: no cookie
        feed; sitemap
        Get("robots.txt", RobotsController.index)
    }
    // … admin, unchanged
}
```

*(ADR 0044: `unsubscribe` is `Get` plus `Post`, not a `Resource`. Its POST
answers 200, and a `create:` cannot.)*

```swift
// prose-swift: app/models/Current+Subscriber.swift, beside g auth's
// Current+Authentication.swift (ADR 0035)
extension Current {
    /// The signed-in subscriber, or nil. Set on every public request.
    static let subscriber = RequestLocal<Subscriber?>()
}

// prose-swift: app/controllers/SubscriberAuthentication.swift
struct ResumeSubscriberSession: BeforeFilter {
    func before(_ req: Request) async throws {
        Current.subscriber.value = nil
        guard let hex = req.signedCookies["subscriber_id"], let id = ObjectID(hex) else { return }
        if let subscriber = try await Subscriber.confirmed.where(\._id == id).first(on: req.db) {
            Current.subscriber.value = subscriber
        } else {
            req.signedCookies.delete("subscriber_id")
        }
    }
}
```

```swift
// SubscriberSessionsController: GET shows a button and POST uses the link up
func show(_ req: Request) async throws -> any AsyncResponseEncodable {
    Rendered(SubscriberSessionsShow(token: req.query["token"] ?? ""))  // changes nothing
}

func create(_ req: Request) async throws -> FormOutcome {
    let form = try req.form(MagicLink.self)
    guard var subscriber = try await Subscriber.withAuthToken(form.token, on: req.db),
        try await subscriber.consumeAuthToken(on: req.db)   // checks the 15 minutes, clears the digest, confirms
    else { return .redirect(to: Routes.root.path(), alert: "That sign-in link has expired.") }
    req.signedCookies.set(
        "subscriber_id", subscriber.id.hexString,
        expires: .now.addingTimeInterval(20 * 365 * 86_400))
    req.resetFormToken()
    return .redirect(to: Routes.root.path(), notice: "You're signed in.")
}
```

The Swift samples were not compiled. The pieces they rely on were probed:
see Evidence.

## Decisions

### 1. `SignedMessage`: the payload type is the purpose

- A purpose is a type that conforms to `SignedMessage`. Its `purpose` string
  and its `lifetime` are static, and its stored properties are the payload.
  `verify(token, as: UnsubscribeLink.self)` therefore can't decode a token
  under the wrong purpose. The payload also can't differ between signing and
  verifying, because both name the same type.
- `purpose` is written out by hand. It is not taken from the type's name,
  because renaming the type would then silently invalidate every link already
  mailed. It must be non-empty (checked by a precondition).
- **Every token expires.** `lifetime` is required. Prose always passes
  `expires_in`.
- **Key.** `HKDF<SHA256>(SECRET_KEY_BASE, info: "cumulus signed message:" +
  purpose)`, 32 bytes. The cookie key's info is `"cumulus signed cookie"`,
  which has no `:`, so no purpose can derive the cookie key. A cookie value
  therefore never verifies as a token, and a token never verifies as a cookie.
  The derived keys are cached per purpose on the secrets state.
- **Wire format.** `base64url(body) + "." + base64url(HMAC-SHA256(body))`, both
  parts without padding. `body` is the UTF-8 JSON `{"m": <payload>, "exp":
  <unix seconds>}`. The MAC covers the exact bytes sent, so the expiry is
  signed and key order doesn't matter. `verify` checks the MAC first and
  decodes afterwards. It reuses `Base64URL.decode`, which accepts only the
  canonical spelling (#209). The token contains only `A–Z a–z 0–9 - _ .`, so
  it goes in a query string without escaping.
- **Constant time.** The MAC is checked with
  `HMAC<SHA256>.isValidAuthenticationCode`, never with `==`.
- **`verify` returns `nil`, never a reason.** Every Prose caller answers
  "invalid link" whatever the cause. `nil` also covers a payload that no
  longer decodes, for example after the type's fields changed. A token
  expires at exactly `exp`: `now >= exp` is expired.
- **Reachable without a request.** `app.cumulus.secrets` is what a job has
  (`JobContext.application`, ADR 0040). A controller writes
  `req.application.cumulus.secrets`. Prose wraps each purpose in a model
  method (`email_preferences_token`), so the port writes that path once per
  purpose. There is no `req.secrets` shortcut.
- **Unconfigured secrets.** `sign` throws `SecretsError.notConfigured(feature:
  "SignedMessage")`. `verify` returns `nil`, as signed cookies read as empty
  (ADR 0029 decision 1).
- **Signed, not encrypted.** Anyone holding the token can read its payload.
  The `///` docs say so. Encryption is out of scope (#291).
- **Key rotation:** none, as for cookies. Changing `SECRET_KEY_BASE` voids
  every link already mailed.

*Rejected:* `secrets.verifier("unsubscribe").verify(token, as:
ObjectID.self)`, the direct port of `message_verifier`. It is stringly typed:
the purpose string and the payload type are paired again at every call site,
and they can disagree.

*Rejected:* `verify` that throws a typed `VerificationFailure` (expired,
tampered, wrong purpose). No caller does anything different for each reason.
Telling a forger which check failed helps only the forger.

### 2. Magic link: a stored digest, used up by a POST

- **Stored as a digest.** The mail carries 32 random bytes from
  `SecureToken.urlSafe(bytes: 32)`. The subscriber stores
  `authTokenDigest`, the SHA-256 of that token as hex, together with
  `authTokenSentAt`. There is a sparse unique index on `authTokenDigest`.
  The lookup is by digest, so no comparison of the secret takes time that
  depends on it. A read of the database (a backup, a log, a read-only
  injection) yields no working link.
- **Lifetime and single use** follow Prose: 15 minutes, and the digest is
  cleared when the link is used. Using the link confirms the subscriber.
- **GET shows a page and POST uses the link.** `GET
  /subscriber_session?token=` renders a page with one "Sign in" button. The
  page's form posts the token in a hidden field. The GET changes nothing.
  Prose uses the link on GET, so a mail scanner that opens links ahead of the
  reader (Outlook Safe Links and similar) uses up the single-use link. The
  scanner gets the cookie, and the reader then gets "link expired". The page
  is in the public group, so its POST carries a form token (decision 3).
- **At sign-in** the app calls `req.resetFormToken()`, as admin sign-in does
  (ADR 0029, session fixation). Sign-out (`DELETE /subscriber_session`)
  deletes the cookie and resets the form token too.
- All of this is **app code** (#307). Hashing is `SHA256` from swift-crypto,
  which comes through Vapor. There is no framework helper.

*Rejected:* the token in plain text, as Prose stores it. Anyone who can read
the `subscribers` collection can sign in as any subscriber who has a link
outstanding.

*Rejected:* a `SignedMessage` link with nothing stored. Single use still
needs something stored (a nonce), so it is the digest plus a signature.

*Rejected:* using the link on GET, as Prose does: the scanner problem above.

### 3. Public pages start the form token

- The public group in prose-swift runs `StartFormToken()`. A visitor's first
  HTML page sets exactly one cookie, `form_token`, which lasts for the browser
  session. The page fills `context.csrfMetaTags` and `csrfTokenField`, so
  the subscribe form and Turbo's fetches carry the token.
- Feeds, the sitemap and robots go in a group without the filter. Their
  responses set no cookie. Mail-preview and health routes stay outside too.
- This **amends ADR 0029 decision 7**, which rejected "a token on every page"
  for two reasons:
  - *It gives every visitor a cookie.* Prose already does: Rails sets its
    session cookie on any page whose layout calls `csrf_meta_tags`, and
    Prose's `application.html.erb` does. By M4, comments and loves are public
    forms authenticated by the subscriber cookie, so they need the token
    anyway.
  - *It makes page caching harder.* M4's "caching layer" is fragment caching
    into the Mongo cache store (PRD §4.5; Prose's `cache(cache_key)` in
    `posts/_post.html.erb`). A fragment cache never sees cookies. There is no
    full-page or HTTP cache of HTML in Prose: its only `Cache-Control: public`
    is ActivityPub JSON.
- **M4's cache inherits one rule:** a cached fragment must never contain
  `context.csrfTokenField` or `csrfMetaTags`. Cached, they would serve one
  visitor's token to every other visitor. The cache's design issue states
  this and tests it.
- **What the framework changes (#302):** no new API. ADR 0029 decision 7's
  rejection and ADR 0032's matching sentences are amended. `cumulus new`'s
  README says where to put `StartFormToken` for public forms. A fixture test
  pins the `Set-Cookie` list of a public page and of a feed.

*Rejected:* fetching the token lazily, when a form is focused. It needs a
JSON endpoint, a Stimulus controller and a second request for every form on
the site. More magic than it's worth.

*Rejected:* exempting the subscribe POST (`Group(formToken: .skip)`) and
checking `Origin` instead. The subscribe POST is low-value: it only ever mails
the address typed. But M4's comments and loves are cookie-authenticated and
need the token, so the exemption would be undone one milestone later.

### 4. One-click unsubscribe: the signed link is the only credential

- `Group(formToken: .skip)` wraps the `unsubscribe` resource only. It sits
  inside the public group, so `GET /unsubscribe` still sets the form token
  and resumes the session (ADR 0029: the filters still run under `.skip`).
- `GET /unsubscribe?token=` renders a confirmation page and changes nothing.
  Mail scanners open links ahead of the reader.
- `POST /unsubscribe?token=` sets `unsubscribedAt` and renders the "done"
  page. It needs no cookie, so the mail provider's RFC 8058 POST
  (`List-Unsubscribe=One-Click` in the body) works. The confirmation page's
  own form posts to the same URL. A second POST changes nothing and keeps the
  first `unsubscribedAt`.
- An invalid link, or a valid one for a deleted subscriber, redirects home
  with the "invalid link" alert, on both GET and POST (#308 decision 1).
- **Email preferences keep the token check.** The preferences page is a GET
  inside the public group, so its PATCH carries the form token that page
  started. The signed link authorises, and the form token stops cross-site
  submission. Only unsubscribe is skipped.

*Rejected:* a form token on the unsubscribe POST. The provider's POST has no
cookie, so one-click would always fail.

*(Amended by ADR 0044: a `Resource` `create:` must return `FormOutcome`,
which is only a 303 or a 422, and RFC 8058 §3.1 forbids a redirect. So the
POST is `Post("unsubscribe", UnsubscribesController.create)` inside the
`.skip` group, beside `Get("unsubscribe", UnsubscribesController.show)`. It
answers 200 with the done page, and the confirmation page's form sets
`data-turbo="false"`.)*

### 5. Resuming a subscriber session is app code

- The framework needs nothing beyond what #209 shipped: `req.signedCookies`,
  `RequestLocal` and `BeforeFilter`.
- `Current.subscriber` is a `RequestLocal<Subscriber?>`, **set on every public
  request**, to `nil` when nobody is signed in. Public pages read it without
  the trap that an unset local gives (ADR 0029 §3). `Current.user` keeps its
  trap, because only `RequireAuthentication` sets it.
- It is declared in `Current+Subscriber.swift`, an extension like `g auth`'s
  `Current+Authentication.swift` (ADR 0035). The two extensions sit side by
  side.
- The lookup is `Subscriber.confirmed` by `_id`: one indexed query, and only
  when the cookie is present. `confirmed` excludes unsubscribed subscribers
  (#308), so unsubscribing ends every session.
- **`Current.identity`** (Prose's `current_identity`: the admin's or the
  subscriber's identity) is fenced to M4. Comments are its only reader.

*Rejected:* `RequestLocal.valueIfSet`, or an optional read added to the
framework. It is a new API to save one `= nil` line in a filter the app
already writes. *(Amended by ADR 0104: `RequestLocal(default:)` exists, and
`Current.user` uses it.)*

### 6. The subscriber cookie: Prose's, kept

- The cookie is named `subscriber_id` and holds the subscriber's id as hex,
  signed. It expires in 20 years. It is `HttpOnly`, `SameSite=Lax`,
  `Path=/`, and `Secure` with the `__Host-` prefix outside development
  (ADR 0029 decision 6). There is no server-side row.
- **Revocation:** unsubscribing or deleting the subscriber (decision 5), or
  rotating `SECRET_KEY_BASE` (which signs everyone out). There is no "sign
  out everywhere": Prose has none for subscribers.
- **M5 must revisit this.** Memberships make the subscriber cookie grant paid
  access, and a stolen cookie that can't be revoked is then worth money. The
  M5 epic carries this as a design question.

*Rejected:* a `SubscriberSession` collection like the admin's `Session`. It is
revocable, but it is machinery for a feature Prose doesn't have, at the cost
of a second query or a lookup on every public request.

### 7. Enumeration and abuse

- The subscribe endpoint answers the same way for a new address and a known
  one: the same redirect and flash, and both enqueue a mail. The timing is
  close, because both cases write and enqueue.
- **M3 adds no rate limit**, in the framework or the port. Prose has none on
  subscribe: its `rate_limit` covers the API, MCP and ActivityPub only, all
  of which are M5. The gap is stated below.

*Rejected:* a framework `rateLimit` filter now. No M3 Prose code uses one. It
belongs with M5's API port, which does.

## Threats

| Threat | Answer |
|---|---|
| Token replay | Unsubscribe: a replay changes nothing (decision 4). Preferences: reusable until it expires, as in Prose. Magic link: single use, because the digest is cleared, and valid for 15 minutes. |
| Token theft from a forwarded mail | Whoever receives the forward can unsubscribe the subscriber or edit their preferences for up to 30 days. Neither link signs anyone in. Accepted, as in Prose. A forwarded magic link works once, within 15 minutes. |
| Forged unsubscribe | Needs an HMAC under the `unsubscribe` key, which is derived from `SECRET_KEY_BASE`. A preferences token or a cookie value doesn't verify. |
| Cross-site subscribe POST | 422: there is no `form_token` cookie that matches. |
| Cross-site preferences PATCH | 422: the form token is checked (decision 4). |
| Mail scanners | GET never changes state: not for the magic link, unsubscribe or preferences. |
| Database read | The magic link is stored as a digest. The unsubscribe and preferences links are stored nowhere. |
| Subscriber cookie theft | `HttpOnly`, `Secure`, `__Host-` and `SameSite=Lax` (ADR 0029). A stolen cookie works until the subscriber unsubscribes or the key rotates. A known gap, fenced to M5 (decision 6). |
| Tampered expiry | The expiry is inside the signed body. |

**Known gaps:**

- no rate limit on subscribe: anyone can make Prose mail a sign-in link to any
  address, as often as they like (Prose has the same gap);
- subscriber cookies can't be revoked one at a time;
- no key rotation for signed messages, as for cookies;
- a token's payload can be read by whoever holds it (the subscriber id only);
- all the gaps ADR 0029 lists for `form_token` now apply to public pages too,
  for example the same token in every form, with no masking.

## Prose's behaviour

| Behaviour | Result |
|---|---|
| `message_verifier("unsubscribe")`, `("email_preferences")`, 30 days | ported, as `SignedMessage` types |
| Magic link: 32 random bytes, 15 minutes, single use, confirms | ported; stored as a digest |
| Magic link used up on GET | **changed**: GET shows a button and POST uses the link |
| Permanent signed `subscriber_id` cookie, resumed with `confirmed` | ported |
| Subscriber sign-out (`DELETE /subscriber_session`) | ported; also resets the form token |
| Same answer for a new and a known address | ported |
| CSRF on every page with `csrf_meta_tags` | ported, on the public group (the token starts with the first page) |
| One-click unsubscribe; GET confirmation page | ported; GET changes nothing |
| `current_identity` | fenced to M4 (comments) |
| Turbo-stream reply to subscribe | M4 (#307 decision 1) |
| Rate limiting on subscribe | not in Prose; no milestone |

## Evidence

Probes, 2026-12-09: Swift 6.4.2, macOS, BSON as checked out in this repo.

- `ObjectId` (`ObjectID` in CumulusData) encodes outside a BSON encoder as
  its 24-character hex string, and decodes from one with `ObjectId.make(from:)`,
  which throws on bad text (`BSON/Types/Primitives.swift`). Inside a JSON
  payload, a bad id therefore fails to decode, and `verify` returns `nil`.
- `Duration.seconds(30 * 86_400)` converts with `components.seconds` to a
  `TimeInterval`: `Date(1_800_000_000) + lifetime` gave `1_802_592_000`.
- No checked-out dependency declares `SignedMessage`. ADR 0024's pin test
  checks the name against Foundation and Vapor when #301 adds it.
- **Not probed:** the Swift samples as a whole, Linux, browsers and real mail
  providers' one-click POSTs.

## Rails analogue and the divergence

`Rails.application.message_verifier(name)` with `generate(expires_in:)` and
`verified`; `cookies.signed.permanent`; `protect_from_forgery` with
`csrf_meta_tags`; `Current` attributes. The differences:

- The purpose is a Swift type that also names the payload's type, not a
  string with a value marshalled behind it.
- Every signed message expires.
- `verify` is total: `nil` for every failure, with no
  `InvalidSignature` exception.
- The form token starts on routes the app names (now the whole public group),
  not as a side effect of rendering `csrf_meta_tags`.

## Consequences

- **#301 (framework):** `SignedMessage`, `sign(with:now:)` and
  `Secrets.verify(_:as:now:)` in CumulusCore, with a key cache per purpose.
  Its acceptance criteria hold, written with the types from decision 1: `as:`
  takes a `SignedMessage` type, and "a payload of the wrong type" becomes
  "a payload that does not decode as the type".
- **#302 (framework):** no new API (decisions 3 and 5). It amends ADR 0029
  decision 7 and ADR 0032. It pins public-page and feed cookies with
  `TestBrowser` fixture tests, the cross-site POST outcome, and a `.skip`
  `Resource` in `cumulus routes`. It updates `cumulus new`'s README. Its
  "framework API for a second identity kind or cookie lifetime" criterion is
  struck, citing decisions 5 and 6.
- **#307 (port):** `authTokenDigest` and its sparse unique index; the magic
  link with GET and POST; `ResumeSubscriberSession`; `Current+Subscriber.swift`;
  the public group gains `StartFormToken`; feeds move to their own group.
- **#308 (port):** `UnsubscribeLink`, the `.skip` group, GET and POST.
  `EmailPreferencesLink` is #312's.
- **M4:** the fragment-cache rule (decision 3) and `Current.identity`
  (decision 5).
- **M5:** revocable subscriber sessions (decision 6) and rate limiting
  (decision 7).
- **No new dependency.** HMAC, HKDF and SHA-256 come from swift-crypto, which
  Vapor already brings in. CumulusCore only.
