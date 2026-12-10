import Testing

@testable import CumulusQueue

@Suite("StopLimit")
struct StopLimitTests {
    @Test("a task that has finished returns true without waiting for the limit")
    func finishedTaskReturnsTrue() async {
        let task = Task<Void, Never> {}
        await task.value
        let clock = ContinuousClock()
        let start = clock.now
        let result = await finished(task, within: .seconds(60))
        #expect(result)
        #expect(clock.now - start < .seconds(30), "it waited for the limit")
    }

    @Test("a task that never finishes returns false once the limit has passed")
    func stuckTaskReturnsFalse() async {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let task = Task<Void, Never> { for await _ in stream {} }
        let clock = ContinuousClock()
        let start = clock.now
        let result = await finished(task, within: .milliseconds(300))
        let elapsed = clock.now - start
        #expect(!result)
        #expect(elapsed >= .milliseconds(300))
        continuation.finish()
        await task.value
    }

    @Test("a task that finishes after the limit has won does not resume twice")
    func lateFinishIsDropped() async throws {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let task = Task<Void, Never> { for await _ in stream {} }
        let result = await finished(task, within: .milliseconds(50))
        #expect(!result)
        continuation.finish()
        await task.value
        // Give the watcher a moment to try its (dropped) second resume.
        try await Task.sleep(for: .milliseconds(100))
    }

    @Test("a cancelled caller still waits for the task")
    func cancelledCallerStillWaits() async {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        let task = Task<Void, Never> { for await _ in stream {} }
        let caller = Task { await finished(task, within: .seconds(60)) }
        try? await Task.sleep(for: .milliseconds(50))
        caller.cancel()
        try? await Task.sleep(for: .milliseconds(50))
        continuation.finish()
        #expect(await caller.value)
    }
}
