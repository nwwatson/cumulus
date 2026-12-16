import CumulusData
import CumulusQueue
import CumulusTesting
import Vapor

/// The miniature integration app the framework's own tests build against
/// (PRD §3) — Rails' `test/dummy` application inside an engine. See
/// `README.md` for its inventory and the rule that keeps it miniature.
///
/// Every template under this target's `views/` directory is compiled to Swift
/// by `CumulusTemplatePlugin` on every build, so `swift build` on CI exercises
/// discovery, the compiler tool and the generated code on macOS and Linux
/// alike; `CumulusFixturesTests` renders the result and boots the app.
public enum CumulusFixtures {
    /// Connects the test database, registers the fixture's models and
    /// wires its routes (`Routes.swift`, ADR 0010) into `app`. Rails
    /// analogue: a dummy app's `config/application.rb` plus `routes.rb`.
    ///
    /// Connects to `CUMULUS_TEST_MONGO_URL` (#103) when it is reachable and
    /// boots without a database otherwise, so the fixture's page tests run
    /// on machines without MongoDB. Any other ``DatabaseError`` — a bad URL
    /// — is a real failure and propagates.
    public static func configure(_ app: Application) async throws {
        do {
            try await app.cumulus.database.connect(to: TestDatabase.url)
        } catch DatabaseError.unreachable {
            app.logger.notice("MongoDB unreachable at CUMULUS_TEST_MONGO_URL; booting without a database")
        }
        // Every model with indexes goes here; `db prepare` creates them
        // (#106). Registration needs no connection.
        app.cumulus.models = [Note.self, ApiToken.self]
        // The job that broadcasts the reminder form (#440, ADR 0071).
        app.cumulus.queue.jobs = [RefreshReminderJob.self]
        // The `/assets/` middleware and manifest (#116, ADR 0011), mounted as
        // the generated app mounts it; the layout links through
        // `context.assetPath`.
        app.assets.configure()
        // Signed cookies and the form token (ADR 0029): `routes(_:)` refuses a
        // non-GET route without them. In testing it uses a fixed key.
        try app.cumulus.secrets.configure()
        // The profile form's file parts spool here (#436), a fresh directory
        // under the system temp dir, so no test writes `storage/` into the
        // repository.
        app.cumulus.uploadSpoolDirectory =
            FileManager.default.temporaryDirectory
            .appendingPathComponent("cumulus-fixture-uploads-\(UUID().uuidString)", isDirectory: true).path
            + "/"
        try app.cumulus.routes(Routes.self)
    }
}
