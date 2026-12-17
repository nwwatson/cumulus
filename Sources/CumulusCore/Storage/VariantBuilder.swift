#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

/// How the variant builder runs `vips` (ADR 0084 decision G2): constants in
/// an app, set only by the framework's own tests, after `configure` and
/// before the first request (`useVariantBuilder(_:)`). No public setting:
/// Prose needs none.
package struct VariantBuilderSettings: Sendable, Equatable {
    /// Where `vips` is.
    package enum Executable: Sendable, Equatable {
        /// The first executable named `vips` on the server's `PATH` (G8).
        case searchPath
        /// This file.
        case path(String)
        /// None: as a host without vips.
        case absent
    }

    package var executable: Executable
    /// How long one child may run before it is killed and the request is
    /// 503 (ADR 0069 decision 6).
    package var timeout: Duration
    /// How many children run at once (ADR 0069 decision 6; ADR 0084 sets 2
    /// from the probe's memory numbers).
    package var concurrency: Int
    /// How long `vips --version` may take at boot and at the development
    /// availability check.
    package var versionTimeout: Duration

    package init(executable: Executable, timeout: Duration, concurrency: Int, versionTimeout: Duration) {
        self.executable = executable
        self.timeout = timeout
        self.concurrency = concurrency
        self.versionTimeout = versionTimeout
    }

    /// `vips` on `PATH`, 30 s, two at once, 5 s for `--version`.
    package static let standard = VariantBuilderSettings(
        executable: .searchPath, timeout: .seconds(30), concurrency: 2, versionTimeout: .seconds(5))

    /// The executable's absolute path, or `nil` when there is none.
    func resolveExecutable() -> String? {
        switch executable {
        case .searchPath:
            guard let path = getenv("PATH") else { return nil }
            return VipsCommand.find(onPath: String(cString: path))
        case .path(let path):
            return path
        case .absent:
            return nil
        }
    }
}

