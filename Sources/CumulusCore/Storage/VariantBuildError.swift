/// Why a variant was not built (ADR 0069 decision 6, ADR 0084 decision G5).
/// Internal: the middleware answers 503 for ``timedOut``, ``slotWaitTimedOut``
/// and ``timedOutRecently``, 404 for ``originalRemoved``, and the 500 page
/// for every other case, and logs the case with the key and the spec. In
/// every case nothing is left at the variant's path.
enum VariantBuildError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The child ran past the timeout and was killed with `SIGKILL`.
    case timedOut
    /// No build slot came free within the slot wait, so no child was started.
    /// Not remembered: it says nothing about the variant.
    case slotWaitTimedOut
    /// A child timed out on this variant within the retry period, so none
    /// was started.
    case timedOutRecently
    /// The child exited with a non-zero status; `stderr` is its first 4 KiB.
    case exited(status: Int32, stderr: String)
    /// The child was ended by a signal it did not get from the builder.
    case signalled(signal: Int32, stderr: String)
    /// The child could not be started: no `vips` on `PATH`, or the spawn
    /// failed.
    case spawnFailed(reason: String)
    /// The child exited 0 and left no output, or an empty one.
    case emptyOutput
    /// The built file could not be renamed into place.
    case storeFailed(path: String, reason: String)
    /// The original was removed before or during the build (a `purge`), so
    /// no child was started or what it built was taken back out (ADR 0084,
    /// amended 2026-12-17). Not remembered.
    case originalRemoved

    var description: String {
        switch self {
        case .timedOut:
            "vips ran past the timeout and was killed"
        case .slotWaitTimedOut:
            "no build slot came free in time, so vips was not started"
        case .timedOutRecently:
            "vips timed out building this variant recently, so it was not started again"
        case .exited(let status, let stderr):
            "vips exited with status \(status)" + Self.oneLine(stderr)
        case .signalled(let signal, let stderr):
            "vips was ended by signal \(signal)" + Self.oneLine(stderr)
        case .spawnFailed(let reason):
            "vips could not be started: \(reason)"
        case .emptyOutput:
            "vips exited 0 and wrote no image"
        case .storeFailed(let path, let reason):
            "the built variant could not be moved to \(path): \(reason)"
        case .originalRemoved:
            "the original was removed before or during the build"
        }
    }

    /// `": "` and stderr's non-blank lines joined with `" | "`, so a log
    /// entry stays one line; `""` when there are none.
    private static func oneLine(_ stderr: String) -> String {
        let lines = stderr.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        return lines.isEmpty ? "" : ": " + lines.joined(separator: " | ")
    }
}
