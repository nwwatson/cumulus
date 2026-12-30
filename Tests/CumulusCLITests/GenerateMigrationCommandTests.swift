import ArgumentParser
import Foundation
import Testing

@testable import cumulus_cli

/// `cumulus g migration` (#703, ADR 0119).
@Suite("cumulus g migration")
struct GenerateMigrationCommandTests {
    @Test("the name is a type or its underscored form", arguments: ["AddSlugs", "add_slugs"])
    func parsesTheName(name: String) throws {
        let command = try #require(
            CumulusCLI.parseAsRoot(["g", "migration", name, "--directory", "app"]) as? GenerateMigration)
        #expect(command.directory == "app")
        #expect(try command.write.policy() == .refuse)
        #expect(GenerateMigration.files(try command.type()).map(\.path) == ["app/migrations/AddSlugs.swift"])
    }

    @Test(
        "a name that is no type, or that hides a type the file uses, is refused",
        arguments: ["2fast", "add-slugs", "Migration", "Database"])
    func refusesBadNames(name: String) throws {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "migration", name])
            Issue.record("'\(name)' parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            #expect(CumulusCLI.message(for: error).contains("'\(name)'"))
        }
    }

    @Test("writes the migration into an app, matching the golden, and refuses to overwrite it")
    func writesTheMigration() throws {
        try GeneratorTestSupport.withApp { app in
            let arguments = ["g", "migration", "AddSlugs", "--directory", app.path]
            try GeneratorTestSupport.runCommand(arguments)
            let files = GenerateMigration.files("AddSlugs")
            let written = app.appendingPathComponent(files[0].path)
            #expect(try Data(contentsOf: written) == files[0].contents)
            let outcomes = files.map { GeneratedFileWriter.Outcome(path: $0.path, action: .create) }
            let stdout = GeneratedFileWriter.report(outcomes, steps: GenerateMigration.steps("AddSlugs"))
            try GeneratorTestSupport.expectGolden("migration-add-slugs", files: files, stdout: stdout)

            let mine = Data("// mine\n".utf8)
            try mine.write(to: written)
            #expect(throws: (any Error).self) { try GeneratorTestSupport.runCommand(arguments) }
            #expect(try Data(contentsOf: written) == mine)
        }
    }

    @Test("the change is written before the migration is listed, and then it is run")
    func stepsAreInOrder() {
        let steps = GenerateMigration.steps("AddSlugs")
        #expect(steps.count == 3)
        #expect(steps[0].contains("app/migrations/AddSlugs.swift"))
        #expect(steps[1].hasSuffix("app.cumulus.migrations = [AddSlugs.self]"))
        #expect(steps[2].contains("db prepare"))
    }

    @Test("no generated line is longer than the generated app's line length")
    func lineLength() {
        let text = MigrationEmitter.migration(String(repeating: "Abcdefghij", count: 6))
        for line in text.components(separatedBy: "\n") {
            #expect(line.count <= SwiftLayout.lineLength, "\(line)")
        }
    }
}
