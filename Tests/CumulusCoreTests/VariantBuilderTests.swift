import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#endif

/// Six registered sizes, so six different variants can be asked for at once.
private enum BuilderVariant: AttachmentVariant {
    case a, b, c, d, e, f

    var transform: ImageTransform {
        switch self {
        case .a: .limit(width: 100, format: .webp(quality: 80))
        case .b: .limit(width: 200, format: .webp(quality: 80))
        case .c: .limit(width: 300, format: .webp(quality: 80))
        case .d: .fill(width: 40, height: 40, format: .webp(quality: 80))
        case .e: .fill(width: 50, height: 50, format: .original)
        case .f: .limit(width: 600, format: .original)
        }
    }
}

/// The variant builder's own behaviour through a fake `vips` (#438, ADR
/// 0069 decision 6, ADR 0084 decisions G4, G5 and G7): coalescing, the
/// concurrency bound, the timeout and kill, failure cleanup and the child's
/// environment. No real vips is needed: every test here runs on a host
/// without it.
@Suite("Variant builder")
struct VariantBuilderTests {
    /// An application in testing with `BuilderVariant` registered at a
    /// temporary root and the builder pointed at a fresh fake in `mode`.
    private func withFake(
        _ mode: FakeVips.Mode, timeout: Duration = .seconds(30), concurrency: Int = 2,
        slotWait: Duration = .seconds(10), retryAfterTimeout: Duration = .seconds(600),
        rememberedTimeouts: Int = 64,
        _ body: (Application, String, FakeVips) async throws -> Void
    ) async throws {
        let fake = try FakeVips()
        defer { fake.remove() }
        try await fake.write(mode)
        let app = try await Application.make(.testing)
        do {
            let root = try app.cumulus.attachments.configureTemporaryRoot(variants: BuilderVariant.self)
            try app.cumulus.attachments.useFakeVips(
                fake, timeout: timeout, concurrency: concurrency, slotWait: slotWait,
                retryAfterTimeout: retryAfterTimeout, rememberedTimeouts: rememberedTimeouts)
            _ = try app.testing()
            try await body(app, root, fake)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func storePNG(_ app: Application) async throws -> CumulusCore.Attachment {
        try await app.cumulus.attachments.store(Data(TestImages.png), filename: "a.png", accepting: .images)
    }

    @Test("eight concurrent requests for one variant build it once")
    func concurrentVariantRequestsBuildOnce() async throws {
        try await withFake(.copy(milliseconds: 300)) { app, root, fake in
            let image = try await storePNG(app)
            let url = image.url(BuilderVariant.a).description
            let statuses = try await withThrowingTaskGroup(of: (HTTPStatus, String?).self) { group in
                for _ in 0..<8 {
                    group.addTask {
                        let response = try await app.testing().sendRequest(.GET, url)
                        return (response.status, response.headers.first(name: .contentType))
                    }
                }
                return try await group.reduce(into: []) { $0.append($1) }
            }
            #expect(statuses.count == 8)
            #expect(statuses.allSatisfy { $0.0 == .ok && $0.1 == "image/webp" })
            #expect(fake.lines("count").count == 1)
            #expect(try keyDirectoryContents(root, image.key) == ["limit-w100-webp80.webp", "original.png"])
            // Mode 0600, as the store writes originals, whatever vips' umask made.
            let variant = DiskLayout(root: root).publicDirectory(for: image.key) + "limit-w100-webp80.webp"
            let mode = try FileManager.default.attributesOfItem(atPath: variant)[.posixPermissions] as? Int
            #expect(mode == 0o600)
            #expect(scratchContents(root) == [])
        }
    }

    @Test("at most N builds run at once")
    func buildsAreBoundedToTheLimit() async throws {
        try await withFake(.copy(milliseconds: 300), concurrency: 2) { app, root, fake in
            let image = try await storePNG(app)
            let statuses = try await withThrowingTaskGroup(of: HTTPStatus.self) { group in
                for variant in BuilderVariant.allCases {
                    let url = image.url(variant).description
                    group.addTask { try await app.testing().sendRequest(.GET, url).status }
                }
                return try await group.reduce(into: []) { $0.append($1) }
            }
            #expect(statuses == Array(repeating: .ok, count: 6))
            #expect(fake.lines("count").count == 6)
            let peaks = fake.lines("peaks").compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            #expect(peaks.count == 6)
            #expect(peaks.max() == 2, "\(peaks)")
            #expect(try keyDirectoryContents(root, image.key).count == 7)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            let load = await builder.load
            #expect(load == (0, 0, 0, 0), "\(load)")
        }
    }

    @Test("a hung vips is killed at the timeout: 503, nothing left, and the server keeps answering")
    func hungVipsIsKilled() async throws {
        // No wall-clock bound (#582): the 503 together with the remembered
        // timeout in the builder's load is what proves the timeout fired,
        // rather than the child finishing. The 2 s timeout only has to
        // outlast the fake's first line, which records its pid.
        try await withFake(.hang, timeout: .seconds(2)) { app, root, fake in
            let image = try await storePNG(app)
            let url = image.url(BuilderVariant.a).description
            let hung = Task { try await app.testing().sendRequest(.GET, url).status }
            // While the child hangs, the original is served.
            try #require(await waitFor("the fake recorded its pid") { fake.exists("pid") })
            #expect(try await app.testing().sendRequest(.GET, image.url.description).status == .ok)
            #expect(try await hung.value == .serviceUnavailable)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            let load = await builder.load
            #expect(load == (0, 0, 0, 1), "\(load)")

            let pid = try #require(fake.lines("pid").first.flatMap { pid_t($0) })
            let gone = try await waitFor("pid \(pid) is gone") { kill(pid, 0) == -1 && errno == ESRCH }
            #expect(gone)
            #expect(try keyDirectoryContents(root, image.key) == ["original.png"])
            #expect(scratchContents(root) == [])
        }
    }

    @Test(
        "a failed build is the 500 page, leaves only the original, and the next request tries again",
        arguments: [FakeVips.Mode.fail, .die, .empty])
    func failedBuildLeavesNoVariant(mode: FakeVips.Mode) async throws {
        try await withFake(mode) { app, root, fake in
            let image = try await storePNG(app)
            let url = image.url(BuilderVariant.a).description
            for attempt in 1...2 {
                #expect(try await app.testing().sendRequest(.GET, url).status == .internalServerError)
                #expect(fake.lines("count").count == attempt)
                #expect(try keyDirectoryContents(root, image.key) == ["original.png"])
                #expect(scratchContents(root) == [])
            }
            let builder = try #require(app.cumulus.attachments.configuration).builder
            let load = await builder.load
            #expect(load.rememberedTimeouts == 0)
        }
    }

    @Test("a vips that is gone after the first build is the 500 page, and a restored one builds")
    func missingExecutableLeavesNoVariant() async throws {
        try await withFake(.copy()) { app, root, fake in
            let image = try await storePNG(app)
            #expect(
                try await app.testing().sendRequest(.GET, image.url(BuilderVariant.a).description).status
                    == .ok)
            try FileManager.default.removeItem(atPath: fake.path)
            let url = image.url(BuilderVariant.b).description
            #expect(try await app.testing().sendRequest(.GET, url).status == .internalServerError)
            #expect(try keyDirectoryContents(root, image.key) == ["limit-w100-webp80.webp", "original.png"])
            try await fake.write(.copy())
            #expect(try await app.testing().sendRequest(.GET, url).status == .ok)
        }
    }

    @Test("the child gets the four fixed variables and none of the server's")
    func childEnvironmentCarriesNoSecrets() async throws {
        // The server's own variables (PATH, HOME, and in production the
        // secrets) stand in for a secret. Never `setenv` here: on Linux,
        // corelibs' `Process.run()` on another test's thread reads `environ`
        // while `setenv` may move it, and the test process crashes.
        let fixed: Set = ["VIPS_CONCURRENCY", "VIPS_BLOCK_UNTRUSTED", "TMPDIR", "LANG"]
        let addedByShell: Set = ["PWD", "SHLVL", "_", "OLDPWD"]
        let servers = Set(ProcessInfo.processInfo.environment.keys).subtracting(fixed).subtracting(
            addedByShell)
        #expect(servers.contains("PATH"))
        try await withFake(.env) { app, root, fake in
            let image = try await storePNG(app)
            #expect(
                try await app.testing().sendRequest(.GET, image.url(BuilderVariant.a).description).status
                    == .ok)
            let lines = fake.lines("env.last")
            let keys = Set(lines.compactMap { $0.split(separator: "=", maxSplits: 1).first.map(String.init) })
            #expect(keys.isDisjoint(with: servers), "\(keys.intersection(servers))")
            // What /bin/sh adds by itself is allowed; nothing else is.
            #expect(keys.subtracting(addedByShell) == fixed, "\(lines)")
            #expect(lines.contains("VIPS_CONCURRENCY=1"))
            #expect(lines.contains("VIPS_BLOCK_UNTRUSTED=1"))
            #expect(lines.contains("LANG=C"))
            #expect(lines.contains("TMPDIR=\(root)tmp/"))
        }
    }

