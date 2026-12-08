import Vapor

extension Request {
    /// The application's database, for the query terminals every action
    /// runs (`try await Post.find(\.slug, slug, on: req.db)`, ADR 0013 §10).
    /// Rails analogue: `ActiveRecord::Base.connection`, minus the global —
    /// the database travels with the request, so a template or a job cannot
    /// reach it by accident.
    ///
    /// Using `req.db` before `app.cumulus.database.connect()` has run is a
    /// programmer error and traps: a correctly written `configure(_:)`
    /// connects before registering routes. A debug build prints a message
    /// naming the missing `connect()` call first; a release build stops
    /// without one, as ADR 0021 records for the KeyPath trap.
    public var db: Database {
        guard let database = application.cumulus.database.current else {
            preconditionFailure(
                "req.db used before app.cumulus.database.connect() — call it in configure(_:)")
        }
        return database
    }
}
