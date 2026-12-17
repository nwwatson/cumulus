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
        _ body: (Application, String, FakeVips) async throws -> Void
    ) async throws {
        let fake = try FakeVips()
        defer { fake.remove() }
        try fake.write(mode)
        let app = try await Application.make(.testing)
        do {
            let root = try app.cumulus.attachments.configureTemporaryRoot(variants: BuilderVariant.self)
            try app.cumulus.attachments.useFakeVips(fake, timeout: timeout, concurrency: concurrency)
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
        }
    }

    @Test("a hung vips is killed at the timeout: 503, nothing left, and the server keeps answering")
    func hungVipsIsKilled() async throws {
        try await withFake(.hang, timeout: .milliseconds(500)) { app, root, fake in
            let image = try await storePNG(app)
            let url = image.url(BuilderVariant.a).description
            let started = ContinuousClock.now
            let hung = Task { try await app.testing().sendRequest(.GET, url).status }
            // While the child hangs, the original is served.
            while !fake.exists("pid"), ContinuousClock.now - started < .seconds(5) {
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(try await app.testing().sendRequest(.GET, image.url.description).status == .ok)
            #expect(try await hung.value == .serviceUnavailable)
            #expect(ContinuousClock.now - started < .seconds(5))

            let pid = try #require(fake.lines("pid").first.flatMap { pid_t($0) })
            var gone = false
            for _ in 0..<100 {
                if kill(pid, 0) == -1, errno == ESRCH {
                    gone = true
                    break
                }
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(gone, "pid \(pid) still exists")
            #expect(try keyDirectoryContents(root, image.key) == ["original.png"])

            // Not cached as a failure: with a working vips the same URL builds.
            try fake.write(.copy())
            let response = try await app.testing().sendRequest(.GET, url)
            #expect(response.status == .ok)
            #expect(try keyDirectoryContents(root, image.key) == ["limit-w100-webp80.webp", "original.png"])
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
            }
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
            try fake.write(.copy())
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
}
