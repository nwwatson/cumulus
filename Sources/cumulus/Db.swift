import ArgumentParser
import Foundation

/// `cumulus db <command>` — database maintenance for the app in a
/// directory. Rails analogue: `bin/rails db:*`. The work happens inside the
/// app binary (`App db prepare`, `App db migrate`, `App db seed`), which
/// knows the app's models, migrations, seeds and `MONGO_URL`; this command builds the app and runs it.
struct Db: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "db",
        abstract: "Database maintenance for the app in the current directory.",
        subcommands: [Prepare.self, Migrate.self, Seed.self]
    )

    /// `cumulus db prepare [directory] [--check] [--prune] [--force]` —
    /// builds the app and runs `App db prepare`, which runs the pending
    /// migrations in `app.cumulus.migrations` (ADR 0119) and then creates
    /// every index the models in `app.cumulus.models` declare (#106, ADR
    /// 0013 §8). Rails analogue: `bin/rails db:prepare`. Idempotent; no
    /// index is dropped without `--prune` or `--force`.
    struct Prepare: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: """
                Run pending migrations, then create the indexes the app's models declare. Drops no index \
                by default.
                """,
            discussion: """
                Run plain `db prepare` at every deploy, before the server: it finishes each migration once, \
                and while two app versions share the database it only adds indexes. --prune and --force are for a person at a terminal, never for a startup script.
                """
        )

        /// The app's root, resolved as `cumulus dev` resolves it.
        @Argument(help: "Application directory; defaults to the current directory.")
        var directory: String = "."

        @Flag(help: "Report what would change and exit 1 if anything would; write nothing.")
        var check = false

        @Flag(
            help: """
                Drop indexes no registered model declares. Run it by hand, only after the previous app \
                version is fully drained — a running old version may still be using the index.
                """)
        var prune = false

        @Flag(
            help: """
                Drop and rebuild each conflicting index. Data-affecting: queries can lose the index during \
                the swap. The declared index is built first under a temporary name, cumulus_prepare_<name>, \
                so a rebuild the data refuses stops before any conflicting index is dropped. A sparse or \
                text index cannot be checked that way: it is dropped first, and put back if the rebuild is \
                refused. --check cannot foresee a refusal.
                """)
        var force = false

        func run() throws {
            try Db.buildAndRun(
                directory, arguments: Self.appArguments(check: check, prune: prune, force: force))
        }

        /// What `cumulus db prepare` passes to `App`: the subcommand and
        /// exactly the flags given, nothing added.
        static func appArguments(check: Bool, prune: Bool, force: Bool) -> [String] {
            ["db", "prepare"] + (check ? ["--check"] : []) + (prune ? ["--prune"] : [])
                + (force ? ["--force"] : [])
        }
    }

    /// `cumulus db migrate [directory] [--check]` — builds the app and runs
    /// `App db migrate`, which runs the pending migrations in
    /// `app.cumulus.migrations`, in order, and creates no index (ADR 0119).
    /// Rails analogue: `bin/rails db:migrate`.
    struct Migrate: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Run the app's pending migrations. Creates no index.",
            discussion: """
                `db prepare` runs them too, before it creates indexes. Use this for a slow migration, by \
                hand and before the deploy, so that the new server does not wait for it.
                """
        )

        /// The app's root, resolved as `cumulus dev` resolves it.
        @Argument(help: "Application directory; defaults to the current directory.")
        var directory: String = "."

        @Flag(help: "List the pending migrations and exit 1 if there are any; write nothing.")
        var check = false

        func run() throws {
            try Db.buildAndRun(directory, arguments: Self.appArguments(check: check))
        }

        /// What `cumulus db migrate` passes to `App`: the subcommand and
        /// exactly the flag given, nothing added.
        static func appArguments(check: Bool) -> [String] {
            ["db", "migrate"] + (check ? ["--check"] : [])
        }
    }

    /// `cumulus db seed [directory] [--allow-production]` — builds the app
    /// and runs `App db seed`, which runs the function in
    /// `app.cumulus.seeds` and prints one count per registered collection
    /// (ADR 0025). Rails analogue: `bin/rails db:seed`. Find-or-insert, so
    /// a second run changes nothing; refused in production unless
    /// `--allow-production` is given.
    struct Seed: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Write the app's development data set. Running it twice changes nothing.",
            discussion: """
                Refused in production unless --allow-production is given: seeds are development data. \
                Creates no indexes; run `db prepare` first.
                """
        )

        /// The app's root, resolved as `cumulus dev` resolves it.
        @Argument(help: "Application directory; defaults to the current directory.")
        var directory: String = "."

        @Flag(help: "Seed even when the environment is production. Refused in production by default.")
        var allowProduction = false

        func run() throws {
            try Db.buildAndRun(directory, arguments: Self.appArguments(allowProduction: allowProduction))
        }

        /// What `cumulus db seed` passes to `App`: the subcommand and
        /// exactly the flag given, nothing added.
        static func appArguments(allowProduction: Bool) -> [String] {
            ["db", "seed"] + (allowProduction ? ["--allow-production"] : [])
        }
    }

    /// Builds the app in `directory` and runs its binary with `arguments`
    /// there, stdio inherited; the app's exit status becomes this
    /// command's.
    private static func buildAndRun(_ directory: String, arguments: [String]) throws {
        let app = try Dev.applicationDirectory(directory)
        let builder = Builder(app: app)
        // swiftc's output has already reached the terminal.
        guard try builder.build().succeeded else { throw ExitCode.failure }
        let binary = try builder.binaryPath()

        let process = Process()
        process.executableURL = binary
        process.arguments = arguments
        process.currentDirectoryURL = app
        let status = try runToCompletion(process)
        if process.terminationReason == .uncaughtSignal { throw ExitCode.failure }
        if status != 0 { throw ExitCode(status) }
    }
}
