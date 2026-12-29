import Logging
import MongoClient
import MongoKitten
import NIOCore
import NIOPosix
import Synchronization

/// The application's connections to MongoDB (ADR 0114). Each operation takes
/// the least busy one, because MongoDB answers the commands of one connection
/// one at a time: beside a slow query, the others go elsewhere.
///
/// It starts with one connection. An operation that finds every usable
/// connection busy has one more opened in the background, up to `limit`, and
/// does not wait for it.
///
/// Each connection is a `MongoCluster`, which keeps a single connection and
/// ignores its own `maximumNumberOfConnections` (MongoKitten 7.16.3). The
/// cluster reconnects, follows a replica set's primary and checks the server;
/// nothing here does.
package final class ConnectionPool: Sendable {
    /// How long a connection that has just failed is chosen last, and how
    /// long after a failed opening the next one waits.
    static let pause: Duration = .seconds(1)
    /// How long an operation that found no connection waits before its
    /// second try: enough to open one to a server in the same region, and
    /// short enough that a page still answers soon when MongoDB is down.
    static let retryDelay: Duration = .milliseconds(250)

    private struct Member {
        let mongo: MongoDatabase
        /// Operations in progress.
        var running = 0
        var failedAt: ContinuousClock.Instant?
    }

    private struct State {
        /// Never empty, never reordered and never shortened, so an index
        /// stays valid for as long as an operation runs.
        var members: [Member]
        var opening: Task<Void, Never>?
        var openingFailedAt: ContinuousClock.Instant?
        var isClosed = false
    }

    /// The most connections this pool opens.
    let limit: Int
    /// The first connection, which `Database.mongo` hands to the app.
    let first: MongoDatabase
    private let settings: ConnectionSettings
    private let logger: Logger
    private let state: Mutex<State>

    /// Opens the first connection, or throws what the driver threw.
    init(connectingTo settings: ConnectionSettings, limit: Int, logger: Logger) async throws {
        first = try await Self.open(settings, logger: logger)
        self.limit = limit
        self.settings = settings
        self.logger = logger
        state = Mutex(State(members: [Member(mongo: first)]))
    }

    /// Runs one operation on the least busy connection.
    ///
    /// When the driver had no connection to send it on, the operation is
    /// tried once more after ``retryDelay``: after MongoDB drops its
    /// connections, the first operation opens a new one and those beside it
    /// find none. Every other error reaches the caller at once, because a
    /// write may have been stored. So `body` must send at most one write,
    /// and nothing before it.
    func run<T>(
        isolation: isolated (any Actor)? = #isolation, _ body: (MongoDatabase) async throws -> T
    ) async throws -> T {
        do {
            return try await runOnce(body)
        } catch  where Self.wasNotSent(error) {
            // A cancelled request does not wait, and gets the first error.
            guard (try? await Task.sleep(for: Self.retryDelay)) != nil else { throw error }
            return try await runOnce(body)
        }
    }

    private func runOnce<T>(
        isolation: isolated (any Actor)? = #isolation, _ body: (MongoDatabase) async throws -> T
    ) async throws -> T {
        let (index, mongo) = checkOut()
        do {
            let result = try await body(mongo)
            checkIn(index, failed: false)
            return result
        } catch {
            checkIn(index, failed: Self.isConnectionFailure(error))
            throw error
        }
    }

    private func checkOut() -> (index: Int, mongo: MongoDatabase) {
        state.withLock { state in
            let now = ContinuousClock.now
            func isPaused(_ since: ContinuousClock.Instant?) -> Bool {
                since.map { now - $0 < Self.pause } ?? false
            }
            let usable = state.members.indices.filter { !isPaused(state.members[$0].failedAt) }
            // When all of them are failing, the least busy of all.
            let candidates = usable.isEmpty ? Array(state.members.indices) : usable
            let index = candidates.min { state.members[$0].running < state.members[$1].running }!
            if state.members[index].running > 0, state.members.count < limit, state.opening == nil,
                !state.isClosed, !isPaused(state.openingFailedAt)
            {
                // Detached: the connection outlives the request that asked
                // for it and must not carry its task-local values.
                state.opening = Task.detached { await self.openOneMore() }
            }
            state.members[index].running += 1
            return (index, state.members[index].mongo)
        }
    }

    private func checkIn(_ index: Int, failed: Bool) {
        state.withLock { state in
            state.members[index].running -= 1
            if failed { state.members[index].failedAt = .now }
        }
    }

    private func openOneMore() async {
        do {
            let mongo = try await Self.open(settings, logger: logger)
            let isKept = state.withLock { state in
                state.opening = nil
                if !state.isClosed { state.members.append(Member(mongo: mongo)) }
                return !state.isClosed
            }
            if !isKept { await Self.close(mongo) }
        } catch {
            state.withLock { state in
                state.opening = nil
                state.openingFailedAt = .now
            }
            logger.warning("Could not open another MongoDB connection: \(error)")
        }
    }

    /// Closes every connection. One still being opened is closed as soon as
    /// it is open; stopping does not wait for it, because a server that does
    /// not answer would hold up the shutdown.
    func close() async {
        let members = state.withLock { state in
            state.isClosed = true
            return state.members
        }
        for member in members { await Self.close(member.mongo) }
    }

    private static func open(_ settings: ConnectionSettings, logger: Logger) async throws -> MongoDatabase {
        // NIO's shared threads: by default a cluster starts a thread of its own.
        let cluster = try await MongoCluster(
            connectingTo: settings, logger: logger, eventLoopGroup: MultiThreadedEventLoopGroup.singleton)
        // `DatabaseURL.settings(from:)` refused a URL without a database.
        return cluster[settings.targetDatabase ?? ""]
    }

    private static func close(_ mongo: MongoDatabase) async {
        await (mongo.pool as? MongoCluster)?.disconnect()
    }

    /// Whether `error` says the operation never left the app: the driver
    /// throws this reason only while looking for a connection (MongoKitten
    /// 7.16.3, `MongoCluster.next(for:)`).
    static func wasNotSent(_ error: any Error) -> Bool {
        (error as? MongoError)?.reason == .noAvailableHosts
    }

    /// Whether `error` says the connection is broken, rather than that the
    /// server refused the command or that a document did not decode.
    static func isConnectionFailure(_ error: any Error) -> Bool {
        switch error {
        case let error as MongoError:
            switch error.kind {
            case .cannotConnect, .queryTimeout, .authenticationFailure: return true
            case .queryFailure, .cannotGetMore, .invalidResponse, .cannotCloseCursor:
                return error.reason == .connectionClosed || error.reason == .invalidReplyType
            }
        case is MongoAuthenticationError, is ChannelError, is IOError, is NIOConnectionError:
            return true
        default:
            return false
        }
    }
}

// What the tests read.
extension ConnectionPool {
    /// The connections open now.
    var openConnections: [MongoDatabase] {
        state.withLock { $0.members.map(\.mongo) }
    }

    /// How many operations each open connection is running, in the same order.
    var operationsRunning: [Int] {
        state.withLock { $0.members.map(\.running) }
    }

    /// Returns when no connection is being opened.
    func finishOpening() async {
        await state.withLock { $0.opening }?.value
    }
}
