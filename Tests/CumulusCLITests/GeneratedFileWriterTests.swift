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

    // MARK: Basenames and blocked paths (ADR 0034 decision 1)

    @Test("a planned Swift file whose basename another app file has is refused", arguments: policies)
    func basenameTakenByAnAppFile(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            try Self.plant("app/controllers/PostsController.swift", "struct PostsController {}\n", in: app)
            let before = try Self.tree(app)
            let files = [
                GeneratedFile(path: "app/models/Post.swift", text: "post\n"),
                GeneratedFile(path: "app/controllers/admin/PostsController.swift", text: "admin\n"),
            ]
            #expect(
                throws: GeneratorError.basenameTaken([
                    .init(
                        path: "app/controllers/admin/PostsController.swift",
                        other: "app/controllers/PostsController.swift")
                ])
            ) {
                try GeneratedFileWriter(app: app).write(files, policy: policy)
            }
            #expect(try Self.tree(app) == before)
        }
    }

    @Test("two planned files with one basename are refused", arguments: policies)
    func twoPlannedFilesShareABasename(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            let files = [
                GeneratedFile(path: "app/controllers/PostsController.swift", text: "one\n"),
                GeneratedFile(path: "app/controllers/admin/PostsController.swift", text: "two\n"),
            ]
            #expect(
                throws: GeneratorError.basenameTaken([
                    .init(
                        path: "app/controllers/admin/PostsController.swift",
                        other: "app/controllers/PostsController.swift")
                ])
            ) {
                try GeneratedFileWriter(app: app).write(files, policy: policy)
            }
            let after = try Self.tree(app)
            #expect(after.isEmpty)
        }
    }

    @Test("the same path is not a basename collision: a re-run is identical")
    func samePathIsNotACollision() throws {
        try Self.withDirectory { app in
            let file = GeneratedFile(path: "app/controllers/admin/PostsController.swift", text: "admin\n")
            _ = try GeneratedFileWriter(app: app).write([file], policy: .refuse)
            let outcomes = try GeneratedFileWriter(app: app).write([file], policy: .refuse)
            #expect(outcomes.map(\.action) == [.identical])
        }
    }

    @Test("a non-Swift file, and a file outside app/, are not checked")
    func onlySwiftUnderAppIsChecked() throws {
        try Self.withDirectory { app in
            try Self.plant("app/controllers/PostsController.swift", "struct PostsController {}\n", in: app)
            let files = [
                GeneratedFile(path: "app/views/posts/index.html", text: "posts\n"),
                GeneratedFile(path: "app/views/admin/posts/index.html", text: "admin posts\n"),
                GeneratedFile(path: "Tests/AppTests/PostsController.swift", text: "tests\n"),
            ]
            let outcomes = try GeneratedFileWriter(app: app).write(files, policy: .refuse)
            #expect(outcomes.map(\.action) == [.create, .create, .create])
        }
    }

    @Test(
        "a directory at a target path, or a file where a directory is needed, refuses before anything is written",
        arguments: policies)
    func blockedPathsRefuse(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            try FileManager.default.createDirectory(
                at: app.appendingPathComponent("app/models/Post.swift"), withIntermediateDirectories: true)
            try Self.plant("app/views/posts", "a file, not a directory", in: app)
            let before = try Self.tree(app)
            let files = [
                GeneratedFile(path: "app/config/posts_routes.swift", text: "routes\n"),
                GeneratedFile(path: "app/models/Post.swift", text: "post\n"),
                GeneratedFile(path: "app/views/posts/index.html", text: "index\n"),
            ]
            #expect(
                throws: GeneratorError.pathBlocked(["app/models/Post.swift", "app/views/posts/index.html"])
            ) {
                try GeneratedFileWriter(app: app).write(files, policy: policy)
            }
            #expect(try Self.tree(app) == before)
        }
    }

    // MARK: Create if missing (ADR 0035 decision 2)

    @Test("a create-if-missing file that is absent is created", arguments: policies)
    func createIfMissingAbsentIsCreated(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            let file = GeneratedFile(
                path: "app/models/Current.swift", text: "enum Current {}\n", createIfMissing: true)
            let outcomes = try GeneratedFileWriter(app: app).write([file], policy: policy)
            #expect(outcomes == [.init(path: "app/models/Current.swift", action: .create)])
            #expect(try Data(contentsOf: app.appendingPathComponent(file.path)) == file.contents)
        }
    }

    @Test("a create-if-missing file with the same bytes is identical", arguments: policies)
    func createIfMissingSameBytesAreIdentical(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            try Self.plant("app/models/Current.swift", "enum Current {}\n", in: app)
            let file = GeneratedFile(
                path: "app/models/Current.swift", text: "enum Current {}\n", createIfMissing: true)
            let outcomes = try GeneratedFileWriter(app: app).write([file], policy: policy)
            #expect(outcomes == [.init(path: "app/models/Current.swift", action: .identical)])
        }
    }

    @Test("a create-if-missing file with other bytes is kept and is not a conflict", arguments: policies)
    func createIfMissingOtherBytesAreKept(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            let mine = "enum Current { static let site = 1 }\n"
            let target = try Self.plant("app/models/Current.swift", mine, in: app)
            let files = [
                GeneratedFile(
                    path: "app/models/Current.swift", text: "enum Current {}\n", createIfMissing: true),
                GeneratedFile(path: "app/models/User.swift", text: "struct User {}\n"),
            ]
            let outcomes = try GeneratedFileWriter(app: app).write(files, policy: policy)
            #expect(outcomes.map(\.action) == [.skip, .create])
            #expect(outcomes[0].line == "skip    app/models/Current.swift")
            #expect(try String(contentsOf: target, encoding: .utf8) == mine)
            #expect(
                try String(contentsOf: app.appendingPathComponent("app/models/User.swift"), encoding: .utf8)
                    == "struct User {}\n")
        }
    }

    @Test("a real conflict beside a kept create-if-missing file still refuses, naming only itself")
    func createIfMissingBesideARealConflict() throws {
        try Self.withDirectory { app in
            try Self.plant("app/models/Current.swift", "mine current\n", in: app)
            try Self.plant("app/models/User.swift", "mine user\n", in: app)
            let files = [
                GeneratedFile(
                    path: "app/models/Current.swift", text: "enum Current {}\n", createIfMissing: true),
                GeneratedFile(path: "app/models/User.swift", text: "struct User {}\n"),
            ]
            let before = try Self.tree(app)
            #expect(throws: GeneratorError.filesExist(["app/models/User.swift"])) {
                try GeneratedFileWriter(app: app).write(files, policy: .refuse)
            }
            #expect(try Self.tree(app) == before)

            let outcomes = try GeneratedFileWriter(app: app).write(files, policy: .force)
            #expect(outcomes.map(\.action) == [.skip, .force])
            #expect(
                try String(
                    contentsOf: app.appendingPathComponent("app/models/Current.swift"), encoding: .utf8)
                    == "mine current\n")
            #expect(
                try String(contentsOf: app.appendingPathComponent("app/models/User.swift"), encoding: .utf8)
                    == "struct User {}\n")
        }
    }

    @Test(
        "a create-if-missing file whose basename is elsewhere under app/ is skipped, not refused",
        arguments: policies)
    func createIfMissingTwinIsSkipped(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            try Self.plant("app/lib/Current.swift", "enum Current {}\n", in: app)
            let files = [
                GeneratedFile(
                    path: "app/models/Current.swift", text: "enum Current {}\n", createIfMissing: true),
                GeneratedFile(path: "app/models/User.swift", text: "struct User {}\n"),
            ]
            let outcomes = try GeneratedFileWriter(app: app).write(files, policy: policy)
            #expect(outcomes.map(\.action) == [.skip, .create])
            #expect(
                !FileManager.default.fileExists(
                    atPath: app.appendingPathComponent("app/models/Current.swift").path))
            #expect(
                FileManager.default.fileExists(
                    atPath: app.appendingPathComponent("app/models/User.swift").path))
        }
    }

    @Test(
        "two planned files with one basename are refused even when one is create-if-missing",
        arguments: policies)
    func twoPlannedFilesShareABasenameEvenWhenMarked(policy: WritePolicy) throws {
        try Self.withDirectory { app in
            let files = [
                GeneratedFile(path: "app/lib/Current.swift", text: "one\n"),
                GeneratedFile(path: "app/models/Current.swift", text: "two\n", createIfMissing: true),
            ]
            #expect(
                throws: GeneratorError.basenameTaken([
                    .init(path: "app/models/Current.swift", other: "app/lib/Current.swift")
                ])
            ) {
                try GeneratedFileWriter(app: app).write(files, policy: policy)
            }
            let after = try Self.tree(app)
            #expect(after.isEmpty)
        }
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

    /// Every entry under `app`, files and directories, by relative path,
    /// with a file's bytes (`nil` for a directory).
    private static func tree(_ app: URL) throws -> [String: Data?] {
        var entries: [String: Data?] = [:]
        let enumerator = try #require(FileManager.default.enumerator(atPath: app.path))
        for case let path as String in enumerator {
            let url = app.appendingPathComponent(path)
            var isDirectory: ObjCBool = false
            _ = FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
            entries.updateValue(isDirectory.boolValue ? nil : try Data(contentsOf: url), forKey: path)
        }
        return entries
    }

    private static func withDirectory(_ body: (URL) throws -> Void) throws {
        try GeneratorTestSupport.withTemporaryDirectory(body)
    }
}
