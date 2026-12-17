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

/// The variant set the serving tests register: one of each transform.
private enum ServingVariant: AttachmentVariant {
    case thumb, wide

    var transform: ImageTransform {
        switch self {
        case .thumb: .fill(width: 96, height: 96, format: .webp(quality: 80))
        case .wide: .limit(width: 768, format: .original)
        }
    }
}

/// `/uploads/` (#437, ADR 0069 decision 7, ADR 0082 decisions 12 and 13):
/// what the middleware serves, with which headers, and everything it
/// refuses before touching the disk. No MongoDB, no vips: a fake `vips`
/// (#438) answers boot's `--version` and records whether a build ran.
@Suite("Attachment serving")
struct AttachmentServingTests {
    /// An application in `environment` with storage at a temporary root,
    /// `ServingVariant` registered, and the variant builder pointed at a
    /// fake `vips` that copies.
    private func withStorage(
        _ environment: Environment = .testing, _ body: (Application, String, FakeVips) async throws -> Void
    ) async throws {
        let fake = try FakeVips()
        defer { fake.remove() }
        try await fake.write(.copy())
        let app = try await Application.make(environment)
        do {
            let root = try app.cumulus.attachments.configureTemporaryRoot(variants: ServingVariant.self)
            try app.cumulus.attachments.useFakeVips(fake)
            try await body(app, root, fake)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("a served attachment has its stored type, nosniff, inline and a cache policy")
    func servedAttachmentHeaders() async throws {
        try await withStorage { app, _, _ in
            let image = try await app.cumulus.attachments.store(
                Data(TestImages.png), filename: "a.png", accepting: .images)
            var etag: String?
            try await app.testing().test(.GET, image.url.description) { response in
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .contentType) == "image/png")
                #expect(response.headers.first(name: "X-Content-Type-Options") == "nosniff")
                #expect(response.headers.first(name: .contentDisposition) == "inline")
                #expect(response.headers.first(name: .cacheControl) == "no-cache")
                #expect(Array(response.body.readableBytesView) == TestImages.png)
                etag = response.headers.first(name: .eTag)
            }
            let tag = try #require(etag)
            try await app.testing().test(.GET, image.url.description, headers: ["If-None-Match": tag]) {
                response in
                #expect(response.status == .notModified)
            }
            let webp = try await app.cumulus.attachments.store(
                Data(TestImages.webp), filename: "a.webp", accepting: .images)
            try await app.testing().test(.GET, webp.url.description) { response in
                #expect(response.headers.first(name: .contentType) == "image/webp")
            }
        }
        // Outside development and testing, the long cache (ADR 0082 decision 13).
        try await withStorage(Environment(name: "staging", arguments: ["App"])) { app, _, _ in
            let image = try await app.cumulus.attachments.store(
                Data(TestImages.jpeg), filename: "a.jpg", accepting: .images)
            try await app.testing().test(.GET, image.url.description) { response in
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .contentType) == "image/jpeg")
                #expect(response.headers.first(name: .cacheControl) == "public, max-age=31536000, immutable")
            }
        }
    }

    @Test("a /uploads/ path outside the grammar is a 404 that never reaches a file")
    func uploadsPathCannotTraverse() async throws {
        try await withStorage { app, root, _ in
            let image = try await app.cumulus.attachments.store(
                Data(TestImages.png), filename: "a.png", accepting: .images)
            let canary = Data("CANARY".utf8)
            try canary.write(to: URL(fileURLWithPath: root + "canary.png"))
            try canary.write(to: URL(fileURLWithPath: root + "public/canary.png"))
            let key = image.key.description
            for path in [
                "/uploads/../canary.png", "/uploads/%2e%2e/canary.png", "/uploads/\(key)/..%2Fcanary.png",
                "/uploads/\(key)%2Foriginal.png", "/uploads/\(key)//original.png",
                "/uploads//\(key)/original.png",
                "/uploads/\(key.dropLast())/original.png", "/uploads/\(key)/original.png%00",
                "/uploads/\(key)/original.svg", "/uploads/\(key.uppercased())/original.png",
                "/uploads/canary.png", "/uploads/\(key)/../../canary.png", "/uploads/",
            ] {
                try await app.testing().test(.GET, path) { response in
                    #expect(response.status == .notFound, "\(path)")
                    #expect(!response.body.string.contains("CANARY"), "\(path)")
                }
            }
            try await app.testing().test(.POST, image.url.description) { response in
                #expect(response.status == .notFound)
            }
            try await app.testing().test(.GET, image.url.description) { response in
                #expect(response.status == .ok)
            }
        }
    }

    @Test("a private file's key is never served from /uploads/")
    func uploadsNeverServesPrivate() async throws {
        try await withStorage { app, _, _ in
            let file = try await app.cumulus.attachments.storePrivate(
                Data(TestImages.jpeg), filename: "a.jpg", contentType: .jpeg)
            for name in ["original", "original.zip", "original.jpg", "limit-w768.jpg"] {
                try await app.testing().test(.GET, "/uploads/\(file.key)/\(name)") { response in
                    #expect(response.status == .notFound, "\(name)")
                }
            }
            let forged = CumulusCore.Attachment(
                key: file.key, filename: "a.jpg", contentType: .jpeg, byteSize: 1)
            #expect(await app.cumulus.attachments.exists(forged) == false)
        }
    }

    @Test("a well-formed spec outside the registered set is a 404; a registered one on disk is served")
    func unregisteredVariantIs404() async throws {
        try await withStorage { app, root, fake in
            let image = try await app.cumulus.attachments.store(
                Data(TestImages.png), filename: "a.png", accepting: .images)
            let key = image.key.description
            let directory = "\(root)public/\(key.prefix(2))/\(key.dropFirst(2).prefix(2))/\(key)/"
            let before = try FileManager.default.contentsOfDirectory(atPath: directory)
            try await app.testing().test(.GET, "/uploads/\(image.key)/limit-w9999-webp80.webp") { response in
                #expect(response.status == .notFound)
            }
            try await app.testing().test(.GET, "/uploads/\(image.key)/fill-96x96-webp80.png") { response in
                #expect(response.status == .notFound)  // registered spec, wrong extension
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory) == before)
            #expect(!fake.exists("count"))  // vips never ran

            // A variant already on disk (what the builder leaves) is served.
            let variant = Data(TestImages.webp)
            try variant.write(to: URL(fileURLWithPath: directory + "fill-96x96-webp80.webp"))
            try await app.testing().test(.GET, image.url(ServingVariant.thumb).description) { response in
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .contentType) == "image/webp")
                #expect(response.headers.first(name: "X-Content-Type-Options") == "nosniff")
                #expect(Data(response.body.readableBytesView) == variant)
            }
        }
    }

    @Test("a variant on disk without its original is a 404")
    func variantWithoutItsOriginalIs404() async throws {
        try await withStorage { app, root, fake in
            let image = try await app.cumulus.attachments.store(
                Data(TestImages.png), filename: "a.png", accepting: .images)
            let layout = DiskLayout(root: root)
            let directory = layout.publicDirectory(for: image.key)
            // What a build racing a purge could leave: a registered variant
            // and an unregistered one, by hand, with no builder involved.
            try Data(TestImages.webp).write(to: URL(fileURLWithPath: directory + "fill-96x96-webp80.webp"))
            try Data(TestImages.webp).write(to: URL(fileURLWithPath: directory + "limit-w9999-webp80.webp"))
            let registered = image.url(ServingVariant.thumb).description
            let unregistered = "/uploads/\(image.key)/limit-w9999-webp80.webp"
            for url in [registered, unregistered] {
                #expect(try await app.testing().sendRequest(.GET, url).status == .ok, "\(url)")
            }
            #expect(unlink(layout.publicOriginal(image.key, .png)) == 0)
            for url in [registered, unregistered] {
                try await app.testing().test(.GET, url) { response in
                    #expect(response.status == .notFound, "\(url)")
                    #expect(response.body.readableBytes == 0, "\(url)")
                }
            }
            #expect(!fake.exists("count"))  // vips never ran
        }
    }

    @Test("without vips, a registered variant not on disk serves the original in testing")
    func variantFallsBackToOriginalWithoutVipsInDevelopment() async throws {
        // Outside development and testing this state is refused at boot
        // (`bootRefusesWithoutVips`), so only the testing half remains.
        try await withStorage { app, _, _ in
            try app.cumulus.attachments.useVariantBuilder(
                VariantBuilderSettings(
                    executable: .absent, timeout: .seconds(30), concurrency: 2, versionTimeout: .seconds(5)))
            let image = try await app.cumulus.attachments.store(
                Data(TestImages.gif), filename: "a.gif", accepting: .images)
            for variant in [ServingVariant.thumb, .wide] {
                try await app.testing().test(.GET, image.url(variant).description) { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.first(name: .contentType) == "image/gif")
                    #expect(response.headers.first(name: .cacheControl) == "no-cache")
                    #expect(Array(response.body.readableBytesView) == TestImages.gif)
                }
            }
            #expect(image.url(ServingVariant.wide).description.hasSuffix("/limit-w768.gif"))
        }
    }

    @Test("paths outside /uploads/ reach the next responder")
    func otherPathsFallThrough() async throws {
        try await withStorage { app, _, _ in
            app.get("uploadsish") { _ in "next" }
            try await app.testing().test(.GET, "/uploadsish") { response in
                #expect(response.body.string == "next")
            }
        }
    }
}
