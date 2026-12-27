import CumulusTesting
import Foundation
import Logging
import MongoKitten
import Synchronization
import Testing
import Vapor

@testable import CumulusData

@Model("missing_indexes_boot")
private struct Reader {
    var id: ObjectID
    var email: String
    var name: String

    static var indexes: [Index<Reader>] { [Index(\.email, unique: true), Index(\.name)] }
}

/// A declared index that conflicts with the live one: `db prepare` reports
/// it and leaves it, so it must not keep the line alive.
@Model("missing_indexes_conflict")
private struct Conflicting {
    var id: ObjectID
    var email: String

    static var indexes: [Index<Conflicting>] { [Index(\.email, unique: true)] }
}

/// The development boot warning (#663). Each case owns its collection.
@Suite(
    "missing indexes at boot",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })
struct MissingIndexesBootTests {
    @Test("development serve warns in one line until db prepare has run; nothing else warns")
    func warnsUntilPrepared() async throws {
        let db = try await Database.connect(to: TestDatabase.url, logger: Logger(label: "test"))
        try? await db.mongo[Reader.collection].drop()

        // No command at all is `serve` to Vapor.
        for arguments in [["App", "serve"], ["App"]] {
            #expect(
                try await warnings(
                    at: .init(name: "development", arguments: arguments), models: [Reader.self])
                    == [
                        "2 declared indexes are missing from the database (missing_indexes_boot.email_1, "
                            + "missing_indexes_boot.name_1); run `cumulus db prepare`"
                    ])
        }
        // Checking wrote nothing.
        #expect(try await IndexPreparer.liveIndexes(of: Reader.collection, on: db) == nil)

        for environment in [
            Environment(name: "production", arguments: ["App", "serve"]),
            Environment(name: "testing", arguments: ["App", "serve"]),
            Environment(name: "development", arguments: ["App", "db", "prepare"]),
        ] {
            #expect(try await warnings(at: environment, models: [Reader.self]) == [], "\(environment)")
        }

        _ = try await IndexPreparer.prepare(models: [Reader.self], on: db, options: .init())
        #expect(
            try await warnings(
                at: .init(name: "development", arguments: ["App", "serve"]), models: [Reader.self]) == [])

        try await db.mongo[Reader.collection].drop()
        await db.close()
    }

    @Test("a conflicting index, which db prepare leaves alone, is not a missing one")
    func conflictsDoNotWarn() async throws {
        let db = try await Database.connect(to: TestDatabase.url, logger: Logger(label: "test"))
        let collection = db.mongo[Conflicting.collection]
        try? await collection.drop()
        try await collection.createIndex(named: "email_1", keys: ["email": 1])

        #expect(
            try await warnings(
                at: .init(name: "development", arguments: ["App", "serve"]), models: [Conflicting.self]) == []
        )

        try await collection.drop()
        await db.close()
    }

    /// Boots an app with `models` as `app.execute()` does, and returns what
    /// it logged at `.warning` about indexes. Attachment storage's boot sweep
    /// can warn too, when another suite's app sweeps the same directory.
    private func warnings(at environment: Environment, models: [any Model.Type]) async throws -> [String] {
        let app = try await Application.make(environment)
        let log = WarningLog()
        app.logger = Logger(label: "test") { _ in WarningLogHandler(log: log) }
        do {
            try await app.cumulus.database.connect(to: TestDatabase.url)
            app.cumulus.models = models
            try await app.asyncBoot()
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
        return log.lines.withLock { $0.filter { $0.contains("missing from the database") } }
    }
}

private final class WarningLog: Sendable {
    let lines = Mutex<[String]>([])
}

private struct WarningLogHandler: LogHandler {
    let log: WarningLog
    var metadata: Logger.Metadata = [:]
    var logLevel: Logger.Level = .info

    subscript(metadataKey key: String) -> Logger.Metadata.Value? {
        get { metadata[key] }
        set { metadata[key] = newValue }
    }

    func log(event: LogEvent) {
        guard event.level == .warning else { return }
        log.lines.withLock { $0.append(event.message.description) }
    }
}
