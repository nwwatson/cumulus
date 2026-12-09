# 0043 — Mail refuses to send without a sender or with control characters in a header value

**Status:** accepted · 2026-12-09 · extends 0042 (mail)

Issue #297 (acceptance criteria 3b, 4b and 5). Consequences for #298, #299
and #300 are listed below.

## Pulling need (M3)

Prose's subscription form puts an address a stranger typed into `To:`, and
newsletter subjects come from admin-written titles. ADR 0042 sends both
through the file adapter (#298) and SendGrid (#299), and nothing checks them
for line breaks. Prose also sets its sender through `SMTP_FROM`, and ADR 0042
does not say what happens when the app never sets
`app.cumulus.mail.defaultFrom`: its getter is non-optional, and
`MailDeliveryError` has no case for a missing sender.

## The surface

What an app writes does not change:

```swift
// prose-swift: app/config/configure.swift — compiles as before; an EmailAddress promotes to EmailAddress?
app.cumulus.mail.defaultFrom = EmailAddress(Environment.get("MAIL_FROM") ?? "noreply@localhost")

// prose-swift: SubscriptionsController — the mailer method gains no `throws`
try await subscriberMailer.confirmation(subscriber, token: token).deliverLater(on: req.queue)
```

```swift
// a test
app.cumulus.mail.defaultFrom = nil
await #expect(throws: MailDeliveryError.noSender) { try await mail.deliverNow(on: app.cumulus.mail) }

let evil = Mail(to: EmailAddress("a@example.com\r\nBcc: all@example.com"), subject: "Hi", html: page, text: text)
await #expect(throws: MailDeliveryError.unsafeHeaderValue(field: .toAddress)) {
    try await evil.deliverNow(on: app.cumulus.mail)
}
```

The framework types, as amended:

```swift
public struct MailService: Sendable {
    public var delivery: any MailDelivery { get nonmutating set }   // as 0042
    /// The sender of every mail. Rails: `default from:`.
    /// nil until the app sets it; delivery refuses with `.noSender` without one.
    public var defaultFrom: EmailAddress? { get nonmutating set }
}

public enum MailDeliveryError: Error, Sendable, Equatable, CustomStringConvertible {
    case rejected(status: Int, body: String)        // as 0042
    case unavailable(status: Int)                   // as 0042
    case transport(String)                          // as 0042
    case notWritten(path: String, reason: String)   // as 0042
    /// No sender: `app.cumulus.mail.defaultFrom` is unset. The description names the setting.
    case noSender
    /// A header value holds a control character (header injection).
    case unsafeHeaderValue(field: MailHeaderField)
}

/// The header values a mail carries, for naming the one that was refused.
public enum MailHeaderField: String, Sendable, Equatable {
    case toAddress, toName, fromAddress, fromName, subject, listUnsubscribe
}
```

## Decisions

### 1. `defaultFrom` is optional, and an unset sender is refused at delivery

`MailService.defaultFrom` is `EmailAddress?`, and it starts as `nil`.
`deliverNow` throws `MailDeliveryError.noSender` before it calls the adapter.
The case's `description` names `app.cumulus.mail.defaultFrom`. Assigning a
non-optional `EmailAddress` still compiles, so ADR 0042's configuration
sample does not change.

### 2. Header values are checked in `deliverNow`, the one point every send passes

`deliverNow` resolves the sender, then checks every header value: the
recipient's address and name, the sender's address and name, the subject, and
`listUnsubscribe`. It runs the check on every send, whether direct, queued
(#300's `DeliverMailJob`) or recorded in tests (#298's outbox). So a `Mail`
that was mutated after construction, or decoded from the jobs collection, is
checked as well. `deliverLater` (#300) runs the same scan at enqueue on the
fields it has, which is all of them except the sender. The code that queued a
bad mail therefore sees the error, rather than a dead job.

### 3. Unsafe means a control character other than tab

A value is refused if any of its Unicode scalars has general category `Cc`,
except U+0009 (tab). That covers CR, LF, NUL and NEL (U+0085), which some
parsers treat as a line break. The scan runs over `unicodeScalars`, because
`"a\r\nb".contains("\n")` is `false` in Swift: `"\r\n"` is a single
`Character`. The error names the field and never the value. The value is
attacker-controlled and would otherwise end up in logs.

### 4. Accepted values reach the message verbatim

`Mail` and the check do not trim, fold or encode anything. Encoding for a
wire format is each adapter's job. Header names are fixed by the framework
(ADR 0042 decision 5), so there is no header-name check: an app cannot name a
header.

### 5. Neither new case is retried

#300 rethrows `rejected`, `noSender` and `unsafeHeaderValue` as
`UnretryableError` (ADR 0040 decision 5). Five more attempts cannot fix a
configuration value or a bad address.

## Rails analogue and the divergence

Rails sets the sender with ActionMailer's `default from:`. When there is no
sender, the mail gem raises `ArgumentError` at delivery, and it deals with
line breaks in a header value while encoding the field. Cumulus does not
encode: it refuses the value. The refusal is a typed `MailDeliveryError` case
that a test can `#expect`, and a queued job can classify it, rather than an
exception message. Swift has no runtime hook equivalent to the mail gem's
field classes, and it needs none: one typed function on the single send path
covers every field.

## Rejected

- **A throwing `EmailAddress.init` and `Mail.init`.** Every mailer method
  would gain `throws`, and a mail decoded from a job would still go
  unchecked.
- **Silently stripping or folding CR and LF.** An address containing
  `\r\nBcc:` would become a strange address that still gets sent, which hides
  the bug the app has.
- **Refusing to boot without `defaultFrom`.** It punishes apps that never
  send mail. The base URL setting already carries that risk (0042 decision 4).
- **A framework default of `noreply@localhost`.** Mail from an undeliverable
  domain is junked with no error. More magic than it's worth.

## Changes to earlier decisions

- ADR 0042 "The framework types": `defaultFrom` becomes `EmailAddress?`, and
  `MailDeliveryError` gains `noSender` and `unsafeHeaderValue(field:)`, and
  becomes `Equatable` and `CustomStringConvertible`.
- ADR 0042 decision 6: the unretryable set is `rejected`, `noSender` and
  `unsafeHeaderValue`.

## Consequences

- #297 implements decisions 1 to 4 in CumulusMail. There is no codegen
  change and no new dependency.
- #300 adds the enqueue-time scan to `deliverLater` and the unretryable
  mapping in decision 5.
- #298 and #299 receive values that have already been checked. They still
  encode for their own format.
