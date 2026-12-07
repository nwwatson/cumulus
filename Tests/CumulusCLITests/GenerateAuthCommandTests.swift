import ArgumentParser
import CumulusData
import CumulusTesting
import Foundation
import Testing

@testable import cumulus_cli

/// Every file `cumulus g auth` writes (ADR 0029 §5), relative to the app:
/// nine Swift app files, five views and two test files. `templateMatchesTheFileList`
/// checks it against `Sources/cumulus/AuthTemplate/**` both ways, so a
/// template file added without an entry here fails.
let generatedAuthFiles: [String] = [
    "app/config/auth_routes.swift",
    "app/models/User.swift",
    "app/models/Session.swift",
    "app/models/Current.swift",
    "app/controllers/Authentication.swift",
    "app/controllers/admin/Admin.swift",
    "app/controllers/admin/SessionsController.swift",
    "app/controllers/admin/SetupController.swift",
    "app/controllers/admin/DashboardController.swift",
    "app/views/layouts/auth.html",
    "app/views/admin/sessions/new.html",
    "app/views/admin/setup/new.html",
    "app/views/admin/dashboard/show.html",
    "app/views/components/form_errors.html",
    "Tests/AppTests/AuthTests.swift",
    "Tests/AppTests/AuthFormTests.swift",
]

@Suite("cumulus g auth")
struct GenerateAuthCommandTests {
    @Test("the auth template matches the file list")
    func templateMatchesTheFileList() throws {
        let files = try AuthGenerator.files(from: AuthGenerator.templateRoot())
        let diff = Set(files).symmetricDifference(generatedAuthFiles)
        #expect(Set(files) == Set(generatedAuthFiles), "symmetric difference: \(diff)")
        #expect(files.count == generatedAuthFiles.count)
    }

    @Test("parses `g auth`, its directory and `--force`; other generators keep the milestone message")
    func parsesTheCommand() throws {
        let plain = try #require(CumulusCLI.parseAsRoot(["g", "auth"]) as? GenerateAuth)
        #expect(plain.directory == ".")
        #expect(plain.force == false)

        let forced = try #require(
            CumulusCLI.parseAsRoot(["generate", "auth", "app", "--force"]) as? GenerateAuth)
        #expect(forced.directory == "app")
        #expect(forced.force == true)

