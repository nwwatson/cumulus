import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import Synchronization
import Testing
import Vapor
import VaporTesting

@testable import CumulusQueue

// Broadcasts sent from jobs (#440, ADR 0071): the shutdown order with a
// queue, the in-process limit and the test recording. Mongo-backed, each
// case in its own scratch database.

/// The tokens whose ``BroadcastWhenReleasedJob`` has started, and those the
/// test has released.
private let startedTokens = Mutex<Set<String>>([])
private let releasedTokens = Mutex<Set<String>>([])

/// Records that it started, waits until its token is released, then
/// broadcasts `done` to the stream named after its token.
private struct BroadcastWhenReleasedJob: Job {
    var token: String

    func perform(_ job: JobContext) async throws {
        startedTokens.withLock { _ = $0.insert(token) }
        while !releasedTokens.withLock({ $0.contains(token) }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        job.application.cumulus.streams.broadcast(to: StreamName(token), .append("log", text: "done"))
    }
}

/// Broadcasts two escaped text chunks to its token's stream at once.
/// (This target does not link CumulusView, so it sends no template.)
private struct BroadcastNowJob: Job {
    var token: String

    func perform(_ job: JobContext) async throws {
        let streams = job.application.cumulus.streams
        streams.broadcast(to: StreamName(token), .append("status", text: "Running"))
        streams.broadcast(to: StreamName(token), .append("log", text: "<b>chunk</b>"))
    }
}

/// Releases `token`'s job as shutdown begins. Registered last, so Vapor,
/// which shuts handlers down in reverse order, runs it first: the job then
/// finishes inside the worker's grace, after any handler that closes the
/// streams too early.
private struct ReleaseOnShutdown: LifecycleHandler {
    let token: String

    func shutdownAsync(_ application: Application) async {
        releasedTokens.withLock { _ = $0.insert(token) }
    }
}

/// What a sink subscribed through the broker saw, in order.
private final class SinkLog: Sendable {
    private let recorded = Mutex<[String]>([])

    var entries: [String] { recorded.withLock { $0 } }

    func append(_ entry: String) {
        recorded.withLock { $0.append(entry) }
    }
}

private enum QueueStreamRoutes: RouteDefinition {
    static let streams = Broadcasts("streams", in: Namespace("live"))

    static var body: some RouteContent {
        streams
    }
}

@Suite(
    "Queue broadcasts",
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() },
    .timeLimit(.minutes(1))
)
struct QueueBroadcastTests {
    enum ConfigureOrder: String, CaseIterable, Sendable {
        case routesBeforeJobs, jobsBeforeRoutes
    }

    @Test(
        "a job finishing in the grace reaches the subscriber, then the stream ends",
        arguments: ConfigureOrder.allCases)
    func shutdownClosesStreamsAfterQueue(_ order: ConfigureOrder) async throws {
        let token = newToken()
        try await withServingApps(
            jobs: [BroadcastWhenReleasedJob.self],
            beforeJobs: { app in
                if order == .routesBeforeJobs { try app.cumulus.routes(QueueStreamRoutes.self) }
            },
            configure: { app in
                if order == .jobsBeforeRoutes { try app.cumulus.routes(QueueStreamRoutes.self) }
                app.cumulus.queue.timings = WorkerTimings(
                    heartbeatInterval: .milliseconds(50), shutdownGrace: .seconds(10),
                    schedulerSlice: .milliseconds(10))
                app.lifecycle.use(ReleaseOnShutdown(token: token))
            }
        ) { apps, _ in
            let app = apps[0].app
            try await app.startup()
            let log = SinkLog()
            let sink: @Sendable (StreamMessage) -> Bool = { message in
                log.append(message.html)
                return true
            }
            let id = app.cumulus.streams.subscribe(
                to: [StreamName(token)], sink: sink, onEnd: { log.append("end") })
            #expect(id != nil)
            try await app.cumulus.queue.enqueue(BroadcastWhenReleasedJob(token: token))
            try await eventually("the job starts") { startedTokens.withLock { $0.contains(token) } }

            try await app.asyncShutdown()

            let done = #"<turbo-stream action="append" target="log"><template>done</template></turbo-stream>"#
            #expect(log.entries == [done, "end"])
            #expect(app.cumulus.streams.subscriberCount == 0)
        }
    }

    @Test("a broadcast on one Application does not reach another on the same database")
    func broadcastStaysInProcess() async throws {
        let name = StreamName(newToken())
        try await withServingApps(2, arguments: ["App"], jobs: []) { apps, _ async throws in
            let a = apps[0].app
            let b = apps[1].app
            let onA = a.cumulus.streams.record(name)
            let onB = b.cumulus.streams.record(name)
            a.cumulus.streams.broadcast(to: name, .append("log", text: "from A"))
            #expect(try onA.received().map(\.html) == ["from A"])
            #expect(try onB.received().isEmpty)
        }
    }

    @Test("record, then performEnqueued, then received reads what the job broadcast")
    func recordingReadsJobBroadcasts() async throws {
        let token = newToken()
        try await withQueue(jobs: [BroadcastNowJob.self]) { app, _ in
            let other = app.cumulus.streams.record(StreamName("other-\(token)"))
            let recording = app.cumulus.streams.record(StreamName(token))
            try await app.cumulus.queue.enqueue(BroadcastNowJob(token: token))
            #expect(try recording.received().isEmpty)

            try await app.cumulus.queue.performEnqueued()

            let streams = try recording.received()
            #expect(streams.map(\.action) == ["append", "append"])
            #expect(streams.map(\.target) == ["status", "log"])
            #expect(streams[0].html == "Running")
            #expect(streams[1].html == "&lt;b&gt;chunk&lt;/b&gt;")
            #expect(try other.received().isEmpty)
        }
    }
}
