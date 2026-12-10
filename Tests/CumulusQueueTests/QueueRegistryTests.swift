import CumulusQueue
import CumulusTesting
import Testing
import Vapor
import VaporTesting

// ADR 0040 §1: two registered job types with one stored name are refused
// at boot, naming both. ADR 0040 §7: the worker settings' defaults and the
// traps on values a worker cannot run with. No MongoDB: these read only the
// registry and settings.

/// Two nested types whose default stored names are both `Send`.
private enum Newsletters {
    struct Send: Job {
        func perform(_ job: JobContext) async throws {}
    }
}

private enum Digests {
    struct Send: Job {
        func perform(_ job: JobContext) async throws {}
    }
}

private struct OtherJob: Job {
    func perform(_ job: JobContext) async throws {}
}

@Suite("Queue registry")
struct QueueRegistryTests {
    @Test("two registered types with one stored name are refused at boot, naming both")
    func duplicateJobNameIsRefusedAtBoot() async throws {
        try await withApp { app in
            app.cumulus.queue.jobs = [Newsletters.Send.self, Digests.Send.self]
            let error = try await #require(throws: QueueError.self) { try await app.asyncBoot() }
            #expect(
                error
                    == .duplicateName(
                        name: "Send", first: String(reflecting: Newsletters.Send.self),
                        second: String(reflecting: Digests.Send.self)))
            #expect(error.description.contains("Newsletters.Send"))
            #expect(error.description.contains("Digests.Send"))
        }
    }

    @Test("the same type listed twice is not a duplicate")
    func sameTypeListedTwiceBoots() async throws {
        try await withApp { app in
            app.cumulus.queue.jobs = [OtherJob.self, OtherJob.self]
            try await app.asyncBoot()
        }
    }

    @Test("types with distinct stored names boot")
    func distinctNamesBoot() async throws {
        try await withApp { app in
            app.cumulus.queue.jobs = [Newsletters.Send.self, OtherJob.self]
            try await app.asyncBoot()
        }
    }

    @Test("the worker settings default to ADR 0040's values, and a set value reads back")
    func workerSettingsDefault() async throws {
        try await withApp { app in
            let queue = app.cumulus.queue
            #expect(queue.concurrency == 3)
            #expect(queue.pollInterval == .seconds(1))
            #expect(queue.timings.heartbeatInterval == .seconds(20))
            #expect(queue.timings.shutdownGrace == .seconds(8))
            #expect(queue.timings.shutdownMargin == .seconds(2))
            #expect(queue.clock == nil)
            #expect(JobStore.lease == 60)

            queue.concurrency = 7
            queue.pollInterval = .milliseconds(250)
            queue.timings = WorkerTimings(
                heartbeatInterval: .milliseconds(50), shutdownGrace: .milliseconds(200))
            #expect(app.cumulus.queue.concurrency == 7)
            #expect(app.cumulus.queue.pollInterval == .milliseconds(250))
            #expect(app.cumulus.queue.timings.heartbeatInterval == .milliseconds(50))
            #expect(app.cumulus.queue.timings.shutdownGrace == .milliseconds(200))
        }
    }

    @Test("a concurrency below 1 traps, naming the value")
    func concurrencyBelowOneTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testing)
            app.cumulus.queue.concurrency = 0
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("app.cumulus.queue.concurrency must be at least 1, got 0"))
        #else
            _ = result
        #endif
    }

    @Test("a pollInterval of zero or less traps, naming the value")
    func nonPositivePollIntervalTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.testing)
            app.cumulus.queue.pollInterval = .zero
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("app.cumulus.queue.pollInterval must be greater than zero, got 0"))
        #else
            _ = result
        #endif
    }

    @Test("queue.reset() outside the testing environment traps, naming it (ADR 0049)")
    func resetOutsideTestingTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            let app = try await Application.make(.development)
            try await app.cumulus.queue.reset()
        }
        #if DEBUG
            let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
            #expect(stderr.contains("runs only in the .testing environment, not development"))
        #else
            _ = result
        #endif
    }
}
