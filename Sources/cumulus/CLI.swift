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
/// `bin/rails generate`. Each generator is a subcommand; a name with no
/// generator yet reaches ``GeneratePending``. A bare `cumulus g` prints
/// this command's help, listing the generators, and exits 0, as
/// `bin/rails generate` with no name lists them.
struct Generate: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate",
        abstract: "Generate models, controllers, scaffolds, jobs, mailers, migrations.",
        subcommands: [
            GenerateAuth.self, GenerateModel.self, GenerateController.self, GenerateScaffold.self,
            GenerateJob.self, GenerateMailer.self, GeneratePending.self,
        ],
        defaultSubcommand: GeneratePending.self,
        aliases: ["g"]
    )
}

/// The generator that has not landed yet (`migration`): prints which
/// milestone brings it. Hidden, and the default subcommand of ``Generate``,
/// so `cumulus g migration AddIndex` reaches it.
/// With no generator name, as from a bare `cumulus g`, it asks for
/// ``Generate``'s help instead, so its own hidden name never shows.
struct GeneratePending: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pending",
        abstract: "Generators that land with their milestone.",
        shouldDisplay: false
    )

    @Argument(help: "Generator name (migration).")
    var generator: String?

    @Argument(parsing: .remaining, help: "Generator arguments.")
    var arguments: [String] = []

    func validate() throws {
        guard generator != nil else { throw CleanExit.helpRequest(Generate.self) }
    }

    func run() throws {
        guard let generator else { throw CleanExit.helpRequest(Generate.self) }
        print("`cumulus generate \(generator)` lands with its milestone — see docs/PRD.md §4.6.")
    }
}
