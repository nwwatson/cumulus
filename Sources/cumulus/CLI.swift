import ArgumentParser

@main
struct CumulusCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cumulus",
        abstract: "Cumulus — a Rails-style full-stack framework on Vapor.",
        version: "0.0.1",
        subcommands: [New.self, Generate.self, Dev.self, Db.self, Routes.self]
    )
}

/// `cumulus generate <generator>` (alias `g`). Rails analogue:
/// `bin/rails generate`. Each generator is a subcommand; any other name
/// reaches ``GenerateUnknown``, which refuses it. A bare `cumulus g` prints
/// this command's help, listing the generators, and exits 0, as
/// `bin/rails generate` with no name lists them.
struct Generate: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate",
        abstract: "Generate models, controllers, scaffolds, jobs, mailers, migrations.",
        subcommands: [
            GenerateAuth.self, GenerateModel.self, GenerateController.self, GenerateScaffold.self,
            GenerateJob.self, GenerateMailer.self, GenerateMigration.self, GenerateUnknown.self,
        ],
        defaultSubcommand: GenerateUnknown.self,
        aliases: ["g"]
    )
}

/// The hidden default subcommand of ``Generate``: a name that is no
/// generator (`cumulus g helper Dates`, `cumulus g modle`) is an error
/// listing the generators. With no name, as from a bare `cumulus g`,
/// it asks for ``Generate``'s help instead, so its own name never shows.
struct GenerateUnknown: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "unknown",
        abstract: "Refuses a name that is no generator.",
        shouldDisplay: false
    )

    @Argument(help: "Generator name.")
    var generator: String?

    @Argument(parsing: .remaining, help: "Generator arguments.")
    var arguments: [String] = []

    func validate() throws {
        guard let generator else { throw CleanExit.helpRequest(Generate.self) }
        let names = Generate.configuration.subcommands
            .filter { $0.configuration.shouldDisplay }
            .compactMap { $0.configuration.commandName }
        // Not a `ValidationError`: its message ends with this hidden
        // command's own name and help.
        throw UnknownGenerator(name: generator, generators: names)
    }
}

/// A name `cumulus g` has no generator for.
struct UnknownGenerator: Error, Equatable, CustomStringConvertible {
    let name: String
    let generators: [String]

    var description: String {
        "there is no '\(name)' generator; the generators are \(generators.joined(separator: ", ")) "
            + "(see `cumulus g --help`)"
    }
}
