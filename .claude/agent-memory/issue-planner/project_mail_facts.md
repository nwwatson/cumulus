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
