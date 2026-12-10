/// Writes `cumulus g mailer`'s files (ADR 0042 decision 10): the mailer
/// struct, an HTML and a text view per action, the mailer layout and one
/// test file. Rails analogue: the templates of `bin/rails generate mailer`.
/// The divergences: the text part is `<action>.text.txt` (ADR 0042 decision
/// 2), only the HTML part has a layout, and there is no mailer base class
/// (a mailer is a struct whose methods return `Mail`).
struct MailerEmitter {
    /// The mailer's type: `SubscriberMailer`.
    let type: String
    /// The actions as typed, in order.
    let actions: [String]

    /// The layout the HTML parts use, written once.
    static let layoutPath = "app/views/layouts/mailer.html"

    /// `subscriber_mailer`: the view directory and the Rails file's stem.
    var snake: String { GeneratorNames.underscore(type) }
    /// `app/mailers/SubscriberMailer.swift`.
    var path: String { "app/mailers/\(type).swift" }
    /// `Tests/AppTests/SubscriberMailerTests.swift`.
    var testPath: String { "Tests/AppTests/\(type)Tests.swift" }

    /// `magicLink`: the method for an action as typed.
    static func method(_ action: String) -> String { FieldSpec.camelCased(action) }
    /// `magic_link`: the views' stem.
    static func stem(_ action: String) -> String { GeneratorNames.underscore(method(action)) }
    /// `MagicLink`.
    static func actionType(_ action: String) -> String { GeneratorNames.upperFirst(method(action)) }

    /// `SubscriberMailerMagicLink`: the HTML view's type.
    func htmlType(_ action: String) -> String { type + Self.actionType(action) }
    /// `SubscriberMailerMagicLinkText`: the text view's type.
    func textType(_ action: String) -> String { htmlType(action) + "Text" }
    /// `subscriber_mailer/magic_link.html`, relative to the views root.
    func htmlViewPath(_ action: String) -> String { "\(snake)/\(Self.stem(action)).html" }
    /// `subscriber_mailer/magic_link.text.txt`, relative to the views root.
    func textViewPath(_ action: String) -> String { "\(snake)/\(Self.stem(action)).text.txt" }

    /// The mailer file: one method per action returning a `Mail`.
    func mailer() -> String {
        var lines = ["import CumulusCore", "import CumulusMail", ""]
        let first = Self.method(actions[0])
        lines += SwiftLayout.docComment(
            "The mails of `\(type)`. Rails analogue: `app/mailers/\(snake).rb`. Send one with "
                + "`try await mailer.\(first)(to: address).deliverNow(on: req.mail)`, or queue it with "
                + "`deliverLater(on: req.queue)`.",
            indent: 0)
        lines += ["struct \(type): Sendable {"]
        lines += SwiftLayout.docComment(
            "`app.cumulus.baseURL`, for absolute links. Rails: `default_url_options`.", indent: 4)
        lines.append("    var baseURL: BaseURL")
        for action in actions {
            lines.append("")
            lines += SwiftLayout.docComment("Rails analogue: `\(Self.stem(action))`.", indent: 4)
            lines.append("    func \(Self.method(action))(to: EmailAddress) -> Mail {")
            lines += SwiftLayout.callPerLine(
                "Mail(",
                [
                    "to: to", "subject: \"\(GeneratorNames.humanize(Self.method(action)))\"",
                    "html: \(htmlType(action))()", "text: \(textType(action))()",
                ], close: ")", indent: 8)
            lines.append("    }")
        }
        lines.append("}")
        return Self.file(lines)
    }

    /// `app/views/subscriber_mailer/magic_link.html`, laid out by the mailer
    /// layout.
    func htmlView(_ action: String) -> String {
        Self.file([
            "@template()",
            "@layout(Layouts.Mailer())",
            "<h1>\(type)#\(Self.method(action))</h1>",
            "<p>Find me in app/views/\(htmlViewPath(action))</p>",
        ])
    }

    /// `app/views/subscriber_mailer/magic_link.text.txt`: no layout.
    func textView(_ action: String) -> String {
        Self.file([
            "@template()",
            "\(type)#\(Self.method(action))",
            "",
            "Find me in app/views/\(textViewPath(action))",
        ])
    }

    /// `app/views/layouts/mailer.html`: a table frame around the page.
    static func layout() -> String {
        """
        @template(children: Slot)
        <!DOCTYPE html>
        <html>
          <head>
            <meta http-equiv="Content-Type" content="text/html; charset=utf-8">
            <meta name="viewport" content="width=device-width, initial-scale=1.0">
          </head>
          <body style="margin: 0; padding: 0; background-color: #f4f4f5;">
            <table role="presentation" width="100%" cellpadding="0" cellspacing="0">
              <tr>
                <td align="center" style="padding: 24px 16px;">
                  <table role="presentation" width="600" cellpadding="0" cellspacing="0" style="max-width: 600px; width: 100%;">
                    <tr>
                      <td style="background-color: #ffffff; border-radius: 8px; padding: 32px; border: 1px solid #e4e4e7;">
                        @children
                      </td>
                    </tr>
                  </table>
                </td>
              </tr>
            </table>
          </body>
        </html>

        """
    }

    /// `Tests/AppTests/SubscriberMailerTests.swift`: one test per action
    /// builds the mail and checks its recipient and subject. No database.
    func tests() -> String {
        var lines = [
            "import CumulusCore", "import CumulusMail", "import Testing", "", "@testable import App", "",
        ]
        lines += SwiftLayout.docComment(
            "Builds each mail of `\(type)` and checks who it is for and its subject. Building a mail "
                + "renders both parts, so each test also runs the views and the layout. No database. "
                + "Rails analogue: `test/mailers/\(snake)_test.rb`.",
            indent: 0)
        lines += ["@Suite(\"\(type)\")", "struct \(type)Tests {"]
        for (index, action) in actions.enumerated() {
            if index > 0 { lines.append("") }
            let method = Self.method(action)
            lines += [
                "    @Test(\"\(method) is addressed and has its subject\")",
                "    func \(method)() throws {",
            ]
            lines += SwiftLayout.layout(
                .call(
                    "let mailer = \(type)(", [.text("baseURL: try BaseURL(\"http://localhost:8080\")")], ")"),
                indent: 8)
            lines += SwiftLayout.layout(
                .call(
                    "let mail = mailer.\(method)(", [.text("to: EmailAddress(\"reader@example.com\")")], ")"),
                indent: 8)
            lines += [
                "        #expect(mail.to == EmailAddress(\"reader@example.com\"))",
                "        #expect(mail.subject == \"\(GeneratorNames.humanize(method))\")",
                "    }",
            ]
        }
        lines.append("}")
        return Self.file(lines)
    }

    private static func file(_ lines: [String]) -> String {
        lines.joined(separator: "\n") + "\n"
    }
}
