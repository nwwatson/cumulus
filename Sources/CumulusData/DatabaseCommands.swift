import CumulusCore
import Foundation
import Vapor

/// `App db <command>` — database maintenance inside the app binary,
/// registered by `app.cumulus.database.connect(…)` (#106). `cumulus db
/// prepare` and `cumulus db seed` build the app and run `App db prepare` /
/// `App db seed`.
struct DatabaseCommandGroup: AsyncCommandGroup {
    var commands: [String: any AnyAsyncCommand] {
        ["prepare": DatabasePrepareCommand(), "seed": DatabaseSeedCommand()]
    }

    var help: String { "Database maintenance" }
}

/// `App db prepare [--check] [--prune] [--force]` — creates every index the
/// models in `app.cumulus.models` declare and the database lacks, together
/// with the indexes of the collections the framework owns (`cumulus_jobs`,
/// ADR 0040 §3, once `app.cumulus.queue.jobs` is set). Rails
/// analogue: `bin/rails db:prepare`, restricted to indexes (ADR 0013 §8):
/// idempotent, safe at every deploy, never drops without a flag.
/// `--force` proves each rebuild before dropping, where the server allows
/// it, and puts a dropped index back when its rebuild is refused (#258;
/// `docs/cli/db-prepare-output.md`).
struct DatabasePrepareCommand: AsyncCommand {
    /// `--prune`'s help — the zero-downtime rule: the old and new app
    /// versions share the database during a deploy, so an index only the
    /// old version declares may still be serving it.
    static let pruneHelp =
        "Drop indexes no registered model declares. Run it by hand, only after the previous app version "
        + "is fully drained — a running old version may still be using the index."

    /// `--force`'s help — the data-affecting flag, and how a rebuild the
    /// data refuses ends (#258). `Db.Prepare`'s `--force` in the CLI carries
    /// the same text.
    static let forceHelp =
        "Drop and rebuild each conflicting index. Data-affecting: queries can lose the index during the "
        + "swap. The declared index is built first under a temporary name, cumulus_prepare_<name>, so a "
        + "rebuild the data refuses stops before any conflicting index is dropped. A sparse or text index "
        + "cannot be checked that way: it is dropped first, and put back if the rebuild is refused. "
        + "--check cannot foresee a refusal."

    struct Signature: CommandSignature {
        @Flag(name: "check", help: "Report what would change and exit 1 if anything would; write nothing.")
        var check: Bool

        @Flag(name: "prune", help: DatabasePrepareCommand.pruneHelp)
        var prune: Bool

        @Flag(name: "force", help: DatabasePrepareCommand.forceHelp)
        var force: Bool

        init() {}
    }

    var help: String {
        "Create the indexes the models in app.cumulus.models (and the framework's own collections, such as "
            + "cumulus_jobs) declare. Idempotent; drops nothing without --prune or --force."
    }

    func run(using context: CommandContext, signature: Signature) async throws {
        // Every non-zero outcome ends in `exit(_:)` rather than a thrown
        // error. The generated `Entrypoint.main` catches an error from
        // `app.execute()` and exits 1 (#324), but that collapses every
        // failure to one status, and `--check` reports its own
        // (`IndexReport.exitStatus`). Apps generated before #324 rethrow
        // instead, and Swift traps on an error escaping `main` ("Fatal
        // error: Error raised at top level", SIGTRAP: exit 133 on macOS,
        // 132 on Linux), a backtrace with an unreadable status. The pool is
        // closed first; nothing else in a `db prepare` process (no server
        // was started) needs `asyncShutdown`. Success returns normally and
        // `Entrypoint` shuts the app down and exits 0.
        guard let db = context.application.cumulus.database.current else {
            context.console.error(
                "db prepare needs a database: call app.cumulus.database.connect() in configure(_:)")
            exit(1)
        }
        let options = IndexPrepareOptions(
            check: signature.check, prune: signature.prune, force: signature.force)
        let report: IndexReport
        do {
            report = try await IndexPreparer.prepare(
                models: context.application.cumulus.models + context.application.cumulus.frameworkModels,
                on: db, options: options)
        } catch {
            context.console.error("error: \(error)")
            await db.close()
            exit(1)
        }
        for line in report.lines(check: options.check) {
            context.console.print(line)
        }
        let status = report.exitStatus(check: options.check)
        if status != 0 {
            await db.close()
            exit(status)
        }
    }
}

/// `App db seed [--allow-production]` — runs the function in
/// `app.cumulus.seeds`, then prints one count per registered collection.
/// Rails analogue: `bin/rails db:seed`, with a guard Rails lacks: a
/// production environment is refused unless `--allow-production` is given
/// (ADR 0025 §3). Creates no indexes — run `db prepare` first.
struct DatabaseSeedCommand: AsyncCommand {
    struct Signature: CommandSignature {
        @Flag(
            name: "allow-production",
            help:
                "Seed even when the environment is production. Seeds are development data; refused by default."
        )
        var allowProduction: Bool

        init() {}
    }

    var help: String {
        "Write the development data set in app.cumulus.seeds. Find-or-insert: running it twice changes "
            + "nothing. Refused in production without --allow-production."
    }

    func run(using context: CommandContext, signature: Signature) async throws {
        // Every non-zero outcome prints and calls `exit(1)` after closing the
        // pool, for the reason `DatabasePrepareCommand.run` gives: an app
        // generated before #324 traps on an error escaping
        // `Entrypoint.main`. Success returns normally.
        guard let db = context.application.cumulus.database.current else {
            context.console.error(
                "db seed needs a database: call app.cumulus.database.connect() in configure(_:)")
            exit(1)
        }
        let report: SeedReport
        do {
            report = try await Seeder.run(
                application: context.application, database: db, allowProduction: signature.allowProduction)
        } catch {
            context.console.error("error: \(error)")
            await db.close()
            exit(1)
        }
        for line in report.lines {
            context.console.print(line)
        }
    }
}
