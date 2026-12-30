import ArgumentParser
import Foundation

/// `cumulus g migration <Name>`: writes `app/migrations/<Name>.swift` (ADR
/// 0119), then prints the line that lists it in `app.cumulus.migrations`.
///
/// Rails analogue: `bin/rails generate migration AddSlugs`. The divergences:
/// no fields, since a migration changes documents and not a table; no
/// timestamp, since the list is the order; and nothing existing is edited,
/// so the registration is printed (ADR 0029 decision 5).
struct GenerateMigration: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "migration",
        abstract: "Generate a migration, which changes stored documents once per database.",
        discussion: """
            A new optional field, or one with a default, needs no migration, and an index is declared in \
            its model. The migration is listed in app.cumulus.migrations by hand; the step is printed.
            """
    )

    @Argument(help: "The migration's name: AddSlugs or add_slugs.")
    var name: String

    @Option(help: "Application directory; defaults to the current directory.")
    var directory: String = "."

    @OptionGroup var write: WriteOptions

    func validate() throws {
        _ = try write.policy()
        _ = try type()
    }

    func run() throws {
        let app = try Dev.applicationDirectory(directory)
        let type = try type()
        let outcomes = try GeneratedFileWriter(app: app).write(Self.files(type), policy: write.policy())
        print(GeneratedFileWriter.report(outcomes, steps: Self.steps(type)), terminator: "")
    }

    /// The migration's type, or a usage error naming what is wrong.
    func type() throws -> String {
        do {
            return try GeneratorNames.migrationType(name)
        } catch {
            throw ValidationError(error.description)
        }
    }

    /// The one file `g migration` writes.
    static func files(_ type: String) -> [GeneratedFile] {
        [GeneratedFile(path: MigrationEmitter.path(type), text: MigrationEmitter.migration(type))]
    }

    /// The steps, in order: an empty migration that runs is recorded as
    /// finished, so it is written before it is listed.
    static func steps(_ type: String) -> [String] {
        [
            "Write the change in \(MigrationEmitter.path(type)), before the next step: a migration runs once.",
            "In app/config/configure.swift, add \(type).self at the end of `app.cumulus.migrations`. An app "
                + "that lists no migrations yet adds this line to `configure(_:)`:\n\n        "
                + migrationsLine(type),
            "Run it: swift run App db prepare",
        ]
    }

    /// The line that lists `type` in a fresh app's `configure(_:)`.
    static func migrationsLine(_ type: String) -> String { "app.cumulus.migrations = [\(type).self]" }
}
