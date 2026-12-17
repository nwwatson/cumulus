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
    /// How long a build may wait in the queue for a slot before it fails with
    /// ``VariantBuildError/slotWaitTimedOut`` (ADR 0084, amended 2026-12-16).
    package var slotWait: Duration
    /// How long a variant whose child timed out answers
    /// ``VariantBuildError/timedOutRecently`` without a new child (ADR 0084,
    /// amended 2026-12-16).
    package var retryAfterTimeout: Duration
    /// How many timed-out variants are remembered at once (ADR 0084, amended
    /// 2026-12-16).
    package var rememberedTimeouts: Int

    package init(
        executable: Executable, timeout: Duration, concurrency: Int, versionTimeout: Duration,
        slotWait: Duration = .seconds(10), retryAfterTimeout: Duration = .seconds(600),
        rememberedTimeouts: Int = 64
    ) {
        self.executable = executable
        self.timeout = timeout
        self.concurrency = concurrency
        self.versionTimeout = versionTimeout
        self.slotWait = slotWait
        self.retryAfterTimeout = retryAfterTimeout
        self.rememberedTimeouts = rememberedTimeouts
    }

    /// `vips` on `PATH`, 30 s, two at once, 5 s for `--version`, 10 s in the
    /// queue, a timeout remembered for 10 minutes (at most 64 variants).
    package static let standard = VariantBuilderSettings(
        executable: .searchPath, timeout: .seconds(30), concurrency: 2, versionTimeout: .seconds(5),
        slotWait: .seconds(10), retryAfterTimeout: .seconds(600), rememberedTimeouts: 64)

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
/// file under `tmp/variants/`, renamed into place (mode `0600`, as the store
/// writes) only when the child exited 0 and wrote a non-empty file. No
/// partial variant is ever at a variant's path.
///
/// - **Never outlives its original.** No child is started for an original
///   that is gone, and a variant renamed in after a `purge` removed the
///   original is taken back out (``VariantBuildError/originalRemoved``;
///   ADR 0084, amended 2026-12-17).
///
/// - **Coalesced.** Concurrent requests for one variant wait on one build.
///   The build is an unstructured task: a request that goes away does not
///   cancel a build others wait on, and the next request finds the file.
/// - **Bounded.** At most ``VariantBuilderSettings/concurrency`` children
///   run at once; the rest wait their turn in arrival order, and a build
///   that waits past ``VariantBuilderSettings/slotWait`` leaves the queue
///   and fails with ``VariantBuildError/slotWaitTimedOut``.
/// - **Timed out.** A child past ``VariantBuilderSettings/timeout`` is
///   killed and the build is ``VariantBuildError/timedOut``. That variant
///   is then not built again for ``VariantBuilderSettings/retryAfterTimeout``
///   (``VariantBuildError/timedOutRecently``).
/// - **Other failures are not cached.** A failed build leaves nothing, and
///   the next request tries again (ADR 0084 decision G6, amended
///   2026-12-16).
///
/// One per configured root, held by `AttachmentConfiguration`. An actor:
/// the in-flight table, the slot queue and the timeout memory are the shared
/// mutable state.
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
    /// A build waiting for a slot. `true` resumes it with the slot, `false`
    /// with none (its wait ran out).
    private struct Waiter {
        let id: UInt64
        let continuation: CheckedContinuation<Bool, Never>
    }
    /// Builds waiting for a slot, first come first served.
    private var waiting: [Waiter] = []
    /// The id of the next waiter; never reused.
    private var nextWaiter: UInt64 = 0
    /// Until when each variant's destination path is not built again, after
    /// its child timed out.
    private var timedOutUntil: [String: ContinuousClock.Instant] = [:]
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

    /// What the builder holds now, for the builder's tests.
    var load: (running: Int, waiting: Int, inFlight: Int, rememberedTimeouts: Int) {
        (running, waiting.count, inFlight.count, timedOutUntil.count)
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
            // A variant whose child timed out lately is not started again.
            if let until = timedOutUntil[destination] {
                if ContinuousClock.now < until { throw .timedOutRecently }
                timedOutUntil[destination] = nil
            }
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
        guard await acquireSlot() else {
            inFlight[destination] = nil
            return .failure(.slotWaitTimedOut)
        }
        let result = await runChild(transform, key: key, original: original, output: output, at: destination)
        releaseSlot()
        if case .failure(.timedOut) = result { rememberTimeout(of: destination) }
        inFlight[destination] = nil
        return result
    }

    /// Whether the build got a slot: `false` when its wait ran out first, and
    /// then it holds none.
    private func acquireSlot() async -> Bool {
        if running < settings.concurrency {
            running += 1
            return true
        }
        let id = nextWaiter
        nextWaiter += 1
        // The timer is isolated to this actor, so it cannot run until `acquireSlot` suspends, which is after the waiter is appended.
        let timer = Task { [slotWait = settings.slotWait] in
            do { try await Task.sleep(for: slotWait) } catch { return }
            self.expire(waiter: id)
        }
        let granted = await withCheckedContinuation { waiting.append(Waiter(id: id, continuation: $0)) }
        timer.cancel()
        return granted
    }

    /// Takes the waiter out of the queue and fails its wait. Does nothing
    /// when it was granted a slot first: ids are never reused.
    private func expire(waiter id: UInt64) {
        guard let index = waiting.firstIndex(where: { $0.id == id }) else { return }
        waiting.remove(at: index).continuation.resume(returning: false)
    }

    /// `releaseSlot` hands its slot straight to the first waiter, so
    /// `running` does not change then.
    private func releaseSlot() {
        if waiting.isEmpty {
            running -= 1
        } else {
            waiting.removeFirst().continuation.resume(returning: true)
        }
    }

    /// Remembers that `destination`'s child timed out. Expired entries are
    /// dropped first; at the cap, the entry that expires soonest goes.
    private func rememberTimeout(of destination: String) {
        let now = ContinuousClock.now
        timedOutUntil = timedOutUntil.filter { $0.value > now }
        while timedOutUntil.count >= settings.rememberedTimeouts,
            let soonest = timedOutUntil.min(by: { $0.value < $1.value })
        {
            timedOutUntil[soonest.key] = nil
        }
        if settings.rememberedTimeouts > 0 {
            timedOutUntil[destination] = now + settings.retryAfterTimeout
        }
    }

    private func resolvedExecutable() -> String? {
        if let executable { return executable }
        let found = settings.resolveExecutable()
        executable = .some(found)
        return found
    }

    /// Runs one child into a scratch file and renames it into place, or
    /// removes it. The scratch files are `tmp/variants/<key>.<spec>.<16
    /// hex>.<ext>` and `….log` (G7, amended 2026-12-17): never in the key's
    /// directory, so a `purge` emptying it never meets one, and swept at
    /// `serve` boot when a crash left them.
    ///
    /// When the original is gone at the end, whatever the child did, the
    /// build is ``VariantBuildError/originalRemoved`` and nothing it made is
    /// left: not the scratch file, not the variant, and not the key's
    /// directory.
    private func runChild(
        _ transform: ImageTransform, key: AttachmentKey, original: ImageType, output: ImageType,
        at destination: String
    ) async -> Result<Void, VariantBuildError> {
        guard let executable = resolvedExecutable() else {
            return .failure(.spawnFailed(reason: "no executable named vips was found on PATH"))
        }
        let input = layout.publicOriginal(key, original)
        // Purged while this build waited for a slot: no child. Only an
        // optimisation; the look after the rename is what decides.
        guard AttachmentStore.isRegularFile(input) else { return .failure(.originalRemoved) }
        // Development and testing never ran the boot check, so the builder
        // makes its directory itself, every build: a handful of `mkdir`s.
        do {
            try AttachmentStore.makeDirectories(layout.variantScratchDirectory)
        } catch AttachmentError.writeFailed(let path, let reason) {
            return .failure(.storeFailed(path: path, reason: reason))
        } catch {
            return .failure(.storeFailed(path: layout.variantScratchDirectory, reason: "\(error)"))
        }
        let token = Self.token()
        let scratch = layout.variantScratch(key, transform, output, token: token)
        let log = layout.variantScratchLog(key, transform, token: token)
        let outcome = await ChildCommand.run(
            executable,
            arguments: VipsCommand.arguments(for: transform, input: input, output: scratch),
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
            // A purged key's directory is gone, and `rename` never makes a
            // parent: it fails with ENOENT, and the failure path below says
            // `originalRemoved`.
            guard chmod(scratch, 0o600) == 0, rename(scratch, destination) == 0 else {
                failure = .storeFailed(path: destination, reason: String(cString: strerror(errno)))
                break
            }
            // Write, then look (ADR 0084, amended 2026-12-17). `purge` unlinks
            // the original, then lists the directory and removes what it
            // lists; this side renames the variant in, then looks for the
            // original. Each writes before it reads, so one sees the other:
            // if the purge's unlink came before this look, the original is
            // gone here and the variant is taken back out; otherwise the
            // unlink came after this look, so after the rename, and the
            // purge's listing, later still, holds the variant and removes it.
            // No lock, and it holds across processes. Moving this look before
            // the rename reopens the race: a purge between the look and the
            // rename would leave the variant behind. Keep no `await` between
            // the rename and the look.
            guard AttachmentStore.isRegularFile(input) else {
                unlink(destination)
                // Succeeds only when the directory is empty: a purge's
                // `rmdir` may have failed on the variant this build renamed in.
                rmdir(layout.publicDirectory(for: key))
                return .failure(.originalRemoved)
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
        // A failure of a purged original says nothing about the variant: a
        // 404, and a timeout is not remembered.
        guard AttachmentStore.isRegularFile(input) else { return .failure(.originalRemoved) }
        return .failure(failure)
    }

    /// 16 random lowercase hex digits.
    private static func token() -> String {
        let hex = String(UInt64.random(in: .min ... .max), radix: 16)
        return String(repeating: "0", count: 16 - hex.count) + hex
    }
}
