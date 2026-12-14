import Foundation

/// Runs a child process from a test and suspends, rather than blocks, until
/// it exits (#365, #379).
///
/// Swift Testing runs every test body on the cooperative pool, so a blocking
/// wait per child holds a pool thread until the child exits and starves every
/// other test in the process. The wait here is a continuation the
/// `terminationHandler` resumes. Output goes to a temporary file, not a pipe,
/// so there is nothing to drain: no blocking read, and no full-pipe deadlock
/// with a chatty child.
///
/// A plain target under `Tests/`, not part of `CumulusTesting`: apps link that
/// product, and this is the repo's own test plumbing. A target at all because
/// test targets cannot depend on each other, and `CumulusDataTests`,
/// `CumulusAssetsTests`, `CumulusTemplatesTests` and `CumulusCLITests` all
/// need it (#379).
package enum TestSubprocess {
    /// Which of the child's streams `run` captures.
    package enum Capture: Sendable {
        /// Standard error only; standard output is discarded.
        case standardError
        /// Standard output and standard error, interleaved in the order the
        /// child wrote them.
        case combined
    }

    /// Runs `arguments` through `/usr/bin/env` in `directory` and returns the
    /// exit status and the captured output.
    ///
    /// `environment`, when given, replaces the child's whole environment;
    /// callers merge it with the inherited one themselves.
    package static func run(
        _ arguments: [String], in directory: URL? = nil, environment: [String: String]? = nil,
        capturing capture: Capture = .combined
    ) async throws -> (status: Int32, output: String) {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "cumulus-test-subprocess-\(UUID().uuidString).txt")
        guard FileManager.default.createFile(atPath: file.path, contents: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        let status: Int32 = try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
            process.arguments = arguments
            if let directory { process.currentDirectoryURL = directory }
            if let environment { process.environment = environment }
            // One handle for both streams under `.combined`: the child's two
            // descriptors then share one file offset, so the streams
            // interleave in order. Two handles on one file would overwrite
            // each other.
            process.standardError = handle
            process.standardOutput = capture == .combined ? handle : FileHandle.nullDevice
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        return (status, String(decoding: try Data(contentsOf: file), as: UTF8.self))
    }
}
