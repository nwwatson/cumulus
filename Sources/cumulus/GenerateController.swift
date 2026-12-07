import ArgumentParser
import Foundation

/// `cumulus g controller <Name> <actions…>`: a read-only controller, its
/// routes file, one page per action and a test file (ADR 0033), then the
/// routes to list in `Routes.body`. `Admin::Reports` and `admin/reports`
/// are both accepted; a namespaced controller also gets the namespace enum
/// (`identical` after `g auth`).
///
/// Rails analogue: `bin/rails generate controller Admin::Reports index
/// about`. The divergences: nothing existing is edited, so the routes are
/// printed (ADR 0029 decision 5); and `create`, `update` and `destroy` are
/// refused, since a write action needs a form and a `Draft` — use
/// `cumulus g scaffold`.
struct GenerateController: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "controller",
        abstract: "Generate a read-only controller, its routes, pages and tests."
    )

    @Argument(help: "The controller's name, plural, with at most one namespace: Reports, Admin::Reports.")
    var name: String

    @Argument(help: "The actions: index, new, show, edit, or any other name for a GET page.")
    var actions: [String] = []

    @Option(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    @OptionGroup var write: WriteOptions

    /// Rails' write actions, which need a form and a `Draft`.
    static let writeActions: Set<String> = ["create", "update", "destroy"]

    func validate() throws {
        _ = try write.policy()
        _ = try parsed()
    }

    func run() throws {
        let app = try Dev.applicationDirectory(directory)
        let emitter = try parsed()
        let outcomes = try GeneratedFileWriter(app: app).write(
            try Self.files(emitter), policy: write.policy())
        print(GeneratedFileWriter.report(outcomes, steps: Self.steps(emitter)), terminator: "")
    }

    /// The emitter for the names and actions, or a usage error.
    func parsed() throws -> ControllerEmitter {
        let names: GeneratorNames
        do {
            names = try GeneratorNames.controller(name)
        } catch {
            throw ValidationError(error.description)
        }
        guard !actions.isEmpty else {
            throw ValidationError("name at least one action, such as index")
        }
        var seen: Set<String> = []
        for action in actions {
            if Self.writeActions.contains(action) {
                throw ValidationError(
                    "'\(action)' is a write action, which needs a form and a Draft: that is "
                        + "`cumulus g scaffold`'s job")
            }
            guard let first = action.first, first.isASCII, first.isLowercase,
                action.allSatisfy(GeneratorNames.isIdentifierCharacter), !FieldSpec.keywords.contains(action)
            else {
                throw ValidationError("'\(action)' is not an action name: use a lower-case Swift identifier")
            }
            guard seen.insert(action).inserted else { throw ValidationError("'\(action)' is named twice") }
        }
        return ControllerEmitter(names: names, actions: actions)
    }

    /// Every file: the namespace enum, the controller, the routes file, one
    /// page per action, the test file.
    static func files(_ emitter: ControllerEmitter) throws -> [GeneratedFile] {
        let names = emitter.names
        var files: [GeneratedFile] = []
        if let namespaceEnum = try SharedTemplateFiles.namespaceEnum(names) { files.append(namespaceEnum) }
        files += [
            GeneratedFile(path: names.controllerPath, text: emitter.controller()),
            GeneratedFile(path: names.routesPath, text: emitter.routes()),
        ]
        files += emitter.actions.map { GeneratedFile(path: names.pagePath($0), text: emitter.page($0)) }
        files.append(GeneratedFile(path: names.testPath(names.controllerTestsType), text: emitter.tests()))
        return files
    }

    /// What to list in `Routes.body`, one static per line, indented for it.
    static func routesSnippet(_ emitter: ControllerEmitter) -> String {
        emitter.routeStatics.map { "        \($0)" }.joined(separator: "\n")
    }

    /// The one step: the routes to list in `Routes.body`, so the generated
    /// test reaches them.
    static func steps(_ emitter: ControllerEmitter) -> [String] {
        ["In app/config/routes.swift, add inside `body`:\n\n" + routesSnippet(emitter)]
    }
}
