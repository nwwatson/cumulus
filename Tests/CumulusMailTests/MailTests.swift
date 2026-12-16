import CumulusMail
import CumulusView
import Foundation
import Testing

/// `Mail` (ADR 0042 decisions 2, 3 and 5): both parts rendered at once with
/// the empty context, the HTML part escaped as a page is and the text part
/// not (ADR 0012), and the one typed header.
@Suite("Mail")
struct MailTests {
    @Test("a mail renders its HTML part inside its layout and its text part")
    func mailRendersBothParts() {
        let mail = greeting()
        #expect(mail.to == EmailAddress("reader@example.com"))
        #expect(mail.subject == "Hello")
        #expect(mail.html == "<html><body><p>Hello, Ada!</p></body></html>")
        #expect(mail.html == GreetingMail(name: "Ada").renderedHTML())
        #expect(mail.text == "Hello, Ada!\n")
        #expect(mail.text == GreetingMailText(name: "Ada").renderedText())
    }

    @Test("the HTML part escapes interpolation as a page does")
    func htmlPartEscapesInterpolation() {
        let mail = Mail(
            to: EmailAddress("reader@example.com"), subject: "Hi", html: GreetingMail(name: #"<b>&""#),
            text: GreetingMailText(name: #"<b>&""#))
        #expect(mail.html == "<html><body><p>Hello, &lt;b&gt;&amp;&quot;!</p></body></html>")
    }

    @Test("the text part is not HTML-escaped")
    func textPartIsNotEscaped() {
        let mail = Mail(
            to: EmailAddress("reader@example.com"), subject: "Hi", html: GreetingMail(name: #"<b>&""#),
            text: GreetingMailText(name: #"<b>&""#))
        #expect(mail.text == #"Hello, <b>&"!"# + "\n")
    }

    /// ADR 0042 decision 3: no flash, no form token, no importmap, and a
    /// relative asset path. Nothing refuses them; a mail that needs an
    /// asset is the need that adds an absolute one.
    @Test("a mail renders with the empty context")
    func mailRendersWithTheEmptyContext() {
        let mail = Mail(
            to: EmailAddress("reader@example.com"), subject: "Hi", html: ContextProbeMail(),
            text: ContextProbeMailText())
        #expect(mail.html == "notice= alert= field= meta= importmap= asset=/assets/logo.png")
        #expect(mail.text == "notice= asset=/assets/logo.png")
    }

    @Test("listUnsubscribe is kept verbatim and emits the RFC 8058 pair, in order")
    func headersArePreserved() {
        let url = "https://example.com/unsubscribe?token=a%2Bb&x=1"
        let mail = greeting(listUnsubscribe: url)
        #expect(mail.listUnsubscribe == url)
        #expect(mail.headers.map(\.name) == ["List-Unsubscribe", "List-Unsubscribe-Post"])
        #expect(mail.headers.map(\.value) == ["<\(url)>", "List-Unsubscribe=One-Click"])
        #expect(greeting().headers.isEmpty)
    }

    @Test("a mail round-trips through Codable")
    func mailRoundTripsThroughCodable() throws {
        var marked = greeting()
        marked.metadata = ["newsletter_id": "abc", "list.id": "1"]
        marked.tracking = [.opens, .clicks]
        for mail in [
            greeting(name: "Reader", listUnsubscribe: "https://example.com/u"), greeting(), marked,
        ] {
            let data = try JSONEncoder().encode(mail)
            #expect(try JSONDecoder().decode(Mail.self, from: data) == mail)
        }
    }

    @Test("metadata and tracking default to empty")
    func metadataAndTrackingDefaultToEmpty() {
        #expect(greeting().metadata.isEmpty)
        #expect(greeting().tracking.isEmpty)
    }

    @Test("init takes metadata and tracking as trailing parameters")
    func initTakesMetadataAndTracking() {
        let metadata = ["newsletter_id": "abc"]
        let plain = Mail(
            to: EmailAddress("reader@example.com"), subject: "Hi", html: GreetingMail(name: "Ada"),
            text: GreetingMailText(name: "Ada"), metadata: metadata, tracking: .opens)
        #expect(plain.metadata == metadata)
        #expect(plain.tracking == .opens)
        #expect(plain.listUnsubscribe == nil)
        let full = Mail(
            to: EmailAddress("reader@example.com"), subject: "Hi", html: GreetingMail(name: "Ada"),
            text: GreetingMailText(name: "Ada"), listUnsubscribe: "https://example.com/u",
            metadata: metadata, tracking: [.opens, .clicks])
        #expect(full.listUnsubscribe == "https://example.com/u")
        #expect(full.metadata == metadata)
        #expect(full.tracking == [.opens, .clicks])
    }

    /// Literal JSON in the shape the build before ADR 0078 wrote.
    @Test("a mail stored before metadata existed decodes with both empty")
    func mailStoredBeforeMetadataDecodes() throws {
        let withAll =
            #"{"to":{"address":"reader@example.com","name":"Ada"},"subject":"Hello","html":"<p>Hi</p>","text":"Hi\n","listUnsubscribe":"https://example.com/u"}"#
        let mail = try JSONDecoder().decode(Mail.self, from: Data(withAll.utf8))
        #expect(mail.to == EmailAddress("reader@example.com", name: "Ada"))
        #expect(mail.subject == "Hello")
        #expect(mail.html == "<p>Hi</p>")
        #expect(mail.text == "Hi\n")
        #expect(mail.listUnsubscribe == "https://example.com/u")
        #expect(mail.metadata.isEmpty)
        #expect(mail.tracking.isEmpty)

        let bare =
            #"{"to":{"address":"reader@example.com"},"subject":"Hello","html":"<p>Hi</p>","text":"Hi\n"}"#
        let other = try JSONDecoder().decode(Mail.self, from: Data(bare.utf8))
        #expect(other.to == EmailAddress("reader@example.com"))
        #expect(other.listUnsubscribe == nil)
        #expect(other.metadata.isEmpty)
        #expect(other.tracking.isEmpty)
    }

    /// The raw values are stored in `cumulus_jobs`; they must never change.
    @Test("tracking raw values are stable")
    func trackingRawValuesAreStable() throws {
        #expect(MailTracking.opens.rawValue == 1)
        #expect(MailTracking.clicks.rawValue == 2)
        #expect(MailTracking.opens != MailTracking.clicks)
        #expect(
            String(decoding: try JSONEncoder().encode(MailTracking([.opens, .clicks])), as: UTF8.self) == "3")
    }
}
