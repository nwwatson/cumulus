# 0078 — `Mail.metadata` and `Mail.tracking`: provider-echoed key/value pairs and per-mail open/click tracking

**Status:** accepted · 2026-12-16 · extends 0042
decision 5 (what `Mail` carries) and the SendGrid body of 0042 decision 7

Issue #370. Its consumer is #468 (draft 41, the SendGrid event webhook and
newsletter analytics), which also uses ADR 0072's `WebhookSignature.sendGrid`.

## Pulling need (M5)

#468 ports Prose's open, click and bounce analytics. SendGrid reports each
event on a mail with no reference to the app's records unless the send
attached some. Prose attaches two ids to every campaign mail, and its
webhook reads them back to find the `NewsletterDelivery` row. Without a way
to attach them, the port's webhook has nothing to look up, and the
`TODO(M5)` in prose-swift's `SendNewsletterJob` (the "not ported" paragraph
of its doc comment) has nowhere to go.

## What Prose actually does

Surveyed on 2026-12-16 in `prose-rails`.

- **Sending** (`app/services/email_service/sendgrid.rb:6-18`):
  `deliver_newsletter` passes `metadata: { newsletter_id: newsletter.id,
  subscriber_id: subscriber.id }` to `send_email`.
- **Custom args** (`:27-28`): each id becomes a `SendGrid::CustomArg` on the
  one personalization, its value `.to_s`. Only these two keys are copied:
  `send_email` ignores any other key in `metadata`.
- **Tracking** (`:33-36`): every SendGrid send turns **open tracking on**
  and **click tracking on** (`enable_text: false`, so the text part's links
  are not rewritten). Only campaign mails go through this path. Subscriber
  confirmations, magic links, digests and post notifications go through
  Action Mailer over SMTP, with no tracking.
- **Reading back** (`app/services/email_service/sendgrid/webhook_processor.rb:13-14`):
  `event.dig("unique_args", "newsletter_id") || event["newsletter_id"]`, the
  same for `subscriber_id`. An event without both ids is skipped (`:16`).
  SendGrid puts a personalization's `custom_args` at the top level of each
  event, so the top-level branch is the one that matches; `unique_args` is
  the legacy SMTP API's name.
- **SMTP** (`app/services/email_service/smtp.rb`) sends no metadata and has
  no event webhook.

Cumulus today: `Mail` has `to`, `subject`, `html`, `text` and
`listUnsubscribe` (`Sources/CumulusMail/Mail.swift`). ADR 0042 decision 5
left metadata out until the webhook pulled it, and rejected
`metadata: [String: String]` as stringly typed. `SendGridDelivery` sends one
personalization with `to` only, and sends `tracking_settings` with open and
click tracking **off**, "nothing reads the events before M5"
(`Sources/CumulusMail/SendGridDelivery.swift`, its doc comment and
`TrackingSettings`).

So the webhook needs two things from the send, not one: the ids, and open
and click tracking switched on for campaign mails. Without tracking SendGrid
sends `delivered`, `bounce` and `dropped`, but never `open` or `click`, and
two of #468's four stat cards stay at zero. This ADR takes both.

## The surface

```swift
// prose-swift: app/mailers/NewsletterMailer.swift — Rails: email_service/sendgrid.rb#deliver_newsletter
func campaign(_ newsletter: Newsletter, to subscriber: Subscriber, now: Date) throws -> Mail {
    let links = try footerLinks(for: subscriber, now: now)
    var mail = Mail(
        to: EmailAddress(subscriber.email),
        subject: newsletter.title,
        html: NewsletterMailerCampaign(newsletter: newsletter, settings: settings, links: links),
        text: NewsletterMailerCampaignText(newsletter: newsletter, siteName: branding.siteName, links: links))
    mail.listUnsubscribe = links.unsubscribe
    mail.metadata = [                                   // Rails: personalization.add_custom_arg(…)
        NewsletterMailMetadata.newsletterID: newsletter.id.hexString,
        NewsletterMailMetadata.subscriberID: subscriber.id.hexString,
    ]
    mail.tracking = [.opens, .clicks]                   // Rails: tracking.open_tracking / click_tracking
    return mail
}

// prose-swift: app/mailers/NewsletterMailMetadata.swift — one place for the keys the webhook reads back
enum NewsletterMailMetadata {
    static let newsletterID = "newsletter_id"
    static let subscriberID = "subscriber_id"
}
```

```swift
// prose-swift: the #468 webhook reads the same keys (app code, sketched)
struct SendGridEvent: Decodable {
    var event: String
    var newsletterID: String?   // CodingKey NewsletterMailMetadata.newsletterID
    var subscriberID: String?   // CodingKey NewsletterMailMetadata.subscriberID
}
```

