import CumulusData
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
    /// wires its routes into `app`. Rails analogue: a dummy app's
    /// `config/application.rb` plus `routes.rb` — ADR 0006's "routes
    /// function", plain Vapor routing until the M1 routes ADR lands.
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
        app.cumulus.models = [Note.self]
        app.get(use: PagesController().home)
        app.get("notes", ":title", use: NotesController().show)
    }
}
