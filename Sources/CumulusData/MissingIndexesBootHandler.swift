import CumulusCore
import Vapor

/// Warns, when `App serve` starts in development, that declared indexes are
/// missing from the database, so a `unique` declaration is not enforced yet
/// (#663), or that migrations are pending (ADR 0119). Installed by `app.cumulus.database.connect(…)`.
///
/// Rails analogue: `ActiveRecord::PendingMigrationError`, which stops every
/// development request. This only logs: an app works without its indexes,
/// and `db prepare` may refuse one until the data is fixed.
///
/// Other environments are not checked: the generated container entrypoint
/// runs `db prepare` before the server, and tests create what they need.
///
/// `app.execute()` calls the async `didBoot`, after `configure(_:)` has set
/// `app.cumulus.models`. The sync one, which `app.testing()` calls, does
/// nothing.
struct MissingIndexesBootHandler: LifecycleHandler {
    func didBootAsync(_ application: Application) async throws {
        guard application.environment == .development,
            AttachmentBootHandler.isServeCommand(application.environment.arguments),
            let db = application.cumulus.database.current
        else { return }
        let models = application.cumulus.models + application.cumulus.frameworkModels
        do {
            let report = try await IndexPreparer.prepare(
                models: models, on: db, options: IndexPrepareOptions(check: true))
            if let line = Self.warning(for: report) { application.logger.warning("\(line)") }
            let pending = try await MigrationRunner(db: db).pending(application.cumulus.migrations)
            if let line = Self.warning(forPending: pending) { application.logger.warning("\(line)") }
        } catch {
            // The check is a courtesy; it never stops the server.
            application.logger.debug("could not check for missing indexes: \(error)")
        }
    }

    /// The line to log for pending migrations (ADR 0119 §5), or `nil`.
    static func warning(forPending pending: [any Migration.Type]) -> String? {
        guard !pending.isEmpty else { return nil }
        let names = pending.map { $0.name }.joined(separator: ", ")
        return "\(MigrationRunner.count(pending.count)) pending (\(names)); run `cumulus db prepare`"
    }

    /// The line to log for a `--check` report, or `nil` when plain `db
    /// prepare` would create nothing. A conflict or an undeclared index does
    /// not count: `db prepare` leaves both as they are, so the line would
    /// never go away.
    static func warning(for report: IndexReport) -> String? {
        let missing = report.collections.flatMap { collection in
            collection.plan.creates.map { "\(collection.collection).\($0.name)" }
        }
        guard !missing.isEmpty else { return nil }
        let count = missing.count == 1 ? "1 declared index is" : "\(missing.count) declared indexes are"
        return
            "\(count) missing from the database (\(missing.joined(separator: ", "))); run `cumulus db prepare`"
    }
}
