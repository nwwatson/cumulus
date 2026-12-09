import CumulusCore
import CumulusData
import CumulusMail
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

/// The fixture's `NoteMailer` (#297, ADR 0042): a mail's HTML part, its
/// layout and component, and its text part, compiled by the real plugin and
/// rendered from a bare application with no `configure` and no request.
/// The notes are built in memory; nothing touches the `notes` collection.
@Suite("Fixture mailer")
struct FixtureMailerTests {
    static func note(_ title: String) -> Note {
        Note(id: ObjectID(), title: title, body: "Loves lace.", author: Author(name: "Ada"))
    }

    static let reader = EmailAddress("reader@example.com")

    @Test("the shared mail renders its HTML part inside the mail layout, and its text part")
    func sharedMailRendersInsideItsLayout() async throws {
        try await withApp { app in
            let mail = NoteMailer(baseURL: app.cumulus.baseURL).shared(Self.note("Lace"), to: Self.reader)
            #expect(mail.to == Self.reader)
            #expect(mail.subject == "Shared with you: Lace")
            #expect(
                mail.html
                    == "\n<!DOCTYPE html>\n<html>\n  <body style=\"margin: 0; padding: 0;\">\n"
                    + "    <table role=\"presentation\" width=\"100%\">\n"
                    + "      <tr><td><h1>Cumulus Fixture</h1></td></tr>\n      <tr><td>\n\n"
                    + "<p>Ada shared <strong>Lace</strong> with you.</p>\n\n"
                    + "<a href=\"http://localhost:8080/notes/Lace?ref=mail&amp;to=reader%40example.com\""
                    + " style=\"display: inline-block; padding: 12px 24px;\">Read the note</a>\n\n"
                    + "</td></tr>\n    </table>\n  </body>\n</html>\n")
            #expect(
                mail.text
                    == "Ada shared \"Lace\" with you.\n\n"
                    + "Read the note: http://localhost:8080/notes/Lace?ref=mail&to=reader%40example.com\n")
            #expect(mail.listUnsubscribe == "http://localhost:8080/?unsubscribe=reader%40example.com")
        }
    }

    @Test("links are absolute, on app.cumulus.baseURL")
    func linksAreAbsolute() async throws {
        try await withApp { app in
            let local = NoteMailer(baseURL: app.cumulus.baseURL).shared(Self.note("Lace"), to: Self.reader)
            #expect(local.html.contains("href=\"http://localhost:8080/notes/Lace?"))
            #expect(local.text.contains("http://localhost:8080/notes/Lace?"))

            app.cumulus.baseURL = try BaseURL("https://fixture.example")
            let deployed = NoteMailer(baseURL: app.cumulus.baseURL).shared(Self.note("Lace"), to: Self.reader)
            #expect(deployed.html.contains("href=\"https://fixture.example/notes/Lace?"))
            #expect(deployed.text.contains("https://fixture.example/notes/Lace?"))
            #expect(deployed.listUnsubscribe?.hasPrefix("https://fixture.example/") == true)
            #expect(!deployed.html.contains("localhost"))
        }
    }

    @Test("the compiled HTML part escapes and the text part does not")
    func compiledHTMLEscapesAndTextDoesNot() async throws {
        try await withApp { app in
            let mail = NoteMailer(baseURL: app.cumulus.baseURL).shared(
                Self.note("<Ada & Co>"), to: Self.reader)
            #expect(mail.html.contains("<strong>&lt;Ada &amp; Co&gt;</strong>"))
            #expect(mail.html.contains("&amp;to="))
            #expect(!mail.html.contains("<Ada"))
            #expect(mail.text.contains("\"<Ada & Co>\""))
            #expect(mail.text.contains("&to="))
            #expect(!mail.text.contains("&amp;"))
        }
    }

    @Test("an empty digest declines to send")
    func emptyDigestDeclines() async throws {
        try await withApp { app in
            let mailer = NoteMailer(baseURL: app.cumulus.baseURL)
            #expect(mailer.digest([], to: Self.reader) == nil)
            #expect(mailer.digest([Self.note("Lace")], to: Self.reader)?.subject == "Shared with you: Lace")
        }
    }
}
