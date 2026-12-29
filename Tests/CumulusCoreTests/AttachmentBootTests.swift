import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

private struct BootUploadsController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        .redirect(to: BootUploadRoutes.avatars.path())
    }
}

/// One registered size, so boot checks for vips.
private enum BootVariant: AttachmentVariant {
    case card
    var transform: ImageTransform { .limit(width: 400, format: .webp(quality: 80)) }
}

/// One upload route: `POST /boot_uploads`, accepting 1 MiB of uploads.
private enum BootUploadRoutes: RouteDefinition {
    static let avatars = Resources(create: BootUploadsController.create).acceptingUploads(upTo: "1mb")
    static var body: some RouteContent { avatars }
}

/// Storage's boot checks (#437, ADR 0082 decision 11, the ADR 0042
/// decision 4 pattern): outside development and testing an unwritable root
/// or an upload route without storage refuses to boot, `assets` excepted;
/// so does a registered variant set without a working `vips` (#438); the
/// spool is swept only for `serve`.
@Suite("Attachment boot")
struct AttachmentBootTests {
    /// Makes an application in `name` with `arguments`, runs `body`, and
    /// shuts it down.
    private func withEnvironment(
        _ name: String, arguments: [String] = ["App"], _ body: (Application) async throws -> Void
    ) async throws {
        let app = try await Application.make(Environment(name: name, arguments: arguments))
        do {
            try await body(app)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    /// A regular file, removed after `body`: a root under it cannot exist.
    private func withRegularFile(_ body: (String) async throws -> Void) async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "cumulus-boot-file-\(UUID().uuidString)")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        try await body(file.path)
    }

