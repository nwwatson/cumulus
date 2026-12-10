# 0052 — The `.log` boot refusal applies only to an app with a sender

**Status:** accepted · 2026-12-10 · extends 0042 (mail), 0043 (sender)

Issue #324. Accepted by the owner at the #324 plan gate. ADR 0042's text is
not edited; this record narrows its decision 7.

## Pulling need (M3)

ADR 0042 decision 7 says "a production boot fails while the delivery is
`.log`, as for the base URL (decision 4)". Nothing implemented it. The harm
is specific: an app that sets `app.cumulus.mail.defaultFrom` and never sets
`app.cumulus.mail.delivery` runs in production with `LogDelivery`, so every
`deliverNow` succeeds, nothing is sent, and the text part (for Prose's
magic-link mail, the raw sign-in token) is written to the log at `.info`.
Prose's subscriber confirmation and magic-link mails (`SubscriberMailer`,
#307), and the campaign mails after them, are what a forgotten delivery
would lose.

ADR 0043 decision 1, accepted after 0042, makes `deliverNow` and
`deliverLater` throw `MailDeliveryError.noSender` before any adapter runs
when `defaultFrom` is `nil`. So an app with no sender never reaches
`LogDelivery`: it cannot lose a mail silently and cannot log a token. ADR
0042 decision 7 predates that, and as written it would make every app
outside development and testing configure a delivery, including one that
sends no mail.

## The surface

Nothing an app writes changes. The generated app's lines stay as they are:

```swift
// app/config/configure.swift (cumulus new)
if app.environment == .development {
    app.cumulus.mail.delivery = .file(directory: "tmp/mail")
}
// app.cumulus.mail.defaultFrom = EmailAddress(Environment.get("MAIL_FROM") ?? "noreply@localhost")
// if app.environment == .production {
//     guard let key = Environment.get("SENDGRID_API_KEY"), !key.isEmpty else {
//         throw ConfigurationMissing(name: "SENDGRID_API_KEY")
//     }
//     app.cumulus.mail.delivery = .sendGrid(apiKey: key)
// }
```

The one new public type is the error the boot throws. An app never names it;
a test may:

```swift
/// Rails has no equivalent: `delivery_method` defaults to `:smtp` and fails at send time.
public enum MailConfigurationError: Error, Equatable, CustomStringConvertible {
    /// `app.cumulus.mail.defaultFrom` is set and the delivery is `.log` in
    /// `environment`, which is neither development nor testing.
    case logDelivery(environment: String)
}
```

`BaseURLError.notSet(environment:)` (ADR 0042 decision 4) is the precedent.

## Decisions

### 1. The refusal applies only when a sender is set at boot

At boot, the app refuses to start with
`MailConfigurationError.logDelivery(environment:)` when all of these hold:

- the environment is neither development nor testing;
- the command is not `assets`;
- `app.cumulus.mail.defaultFrom` is not `nil`;
- `app.cumulus.mail.delivery` is a `LogDelivery`, whether it is the default
  or was assigned.

An app with no sender boots with `.log`. A sender is the app's own statement
that it sends mail; it is already the switch that registers the delivery job
and starts the workers (ADR 0043, #300), so no new setting is invented. With
no sender, both harms are already impossible (ADR 0043 decision 1), and an
app that tries to send fails loudly at the first mail.

The check is a lifecycle handler that the `defaultFrom` setter installs, once
per application, when it is given a sender. It reads the state at boot, so
the order of `defaultFrom` and `delivery` in `configure` does not matter, and
a sender set and then cleared boots. CumulusCore is untouched: it cannot see
CumulusMail, and an app that never touches `app.cumulus.mail` runs none of
CumulusMail's code.

### 2. The `assets` command is exempt

`App assets build` boots in production to write the manifest, sends no mail,
and runs where no delivery is configured. It is exempt here as it is for the
base URL, `MONGO_URL` and `SECRET_KEY_BASE`.

### 3. The error names the settings and the line to write

`MailConfigurationError.logDelivery(environment:)`'s description names
`app.cumulus.mail.delivery` and `app.cumulus.mail.defaultFrom`, the
environment, and both ways out: a delivery that sends
(`.sendGrid(apiKey:)`), or no sender. It does not say "mail is logged":
production's default log level hides `.info`.

### 4. What the check does not catch

- A sender first set after boot. `defaultFrom`'s documentation already says
  to set it in `configure(_:)`.
- An app-written adapter that only logs. The check tests for `LogDelivery`,
  the framework's own.

## Rails analogue and the divergence

Rails has no boot check. `delivery_method` defaults to `:smtp`, and a
misconfigured server fails at send time, in the request or the job. Cumulus'
default is `.log` so that development needs no mail server, which is why a
production boot has to refuse it.

## Rejected

- **Option A, ADR 0042 decision 7 as written: every app outside development
  and testing sets a non-log delivery.** The generated app would need a live
  production delivery. `.sendGrid(apiKey:)` needs a real key before
  `docker compose up` works on a fresh app, and `.file(directory:)` in
  production writes sign-in links to the container's disk and still sends
  nothing. CumulusCore would need a mail-shaped hook installed from
  `routes(_:)`. Every production boot in the repo's tests and scripts would
  need a delivery. It protects nothing extra: with no sender, no mail
  reaches `.log`.
- **Option C, an explicit opt-out** (`app.cumulus.mail.delivery =
  .disabled`). New app-facing API that still needs option A's hook, and it
  asks every app without mail to write a line whose meaning an unset sender
  already carries.
- **Exempting apps with "no mailer registered".** There is no mailer
  registry; a mailer is a plain struct (ADR 0042 decision 1).

## Changes to earlier decisions

- ADR 0042 decision 7: the production refusal of `.log` applies only when
  `app.cumulus.mail.defaultFrom` is set at boot, in every environment except
  development and testing, and not for the `assets` command.

## Consequences

- #324 implements decisions 1 to 3 in CumulusMail. There is no codegen
  change and no new dependency.
- The generated app (`cumulus new`) sets no sender, so its production boot,
  `bin/check-docker` and `NewCommandTests` are unaffected. Its comments and
  README say what happens once a sender is set.
- With the generated SendGrid block uncommented, production gets SendGrid
  (or refuses on a missing `SENDGRID_API_KEY` as before), and an environment
  other than production, development and testing (staging) refuses to boot
  naming `app.cumulus.mail.delivery`, because the block sets a delivery for
  production only. That environment needs its own delivery line.
- prose-swift: once #307 sets `defaultFrom`, every environment of the port
  other than development and testing needs a delivery, including its
  compose deploy.
