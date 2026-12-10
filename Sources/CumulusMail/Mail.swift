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
/// headers dictionary. A mailer is a plain struct whose methods return
/// `Mail`, or `Mail?` to decline:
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
    /// Rails analogue: `mail(to:, subject:)` rendering
    /// `<action>.html.erb` and `<action>.text.erb`.
    public init(
        to: EmailAddress, subject: String, html: some Template, text: some TextTemplate,
        listUnsubscribe: String? = nil
    ) {
        self.to = to
        self.subject = subject
        self.html = html.renderedHTML()
        self.text = text.renderedText()
        self.listUnsubscribe = listUnsubscribe
    }
}
