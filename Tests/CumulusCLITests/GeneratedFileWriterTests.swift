import ArgumentParser
import Foundation
import Testing

@testable import cumulus_cli

/// ADR 0033 decision 2's table, one row and column at a time.
@Suite("Generated file writer")
struct GeneratedFileWriterTests {
    private static let policies: [WritePolicy] = [.refuse, .skip, .force]

    @Test("an absent target is created under every policy", arguments: policies)
    func absentIsCreated(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            let file = GeneratedFile(path: "app/models/Post.swift", text: "post\n")
            let outcomes = try GeneratedFileWriter(app: app).write([file], policy: policy)
            #expect(outcomes == [.init(path: "app/models/Post.swift", action: .create)])
            #expect(outcomes[0].line == "create  app/models/Post.swift")
            #expect(try Data(contentsOf: app.appendingPathComponent(file.path)) == file.contents)
        }
    }

    @Test("a target with the same bytes is identical and untouched under every policy", arguments: policies)
    func sameBytesAreIdentical(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            let file = GeneratedFile(path: "a/b.txt", text: "same\n")
            let target = try Self.plant(file.path, "same\n", in: app)
            let old = Date(timeIntervalSince1970: 1_000_000)
            try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: target.path)

            let outcomes = try GeneratedFileWriter(app: app).write([file], policy: policy)
            #expect(outcomes == [.init(path: "a/b.txt", action: .identical)])
            #expect(outcomes[0].line == "identical  a/b.txt")
            let modified = try FileManager.default.attributesOfItem(atPath: target.path)[.modificationDate]
            #expect(modified as? Date == old)
        }
    }

    @Test("other bytes under the default refuse the run, naming every conflict and writing nothing")
    func otherBytesRefuse() throws {
        try Self.withDirectory { app in
            try Self.plant("one.txt", "mine 1", in: app)
            try Self.plant("three.txt", "mine 3", in: app)
            let files = [
                GeneratedFile(path: "one.txt", text: "new 1"),
                GeneratedFile(path: "two/two.txt", text: "new 2"),
                GeneratedFile(path: "three.txt", text: "new 3"),
            ]
            #expect(throws: GeneratorError.filesExist(["one.txt", "three.txt"])) {
                try GeneratedFileWriter(app: app).write(files, policy: .refuse)
            }
            #expect(
                try String(contentsOf: app.appendingPathComponent("one.txt"), encoding: .utf8) == "mine 1")
            #expect(
                try String(contentsOf: app.appendingPathComponent("three.txt"), encoding: .utf8) == "mine 3")
            #expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent("two").path))
        }
    }

    @Test("other bytes under --skip are kept, and the other files are created")
    func otherBytesSkip() throws {
        try Self.withDirectory { app in
            try Self.plant("one.txt", "mine", in: app)
            let files = [
                GeneratedFile(path: "one.txt", text: "new"), GeneratedFile(path: "two.txt", text: "two"),
            ]
            let outcomes = try GeneratedFileWriter(app: app).write(files, policy: .skip)
            #expect(outcomes.map(\.action) == [.skip, .create])
            #expect(outcomes[0].line == "skip    one.txt")
            #expect(try String(contentsOf: app.appendingPathComponent("one.txt"), encoding: .utf8) == "mine")
            #expect(try String(contentsOf: app.appendingPathComponent("two.txt"), encoding: .utf8) == "two")
        }
    }

    @Test("other bytes under --force are replaced")
    func otherBytesForce() throws {
        try Self.withDirectory { app in
            try Self.plant("one.txt", "mine", in: app)
            let outcomes = try GeneratedFileWriter(app: app).write(
                [GeneratedFile(path: "one.txt", text: "new")], policy: .force)
            #expect(outcomes.map(\.action) == [.force])
            #expect(outcomes[0].line == "force   one.txt")
            #expect(try String(contentsOf: app.appendingPathComponent("one.txt"), encoding: .utf8) == "new")
        }
    }

    @Test("the refusal names both --skip and --force")
    func refusalNamesBothFlags() {
        let message = GeneratorError.filesExist(["a", "b"]).description
        #expect(
            message
                == "these files already exist with different contents "
                + "(pass --skip to keep them or --force to overwrite): a, b")
    }

    @Test(
        "--skip with --force is a usage error on every generator",
        arguments: [
            ["g", "auth"], ["g", "model", "Post", "title"], ["g", "controller", "Reports", "index"],
            ["g", "scaffold", "Post", "title"],
        ])
    func skipAndForceTogether(command: [String]) {
        do {
            _ = try CumulusCLI.parseAsRoot(command + ["--skip", "--force"])
            Issue.record("\(command) accepted --skip --force")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
            #expect(CumulusCLI.message(for: error).contains("--force and --skip cannot be used together"))
        }
    }

    // MARK: Helpers

    @discardableResult
    private static func plant(_ path: String, _ text: String, in app: URL) throws -> URL {
        let url = app.appendingPathComponent(path)
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return url
    }

    private static func withDirectory(_ body: (URL) throws -> Void) throws {
        try GeneratorTestSupport.withTemporaryDirectory(body)
    }
}
