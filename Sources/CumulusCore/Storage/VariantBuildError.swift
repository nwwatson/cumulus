/// Why a variant was not built (ADR 0069 decision 6, ADR 0084 decision G5).
/// Internal: the middleware answers 503 for ``timedOut`` and the 500 page
/// for every other case, and logs the case with the key and the spec. In
/// every case nothing is left at the variant's path.
enum VariantBuildError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The child ran past the timeout and was killed with `SIGKILL`.
    case timedOut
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

    var description: String {
        switch self {
        case .timedOut:
            "vips ran past the timeout and was killed"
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
        }
    }

    /// `": "` and stderr's non-blank lines joined with `" | "`, so a log
    /// entry stays one line; `""` when there are none.
    private static func oneLine(_ stderr: String) -> String {
        let lines = stderr.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }
        return lines.isEmpty ? "" : ": " + lines.joined(separator: " | ")
    }
}
