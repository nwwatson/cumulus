import CumulusData
import Foundation
import Logging

/// The shared MongoDB test database and its reachability check, so every
/// Mongo-touching test in the repo skips by one rule instead of failing when
/// no server is listening (CLAUDE.md: "Tests that need Mongo skip cleanly
/// when it's absent"). Used as
/// `.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
/// TestDatabase.isReachable() }`.
///
/// `bin/check` and `bin/linux-check` set `CUMULUS_TEST_REQUIRE_MONGO=1` and
/// fail when the server is unreachable or any suite skipped with this reason
/// (#614). This type does not read the variable, so plain `swift test` skips
/// as before. The scripts match the skip reason string, so a suite that words
/// it differently is invisible to the gate.
///
/// Rails analogue: the `test:` entry of `config/database.yml`. Kept free of
/// `Testing` so it stays a plain library any test target (and the fixture
/// app's `configure`) can link.
///
/// `package`, not `public` (ADR 0028 decision 2): CumulusTesting is a
/// product apps link, and this defaults to Cumulus's own `cumulus_test`
/// database, which an app must not use by mistake.
package enum TestDatabase {
    /// `CUMULUS_TEST_MONGO_URL`, or CLAUDE.md's documented default.
    package static var url: String {
        ProcessInfo.processInfo.environment["CUMULUS_TEST_MONGO_URL"]
            ?? "mongodb://localhost:27017/cumulus_test"
    }

    /// Attempts a connection through the framework's own boot path and
    /// reports whether it succeeded, closing the connection either way.
    ///
    /// Boot makes one connection attempt with no retry loop: a `localhost`
    /// with nothing listening (most machines without Mongo) fails in about
    /// 0.01 s. A URL pointing at an unroutable host instead of a refusing
    /// one waits out NIO's 10-second connect timeout before reporting
    /// unreachable — point `CUMULUS_TEST_MONGO_URL` at a refusing host (or
    /// leave it unset) to keep the skip instant.
    package static func isReachable() async -> Bool {
        do {
            let database = try await connect(to: url)
            await database.close()
            return true
        } catch {
            return false
        }
    }

    /// The framework's connect path with a quiet logger, for tests that
    /// need a `Database` outside `withApp` — such as dropping a database a
    /// generated app wrote. The caller closes it.
    package static func connect(to url: String) async throws -> Database {
        // `.warning` silences `Database.connect`'s `.info` "Connecting to
        // MongoDB" line, which would otherwise print on every trait check.
        var logger = Logger(label: "cumulus.test-database")
        logger.logLevel = .warning
        return try await Database.connect(to: url, logger: logger)
    }
}
