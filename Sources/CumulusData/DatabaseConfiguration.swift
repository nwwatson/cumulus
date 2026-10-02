import CumulusCore
import Foundation
import Vapor

extension Application.Cumulus {
    /// The application's database connection: `connect()` in
    /// `configure(_:)`, then `req.db` in every controller (ADR 0013 §10).
    public var database: DatabaseConfiguration {
        DatabaseConfiguration(application: application)
    }
}

/// Connects the application to MongoDB once, at boot, and closes the
/// connection at shutdown. Reached as `app.cumulus.database`. Rails
/// analogue: `config/database.yml` plus
/// `ActiveRecord::Base.establish_connection`, reduced to one environment
/// variable.
///
/// ```swift
/// func configure(_ app: Application) async throws {
///     try await app.cumulus.database.connect()
///     …
/// }
/// ```
public struct DatabaseConfiguration: Sendable {
    let application: Application

    /// Connects to the URL the environment names and keeps the connection
    /// for the application's lifetime:
    ///
    /// - `development`: `MONGO_URL`, else
    ///   `mongodb://localhost:27017/<app>_development` (logged at `.info`).
    /// - `testing`: `CUMULUS_TEST_MONGO_URL`, else
    ///   `mongodb://localhost:27017/<app>_test`. `MONGO_URL` is not read, so
    ///   tests never touch development data.
    /// - every other environment (`production`, `staging`, …): `MONGO_URL`,
    ///   or ``DatabaseError/missingURL(variable:environment:)``.
    ///
    /// `<app>` is the working directory's name, lowercased with `-` as `_`
    /// — the name `cumulus new` gave the app. Vapor loads `.env` before
    /// `configure` runs, so `MONGO_URL` may live there.
    ///
    /// Throws ``DatabaseError``: `.missingURL`, `.invalidURL`,
    /// `.alreadyConnected` on a second call, or `.unreachable` when the
    /// server cannot be reached (one attempt, no retry).
    @discardableResult
    public func connect() async throws -> Database {
        let appName = URL(fileURLWithPath: application.directory.workingDirectory).lastPathComponent
        let (url, source) = try DatabaseURL.resolve(
            environment: application.environment,
            variables: ProcessInfo.processInfo.environment,
            appName: appName)
        switch source {
        case .developmentDefault, .testingDefault:
            application.logger.info(
                "\(DatabaseURL.variable) is not set; using the \(application.environment.name) default \(url)"
            )
        case .variable:
            break
        }
        return try await connect(to: url)
    }

    /// Connects to `url` explicitly, bypassing environment resolution — for
    /// tests and tools that already know their database. Same once-only
    /// rule and errors as ``connect()``.
    @discardableResult
    public func connect(to url: String) async throws -> Database {
        if let existing = current {
            throw DatabaseError.alreadyConnected(url: existing.description)
        }
        let database = try await Database.connect(to: url, logger: application.logger)
        // Best-effort re-check after the await: it catches a connect that
        // stored its result while this one was connecting, but two calls
        // that both finish `Database.connect` before either stores can
        // still orphan a pool. `configure` is sequential, so that race
        // cannot happen today.
        if let existing = current {
            await database.close()
            throw DatabaseError.alreadyConnected(url: existing.description)
        }
        await application.storage.setWithAsyncShutdown(DatabaseKey.self, to: database) { database in
            await database.close()
        }
        // `App db prepare` needs a connection, so the connection registers
        // it; `connect` is once-only, so the registration is too (#106).
        application.asyncCommands.use(DatabaseCommandGroup(), as: "db")
        return database
    }

    /// The connected database, or `nil` before ``connect()``. Controllers
    /// use `req.db`; this is the application-level read for boot code and
    /// tests.
    public var current: Database? {
        application.storage[DatabaseKey.self]
    }
}

private struct DatabaseKey: StorageKey {
    typealias Value = Database
}
