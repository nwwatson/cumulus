import CumulusCore
import CumulusMail
import Testing

@testable import App

/// Builds each mail of `SubscriberMailer` and checks who it is for and its
/// subject. Building a mail renders both parts, so each test also runs the
/// views and the layout. No database. Rails analogue:
/// `test/mailers/subscriber_mailer_test.rb`.
@Suite("SubscriberMailer")
struct SubscriberMailerTests {
    @Test("confirmation is addressed and has its subject")
    func confirmation() throws {
        let mailer = SubscriberMailer(baseURL: try BaseURL("http://localhost:8080"))
        let mail = mailer.confirmation(to: EmailAddress("reader@example.com"))
        #expect(mail.to == EmailAddress("reader@example.com"))
        #expect(mail.subject == "Confirmation")
    }

    @Test("magicLink is addressed and has its subject")
    func magicLink() throws {
        let mailer = SubscriberMailer(baseURL: try BaseURL("http://localhost:8080"))
        let mail = mailer.magicLink(to: EmailAddress("reader@example.com"))
        #expect(mail.to == EmailAddress("reader@example.com"))
        #expect(mail.subject == "Magic link")
    }
}
