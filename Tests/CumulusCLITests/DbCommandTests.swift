import ArgumentParser
import Foundation
import Testing

@testable import cumulus_cli

/// `cumulus db prepare` (#106) and `cumulus db seed` (#127): parsing, what
/// they forward to `App db …`, their help, and the directory guard they
/// share with `cumulus dev`.
/// Nothing here builds an app; `NewCommandTests`' generator build runs the
/// real command.
@Suite("cumulus db command")
struct DbCommandTests {
    @Test("parses --check, --prune and --force")
    func parsesCheckPruneForce() throws {
        let command = try CumulusCLI.parseAsRoot(["db", "prepare", "--check", "--prune", "--force", "/x"])
        let prepare = try #require(command as? Db.Prepare)
        #expect(prepare.check)
        #expect(prepare.prune)
        #expect(prepare.force)
        #expect(prepare.directory == "/x")

        let plain = try #require(try CumulusCLI.parseAsRoot(["db", "prepare"]) as? Db.Prepare)
        #expect(!plain.check)
        #expect(!plain.prune)
        #expect(!plain.force)
        #expect(plain.directory == ".")
    }

    @Test("forwards the flags to the app")
    func forwardsFlagsToTheApp() {
        #expect(
            Db.Prepare.appArguments(check: true, prune: false, force: true) == [
                "db", "prepare", "--check", "--force",
            ])
        #expect(Db.Prepare.appArguments(check: false, prune: false, force: false) == ["db", "prepare"])
        #expect(
            Db.Prepare.appArguments(check: false, prune: true, force: false) == ["db", "prepare", "--prune"])
    }

    @Test("--help names the drain rule")
    func helpNamesTheDrainRule() {
        // Wide columns, so the sentence is not wrapped across lines.
        let help = Db.Prepare.helpMessage(columns: 1000)
        #expect(help.contains("fully drained"))
        #expect(help.contains("data-affecting") || help.contains("Data-affecting"))
        // A refused rebuild (#258): the proof name, and what --check cannot see.
        #expect(help.contains("cumulus_prepare_"))
        #expect(help.contains("--check cannot"))
    }

    @Test("refuses a directory that is not an application")
    func refusesANonApplicationDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-db-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let command = try Db.Prepare.parse([directory.path])

        #expect(throws: DevError.notAnApplication(directory.standardizedFileURL.path)) {
            try command.run()
        }
    }

    @Test("db migrate parses --check and the directory, and forwards the flag")
    func migrateParsesAndForwards() throws {
        let command = try CumulusCLI.parseAsRoot(["db", "migrate", "--check", "/x"])
        let migrate = try #require(command as? Db.Migrate)
        #expect(migrate.check)
        #expect(migrate.directory == "/x")
        let plain = try #require(try CumulusCLI.parseAsRoot(["db", "migrate"]) as? Db.Migrate)
        #expect(!plain.check)
        #expect(plain.directory == ".")
        #expect(Db.Migrate.appArguments(check: true) == ["db", "migrate", "--check"])
        #expect(Db.Migrate.appArguments(check: false) == ["db", "migrate"])
    }

    @Test("db seed parses --allow-production and the directory")
    func seedParsesAllowProduction() throws {
        let command = try CumulusCLI.parseAsRoot(["db", "seed", "--allow-production", "/x"])
        let seed = try #require(command as? Db.Seed)
        #expect(seed.allowProduction)
        #expect(seed.directory == "/x")

        let plain = try #require(try CumulusCLI.parseAsRoot(["db", "seed"]) as? Db.Seed)
        #expect(!plain.allowProduction)
        #expect(plain.directory == ".")
    }

    @Test("db seed forwards --allow-production only when given")
    func seedForwardsTheFlag() {
        #expect(Db.Seed.appArguments(allowProduction: true) == ["db", "seed", "--allow-production"])
        #expect(Db.Seed.appArguments(allowProduction: false) == ["db", "seed"])
    }

    @Test("db seed --help says production is refused by default")
    func seedHelpNamesTheProductionGuard() {
        let help = Db.Seed.helpMessage(columns: 1000)
        #expect(help.contains("--allow-production"))
        #expect(help.contains("Refused in production"))
    }

    @Test("db seed refuses a directory that is not an application")
    func seedRefusesANonApplicationDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-db-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let command = try Db.Seed.parse([directory.path])

        #expect(throws: DevError.notAnApplication(directory.standardizedFileURL.path)) {
            try command.run()
        }
    }
}
