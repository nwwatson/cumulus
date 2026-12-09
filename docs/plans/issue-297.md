# Issue #297: Mail: mailers that render HTML and text templates into a message, with headers and absolute URLs

Planned 2026-12-09 against `origin/master` at 5049dd7 (the branch is level
with it). ADR 0042 (`docs/adr/0042-mail.md`) is accepted and is the design;
where this plan and the ADR disagree, the ADR is right and the plan is wrong.

## Understanding

Build the first working half of CumulusMail as ADR 0042 designs it:

- `Mail`, a rendered, `Codable` value with one recipient, a subject, an HTML
  part, a text part and one optional typed header (`listUnsubscribe`). Its
  initializer takes a `Template` and a `TextTemplate` and renders both at
  once with the empty `RenderContext()`.
- `BaseURL` and `app.cumulus.baseURL` in CumulusCore, the one setting
  absolute URLs come from, with a boot refusal when it is unset outside
  development and testing.
- The delivery seam the acceptance criteria need in order to be tested:
  `app.cumulus.mail` / `req.mail` (`MailService` with `delivery` and
  `defaultFrom`), `MailDelivery` with its final signature,
  `MailDeliveryError`, `Mail.deliverNow(on:)`, and `LogDelivery` as the
  default delivery (the getter needs a value to return).
- A mailer in CumulusFixtures compiled by the real plugin, and
  `Tests/CumulusMailTests`.

The issue was drafted before the ADR. Its sketch (`struct X: Mailer`) is
superseded: there is no `Mailer` protocol (ADR 0042 decision 1). Several
acceptance criteria were also written before the ADR and are answered
differently by it. This table is the interpretation the plan is written
against.

| # | Criterion | How the ADR answers it | Plan |
|---|---|---|---|
| 1 | Both parts rendered, HTML inside its layout; `mailRendersBothParts` | Decisions 2, 3, 5 | Implement |
| 2 | HTML escapes, text does not | Existing `HTMLBuffer` / `TextBuffer` (ADR 0012); no new code | Tests only |
| 3a | A mail with no `from` takes the configured default | Decision 5: `Mail` has no `from`; `defaultFrom` is filled in at delivery | Implement |
| 3b | No default and no `from` fails with a typed error naming the setting; `missingFromIsRefused` | **Not answered.** The ADR declares `defaultFrom: EmailAddress { get nonmutating set }` and never says what it is when unset; `MailDeliveryError` has no case for it | **Gap A, see ADR Coverage** |
| 4a | Headers reach the message verbatim; `headersArePreserved` | Decision 5: no `headers` dictionary (rejected by name); the one header is `listUnsubscribe`, which emits the RFC 8058 pair | Implement for `listUnsubscribe` |
| 4b | A header name or value with CR or LF is refused with a typed error; `headerInjectionIsRefused` | **Not answered.** A header *name* cannot be set under decision 5, so only the value applies; no refusal, error or check point is designed | **Gap B** |
| 5 | Recipient address or subject with CR or LF refused the same way | **Not answered** | **Gap B** |
| 6 | Renders with no `Request`; a request-only member is a compile error or the ADR's stated refusal | Decision 3: the empty context. `flash`, `csrfTokenField`, `csrfMetaTags` and `importmapTags` are empty; the ADR states neither a compile error nor a refusal ("Nothing enforces that") | Implement and pin the empty values. No refusal is built |
| 7 | Base-URL setting; production boot fails naming it; development default | Decision 4 | Implement |
| 8 | `assetPath` in a mail template yields an absolute URL | **Decided against.** Decision 3 and Consequences: it returns `/assets/<name>`, relative, and nothing changes until a mail needs an asset | **Not implemented.** Pin the relative value so a later change is deliberate |
| 9 | A mailer can decline; delivering a declined mail is a no-op; `declinedMailIsNotDelivered` | Decision 1: the method returns `Mail?` and the caller writes `mail?.deliverNow(on:)` | Implement (it is optional chaining; the test proves no delivery happens) |
| 10 | Golden test if codegen changed, else say no compiler change | Decision 2: "No compiler change is needed" | Confirmed by probe (below). No golden |
| 11 | `Tests/CumulusMailTests` exists | | Create |

