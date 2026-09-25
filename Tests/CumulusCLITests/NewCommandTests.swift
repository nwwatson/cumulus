import ArgumentParser
import CumulusTesting
import Foundation
import Testing

@testable import cumulus_cli

/// The generated-tree table from `docs/plans/issue-12.md`, the only single
/// source of truth for "every file the generator ships" —
/// `generatesTheTree` enforces it against `Sources/cumulus/AppTemplate/**`
/// in both directions, so a template file added without a matching entry
/// here fails the test.
private let generatedTree: [String] = [
    "Package.swift",
    "README.md",
    ".gitignore",
    ".env.example",
    ".swift-format",
    ".github/workflows/ci.yml",
    "Dockerfile",
    "bin/setup",
    "bin/check",
    "app/Entrypoint.swift",
    "app/config/configure.swift",
    "app/config/routes.swift",
    "app/controllers/PagesController.swift",
    "app/models/Note.swift",
    "app/views/layouts/application.html",
    "app/views/components/greeting.html",
    "app/views/pages/home.html",
    "app/assets/tailwind/application.css",
    "public/.keep",
    "public/robots.txt",
    "Tests/AppTests/AppTests.swift",
]

@Suite("cumulus new")
struct NewCommandTests {
    @Test("generates the tree")
    func generatesTheTree() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination,
                appName: "hello",
                cumulusDependency: .path("../cumulus")
            )

            let created = try generator.generate()

            let files = created.filter { path in
                var isDirectory: ObjCBool = false
                let exists = FileManager.default.fileExists(
                    atPath: destination.appendingPathComponent(path).path, isDirectory: &isDirectory)
                return exists && !isDirectory.boolValue
            }
            let diff = Set(files).symmetricDifference(generatedTree)
            #expect(Set(files) == Set(generatedTree), "symmetric difference: \(diff)")
            #expect(
                FileManager.default.isExecutableFile(
                    atPath: destination.appendingPathComponent("bin/setup").path))
            #expect(
                FileManager.default.isExecutableFile(
                    atPath: destination.appendingPathComponent("bin/check").path))
        }
    }

    @Test("substitutes every placeholder")
    func substitutesEveryPlaceholder() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination,
                appName: "hello",
                cumulusDependency: .path("../cumulus")
            )

            let created = try generator.generate()

            for path in created {
                let url = destination.appendingPathComponent(path)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                    !isDirectory.boolValue
                else { continue }
                let contents = try String(contentsOf: url, encoding: .utf8)
                #expect(!contents.contains("__APP_NAME__"), "\(path) still contains __APP_NAME__")
                #expect(!contents.contains("__CUMULUS_PATH__"), "\(path) still contains __CUMULUS_PATH__")
                #expect(!contents.contains("__DATABASE_NAME__"), "\(path) still contains __DATABASE_NAME__")
            }

            let package = try String(
                contentsOf: destination.appendingPathComponent("Package.swift"), encoding: .utf8)
            #expect(package.contains(#"name: "hello""#))
            #expect(package.contains(#".package(name: "cumulus", path: "../cumulus")"#))

            let envExample = try String(
                contentsOf: destination.appendingPathComponent(".env.example"), encoding: .utf8)
            #expect(envExample.contains("MONGO_URL=mongodb://localhost:27017/hello_development"))
            let gitignore = try String(
                contentsOf: destination.appendingPathComponent(".gitignore"), encoding: .utf8)
            #expect(gitignore.contains("!.env.example"))
        }
    }

    /// Mirrors `DatabaseURL.databaseName(for:)` in CumulusData — the
    /// framework's development default and the generated `.env.example`
    /// must name the same database.
    @Test(
        "database name table",
        arguments: [("hello", "hello"), ("My-App", "my_app"), ("prose_swift", "prose_swift")])
    func databaseNameTable(appName: String, expected: String) {
        #expect(AppGenerator.databaseName(for: appName) == expected)
    }

    @Test("pins the git branch without --path")
    func pinsTheGitBranchWithoutPath() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .gitBranch)

            _ = try generator.generate()

            let package = try String(
                contentsOf: destination.appendingPathComponent("Package.swift"), encoding: .utf8)
            #expect(
                package.contains(
                    #".package(url: "https://github.com/nwwatson/cumulus.git", branch: "master")"#))
            #expect(!package.contains(".package(name: \"cumulus\", path:"))
        }
    }

    // Note: docs/plans/issue-12.md's third tuple states an expected value of
    // "../x/cumulus" for (/x/cumulus, /y/hello), annotated "common prefix is
    // /". That resolves (relative to the app directory /y/hello) to
    // /y/x/cumulus, not /x/cumulus — verified against POSIX `relpath`
    // semantics (`python3 -c "import posixpath;
    // print(posixpath.relpath('/x/cumulus', '/y/hello'))"` prints
    // `../../x/cumulus`). The other two tuples already match standard
    // relpath math, so this implements that math throughout and corrects
    // the third expected value rather than reproducing a broken path.
    @Test(
        "relativizes --path against the app directory",
        arguments: [
            ("/a/b/cumulus", "/a/b/apps/hello", "../../cumulus"),
            ("/a/cumulus", "/a/hello", "../cumulus"),
            ("/x/cumulus", "/y/hello", "../../x/cumulus"),
        ]
    )
    func relativizesPathAgainstTheAppDirectory(cumulus: String, app: String, expected: String) {
        let relative = AppGenerator.relativePath(
            from: URL(fileURLWithPath: app), to: URL(fileURLWithPath: cumulus))
        #expect(relative == expected)
    }

    @Test("relativizes template entries through a symlinked root")
    func relativizesTemplateEntriesThroughASymlinkedRoot() throws {
        try Self.withTemporaryDirectory { directory in
            let realRoot = directory.appendingPathComponent("real/root")
            let realConfig = realRoot.appendingPathComponent("app/config")
            try FileManager.default.createDirectory(at: realConfig, withIntermediateDirectories: true)
            try "".write(
                to: realConfig.appendingPathComponent("c.swift"), atomically: true, encoding: .utf8)

            let link = directory.appendingPathComponent("link")
            try FileManager.default.createSymbolicLink(
                at: link, withDestinationURL: directory.appendingPathComponent("real"))
            let linkRoot = link.appendingPathComponent("root")

            #expect(
                AppGenerator.relativePath(of: realConfig, under: linkRoot) == "app/config")
            #expect(
                AppGenerator.relativePath(
                    of: linkRoot.appendingPathComponent("app/config/c.swift"), under: realRoot)
                    == "app/config/c.swift")
            #expect(
                AppGenerator.relativePath(
                    of: realRoot.appendingPathComponent("app"), under: realRoot) == "app")
        }
    }

    @Test(
        "relativizes a /tmp root against /private/tmp entries",
        .enabled(
            if: AppGenerator.canonicalPath("/tmp") == "/private/tmp",
            "only where /tmp resolves to /private/tmp (macOS)")
    )
    func relativizesATmpRootAgainstPrivateTmpEntries() throws {
        let name = "cumulus-new-\(UUID().uuidString)"
        let root = URL(fileURLWithPath: "/tmp/\(name)/root")
        let config = root.appendingPathComponent("app/config")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: URL(fileURLWithPath: "/tmp/\(name)")) }

        let privateConfig = URL(fileURLWithPath: "/private/tmp/\(name)/root/app/config")
        #expect(AppGenerator.relativePath(of: privateConfig, under: root) == "app/config")
    }

    @Test("returns nil for an entry outside the template root")
    func returnsNilForAnEntryOutsideTheTemplateRoot() throws {
        try Self.withTemporaryDirectory { directory in
            let root = directory.appendingPathComponent("real/root")
            let other = directory.appendingPathComponent("real/other")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

            #expect(AppGenerator.relativePath(of: other, under: root) == nil)

            let rootx = directory.appendingPathComponent("real/rootx")
            try FileManager.default.createDirectory(at: rootx, withIntermediateDirectories: true)
            #expect(AppGenerator.relativePath(of: rootx, under: root) == nil)
        }
    }

    @Test(
        "refuses a bad name",
        arguments: ["", ".", "..", "my app"]
    )
    func refusesABadName(name: String) {
        #expect(throws: GeneratorError.invalidName(name)) {
            _ = try AppGenerator.validate(name: name)
        }
    }

    @Test("refuses a non-empty destination")
    func refusesANonEmptyDestination() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try "stray".write(
                to: destination.appendingPathComponent("stray.txt"), atomically: true, encoding: .utf8)
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))

            #expect(throws: GeneratorError.destinationNotEmpty(destination.path)) {
                _ = try generator.generate()
            }
        }
    }

    @Test("refuses a missing Cumulus checkout")
    func refusesAMissingCumulusCheckout() throws {
        try Self.withTemporaryDirectory { directory in
            let nonexistent = directory.appendingPathComponent("nowhere").path
            #expect(throws: GeneratorError.cumulusCheckoutMissing(nonexistent)) {
                _ = try AppGenerator.validate(cumulusPath: nonexistent)
            }

            let emptyDirectory = directory.appendingPathComponent("empty")
            try FileManager.default.createDirectory(
                at: emptyDirectory, withIntermediateDirectories: true)
            #expect(throws: GeneratorError.cumulusCheckoutMissing(emptyDirectory.path)) {
                _ = try AppGenerator.validate(cumulusPath: emptyDirectory.path)
            }
        }
    }

    @Test("accepts a Cumulus checkout")
    func acceptsACumulusCheckout() throws {
        try Self.withTemporaryDirectory { directory in
            try "".write(
                to: directory.appendingPathComponent("Package.swift"), atomically: true,
                encoding: .utf8)

            let url = try AppGenerator.validate(cumulusPath: directory.path)
            #expect(url.path == directory.path)
        }
    }

    @Test("refuses a Cumulus checkout whose Package.swift is a directory")
    func refusesACumulusCheckoutWithADirectoryManifest() throws {
        try Self.withTemporaryDirectory { directory in
            try FileManager.default.createDirectory(
                at: directory.appendingPathComponent("Package.swift"),
                withIntermediateDirectories: true)

            #expect(throws: GeneratorError.cumulusCheckoutMissing(directory.path)) {
                _ = try AppGenerator.validate(cumulusPath: directory.path)
            }
        }
    }

    @Test("refuses a file destination")
    func refusesAFileDestination() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            try "stray".write(to: destination, atomically: true, encoding: .utf8)
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))

            #expect(throws: GeneratorError.destinationNotDirectory(destination.path)) {
                _ = try generator.generate()
            }
        }
    }

    @Test("fails before generating on a bad path")
    func failsBeforeGeneratingOnABadPath() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let badPath = directory.appendingPathComponent("nowhere").path
            let command = try New.parseAsRoot([destination.path, "--path", badPath])
            let new = try #require(command as? New)

            #expect(throws: GeneratorError.cumulusCheckoutMissing(badPath)) {
                try new.run()
            }
            #expect(!FileManager.default.fileExists(atPath: destination.path))
        }
    }

    @Test("the command parses")
    func theCommandParses() throws {
        let command = try New.parseAsRoot(["hello", "--path", "../c"])
        let new = try #require(command as? New)
        #expect(new.name == "hello")
        #expect(new.path == "../c")
    }

    /// The repo root, three `deletingLastPathComponent()` up from this file
    /// — `TemplateCompilerToolTests` stops one level higher, at `Tests/`,
    /// because it only needs a path under `Tests/`; this needs the root
    /// itself to use as the `--path` dependency.
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // NewCommandTests.swift -> CumulusCLITests
        .deletingLastPathComponent()  // CumulusCLITests -> Tests
        .deletingLastPathComponent()  // Tests -> repo root

    @Test(
        "generated app builds and serves the page",
        .enabled(
            if: ProcessInfo.processInfo.environment["CUMULUS_GENERATOR_BUILD"] == "1",
            "set CUMULUS_GENERATOR_BUILD=1 to run the nested build (≈3 min)"
        ),
        .timeLimit(.minutes(30))
    )
    func generatedAppBuildsAndServesThePage() async throws {
        // The generated `configure` connects at boot (#103), so the app's own
        // tests need the test database; the build, which is what catches
        // generator breakage, always runs.
        let databaseReachable = await TestDatabase.isReachable()
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let dependency = CumulusDependency.path(
                AppGenerator.relativePath(from: destination, to: Self.repoRoot))
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: dependency)
            _ = try generator.generate()

            let build = try Self.run(
                ["swift", "build", "--build-tests", "--package-path", destination.path])
            #expect(build.status == 0, "swift build failed:\n\(build.output)")

            guard databaseReachable else { return }
            let test = try Self.run(
                ["swift", "test", "--skip-build", "--package-path", destination.path])
            #expect(test.status == 0, "swift test failed:\n\(test.output)")
        }
    }

    // MARK: Helpers

    /// Runs `arguments` via `/usr/bin/env`, inheriting the environment, and
    /// captures combined stdout/stderr for a legible failure message.
    private static func run(_ arguments: [String]) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        var data = Data()
        let status = try runToCompletion(process) {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
        }
        return (status, String(decoding: data, as: UTF8.self))
    }

    private static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-new-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