/// Builds a registered variant that is not on disk yet (ADR 0069 decisions
/// 1 and 6, ADR 0084): `vips thumbnail` as a child process, into a scratch
/// file in the key's own directory, renamed into place (mode `0600`, as the
/// store writes) only when the child exited 0 and wrote a non-empty file.
/// No partial variant is ever at a variant's path.
///
/// - **Coalesced.** Concurrent requests for one variant wait on one build.
///   The build is an unstructured task: a request that goes away does not
///   cancel a build others wait on, and the next request finds the file.
/// - **Bounded.** At most ``VariantBuilderSettings/concurrency`` children
///   run at once; the rest wait their turn in arrival order.
/// - **Timed out.** A child past ``VariantBuilderSettings/timeout`` is
///   killed and the build is ``VariantBuildError/timedOut``.
/// - **Not cached as a failure.** A failed build leaves nothing, and the
///   next request tries again (ADR 0084 decision G6).
///
/// One per configured root, held by `AttachmentConfiguration`. An actor:
/// the in-flight table and the slot count are the shared mutable state.
actor VariantBuilder {
    /// How this builder runs `vips`.
    nonisolated let settings: VariantBuilderSettings
    /// The root the builder writes under.
    nonisolated let layout: DiskLayout

    /// The executable, looked up once (`.some(nil)`: none found).
    private var executable: String??
    /// The development and testing availability check, run once.
    private var availability: Task<Bool, Never>?
    /// Children running now.
    private var running = 0
    /// Builds waiting for a slot, first come first served.
    private var waiting: [CheckedContinuation<Void, Never>] = []
    /// The build in progress for each destination path.
    private var inFlight: [String: Task<Result<Void, VariantBuildError>, Never>] = [:]

    init(layout: DiskLayout, settings: VariantBuilderSettings) {
        self.layout = layout
        self.settings = settings
    }

    /// Whether `vips --version` runs, checked once: what development and
    /// testing ask before building, so a Mac without vips still shows
    /// pages (ADR 0069 decision 6). Elsewhere boot has already checked.
    func isAvailable() async -> Bool {
        if let availability { return await availability.value }
        let check = Task { await self.runsVersion() }
        availability = check
        return await check.value
    }

    private func runsVersion() async -> Bool {
        guard let executable = resolvedExecutable() else { return false }
        let outcome = await ChildCommand.run(
            executable, arguments: ["--version"],
            environment: VipsCommand.environment(temporaryDirectory: layout.temporaryDirectory),
            standardError: nil, timeout: settings.versionTimeout)
        return outcome == .exited(status: 0)
    }

    /// Builds `transform` of the public original `key` (of type
    /// `original`) at its variant path, or joins the build already running
    /// for it. Returns at once when the file is already there.
    func build(_ transform: ImageTransform, key: AttachmentKey, original: ImageType)
        async throws(VariantBuildError)
    {
        let output = transform.outputType(for: original)
        let destination = layout.publicVariant(key, transform, output)
        let task: Task<Result<Void, VariantBuildError>, Never>
        if let running = inFlight[destination] {
            task = running
        } else {
            // A build that finished between the caller's look and now.
            if AttachmentStore.isRegularFile(destination) { return }
            // Inserted before the first suspension, so a second caller in
            // this stretch cannot start a second build (actor reentrancy).
            task = Task {
                await self.perform(transform, key: key, original: original, output: output, at: destination)
            }
            inFlight[destination] = task
        }
        try await task.value.get()
    }

    private func perform(
        _ transform: ImageTransform, key: AttachmentKey, original: ImageType, output: ImageType,
        at destination: String
    ) async -> Result<Void, VariantBuildError> {
        await acquireSlot()
        let result = await runChild(transform, key: key, original: original, output: output, at: destination)
        releaseSlot()
        inFlight[destination] = nil
        return result
    }

    private func acquireSlot() async {
        if running < settings.concurrency {
            running += 1
            return
        }
        // `releaseSlot` hands its slot straight to the first waiter.
        await withCheckedContinuation { waiting.append($0) }
    }

    private func releaseSlot() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().resume()
        }
    }

    private func resolvedExecutable() -> String? {
        if let executable { return executable }
        let found = settings.resolveExecutable()
        executable = .some(found)
        return found
    }

    /// Runs one child into a scratch file and renames it into place, or
    /// removes it. The scratch files are `<spec>.<16 hex>.tmp.<ext>` and
    /// `<spec>.<16 hex>.tmp.log` in the key's directory (G7): never a name
    /// `/uploads/` parses, and removed with the directory by `purge`.
    private func runChild(
        _ transform: ImageTransform, key: AttachmentKey, original: ImageType, output: ImageType,
        at destination: String
    ) async -> Result<Void, VariantBuildError> {
        guard let executable = resolvedExecutable() else {
            return .failure(.spawnFailed(reason: "no executable named vips was found on PATH"))
        }
        let token = Self.token()
        let scratch = layout.variantScratch(key, transform, output, token: token)
        let log = layout.variantScratchLog(key, transform, token: token)
        let outcome = await ChildCommand.run(
            executable,
            arguments: VipsCommand.arguments(
                for: transform, input: layout.publicOriginal(key, original), output: scratch),
            environment: VipsCommand.environment(temporaryDirectory: layout.temporaryDirectory),
            standardError: log, timeout: settings.timeout)
        let stderr = ChildCommand.head(of: log)
        unlink(log)
        let failure: VariantBuildError
        switch outcome {
        case .exited(status: 0):
            var status = stat()
            guard stat(scratch, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG, status.st_size > 0 else {
                failure = .emptyOutput
                break
            }
            // vips writes 0666 less the umask; the store's files are 0600.
            guard chmod(scratch, 0o600) == 0, rename(scratch, destination) == 0 else {
                failure = .storeFailed(path: destination, reason: String(cString: strerror(errno)))
                break
            }
            return .success(())
        case .exited(let status):
            failure = .exited(status: status, stderr: stderr)
        case .signalled(let signal):
            failure = .signalled(signal: signal, stderr: stderr)
        case .timedOut:
            failure = .timedOut
        case .spawnFailed(let reason):
            failure = .spawnFailed(reason: reason)
        }
        // vips leaves a zero-byte output behind when it fails.
        unlink(scratch)
        return .failure(failure)
    }

    /// 16 random lowercase hex digits.
    private static func token() -> String {
        let hex = String(UInt64.random(in: .min ... .max), radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}
