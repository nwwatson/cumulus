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
/// Rails analogue: the `test:` entry of `config/database.yml`. Kept free of
/// `Testing` so it stays a plain library any test target (and the fixture
/// app's `configure`) can link.
public enum TestDatabase {
    /// `CUMULUS_TEST_MONGO_URL`, or CLAUDE.md's documented default.
    public static var url: String {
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
    public static func isReachable() async -> Bool {
        // `.warning` silences `Database.connect`'s `.info` "Connecting to
        // MongoDB" line, which would otherwise print on every trait check.
        var logger = Logger(label: "cumulus.test-database")
        logger.logLevel = .warning
        do {
            let database = try await Database.connect(to: url, logger: logger)
            await database.close()
            return true
        } catch {
            return false
        }
    }
}
