import ArgumentParser
import Foundation

/// `cumulus db <command>` — database maintenance for the app in a
/// directory. Rails analogue: `bin/rails db:*`. The work happens inside the
/// app binary (`App db prepare`), which knows the app's models and its
/// `MONGO_URL`; this command builds the app and runs it.
struct Db: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "db",
        abstract: "Database maintenance for the app in the current directory.",
        subcommands: [Prepare.self]
    )

    /// `cumulus db prepare [directory] [--check] [--prune] [--force]` —
    /// builds the app and runs `App db prepare`, which creates every index
    /// the models in `app.cumulus.models` declare (#106, ADR 0013 §8).
    /// Rails analogue: `bin/rails db:prepare`, restricted to indexes.
    /// Idempotent and safe at every deploy; nothing is dropped without
    /// `--prune` or `--force`.
    struct Prepare: ParsableCommand {
        static let configuration = CommandConfiguration(
            abstract: "Create the indexes the app's models declare. Idempotent; drops nothing by default.",
            discussion: """
                Run plain `db prepare` at every deploy: while two app versions share the database it only \
                adds indexes. --prune and --force are for a person at a terminal, never for a startup script.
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
                Drop and rebuild each conflicting index. Data-affecting: queries lose the index while it \
                rebuilds, and a unique index stops enforcing uniqueness until the rebuild completes.
                """)
        var force = false

        func run() throws {
            let app = try Dev.applicationDirectory(directory)
            let builder = Builder(app: app)
            // swiftc's output has already reached the terminal.
            guard try builder.build().succeeded else { throw ExitCode.failure }
            let binary = try builder.binaryPath()

            let process = Process()
            process.executableURL = binary
            process.arguments = Self.appArguments(check: check, prune: prune, force: force)
            process.currentDirectoryURL = app
            let status = try runToCompletion(process)
            if process.terminationReason == .uncaughtSignal { throw ExitCode.failure }
            if status != 0 { throw ExitCode(status) }
        }

        /// What `cumulus db prepare` passes to `App`: the subcommand and
        /// exactly the flags given, nothing added.
        static func appArguments(check: Bool, prune: Bool, force: Bool) -> [String] {
            ["db", "prepare"] + (check ? ["--check"] : []) + (prune ? ["--prune"] : [])
                + (force ? ["--force"] : [])
        }
    }
}
