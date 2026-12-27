import ArgumentParser
import CumulusTesting
import Foundation
import Testing

@testable import cumulus_cli

/// `cumulus g scaffold` (ADR 0033).
@Suite("cumulus g scaffold")
struct GenerateScaffoldCommandTests {
    /// ADR 0033's sample, after `g scaffold`.
    static let sampleArguments = [
        "Post", "title:string", "body:text", "published_at:datetime?", "--namespace", "admin",
    ]

    /// Every field type, required and optional, with a `unique` and an
    /// `index`: the golden `scaffold-admin-stock-item` and the nested build.
    static let everyType = [
        "title:string", "subtitle:string?", "body:text", "notes:text?", "quantity:int", "rank:int?:index",
        "price:double", "discount:double?", "featured:bool", "starts_at:datetime", "ends_at:datetime?",
        "category:references", "owner:references?", "sku:string:unique",
    ]

    /// The golden sets: name, then the arguments after `g scaffold`.
    static let goldenSets: [(String, [String])] = [
        ("scaffold-admin-post", sampleArguments),
        ("scaffold-admin-stock-item", ["StockItem"] + everyType + ["--namespace", "admin"]),
        ("scaffold-gadget", ["Gadget", "name:string"]),
    ]

    @Test("parses the name, the field specs, --namespace, --directory, --force and --skip")
    func parsesTheCommand() throws {
        let command = try #require(
            CumulusCLI.parseAsRoot(
                ["g", "scaffold"] + Self.sampleArguments + ["--directory", "x", "--skip"])
                as? GenerateScaffold)
        #expect(command.name == "Post")
        #expect(command.fields == ["title:string", "body:text", "published_at:datetime?"])
        #expect(command.namespace == "admin")
        #expect(command.directory == "x")
        #expect(try command.write.policy() == .skip)
    }

    @Test("plans ADR 0033's files in its table order, with and without a namespace")
    func fileList() throws {
        let admin = try Self.files(Self.sampleArguments)
        #expect(
            admin.map(\.path) == [
                "app/models/Post.swift",
                "app/models/Post+Draft.swift",
                "app/controllers/admin/Admin.swift",
                "app/controllers/admin/AdminPostsController.swift",
                "app/config/admin_posts_routes.swift",
                "app/views/admin/posts/index.html",
                "app/views/admin/posts/show.html",
                "app/views/admin/posts/new.html",
                "app/views/admin/posts/edit.html",
                "app/views/components/admin/post_item.html",
                "app/views/components/admin/post_fields.html",
                "app/views/components/form_errors.html",
                "Tests/AppTests/RenderedPage.swift",
                "Tests/AppTests/AdminPostsTests.swift",
                "Tests/AppTests/AdminPostsFormTests.swift",
            ])
        let plain = try Self.files(["Post", "title"])
        #expect(
            plain.map(\.path) == [
                "app/models/Post.swift",
                "app/models/Post+Draft.swift",
                "app/controllers/PostsController.swift",
                "app/config/posts_routes.swift",
                "app/views/posts/index.html",
                "app/views/posts/show.html",
                "app/views/posts/new.html",
                "app/views/posts/edit.html",
                "app/views/components/post_item.html",
                "app/views/components/post_fields.html",
                "app/views/components/form_errors.html",
                "Tests/AppTests/RenderedPage.swift",
                "Tests/AppTests/PostsTests.swift",
                "Tests/AppTests/PostsFormTests.swift",
            ])
    }

    @Test("matches the golden files", arguments: goldenSets.map(\.0))
    func matchesTheGoldens(set: String) throws {
        let arguments = try #require(Self.goldenSets.first { $0.0 == set }).1
        let command = try Self.command(arguments)
        let (names, fields) = try command.parsed()
        let files = try GenerateScaffold.files(names, fields: fields)
        let steps = GenerateScaffold.steps(
            names, configure: try GeneratorTestSupport.configureSource(),
            manifest: try GeneratorTestSupport.manifest(withTesting: true))
        let outcomes = files.map { GeneratedFileWriter.Outcome(path: $0.path, action: .create) }
        try GeneratorTestSupport.expectGolden(
            set, files: files, stdout: GeneratedFileWriter.report(outcomes, steps: steps))
    }

    /// The files `g auth` writes too.
    private static let sharedPaths = [
        "app/controllers/admin/Admin.swift", "app/views/components/form_errors.html",
        "Tests/AppTests/RenderedPage.swift",
    ]

    @Test("keeps a RenderedPage.swift the app has edited, even with --force", arguments: [false, true])
    func keepsTheAppsRenderedPage(force: Bool) throws {
        try GeneratorTestSupport.withApp { app in
            let (names, fields) = try Self.command(Self.sampleArguments).parsed()
            let files = try GenerateScaffold.files(names, fields: fields)
            let policy: WritePolicy = force ? .force : .refuse
            _ = try GeneratedFileWriter(app: app).write(files, policy: policy)
            let helper = app.appendingPathComponent(SharedTemplateFiles.renderedPagePath)
            let mine = try String(contentsOf: helper, encoding: .utf8) + "// mine\n"
            try Data(mine.utf8).write(to: helper)
            let again = try GeneratedFileWriter(app: app).write(files, policy: policy)
            #expect(again.first { $0.path == SharedTemplateFiles.renderedPagePath }?.action == .skip)
            #expect(try String(contentsOf: helper, encoding: .utf8) == mine)
        }
    }

    @Test("shares Admin.swift, form_errors.html and RenderedPage.swift with g auth, byte for byte")
    func sharesFilesWithAuth() throws {
        let root = try AuthGenerator.templateRoot()
        let files = try Self.files(Self.sampleArguments)
        for path in Self.sharedPaths {
            let planned = try #require(files.first { $0.path == path })
            #expect(planned.contents == (try Data(contentsOf: root.appendingPathComponent(path))), "\(path)")
        }
    }

    @Test("runs after g auth without a flag: the shared files are identical")
    func runsAfterAuth() throws {
        try GeneratorTestSupport.withApp { app in
            _ = try AuthGenerator(app: app).generate(policy: .refuse)
            let (names, fields) = try Self.command(Self.sampleArguments).parsed()
            let outcomes = try GeneratedFileWriter(app: app).write(
                try GenerateScaffold.files(names, fields: fields), policy: .refuse)
            for outcome in outcomes {
                #expect(
                    outcome.action == (Self.sharedPaths.contains(outcome.path) ? .identical : .create),
                    "\(outcome.path)")
            }
            #expect(
                outcomes.first { $0.path == "app/controllers/admin/Admin.swift" }?.line
                    == "identical  app/controllers/admin/Admin.swift")
        }
    }

    @Test("--skip keeps an existing model; the default refuses and writes nothing")
    func skipKeepsAnExistingModel() throws {
        try GeneratorTestSupport.withApp { app in
            let model = app.appendingPathComponent("app/models/Post.swift")
            try Data("struct Post {}\n".utf8).write(to: model)
            let before = try GeneratorTestSupport.snapshot(app)
            do {
                try GeneratorTestSupport.runCommand(
                    ["g", "scaffold"] + Self.sampleArguments + ["--directory", app.path])
                Issue.record("the scaffold overwrote an existing model without a flag")
            } catch {
                #expect(CumulusCLI.exitCode(for: error) == .failure)
                #expect(CumulusCLI.message(for: error).hasSuffix(": app/models/Post.swift"))
            }
            #expect(try GeneratorTestSupport.snapshot(app) == before)

            let (names, fields) = try Self.command(Self.sampleArguments).parsed()
            let outcomes = try GeneratedFileWriter(app: app).write(
                try GenerateScaffold.files(names, fields: fields), policy: .skip)
            #expect(outcomes.first?.line == "skip    app/models/Post.swift")
            #expect(outcomes.dropFirst().allSatisfy { $0.action == .create })
            #expect(try Data(contentsOf: model) == Data("struct Post {}\n".utf8))
        }
    }

    @Test("refuses a model the fresh app already declares (Author), writing nothing")
    func refusesTheTemplatesAuthor() throws {
        try GeneratorTestSupport.withApp { app in
            let before = try GeneratorTestSupport.snapshot(app)
            do {
                try GeneratorTestSupport.runCommand([
                    "g", "scaffold", "Author", "name", "--directory", app.path,
                ])
                Issue.record("the scaffold wrote a second Author into a fresh app")
            } catch {
                #expect(CumulusCLI.exitCode(for: error) == .failure)
                #expect(CumulusCLI.message(for: error).hasSuffix(": app/models/Author.swift"))
            }
            #expect(try GeneratorTestSupport.snapshot(app) == before)
        }
    }

    @Test("a namespace other than admin derives its enum from g auth's")
    func otherNamespace() throws {
        let files = try Self.files(["Shift", "starts_at:datetime", "--namespace", "staff"])
        let staff = try #require(files.first { $0.path == "app/controllers/staff/Staff.swift" })
        let text = String(decoding: staff.contents, as: UTF8.self)
        #expect(text == "/// The staff's controllers. Rails analogue: `module Staff`.\nenum Staff {}\n")
        #expect(files.contains { $0.path == "app/controllers/staff/StaffShiftsController.swift" })
    }

    @Test(
        "the namespace enum is substituted in one pass",
        arguments: [
            ("superadmin", "superadmin", "Superadmin"), ("sysadmin", "sysadmin", "Sysadmin"),
            ("super_admin", "super admin", "SuperAdmin"),
        ])
    func namespaceEnumInOnePass(namespace: String, words: String, type: String) throws {
        let files = try Self.files(["Shift", "starts_at:datetime", "--namespace", namespace])
        let path = "app/controllers/\(namespace)/\(type).swift"
        let planned = try #require(files.first { $0.path == path })
        #expect(
            String(decoding: planned.contents, as: UTF8.self)
                == "/// The \(words)'s controllers. Rails analogue: `module \(type)`.\nenum \(type) {}\n")
    }

    @Test("a namespaced scaffold does not reuse a controller file name the app has")
    func namespacedScaffoldBesideAppController() throws {
        try GeneratorTestSupport.withApp { app in
            #expect(
                FileManager.default.fileExists(
                    atPath: app.appendingPathComponent("app/controllers/PagesController.swift").path))
            try GeneratorTestSupport.runCommand(
                ["g", "scaffold", "Page", "title:string", "--namespace", "admin", "--directory", app.path])
            #expect(
                FileManager.default.fileExists(
                    atPath: app.appendingPathComponent("app/controllers/admin/AdminPagesController.swift")
                        .path))
            let enumerator = try #require(
                FileManager.default.enumerator(atPath: app.appendingPathComponent("app").path))
            var byBasename: [String: [String]] = [:]
            for case let path as String in enumerator where path.hasSuffix(".swift") {
                byBasename[(path as NSString).lastPathComponent, default: []].append(path)
            }
            let shared = byBasename.filter { $0.value.count > 1 }
            #expect(shared.isEmpty, "\(shared)")
        }
    }

    @Test("a field named draft assigns through self")
    func draftFieldAssignsThroughSelf() throws {
        let files = try Self.files(["Memo", "draft:bool", "body:text"])
        let draft = try #require(files.first { $0.path == "app/models/Memo+Draft.swift" })
        let text = String(decoding: draft.contents, as: UTF8.self)
        #expect(text.contains("        self.draft = draft.draft\n"))
        #expect(text.contains("        self.body = draft.body\n"))
        let bare = try Regex(#"(?m)^\s+draft = "#)
        #expect(text.firstMatch(of: bare) == nil)
    }

    @Test("generated tests name the model through the module, and one record 'record'")
    func generatedTestsQualifyTheModel() throws {
        let files = try Self.files(["Flag", "active:bool"])
        let strings = try Regex(##"#"(?:[^"]|"(?!#))*"#|"(?:[^"\\]|\\.)*""##)
        let chains = try Regex(#"[A-Za-z_][A-Za-z0-9_]*(?:\.[A-Za-z_][A-Za-z0-9_]*)*"#)
        for path in ["Tests/AppTests/FlagsTests.swift", "Tests/AppTests/FlagsFormTests.swift"] {
            let file = try #require(files.first { $0.path == path })
            let text = String(decoding: file.contents, as: UTF8.self)
            #expect(text.contains("App.Flag"), "\(path)")
            #expect(text.contains("record"), "\(path)")
            for line in text.components(separatedBy: "\n") {
                let code = line.replacing(strings, with: "\"\"")
                for match in code.matches(of: chains) {
                    let parts =
                        match.output[0].substring.map { $0.split(separator: ".").map(String.init) } ?? []
                    for (index, part) in parts.enumerated() where part == "Flag" {
                        #expect(index > 0 && parts[index - 1] == "App", "\(path): \(line)")
                    }
                }
            }
        }
    }

    @Test("the secrets and SECRET_KEY_BASE steps are printed when configure only has the call commented out")
    func commentedSecretsStillPrintTheStep() throws {
        let names = try GeneratorNames.model("Post")
        let configure = try GeneratorTestSupport.configureSource().replacingOccurrences(
            of: "    try app.cumulus.routes(Routes.self)",
            with: "    // try app.cumulus.secrets.configure()\n    try app.cumulus.routes(Routes.self)")
        #expect(configure.contains("// try app.cumulus.secrets.configure()"))
        let steps = GenerateScaffold.steps(
            names, configure: configure, manifest: try GeneratorTestSupport.manifest(withTesting: true))
        #expect(steps.contains { $0.contains(GenerateScaffold.secretsSnippet) })
        #expect(steps.contains(AuthGenerator.secretHint))
    }

    @Test(
        "the steps are printed when the call is only in a block comment or after code on a // line",
        arguments: [
            "    /* try app.cumulus.secrets.configure() */",
            "    /*\n    try app.cumulus.secrets.configure()\n    */",
            "    let x = 1 // secrets.configure() later",
        ])
    func commentedOutCallsStillPrintTheSteps(inserted: String) throws {
        let names = try GeneratorNames.model("Post")
        let configure = try GeneratorTestSupport.configureSource().replacingOccurrences(
            of: "    try app.cumulus.routes(Routes.self)",
            with: inserted + "\n    try app.cumulus.routes(Routes.self)")
        let steps = GenerateScaffold.steps(
            names, configure: configure, manifest: try GeneratorTestSupport.manifest(withTesting: true))
        #expect(steps.contains { $0.contains(GenerateScaffold.secretsSnippet) })
        #expect(steps.contains(AuthGenerator.secretHint))
    }

    @Test(
        "secrets.configure() counts as the call only in code, not in comments or strings",
        arguments: [
            ("    try app.cumulus.secrets.configure()", true),
            ("    // try app.cumulus.secrets.configure()", false),
            ("    /* try app.cumulus.secrets.configure() */", false),
            ("/*\n    try app.cumulus.secrets.configure()\n*/\nlet x = 1", false),
            ("    let x = 1 // secrets.configure() later", false),
            ("/* a /* b */ try app.cumulus.secrets.configure() */", false),
            ("    print(\"call secrets.configure() later\")", false),
            ("let s = \"\"\"\n    try app.cumulus.secrets.configure()\n\"\"\"", false),
            ("/* note */ try app.cumulus.secrets.configure()", true),
            ("try app.cumulus.secrets.configure() // signed cookies", true),
            ("/* one\n   two */\ntry app.cumulus.secrets.configure()", true),
            ("let u = \"mongodb://h\"; try app.cumulus.secrets.configure()", true),
            ("let g = \"public/*\"\ntry app.cumulus.secrets.configure()", true),
            ("let q = \"a\\\"b // c\"\ntry app.cumulus.secrets.configure()", true),
            ("let s = \"\"\"\nx\n\"\"\"\ntry app.cumulus.secrets.configure()", true),
            ("// note\r\ntry app.cumulus.secrets.configure()", true),
            ("let s = \"unterminated \\", false),
        ] as [(String, Bool)])
    func secretsCallIsFoundOnlyInCode(source: String, expected: Bool) {
        #expect(GenerateScaffold.callsSecretsConfigure(source) == expected, "\(source)")
    }

    @Test("the stock configure.swift lacks the call; with g auth's snippet spliced in it has it")
    func stockConfigureCallTable() throws {
        let stock = try GeneratorTestSupport.configureSource()
        #expect(!GenerateScaffold.callsSecretsConfigure(stock))
        let spliced = stock.replacingOccurrences(
            of: "    try app.cumulus.routes(Routes.self)",
            with: AuthGenerator.configureSnippet + "\n    try app.cumulus.routes(Routes.self)")
        #expect(spliced != stock)
        #expect(GenerateScaffold.callsSecretsConfigure(spliced))
    }

    @Test("the command hands the app's own configure.swift and Package.swift to steps")
    func theCommandReadsTheAppsConfigure() throws {
        try GeneratorTestSupport.withApp { app in
            let first = try Self.command(["Widget", "name:string", "--directory", app.path]).report()
            #expect(first.contains("3. In app/config/configure.swift, before"), "\(first)")
            #expect(first.contains("\n4. " + AuthGenerator.secretHint + "\n"), "\(first)")
            #expect(first.contains("5. " + GenerateModel.prepareStep), "\(first)")
            #expect(!first.contains("CumulusTesting"), "\(first)")

            let configureURL = app.appendingPathComponent("app/config/configure.swift")
            let anchor = "    try app.cumulus.routes(Routes.self)"
            let original = try String(contentsOf: configureURL, encoding: .utf8)
            try #require(original.contains(anchor))
            try original.replacingOccurrences(
                of: anchor, with: GenerateScaffold.secretsSnippet + "\n" + anchor
            ).write(to: configureURL, atomically: true, encoding: .utf8)

            let second = try Self.command(["Gizmo", "name:string", "--directory", app.path]).report()
            #expect(!second.contains("SECRET_KEY_BASE"), "\(second)")
            #expect(!second.contains("secrets.configure()"), "\(second)")
            #expect(second.contains("3. " + GenerateModel.prepareStep), "\(second)")
            #expect(!second.contains("CumulusTesting"), "\(second)")
        }
    }

    @Test(
        "g scaffold and g model say to quote a spec ending in ? in zsh",
        arguments: [GenerateScaffold.self, GenerateModel.self] as [ParsableCommand.Type])
    func helpSaysToQuote(command: ParsableCommand.Type) {
        let help = CumulusCLI.helpMessage(for: command, columns: 1000)
        #expect(help.contains("In zsh, quote a spec that ends in ?: 'published_at:datetime?'."), "\(help)")
    }

    @Test("prints the routes group; the secrets, SECRET_KEY_BASE and CumulusTesting steps only when missing")
    func printedSteps() throws {
        let names = try GeneratorNames.model("Post", namespace: "admin")
        let configure = try GeneratorTestSupport.configureSource()
        let fresh = GenerateScaffold.steps(
            names, configure: configure, manifest: try GeneratorTestSupport.manifest(withTesting: true))
        #expect(fresh.count == 6)
        #expect(fresh[0].contains("        Group(before: StartFormToken()) { adminPosts }"))
        #expect(fresh[1] == "In app/config/configure.swift, add Post.self to `app.cumulus.models`.")
        #expect(fresh[2].contains(GenerateScaffold.secretsSnippet))
        #expect(fresh[3] == AuthGenerator.secretHint)
        #expect(fresh[4] == GenerateModel.prepareStep)
        #expect(fresh[5] == GenerateScaffold.signInTestsStep(names))

        let configured = configure.replacingOccurrences(
            of: "    try app.cumulus.routes(Routes.self)",
            with: GenerateScaffold.secretsSnippet + "\n    try app.cumulus.routes(Routes.self)")
        let withSecrets = GenerateScaffold.steps(
            names, configure: configured, manifest: try GeneratorTestSupport.manifest(withTesting: true))
        #expect(withSecrets.count == 4)
        #expect(!withSecrets.contains { $0.contains("secrets.configure()") })
        #expect(!withSecrets.contains(AuthGenerator.secretHint))
        #expect(!withSecrets.contains { $0.contains("SECRET_KEY_BASE") })

        let older = GenerateScaffold.steps(
            names, configure: configured, manifest: try GeneratorTestSupport.manifest(withTesting: false))
        #expect(older.last?.contains(AuthGenerator.testingProductLine) == true)
    }

    @Test("the fields component and Draft name the same fields in order; a textarea's value starts a line")
    func fieldsMatchTheDraft() throws {
        let (names, fields) = try Self.command(["StockItem"] + Self.everyType).parsed()
        let emitter = ScaffoldEmitter(names: names, fields: fields)
        let component = emitter.fieldsComponent()
        let named = component.components(separatedBy: "name=\"").dropFirst().map {
            String($0.prefix { $0 != "\"" })
        }
        let draft = emitter.draft()
        let declared = draft.components(separatedBy: "\n").compactMap { line -> String? in
            guard line.hasPrefix("        var ") else { return nil }
            return String(line.dropFirst(12).prefix { $0 != ":" })
        }
        #expect(named == fields.map(\.name))
        #expect(declared == fields.map(\.name))
        #expect(
            component.contains(
                "<textarea id=\"body\" name=\"body\">\n{ stockItem.body as String }</textarea>"))
    }

    @Test("string and text controls state the spec's type; the item component does not")
    func formControlsStateTheSpecType() throws {
        let (names, fields) = try Self.command(["StockItem"] + Self.everyType).parsed()
        let emitter = ScaffoldEmitter(names: names, fields: fields)
        let component = emitter.fieldsComponent()
        for expected in [
            "value={ stockItem.title as String }", "value={ stockItem.subtitle as String? }",
            "{ stockItem.body as String }</textarea>", "{ stockItem.notes as String? }</textarea>",
            "value={ stockItem.sku as String }",
        ] {
            #expect(component.contains(expected), "\(expected) missing")
        }
        #expect(component.components(separatedBy: " as ").count - 1 == 5)
        #expect(!emitter.itemComponent().contains(" as "))
    }

    @Test("a scaffold without a field is a usage error")
    func noFieldIsAUsageError() {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "scaffold", "Post"])
            Issue.record("a scaffold without fields parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
        }
    }

    @Test("a nested namespace is a usage error")
    func nestedNamespaceIsAUsageError() {
        do {
            _ = try CumulusCLI.parseAsRoot(["g", "scaffold", "Post", "title", "--namespace", "admin/blog"])
            Issue.record("a nested namespace parsed")
        } catch {
            #expect(CumulusCLI.exitCode(for: error) == .validationFailure)
        }
    }

    @Test("generated Swift stays within 110 columns, long names included")
    func lineLength() throws {
        // 30 characters each: the bound docs/plans/issue-213.md sets.
        let longName = String(repeating: "Long", count: 7) + "Ab"
        let longFields = ["a", "b", "c"].map { String(repeating: "x", count: 29) + $0 }
        let longSpecs = [
            longFields[0] + ":string", longFields[1] + ":datetime?", longFields[2] + ":references:unique",
        ]
        #expect(longName.count == 30 && longFields.allSatisfy { $0.count == 30 })
        let sets =
            Self.goldenSets.map(\.1) + [
                [longName] + longSpecs + ["--namespace", "admin"],
                [longName] + Self.everyType + longSpecs,
            ]
        for arguments in sets {
            for file in try Self.files(arguments) where file.path.hasSuffix(".swift") {
                let text = String(decoding: file.contents, as: UTF8.self)
                for line in text.components(separatedBy: "\n") where line.count > 110 {
                    Issue.record("\(arguments[0]) \(file.path): \(line.count) columns:\n\(line)")
                }
            }
        }
    }

    // MARK: Nested build

    @Test(
        "generated scaffold, controller and model build, lint, and their tests pass",
        .enabled(
            if: ProcessInfo.processInfo.environment["CUMULUS_GENERATOR_BUILD"] == "1",
            "set CUMULUS_GENERATOR_BUILD=1 to run the nested build (≈4 min)"
        ),
        .timeLimit(.minutes(30))
    )
    func generatedScaffoldBuildsAndItsTestsPass() async throws {
        let databaseReachable = await TestDatabase.isReachable()
        let generatedDatabase = try GeneratorTestSupport.generatedDatabaseURL(named: "cumulus_generated_213")
        do {
            try await GeneratorTestSupport.withTemporaryDirectory { directory in
                let app = directory.appendingPathComponent("hello")
                let dependency = CumulusDependency.path(
                    AppGenerator.relativePath(from: app, to: GeneratorTestSupport.repoRoot))
                _ = try AppGenerator(destination: app, appName: "hello", cumulusDependency: dependency)
                    .generate()
                _ = try AuthGenerator(app: app).generate(policy: .refuse)

                let model = ["g", "model", "Tag", "name:string:unique"]
                let controller = ["g", "controller", "Admin::Reports", "index", "show", "edit", "about"]
                let stockItems = ["g", "scaffold", "StockItem"] + Self.everyType + ["--namespace", "admin"]
                let gadgets = ["g", "scaffold", "Gadget", "name:string"]
                // Beside the app's own `PagesController.swift`, and a model
                // named like a test local (ADR 0034 decisions 1 and 4).
                let pages = ["g", "scaffold", "Page", "title:string", "--namespace", "admin"]
                for arguments in [model, controller, stockItems, gadgets, pages] {
                    try GeneratorTestSupport.runCommand(arguments + ["--directory", app.path])
                }
                try Self.applyPrintedLines(to: app)

                let lint = try await GeneratorTestSupport.run(
                    [
                        "swift", "format", "lint", "--strict", "--configuration",
                        app.appendingPathComponent(".swift-format").path, "--recursive", "app", "Tests",
                    ], in: app)
                #expect(lint.status == 0, "swift format lint failed:\n\(lint.output)")
                try Self.putStockItemsBehindSignIn(app: app)
                try Self.readARequestLocalInTheLayout(app: app)

                let build = try await GeneratorTestSupport.run(
                    ["swift", "build", "--build-tests", "--package-path", app.path])
                #expect(build.status == 0, "swift build failed:\n\(build.output)")

                if databaseReachable {
                    let test = try await GeneratorTestSupport.run(
                        ["swift", "test", "--skip-build", "--package-path", app.path],
                        environment: ["CUMULUS_TEST_MONGO_URL": generatedDatabase])
                    #expect(test.status == 0, "swift test failed:\n\(test.output)")
                    for suite in [
                        "Admin stock items", "Admin stock item forms", "Gadgets", "Gadget forms",
                        "Admin pages",
                        "Admin page forms", "Auth", "Auth forms",
                    ] {
                        #expect(test.output.contains("Suite \"\(suite)\" passed"), "\(suite) did not pass")
                    }
                    #expect(test.output.contains("Suite \"Admin::Reports controller\" passed"))
                }
                // Last: it leaves the app unbuildable.
                try await Self.skipOverASafeHTMLModelFailsAtTheControl(app: app)
            }
        } catch {
            if databaseReachable { await GeneratorTestSupport.dropDatabase(generatedDatabase) }
            throw error
        }
        if databaseReachable { await GeneratorTestSupport.dropDatabase(generatedDatabase) }
    }

    /// Moves the stock items' routes into the group `g auth` printed and
    /// edits their tests as the scaffold's last step says (#659).
    private static func putStockItemsBehindSignIn(app: URL) throws {
        let names = try GeneratorNames.model("StockItem", namespace: "admin")
        try replace(
            "{ adminRoot }", with: "{\n adminRoot\n \(names.routeStatic)\n }", in: "app/config/routes.swift",
            of: app)
        try replace(
            GenerateScaffold.routesSnippet(names) + "\n", with: "", in: "app/config/routes.swift", of: app)
        try replace(
            ScaffoldEmitter.browserLines.joined(separator: "\n"),
            with: ScaffoldEmitter.signedInBrowserLines.joined(separator: "\n"),
            in: names.testPath(names.testsType), of: app)
    }

    /// Shows a request value in the layout, set by a filter on every route,
    /// and for the form tests in the one place `RenderedPage.swift` names
    /// (#660).
    private static func readARequestLocalInTheLayout(app: URL) throws {
        try Data(
            """
            import CumulusCore
            import Vapor

            extension Current {
                static let siteName = RequestLocal<String>()
            }

            struct SetSiteName: BeforeFilter {
                func before(_ req: Request) async throws { Current.siteName.value = "Hello" }
            }

            """.utf8
        ).write(to: app.appendingPathComponent("app/models/Current+Site.swift"))
        try replace(
            "<main>", with: "<p>{ Current.siteName.value }</p><main>",
            in: "app/views/layouts/application.html", of: app)
        let body = "static var body: some RouteContent {\n"
        try replace(
            body, with: body + "Group(before: SetSiteName()) {\n", in: "app/config/routes.swift", of: app)
        let routes = app.appendingPathComponent("app/config/routes.swift")
        let source = try String(contentsOf: routes, encoding: .utf8)
        try Data((source + "}\n").utf8).write(to: routes)
        try replace(
            "// Current.siteName", with: "Current.siteName", in: SharedTemplateFiles.renderedPagePath, of: app
        )
    }

    /// Replaces the one place `path` has `text`.
    private static func replace(_ text: String, with new: String, in path: String, of app: URL) throws {
        let url = app.appendingPathComponent(path)
        let source = try String(contentsOf: url, encoding: .utf8)
        try #require(source.components(separatedBy: text).count == 2, "\(path) has not one \(text)")
        try Data(source.replacingOccurrences(of: text, with: new).utf8).write(to: url)
    }

    /// `g scaffold --skip` over an existing model whose fields are `SafeHTML`
    /// must fail to compile at the generated textarea (ADR 0036), not write
    /// the markup raw. Runs last in the same app: it leaves it unbuildable.
    private static func skipOverASafeHTMLModelFailsAtTheControl(app: URL) async throws {
        let modelURL = app.appendingPathComponent("app/models/Memo.swift")
        let model = """
            import CumulusData
            import CumulusView
            import Foundation

            @Model("memos")
            struct Memo: Equatable {
                var id: ObjectID
                var title: String
                var body: SafeHTML
                var notes: SafeHTML?
                var createdAt: Date
                var updatedAt: Date
            }

            extension Memo {
                init() {
                    self.init(
                        id: ObjectID(), title: "", body: SafeHTML(trusted: ""), notes: nil,
                        createdAt: Date(), updatedAt: Date())
                }
            }

            """
        try model.write(to: modelURL, atomically: true, encoding: .utf8)
        try GeneratorTestSupport.runCommand(
            [
                "g", "scaffold", "Memo", "title:string", "body:text", "notes:text?", "--namespace", "admin",
                "--skip",
            ]
                + ["--directory", app.path])
        #expect(try String(contentsOf: modelURL, encoding: .utf8) == model, "--skip rewrote the model")

        // The errors ADR 0033 already forces, so the control is all that is left.
        let draftURL = app.appendingPathComponent("app/models/Memo+Draft.swift")
        var draft = try String(contentsOf: draftURL, encoding: .utf8)
        for (from, to) in [
            ("self.body = draft.body", "self.body = SafeHTML(trusted: draft.body)"),
            ("self.notes = draft.notes", "self.notes = draft.notes.map { SafeHTML(trusted: $0) }"),
        ] {
            try #require(draft.contains(from))
            draft = draft.replacingOccurrences(of: from, with: to)
        }
        draft = "import CumulusView\n" + draft
        try draft.write(to: draftURL, atomically: true, encoding: .utf8)

        let fields = try String(
            contentsOf: app.appendingPathComponent("app/views/components/admin/memo_fields.html"),
            encoding: .utf8)
        let fieldLines = fields.components(separatedBy: "\n")
        // Found by prefix, so the line is still located when the cast is missing.
        func line(startingWith text: String) throws -> Int {
            try #require(fieldLines.firstIndex { $0.hasPrefix(text) }) + 1
        }
        let bodyLine = try line(startingWith: "{ memo.body ")
        let notesLine = try line(startingWith: "{ memo.notes ")

        // Not `--build-tests`: the generated tests build `Memo` from Strings.
        let build = try await GeneratorTestSupport.run(["swift", "build", "--package-path", app.path])
        let output = build.output.replacingOccurrences(
            of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
        #expect(
            build.status != 0, "the build succeeded: a SafeHTML field compiled inside the generated textarea")
        let view = "components.admin.memo_fields.html"
        for expected in [
            "\(view):\(bodyLine):", "\(view):\(notesLine):",
            "cannot convert value of type 'SafeHTML' to type 'String' in coercion",
            "cannot convert value of type 'SafeHTML?' to type 'String?' in coercion",
            "buffer.escaped(memo.body as String)", "buffer.escaped(memo.notes as String?)",
        ] {
            #expect(output.contains(expected), "\(expected) missing from:\n\(output)")
        }
        let others = output.components(separatedBy: "\n").filter {
            $0.contains(": error: ") && !$0.hasPrefix("\(view):")
        }
        #expect(others.isEmpty, "other errors:\n\(others.joined(separator: "\n"))")
    }

    /// Adds what every generator in the nested build prints to the app, from
    /// the same strings, at the places the steps name.
    private static func applyPrintedLines(to app: URL) throws {
        func edit(_ path: String, _ change: (String) throws -> String) throws {
            let url = app.appendingPathComponent(path)
            try change(try String(contentsOf: url, encoding: .utf8)).write(
                to: url, atomically: true, encoding: .utf8)
        }
        let stockItems = try GeneratorNames.model("StockItem", namespace: "admin")
        let gadgets = try GeneratorNames.model("Gadget")
        let pages = try GeneratorNames.model("Page", namespace: "admin")
        let reports = try #require(
            try CumulusCLI.parseAsRoot([
                "g", "controller", "Admin::Reports", "index", "show", "edit", "about",
            ])
                as? GenerateController
        ).parsed()
        try edit("app/config/routes.swift") { source in
            let anchor = "        Get(\"up\", HealthController.show)\n"
            try #require(source.contains(anchor))
            let routes = [
                AuthGenerator.routesSnippet, GenerateScaffold.routesSnippet(stockItems),
                GenerateScaffold.routesSnippet(gadgets), GenerateScaffold.routesSnippet(pages),
                GenerateController.routesSnippet(reports),
            ]
            return source.replacingOccurrences(
                of: anchor, with: anchor + routes.joined(separator: "\n") + "\n")
        }
        try edit("app/config/configure.swift") { source in
            let models = "app.cumulus.models = [Note.self]"
            let routes = "    try app.cumulus.routes(Routes.self)\n"
            try #require(source.contains(models))
            try #require(source.contains(routes))
            let added = ["Tag", "StockItem", "Gadget", "Page"].map { "\($0).self" }.joined(separator: ", ")
            let edited =
                source
                .replacingOccurrences(
                    of: models,
                    // Too long for one line, so laid out as swift-format
                    // lays out an array.
                    with:
                        "app.cumulus.models = [\n        Note.self, \(AuthGenerator.modelsLine), \(added),\n    ]"
                )
                .replacingOccurrences(of: routes, with: AuthGenerator.configureSnippet + "\n\n" + routes)
            // `g auth`'s lines include the secrets call, so the scaffold no
            // longer prints its own, nor the SECRET_KEY_BASE step that goes
            // with it (`g auth` printed that one itself).
            let manifest = try String(
                contentsOf: app.appendingPathComponent("Package.swift"), encoding: .utf8)
            #expect(
                !GenerateScaffold.steps(stockItems, configure: edited, manifest: manifest).contains {
                    $0.contains("secrets.configure()")
                })
            #expect(
                !GenerateScaffold.steps(stockItems, configure: edited, manifest: manifest)
                    .contains(AuthGenerator.secretHint))
            return edited
        }
    }

    // MARK: Helpers

    /// The parsed command for the arguments after `g scaffold`.
    private static func command(_ arguments: [String]) throws -> GenerateScaffold {
        try #require(CumulusCLI.parseAsRoot(["g", "scaffold"] + arguments) as? GenerateScaffold)
    }

    /// The files the command plans for the arguments after `g scaffold`.
    private static func files(_ arguments: [String]) throws -> [GeneratedFile] {
        let (names, fields) = try command(arguments).parsed()
        return try GenerateScaffold.files(names, fields: fields)
    }
}
