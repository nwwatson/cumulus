import Vapor

/// How a mail leaves the app: SendGrid's HTTP API in production, a file or
/// the log elsewhere (ADR 0042 decision 7).
///
/// Rails analogue: Action Mailer's `delivery_method`. An adapter holds only
/// its own configuration; `deliverNow(on:)` hands it the application's
/// `Client` and logger, and a sender and header values that have already
/// been checked (ADR 0043). It encodes them for its own wire format.
public protocol MailDelivery: Sendable {
    /// Sends `mail` from `from`, or throws why it could not.
    func deliver(_ mail: Mail, from: EmailAddress, client: any Client, logger: Logger)
        async throws(MailDeliveryError)
}

/// Why a mail was not delivered (ADR 0042, ADR 0043).
///
/// `rejected`, `noSender` and `unsafeHeaderValue` cannot be fixed by trying
/// again; `unavailable` and `transport` can. A description never contains a
/// header value: it may be attacker-controlled.
public enum MailDeliveryError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The provider refused the mail: a 4xx other than 429. Not retried.
    case rejected(status: Int, body: String)

    /// The provider is busy or down: a 429 or 5xx. Retried.
    case unavailable(status: Int)

    /// No response arrived. Retried.
    case transport(String)

    /// The file adapter could not write `path`.
    case notWritten(path: String, reason: String)

    /// No sender: `app.cumulus.mail.defaultFrom` is unset.
    ///
    /// Rails analogue: the mail gem's `ArgumentError` for a missing `From`.
    case noSender

    /// A header value holds a control character other than tab, such as CR
    /// or LF (header injection). Names the field, never the value.
    case unsafeHeaderValue(field: MailHeaderField)

    public var description: String {
        switch self {
        case .rejected(let status, let body):
            "the mail provider rejected the mail with status \(status): \(body)"
        case .unavailable(let status):
            "the mail provider is unavailable (status \(status)); try again later"
        case .transport(let reason):
            "the mail provider could not be reached: \(reason)"
        case .notWritten(let path, let reason):
            "the mail could not be written to \(path): \(reason)"
        case .noSender:
            "the mail has no sender: set app.cumulus.mail.defaultFrom in configure, such as "
                + "app.cumulus.mail.defaultFrom = EmailAddress(\"noreply@example.com\")"
        case .unsafeHeaderValue(let field):
            "the mail's \(field.rawValue) holds a control character such as a line break, "
                + "which could inject a header; the mail was not sent"
        }
    }
}

/// The header values a mail carries, for naming the one
/// ``MailDeliveryError/unsafeHeaderValue(field:)`` refused (ADR 0043).
public enum MailHeaderField: String, Sendable, Equatable {
    /// The recipient's address (`To:`).
    case toAddress
    /// The recipient's display name (`To:`).
    case toName
    /// `app.cumulus.mail.defaultFrom`'s address (`From:`).
    case fromAddress
    /// `app.cumulus.mail.defaultFrom`'s display name (`From:`).
    case fromName
    /// The subject (`Subject:`).
    case subject
    /// The unsubscribe URL (`List-Unsubscribe:`).
    case listUnsubscribe
}

/// Logs each mail's recipient, subject and text part at `.info` and sends
/// nothing. The default delivery, so an app that never configures mail says
/// what it would have sent. The HTML part is not logged.
///
/// Outside development and testing, an app that sets
/// `app.cumulus.mail.defaultFrom` refuses to boot on this delivery
/// (``MailConfigurationError/logDelivery(environment:)``, ADR 0052).
///
/// Rails analogue: the sent mail Action Mailer's log subscriber prints in
/// development, with no delivery behind it.
public struct LogDelivery: MailDelivery {
    public func deliver(_ mail: Mail, from: EmailAddress, client: any Client, logger: Logger)
        async throws(MailDeliveryError)
    {
        logger.info("mail to \(mail.to.address): \(mail.subject)\n\(mail.text)")
    }
}

extension MailDelivery where Self == LogDelivery {
    /// ``LogDelivery``: log the mail, send nothing. The default. Outside
    /// development and testing, an app with a sender refuses to boot on it.
    public static var log: LogDelivery { LogDelivery() }
}
