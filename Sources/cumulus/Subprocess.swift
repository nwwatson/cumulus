import Foundation

/// Runs `process` to completion and returns its exit status.
///
/// The fault this avoids: on Linux (`swift-corelibs-foundation`), calling
/// `Process.waitUntilExit()` as the *first* thing that waits on a child
/// never returns — the child exits and is reaped, but the run loop the
/// implementation spins keeps polling. Reproduced in `swift:6.2-noble`
/// (issue #13's four-variant probe; re-probed 2026-09-23 for issue #56).
/// Draining the child's output pipe first does **not** avoid the hang —
/// `run()` → `readDataToEndOfFile()` → `waitUntilExit()` hung in the
/// re-probe too, timing-dependently. Waiting on the termination handler
/// first, via a `DispatchSemaphore` the handler signals, works on both
/// platforms.
///
/// If a child's stdout or stderr is piped, `whileRunning` is where it must
/// be drained — draining after `run()` returns risks the child blocking on
/// a full pipe buffer before it ever exits, deadlocking the wait.
///
/// The rule for every subprocess in this executable: wait through this
/// function or `ChildProcess.stop`; never call `waitUntilExit()` before the
/// termination handler has fired.
func runToCompletion(_ process: Process, whileRunning: () -> Void = {}) throws -> Int32 {
    let exited = DispatchSemaphore(value: 0)
    process.terminationHandler = { _ in exited.signal() }
    try process.run()
    whileRunning()
    exited.wait()
    process.waitUntilExit()
    process.terminationHandler = nil
    return process.terminationStatus
}
