import CumulusCore
import Vapor

/// The probe app: attachment storage at `storage/` (a named volume in the
/// container) with Prose's variants registered, `GET /ping`, and the
/// `probe-store` command. No database, no routes table, no secrets: the
/// probe attacks the variant builder only.
func configure(_ app: Application) async throws {
    try app.cumulus.attachments.configure(
        root: app.directory.workingDirectory + "storage/", variants: ProbeVariant.self)

    app.get("ping") { _ in "pong" }

    // Not `serve`, so it sweeps no spool.
    app.asyncCommands.use(StoreCommand(), as: "probe-store")
}
