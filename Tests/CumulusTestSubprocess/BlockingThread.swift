import Foundation

/// Runs `body` on a dedicated thread and suspends until it returns (#379,
/// #382): for tests whose subject is production code that blocks by design
/// (`runToCompletion`, `ChildProcess.stop`, `DevRunner.loop`,
/// `Tailwind.build`, `AssetBuild.run`), so the wait holds that thread and not a
/// cooperative-pool one. A `Thread`, not `DispatchQueue.global()`: on Linux
/// Swift's default executor is built on libdispatch's global queues, so a
/// global-queue thread is not provably outside the pool. Keep every
/// `#expect` and `#require` out of `body`: on Swift 6.2 an expectation that
/// fails on a detached thread is not attributed to the test. Return values
/// and assert in the test.
package func onBlockingThread<T: Sendable>(_ body: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { continuation in
        Thread.detachNewThread {
            continuation.resume(with: Result { try body() })
        }
    }
}
