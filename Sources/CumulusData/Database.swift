import Logging
import MongoKitten

/// The application's MongoDB database — what `req.db` returns and every
/// query terminal takes (`Post.all(on: req.db)`). Rails analogue:
/// `ActiveRecord::Base.connection`, passed explicitly rather than reached
/// through a global (ADR 0013 §10).
///
/// A thin wrapper, not a driver abstraction (ADR 0001): it holds the
/// driver's database and a loggable description, nothing more. Produce one
/// with `app.cumulus.database.connect()` in `configure(_:)`.
public struct Database: Sendable, CustomStringConvertible {
    /// The MongoKitten database — the one documented escape hatch
    /// (ADR 0013 §12) for what the ODM does not cover, such as dropping a
    /// collection. Using it requires `import MongoKitten` in the app.
    public let mongo: MongoDatabase

    /// The connected URL with credentials and query parameters removed
    /// (`mongodb://db:27017/prose`) — safe to log.
    public let description: String

    package init(mongo: MongoDatabase, redactedURL: String) {
        self.mongo = mongo
        self.description = redactedURL
    }

    /// Parses `url`, then makes one connection attempt, logging the redacted
    /// URL at `.info` first so a slow connect is never silent. Every failure
    /// is a ``DatabaseError``: a bad URL is `.invalidURL`, anything the
    /// driver throws while connecting is `.unreachable` with the redacted
    /// URL.
    package static func connect(to url: String, logger: Logger) async throws(DatabaseError) -> Database {
        let settings = try DatabaseURL.settings(from: url)
        let redacted = DatabaseURL.redacted(settings)
        logger.info("Connecting to MongoDB at \(redacted)")
        do {
            let mongo = try await MongoDatabase.connect(to: settings, logger: logger)
            return Database(mongo: mongo, redactedURL: redacted)
        } catch {
            throw .unreachable(url: redacted, reason: String(describing: error))
        }
    }

    /// Sends `{ ping: 1 }` and returns when the server answers. Throws
    /// ``DatabaseError/unreachable(url:reason:)`` (with the redacted URL)
    /// when it does not. Rails analogue: none — `Rails::HealthController`
    /// answers without touching the database; Cumulus pings because MongoDB
    /// is the app's only dependency (ADR 0019). Pulled by M1 (#119).
    ///
    /// No deadline of its own: the pool retries a connection a few times, so
    /// a stopped server whose name no longer resolves fails fast, while an
    /// unroutable one fails after NIO's 10-second connect bound.
    public func ping() async throws(DatabaseError) {
        do {
            try await mongo.pool.next(for: .basic).ping()
        } catch {
            throw .unreachable(url: description, reason: String(describing: error))
        }
    }

    /// Closes the connection pool. Called by the application's shutdown.
    package func close() async {
        await (mongo.pool as? MongoCluster)?.disconnect()
    }
}
