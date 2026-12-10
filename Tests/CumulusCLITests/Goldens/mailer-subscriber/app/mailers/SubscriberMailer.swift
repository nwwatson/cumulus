import CumulusCore
import CumulusMail

/// The mails of `SubscriberMailer`. Rails analogue:
/// `app/mailers/subscriber_mailer.rb`. Send one with
/// `try await mailer.confirmation(to: address).deliverNow(on: req.mail)`, or
/// queue it with `deliverLater(on: req.queue)`.
struct SubscriberMailer: Sendable {
    /// `app.cumulus.baseURL`, for absolute links. Rails: `default_url_options`.
    var baseURL: BaseURL

    /// Rails analogue: `confirmation`.
    func confirmation(to: EmailAddress) -> Mail {
        Mail(
            to: to,
            subject: "Confirmation",
            html: SubscriberMailerConfirmation(),
            text: SubscriberMailerConfirmationText())
    }

    /// Rails analogue: `magic_link`.
    func magicLink(to: EmailAddress) -> Mail {
        Mail(
            to: to,
            subject: "Magic link",
            html: SubscriberMailerMagicLink(),
            text: SubscriberMailerMagicLinkText())
    }
}
