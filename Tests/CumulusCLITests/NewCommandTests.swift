import ArgumentParser
import CumulusData
import CumulusTesting
import Foundation
import MongoKitten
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
    "app/config/importmap.swift",
    "app/javascript/application.js",
    "app/javascript/controllers/application.js",
    "app/javascript/controllers/index.js",
    "vendor/javascript/turbo.min.js",
    "vendor/javascript/stimulus.min.js",
    "vendor/javascript/stimulus-loading.js",
    "vendor/javascript/README.md",
    "app/controllers/PagesController.swift",
    "app/models/Note.swift",
    "app/views/layouts/application.html",
    "app/views/components/greeting.html",
    "app/views/pages/home.html",
    "app/assets/tailwind/application.css",
    "app/assets/builds/.keep",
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

    /// The zero-downtime rule (#106): a generated startup path — `bin/setup`
    /// today, #119's container entrypoint tomorrow — runs plain `db
    /// prepare`, because two app versions share the database during a
    /// deploy. Scans every generated file, so a new one is covered the day
    /// it is added.
    @Test("generated files never pass --prune or --force")
    func generatedFilesNeverPassPruneOrForce() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))

            let created = try generator.generate()

            var scanned = 0
            for path in created {
                let url = destination.appendingPathComponent(path)
                var isDirectory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
                    !isDirectory.boolValue
                else { continue }
                let contents = try String(contentsOf: url, encoding: .utf8)
                #expect(!contents.contains("--prune"), "\(path) passes --prune")
                #expect(!contents.contains("--force"), "\(path) passes --force")
                scanned += 1
            }
            #expect(scanned == generatedTree.count)

            // Positive controls: the scan is looking at files that do run
            // `db prepare` and register the models it reads.
            let setup = try String(
                contentsOf: destination.appendingPathComponent("bin/setup"), encoding: .utf8)
            #expect(setup.contains("swift run App db prepare"))
            let configure = try String(
                contentsOf: destination.appendingPathComponent("app/config/configure.swift"), encoding: .utf8)
            #expect(configure.contains("app.cumulus.models = [Note.self]"))
        }
    }

    @Test("vendored JavaScript is copied byte for byte")
    func vendoredJavaScriptIsCopiedByteForByte() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()

            for file in ["turbo.min.js", "stimulus.min.js", "stimulus-loading.js"] {
                let generated = try Data(
                    contentsOf: destination.appendingPathComponent("vendor/javascript/" + file))
                let template = try Data(
                    contentsOf: try AppGenerator.templateRoot().appendingPathComponent(
                        "vendor/javascript/" + file))
                #expect(!generated.isEmpty)
                #expect(generated == template, "\(file)")
            }
        }
    }

    /// The image must carry `public/assets/` or production refuses to boot
    /// (ADR 0011): the build stage runs `App assets build` after the release
    /// build and before the runtime stage copies `public/` out. No MongoDB
    /// is needed there (ADR 0018). No Docker daemon is assumed.
    @Test("the Dockerfile builds assets after swift build, before the runtime stage")
    func dockerfileBuildsAssetsInTheBuildStage() throws {
        try Self.withTemporaryDirectory { directory in
            let destination = directory.appendingPathComponent("hello")
            let generator = AppGenerator(
                destination: destination, appName: "hello", cumulusDependency: .path("../cumulus"))
            _ = try generator.generate()

            let lines = try String(
                contentsOf: destination.appendingPathComponent("Dockerfile"), encoding: .utf8
            )
            .split(separator: "\n").map(String.init)
            let build = try #require(
                lines.firstIndex(of: "RUN swift build -c release --static-swift-stdlib --product App"))
            let assets = try #require(lines.firstIndex(of: "RUN .build/release/App assets build"))
            let runtime = try #require(lines.firstIndex { $0.hasPrefix("FROM ubuntu") })
            let copyPublic = try #require(lines.firstIndex(of: "COPY --from=build /build/public ./public"))

            let copy = try #require(lines.firstIndex(of: "COPY . ."))
            let tailwindVersion = try #require(lines.firstIndex(of: "ARG TAILWINDCSS_VERSION=4.1.18"))
            let download = try #require(
                lines.firstIndex(
                    of:
                        "ADD --chmod=755 https://github.com/tailwindlabs/tailwindcss/releases/download/v${TAILWINDCSS_VERSION}/tailwindcss-linux-${TARGETARCH/amd64/x64} bin/tailwindcss"
                ))
            // After COPY, so a local macOS bin/tailwindcss never shadows it.
            #expect(copy < tailwindVersion)
            #expect(tailwindVersion < download)
            #expect(download < build)
            #expect(build < assets)
            #expect(assets < runtime)
            #expect(runtime < copyPublic)
            // No instruction (comments aside) supplies a database URL.
            #expect(!lines.contains { !$0.hasPrefix("#") && $0.contains("MONGO_URL") })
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
        let generatedDatabase = try Self.generatedDatabaseURL()
        do {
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

                try Self.prepareGeneratedDatabase(app: destination, url: generatedDatabase)
                try Self.routesInGeneratedApp(app: destination, url: generatedDatabase)
            }
        } catch {
            if databaseReachable { await Self.dropDatabase(generatedDatabase) }
            throw error
        }
        if databaseReachable { await Self.dropDatabase(generatedDatabase) }
    }

    /// The test server's URL with its database replaced by the generated
    /// app's own, `cumulus_generated_106`.
    private static func generatedDatabaseURL() throws -> String {
        var components = try #require(
            URLComponents(string: TestDatabase.url),
            "CUMULUS_TEST_MONGO_URL is not a single-host URL; cannot derive the generated app's database")
        components.path = "/cumulus_generated_106"
        return try #require(components.string)
    }

    /// `App db prepare` in the generated app (#106) against a database of
    /// its own on the test server: creates `notes.title_1`, then has
    /// nothing to do, passes `--check`, and documents the drain rule in
    /// `--help`. The one place a test touches a second database — the
    /// generated app's, which the caller drops.
    private static func prepareGeneratedDatabase(app: URL, url: String) throws {
        let bin = try run(["swift", "build", "--show-bin-path", "--package-path", app.path])
        // The last line: `run` merges stderr, where SwiftPM may say more.
        let binPath = bin.output.split(separator: "\n").last.map(String.init) ?? ""
        let binary = binPath.trimmingCharacters(in: .whitespaces) + "/App"
        let environment = ["MONGO_URL": url]

        let first = try run([binary, "db", "prepare"], in: app, environment: environment)
        #expect(first.status == 0, "db prepare failed:\n\(first.output)")
        #expect(first.output.contains("create     notes.title_1  { title: 1 }"), "\(first.output)")

        let second = try run([binary, "db", "prepare"], in: app, environment: environment)
        #expect(second.status == 0, "second db prepare failed:\n\(second.output)")
        #expect(second.output.contains("nothing to do"), "\(second.output)")

        let check = try run([binary, "db", "prepare", "--check"], in: app, environment: environment)
        #expect(check.status == 0, "db prepare --check failed:\n\(check.output)")

        let help = try run([binary, "db", "prepare", "--help"], in: app, environment: environment)
        #expect(help.output.contains("fully drained"), "\(help.output)")
    }

    /// `App routes` and `cumulus routes` in the generated app (#114): the
    /// framework command prints the template's one `Root` row, the CLI builds
    /// and prints the same line, and a build error exits non-zero with
    /// swiftc's diagnostic. The failing build comes last; it leaves the
    /// app's routes file broken.
    private static func routesInGeneratedApp(app: URL, url: String) throws {
        let bin = try run(["swift", "build", "--show-bin-path", "--package-path", app.path])
        let binPath = bin.output.split(separator: "\n").last.map(String.init) ?? ""
        let binary = binPath.trimmingCharacters(in: .whitespaces) + "/App"
        let environment = ["MONGO_URL": url]
        let pattern = try Regex(#"^GET  /  PagesController \(App/routes\.swift:[0-9]+\)$"#)
        func hasRootRow(_ output: String) -> Bool {
            output.split(separator: "\n").contains { $0.wholeMatch(of: pattern) != nil }
        }

        let framework = try run([binary, "routes"], in: app, environment: environment)
        #expect(framework.status == 0, "App routes failed:\n\(framework.output)")
        #expect(hasRootRow(framework.output), "\(framework.output)")

        // `swift test` has just built every product, so the binary is current.
        // Neither a nested `swift build` nor `--show-bin-path` can run here:
        // both wait forever on the lock the running `swift test` holds on this
        // package's `.build`, so go through SwiftPM's `debug` symlink.
        let cli = repoRoot.appendingPathComponent(".build/debug/cumulus").path
        #expect(FileManager.default.isExecutableFile(atPath: cli), "no cumulus binary at \(cli)")

        let viaCLI = try run([cli, "routes", app.path], environment: environment)
        #expect(viaCLI.status == 0, "cumulus routes failed:\n\(viaCLI.output)")
        #expect(hasRootRow(viaCLI.output), "\(viaCLI.output)")

        let routes = app.appendingPathComponent("app/config/routes.swift")
        let source = try String(contentsOf: routes, encoding: .utf8)
        try (source + "\nlet broken: Int = \"x\"\n").write(to: routes, atomically: true, encoding: .utf8)
        let broken = try run([cli, "routes", app.path], environment: environment)
        #expect(broken.status != 0, "cumulus routes succeeded on a broken app:\n\(broken.output)")
        #expect(broken.output.contains("error:"), "\(broken.output)")
    }

    /// Drops the database at `url`, connecting through the framework's own
    /// path (`DriverBoundaryTests` forbids a direct driver connect).
    private static func dropDatabase(_ url: String) async {
        guard let database = try? await TestDatabase.connect(to: url) else { return }
        try? await database.mongo.drop()
        await database.close()
    }

    // MARK: Helpers

    /// Runs `arguments` via `/usr/bin/env`, inheriting the environment, and
    /// captures combined stdout/stderr for a legible failure message.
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

    private static func withTemporaryDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-new-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }
}