        let pending = try #require(CumulusCLI.parseAsRoot(["g", "model", "Post"]) as? GeneratePending)
        #expect(pending.generator == "model")
        #expect(pending.arguments == ["Post"])
    }

    @Test("a bare `cumulus g` prints the generator help without `pending`")
    func bareGeneratePrintsTheGeneratorHelp() {
        do {
            _ = try CumulusCLI.parseAsRoot(["g"])
            Issue.record("a bare `cumulus g` parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .success)
            let message = CumulusCLI.fullMessage(for: error)
            #expect(message.contains("USAGE: cumulus generate <subcommand>"), "\(message)")
            #expect(message.contains("auth"), "\(message)")
            #expect(!message.contains("pending"), "\(message)")
        }
    }

    @Test("a refused re-run exits non-zero and writes nothing")
    func refusedRerunExitsNonZero() throws {
        try Self.withApp { app in
            var first = try CumulusCLI.parseAsRoot(["g", "auth", app.path])
            try first.run()
            let before = try Self.snapshot(app)
            do {
                var second = try CumulusCLI.parseAsRoot(["g", "auth", app.path])
                try second.run()
                Issue.record("a re-run without --force succeeded")
            } catch {
                #expect(CumulusCLI.exitCode(for: error) == .failure)
                #expect(
                    CumulusCLI.message(for: error).contains(
                        "these files already exist (pass --force to overwrite): "))
            }
            #expect(try Self.snapshot(app) == before, "a refused re-run changed a file")
            var forced = try CumulusCLI.parseAsRoot(["g", "auth", app.path, "--force"])
            try forced.run()
        }
    }

    @Test("writes every file into an app")
    func writesEveryFileIntoAnApp() throws {
        try Self.withApp { app in
            let root = try AuthGenerator.templateRoot()
            let written = try AuthGenerator(app: app).generate(force: false)
            let expected = try AuthGenerator.files(from: root)
            #expect(!expected.isEmpty)
            #expect(written.map(\.path) == expected)
            #expect(written.allSatisfy { !$0.replaced })
            for path in expected {
                let copied = try Data(contentsOf: app.appendingPathComponent(path))
                let source = try Data(contentsOf: root.appendingPathComponent(path))
                #expect(copied == source, "\(path) differs from the template")
            }
        }
    }

    @Test("refuses a directory that is not an application")
    func refusesADirectoryThatIsNotAnApplication() throws {
        try Self.withTemporaryDirectory { directory in
            let command = try #require(
                CumulusCLI.parseAsRoot(["g", "auth", directory.path]) as? GenerateAuth)
            #expect(throws: DevError.notAnApplication(directory.standardizedFileURL.path)) {
                try command.run()
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
        }
    }

    @Test("refuses existing files and writes nothing")
    func refusesExistingFilesAndWritesNothing() throws {
        try Self.withTemporaryDirectory { directory in
            let template = try Self.copiedTemplate(in: directory, adding: ["app/models/Planted.swift"])
            let app = try Self.makeApp(in: directory)
            let planted = app.appendingPathComponent("app/models/Planted.swift")
            try Data("mine".utf8).write(to: planted)

            #expect(throws: GeneratorError.filesExist(["app/models/Planted.swift"])) {
                try AuthGenerator(app: app).generate(force: false, from: template)
            }
            #expect(try Data(contentsOf: planted) == Data("mine".utf8))
            for path in try AuthGenerator.files(from: template) where path != "app/models/Planted.swift" {
                #expect(
                    !FileManager.default.fileExists(atPath: app.appendingPathComponent(path).path),
                    "\(path) was written")
            }
        }
    }

    @Test("`--force` overwrites and prints `force`")
    func forceOverwritesAndPrintsForce() throws {
        try Self.withTemporaryDirectory { directory in
            let template = try Self.copiedTemplate(in: directory, adding: ["app/models/Planted.swift"])
            let app = try Self.makeApp(in: directory)
            let planted = app.appendingPathComponent("app/models/Planted.swift")
            try Data("mine".utf8).write(to: planted)

            let written = try AuthGenerator(app: app).generate(force: true, from: template)
            #expect(written.filter(\.replaced).map(\.path) == ["app/models/Planted.swift"])
            #expect(
                try Data(contentsOf: planted)
                    == Data(contentsOf: template.appendingPathComponent("app/models/Planted.swift")))
            let line = try #require(written.first { $0.path == "app/models/Planted.swift" }).line
            #expect(line == "force   app/models/Planted.swift")
            let created = try #require(written.first { !$0.replaced })
            #expect(created.line == "create  \(created.path)")
        }
    }

    @Test("skips artifacts planted in the template")
    func skipsArtifactsPlantedInTheTemplate() throws {
        try Self.withTemporaryDirectory { directory in
            let planted = [".build/index-build/x", ".swiftpm/y", ".DS_Store", "app/.DS_Store"]
            let template = try Self.copiedTemplate(in: directory, adding: planted)
            let app = try Self.makeApp(in: directory)

            let written = try AuthGenerator(app: app).generate(force: false, from: template)
            #expect(written.map(\.path) == (try AuthGenerator.files(from: AuthGenerator.templateRoot())))
            #expect(!written.contains { AppGenerator.isExcludedTemplateEntry($0.path) })
            for absent in [".build", ".swiftpm", "app/.DS_Store"] {
                #expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent(absent).path))
            }
        }
    }

    @Test("prints the routes group, the models, the secrets and bcrypt lines, and the SECRET_KEY_BASE hint")
    func printsTheLinesToAdd() throws {
        let text = AuthGenerator.instructions(manifest: try Self.manifest(withTesting: true))
        for snippet in [
            AuthGenerator.routesSnippet, AuthGenerator.modelsLine, AuthGenerator.configureSnippet,
            AuthGenerator.secretHint,
        ] {
            #expect(text.contains(snippet), "missing:\n\(snippet)")
        }
        #expect(AuthGenerator.routesSnippet.contains("Group(before: StartFormToken()) {"))
        #expect(AuthGenerator.routesSnippet.contains("Group(before: RequireAuthentication()) { adminRoot }"))
        #expect(AuthGenerator.modelsLine.contains("User.self, Session.self"))
        #expect(AuthGenerator.configureSnippet.contains("try app.cumulus.secrets.configure()"))
        #expect(
            AuthGenerator.configureSnippet.contains(
                "if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }"))
        #expect(AuthGenerator.secretHint.contains("SECRET_KEY_BASE"))
        #expect(AuthGenerator.secretHint.contains("openssl rand -hex 64"))
        #expect(text.contains("swift run App db prepare"))
    }

    @Test("prints the CumulusTesting line only when the manifest lacks it")
    func printsTheTestingLineOnlyWhenNeeded() throws {
        let current = AuthGenerator.instructions(manifest: try Self.manifest(withTesting: true))
        #expect(!current.contains(AuthGenerator.testingProductLine))
        let older = AuthGenerator.instructions(manifest: try Self.manifest(withTesting: false))
        #expect(older.contains(AuthGenerator.testingProductLine))
        #expect(
            AuthGenerator.testingProductLine.contains(
                #".product(name: "CumulusTesting", package: "cumulus")"#))
    }

    /// The repo root, used as the generated app's `--path` dependency.
    private static let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // GenerateAuthCommandTests.swift -> CumulusCLITests
        .deletingLastPathComponent()  // CumulusCLITests -> Tests
        .deletingLastPathComponent()  // Tests -> repo root

    @Test(
        "generated auth builds and its tests pass",
        .enabled(
            if: ProcessInfo.processInfo.environment["CUMULUS_GENERATOR_BUILD"] == "1",
            "set CUMULUS_GENERATOR_BUILD=1 to run the nested build (≈3 min)"
        ),
        .timeLimit(.minutes(30))
    )
    func generatedAuthBuildsAndItsTestsPass() async throws {
        // The generated tests boot `configure`, which connects, so they need
        // the test server; the build, the lint and the refusal always run.
        let databaseReachable = await TestDatabase.isReachable()
        let generatedDatabase = try Self.generatedDatabaseURL()
        do {
            try Self.withTemporaryDirectory { directory in
                let app = directory.appendingPathComponent("hello")
                let dependency = CumulusDependency.path(
                    AppGenerator.relativePath(from: app, to: Self.repoRoot))
                _ = try AppGenerator(destination: app, appName: "hello", cumulusDependency: dependency)
                    .generate()

                let written = try AuthGenerator(app: app).generate(force: false)
                #expect(written.map(\.path) == generatedAuthFiles.sorted())
                #expect(written.allSatisfy { !$0.replaced })
                try Self.applyPrintedLines(to: app)

                let lint = try Self.run(
                    [
                        "swift", "format", "lint", "--strict", "--configuration",
                        app.appendingPathComponent(".swift-format").path, "--recursive", "app", "Tests",
                    ], in: app)
                #expect(lint.status == 0, "swift format lint failed:\n\(lint.output)")

                let build = try Self.run(["swift", "build", "--build-tests", "--package-path", app.path])
                #expect(build.status == 0, "swift build failed:\n\(build.output)")

                let before = try Self.snapshot(app)
                #expect(throws: GeneratorError.filesExist(generatedAuthFiles.sorted())) {
                    try AuthGenerator(app: app).generate(force: false)
                }
                #expect(try Self.snapshot(app) == before, "a refused re-run changed a file")

                guard databaseReachable else { return }
                let test = try Self.run(
                    ["swift", "test", "--skip-build", "--package-path", app.path],
                    environment: ["CUMULUS_TEST_MONGO_URL": generatedDatabase])
                #expect(test.status == 0, "swift test failed:\n\(test.output)")
            }
        } catch {
            if databaseReachable { await Self.dropDatabase(generatedDatabase) }
            throw error
        }
        if databaseReachable { await Self.dropDatabase(generatedDatabase) }
    }

    /// Adds what `instructions(manifest:)` prints to the app, from the same
    /// strings, at the places the steps name.
    private static func applyPrintedLines(to app: URL) throws {
        func edit(_ path: String, _ change: (String) throws -> String) throws {
            let url = app.appendingPathComponent(path)
            try change(try String(contentsOf: url, encoding: .utf8)).write(
                to: url, atomically: true, encoding: .utf8)
        }
        try edit("app/config/routes.swift") { source in
            let anchor = "        Get(\"up\", HealthController.show)\n"
            try #require(source.contains(anchor))
            return source.replacingOccurrences(of: anchor, with: anchor + AuthGenerator.routesSnippet + "\n")
        }
        try edit("app/config/configure.swift") { source in
            let models = "app.cumulus.models = [Note.self]"
            let routes = "    try app.cumulus.routes(Routes.self)\n"
            try #require(source.contains(models))
            try #require(source.contains(routes))
            return
                source
                .replacingOccurrences(
                    of: models, with: "app.cumulus.models = [Note.self, \(AuthGenerator.modelsLine)]"
                )
                .replacingOccurrences(of: routes, with: AuthGenerator.configureSnippet + "\n\n" + routes)
        }
    }

    /// Every file's bytes under the app's `app/` and `Tests/`, by path.
    private static func snapshot(_ app: URL) throws -> [String: Data] {
        var files: [String: Data] = [:]
        for directory in ["app", "Tests"] {
            let root = app.appendingPathComponent(directory)
            let enumerator = try #require(
                FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
            for case let url as URL in enumerator where !url.hasDirectoryPath {
                files[url.path] = try Data(contentsOf: url)
            }
        }
        return files
    }

    /// The test server's URL with its database replaced by
    /// `cumulus_generated_212`, so the generated tests' deletes never reach
    /// a shared database.
    private static func generatedDatabaseURL() throws -> String {
        var components = try #require(
            URLComponents(string: TestDatabase.url),
            "CUMULUS_TEST_MONGO_URL is not a single-host URL; cannot derive the generated app's database")
        components.path = "/cumulus_generated_212"
        return try #require(components.string)
    }

    /// Drops the database at `url` through the framework's own connect.
    private static func dropDatabase(_ url: String) async {
        guard let database = try? await TestDatabase.connect(to: url) else { return }
        try? await database.mongo.drop()
        await database.close()
    }

    /// Runs `arguments` via `/usr/bin/env`, inheriting the environment plus
    /// `environment`, and captures combined stdout and stderr.
    private static func run(
        _ arguments: [String], in directory: URL? = nil, environment: [String: String] = [:]
    ) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        if !environment.isEmpty {
            process.environment = ProcessInfo.processInfo.environment.merging(environment) { $1 }
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        var data = Data()
        let status = try runToCompletion(process) {
            data = pipe.fileHandleForReading.readDataToEndOfFile()
        }
        return (status, String(decoding: data, as: UTF8.self))
    }

    // MARK: Helpers

    /// The generated app's `Package.swift`, with or without the
    /// CumulusTesting line apps made before #211 lack.
    private static func manifest(withTesting: Bool) throws -> String {
        let text = try String(
            contentsOf: AppGenerator.templateRoot().appendingPathComponent("Package.swift"), encoding: .utf8)
        let line = #".product(name: "CumulusTesting", package: "cumulus"),"#
        try #require(text.contains(line))
        return withTesting ? text : text.replacingOccurrences(of: line, with: "")
    }

    /// A fresh `cumulus new` app named `hello` under `directory`.
    private static func makeApp(in directory: URL) throws -> URL {
        let app = directory.appendingPathComponent("hello")
        _ = try AppGenerator(destination: app, appName: "hello", cumulusDependency: .path("../cumulus"))
            .generate()
        return app
    }

    /// Runs `body` with a fresh `cumulus new` app.
    private static func withApp(_ body: (URL) throws -> Void) throws {
        try withTemporaryDirectory { directory in try body(try makeApp(in: directory)) }
    }

    /// A copy of the bundled auth template under `directory`, with a file
    /// holding `junk` at each of `extra`.
    private static func copiedTemplate(in directory: URL, adding extra: [String]) throws -> URL {
        let fileManager = FileManager.default
        let template = directory.appendingPathComponent("template")
        try fileManager.copyItem(at: try AuthGenerator.templateRoot(), to: template)
        for path in extra {
            let url = template.appendingPathComponent(path)
            try fileManager.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("junk".utf8).write(to: url)
        }
        return template
    }

    private static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-auth-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
