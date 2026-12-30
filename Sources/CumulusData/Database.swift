import Foundation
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
    ///
    /// It is always the first of the app's connections (ADR 0114): what runs
    /// here is not spread over the others, so a slow command here holds up
    /// the queries that share the connection. Inside Cumulus nothing uses it;
    /// operations go through `run(_:)`.
    public var mongo: MongoDatabase { pool.first }

    /// The connections every operation is spread over (ADR 0114).
    let pool: ConnectionPool

    /// The database's name, for reading a server message that quotes it.
    var name: String { pool.first.name }

    /// The connected URL with credentials and query parameters removed
    /// (`mongodb://db:27017/prose`) — safe to log.
    public let description: String

    /// The source of `WriteContext.now`: the instant `create(on:)` and
    /// `save(on:)` stamp into `createdAt`/`updatedAt` (ADR 0026 §8). The
    /// wall clock by default; tests replace it with `withClock(_:)` so
    /// timestamps compare exactly instead of sleeping.
    package let clock: @Sendable () -> Date

    /// The name of the running migration this database was handed to, in
    /// which `save(on:)` throws ``SaveInMigration`` (ADR 0119 §2).
    let migration: String?

    init(
        pool: ConnectionPool, redactedURL: String, clock: @escaping @Sendable () -> Date = { Date() },
        migration: String? = nil
    ) {
        self.pool = pool
        self.migration = migration
        self.description = redactedURL
        self.clock = clock
    }

    /// A copy sharing this database's connections whose writes stamp the
    /// instant `clock` returns.
    package func withClock(_ clock: @escaping @Sendable () -> Date) -> Database {
        Database(pool: pool, redactedURL: description, clock: clock, migration: migration)
    }

    /// A copy sharing this database's connections, for the migration `name`
    /// to run on.
    func inMigration(_ name: String) -> Database {
        Database(pool: pool, redactedURL: description, clock: clock, migration: name)
    }

    /// Runs one operation on the least busy connection (ADR 0114). Every
    /// round trip of a cursor belongs inside `body`: the connection counts as
    /// busy until it returns.
    package func run<T>(
        isolation: isolated (any Actor)? = #isolation, _ body: (MongoDatabase) async throws -> T
    ) async throws -> T {
        try await pool.run(isolation: isolation, body)
    }

    /// Parses `url`, then makes one connection attempt, logging the redacted
    /// URL at `.info` first so a slow connect is never silent. Every failure
    /// is a ``DatabaseError``: a bad URL is `.invalidURL`, anything the
    /// driver throws while connecting is `.unreachable` with the redacted
    /// URL. More connections open later, up to `maxConnections`.
    package static func connect(
        to url: String, maxConnections: Int = DatabaseConfiguration.defaultMaxConnections, logger: Logger
    ) async throws(DatabaseError) -> Database {
        let settings = try DatabaseURL.settings(from: url)
        let redacted = DatabaseURL.redacted(settings)
        logger.info("Connecting to MongoDB at \(redacted)")
        do {
            let pool = try await ConnectionPool(
                connectingTo: settings, limit: maxConnections, logger: logger)
            return Database(pool: pool, redactedURL: redacted)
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
    /// unroutable one fails after NIO's 10-second connect bound. It takes the
    /// least busy connection, so a health check does not wait behind a slow
    /// query while another connection is free (ADR 0114).
    public func ping() async throws(DatabaseError) {
        do {
            try await run { try await $0.pool.next(for: .basic).ping() }
        } catch {
            throw .unreachable(url: description, reason: String(describing: error))
        }
    }

    /// Closes every connection. Called by the application's shutdown.
    package func close() async {
        await pool.close()
    }
}
