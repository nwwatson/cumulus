import ArgumentParser
import CumulusData
import CumulusTesting
import Foundation
import Testing

@testable import cumulus_cli

/// Every file `cumulus g auth` writes (ADR 0029 §5), relative to the app:
/// ten Swift app files, five views and two test files. `templateMatchesTheFileList`
/// checks it against `Sources/cumulus/AuthTemplate/**` both ways, so a
/// template file added without an entry here fails.
let generatedAuthFiles: [String] = [
    "app/config/auth_routes.swift",
    "app/models/User.swift",
    "app/models/Session.swift",
    "app/models/Current.swift",
    "app/models/Current+Authentication.swift",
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
    "Tests/AppTests/RenderedPage.swift",
    "Tests/AppTests/SignedInBrowser.swift",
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

    @Test(
        "parses `g auth`, its directory, `--force` and `--skip`")
    func parsesTheCommand() throws {
        let plain = try #require(CumulusCLI.parseAsRoot(["g", "auth"]) as? GenerateAuth)
        #expect(plain.directory == ".")
        #expect(plain.write.force == false)
        #expect(try plain.write.policy() == .refuse)

        let forced = try #require(
            CumulusCLI.parseAsRoot(["generate", "auth", "app", "--force"]) as? GenerateAuth)
        #expect(forced.directory == "app")
        #expect(forced.write.force == true)
        #expect(try forced.write.policy() == .force)

        let skipped = try #require(CumulusCLI.parseAsRoot(["g", "auth", "--skip"]) as? GenerateAuth)
        #expect(try skipped.write.policy() == .skip)
    }

    @Test(
        "a name that is no generator is an error listing the generators",
        arguments: ["migration", "modle"])
    func unknownGenerator(name: String) {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", name, "AddIndex"])
            Issue.record("`cumulus g \(name)` parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .failure)
            let message = CumulusCLI.fullMessage(for: error)
            #expect(
                message.contains(
                    "there is no '\(name)' generator; the generators are auth, model, controller, scaffold, "
                        + "job, mailer"), "\(message)")
            #expect(!message.contains("unknown"), "\(message)")
        }
    }

    @Test("a bare `cumulus g` prints the generator help without the hidden default or a migration generator")
    func bareGeneratePrintsTheGeneratorHelp() {
        do {
            _ = try CumulusCLI.parseAsRoot(["g"])
            Issue.record("a bare `cumulus g` parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .success)
            let message = CumulusCLI.fullMessage(for: error)
            #expect(message.contains("USAGE: cumulus generate <subcommand>"), "\(message)")
            for generator in ["auth", "model", "controller", "scaffold"] {
                #expect(message.contains(generator), "\(message)")
            }
            #expect(!message.contains("unknown"), "\(message)")
            #expect(!message.contains("migration"), "\(message)")
        }
    }

    // ADR 0033 decision 2: a file with the same bytes is `identical`, so an
    // unchanged re-run succeeds; only a file with other bytes refuses.
    @Test("a re-run over unchanged files is identical; an edited file is refused")
    func rerunIsIdenticalAndAnEditIsRefused() throws {
        try GeneratorTestSupport.withApp { app in
            try GeneratorTestSupport.runCommand(["g", "auth", app.path])
            let again = try AuthGenerator(app: app).generate(policy: .refuse)
            #expect(again.map(\.action) == Array(repeating: .identical, count: generatedAuthFiles.count))
            #expect(again.allSatisfy { $0.line == "identical  \($0.path)" })

            let edited = app.appendingPathComponent("app/models/User.swift")
            try Data("// mine\n".utf8).write(to: edited)
            let before = try GeneratorTestSupport.snapshot(app)
            do {
                try GeneratorTestSupport.runCommand(["g", "auth", app.path])
                Issue.record("a re-run over an edited file succeeded")
            } catch {
                #expect(CumulusCLI.exitCode(for: error) == .failure)
                #expect(
                    CumulusCLI.message(for: error)
                        == "these files already exist with different contents "
                        + "(pass --skip to keep them or --force to overwrite): app/models/User.swift")
            }
            #expect(try GeneratorTestSupport.snapshot(app) == before, "a refused re-run changed a file")

            let skipped = try AuthGenerator(app: app).generate(policy: .skip)
            #expect(skipped.filter { $0.action == .skip }.map(\.path) == ["app/models/User.swift"])
            #expect(try Data(contentsOf: edited) == Data("// mine\n".utf8))

            try GeneratorTestSupport.runCommand(["g", "auth", app.path, "--force"])
            let template = try AuthGenerator.templateRoot().appendingPathComponent("app/models/User.swift")
            #expect(try Data(contentsOf: edited) == Data(contentsOf: template))
        }
    }

    // ADR 0035 decision 2: an app's own `Current.swift` is kept under every
    // policy, `--force` included, and is never a conflict.
    @Test(
        "keeps an app's own Current.swift and writes every other file",
        arguments: [[], ["--skip"], ["--force"]])
    func keepsAnAppsOwnCurrent(flags: [String]) throws {
        try GeneratorTestSupport.withApp { app in
            let mine = Data(
                "import CumulusCore\n\nenum Current {\n    static let site = RequestLocal<String>()\n}\n".utf8
            )
            let current = app.appendingPathComponent("app/models/Current.swift")
            try mine.write(to: current)

            try GeneratorTestSupport.runCommand(["g", "auth", app.path] + flags)
            #expect(try Data(contentsOf: current) == mine)
            let root = try AuthGenerator.templateRoot()
            for path in generatedAuthFiles where path != "app/models/Current.swift" {
                let copied = try Data(contentsOf: app.appendingPathComponent(path))
                #expect(
                    copied == (try Data(contentsOf: root.appendingPathComponent(path))), "\(path) differs")
            }

            let policy = try #require(CumulusCLI.parseAsRoot(["g", "auth"] + flags) as? GenerateAuth).write
                .policy()
            let again = try AuthGenerator(app: app).generate(policy: policy)
            for outcome in again {
                #expect(
                    outcome.action == (outcome.path == "app/models/Current.swift" ? .skip : .identical),
                    "\(outcome)")
            }
            let paths = again.map(\.path)
            let extensionIndex = try #require(paths.firstIndex(of: "app/models/Current+Authentication.swift"))
            #expect(paths[extensionIndex + 1] == "app/models/Current.swift")
            #expect(AuthGenerator(app: app).keptCurrentPath(in: again) == "app/models/Current.swift")
        }
    }

    @Test("`--force` over an edited app overwrites User.swift and still keeps Current.swift")
    func forceStillKeepsCurrent() throws {
        try GeneratorTestSupport.withApp { app in
            try GeneratorTestSupport.runCommand(["g", "auth", app.path])
            let user = app.appendingPathComponent("app/models/User.swift")
            let current = app.appendingPathComponent("app/models/Current.swift")
            try Data("// my user\n".utf8).write(to: user)
            try Data("// my current\n".utf8).write(to: current)

            let forced = try AuthGenerator(app: app).generate(policy: .force)
            #expect(forced.first { $0.path == "app/models/User.swift" }?.action == .force)
            #expect(forced.first { $0.path == "app/models/Current.swift" }?.action == .skip)
            #expect(try Data(contentsOf: current) == Data("// my current\n".utf8))
        }
    }

    @Test("an app with Current.swift elsewhere under app/ is not refused")
    func currentElsewhereIsNotRefused() throws {
        try GeneratorTestSupport.withApp { app in
            let elsewhere = app.appendingPathComponent("app/lib/Current.swift")
            try FileManager.default.createDirectory(
                at: elsewhere.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("enum Current {}\n".utf8).write(to: elsewhere)

            try GeneratorTestSupport.runCommand(["g", "auth", app.path])
            #expect(
                !FileManager.default.fileExists(
                    atPath: app.appendingPathComponent("app/models/Current.swift").path))
            #expect(
                FileManager.default.fileExists(
                    atPath: app.appendingPathComponent("app/models/Current+Authentication.swift").path))
        }
    }

    @Test("`g auth --help` says Current.swift is kept")
    func helpSaysCurrentIsKept() {
        let help = CumulusCLI.helpMessage(for: GenerateAuth.self, columns: 1000)
        #expect(help.contains("app/models/Current.swift"), "\(help)")
        #expect(help.contains("kept"), "\(help)")
        #expect(help.contains("--force"), "\(help)")
    }

    // ADR 0035 decision 3.
    @Test("prints the kept-Current step only when Current.swift is skipped")
    func printsTheKeptCurrentStepOnlyOnSkip() throws {
        let manifest = try GeneratorTestSupport.manifest(withTesting: true)
        let step = AuthGenerator.keptCurrentStep(path: AuthGenerator.currentPath)
        #expect(
            step
                == "In app/models/Current.swift (kept), delete any `session` or `user` your Current already "
                + "declares: Current+Authentication.swift declares them now.")
        #expect(
            AuthGenerator.instructions(manifest: manifest, keptCurrent: AuthGenerator.currentPath).contains(
                step))
        #expect(!AuthGenerator.instructions(manifest: manifest, keptCurrent: nil).contains("(kept)"))

        try GeneratorTestSupport.withApp { app in
            let generator = AuthGenerator(app: app)
            let created = try generator.generate(policy: .refuse)
            #expect(generator.keptCurrentPath(in: created) == nil)
            try Data("// mine\n".utf8).write(to: app.appendingPathComponent("app/models/Current.swift"))
            let kept = try generator.generate(policy: .refuse)
            #expect(generator.keptCurrentPath(in: kept) == "app/models/Current.swift")
        }
    }

    // ADR 0035 decision 3, through what `g auth` prints.
    @Test("the report of an app with its own Current.swift starts the steps with the kept step")
    func reportNamesTheAppsOwnCurrent() throws {
        try GeneratorTestSupport.withApp { app in
            try Data("enum Current {}\n".utf8).write(
                to: app.appendingPathComponent(AuthGenerator.currentPath))
            let generator = AuthGenerator(app: app)
            let report = generator.report(
                outcomes: try generator.generate(policy: .refuse),
                manifest: try GeneratorTestSupport.manifest(withTesting: true))
            #expect(report.contains("skip    app/models/Current.swift\n"), "\(report)")
            #expect(
                report.contains(
                    "\nNext steps:\n\n1. " + AuthGenerator.keptCurrentStep(path: "app/models/Current.swift")
                        + "\n\n2. In app/config/routes.swift"),
                "\(report)")
        }
    }

    @Test("the report of an app with Current.swift elsewhere under app/ names that file")
    func reportNamesTheTwin() throws {
        try GeneratorTestSupport.withApp { app in
            for path in ["app/zz/Current.swift", "app/lib/Current.swift"] {
                let url = app.appendingPathComponent(path)
                try FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data("enum Current {}\n".utf8).write(to: url)
            }
            let generator = AuthGenerator(app: app)
            let report = generator.report(
                outcomes: try generator.generate(policy: .refuse),
                manifest: try GeneratorTestSupport.manifest(withTesting: true))
            #expect(
                report.contains("\n1. " + AuthGenerator.keptCurrentStep(path: "app/lib/Current.swift")),
                "\(report)")
            #expect(!report.contains("In app/models/Current.swift"), "\(report)")
            #expect(!report.contains("In app/zz/Current.swift"), "\(report)")
        }
    }

    @Test("the report of a fresh app has no kept step")
    func reportOfAFreshAppHasNoKeptStep() throws {
        try GeneratorTestSupport.withApp { app in
            let generator = AuthGenerator(app: app)
            let report = generator.report(
                outcomes: try generator.generate(policy: .refuse),
                manifest: try GeneratorTestSupport.manifest(withTesting: true))
            #expect(report.hasPrefix("create  "), "\(report)")
            #expect(report.contains("create  app/models/Current.swift\n"), "\(report)")
            #expect(report.contains("\nNext steps:\n\n1. In app/config/routes.swift"), "\(report)")
            #expect(!report.contains("(kept)"), "\(report)")
        }
    }

    @Test("writes every file into an app")
    func writesEveryFileIntoAnApp() throws {
        try GeneratorTestSupport.withApp { app in
            let root = try AuthGenerator.templateRoot()
            let written = try AuthGenerator(app: app).generate(policy: .refuse)
            let expected = try AuthGenerator.files(from: root)
            #expect(!expected.isEmpty)
            #expect(written.map(\.path) == expected)
            #expect(written.allSatisfy { $0.action == .create })
            for path in expected {
                let copied = try Data(contentsOf: app.appendingPathComponent(path))
                let source = try Data(contentsOf: root.appendingPathComponent(path))
                #expect(copied == source, "\(path) differs from the template")
            }
        }
    }

    @Test("refuses a directory that is not an application")
    func refusesADirectoryThatIsNotAnApplication() throws {
        try GeneratorTestSupport.withTemporaryDirectory { directory in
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
        try GeneratorTestSupport.withTemporaryDirectory { directory in
            let template = try Self.copiedTemplate(in: directory, adding: ["app/models/Planted.swift"])
            let app = try GeneratorTestSupport.makeApp(in: directory)
            let planted = app.appendingPathComponent("app/models/Planted.swift")
            try Data("mine".utf8).write(to: planted)

            #expect(throws: GeneratorError.filesExist(["app/models/Planted.swift"])) {
                try AuthGenerator(app: app).generate(policy: .refuse, from: template)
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
        try GeneratorTestSupport.withTemporaryDirectory { directory in
            let template = try Self.copiedTemplate(in: directory, adding: ["app/models/Planted.swift"])
            let app = try GeneratorTestSupport.makeApp(in: directory)
            let planted = app.appendingPathComponent("app/models/Planted.swift")
            try Data("mine".utf8).write(to: planted)

            let written = try AuthGenerator(app: app).generate(policy: .force, from: template)
            #expect(written.filter { $0.action == .force }.map(\.path) == ["app/models/Planted.swift"])
            #expect(
                try Data(contentsOf: planted)
                    == Data(contentsOf: template.appendingPathComponent("app/models/Planted.swift")))
            let line = try #require(written.first { $0.path == "app/models/Planted.swift" }).line
            #expect(line == "force   app/models/Planted.swift")
            let created = try #require(written.first { $0.action == .create })
            #expect(created.line == "create  \(created.path)")
        }
    }

    @Test("skips artifacts planted in the template")
    func skipsArtifactsPlantedInTheTemplate() throws {
        try GeneratorTestSupport.withTemporaryDirectory { directory in
            let planted = [".build/index-build/x", ".swiftpm/y", ".DS_Store", "app/.DS_Store"]
            let template = try Self.copiedTemplate(in: directory, adding: planted)
            let app = try GeneratorTestSupport.makeApp(in: directory)

            let written = try AuthGenerator(app: app).generate(policy: .refuse, from: template)
            #expect(written.map(\.path) == (try AuthGenerator.files(from: AuthGenerator.templateRoot())))
            #expect(!written.contains { AppGenerator.isExcludedTemplateEntry($0.path) })
            for absent in [".build", ".swiftpm", "app/.DS_Store"] {
                #expect(!FileManager.default.fileExists(atPath: app.appendingPathComponent(absent).path))
            }
        }
    }

    @Test("prints the routes group, the models, the secrets and bcrypt lines, and the SECRET_KEY_BASE hint")
    func printsTheLinesToAdd() throws {
        let text = AuthGenerator.instructions(manifest: try GeneratorTestSupport.manifest(withTesting: true))
        for snippet in [
            AuthGenerator.routesSnippet, AuthGenerator.modelsLine, AuthGenerator.configureSnippet,
            AuthGenerator.secretHint,
        ] {
            #expect(text.contains(snippet), "missing:\n\(snippet)")
        }
        #expect(AuthGenerator.routesSnippet.contains("Group(before: StartFormToken(), ResumeSession()) {"))
        #expect(AuthGenerator.routesSnippet.contains("Root(PagesController.home)"))
        #expect(AuthGenerator.routesSnippet.contains("Group(before: RequireAuthentication()) { adminRoot }"))
        #expect(AuthGenerator.modelsLine.contains("User.self, Session.self"))
        #expect(AuthGenerator.configureSnippet.contains("try app.cumulus.secrets.configure()"))
        #expect(
            AuthGenerator.configureSnippet.contains(
                "if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }"))
        #expect(AuthGenerator.secretHint.contains("SECRET_KEY_BASE"))
        #expect(AuthGenerator.secretHint.contains("openssl rand -hex 64"))
        for word in ["compose.yaml", "app service", "environment:", ".env"] {
            #expect(AuthGenerator.secretHint.contains(word), "hint lacks \(word)")
        }
        #expect(AuthGenerator.secretHint.contains(AuthGenerator.composeSecretLine))
        #expect(
            AuthGenerator.composeSecretLine
                == "SECRET_KEY_BASE: ${SECRET_KEY_BASE:?set SECRET_KEY_BASE (openssl rand -hex 64)}")
        #expect(text.contains("swift run App db prepare"))
    }

    @Test("an app that already configures its secrets gets the bcrypt line without the secrets steps")
    func leavesOutTheSecretsSteps() throws {
        let manifest = try GeneratorTestSupport.manifest(withTesting: true)
        let configured =
            "func configure(_ app: Application) throws {\n    try app.cumulus.secrets.configure()\n}\n"
        let text = AuthGenerator.instructions(manifest: manifest, configure: configured)
        #expect(!text.contains("secrets.configure()"), "\(text)")
        #expect(!text.contains("SECRET_KEY_BASE"), "\(text)")
        #expect(text.contains(AuthGenerator.passwordsSnippet), "\(text)")
        #expect(text.contains("4. Create the indexes"), "\(text)")

        let commented = AuthGenerator.instructions(
            manifest: manifest, configure: "// try app.cumulus.secrets.configure()\n")
        #expect(commented.contains(AuthGenerator.configureSnippet), "\(commented)")
        #expect(commented.contains(AuthGenerator.secretHint), "\(commented)")
    }

    @Test("the first-admin form states every password rule before it is submitted")
    func setupFormStatesThePasswordRules() throws {
        let root = try AuthGenerator.templateRoot()
        let form = try String(
            contentsOf: root.appendingPathComponent("app/views/admin/setup/new.html"), encoding: .utf8)
        #expect(form.contains(#"aria-describedby="passwordRules""#))
        let rules = try #require(
            form.components(separatedBy: "\n").first { $0.contains(#"id="passwordRules""#) })
        for rule in ["12 characters", "uppercase letter", "lowercase letter", "number", "symbol"] {
            #expect(rules.contains(rule), "the form does not state: \(rule)")
        }
    }

    @Test("prints the CumulusTesting line only when the manifest lacks it")
    func printsTheTestingLineOnlyWhenNeeded() throws {
        let current = AuthGenerator.instructions(
            manifest: try GeneratorTestSupport.manifest(withTesting: true))
        #expect(!current.contains(AuthGenerator.testingProductLine))
        let older = AuthGenerator.instructions(
            manifest: try GeneratorTestSupport.manifest(withTesting: false))
        #expect(older.contains(AuthGenerator.testingProductLine))
        #expect(
            AuthGenerator.testingProductLine.contains(
                #".product(name: "CumulusTesting", package: "cumulus")"#))
    }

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
        let generatedDatabase = try GeneratorTestSupport.generatedDatabaseURL(named: "cumulus_generated_212")
        do {
            try await GeneratorTestSupport.withTemporaryDirectory { directory in
                let app = directory.appendingPathComponent("hello")
                let dependency = CumulusDependency.path(
                    AppGenerator.relativePath(from: app, to: GeneratorTestSupport.repoRoot))
                _ = try AppGenerator(destination: app, appName: "hello", cumulusDependency: dependency)
                    .generate()

                let written = try AuthGenerator(app: app).generate(policy: .refuse)
                #expect(written.map(\.path) == generatedAuthFiles.sorted())
                #expect(written.allSatisfy { $0.action == .create })
                try Self.applyPrintedLines(to: app)

                let lint = try await GeneratorTestSupport.run(
                    [
                        "swift", "format", "lint", "--strict", "--configuration",
                        app.appendingPathComponent(".swift-format").path, "--recursive", "app", "Tests",
                    ], in: app)
                #expect(lint.status == 0, "swift format lint failed:\n\(lint.output)")

                let build = try await GeneratorTestSupport.run([
                    "swift", "build", "--build-tests", "--package-path", app.path,
                ])
                #expect(build.status == 0, "swift build failed:\n\(build.output)")

                // ADR 0033 decision 2: an unchanged re-run is `identical`.
                let before = try GeneratorTestSupport.snapshot(app)
                let again = try AuthGenerator(app: app).generate(policy: .refuse)
                #expect(again.allSatisfy { $0.action == .identical })
                #expect(
                    try GeneratorTestSupport.snapshot(app) == before, "an identical re-run changed a file")

                // ADR 0035: an app `Current` with its own static is kept under
                // `.refuse` and `.force`, and builds beside the extension.
                try Self.plantOwnCurrent(in: app)
                let mine = try GeneratorTestSupport.snapshot(app)
                for policy in [WritePolicy.refuse, .force] {
                    let kept = try AuthGenerator(app: app).generate(policy: policy)
                    for outcome in kept {
                        #expect(
                            outcome.action
                                == (outcome.path == AuthGenerator.currentPath ? .skip : .identical),
                            "\(policy): \(outcome)")
                    }
                    #expect(try GeneratorTestSupport.snapshot(app) == mine, "\(policy) changed a file")
                }
                try Self.plantSignedInLayout(in: app)
                let rebuild = try await GeneratorTestSupport.run([
                    "swift", "build", "--build-tests", "--package-path", app.path,
                ])
                #expect(
                    rebuild.status == 0, "swift build with the app's own Current failed:\n\(rebuild.output)")

                guard databaseReachable else { return }
                let test = try await GeneratorTestSupport.run(
                    ["swift", "test", "--skip-build", "--package-path", app.path],
                    environment: ["CUMULUS_TEST_MONGO_URL": generatedDatabase])
                #expect(test.status == 0, "swift test failed:\n\(test.output)")
            }
        } catch {
            if databaseReachable { await GeneratorTestSupport.dropDatabase(generatedDatabase) }
            throw error
        }
        if databaseReachable { await GeneratorTestSupport.dropDatabase(generatedDatabase) }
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

    /// Replaces the generated `Current.swift` with one that has a static of
    /// its own, and adds a file that reads it beside `session` and `user`.
    private static func plantOwnCurrent(in app: URL) throws {
        let current = """
            import CumulusCore

            /// The app's own request context.
            enum Current {
                /// The site being served.
                static let site = RequestLocal<String>()
            }

            """
        let reader = """
            import CumulusCore

            /// Every request local, the app's own and the ones `g auth` adds.
            func requestLocals() -> (
                RequestLocal<String>, RequestLocal<Session?>, RequestLocal<User?>, RequestLocal<User>
            ) {
                (Current.site, Current.session, Current.user, Current.signedInUser)
            }

            """
        try Data(current.utf8).write(to: app.appendingPathComponent(AuthGenerator.currentPath))
        try Data(reader.utf8).write(to: app.appendingPathComponent("app/models/RequestLocals.swift"))
    }

    /// Makes the shared layout say who is signed in (#653, ADR 0104), serves
    /// the home page at `/home` inside the group `g auth` printed as well as
    /// at `/` outside it, and adds a test of both to the generated `AuthTests`:
    /// that suite is the only one that writes `users`.
    private static func plantSignedInLayout(in app: URL) throws {
        func edit(_ path: String, _ anchor: String, _ replacement: String) throws {
            let url = app.appendingPathComponent(path)
            let source = try String(contentsOf: url, encoding: .utf8)
            try #require(source.components(separatedBy: anchor).count == 2, "\(path): \(anchor)")
            try source.replacingOccurrences(of: anchor, with: replacement)
                .write(to: url, atomically: true, encoding: .utf8)
        }
        try edit(
            "app/views/layouts/application.html", "<body>",
            """
            <body>
                @if let user = Current.user.value {
                  <form id="sign_out" action={ Routes.adminSession.path() } method="post">
                    { context.csrfTokenField }
                    <input type="hidden" name="_method" value="delete">
                    <button>Sign out { user.displayName }</button>
                  </form>
                } @else {
                  <a href={ Routes.adminSession.newPath() }>Sign in</a>
                }
            """)
        let nested = "            Group(before: RequireAuthentication()) { adminRoot }\n"
        try edit(
            "app/config/routes.swift", nested, nested + "            Get(\"home\", PagesController.home)\n")
        let helpers = "    // MARK: Helpers\n"
        try edit(
            "Tests/AppTests/AuthTests.swift", helpers,
            """
                @Test("the layout says who is signed in, and a signed-out visitor gets a page")
                func layoutSaysWhoIsSignedIn() async throws {
                    try await withAuthApp { app, db in
                        var browser = TestBrowser()
                        for path in ["/", "/home"] {
                            let page = try await get(app, path, &browser)
                            #expect(page.status == .ok, "\\(path)")
                            #expect(page.body.contains("Sign in</a>"), "\\(path)")
                        }

                        try await signIn(app, db, &browser)
                        let home = try await get(app, "/home", &browser)
                        #expect(home.status == .ok)
                        #expect(home.body.contains("Sign out Ada Lovelace"))
                        #expect(try await get(app, "/admin", &browser).status == .ok)
                        // No filter covers `/`, so it cannot know.
                        #expect(try await get(app, "/", &browser).body.contains("Sign in</a>"))

                        let token = try #require(try RenderedForm(home.body, id: "sign_out")["authenticity_token"])
                        let answer = try await post(
                            app, "/admin/session", [("_method", "delete"), ("authenticity_token", token)], &browser,
                            headers: cookiesOnly(browser))
                        #expect(answer.status == .seeOther)
                        #expect(try await get(app, "/home", &browser).body.contains("Sign in</a>"))
                    }
                }


            """ + helpers)
    }

    // MARK: Helpers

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

}
