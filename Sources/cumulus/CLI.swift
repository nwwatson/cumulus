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
/// generator yet reaches ``GeneratePending``.
struct Generate: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate",
        abstract: "Generate models, controllers, scaffolds, jobs, mailers, migrations.",
        subcommands: [GenerateAuth.self, GeneratePending.self],
        defaultSubcommand: GeneratePending.self,
        aliases: ["g"]
    )
}

/// The generators that have not landed yet (`model`, `controller`,
/// `scaffold`, …): prints which milestone brings them. Hidden, and the
/// default subcommand of ``Generate``, so `cumulus g model Post` reaches it.
struct GeneratePending: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "pending",
        abstract: "Generators that land with their milestone.",
        shouldDisplay: false
    )

    @Argument(help: "Generator name (model, controller, scaffold, job, mailer, migration).")
    var generator: String

    @Argument(parsing: .remaining, help: "Generator arguments.")
    var arguments: [String] = []

    func run() throws {
        print("`cumulus generate \(generator)` lands with its milestone — see docs/PRD.md §4.6.")
    }
}
