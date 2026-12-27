import ArgumentParser
import Foundation

/// `cumulus g model <Name> [field specs…]`: writes `app/models/<Name>.swift`
/// (ADR 0033), then prints the `app.cumulus.models` and `db prepare` steps
/// when the model has an index.
///
/// Rails analogue: `bin/rails generate model Post title:string`. The
/// divergences: no migration (the store is schemaless; ADR 0026 defaults
/// cover new fields), no model test (an empty one proves nothing), `?` for
/// an optional field, and nothing existing is edited (ADR 0029 decision 5).
struct GenerateModel: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "model",
        abstract: "Generate a model.",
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
        let app = try Dev.applicationDirectory(directory)
        let (names, specs) = try parsed()
        let outcomes = try GeneratedFileWriter(app: app).write(
            Self.files(names, fields: specs), policy: write.policy())
        print(GeneratedFileWriter.report(outcomes, steps: Self.steps(names, fields: specs)), terminator: "")
    }

    /// The names and fields, or a usage error naming what is wrong.
    func parsed() throws -> (GeneratorNames, [FieldSpec]) {
        do {
            return (
                try GeneratorNames.model(name, forcePlural: forcePlural), try FieldSpec.parse(all: fields)
            )
        } catch let error as GeneratorNameError {
            throw ValidationError(error.description)
        } catch let error as FieldSpecError {
            throw ValidationError(error.description)
        }
    }

    /// The one file `g model` writes.
    static func files(_ names: GeneratorNames, fields: [FieldSpec]) -> [GeneratedFile] {
        [GeneratedFile(path: names.modelPath, text: ModelEmitter.model(names, fields: fields))]
    }

    /// The steps printed after the status lines: registering the model and
    /// creating its indexes, only when it has an index.
    static func steps(_ names: GeneratorNames, fields: [FieldSpec]) -> [String] {
        guard !ModelEmitter.indexes(fields).isEmpty else { return [] }
        return [modelsStep(names), prepareStep]
    }

    /// The `app.cumulus.models` step `g model` and `g scaffold` print.
    static func modelsStep(_ names: GeneratorNames) -> String {
        "In app/config/configure.swift, add \(names.singular).self to `app.cumulus.models`."
    }

    /// The `db prepare` step.
    static let prepareStep = "Create the indexes: swift run App db prepare"
}
