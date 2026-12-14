import CumulusQueue
import Testing

// ADR 0040 decisions 1 and 5: the `Job` protocol's three defaults. No
// MongoDB.

private struct PlainJob: Job {
    func perform(_ job: JobContext) async throws {}
}

private struct RenamedJob: Job {
    static var name: String { "OldJobName" }
    func perform(_ job: JobContext) async throws {}
}

private struct PatientJob: Job {
    static var maxAttempts: Int { 2 }
    static func retryDelay(after attempt: Int) -> Duration { .seconds(10 * attempt) }
    func perform(_ job: JobContext) async throws {}
}

@Suite("Job defaults")
struct JobTests {
    @Test("the default stored name is the type's name")
    func defaultNameIsTheTypeName() {
        #expect(PlainJob.name == "PlainJob")
    }

    @Test("a job overrides its stored name")
    func nameCanBeOverridden() {
        #expect(RenamedJob.name == "OldJobName")
    }

    @Test("a job is tried five times by default")
    func defaultMaxAttemptsIsFive() {
        #expect(PlainJob.maxAttempts == 5)
    }

    @Test("the default retry delay is attempt⁴ + 2 seconds: 3, 18, 83, 258")
    func defaultRetryDelayIsPolynomial() {
        #expect(
            (1...4).map { PlainJob.retryDelay(after: $0) } == [
                .seconds(3), .seconds(18), .seconds(83), .seconds(258),
            ])
    }

    @Test("a job overrides its attempts and its retry delay")
    func retryDelayCanBeOverridden() {
        #expect(PatientJob.maxAttempts == 2)
        #expect(PatientJob.retryDelay(after: 1) == .seconds(10))
        #expect(PatientJob.retryDelay(after: 3) == .seconds(30))
    }
}

// The line `JobRunner` logs when a job succeeds. No MongoDB.

@Suite("Job success line")
struct JobSucceededMessageTests {
    @Test(
        "the duration is milliseconds with one truncated decimal",
        arguments: [
            (Duration.zero, "job succeeded in 0.0 ms"),
            (.microseconds(12_340), "job succeeded in 12.3 ms"),
            (.microseconds(999), "job succeeded in 0.9 ms"),
            (.milliseconds(1500), "job succeeded in 1500.0 ms"),
        ])
    func formatsTheDuration(duration: Duration, message: String) {
        #expect(JobRunner.succeededMessage(after: duration) == message)
    }
}
