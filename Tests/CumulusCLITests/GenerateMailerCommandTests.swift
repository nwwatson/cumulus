import ArgumentParser
import CumulusTemplates
import Foundation
import Testing

@testable import cumulus_cli

/// `cumulus g mailer` (ADR 0042 decision 10).
@Suite("cumulus g mailer")
struct GenerateMailerCommandTests {
    static let sampleArguments = ["Subscriber", "confirmation", "magicLink"]

    @Test("parses the name, the actions, --directory, --force and --skip")
    func parsesTheCommand() throws {
        let plain = try Self.command(Self.sampleArguments)
        #expect(plain.name == "Subscriber")
        #expect(plain.actions == ["confirmation", "magicLink"])
        #expect(plain.directory == ".")
        #expect(try plain.write.policy() == .refuse)

        let forced = try #require(
            CumulusCLI.parseAsRoot([
                "generate", "mailer", "Digest", "weekly", "--directory", "app", "--force",
            ])
                as? GenerateMailer)
        #expect(forced.directory == "app")
        #expect(try forced.write.policy() == .force)

        let skipped = try Self.command(["Digest", "weekly", "--skip"])
        #expect(try skipped.write.policy() == .skip)
    }

    @Test(
        "the Mailer suffix is optional",
        arguments: ["Subscriber", "SubscriberMailer", "subscriber", "subscriber_mailer"])
    func suffixIsOptional(name: String) throws {
        #expect(try Self.files([name, "confirmation"]) == (try Self.files(["Subscriber", "confirmation"])))
    }

    @Test("a name that is only the suffix is refused", arguments: ["Mailer", "mailer"])
    func bareSuffixIsRefused(name: String) throws {
        try Self.expectUsageError([name, "welcome"], contains: "names no mailer")
    }

    @Test("the files are the mailer, each action's two views, the layout and the test, in order")
    func fileList() throws {
        let paths = try Self.files(Self.sampleArguments).map(\.path)
        #expect(
            paths == [
                "app/mailers/SubscriberMailer.swift",
                "app/views/subscriber_mailer/confirmation.html",
                "app/views/subscriber_mailer/confirmation.text.txt",
                "app/views/subscriber_mailer/magic_link.html",
                "app/views/subscriber_mailer/magic_link.text.txt",
                "app/views/layouts/mailer.html",
                "Tests/AppTests/SubscriberMailerTests.swift",
            ])
        for path in paths where path.hasSuffix(".txt") { #expect(path.hasSuffix(".text.txt")) }
        #expect(!paths.contains("app/views/layouts/mailer.txt"))
    }

    @Test("writes the sample mailer into an app, matching the golden")
    func writesTheSampleMailer() throws {
        try GeneratorTestSupport.withApp { app in
            let command = try Self.command(Self.sampleArguments + ["--directory", app.path])
            let files = GenerateMailer.files(try command.parsed())
            let report = try command.report()
            for file in files {
                #expect(try Data(contentsOf: app.appendingPathComponent(file.path)) == file.contents)
            }
            let outcomes = files.map { GeneratedFileWriter.Outcome(path: $0.path, action: .create) }
            let stdout = GeneratedFileWriter.report(outcomes, steps: [])
            #expect(report == stdout)
            #expect(stdout.components(separatedBy: "\n").filter { $0.hasPrefix("create  ") }.count == 7)
            #expect(!stdout.contains("Next steps"))
            try GeneratorTestSupport.expectGolden("mailer-subscriber", files: files, stdout: stdout)
        }
    }

    @Test(
        "each view's type is the one the mailer spells, by the template compiler's own rule",
        arguments: ["confirmation", "magicLink", "magic_link", "sendHTML", "step2"])
    func viewTypesMatchTheCompiler(action: String) throws {
        let emitter = MailerEmitter(type: "SubscriberMailer", actions: [action])
        let source = emitter.mailer()
        for (path, type) in [
            (emitter.htmlViewPath(action), emitter.htmlType(action)),
            (emitter.textViewPath(action), emitter.textType(action)),
        ] {
            #expect(try TemplateTypeName.derive(fromViewPath: path).qualified == type, "\(path)")
            #expect(source.contains("\(type)()"), "\(type)")
        }
        let layout = try TemplateTypeName.derive(fromViewPath: "layouts/mailer.html")
        #expect(layout.qualified == "Layouts.Mailer")
        #expect(emitter.htmlView(action).contains("@layout(Layouts.Mailer())"))
    }

    @Test("snake and camel actions plan the same files")
    func snakeAndCamelActionsAgree() throws {
        #expect(
            try Self.files(["Subscriber", "magic_link"]) == (try Self.files(["Subscriber", "magicLink"])))
    }

    @Test("no action is a usage error with usage")
    func noActionIsAUsageError() throws {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "mailer", "Subscriber"])
            Issue.record("a mailer with no action parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            let message = CumulusCLI.fullMessage(for: error)
            #expect(message.contains("Usage: cumulus generate mailer"), "\(message)")
            #expect(message.contains("at least one action"), "\(message)")
        }
    }

    @Test(
        "an action that is not a lower-case Swift identifier is refused naming it, writing nothing",
        arguments: ["Magic", "magic-link", "1st", "class", "_x", "in_", "self__"])
    func badActionIsRefusedNamingIt(action: String) throws {
        try Self.expectUsageError(["Subscriber", action], contains: "'\(action)'")
        try GeneratorTestSupport.withApp { app in
            let before = try GeneratorTestSupport.snapshot(app)
            #expect(throws: (any Error).self) {
                try GeneratorTestSupport.runCommand(
                    ["g", "mailer", "Subscriber", action, "--directory", app.path])
            }
            #expect(try GeneratorTestSupport.snapshot(app) == before)
        }
    }

    @Test(
        "a repeated or colliding action is refused naming both",
        arguments: [
            ["welcome", "welcome"], ["magic_link", "magicLink"], ["magicLink", "magiclink"],
            ["digest", "digestText"],
        ])
    func duplicateAndCollidingActionsAreRefused(actions: [String]) throws {
        try Self.expectUsageError(["Subscriber"] + actions, contains: "'\(actions[0])'")
        try Self.expectUsageError(["Subscriber"] + actions, contains: "'\(actions[1])'")
    }

    @Test("a namespaced name is refused", arguments: ["Admin::Subscriber", "admin/subscriber"])
    func namespaceIsRefused(name: String) throws {
        try Self.expectUsageError([name, "welcome"], contains: "not a valid name")
    }

    @Test("the layout is created once, then kept, --force included")
    func layoutIsCreatedOnceThenKept() throws {
        try GeneratorTestSupport.withApp { app in
            func layoutOutcome(_ arguments: [String]) throws -> GeneratedFileWriter.Outcome.Action {
                let command = try Self.command(arguments + ["--directory", app.path])
                let report = try command.report()
                let line = try #require(
                    report.components(separatedBy: "\n").first { $0.hasSuffix(MailerEmitter.layoutPath) })
                return try #require(
                    [
                        ("create  ", GeneratedFileWriter.Outcome.Action.create),
                        ("identical  ", .identical), ("skip    ", .skip), ("force   ", .force),
                    ].first { line.hasPrefix($0.0) }?.1)
            }
            let layout = app.appendingPathComponent(MailerEmitter.layoutPath)

            #expect(try layoutOutcome(Self.sampleArguments) == .create)
            #expect(try layoutOutcome(["Digest", "weekly"]) == .identical)

            let mine = Data("@template(children: Slot)\n@children\n".utf8)
            try mine.write(to: layout)
            #expect(try layoutOutcome(["Newsletter", "issue"]) == .skip)
            #expect(try Data(contentsOf: layout) == mine)
            #expect(try layoutOutcome(["Comment", "reply", "--force"]) == .skip)
            #expect(try Data(contentsOf: layout) == mine)
        }
    }

    @Test("an edited file is refused, naming both; --skip keeps and --force overwrites; not the layout")
    func refusesToOverwrite() throws {
        try GeneratorTestSupport.withApp { app in
            let arguments = ["g", "mailer"] + Self.sampleArguments + ["--directory", app.path]
            try GeneratorTestSupport.runCommand(arguments)
            try GeneratorTestSupport.runCommand(arguments)

            let paths = ["app/mailers/SubscriberMailer.swift", "app/views/subscriber_mailer/magic_link.html"]
            let mine = Data("// mine\n".utf8)
            for path in paths { try mine.write(to: app.appendingPathComponent(path)) }
            let layoutBytes = try Data(contentsOf: app.appendingPathComponent(MailerEmitter.layoutPath))
            let before = try GeneratorTestSupport.snapshot(app)
            do {
                try GeneratorTestSupport.runCommand(arguments)
                Issue.record("a re-run over edited files succeeded")
            } catch {
                #expect(CumulusCLI.exitCode(for: error) == .failure)
                let message = CumulusCLI.message(for: error)
                for path in paths { #expect(message.contains(path), "\(message)") }
                #expect(!message.contains("layouts/mailer.html"), "\(message)")
            }
            #expect(try GeneratorTestSupport.snapshot(app) == before)

            try GeneratorTestSupport.runCommand(arguments + ["--skip"])
            for path in paths { #expect(try Data(contentsOf: app.appendingPathComponent(path)) == mine) }

            try GeneratorTestSupport.runCommand(arguments + ["--force"])
            for file in try Self.files(Self.sampleArguments) {
                #expect(try Data(contentsOf: app.appendingPathComponent(file.path)) == file.contents)
            }
            #expect(try Data(contentsOf: app.appendingPathComponent(MailerEmitter.layoutPath)) == layoutBytes)
        }
    }

    @Test("refuses a directory that is not an application, writing nothing")
    func refusesANonApplication() throws {
        try GeneratorTestSupport.withTemporaryDirectory { directory in
            let command = try Self.command(["Subscriber", "welcome", "--directory", directory.path])
            #expect(throws: DevError.notAnApplication(directory.standardizedFileURL.path)) {
                try command.run()
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }

    @Test("no generated Swift line is longer than the generated app's line length")
    func lineLength() throws {
        let name = String(repeating: "abcdefghij", count: 4)
        for arguments in [[name, "welcome", "a_long_action_name_for_a_mail"], Self.sampleArguments] {
            for file in try Self.files(arguments) where file.path.hasSuffix(".swift") {
                for line in String(decoding: file.contents, as: UTF8.self).components(separatedBy: "\n")
                where line.count > SwiftLayout.lineLength {
                    Issue.record("\(file.path): \(line.count) columns:\n\(line)")
                }
            }
        }
    }

    @Test("every type the mailer file spells is its own or reserved")
    func everyEmittedTypeIsReserved() throws {
        let emitter = try Self.command(Self.sampleArguments).parsed()
        var own: Set<String> = [emitter.type]
        for action in emitter.actions { own.formUnion([emitter.htmlType(action), emitter.textType(action)]) }
        let regex = try Regex(#"(?:(?:: |-> |as )|<)([A-Z][A-Za-z0-9_]*)|\b([A-Z][A-Za-z0-9_]*)\("#)
        var spelled: Set<String> = []
        for line in emitter.mailer().components(separatedBy: "\n")
        where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
            for match in line.matches(of: regex) {
                for index in 1..<match.output.count {
                    if let name = match.output[index].substring { spelled.insert(String(name)) }
                }
            }
        }
        let missing = spelled.subtracting(own).subtracting(GeneratorNames.reservedTypes)
        #expect(missing.isEmpty, "types the mailer file spells that are not reserved: \(missing.sorted())")
        #expect(spelled.contains("EmailAddress"))
    }

    // MARK: Helpers

    /// The parsed command for the arguments after `g mailer`.
    static func command(_ arguments: [String]) throws -> GenerateMailer {
        try #require(CumulusCLI.parseAsRoot(["g", "mailer"] + arguments) as? GenerateMailer)
    }

    /// The files the command plans for the arguments after `g mailer`.
    static func files(_ arguments: [String]) throws -> [GeneratedFile] {
        GenerateMailer.files(try command(arguments).parsed())
    }

    /// Expects the arguments after `g mailer` to be refused as a usage error
    /// whose message contains `text`.
    static func expectUsageError(
        _ arguments: [String], contains text: String, sourceLocation: SourceLocation = #_sourceLocation
    ) throws {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "mailer"] + arguments)
            Issue.record("\(arguments) parsed", sourceLocation: sourceLocation)
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure, sourceLocation: sourceLocation)
            let message = CumulusCLI.message(for: error)
            #expect(message.contains(text), "\(message)", sourceLocation: sourceLocation)
        }
    }
}
