import Vapor

extension Mail {
    /// Sends this mail now through `mail.delivery`, from
    /// `mail.defaultFrom`, and returns when the delivery has.
    ///
    /// Rails analogue: `deliver_now`. Before the delivery runs, it refuses
    /// with ``MailDeliveryError/noSender`` when no sender is configured, and
    /// with ``MailDeliveryError/unsafeHeaderValue(field:)`` when the
    /// recipient, the sender, the subject or ``listUnsubscribe`` holds a
    /// control character other than tab (ADR 0043). Every send passes here,
    /// so a mail changed after it was built, or decoded from a job, is
    /// checked too. Accepted values reach the delivery verbatim. To send
    /// through the queue instead, see ``deliverLater(on:)``.
    ///
    /// A mailer that declines returns `nil`, and optional chaining sends
    /// nothing:
    ///
    /// ```swift
    /// try await digestMailer.digest(subscriber, posts: posts)?.deliverNow(on: req.mail)
    /// ```
    public func deliverNow(on mail: MailService) async throws(MailDeliveryError) {
        guard let from = mail.defaultFrom else { throw .noSender }
        try checkHeaderValues(from: from)
        let application = mail.application
        try await mail.delivery.deliver(
            self, from: from, client: application.client, logger: application.logger)
    }

    /// The headers this mail adds beyond `From`, `To` and `Subject`, in the
    /// order an adapter writes them: the RFC 8058 pair when
    /// ``listUnsubscribe`` is set, else none. `package` so every adapter
    /// spells the pair the same way.
    package var headers: [(name: String, value: String)] {
        guard let listUnsubscribe else { return [] }
        return [
            ("List-Unsubscribe", "<\(listUnsubscribe)>"),
            ("List-Unsubscribe-Post", "List-Unsubscribe=One-Click"),
        ]
    }

    /// Throws for the first header value, in ``MailHeaderField`` order, that
    /// holds a control character other than tab (ADR 0043 decision 3). A
    /// `nil` `from` skips the two sender fields: `deliverLater` checks the
    /// rest at enqueue (ADR 0043 decision 2).
    func checkHeaderValues(from: EmailAddress?) throws(MailDeliveryError) {
        let values: [(MailHeaderField, String?)] = [
            (.toAddress, to.address), (.toName, to.name), (.fromAddress, from?.address),
            (.fromName, from?.name), (.subject, subject), (.listUnsubscribe, listUnsubscribe),
        ]
        for case (let field, let value?) in values where Self.isUnsafe(value) {
            throw .unsafeHeaderValue(field: field)
        }
    }

    /// Whether `value` holds a scalar of general category `Cc` other than
    /// U+0009: CR, LF, NUL, NEL and the rest. Scans scalars, not
    /// `Character`s: `"\r\n"` is one `Character`, so
    /// `"a\r\nb".contains("\n")` is `false`.
    static func isUnsafe(_ value: String) -> Bool {
        value.unicodeScalars.contains { $0.properties.generalCategory == .control && $0 != "\t" }
    }
}
