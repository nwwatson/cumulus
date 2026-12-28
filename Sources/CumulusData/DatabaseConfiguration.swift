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

    package static let defaultMaxConnections = 8

    /// The most connections this process opens to MongoDB; 8 unless set.
    /// Rails analogue: `max_connections` in `config/database.yml`, except
    /// that a connection is shared: an operation takes the least busy one and
    /// never waits for a free one (ADR 0114).
    ///
    /// ```swift
    /// app.cumulus.database.maxConnections = 16
    /// try await app.cumulus.database.connect()
    /// ```
    ///
    /// MongoDB answers the commands of one connection one at a time, so with
    /// 8 connections up to seven slow operations can run without holding up
    /// the rest. Only the first is opened at boot, the others when they are
    /// needed. A hosted MongoDB's connection limit must allow this many for
    /// each running process.
    ///
    /// Set it before ``connect()``. A value below 1, or setting it later,
    /// ends the process with a message.
    public var maxConnections: Int {
        get { application.storage[MaxConnectionsKey.self] ?? Self.defaultMaxConnections }
        nonmutating set {
            // `fatalError` rather than `preconditionFailure`, so the message
            // survives `-O`.
            guard newValue >= 1 else {
                fatalError("app.cumulus.database.maxConnections must be at least 1, got \(newValue)")
            }
            guard current == nil else {
                fatalError(
                    "app.cumulus.database.maxConnections was set after connect(); set it before, in configure(_:)"
                )
            }
            application.storage[MaxConnectionsKey.self] = newValue
        }
    }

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
    /// **`App assets build` skips it** (ADR 0018): the asset build is a
    /// build-time command — it runs in a Docker build stage with no MongoDB —
    /// so when the invocation is the `assets` command this logs at `.debug`,
    /// resolves no URL, connects to nothing and returns `nil`;
    /// ``current`` stays `nil` and the `db` commands are not registered.
    /// Every other command connects and returns the database. Rails
    /// analogue: `assets:precompile` running with an absent `DATABASE_URL`.
    ///
    /// Throws ``DatabaseError``: `.missingURL`, `.invalidURL`,
    /// `.alreadyConnected` on a second call, or `.unreachable` when the
    /// server cannot be reached (one attempt, no retry).
    @discardableResult
    public func connect() async throws -> Database? {
        try await connect(variables: ProcessInfo.processInfo.environment)
    }

    /// ``connect()`` with the process environment passed in, so tests can
    /// name `MONGO_URL` without mutating the process.
    func connect(variables: [String: String]) async throws -> Database? {
        if AssetBootHandler.isAssetsCommand(application.environment.arguments) {
            application.logger.debug(
                "Not connecting to MongoDB: App assets build runs without a database (ADR 0018)")
            return nil
        }
        let appName = URL(fileURLWithPath: application.directory.workingDirectory).lastPathComponent
        let (url, source) = try DatabaseURL.resolve(
            environment: application.environment,
            variables: variables,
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
    /// rule and errors as ``connect()``, but never skipped for the `assets`
    /// command: naming a database is asking for it (ADR 0018).
    @discardableResult
    public func connect(to url: String) async throws -> Database {
        if let existing = current {
            throw DatabaseError.alreadyConnected(url: existing.description)
        }
        let database = try await Database.connect(
            to: url, maxConnections: maxConnections, logger: application.logger)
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
        // `App db prepare` and `App db seed` need a connection, so the
        // connection registers them; `connect` is once-only, so the
        // registration is too (#106, #127).
        application.asyncCommands.use(DatabaseCommandGroup(), as: "db")
        application.lifecycle.use(MissingIndexesBootHandler())
        return database
    }

    /// The connected database, or `nil` before ``connect()``. Controllers
    /// use `req.db`; this is the application-level read for boot code and
    /// tests.
    public var current: Database? {
        application.storage[DatabaseKey.self]
    }
}

private struct MaxConnectionsKey: StorageKey {
    typealias Value = Int
}

private struct DatabaseKey: StorageKey {
    typealias Value = Database
}
