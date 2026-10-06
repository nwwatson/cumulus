import ArgumentParser
import Foundation
import Testing

@testable import cumulus_cli

/// `cumulus routes` (#114): parsing, what it forwards to `App routes`, its
/// help, and the directory guard it shares with `cumulus dev`. Nothing here
/// builds an app; `NewCommandTests`' generator build runs the real command.
@Suite("cumulus routes command")
struct RoutesCommandTests {
    @Test("the directory defaults to the current directory")
    func directoryDefaults() throws {
        let command = try #require(try CumulusCLI.parseAsRoot(["routes"]) as? Routes)
        #expect(command.directory == ".")
    }

    @Test("the directory is the positional argument")
    func directoryIsPositional() throws {
        let command = try #require(try CumulusCLI.parseAsRoot(["routes", "/x"]) as? Routes)
        #expect(command.directory == "/x")
    }

    @Test("forwards only the subcommand to the app")
    func forwardsOnlyTheSubcommand() {
        #expect(Routes.appArguments == ["routes"])
    }

    @Test("--help describes the table")
    func helpDescribesTheTable() {
        #expect(Routes.helpMessage(columns: 1000).contains("route table"))
    }

    @Test("refuses a directory that is not an application")
    func refusesANonApplicationDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-routes-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let command = try Routes.parse([directory.path])

        #expect(throws: DevError.notAnApplication(directory.standardizedFileURL.path)) {
            try command.run()
        }
    }
}
