import ArgumentParser
import Foundation

/// `cumulus g mailer <Name> <actions…>`: writes `app/mailers/<Name>Mailer.swift`,
/// an HTML and a text view per action, `app/views/layouts/mailer.html` when
/// the app has none, and a test file (ADR 0042 decision 10). It prints no
/// step: a mailer is registered nowhere.
///
/// Rails analogue: `bin/rails generate mailer Subscriber confirmation
/// magic_link`. The divergences: the text part is `<action>.text.txt` and
/// has no layout (ADR 0042 decision 2); a mailer takes no namespace; the
/// layout is created once and kept afterwards, `--force` included (ADR 0035
/// decision 2); and nothing existing is edited.
struct GenerateMailer: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "mailer",
        abstract: "Generate a mailer, its views and its test.",
        discussion: """
            Each action gets app/views/<mailer>/<action>.html and <action>.text.txt. The text part has \
            no layout. app/views/layouts/mailer.html is created when it is missing and otherwise kept, \
            --force included. A mailer is registered nowhere, so nothing is printed to do by hand.
            """
    )

    @Argument(help: "The mailer's name: Subscriber, SubscriberMailer or subscriber.")
    var name: String

    @Argument(help: "The actions: confirmation, magic_link or magicLink.")
    var actions: [String] = []

    @Option(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    @OptionGroup var write: WriteOptions

    func validate() throws {
        _ = try write.policy()
        _ = try parsed()
    }

    func run() throws {
        print(try report(), terminator: "")
    }

    /// Writes the files and returns the report `run()` prints: one status
    /// line per file.
    func report() throws -> String {
        let app = try Dev.applicationDirectory(directory)
        let emitter = try parsed()
        let outcomes = try GeneratedFileWriter(app: app).write(
            Self.files(emitter), policy: write.policy())
        return GeneratedFileWriter.report(outcomes, steps: [])
    }

    /// The emitter for the name and actions, or a usage error.
    func parsed() throws -> MailerEmitter {
        let type: String
        do {
            type = try GeneratorNames.suffixedType(name, suffix: "Mailer")
        } catch {
            throw ValidationError(error.description)
        }
        guard !actions.isEmpty else { throw ValidationError("name at least one action, such as welcome") }
        var methods: [String: String] = [:]
        var viewTypes: [String: String] = [:]
        let emitter = MailerEmitter(type: type, actions: actions)
        for action in actions {
            // The check is on the method the action becomes, not the action as
            // typed: `in_` camel-cases to `in`, a keyword.
            let method = MailerEmitter.method(action)
            guard let first = action.first, first.isASCII, first.isLowercase,
                action.allSatisfy(GeneratorNames.isIdentifierCharacter), !FieldSpec.keywords.contains(action),
                !FieldSpec.keywords.contains(method)
            else {
                throw ValidationError("'\(action)' is not an action name: use a lower-case Swift identifier")
            }
            if let other = methods[method] {
                throw ValidationError("'\(other)' and '\(action)' name one method, \(method)")
            }
            methods[method] = action
            // Two views whose types differ only in case cannot both build.
            for viewType in [emitter.htmlType(action), emitter.textType(action)] {
                let key = viewType.lowercased()
                if let other = viewTypes[key] {
                    throw ValidationError(
                        "'\(other)' and '\(action)' name one view type, \(viewType), ignoring case")
                }
                viewTypes[key] = action
            }
        }
        return emitter
    }

    /// Every file: the mailer, each action's two views, the layout (written
    /// only when missing), the test.
    static func files(_ emitter: MailerEmitter) -> [GeneratedFile] {
        var files = [GeneratedFile(path: emitter.path, text: emitter.mailer())]
        for action in emitter.actions {
            files += [
                GeneratedFile(
                    path: "app/views/" + emitter.htmlViewPath(action), text: emitter.htmlView(action)),
                GeneratedFile(
                    path: "app/views/" + emitter.textViewPath(action), text: emitter.textView(action)),
            ]
        }
        files.append(
            GeneratedFile(path: MailerEmitter.layoutPath, text: MailerEmitter.layout(), createIfMissing: true)
        )
        files.append(GeneratedFile(path: emitter.testPath, text: emitter.tests()))
        return files
    }
}