Two things to tell the reviewer up front, because they differ from the issue
text: criterion 8 is not met on purpose (the ADR decided the opposite), and
criterion 6 is met by pinning empty values, not by a refusal. The PR body
must say both and cite decision 3.

**No compiler change, probed.** With the template compiler built from
371d023 (`Sources/CumulusTemplates`, `Sources/cumulus-template-compiler` and
`Sources/CumulusView` have no diff between 371d023 and 5049dd7), these four
files compiled with no diagnostic:

| View path | Generated declaration |
|---|---|
| `welcome_mailer/welcome.html` (with `@layout(Layouts.Mailer(siteName: "Fixture"))`, `style={ "color: \(accent);" }`, `<MailerCtaButton … />`) | `struct WelcomeMailerWelcome: Template` |
| `welcome_mailer/welcome.text.txt` | `struct WelcomeMailerWelcomeText: TextTemplate` |
| `layouts/mailer.html` | `extension Layouts { struct Mailer: Layout` |
| `components/mailer/cta_button.html` | `struct MailerCtaButton: Template` |

A layout's body is `@children`, not `{ children }` (the latter compiles with
a "never renders '@children'" warning and discards the body).

## Milestone

M3 (PRD §5: "CumulusMail + SendGrid … a scheduled newsletter reaches a real
inbox"). The Prose need: `prose-rails/app/mailers/` has
`SubscriberMailer`, `NewsletterMailer`, `PostNotificationMailer` and
`DigestMailer`, each rendering an HTML view inside `layouts/mailer.html.erb`
or `layouts/newsletter_mailer.html.erb` plus a text view, with absolute
links from `default_url_options` and, for list mail, the `List-Unsubscribe`
pair. #298, #299, #300, #303 and the ports #307, #308, #310, #312 and #313
all build on the types this issue adds.

## ADR Coverage

ADR 0042 covers most of the surface. **Two pieces of app-developer-facing
behaviour that the issue demands have no ADR coverage and need
`/design-api`** (an extends-record on 0042; the next free number is 0043, and
no open PR claims it). The plan does not design them. Step 1 is that record.

| Public addition | Covered by |
|---|---|
| `EmailAddress: Codable` | ADR 0042 "The framework types" |
| `Mail` (`to`, `subject`, `html`, `text`, `listUnsubscribe`, the rendering `init`) | "The framework types"; decisions 2, 3, 5 |
| `Mail.deliverNow(on:) async throws(MailDeliveryError)` | "The framework types"; decision 6 |
| `MailService` (`delivery`, `defaultFrom`), `app.cumulus.mail`, `req.mail` | "The framework types" |
| `MailDelivery.deliver(_:from:client:logger:)` | Decision 7 |
| `MailDeliveryError` with `rejected`, `unavailable`, `transport`, `notWritten` | "The framework types" |
| `LogDelivery`, `.log`, and `.log` as the default | Decision 7 |
| `BaseURL`, `BaseURL.init(_:) throws(BaseURLError)`, `absolute(_:)`, `app.cumulus.baseURL` | "The framework types"; decision 4 |
| `BaseURLError` | Named by the ADR; its cases are not listed. The plan treats the cases as implementation of a named type (Order of Operations, step 2) |
| Mail views as ordinary templates, `<action>.text.txt` | Decision 2 |
| Declining by returning `Mail?` | Decision 1 |

**Gap A: an unset `defaultFrom` (criterion 3b). Needs `/design-api`.**
The ADR gives `defaultFrom` a non-optional getter and no default value, and
`deliverNow` throws only `MailDeliveryError`, which has no fitting case.
Facts the record must respect:

- The getter cannot throw. The choices are an optional type (which changes
  the ADR's spelling), a trap on read, a documented default, or a boot
  refusal like the base URL's. The criterion asks for a typed error at send
  time that names the setting.
- `deliverNow` has typed throws. Whatever is thrown is a `MailDeliveryError`
  case or the function's signature changes.
- #300's job maps `MailDeliveryError.rejected` to `UnretryableError`
  (decision 6). A missing sender must not be retried five times either, so
  the record must say which side of that line the new error is on.

**Gap B: refusing CR and LF in the recipient, the subject and
`listUnsubscribe` (criteria 4b and 5). Needs `/design-api`.** Facts the
record must respect:

- `Mail.init` and `EmailAddress.init` do not throw in the ADR, and every
  mailer method in it returns `Mail` or `Mail?` without `throws`. A throwing
  initializer changes every mailer signature and #303's generated shape.
- `Mail` is `Codable` with public `var` members, and #300 decodes it from a
  stored job. A check made only at construction does not cover a mutated or
  decoded mail. `deliverNow` is the one point every send passes, including
  the queued one.
- The same injection applies to `EmailAddress.name` and to `defaultFrom`
  (#298's file adapter writes `From:` and `To:` lines). The criteria name
  only the address and the subject; the record should cover all five fields.
- The scan must be over Unicode scalars or UTF-8 bytes. Probed on Swift
  6.4.2: `"a\r\nb".contains("\n")` is `false`, because `"\r\n"` is one
  `Character`; `unicodeScalars.contains { $0 == "\n" || $0 == "\r" }` and
  `utf8.contains(10)` are `true`.
- "Header name" in criterion 4b has no meaning under decision 5: the name is
  fixed by the framework.

One shape that satisfies these facts, offered to the record and not binding
on it: `defaultFrom` becomes `EmailAddress?` (nil until set);
`MailDeliveryError` gains `noSender` (its description names
`app.cumulus.mail.defaultFrom`) and `unsafeHeaderValue(field:)` with a small
`enum` naming the field; both are checked in `deliverNow` before the adapter
is called, and both are unretryable.

**Not gaps, but stated so nobody looks for them:** criterion 8 (absolute
`assetPath`) and the "refusal" half of criterion 6 are decided against by
decision 3. No API is added for either.

## Files to Touch

Framework:

- `Package.swift` — `CumulusMail` gains `.product(name: "Vapor", package: "vapor")` (for `Application`, `Request`, `Client`, `Logger`; no new package). `CumulusFixtures` gains `"CumulusMail"`. New test target `CumulusMailTests` (`CumulusMail`, `CumulusCore`, `CumulusView`, `VaporTesting`; `strictWarnings`). `CumulusFixturesTests` gains `"CumulusMail"`. The `CumulusQueue` edge is #300's, not this issue's.
- `Sources/CumulusCore/BaseURL.swift` (new) — `BaseURL`, `BaseURLError`, `app.cumulus.baseURL`, its storage key, and the boot handler.
- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — `routes(_:)` installs the base-URL boot handler once per application (the only call every app makes; CumulusCore has no other hook).
- `Sources/CumulusCore/Routing/RoutePath.swift` — the doc comment's "Absolute URLs wait on #118" gains a pointer to `BaseURL.absolute(_:)`. No code change.
- `Sources/CumulusCore/Cumulus.swift` — the namespace doc comment lists `app.cumulus.baseURL` and `app.cumulus.mail`. No code change.
- `Sources/CumulusMail/Mail.swift` — `EmailAddress` becomes `Codable`; `MailMessage` is deleted and replaced by `Mail` (nothing else in `Sources/` or `Tests/` references `MailMessage`); the old `MailDelivery` moves out.
- `Sources/CumulusMail/MailDelivery.swift` (new) — the protocol with its final signature, `MailDeliveryError`, `LogDelivery` and `static var log`.
- `Sources/CumulusMail/MailService.swift` (new) — `MailService`, `Application.Cumulus.mail`, `Request.mail`, storage keys.
- `Sources/CumulusMail/Mail+Delivery.swift` (new) — `deliverNow(on:)` and the `package` header list the adapters share.
- `Sources/CumulusView/RenderContext.swift` — **doc comments only**: the type's history line and `assetPath`'s comment say that a mail renders with the empty context and that the path is relative there (ADR 0042 decision 3). No member is added; the growth policy holds.

Fixture app:

- `Sources/CumulusFixtures/Mailers/NoteMailer.swift` (new) — the fixture mailer.
- `Sources/CumulusFixtures/views/note_mailer/shared.html` (new) — `NoteMailerShared`.
- `Sources/CumulusFixtures/views/note_mailer/shared.text.txt` (new) — `NoteMailerSharedText`.
- `Sources/CumulusFixtures/views/layouts/mailer.html` (new) — `Layouts.Mailer`.
- `Sources/CumulusFixtures/views/components/mailer/cta_button.html` (new) — `MailerCtaButton`.
- `Sources/CumulusFixtures/README.md` — inventory entries for the above.

Generated app (forced by the boot refusal; see Risks):

- `Sources/cumulus/AppTemplate/app/config/configure.swift` — sets `app.cumulus.baseURL` from `APP_URL` when the variable is present.
- `Sources/cumulus/AppTemplate/compose.yaml` — `APP_URL: http://localhost:8080` under the app's `environment`.
- `Sources/cumulus/AppTemplate/.env.example` — an `APP_URL` paragraph in the file's existing style.
- `Sources/cumulus/AppTemplate/README.md` — the Deploy section names `APP_URL`.

Tests:

- `Tests/CumulusMailTests/MailTests.swift` (new), `MailDeliveryTests.swift` (new), `MailTestSupport.swift` (new).
- `Tests/CumulusCoreTests/BaseURLTests.swift` (new).
- `Tests/CumulusFixturesTests/FixtureMailerTests.swift` (new).
- `Tests/CumulusCoreTests/SignedCookiesTests.swift`, `SecretsTests.swift`, `FormTokenTests.swift` — their production-environment helpers (`withCookieApp`, the inline app at `SecretsTests.swift:136`, `withTokenApp`) set a base URL; any other suite the full run shows failing gets the same one line.
- `Tests/CumulusCLITests/NewCommandTests.swift` — pins for the new template lines; `APP_URL` added to the environment of the two `--env production` runs in `seedGeneratedDatabase` (near lines 1260 and 1269).
- `Tests/CumulusDataTests/PublicTypeNameTests.swift` — only if adding `Sources/CumulusMail` to `sourceDirectories` is a two-line change (step 9).

Docs:

- `docs/adr/0043-….md` (new, written by `/design-api`, step 1) and `docs/adr/README.md`'s index line.
- `.claude/skills/cumulus-conventions/SKILL.md` — a short mail section (this file and `///` are the app-developer docs).
- `docs/issues/m3/README.md` — tick #297 (line 136 on master).
- `.claude/agent-memory/` — committed on purpose; stage explicit paths if any agent wrote there.

## Order of Operations

0. `git fetch origin && git rev-list --left-right --count HEAD...origin/master`; rebase if behind.

1. **Done:** Gaps A and B are settled by
   `docs/adr/0043-mail-sender-and-header-safety.md` (accepted 2026-12-09). It
   lands in the same PR. Steps 2 to 7 can implement the 0043 spelling directly:
   `defaultFrom: EmailAddress?` and the `MailDeliveryError` cases. Skip the
   placeholder function described in step 5.

2. **`BaseURL` (CumulusCore).**
   - `public struct BaseURL: Sendable, Equatable`, `public init(_ string: String) throws(BaseURLError)`.
     Parse by hand, not with `URLComponents` (recent Foundation
     percent-encodes invalid input instead of returning `nil`, and Linux is
     no longer checked by CI). Accept exactly: scheme `http` or `https` (any
     case, stored lower-case), `://`, a host of ASCII letters, digits, `-`
     and `.` (non-empty, stored lower-case), an optional `:port` of 1 to 5
     digits in 1...65535, and an optional single trailing `/`, which is
     dropped. Refuse everything else: another scheme, userinfo, a path,
     query or fragment, whitespace or control characters, an empty host, a
     bracketed IPv6 literal (no Prose need).
   - `public func absolute(_ path: RoutePath) -> String` returns the stored
     origin followed by `path.description` (which always starts with `/`).
   - `public enum BaseURLError: Error, Equatable, CustomStringConvertible`
     with `notAnOrigin(value: String)` and `notSet(environment: String)`.
     The second description names `app.cumulus.baseURL` and shows the line
     to add. Model the wording on `SecretsError`.
   - `extension Application.Cumulus { public var baseURL: BaseURL { get nonmutating set } }`
     over a private `StorageKey`. The getter returns the stored value, else
     `http://localhost:8080`.
   - `BaseURLBootHandler: LifecycleHandler`, sync `didBoot` only (as
     `AssetBootHandler` explains): throws `BaseURLError.notSet` when the
     storage is empty, the environment is neither `.development` nor
     `.testing`, and `AssetBootHandler.isAssetsCommand(application.environment.arguments)`
     is false. `routes(_:)` installs it behind a once-per-application
     storage flag, as `Assets.configure()` guards itself.
   - Interpretation flagged for review: the ADR says "a production boot
     fails"; the plan refuses in every environment other than development
     and testing, which is what `MONGO_URL` and `SECRET_KEY_BASE` already do
     and what "defaults … in development and testing" implies.
   - Verify: `swift test --filter BaseURLTests`.

3. **Repair what the boot refusal breaks in this repo.** Run the full suite;
   each failure is a non-development app that calls `routes(_:)` and boots.
   Give its helper `app.cumulus.baseURL = try BaseURL("https://example.test")`.
   Known sites are listed under Files to Touch. Do not weaken the handler
   to make them pass.

4. **Generated app.** In `AppTemplate/app/config/configure.swift`, before
   `routes(_:)`, add a commented block and
   `if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }`.
   Do not write the ADR's `?? "http://localhost:8080"` form here: it sets the
   value in production and so can never fail the boot. Add `APP_URL` to
   `compose.yaml`, `.env.example` and the README. Update `NewCommandTests`.
   Verify: `swift test --filter CumulusCLITests`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.

5. **`Mail` and `EmailAddress` (CumulusMail).** Add the Vapor product to the
   target. `EmailAddress: Codable, Sendable, Equatable`, members unchanged.
   `public struct Mail: Codable, Sendable, Equatable` with the ADR's five
   stored `var`s and
   `init(to:subject:html: some Template, text: some TextTemplate, listUnsubscribe: String? = nil)`,
   which stores `html.renderedHTML()` and `text.renderedText()` (both default
   to `RenderContext()`). Add `package var headers: [(name: String, value: String)]`:
   empty when `listUnsubscribe` is nil, else `List-Unsubscribe: <url>` then
   `List-Unsubscribe-Post: List-Unsubscribe=One-Click`, in that order. It is
   `package` so #298 and #299 share one spelling of the pair and no public
   API is added. Every public declaration gets `///` with its Rails analogue.
   Verify: `swift test --filter MailTests`.

6. **The delivery seam (CumulusMail).**
   - `MailDelivery` with the ADR's signature; `MailDeliveryError: Error, Sendable`
     with the ADR's four cases and a `CustomStringConvertible` description.
   - `LogDelivery: MailDelivery` and `extension MailDelivery where Self == LogDelivery { static var log }`.
     It logs recipient, subject and the text part at `.info` and never the
     HTML part. #298 keeps its own criteria and tests for it.
   - `MailService: Sendable` holding the application (`package let`), with
     `delivery` (default `.log`) and `defaultFrom` over storage keys;
     `Application.Cumulus.mail` and `Request.mail`.
   - `Mail.deliverNow(on:)`: resolve the sender, then
     `try await mail.delivery.deliver(self, from: from, client: application.client, logger: application.logger)`.
     Until step 8 the unset-sender path and the CR/LF check are one clearly
     marked private function with a `// ADR 0043` comment and no behaviour
     the record has not decided.
   - Verify: `swift test --filter MailDeliveryTests` (the cases not waiting on step 8).

7. **Fixture mailer.** `struct NoteMailer { var baseURL: BaseURL }` with
   `shared(_ note: Note, to recipient: EmailAddress) -> Mail` (subject from
   the note's title; link `baseURL.absolute(Routes.notes.path(note.title).query(["ref": "mail", "to": recipient.address]))`,
   so the URL carries an `&`; `listUnsubscribe` set to an absolute URL) and
   `digest(_ notes: [Note], to:) -> Mail?`, which returns `nil` for an empty
   list. The HTML view uses `@layout(Layouts.Mailer(siteName: …))` and
   `<MailerCtaButton url={ link } label="…" />`; the layout takes
   `siteName: String, children: Slot` and renders `@children`.
   **The mail layout and views must not read `Current.site`**: a
   `RequestLocal` read outside a request traps and kills the test process.
   Leave `layouts/public.html` untouched (`FixtureTemplateTests` pins its
   bytes). Update the fixture README. Verify: `swift build`, then
   `swift test --filter FixtureMailerTests`.

8. **Apply ADR 0043 decisions 1–4** in CumulusMail:
   - `defaultFrom: EmailAddress?`, nil until set.
   - `MailDeliveryError` gains `noSender` (its description names
     `app.cumulus.mail.defaultFrom`) and `unsafeHeaderValue(field:)`, and
     conforms to `Equatable` and `CustomStringConvertible`.
   - `MailHeaderField` with cases `toAddress`, `toName`, `fromAddress`,
     `fromName`, `subject` and `listUnsubscribe`.
   - In `deliverNow`, before the adapter: resolve the sender, then refuse any
     scalar of category `Cc` other than U+0009, scanning `unicodeScalars`.
   - Tests: `missingFromIsRefused`, `headerInjectionIsRefused` (CR, LF, CRLF
     and NEL), recipient address and name cases, subject, `listUnsubscribe`,
     tab allowed, and the error never containing the value.

   The `deliverLater` scan and the unretryable mapping (decision 5) belong to
   #300 and are not built here.

9. **Name check.** `BaseURL` and `BaseURLError` are scanned by
   `PublicTypeNameTests` already (it walks `Sources/CumulusCore`). For
   CumulusMail's names, add `Sources/CumulusMail` to `sourceDirectories` if
   that needs only the directory and an import entry; otherwise leave the
   test alone, state the hand probe in the PR body, and file a follow-up.
   Probed while planning, against Foundation only: `Mail`, `BaseURL`,
   `MailService`, `LogDelivery`, `MailDeliveryError` and `BaseURLError` are
   all "cannot find type". A grep of every package checkout finds only
   `X509.EmailAddress` (swift-certificates), a name already on master.

10. **Docs.** SKILL.md mail section: a mailer struct, the two view files and
    their type names, `app.cumulus.baseURL` with `APP_URL`,
    `app.cumulus.mail.defaultFrom`, `Mail?` to decline, and two warnings:
    mail templates get the empty context (relative `assetPath`, empty flash
    and token), and must not read a `RequestLocal`. `RenderContext` doc
    comments as listed.

11. `swift format`, `bin/check`, `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`,
    and a `swift:6.2-noble` container build and test of `CumulusMailTests`,
    `BaseURLTests` and `FixtureMailerTests` on the container's own filesystem
    (typed throws through `any MailDelivery`, and the hand parser, are new
    to Linux here).

12. **Ledger and PR.** Tick line 136 of `docs/issues/m3/README.md`
    (`- [ ] #297 — Mail: mailers, HTML and text parts, headers, absolute URLs`)
    in the same PR, and add a box for each follow-up filed. The PR body
    states: the `bin/check` result; that no compiler change was needed (ADR
    0042 decision 2, with the probe table above); that criterion 8 is not
    met and criterion 6 is met by empty values, both per decision 3; and the
    prose-swift consequence under Risks.

## Test Strategy

Swift Testing throughout. No MongoDB is needed by any test here, so none is
gated. No golden files: the compiler does not change.

`Tests/CumulusMailTests` — hand-written `Template` and `TextTemplate`
conformers in `MailTestSupport.swift` (the idiom of `FlashTests`'
`FlashPage` and `FlashRobots`), and a test-local `MailDelivery` backed by an
actor that records `(mail, from)`. The recording `Outbox` is #298's.

- Suite `MailTests`:
  - `mailRendersBothParts` — `html` and `text` equal the conformers' output.
  - `htmlPartEscapesInterpolation` — a value `<b>&"` arrives as `&lt;b&gt;&amp;&quot;`.
  - `textPartIsNotEscaped` — the same value arrives unchanged.
  - `mailRendersWithTheEmptyContext` — a conformer writing `context.flash.notice`,
    `context.csrfTokenField`, `context.csrfMetaTags`, `context.importmapTags`
    and `context.assetPath("logo.png")` yields empty strings and
    `/assets/logo.png`. This pins decision 3 (criteria 6 and 8).
  - `headersArePreserved` — `listUnsubscribe` is stored unchanged, and
    `headers` is exactly the two-line pair, in order; `nil` gives no headers.
  - `mailRoundTripsThroughCodable` — JSON encode then decode equals the original (what #300 relies on).
- Suite `MailDeliveryTests` (bare `withApp`, no routes, no request):
  - `defaultFromIsUsed` — the recording delivery sees the configured `defaultFrom`.
  - `defaultDeliveryIsLog` — `app.cumulus.mail.delivery is LogDelivery`, and `deliverNow` through it does not throw.
  - `declinedMailIsNotDelivered` — `let mail: Mail? = nil; try await mail?.deliverNow(on: app.cumulus.mail)` records nothing, and a non-nil mail records one.
  - `deliveryErrorPropagates` — a delivery throwing `.unavailable(status: 503)` surfaces as that case.
  - `requestMailIsTheApplicationService` — `req.mail` and `app.cumulus.mail` read the same delivery.
  - After step 8: `missingFromIsRefused`, `headerInjectionIsRefused`,
    `recipientWithLineBreakIsRefused`, `subjectWithLineBreakIsRefused`. Each
    runs with `"\r"`, `"\n"` and `"\r\n"`; the `"\r\n"` case is the one that
    fails against a `Character`-based scan. Each asserts the recording
    delivery was not called.

`Tests/CumulusCoreTests/BaseURLTests.swift`:

- Accepts `http://localhost:8080`, `https://example.com`, `HTTPS://Example.COM` (normalised), and a trailing `/`.
- Refuses, each as `.notAnOrigin`: `ftp://x`, `example.com`, `https://`, `https://a/b`, `https://a?x=1`, `https://a#f`, `https://user@a`, `https://a:0`, `https://a:70000`, `https://a b`, a value containing `\n`.
- `absoluteJoinsOriginAndPath` — with a real `RoutePath` from a test route table, including `.query(…)`; no `//` after a trailing-slash origin.
- `defaultsInDevelopmentAndTesting` — both read `http://localhost:8080` and boot.
- `productionBootWithoutBaseURLFails` — `Application.make(Environment(name: "production", arguments: ["App"]))`, `routes(_:)`, then `app.testing()` (which runs the sync boot) throws `BaseURLError.notSet`, and its description contains `app.cumulus.baseURL`. Pass arguments explicitly: `.production`'s default arguments are the test runner's.
- `productionBootWithBaseURLSucceeds`; `assetsCommandIsExempt` (arguments `["App", "assets", "build"]`); `stagingIsRefusedToo`.
- Shut every app down with `asyncShutdown()`, including the ones whose boot threw.

`Tests/CumulusFixturesTests/FixtureMailerTests.swift` (through the real plugin):

- `sharedMailRendersInsideItsLayout` — from a bare `withApp` with no `configure` and no request; pins the whole `html` and `text` strings, as `FixtureTemplateTests` pins bodies.
- `linksAreAbsolute` — both parts contain `http://localhost:8080/notes/…`; after setting `app.cumulus.baseURL` to `https://fixture.example`, they contain that origin.
- `compiledHTMLEscapesAndTextDoesNot` — a note title `<Ada & Co>`: the HTML part has `&lt;Ada &amp; Co&gt;` and `&amp;to=` in the `href`; the text part has `<Ada & Co>` and `&to=`.
- `emptyDigestDeclines` — `digest([], to:)` is `nil`.
- Build `Note` values in memory; do not touch the `notes` collection.

Existing tests that change, and why that is not a regression:

- The production helpers in `SignedCookiesTests`, `SecretsTests` and `FormTokenTests` gain one line. Their assertions are unchanged; a production app must now say where it is served.
- `NewCommandTests` gains pins for `APP_URL`, and two production runs gain the variable.
- No golden under `Tests/CumulusTemplatesTests/Goldens/` or `Tests/CumulusCLITests/Goldens/` changes. If one does, stop: something outside the plan moved.

Mutant checks to run and list in the PR body: `Mail.init` rendering the
text part through `HTMLBuffer.escape` (kills `textPartIsNotEscaped`);
`absolute` dropping the origin (kills `linksAreAbsolute`); the boot handler
ignoring the environment (kills `defaultsInDevelopmentAndTesting`); the
line-break scan written as `contains("\n")` (kills the `"\r\n"` cases).

## Non-Goals

- **No `Mailer` protocol, base type or macro** (decision 1), and no `from`, `cc`, `bcc`, reply-to, `headers` dictionary or metadata on `Mail` (decision 5).
- **No `RenderContext` member, no mail context type, no absolute `assetPath`** (decision 3). Doc comments only.
- **No change to `Sources/CumulusTemplates`, the plugin, or any golden.**
- **No `deliverLater`, no `DeliverMailJob`, no CumulusMail → CumulusQueue edge** (#300).
- **No `.file` delivery, no recording `Outbox`, no `SentMail.linkPaths`** (#298); no SendGrid (#299); no `cumulus g mailer` (#303).
- **No production refusal of the `.log` delivery** (decision 7). Neither #298's nor #299's draft lists it; say so on #298 so it is owned.
- **No mail lines in the generated app** beyond `APP_URL`. Delivery selection in `configure.swift` and `tmp/mail` in `.gitignore` are #298's.
- **No edit to prose-swift.** Its `APP_URL` line is a `/port` change (#307, or pulled forward; see Risks).
- **No request-`Host` handling, no `config.hosts`** (#195 closes on the ADR).
- **No address syntax validation** beyond what the step 1 record decides for line breaks.
- **Do not design Gaps A and B in the PR.** If `/design-api` has not landed, step 8 waits.
- **No edit to ADR 0042.** It is accepted; corrections go in the extends-record.

## Risks

- **The boot refusal reaches every non-development app, not only apps that
  send mail.** That is the ADR's stated rule and it is why the generated app
  and three core test helpers change in this PR. **prose-swift's production
  boot (`docker compose up`, the M1 and M2 demo scripts) will fail with
  `BaseURLError.notSet` as soon as the main cumulus checkout it depends on
  includes this change.** ADR 0042 assigns the prose-swift line to #307. The
  owner should either pull that one line forward with `/port` right after
  this merges, or accept the gap until #307. Say this in the PR body. If the
  owner prefers the refusal to apply only once something asks for the base
  URL, that is a change to decision 4 and belongs in the step 1 record, not
  in the implementation.
- **Step 1 can stall the issue.** Fallback: open the PR with steps 2 to 7
  and 9 to 12, leave criteria 3b, 4b and 5 unticked on the issue, and land
  step 8 as a second PR against #297 once the record is accepted. The issue
  does not close on the first PR in that case, and the ledger box is ticked
  by the second.
- **Size.** This is three pieces: a CumulusCore setting with a boot rule and
  a generator change; the CumulusMail types; the fixture. If review asks for
  a split, the order is CumulusCore plus generator first, then CumulusMail
  plus fixture.
- **Typed throws through an existential.** `any MailDelivery` calling a
  `throws(MailDeliveryError)` requirement compiles on 6.4; it is unprobed on
  6.2.4-noble. Step 11's container run is the check. Do not change `some` to
  `any` on a route parameter anywhere while there (a known 6.2.4 hang).
- **`Mail.init` taking `some Template` with internal generated types** works
  because the generic is specialised at the call site in the app module;
  the fixture's views stay internal and the tests use
  `@testable import CumulusFixtures`, as they do today.
- **Plugin output names.** New view files add generated files named for
  their types; SwiftPM needs unique basenames, and type-named outputs
  collide ignoring case on APFS. `NoteMailerShared`, `NoteMailerSharedText`,
  `Layouts.Mailer` and `MailerCtaButton` collide with nothing in the fixture
  today; check again if the names change.
- **`style={ "…\(x)…" }` attributes** (every Prose mail view) compile to
  `buffer.escaped(…)` and need no `SafeCSS`. That was probed for an
  attribute only; a `<style>` element is ADR 0021's different path. The
  fixture need not use either.

## Complexity Assessment

**high** — agrees with the label. The mail code itself is small and needs no
compiler work, but the issue carries a second subsystem (a CumulusCore
setting whose boot rule changes the generated app, its compose file and
existing production tests), two behaviours that need a design record before
they can be written, and a consequence for prose-swift's deploy.
