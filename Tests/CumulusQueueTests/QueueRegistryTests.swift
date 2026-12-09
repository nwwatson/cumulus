import CumulusQueue
import Testing
import Vapor
import VaporTesting

// ADR 0040 §1: two registered job types with one stored name are refused
// at boot, naming both. No MongoDB: the check reads only the registry.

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
}