```swift
// a test (CumulusTesting): the outbox already holds the Mail value
let outbox = app.cumulus.mail.recording()
try await app.cumulus.queue.performEnqueued()
let sent = try #require(outbox.last(to: "reader@example.com"))
#expect(sent.mail.metadata["newsletter_id"] == newsletter.id.hexString)
#expect(sent.mail.tracking == [.opens, .clicks])
```

The framework types, as amended:

```swift
// CumulusMail
public struct Mail: Codable, Sendable, Equatable {
    public var to: EmailAddress                  // as 0042
    public var subject: String                   // as 0042
    public var html: String                      // as 0042
    public var text: String                      // as 0042
    public var listUnsubscribe: String?          // as 0042

    /// Key/value pairs the provider carries with the mail and echoes back on
    /// every event about it. SendGrid: the personalization's `custom_args`.
    /// Empty by default. Not a header: no other delivery sends it.
    public var metadata: [String: String]

    /// Which recipient actions the provider records. Empty by default.
    public var tracking: MailTracking

    public init(to: EmailAddress, subject: String, html: some Template, text: some TextTemplate,
                listUnsubscribe: String? = nil,
                metadata: [String: String] = [:], tracking: MailTracking = [])
}

/// Open and click tracking for one mail. Rails analogue: none in Action
/// Mailer; sendgrid-ruby's `TrackingSettings`.
public struct MailTracking: OptionSet, Codable, Sendable, Hashable {
    public let rawValue: Int
    public init(rawValue: Int)
    /// A tracking pixel in the HTML part. SendGrid: `open_tracking`.
    public static let opens: MailTracking
    /// Links in the HTML part rewritten through the provider. SendGrid:
    /// `click_tracking` with `enable_text: false`.
    public static let clicks: MailTracking
}
```

## Decisions

### 1. `metadata` is a `[String: String]` field on `Mail`

The keys are the app's (`newsletter_id`), and so are their meanings: the
framework never reads them. Only the app's webhook does, by the same names.
A typed member per key, which is how ADR 0042 handled headers, would put
Prose's newsletter ids into CumulusMail. A generic type parameter
(`Mail<Metadata: Encodable>`) would stop `Mail` being one concrete `Codable`
type that a job stores (0042 decision 6), and an encoder flattening any
`Codable` to string pairs would need a refusal for every nested shape.
Both are more machinery than two string pairs justify.

ADR 0042 rejected the dictionary for two reasons. Neither applies here:

- **Stringly typed.** The strings are the wire contract with an external
  service, which sends them back as JSON strings. The app keeps the keys in
  one enum (`NewsletterMailMetadata`) that both the send and the webhook
  name.
- **A header without its partner.** `metadata` is not a header. No delivery
  writes it into the message (decision 3), so it cannot set or shadow
  `List-Unsubscribe` or anything else.

Values are strings because SendGrid's `custom_args` values must be strings;
Prose's `.to_s` is the same rule. An `ObjectID` goes in as `hexString`.

### 2. `tracking` is an option set on `Mail`, empty by default

Tracking is per mail, not per delivery adapter. In Cumulus every mail goes
through the one configured delivery, so in production every mail goes
through SendGrid, where Prose sent only campaigns there. A delivery-wide
switch (`.sendGrid(apiKey:tracking:)`) would turn click tracking on for
magic links and confirmations. It would rewrite each sign-in link through
SendGrid's domain, so a link scanner that follows it reaches the signed URL
by a third party's redirect, and the tracking pixel would land in mails Prose
never tracked. The default stays as it is today, off. A mailer opts in, as
Prose's campaign path did.

`MailTracking` is an `OptionSet` over `Int`. That gives `Codable` for free
through `RawRepresentable`, and the call reads `[.opens, .clicks]`. Click
tracking keeps Prose's `enable_text: false`: there is no option to rewrite
the text part's links, because nothing asks for it.

### 3. SendGrid maps both; the other deliveries ignore both

`SendGridDelivery`'s request body:

- `personalizations[0].custom_args` is `mail.metadata`. The key is omitted
  when `metadata` is empty, so a mail without metadata sends today's body
  byte for byte.
- `tracking_settings.open_tracking.enable` is `tracking.contains(.opens)`.
- `tracking_settings.click_tracking.enable` is `tracking.contains(.clicks)`.
- `tracking_settings.click_tracking.enable_text` stays `false`.

The type's doc comment changes from "tracking **off**" to "tracking as the
mail asks, off by default".

`FileDelivery` and `LogDelivery` write neither. The file is the message a
recipient would receive (ADR 0045), and SendGrid does not put `custom_args`
or tracking into the delivered message, so the file stays faithful. Tests
read both through `sent.mail` in the outbox, which holds the `Mail` value
(0042). Nothing changes in CumulusTesting.