    @Test("outside development and testing, an unwritable root or unconfigured uploads refuse to boot")
    func bootRefusesUnwritableStorage() async throws {
        try await withRegularFile { file in
            try await withEnvironment("production") { app in
                try app.cumulus.attachments.configure(root: file + "/storage/")
                let error = #expect(throws: AttachmentError.self) { _ = try app.testing() }
                guard case .rootNotWritable(let root, _) = error else {
                    Issue.record("unexpected \(String(describing: error))")
                    return
                }
                #expect(root == file + "/storage/")
                #expect(error?.description.contains("not writable") == true)
            }
            // Development and testing are not checked at boot; the store's
            // own error says what is wrong.
            for name in ["development", "testing"] {
                try await withEnvironment(name) { app in
                    try app.cumulus.attachments.configure(root: file + "/storage/")
                    _ = try app.testing()
                }
            }
            // App assets build has no volume.
            try await withEnvironment("production", arguments: ["App", "assets", "build"]) { app in
                try app.cumulus.attachments.configure(root: file + "/storage/")
                _ = try app.testing()
            }
        }

        // An upload route and no storage.
        try await withEnvironment("production") { app in
            app.cumulus.baseURL = try BaseURL("https://example.test")
            try app.cumulus.secrets.configure(reading: String(repeating: "k", count: 64))
            try app.cumulus.routes(BootUploadRoutes.self)
            #expect(
                throws: AttachmentError.uploadRouteWithoutStorage(
                    method: "POST", path: "/boot_uploads", environment: "production")
            ) { _ = try app.testing() }
        }
        try await withEnvironment("production", arguments: ["App", "assets", "build"]) { app in
            try app.cumulus.secrets.configure(reading: String(repeating: "k", count: 64))
            try app.cumulus.routes(BootUploadRoutes.self)
            _ = try app.testing()
        }
        try await withEnvironment("testing") { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(BootUploadRoutes.self)
            _ = try app.testing()
        }
    }

    @Test("a writable root boots in production, its three directories made; configure may follow routes")
    func writableRootBoots() async throws {
        try await withEnvironment("production") { app in
            app.cumulus.baseURL = try BaseURL("https://example.test")
            try app.cumulus.secrets.configure(reading: String(repeating: "k", count: 64))
            try app.cumulus.routes(BootUploadRoutes.self)
            let root = try app.cumulus.attachments.configureTemporaryRoot()
            _ = try app.testing()
            for directory in ["public", "private", "tmp/uploads"] {
                var isDirectory: ObjCBool = false
                #expect(FileManager.default.fileExists(atPath: root + directory, isDirectory: &isDirectory))
                #expect(isDirectory.boolValue, "\(directory)")
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: root + "tmp/uploads").isEmpty)
        }
    }

    @Test("old files in the spool and the variant scratch directory are swept at boot, for serve only")
    func spoolSweepOnlyForServe() async throws {
        for (arguments, swept) in [
            (["App"], true), (["App", "serve"], true), (["App", "serve", "--port", "8081"], true),
            (["App", "routes"], false), (["App", "db", "prepare"], false),
        ] {
            try await withEnvironment("development", arguments: arguments) { app in
                let root = try app.cumulus.attachments.configureTemporaryRoot()
                let spool = root + "tmp/uploads/"
                try FileManager.default.createDirectory(atPath: spool, withIntermediateDirectories: true)
                try Data("left by a crash".utf8).write(to: URL(fileURLWithPath: spool + "stale"))
                // What a build killed with the server leaves (#536).
                let scratch = root + "tmp/variants/"
                let stem = "0123456789abcdef0123456789abcdef.limit-w768-webp80.0123456789abcdef"
                try FileManager.default.createDirectory(atPath: scratch, withIntermediateDirectories: true)
                for name in [stem + ".webp", stem + ".log"] {
                    try Data("left by a crash".utf8).write(to: URL(fileURLWithPath: scratch + name))
                }
                // The files of another server at work on the same root.
                let inFlight = [spool + "uploading", scratch + "building.webp"]
                for path in inFlight { try Data("x".utf8).write(to: URL(fileURLWithPath: path)) }
                let crashed = Date().addingTimeInterval(-AttachmentBootHandler.leftoverAge - 60)
                for path in [spool + "stale", scratch + stem + ".webp", scratch + stem + ".log"] {
                    try FileManager.default.setAttributes([.modificationDate: crashed], ofItemAtPath: path)
                }
                try await app.asyncBoot()
                for path in inFlight {
                    #expect(FileManager.default.fileExists(atPath: path), "\(arguments) \(path)")
                }
                #expect(FileManager.default.fileExists(atPath: spool + "stale") == !swept, "\(arguments)")
                for name in [stem + ".webp", stem + ".log"] {
                    #expect(
                        FileManager.default.fileExists(atPath: scratch + name) == !swept,
                        "\(arguments) \(name)")
                }
            }
        }
    }

    @Test("outside development and testing, a registered variant set without a working vips refuses to boot")
    func bootRefusesWithoutVips() async throws {
        let fake = try FakeVips()
        defer { fake.remove() }
        // Only the hanging row is short: the child never answers, so any value
        // fires and load cannot change the outcome.
        let hangTimeout: Duration = .milliseconds(300)
        let guardTimeout: Duration = .seconds(30)
        // The default is a liveness guard for rows that assert an exit status.
        // The fake forks `/usr/bin/env` before `--version`, so a short value
        // races process start (#557).
        func settings(
            _ executable: VariantBuilderSettings.Executable, versionTimeout: Duration = guardTimeout
        ) -> VariantBuilderSettings {
            VariantBuilderSettings(
                executable: executable, timeout: .seconds(30), concurrency: 2,
                versionTimeout: versionTimeout)
        }
        func expectRefusal(
            _ executable: VariantBuilderSettings.Executable, _ reason: String,
            versionTimeout: Duration = guardTimeout
        ) async throws {
            try await withEnvironment("production") { app in
                try app.cumulus.attachments.configureTemporaryRoot(variants: BootVariant.self)
                try app.cumulus.attachments.useVariantBuilder(
                    settings(executable, versionTimeout: versionTimeout))
                let error = #expect(throws: AttachmentError.self) { _ = try app.testing() }
                guard case .vipsUnavailable(let actual, let environment) = error else {
                    Issue.record("unexpected \(String(describing: error))")
                    return
                }
                #expect(actual.contains(reason), "\(actual)")
                #expect(environment == "production")
            }
        }
        try await expectRefusal(.absent, "no executable named vips")
        try await fake.write(.versionFails)
        try await expectRefusal(.path(fake.path), "exited with status 1")
        try await fake.write(.versionHangs)
        try await expectRefusal(
            .path(fake.path), "did not answer within \(hangTimeout)", versionTimeout: hangTimeout)

        // Boots: no variant set; the assets command; the testing
        // environment; a vips whose --version exits 0.
        try await withEnvironment("production") { app in
            try app.cumulus.attachments.configureTemporaryRoot()
            try app.cumulus.attachments.useVariantBuilder(settings(.absent))
            _ = try app.testing()
        }
        try await withEnvironment("production", arguments: ["App", "assets", "build"]) { app in
            try app.cumulus.attachments.configureTemporaryRoot(variants: BootVariant.self)
            try app.cumulus.attachments.useVariantBuilder(settings(.absent))
            _ = try app.testing()
        }
        try await withEnvironment("testing") { app in
            try app.cumulus.attachments.configureTemporaryRoot(variants: BootVariant.self)
            try app.cumulus.attachments.useVariantBuilder(settings(.absent))
            _ = try app.testing()
        }
        try await fake.write(.copy())
        try await withEnvironment("production") { app in
            try app.cumulus.attachments.configureTemporaryRoot(variants: BootVariant.self)
            try app.cumulus.attachments.useVariantBuilder(settings(.path(fake.path)))
            _ = try app.testing()
        }
    }

    @Test("the refusals name the setting and the fix")
    func descriptions() {
        let unwritable = AttachmentError.rootNotWritable(
            root: "/app/storage/", reason: "Read-only file system")
        #expect(unwritable.description.contains("/app/storage/"))
        #expect(unwritable.description.contains("Read-only file system"))
        let unconfigured = AttachmentError.uploadRouteWithoutStorage(
            method: "PATCH", path: "/profile", environment: "production")
        #expect(unconfigured.description.contains("PATCH /profile"))
        #expect(unconfigured.description.contains("app.cumulus.attachments.configure(root:"))
        let noVips = AttachmentError.vipsUnavailable(
            reason: "no executable named vips was found on PATH", environment: "production")
        #expect(noVips.description.contains("no executable named vips was found on PATH"))
        #expect(noVips.description.contains("production"))
        #expect(noVips.description.contains("libvips-tools"))
        #expect(noVips.description.contains("brew install vips"))
    }
}
