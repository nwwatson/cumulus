import CumulusTesting
import Foundation
import Logging
import MongoKitten
import Testing
import Vapor
import VaporTesting

@testable import CumulusData

// A registration-only model for `app.cumulus.models`; never stored.
@Model("database_registered")
private struct Registered {
    var id: ObjectID
}

/// The connection lifecycle behind `app.cumulus.database.connect()` (#103,
/// ADR 0013 §10).
@Suite("Database lifecycle")
struct DatabaseTests {
    @Test("a refused host fails fast with the redacted URL")
    func refusedHostFailsFast() async {
        let error = await #expect(throws: DatabaseError.self) {
            try await Database.connect(
                to: "mongodb://u:s3cret@localhost:1/x", logger: Logger(label: "test"))
        }

        guard case .unreachable(_, let reason) = error else {
            Issue.record("expected .unreachable, got \(String(describing: error))")
            return
        }
        #expect(error?.description.contains("localhost:1/x") == true)
        #expect(error?.description.contains("s3cret") == false)
        // The reason proves the attempt ended on the kernel's refusal and not
        // on NIO's 10 s connect timeout (whose reason is `Connect timeout
        // (10 s)`). No clock is read: this target's compile-fail tests block
        // the cooperative pool, so elapsed time here measures them (#358).
        #expect(reason.contains("Connection refused"))
        #expect(!reason.localizedCaseInsensitiveContains("timeout"))
    }

    @Test(
        "connecting twice is a typed error",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func connectingTwiceIsATypedError() async throws {
        try await withApp { app in
            let first = try await app.cumulus.database.connect(to: TestDatabase.url)
            let error = await #expect(throws: DatabaseError.self) {
                try await app.cumulus.database.connect(to: TestDatabase.url)
            }
            #expect(error == .alreadyConnected(url: first.description))
            #expect(app.cumulus.database.current?.mongo === first.mongo)
        }
    }

    @Test(
        "a request sees the connected database",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func requestSeesTheConnectedDatabase() async throws {
        try await withApp { app in
            try await app.cumulus.database.connect(to: TestDatabase.url)
            let req = Request(application: app, on: app.eventLoopGroup.next())

            let named = try DatabaseURL.settings(from: TestDatabase.url).targetDatabase
            #expect(req.db.mongo.name == named)
            #expect(app.cumulus.database.current?.mongo === req.db.mongo)
        }
    }

    @Test(
        "round-trips a document through req.db",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func roundTripsADocumentThroughReqDB() async throws {
        struct Probe: Codable, Equatable {
            var _id: ObjectID
            var label: String
        }
        try await withApp { app in
            try await app.cumulus.database.connect(to: TestDatabase.url)
            let req = Request(application: app, on: app.eventLoopGroup.next())
            let collection = req.db.mongo["database_probe"]

            let probe = Probe(_id: ObjectID(), label: "req.db")
            try await collection.deleteAll(where: [:])
            _ = try await collection.insertEncoded(probe)

            let found = try await collection.findOne(["_id": probe._id], as: Probe.self)
            #expect(found == probe)
        }
    }

    @Test(
        "shutdown closes the cluster",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func shutdownClosesTheCluster() async throws {
        var connected: Database?
        try await withApp { app in
            connected = try await app.cumulus.database.connect(to: TestDatabase.url)
        }
        let cluster = try #require(connected?.mongo.pool as? MongoCluster)
        guard case .closed = cluster.connectionState else {
            Issue.record("expected .closed, got \(cluster.connectionState)")
            return
        }
    }

    @Test(
        "ping answers on a reachable server",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func pingAnswersOnAReachableServer() async throws {
        let database = try await TestDatabase.connect(to: TestDatabase.url)
        do {
            try await database.ping()
        } catch {
            await database.close()
            throw error
        }
        await database.close()
    }

    @Test(
        "ping throws once the pool is closed",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func pingThrowsAfterClose() async throws {
        let database = try await TestDatabase.connect(to: TestDatabase.url)
        await database.close()

        let error = await #expect(throws: DatabaseError.self) {
            try await database.ping()
        }
        guard case .unreachable(let url, _) = error else {
            Issue.record("expected .unreachable, got \(String(describing: error))")
            return
        }
        #expect(url == database.description)
    }

    @Test("models round-trip through app.cumulus")
    func modelsRoundTripThroughTheNamespace() async throws {
        try await withApp { app in
            #expect(app.cumulus.models.isEmpty)
            app.cumulus.models = [Registered.self]
            #expect(app.cumulus.models.count == 1)
            #expect(app.cumulus.models.first.map(ObjectIdentifier.init) == ObjectIdentifier(Registered.self))
        }
    }

    @Test(
        "connect registers the db command group",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func connectRegistersTheDbCommandGroup() async throws {
        try await withApp { app in
            #expect(app.asyncCommands.commands["db"] == nil)
            try await app.cumulus.database.connect(to: TestDatabase.url)
            #expect(app.asyncCommands.commands["db"] is DatabaseCommandGroup)
        }
    }

    /// A production app whose command line is `arguments` (executable
    /// first), shut down after `body`. `Environment.production`'s default
    /// arguments are the test runner's, so they are always given explicitly.
    private func withProductionApp(
        arguments: [String], _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(Environment(name: "production", arguments: arguments))
        do {
            try await body(app)
        } catch {
            try await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test(
        "App assets build skips the connect, with or without MONGO_URL (ADR 0018)",
        arguments: [[:], [DatabaseURL.variable: "mongodb://localhost:1/x"]])
    func assetsCommandSkipsTheConnect(variables: [String: String]) async throws {
        try await withProductionApp(arguments: ["App", "assets", "build"]) { app in
            let database = try await app.cumulus.database.connect(variables: variables)
            #expect(database == nil)
            #expect(app.cumulus.database.current == nil)
            #expect(app.asyncCommands.commands["db"] == nil)
        }
    }

    @Test(
        "connect(to:) never skips, even under App assets build (ADR 0018)",
        .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }
    )
    func explicitConnectIsNotSkippedForTheAssetsCommand() async throws {
        try await withProductionApp(arguments: ["App", "assets", "build"]) { app in
            let database: Database = try await app.cumulus.database.connect(to: TestDatabase.url)
            #expect(app.cumulus.database.current?.mongo === database.mongo)
        }
    }

    @Test("any other production command without MONGO_URL is .missingURL")
    func otherCommandWithoutURLThrowsMissingURL() async throws {
        try await withProductionApp(arguments: ["App", "serve"]) { app in
            let error = await #expect(throws: DatabaseError.self) {
                try await app.cumulus.database.connect(variables: [:])
            }
            #expect(error == .missingURL(variable: DatabaseURL.variable, environment: "production"))
        }
    }

    @Test("any other production command against an unreachable MONGO_URL is .unreachable")
    func otherCommandWithUnreachableURLThrowsUnreachable() async throws {
        try await withProductionApp(arguments: ["App", "serve"]) { app in
            let error = await #expect(throws: DatabaseError.self) {
                try await app.cumulus.database.connect(variables: [
                    DatabaseURL.variable: "mongodb://localhost:1/x"
                ])
            }
            guard case .unreachable = error else {
                Issue.record("expected .unreachable, got \(String(describing: error))")
                return
            }
        }
    }

    // `req.db` before `connect()` is a `preconditionFailure` (a programmer
    // error, like an unresolvable KeyPath, ADR 0013 §2), documented on
    // `Request.db` and not pinned here; an exit test could pin it, as
    // `ConditionTrapTests` does for the unresolvable KeyPath.
}
