import Foundation
import MongoKitten

/// The real-Mongo reachability check that lets Mongo-touching tests skip
/// cleanly instead of failing when no server is listening (CLAUDE.md:
/// "Tests that need Mongo skip cleanly when it's absent").
///
/// Not a suite — a helper the first Mongo-touching test in the repo needs.
/// M1's ODM issues can extract this into shared test support once a second
/// test target needs it (see the #11 plan's Non-Goals).
enum TestDatabase {
    /// `CUMULUS_TEST_MONGO_URL`, or CLAUDE.md's documented default.
    static var url: String {
        ProcessInfo.processInfo.environment["CUMULUS_TEST_MONGO_URL"]
            ?? "mongodb://localhost:27017/cumulus_test"
    }

    /// Attempts a connection and reports whether it succeeded.
    ///
    /// MongoKitten's `connect(to:)` throws once the underlying TCP connect is
    /// refused, so a `localhost` with nothing listening (CI's `test-macos`,
    /// most developer machines without Mongo) fails fast. A URL that points
    /// at an unroutable host instead of a refused one will sit in
    /// MongoKitten's own connect-retry loop rather than fail immediately —
    /// point `CUMULUS_TEST_MONGO_URL` at a refusing host (or leave it unset)
    /// to keep the skip instant.
    static func isReachable() async -> Bool {
        do {
            _ = try await MongoDatabase.connect(to: url)
            return true
        } catch {
            return false
        }
    }
}
