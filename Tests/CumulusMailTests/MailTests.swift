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
        for mail in [greeting(name: "Reader", listUnsubscribe: "https://example.com/u"), greeting()] {
            let data = try JSONEncoder().encode(mail)
            #expect(try JSONDecoder().decode(Mail.self, from: data) == mail)
        }
    }
}
