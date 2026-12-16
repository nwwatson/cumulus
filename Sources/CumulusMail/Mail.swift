import CumulusView

/// A mail address, with the display name a client shows beside it.
///
/// Rails analogue: the `"Name <address>"` strings Action Mailer's `to:` and
/// `from:` take, as a typed value.
///
/// Neither member is checked here; a control character in either is refused
/// when the mail is delivered (ADR 0043).
public struct EmailAddress: Codable, Sendable, Equatable {
    /// The address: `reader@example.com`.
    public let address: String

    /// The display name, if any: `Ada Lovelace`.
    public let name: String?

    /// An address with an optional display name.
    public init(_ address: String, name: String? = nil) {
        self.address = address
        self.name = name
    }
}

/// One message to one recipient, rendered (ADR 0042 decision 5).
///
/// Rails analogue: the `Mail::Message` a mailer action builds with
/// `mail(to:subject:)`. It diverges on purpose: there is no `Mailer` base
/// type, the mail names its two templates (so a wrong prop or a missing part
/// is a compile error), and it has no `from` (the sender is
/// `app.cumulus.mail.defaultFrom`, filled in at delivery), no `cc`, no
/// headers dictionary. ``metadata`` and ``tracking`` are instructions to the
/// provider, not parts of the message (ADR 0078). A mailer is a plain struct
/// whose methods return `Mail`, or `Mail?` to decline:
///
/// ```swift
/// struct SubscriberMailer {
///     var baseURL: BaseURL
///
///     func confirmation(_ subscriber: Subscriber, token: String) -> Mail {
///         let link = baseURL.absolute(Routes.subscriberSession.path().query(["token": token]))
///         return Mail(
///             to: EmailAddress(subscriber.email), subject: "Confirm your subscription",
///             html: SubscriberMailerConfirmation(magicLink: link),
///             text: SubscriberMailerConfirmationText(magicLink: link))
///     }
/// }
///
/// try await mailer.confirmation(subscriber, token: token).deliverNow(on: req.mail)
/// try await mailer.confirmation(subscriber, token: token).deliverLater(on: req.queue)
/// ```
///
/// It is `Codable`, so a job can store it rendered (ADR 0042 decision 6).
public struct Mail: Codable, Sendable, Equatable {
    /// The one recipient.
    public var to: EmailAddress

    /// The subject line.
    public var subject: String

    /// The HTML part, rendered with the empty `RenderContext()`.
    public var html: String

    /// The plain-text part, rendered with the empty `RenderContext()`; not
    /// HTML-escaped (ADR 0012).
    public var text: String

    /// The one-click unsubscribe URL, if any. A mail with one carries
    /// `List-Unsubscribe: <url>` and `List-Unsubscribe-Post:
    /// List-Unsubscribe=One-Click` (RFC 8058), so the two cannot drift apart.
    ///
    /// Rails analogue: setting both through `headers[]`.
    public var listUnsubscribe: String?

    /// Key/value pairs the provider echoes back on every event it reports for
    /// this mail, such as the ids of the rows the mail was sent for. Empty by
    /// default.
    ///
    /// `SendGridDelivery` sends them as the personalization's `custom_args`.
    /// SendGrid puts these pairs at the top level of each event beside its
    /// own fields (`event`, `email`, `timestamp`, ...), so a key with one of
    /// those names collides; use names of your own, such as `newsletter_id`.
    /// Values are strings (an `ObjectID` goes in as its `hexString`). They
    /// are not a header, and only `SendGridDelivery` sends them: file and log
    /// delivery ignore them. Cumulus does not validate the keys: keys
    /// containing `.` or `$` queue and deliver unchanged. A key or value
    /// containing a NUL character cannot be stored in a queued job, so
    /// `deliverLater` throws when it enqueues the mail (ADR 0078).
    ///
    /// Rails analogue: sendgrid-ruby's `personalization.add_custom_arg`.
    public var metadata: [String: String]

    /// Which recipient actions the provider records for this mail. Empty by
    /// default; only `SendGridDelivery` acts on it.
    ///
    /// Rails analogue: none in Action Mailer; sendgrid-ruby's
    /// `TrackingSettings`.
    public var tracking: MailTracking

    /// Renders `html` and `text` now, with the empty `RenderContext()`: no
    /// flash, no form token, no importmap, and `context.assetPath` is
    /// relative, so a mail template must not use it (ADR 0042 decision 3).
    ///
    /// Mail views are ordinary templates: `<mailer>/<action>.html` compiles
    /// to `<Mailer><Action>`, inside a layout like any page, and
    /// `<mailer>/<action>.text.txt` to `<Mailer><Action>Text` (ADR 0042
    /// decision 2). A mail template must not read a `RequestLocal`: there is
    /// no request.
    ///
    /// `metadata` and `tracking` are instructions to the provider (ADR 0078).
    ///
    /// Rails analogue: `mail(to:, subject:)` rendering
    /// `<action>.html.erb` and `<action>.text.erb`.
    public init(
        to: EmailAddress, subject: String, html: some Template, text: some TextTemplate,
        listUnsubscribe: String? = nil, metadata: [String: String] = [:],
        tracking: MailTracking = []
    ) {
        self.to = to
        self.subject = subject
        self.html = html.renderedHTML()
        self.text = text.renderedText()
        self.listUnsubscribe = listUnsubscribe
        self.metadata = metadata
        self.tracking = tracking
    }

    /// Decodes a mail. A job queued by a build before ADR 0078 has neither
    /// `metadata` nor `tracking`, and decodes with both empty.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        to = try container.decode(EmailAddress.self, forKey: .to)
        subject = try container.decode(String.self, forKey: .subject)
        html = try container.decode(String.self, forKey: .html)
        text = try container.decode(String.self, forKey: .text)
        listUnsubscribe = try container.decodeIfPresent(String.self, forKey: .listUnsubscribe)
        metadata = try container.decodeIfPresent([String: String].self, forKey: .metadata) ?? [:]
        tracking = try container.decodeIfPresent(MailTracking.self, forKey: .tracking) ?? []
    }
}

/// Which recipient actions the provider records for a ``Mail`` (ADR 0078).
///
/// Rails analogue: none in Action Mailer; sendgrid-ruby's `TrackingSettings`
/// (`OpenTracking`, and `ClickTracking` with `enable_text: false`).
///
/// The raw values are stored with queued mail and must not change.
public struct MailTracking: OptionSet, Codable, Sendable, Hashable {
    /// The option bits. Stored with queued mail, so the values are fixed.
    public let rawValue: Int

    /// Creates a set from its raw bits; prefer ``opens`` and ``clicks``.
    public init(rawValue: Int) {
        self.rawValue = rawValue
    }

    /// Record when the recipient opens the mail.
    public static let opens = MailTracking(rawValue: 1 << 0)

    /// Record when the recipient clicks a link in the HTML part. The provider
    /// rewrites every HTML link through its own domain; the text part's links
    /// are never rewritten.
    public static let clicks = MailTracking(rawValue: 1 << 1)
}