### 4. No checks beyond what `deliverNow` already does

- **Header injection.** No delivery writes metadata into a header, so ADR
  0043's control-character scan does not extend to it. SendGrid receives it
  JSON-encoded. `MailHeaderField` gains no case.
- **Size and reserved names.** SendGrid documents a size limit on a mail's
  custom arguments (not re-checked against its current documentation for
  this ADR). A body SendGrid refuses comes back as a 4xx, which is already
  `MailDeliveryError.rejected` with SendGrid's message, and the job does
  not retry it (0043 decision 5). Cumulus does not copy the limit. A copy
  would be a second number to keep in step with SendGrid's documentation.
  Because custom arguments arrive at the top level of each event beside
  SendGrid's own fields (`event`, `email`, `timestamp`, …), a key like
  `event` would collide there. `metadata`'s doc comment says so and tells
  apps to use names of their own, such as `newsletter_id`. Nothing enforces
  it: the colliding names are SendGrid's to change, not Cumulus's.

### 5. A `Mail` stored before this change still decodes

`Mail` gains a hand-written `init(from:)` that reads `metadata` and
`tracking` with `decodeIfPresent`, so they default to empty. Without it, a
`DeliverMailJob` queued by the previous build would fail to decode after a
deploy and never be sent. Encoding stays synthesised.

## Rails analogue and the divergence

Action Mailer has no metadata or tracking concept. Prose's code bypasses it
and calls sendgrid-ruby directly (`SendGrid::CustomArg`,
`SendGrid::TrackingSettings`) from a service object that only campaigns
use. Cumulus has one delivery path, so the provider-neutral intent goes on
the message ("carry these ids", "track opens and clicks"), and the adapter
maps it to SendGrid's JSON. The divergences:

- **Any key, not two.** Prose copies only `newsletter_id` and
  `subscriber_id`, by name, in the adapter. Cumulus copies every pair, so
  the adapter holds no app names.
- **Tracking is the mail's choice.** In Prose it was implied by the code
  path, since only campaigns went through SendGrid. In Cumulus it is a
  field, because every mail goes through SendGrid.
- **The webhook reads only the top level.** That is #468's code, not this
  ADR's. It is recorded here because the send decides where the ids
  arrive: a personalization's `custom_args` arrive at the top level, so the
  port need not copy Prose's legacy `unique_args` branch.

No Swift macro, KeyPath or result builder is involved. Both members are
plain stored properties. Two hard-coded names inside the adapter would be
the only alternative to a dictionary, and they belong in the app.

## Rejected

- **Typed metadata as a generic parameter, or a protocol the app's type
  conforms to.** `Mail` would no longer be one storable type, and the
  flattening rules would outweigh two ids. More magic than it's worth.
- **Writing metadata as `X-` headers in `FileDelivery` (and SMTP, if one is
  ever added).** It would make the file differ from what SendGrid delivers,
  and it would put app values into headers, which needs ADR 0043's scan on
  every pair and a header-name check. Nothing reads them, because the outbox
  already exposes `sent.mail.metadata`.
- **Tracking as a `SendGridDelivery` setting.** It would track every mail,
  sign-in links included (decision 2).
- **Tracking implied by non-empty metadata.** That is the coupling Prose had
  by accident. A mail can want ids on its bounce events without a pixel.
- **A separate issue for tracking.** It is the same pulling need (#468's
  opens and clicks), the same `Mail` change and the same adapter body. Two
  ADRs would amend one struct twice.

## Changes to earlier decisions

- ADR 0042 decision 5: "No metadata" is replaced by this ADR's decision 1.
  The rejection of `headers: [String: String]` stands. The rejection of
  `metadata: [String: String]` is withdrawn for the reasons in decision 1.
- ADR 0042 "The framework types" and the `SendGridDelivery` doc comment:
  `Mail` gains `metadata` and `tracking` and their init parameters.
  `tracking_settings` follows the mail instead of being fixed off.

## Consequences

- #370 implements decisions 1 to 5 in CumulusMail. It touches `Mail.swift`
  (two fields, init parameters, `init(from:)`), the new `MailTracking` type
  and `SendGridDelivery.swift` (`custom_args` and tracking in the request
  body). Tests: a SendGrid request-body test with and without metadata and
  tracking, which also asserts the empty case is unchanged; a decode test of
  a `Mail` JSON without the two keys; and an outbox test. There is no codegen
  change, no migration and no new dependency.
- #468 sets `metadata` and `tracking` in prose-swift's
  `NewsletterMailer.campaign`, removes `SendNewsletterJob`'s `TODO(M5)`
  paragraph, and reads the two keys at the top level of each event.
- No other Prose mail sets either field, so confirmations, magic links,
  digests and post notifications stay untracked, as in Prose.
