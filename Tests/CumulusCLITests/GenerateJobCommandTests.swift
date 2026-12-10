import ArgumentParser
import Foundation
import Testing

@testable import cumulus_cli

/// `cumulus g job` (ADR 0040 §10).
@Suite("cumulus g job")
struct GenerateJobCommandTests {
    /// Every field type, an optional and a reference, so the golden shows
    /// all three imports and a wrapped initializer.
    static let sampleArguments = [
        "SendNewsletter", "newsletter:references", "subject", "send_at:datetime?", "urgent:bool",
    ]

    @Test("parses the name, the field specs, --directory, --force and --skip")
    func parsesTheCommand() throws {
        let plain = try #require(
            CumulusCLI.parseAsRoot(["g", "job", "SendNewsletter", "newsletter:references"]) as? GenerateJob)
        #expect(plain.name == "SendNewsletter")
        #expect(plain.fields == ["newsletter:references"])
        #expect(plain.directory == ".")
        #expect(try plain.write.policy() == .refuse)

        let forced = try #require(
            CumulusCLI.parseAsRoot(["generate", "job", "Cleanup", "--directory", "app", "--force"])
                as? GenerateJob)
        #expect(forced.fields.isEmpty)
        #expect(forced.directory == "app")
        #expect(try forced.write.policy() == .force)

        let skipped = try #require(CumulusCLI.parseAsRoot(["g", "job", "Cleanup", "--skip"]) as? GenerateJob)
        #expect(try skipped.write.policy() == .skip)

        #expect(throws: (any Error).self) {
            try CumulusCLI.parseAsRoot(["g", "job", "Cleanup", "--skip", "--force"])
        }
    }

    @Test(
        "the Job suffix is optional",
        arguments: ["SendNewsletter", "SendNewsletterJob", "send_newsletter", "send_newsletter_job"])
    func suffixIsOptional(name: String) throws {
        let expected = try Self.files(["SendNewsletter", "newsletter:references"])
        #expect(try Self.files([name, "newsletter:references"]) == expected)
        #expect(
            expected.map(\.path) == [
                "app/jobs/SendNewsletterJob.swift", "Tests/AppTests/SendNewsletterJobTests.swift",
            ])
    }

    @Test("writes the sample job into an app, matching the golden")
    func writesTheSampleJob() throws {
        try GeneratorTestSupport.withApp { app in
            let command = try Self.command(Self.sampleArguments + ["--directory", app.path])
            let (type, fields) = try command.parsed()
            let files = GenerateJob.files(type, fields: fields)
            try command.run()
            for file in files {
                #expect(try Data(contentsOf: app.appendingPathComponent(file.path)) == file.contents)
            }
            let outcomes = files.map { GeneratedFileWriter.Outcome(path: $0.path, action: .create) }
            let stdout = GeneratedFileWriter.report(outcomes, steps: GenerateJob.steps(type))
            try GeneratorTestSupport.expectGolden("job-send-newsletter", files: files, stdout: stdout)
        }
    }

    @Test("a job with no fields holds only perform and imports only CumulusQueue")
    func noFields() throws {
        let files = try Self.files(["Cleanup"])
        let job = String(decoding: files[0].contents, as: UTF8.self)
        let test = String(decoding: files[1].contents, as: UTF8.self)
        #expect(job.hasPrefix("import CumulusQueue\n\n///"))
        #expect(job.contains("struct CleanupJob: Job {\n    func perform"))
        #expect(!job.contains("CumulusData"))
        #expect(test.contains("enqueue(CleanupJob())"))
    }

    @Test(
        "imports follow the fields",
        arguments: [
            ("count:int", false, false), ("at:datetime", true, false), ("post:references", false, true),
        ])
    func importsFollowTheFields(spec: String, foundation: Bool, data: Bool) throws {
        for file in try Self.files(["Report", spec]) {
            let text = String(decoding: file.contents, as: UTF8.self)
            #expect(text.contains("import Foundation") == foundation, "\(file.path)")
            #expect(text.contains("import CumulusData") == data, "\(file.path)")
            #expect(text.contains("import CumulusQueue"))
        }
    }

    @Test("prints one step: the exact line and the file it goes in")
    func printsTheRegistrationStep() throws {
        let steps = GenerateJob.steps("SendNewsletterJob")
        #expect(steps.count == 1)
        let step = try #require(steps.first)
        #expect(step.contains("app/config/configure.swift"))
        #expect(step.contains("`app.cumulus.queue.jobs`"))
        #expect(step.contains("import CumulusQueue"))
        #expect(step.hasSuffix("\n\n        " + GenerateJob.jobsLine("SendNewsletterJob")))
        #expect(
            GenerateJob.jobsLine("SendNewsletterJob") == "app.cumulus.queue.jobs = [SendNewsletterJob.self]")
    }

    @Test(
        "a type outside the grammar is refused naming the field, and nothing is written",
        arguments: ["newsletterID:ObjectID", "status:Post.Status", "at:date", "x:uuid"])
    func unknownTypeIsRefusedNamingTheField(spec: String) throws {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "job", "Send", spec])
            Issue.record("'\(spec)' parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            let message = CumulusCLI.message(for: error)
            #expect(message.contains("'\(spec)'"), "\(message)")
            for type in FieldType.accepted { #expect(message.contains(type), "\(message)") }
            if spec.hasSuffix("ObjectID") {
                #expect(message.contains(":references"), "\(message)")
                #expect(!message.contains("enums are written by hand"), "\(message)")
            }
        }
        try GeneratorTestSupport.withApp { app in
            let before = try GeneratorTestSupport.snapshot(app)
            #expect(throws: (any Error).self) {
                try GeneratorTestSupport.runCommand(["g", "job", "Send", spec, "--directory", app.path])
            }
            #expect(try GeneratorTestSupport.snapshot(app) == before)
        }
    }

    @Test(
        "a modifier is refused, naming the spec",
        arguments: ["slug:string:unique", "n:int:index", "a:int:nope", "a:b:c:d"])
    func modifiersAreRefused(spec: String) throws {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "job", "Send", spec])
            Issue.record("'\(spec)' parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            #expect(CumulusCLI.message(for: error).contains("'\(spec)'"))
        }
    }

    @Test("a job may use names a model reserves, and an optional bool; a model still may not")
    func jobFieldsMayUseModelOnlyNames() throws {
        let fields = try FieldSpec.parse(all: ["id", "created_at", "urgent:bool?"], for: .job)
        let source = JobEmitter.job("XJob", fields: fields)
        for line in ["var id: String", "var createdAt: String", "var urgent: Bool?"] {
            #expect(source.contains(line), "\(line)")
        }
        for spec in ["id", "created_at", "urgent:bool?"] {
            #expect(throws: FieldSpecError.self) { try FieldSpec.parse(spec) }
        }
    }

    @Test("a name that is only the suffix is refused", arguments: ["Job", "job"])
    func bareSuffixIsRefused(name: String) throws {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "job", name])
            Issue.record("'\(name)' parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            #expect(CumulusCLI.message(for: error).contains("names no job"))
        }
    }

    @Test("an edited file is refused, naming both; --skip keeps and --force overwrites")
    func refusesToOverwrite() throws {
        try GeneratorTestSupport.withApp { app in
            let arguments = ["g", "job", "SendNewsletter", "newsletter:references", "--directory", app.path]
            try GeneratorTestSupport.runCommand(arguments)
            // An unchanged re-run is identical, so it succeeds.
            try GeneratorTestSupport.runCommand(arguments)

            let paths = ["app/jobs/SendNewsletterJob.swift", "Tests/AppTests/SendNewsletterJobTests.swift"]
            let mine = Data("// mine\n".utf8)
            for path in paths { try mine.write(to: app.appendingPathComponent(path)) }
            let before = try GeneratorTestSupport.snapshot(app)
            do {
                try GeneratorTestSupport.runCommand(arguments)
                Issue.record("a re-run over edited files succeeded")
            } catch {
                #expect(CumulusCLI.exitCode(for: error) == .failure)
                let message = CumulusCLI.message(for: error)
                for path in paths { #expect(message.contains(path), "\(message)") }
            }
            #expect(try GeneratorTestSupport.snapshot(app) == before)

            try GeneratorTestSupport.runCommand(arguments + ["--skip"])
            for path in paths { #expect(try Data(contentsOf: app.appendingPathComponent(path)) == mine) }

            try GeneratorTestSupport.runCommand(arguments + ["--force"])
            let files = try Self.files(["SendNewsletter", "newsletter:references"])
            for file in files {
                #expect(try Data(contentsOf: app.appendingPathComponent(file.path)) == file.contents)
            }
        }
    }

    @Test("refuses a directory that is not an application, writing nothing")
    func refusesANonApplication() throws {
        try GeneratorTestSupport.withTemporaryDirectory { directory in
            let command = try Self.command(["Cleanup", "--directory", directory.path])
            #expect(throws: DevError.notAnApplication(directory.standardizedFileURL.path)) {
                try command.run()
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }

    @Test("no generated line is longer than the generated app's line length")
    func lineLength() throws {
        let name = String(repeating: "abcdefghij", count: 6)
        let everyType = FieldType.accepted.map { "\($0)_field:\($0)" } + ["maybe_text:text?"]
        for arguments in [[name] + everyType, [name], [name, "newsletter:references"]] {
            for file in try Self.files(arguments) {
                for line in String(decoding: file.contents, as: UTF8.self).components(separatedBy: "\n")
                where line.count > SwiftLayout.lineLength {
                    Issue.record("\(file.path): \(line.count) columns:\n\(line)")
                }
            }
        }
    }

    @Test("every type the job file spells is the job's own or reserved")
    func everyEmittedTypeIsReserved() throws {
        let everyType = FieldType.accepted.map { "\($0)_field:\($0)" }
        let (type, fields) = try Self.command(["SendNewsletter"] + everyType).parsed()
        let regex = try Regex(#"(?:(?:: |-> |as )|<)([A-Z][A-Za-z0-9_]*)|\b([A-Z][A-Za-z0-9_]*)\("#)
        var spelled: Set<String> = []
        for line in JobEmitter.job(type, fields: fields).components(separatedBy: "\n")
        where !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") {
            for match in line.matches(of: regex) {
                for index in 1..<match.output.count {
                    if let name = match.output[index].substring { spelled.insert(String(name)) }
                }
            }
        }
        let missing = spelled.subtracting([type]).subtracting(GeneratorNames.reservedTypes)
        #expect(missing.isEmpty, "types the job file spells that are not reserved: \(missing.sorted())")
        #expect(spelled.contains("JobContext"))
    }

    @Test("`cumulus g --help` lists job and mailer; `g migration` still reaches the placeholder")
    func generateHelpListsBoth() throws {
        let help = CumulusCLI.helpMessage(for: Generate.self, columns: 1000)
        #expect(help.contains(GenerateJob.configuration.abstract), "\(help)")
        #expect(help.contains(GenerateMailer.configuration.abstract), "\(help)")
        let pending = try #require(
            CumulusCLI.parseAsRoot(["g", "migration", "AddIndex"]) as? GeneratePending)
        #expect(pending.generator == "migration")
    }

    // MARK: Helpers

    /// The parsed command for the arguments after `g job`.
    static func command(_ arguments: [String]) throws -> GenerateJob {
        try #require(CumulusCLI.parseAsRoot(["g", "job"] + arguments) as? GenerateJob)
    }

    /// The files the command plans for the arguments after `g job`.
    static func files(_ arguments: [String]) throws -> [GeneratedFile] {
        let (type, fields) = try command(arguments).parsed()
        return GenerateJob.files(type, fields: fields)
    }
}
