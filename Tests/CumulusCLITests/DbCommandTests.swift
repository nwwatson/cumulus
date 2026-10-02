import ArgumentParser
import Foundation
import Testing

@testable import cumulus_cli

/// `cumulus db prepare` (#106): parsing, what it forwards to `App db
/// prepare`, its help, and the directory guard it shares with `cumulus dev`.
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
}