    @Test("a failed build's log text is one line, whatever vips wrote")
    func buildErrorDescriptionIsOneLine() {
        let error = VariantBuildError.exited(
            status: 1,
            stderr:
                "\n(vips:7): VIPS-WARNING **: error in tile 0 x 8\n\nVipsJpeg: Premature end of input file\n")
        #expect(
            error.description
                == "vips exited with status 1: (vips:7): VIPS-WARNING **: error in tile 0 x 8 | VipsJpeg: Premature end of input file"
        )
        #expect(
            VariantBuildError.signalled(signal: 9, stderr: "").description == "vips was ended by signal 9")
    }

    @Test("a request that goes away does not cancel the build others wait on")
    func aCancelledRequestDoesNotCancelTheBuild() async throws {
        try await withFake(.copy(milliseconds: 500)) { app, root, fake in
            let image = try await storePNG(app)
            let url = image.url(BuilderVariant.a).description
            let first = Task { try await app.testing().sendRequest(.GET, url) }
            while fake.lines("count").isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            first.cancel()
            let second = try await app.testing().sendRequest(.GET, url)
            #expect(second.status == .ok)
            #expect(fake.lines("count").count == 1)
            #expect(try keyDirectoryContents(root, image.key) == ["limit-w100-webp80.webp", "original.png"])
            _ = try? await first.value
        }
    }

    // MARK: Slot wait and timeout memory (#535, ADR 0084 amended 2026-12-16)

    /// Waits until `fake` has `count` lines in `pids`; fails the test after
    /// 30 s rather than hanging.
    private func waitForPids(_ fake: FakeVips, _ count: Int) async throws {
        let started = ContinuousClock.now
        while fake.lines("pids").count < count, ContinuousClock.now - started < .seconds(30) {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(
            fake.lines("pids").count >= count, "\(fake.lines("pids").count) of \(count) children started")
    }

    /// Ends every hung child the fake started.
    private func killHung(_ fake: FakeVips) {
        for line in fake.lines("pids") {
            if let pid = pid_t(line) { kill(pid, SIGKILL) }
        }
    }

    /// What the builder says about one variant: `nil` when it built.
    private func outcome(
        _ builder: VariantBuilder, _ variant: BuilderVariant, _ key: AttachmentKey
    ) async -> VariantBuildError? {
        do throws(VariantBuildError) {
            try await builder.build(variant.transform, key: key, original: .png)
            return nil
        } catch {
            return error
        }
    }

    @Test("a hung variant does not stall builds of other variants beyond the slot wait")
    func aHungVariantDoesNotStallOthersPastTheDeadline() async throws {
        try await withFake(
            .hangOn(specs: ["limit-w100-webp80", "limit-w200-webp80"]), slotWait: .milliseconds(50)
        ) {
            app, root, fake in
            defer { killHung(fake) }
            let image = try await storePNG(app)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            let a = Task {
                try await app.testing().sendRequest(.GET, image.url(BuilderVariant.a).description).status
            }
            let b = Task {
                try await app.testing().sendRequest(.GET, image.url(BuilderVariant.b).description).status
            }
            try await waitForPids(fake, 2)

            let c = image.url(BuilderVariant.c).description
            #expect(try await app.testing().sendRequest(.GET, c).status == .serviceUnavailable)
            // No child ran for c. a's and b's lines are not counted: a loaded child
            // may not have written its line yet (#556). That a and b were still
            // building when c was answered is the `load` below.
            #expect(
                fake.lines("count").filter {
                    !$0.contains("limit-w100-webp80") && !$0.contains("limit-w200-webp80")
                }.isEmpty)
            let during = await builder.load
            #expect(during == (2, 0, 2, 0), "\(during)")

            killHung(fake)
            #expect(try await a.value == .internalServerError)
            #expect(try await b.value == .internalServerError)
            let after = await builder.load
            #expect(after == (0, 0, 0, 0), "\(after)")
            // A slot-wait failure is not remembered, and both slots came back.
            #expect(try await app.testing().sendRequest(.GET, c).status == .ok)
        }
    }

    @Test("the slot queue's deadline fires, and leaves no build orphaned or counted twice")
    func theSlotQueueDeadlineFires() async throws {
        try await withFake(.hangOn(specs: ["limit-w100-webp80"]), concurrency: 1, slotWait: .milliseconds(50))
        {
            app, root, fake in
            defer { killHung(fake) }
            let image = try await storePNG(app)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            let key = image.key
            let a = Task { await outcome(builder, .a, key) }
            try await waitForPids(fake, 1)

            // Three variants and a second request for one of them.
            let waited = await withTaskGroup(of: VariantBuildError?.self) { group in
                for variant in [BuilderVariant.b, .c, .d, .d] {
                    group.addTask { await outcome(builder, variant, key) }
                }
                return await group.reduce(into: []) { $0.append($1) }
            }
            #expect(waited.count == 4)
            #expect(waited.allSatisfy { $0 == .slotWaitTimedOut }, "\(waited)")
            // No child ran for b, c or d: each would have written a `count` line.
            // a's line is not counted: the fake records its pid before it writes
            // `count`, so a loaded child may not have written it yet (#556).
            #expect(fake.lines("count").filter { !$0.contains("limit-w100-webp80") }.isEmpty)
            let during = await builder.load
            #expect(during == (1, 0, 1, 0), "\(during)")

            killHung(fake)
            if case .signalled(9, _) = await a.value {} else { Issue.record("a: expected .signalled(9)") }
            let after = await builder.load
            #expect(after == (0, 0, 0, 0), "\(after)")
            for variant in [BuilderVariant.b, .c] {
                let status = try await app.testing().sendRequest(.GET, image.url(variant).description).status
                #expect(status == .ok)
            }
        }
    }

    @Test("a timed-out variant is not rebuilt within the period")
    func aTimedOutVariantIsNotRebuiltWithinThePeriod() async throws {
        try await withFake(
            .hangOn(specs: ["limit-w100-webp80"]), timeout: .seconds(1),
            retryAfterTimeout: .seconds(60)
        ) { app, root, fake in
            defer { killHung(fake) }
            let image = try await storePNG(app)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            #expect(await outcome(builder, .a, image.key) == .timedOut)
            try await waitForPids(fake, 1)
            #expect(fake.lines("pids").count == 1)

            let url = image.url(BuilderVariant.a).description
            let statuses = try await withThrowingTaskGroup(of: HTTPStatus.self) { group in
                for _ in 0..<9 {
                    group.addTask { try await app.testing().sendRequest(.GET, url).status }
                }
                return try await group.reduce(into: []) { $0.append($1) }
            }
            #expect(statuses == Array(repeating: .serviceUnavailable, count: 9))
            #expect(await outcome(builder, .a, image.key) == .timedOutRecently)
            #expect(fake.lines("pids").count == 1)
            // At most one: a child killed under load can die before it writes its
            // `count` line. `pids` above is what proves a single child (#556).
            #expect(fake.lines("count").filter { $0.contains("limit-w100-webp80") }.count <= 1)
            let load = await builder.load
            #expect(load.running == 0 && load.rememberedTimeouts == 1, "\(load)")
            // The memory is per variant.
            let other = try await app.testing().sendRequest(.GET, image.url(BuilderVariant.b).description)
            #expect(other.status == .ok)
        }
    }

    @Test("a timed-out variant is tried again after the period")
    func aTimedOutVariantIsTriedAgainAfterThePeriod() async throws {
        try await withFake(
            .hangOn(specs: ["limit-w100-webp80"]), timeout: .seconds(1),
            retryAfterTimeout: .milliseconds(100)
        ) { app, root, fake in
            defer { killHung(fake) }
            let image = try await storePNG(app)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            #expect(await outcome(builder, .a, image.key) == .timedOut)
            try await Task.sleep(for: .milliseconds(150))
            #expect(await outcome(builder, .a, image.key) == .timedOut)
            try await waitForPids(fake, 2)
            #expect(fake.lines("pids").count == 2)
        }
    }

    @Test("the timeout memory is bounded: the entry that expires soonest goes")
    func rememberedTimeoutsAreBounded() async throws {
        try await withFake(
            .hangOn(specs: ["limit-w100-webp80", "limit-w200-webp80", "limit-w300-webp80"]),
            timeout: .seconds(1), concurrency: 1, retryAfterTimeout: .seconds(60),
            rememberedTimeouts: 2
        ) { app, root, fake in
            defer { killHung(fake) }
            let image = try await storePNG(app)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            for variant in [BuilderVariant.a, .b, .c] {
                #expect(await outcome(builder, variant, image.key) == .timedOut)
            }
            #expect(await builder.load.rememberedTimeouts == 2)
            #expect(await outcome(builder, .b, image.key) == .timedOutRecently)
            #expect(await outcome(builder, .c, image.key) == .timedOutRecently)
            // a, the oldest, was dropped.
            #expect(await outcome(builder, .a, image.key) == .timedOut)
            try await waitForPids(fake, 4)
            #expect(fake.lines("pids").count == 4)
        }
    }

    @Test("grants and expiries mix without losing a slot")
    func grantsAndExpiriesMixWithoutLosingASlot() async throws {
        for wait in [0, 1, 20, 40, 80, 160] {
            try await withFake(
                .copy(milliseconds: 20), concurrency: 2, slotWait: .milliseconds(wait)
            ) { app, root, fake in
                var keys: [AttachmentKey] = []
                for _ in 0..<40 { keys.append(try await storePNG(app).key) }
                let builder = try #require(app.cumulus.attachments.configuration).builder
                var built = 0
                for round in 0..<3 {
                    // Two requests for each key's variant, which coalesce.
                    let outcomes = await withTaskGroup(of: VariantBuildError?.self) { group in
                        for key in keys {
                            for _ in 0..<2 { group.addTask { await outcome(builder, .a, key) } }
                        }
                        return await group.reduce(into: []) { $0.append($1) }
                    }
                    #expect(outcomes.count == 80)
                    #expect(
                        outcomes.allSatisfy { $0 == nil || $0 == .slotWaitTimedOut },
                        "wait \(wait) ms, round \(round): \(outcomes)")
                    let load = await builder.load
                    #expect(load == (0, 0, 0, 0), "wait \(wait) ms, round \(round): \(load)")
                    // Every child that ran left its variant, and the next round starts clean.
                    var onDisk = 0
                    for key in keys {
                        let path = DiskLayout(root: root).publicDirectory(for: key) + "limit-w100-webp80.webp"
                        if FileManager.default.fileExists(atPath: path) {
                            onDisk += 1
                            try FileManager.default.removeItem(atPath: path)
                        }
                    }
                    built += onDisk
                    #expect(
                        fake.lines("count").count == built,
                        "wait \(wait) ms, round \(round): \(fake.lines("count").count) children, \(built) variants"
                    )
                }
            }
        }
    }

    // MARK: A purge racing a build (#536, ADR 0084 amended 2026-12-17)

    /// Waits until the builder has `count` builds waiting for a slot; fails
    /// the test after 30 s rather than hanging.
    private func waitForWaiting(_ builder: VariantBuilder, _ count: Int) async throws {
        let started = ContinuousClock.now
        while await builder.load.waiting < count, ContinuousClock.now - started < .seconds(30) {
            try await Task.sleep(for: .milliseconds(10))
        }
        let waiting = await builder.load.waiting
        try #require(waiting >= count, "\(waiting) of \(count) builds waiting")
    }

    @Test("a purge during a build is a 404 and leaves nothing")
    func aPurgeDuringABuildLeavesNothing() async throws {
        try await withFake(.hold) { app, root, fake in
            defer { fake.release() }
            let image = try await storePNG(app)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            let directory = DiskLayout(root: root).publicDirectory(for: image.key)
            let url = image.url(BuilderVariant.a).description
            let request = Task { try await app.testing().sendRequest(.GET, url).status }
            // The child has the input: the purge lands mid-build.
            try await waitForPids(fake, 1)
            await app.cumulus.attachments.purge(image)
            #expect(!FileManager.default.fileExists(atPath: directory))
            fake.release()
            // The child wrote its output; the rename found no directory.
            #expect(try await request.value == .notFound)
            #expect(!FileManager.default.fileExists(atPath: directory))
            #expect(scratchContents(root) == [])
            #expect(try await app.testing().sendRequest(.GET, url).status == .notFound)
            #expect(try await app.testing().sendRequest(.GET, image.url.description).status == .notFound)
            #expect(fake.lines("count").count == 1)
            let load = await builder.load
            #expect(load == (0, 0, 0, 0), "\(load)")
        }
    }

    @Test("an original removed during a build: the variant is taken back out")
    func anOriginalRemovedDuringABuildTakesTheVariantOut() async throws {
        try await withFake(.hold) { app, root, fake in
            defer { fake.release() }
            let image = try await storePNG(app)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            let layout = DiskLayout(root: root)
            let directory = layout.publicDirectory(for: image.key)
            let url = image.url(BuilderVariant.a).description
            let request = Task { try await app.testing().sendRequest(.GET, url).status }
            try await waitForPids(fake, 1)
            // A purge that has unlinked the original and listed the directory,
            // but not yet removed it: the rename succeeds, and the builder's
            // look after it must undo it.
            #expect(unlink(layout.publicOriginal(image.key, .png)) == 0)
            #expect(try keyDirectoryContents(root, image.key) == [])
            fake.release()
            #expect(try await request.value == .notFound)
            #expect(!FileManager.default.fileExists(atPath: directory))
            #expect(scratchContents(root) == [])
            #expect(try await app.testing().sendRequest(.GET, url).status == .notFound)
            let load = await builder.load
            #expect(load == (0, 0, 0, 0), "\(load)")
        }
    }

    @Test("a purge while a build waits for a slot starts no child")
    func aPurgeWhileABuildWaitsStartsNoChild() async throws {
        try await withFake(.hangOn(specs: ["limit-w100-webp80"]), concurrency: 1) { app, root, fake in
            defer { killHung(fake) }
            let image = try await storePNG(app)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            let a = Task {
                try await app.testing().sendRequest(.GET, image.url(BuilderVariant.a).description).status
            }
            try await waitForPids(fake, 1)
            let b = Task {
                try await app.testing().sendRequest(.GET, image.url(BuilderVariant.b).description).status
            }
            try await waitForWaiting(builder, 1)
            await app.cumulus.attachments.purge(image)
            killHung(fake)
            // a's child was signalled, and its original is gone: not the 500 page.
            #expect(try await a.value == .notFound)
            #expect(try await b.value == .notFound)
            // No child for b: one would have written its `count` line before b
            // was answered. a's line is not counted: a child killed under load
            // can die before it writes one.
            #expect(fake.lines("count").filter { $0.contains("limit-w200-webp80") }.isEmpty)
            #expect(scratchContents(root) == [])
            let load = await builder.load
            #expect(load == (0, 0, 0, 0), "\(load)")
        }
    }

    @Test("a timed-out build of a purged image is not remembered")
    func aTimedOutBuildOfAPurgedImageIsNotRemembered() async throws {
        try await withFake(.hangOn(specs: ["limit-w100-webp80"]), timeout: .seconds(5)) { app, root, fake in
            defer { killHung(fake) }
            let image = try await storePNG(app)
            let builder = try #require(app.cumulus.attachments.configuration).builder
            let key = image.key
            let a = Task { await outcome(builder, .a, key) }
            try await waitForPids(fake, 1)
            await app.cumulus.attachments.purge(image)
            #expect(await a.value == .originalRemoved)
            let load = await builder.load
            #expect(load == (0, 0, 0, 0), "\(load)")
            #expect(scratchContents(root) == [])
        }
    }
}
