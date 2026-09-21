import ArgumentParser
import Foundation
import Testing

@testable import cumulus_cli

@Suite("cumulus dev command")
struct DevCommandTests {
    @Test("the directory defaults to the current directory")
    func directoryDefaultsToCurrentDirectory() throws {
        let command = try #require(try Dev.parseAsRoot([]) as? Dev)
        #expect(command.directory == ".")
    }

    @Test("the directory is the positional argument")
    func directoryIsThePositionalArgument() throws {
        let command = try #require(try Dev.parseAsRoot(["/x"]) as? Dev)
        #expect(command.directory == "/x")
    }

    @Test("refuses a directory that is not an application")
    func refusesANonApplicationDirectory() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-dev-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let command = try Dev.parse([directory.path])

        #expect(throws: DevError.notAnApplication(directory.standardizedFileURL.path)) {
            try command.run()
        }
    }

    @Test("names the absolute path it checked")
    func namesTheAbsolutePathItChecked() {
        #expect(
            DevError.notAnApplication("/tmp/x").description
                == "/tmp/x is not a Cumulus application (expected Package.swift and app/)")
    }
}
