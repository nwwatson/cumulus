import ArgumentParser
import Foundation

/// `cumulus g scaffold <Name> <field specs…> [--namespace <ns>]`: the model,
/// `Draft`, a controller with Rails' seven actions, its routes file, four
/// pages, the item and fields components, the error box and two test files
/// (ADR 0033), then the lines to add by hand.
///
/// Rails analogue: `bin/rails generate scaffold Post title:string`. The
/// divergences: nothing existing is edited — the routes entry, the model
/// registration and the secrets call are printed (ADR 0029 decision 5); the
/// permitted fields are a `Draft` struct (ADR 0027); the forms are plain
/// HTML with round-trip tests (ADR 0028); and a file that exists with other
/// bytes refuses the run unless `--skip` or `--force` says what to do.
struct GenerateScaffold: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "scaffold",
        abstract: "Generate a model, its controller, routes, views and tests.",
        discussion: """
            Field specs are name[:type[?]][:modifier]. Types: \
            \(FieldType.accepted.joined(separator: ", ")) (default string); ? makes the field \
            optional. Modifiers: unique, index. In zsh, quote a spec that ends in ?: \
            'published_at:datetime?'.
            """
    )

    @Argument(help: "The model's name, singular: Post, post or blog_post.")
    var name: String

    @Argument(help: "Field specs: name[:type[?]][:modifier].")
    var fields: [String] = []

    @Option(help: "A single-segment namespace for the controller, routes and views, such as admin.")
    var namespace: String?

    @Option(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    @Flag(help: "Keep a model name that looks plural.")
    var forcePlural = false

    @OptionGroup var write: WriteOptions

    func validate() throws {
        _ = try write.policy()
        _ = try parsed()
    }

    func run() throws {
        print(try report(), terminator: "")
    }

    /// Writes the files and returns the text `run()` prints: the status
    /// lines, then the steps for what the app's own `configure.swift` and
    /// `Package.swift` lack.
    func report() throws -> String {
        let app = try Dev.applicationDirectory(directory)
        let (names, specs) = try parsed()
        let outcomes = try GeneratedFileWriter(app: app).write(
            Self.files(names, fields: specs), policy: write.policy())
        let configure =
            (try? String(
                contentsOf: app.appendingPathComponent("app/config/configure.swift"), encoding: .utf8))
            ?? ""
        let manifest =
            (try? String(contentsOf: app.appendingPathComponent("Package.swift"), encoding: .utf8)) ?? ""
        let steps = Self.steps(names, configure: configure, manifest: manifest)
        return GeneratedFileWriter.report(outcomes, steps: steps)
    }

    /// The names and fields, or a usage error naming what is wrong. A
    /// scaffold needs at least one field.
    func parsed() throws -> (GeneratorNames, [FieldSpec]) {
        do {
            let names = try GeneratorNames.model(name, namespace: namespace, forcePlural: forcePlural)
            let specs = try FieldSpec.parse(all: fields)
            guard !specs.isEmpty else {
                throw ValidationError("a scaffold needs at least one field spec, such as title:string")
            }
            return (names, specs)
        } catch let error as GeneratorNameError {
            throw ValidationError(error.description)
        } catch let error as FieldSpecError {
            throw ValidationError(error.description)
        }
    }

    /// Every file, in ADR 0033's table order.
    static func files(_ names: GeneratorNames, fields: [FieldSpec]) throws -> [GeneratedFile] {
        let emitter = ScaffoldEmitter(names: names, fields: fields)
        var files = GenerateModel.files(names, fields: fields)
        files.append(GeneratedFile(path: names.draftPath, text: emitter.draft()))
        if let namespaceEnum = try SharedTemplateFiles.namespaceEnum(names) { files.append(namespaceEnum) }
        files += [
            GeneratedFile(path: names.controllerPath, text: emitter.controller()),
            GeneratedFile(path: names.routesPath, text: emitter.routes()),
            GeneratedFile(path: names.pagePath("index"), text: emitter.indexPage()),
            GeneratedFile(path: names.pagePath("show"), text: emitter.showPage()),
            GeneratedFile(path: names.pagePath("new"), text: emitter.newPage()),
            GeneratedFile(path: names.pagePath("edit"), text: emitter.editPage()),
            GeneratedFile(path: "app/views/" + names.itemComponentViewPath, text: emitter.itemComponent()),
            GeneratedFile(
                path: "app/views/" + names.fieldsComponentViewPath, text: emitter.fieldsComponent()),
            GeneratedFile(
                path: SharedTemplateFiles.formErrorsPath, contents: try SharedTemplateFiles.formErrors()),
            try SharedTemplateFiles.renderedPage(),
            GeneratedFile(path: names.testPath(names.testsType), text: emitter.requestTests()),
            GeneratedFile(path: names.testPath(names.formTestsType), text: emitter.formTests()),
        ]
        return files
    }

    // MARK: Printed steps

    /// What to list in `Routes.body`, indented for it: the routes inside the
    /// group that starts the form token.
    static func routesSnippet(_ names: GeneratorNames) -> String {
        "        Group(before: StartFormToken()) { \(names.routeStatic) }"
    }

    /// How the request tests sign in once the routes require it (#659).
    static func signInTestsStep(_ names: GeneratorNames) -> String {
        "Only if you put `\(names.routeStatic)` behind sign-in: in \(names.testPath(names.testsType)), at the "
            + "end of\n   `withCleanApp`, replace\n\n"
            + ScaffoldEmitter.browserLines.joined(separator: "\n")
            + "\n\n   with these, which call the helper `cumulus g auth` wrote:\n\n"
            + ScaffoldEmitter.signedInBrowserLines.joined(separator: "\n")
    }

    /// The secrets call `configure` needs before the routes: a non-GET route
    /// needs signed cookies (ADR 0029 decision 1).
    static let secretsSnippet = "    try app.cumulus.secrets.configure()"

    /// The steps printed after the status lines (ADR 0033): the routes
    /// entry, the model registration, the secrets call and the
    /// `SECRET_KEY_BASE` step (`AuthGenerator.secretHint`, the text `g auth`
    /// prints) only when `configure` does not call `secrets.configure()` in
    /// code (comments and string literals do not count; see
    /// ``callsSecretsConfigure(_:)``), `db prepare`, and the CumulusTesting
    /// product only when `manifest` lacks it.
    static func steps(_ names: GeneratorNames, configure: String, manifest: String) -> [String] {
        var steps = [
            "In app/config/routes.swift, add inside `body` (or put `\(names.routeStatic)` in\n"
                + "   the `RequireAuthentication` group from `cumulus g auth`, to require sign-in):\n\n"
                + routesSnippet(names),
            GenerateModel.modelsStep(names),
        ]
        if !callsSecretsConfigure(configure) {
            steps.append(
                "In app/config/configure.swift, before `try app.cumulus.routes(Routes.self)`, add:\n\n"
                    + secretsSnippet)
            steps.append(AuthGenerator.secretHint)
        }
        steps.append(GenerateModel.prepareStep)
        steps.append(signInTestsStep(names))
        if !manifest.contains("CumulusTesting") {
            steps.append(
                "In Package.swift, add to the AppTests target's dependencies:\n\n"
                    + AuthGenerator.testingProductLine)
        }
        return steps
    }

    /// Whether `configure` calls `secrets.configure()` in code. Comments and
    /// string literals do not count (see ``swiftCode(_:)``). Still blind to a
    /// call split across lines or made from another file.
    static func callsSecretsConfigure(_ configure: String) -> Bool {
        swiftCode(configure).contains("secrets.configure()")
    }

    /// `source` with comments and string-literal contents removed. One pass
    /// over the unicode scalars (`\r\n` is one `Character`, so not over
    /// characters):
    ///
    /// - a line comment is dropped up to its newline, which is kept;
    /// - a block comment is dropped, nesting as Swift's do, and leaves one
    ///   space so the text either side does not join;
    /// - a string drops its contents and keeps its two `"` (a `\` skips the
    ///   next scalar), so a `//` or `/*` inside one hides nothing;
    /// - everything else is kept.
    ///
    /// Not a Swift lexer (the CLI must not link swift-syntax, ADR 0013). It
    /// can misread a raw string whose body ends in a backslash, a lone `"`
    /// inside a `"""` string and a bare regex literal holding `"` or `//`;
    /// none is likely in `configure.swift`.
    static func swiftCode(_ source: String) -> String {
        var code = String.UnicodeScalarView()
        var depth = 0
        var inLineComment = false
        var inString = false
        var scalars = source.unicodeScalars[...]
        while let scalar = scalars.popFirst() {
            let next = scalars.first
            if inLineComment {
                if scalar == "\n" || scalar == "\r" {
                    inLineComment = false
                    code.append(scalar)
                }
            } else if depth > 0 {
                if scalar == "/", next == "*" {
                    scalars.removeFirst()
                    depth += 1
                } else if scalar == "*", next == "/" {
                    scalars.removeFirst()
                    depth -= 1
                    if depth == 0 { code.append(" ") }
                }
            } else if inString {
                if scalar == "\\" {
                    _ = scalars.popFirst()  // a `\` at the end of input skips nothing
                } else if scalar == "\"" {
                    inString = false
                    code.append(scalar)
                }
            } else if scalar == "\"" {
                inString = true
                code.append(scalar)
            } else if scalar == "/", next == "/" {
                scalars.removeFirst()
                inLineComment = true
            } else if scalar == "/", next == "*" {
                scalars.removeFirst()
                depth = 1
            } else {
                code.append(scalar)
            }
        }
        return String(code)
    }
}
