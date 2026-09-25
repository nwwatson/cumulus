import MongoKitten
import Vapor

import struct MongoCore.MongoInvalidUriError

/// Which MongoDB URL boot connects to, and how that URL is shown in logs and
/// errors (#103). Pure functions, so the whole environment table is testable
/// without a server. Rails analogue: `config/database.yml`'s per-environment
/// entries plus `DATABASE_URL`, reduced to one environment variable.
package enum DatabaseURL {
    /// Where a resolved URL came from — logged at boot.
    package enum Source: Equatable, Sendable {
        /// An environment variable (`MONGO_URL` or `CUMULUS_TEST_MONGO_URL`).
        case variable(String)
        /// `mongodb://localhost:27017/<app>_development`.
        case developmentDefault
        /// `mongodb://localhost:27017/<app>_test`.
        case testingDefault
    }

    /// The variable every deployed environment reads.
    package static let variable = "MONGO_URL"

    /// The variable `.testing` reads (CLAUDE.md's test-database contract).
    package static let testVariable = "CUMULUS_TEST_MONGO_URL"

    /// Resolves the URL for `environment`.
    ///
    /// - `.development`: `MONGO_URL`, else the local default.
    /// - `.testing`: `CUMULUS_TEST_MONGO_URL`, else the local `_test`
    ///   default. `MONGO_URL` is deliberately not consulted, so a developer's
    ///   `.env` never points tests at development data.
    /// - anything else (production, `staging`, …): `MONGO_URL`, or
    ///   ``DatabaseError/missingURL(variable:environment:)``.
    ///
    /// An empty value counts as unset (`MONGO_URL=` in a `.env`).
    package static func resolve(
        environment: Environment, variables: [String: String], appName: String
    ) throws(DatabaseError) -> (url: String, source: Source) {
        func value(_ name: String) -> String? {
            guard let value = variables[name], !value.isEmpty else { return nil }
            return value
        }
        let database = databaseName(for: appName)
        switch environment.name {
        case Environment.development.name:
            if let url = value(variable) { return (url, .variable(variable)) }
            return ("mongodb://localhost:27017/\(database)_development", .developmentDefault)
        case Environment.testing.name:
            if let url = value(testVariable) { return (url, .variable(testVariable)) }
            return ("mongodb://localhost:27017/\(database)_test", .testingDefault)
        default:
            guard let url = value(variable) else {
                throw .missingURL(variable: variable, environment: environment.name)
            }
            return (url, .variable(variable))
        }
    }

    /// The app name as a MongoDB database name: lowercased, `-` → `_`. The
    /// generator applies the same rule to `__DATABASE_NAME__`
    /// (`AppGenerator.databaseName(for:)` in `Sources/cumulus`) so a new
    /// app's `.env.example` names the database this default does — keep
    /// the two in step.
    package static func databaseName(for appName: String) -> String {
        appName.lowercased().replacingOccurrences(of: "-", with: "_")
    }

    /// Parses `url` and checks it names a database, translating the driver's
    /// errors into ``DatabaseError/invalidURL(reason:)`` without echoing the
    /// URL. The database check runs here, before MongoKitten's own, so its
    /// `critical` log line never reaches the app's log.
    package static func settings(from url: String) throws(DatabaseError) -> ConnectionSettings {
        // MongoKitten traps rather than throws on a scheme with nothing
        // after it.
        for scheme in ["mongodb://", "mongodb+srv://"] where url == scheme {
            throw .invalidURL(reason: "the URL names no host")
        }
        let settings: ConnectionSettings
        do {
            settings = try ConnectionSettings(url)
        } catch let error as MongoInvalidUriError {
            throw .invalidURL(reason: error.reason.description)
        } catch {
            throw .invalidURL(reason: "the URL could not be parsed")
        }
        guard let database = settings.targetDatabase, !database.isEmpty else {
            throw .invalidURL(
                reason: "the URL has no database name (end it with /<database>, e.g. "
                    + "mongodb://localhost:27017/app_development)")
        }
        return settings
    }

    /// `settings` as a URL safe to log: scheme, `host:port` list, database.
    /// No credentials, no query string. An SRV URL shows its one hostname.
    package static func redacted(_ settings: ConnectionSettings) -> String {
        let scheme = settings.isSRV ? "mongodb+srv://" : "mongodb://"
        let hosts = settings.hosts
            .map { settings.isSRV ? $0.hostname : "\($0.hostname):\($0.port)" }
            .joined(separator: ",")
        return scheme + hosts + "/" + (settings.targetDatabase ?? "")
    }
}
