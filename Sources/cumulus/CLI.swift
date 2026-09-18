import ArgumentParser

@main
struct CumulusCLI: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "cumulus",
        abstract: "Cumulus — a Rails-style full-stack framework on Vapor.",
        version: "0.0.1",
        subcommands: [New.self, Generate.self, Dev.self, Routes.self]
    )
}

struct Generate: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "generate",
        abstract: "Generate models, controllers, scaffolds, jobs, mailers, migrations.",
        aliases: ["g"]
    )

    @Argument(help: "Generator name (model, controller, scaffold, job, mailer, migration).")
    var generator: String

    @Argument(parsing: .remaining, help: "Generator arguments.")
    var arguments: [String] = []

    func run() throws {
        print("`cumulus generate \(generator)` lands with its milestone — see docs/PRD.md §4.6.")
    }
}

struct Dev: ParsableCommand {
    static let configuration = CommandConfiguration(
        abstract: "Run the dev server, Tailwind watcher, and job worker.")

    func run() throws {
        print("`cumulus dev` lands in M0/M1 — see docs/PRD.md §4.6.")
    }
}

struct Routes: ParsableCommand {
    static let configuration = CommandConfiguration(abstract: "Print the application's route table.")

    func run() throws {
        print("`cumulus routes` lands in M1 — see docs/PRD.md §4.3.")
    }
}
