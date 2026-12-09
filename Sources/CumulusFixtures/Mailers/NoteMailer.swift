import CumulusCore
import CumulusMail

/// The fixture's mailer (#297, ADR 0042): a plain struct whose methods
/// return `Mail`, or `Mail?` to decline. Rails analogue: a dummy app's
/// `app/mailers/note_mailer.rb`.
///
/// The only place a mail's two parts are compiled by the real plugin and
/// rendered with no request: `views/note_mailer/shared.html` inside
/// `views/layouts/mailer.html` with the `MailerCtaButton` component, and
/// `views/note_mailer/shared.text.txt`. Its links are absolute, from
/// `app.cumulus.baseURL`. None of its views reads `Current.site`: a
/// `RequestLocal` read outside a request traps.
struct NoteMailer {
    var baseURL: BaseURL

    /// Tells `recipient` about `note`, linking to the note's page. The link
    /// carries a query with two pairs, so it holds an `&` that the HTML part
    /// escapes and the text part does not.
    func shared(_ note: Note, to recipient: EmailAddress) -> Mail {
        let link = baseURL.absolute(
            Routes.notes.path(note.title).query(["ref": "mail", "to": recipient.address]))
        return Mail(
            to: recipient, subject: "Shared with you: \(note.title)",
            html: NoteMailerShared(note: note, link: link),
            text: NoteMailerSharedText(note: note, link: link),
            listUnsubscribe: baseURL.absolute(Routes.root.path().query(["unsubscribe": recipient.address])))
    }

    /// The first of `notes` as a shared mail, or `nil` when there are none:
    /// the shape of a digest that declines to send an empty issue.
    func digest(_ notes: [Note], to recipient: EmailAddress) -> Mail? {
        guard let first = notes.first else { return nil }
        return shared(first, to: recipient)
    }
}
