---
name: cumulus-mail-facts
description: Facts for planning CumulusMail work (ADR 0042, #297–#300, #303, mail ports) — what the ADR leaves undesigned, the acceptance criteria it overrides, the compiler probe for mail view names, the CRLF Character trap, and the blast radius of the base-URL boot refusal
metadata:
  type: project
---

Read and probed 2026-12-09 while planning #297 (master 5049dd7, Swift 6.4.2
macOS; nothing here was run on Linux).

**ADR 0042 vs the M3 mail issue bodies.** #297–#300 were drafted before the
ADR; their headers say only that the ADR supersedes the *sketch*. The
acceptance criteria still carry pre-ADR ideas the ADR decided against:
a `headers` dictionary (ADR: one typed `listUnsubscribe`), a `from` on the
mail (ADR: `defaultFrom` at delivery), absolute `assetPath` in mail
(ADR decision 3: relative, nothing changes), a refusal for request-only
context members (ADR: they render empty), an "inline mode" for tests
(ADR: none). Build a criterion-by-ADR table first.

**What ADR 0042 leaves undesigned** (flagged for `/design-api` in the #297
plan; check `docs/adr/` for an extends-record before planning #298–#300):
what `defaultFrom` is when unset and the error for it; any refusal of CR/LF
in recipient, subject or `listUnsubscribe` (`Mail.init` and
`EmailAddress.init` do not throw, `MailDeliveryError` has four cases);
`BaseURLError`'s cases; who refuses a production boot while the delivery is
`.log` (decision 7 says it happens, no draft lists it).

**Probed**
- Mail views need no compiler change: `x_mailer/a.html` → `XMailerA:
  Template`, `x_mailer/a.text.txt` → `XMailerAText: TextTemplate`,
  `layouts/mailer.html` → `Layouts.Mailer`, `components/mailer/cta_button.html`
  → `MailerCtaButton`. `style={ "…\(x)…" }` on an attribute compiles to
  `buffer.escaped(…)`.
- The compiler tool's third argument is the **view-relative path**
  (`welcome_mailer/welcome.html`), not the views directory; giving a
  directory yields a type named after the whole path and `Template` for a
  `.txt`.
- A layout renders its body with `@children`; `{ children }` only warns.
- `"a\r\nb".contains("\n")` is `false` (`"\r\n"` is one `Character`). Any
  line-break check scans `unicodeScalars` or `utf8`, and its tests include
  the `"\r\n"` input.
- Foundation alone declares none of `Mail`, `BaseURL`, `MailService`,
  `LogDelivery`, `MailDeliveryError`, `BaseURLError`. swift-certificates has
  `X509.EmailAddress`.

**Boot-refusal blast radius.** CumulusCore's only hook every app passes is
`app.cumulus.routes(_:)`; a boot rule installed there reaches every
non-development app. For a new required setting that means: the production
helpers in `SignedCookiesTests`, `SecretsTests`, `FormTokenTests`; the
generated app (`configure.swift`, `compose.yaml`, `.env.example`, README,
`NewCommandTests`' two `--env production` runs); `bin/check-docker`; and
prose-swift's compose deploy, which depends on the main cumulus checkout.
`MONGO_URL` and `SECRET_KEY_BASE` are the precedent for "every environment
other than development and testing", and both exempt the `assets` command.

**Fixture.** Mail views must not read a `RequestLocal` (`Current.site`): it
traps outside a request. `layouts/public.html` reads it, so a mail layout is
a separate file. CumulusMailTests has no plugin: hand-written `Template`
conformers there, compiled views in CumulusFixtures.

Related: [[cumulus-queue-facts]], [[cumulus-vapor-http-and-boot-facts]],
[[cumulus-cookie-and-secrets-facts]], [[public-type-naming-facts]],
[[cumulus-port-admin-layout-facts]].

## #298 planning (2026-12-09, master b907cc8)

- **#297 already shipped `LogDelivery`/`.log` as the default** and all six
  `MailDeliveryError` cases (`.notWritten` included). A later mail issue that
  lists "log delivery" needs only a test. `Mail.headers` (package) is the
  shared RFC 8058 pair for adapters.
- **Issue criteria the ADR overrides**: `firstLink(containing:)` and "HTML or
  text part" → ADR 0042 §8's `SentMail.linkPaths` (HTML `href`s on the base
  URL only).
- **ADR 0042's `<UTC timestamp>-<recipient>.eml` is not literally usable**:
  same-ms collisions, and the recipient is stranger-typed (ADR 0043 refuses
  control characters only, so `/` and `..` survive). Plans sanitise and
  suffix; say so in ADR Coverage.
- **`BaseURL.origin` is internal and `RoutePath.init` is internal**: no other
  target can learn the origin string. A consumer outside CumulusCore needs
  `package let origin`.
- **CumulusTesting's public surface is an exact-list pin** in
  `Tests/CumulusDataTests/PublicTypeNameTests.swift`
  (`scannerFindsCumulusTestingsSurface`); any new public type there edits it.
  `Outbox`, `SentMail`, `FileDelivery` probed free beside Foundation + Vapor.
- **Probed on 6.4.2 macOS and 6.2.4 noble**: `Data.write(options:
  .withoutOverwriting)` on an existing file throws `CocoaError`
  `.fileWriteFileExists` (516) and keeps the first file — a cross-process
  exclusive create. `createDirectory` under a regular file throws on both
  (works as root, unlike permission bits); `localizedDescription` differs per
  platform.
- swift-log in the graph deprecates the old `LogHandler.log(level:…)`
  default: a test handler implements `log(event: LogEvent)` (copy
  `CapturingLogHandler` from `Tests/CumulusCoreTests/AssetsTests.swift`).
  `app.logger` is settable, and `deliverNow` passes it to the adapter.
- `Application` is Sendable; `shutdown`/`asyncShutdown` call
  `storage.clear()`, which breaks a storage ↔ stored-value-holding-app cycle.
- `cumulus dev` watches only `app`, `Package.swift`, `Package.resolved` and
  runs the app with cwd = app root: files under `tmp/` never trigger a
  rebuild.
- A Mongo-free "fixture round trip" is possible: file-private routes in a
  CumulusFixturesTests file (precedent `FormTokenIntegrationTests`) plus the
  fixture's mailer and compiled views; concrete action return types (#194).
- Quoted-printable would rewrite `?token=x` as `?token=3Dx`; a
  developer-readable `.eml` uses 8bit bodies.
