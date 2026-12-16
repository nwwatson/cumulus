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

/// One upload route: `POST /boot_uploads`, accepting 1 MiB of uploads.
private enum BootUploadRoutes: RouteDefinition {
    static let avatars = Resources(create: BootUploadsController.create).acceptingUploads(upTo: "1mb")
    static var body: some RouteContent { avatars }
}

/// Storage's boot checks (#437, ADR 0082 decision 11, the ADR 0042
/// decision 4 pattern): outside development and testing an unwritable root
/// or an upload route without storage refuses to boot, `assets` excepted;
/// the spool is swept only for `serve`.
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

    @Test("the spool is swept at boot for serve, and not for routes")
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
                try await app.asyncBoot()
                #expect(FileManager.default.fileExists(atPath: spool + "stale") == !swept, "\(arguments)")
            }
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
    }
}
