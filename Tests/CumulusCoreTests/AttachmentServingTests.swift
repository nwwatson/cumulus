import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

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
/// refuses before touching the disk. No MongoDB, no vips.
@Suite("Attachment serving")
struct AttachmentServingTests {
    /// An application in `environment` with storage at a temporary root and
    /// `ServingVariant` registered.
    private func withStorage(
        _ environment: Environment = .testing, _ body: (Application, String) async throws -> Void
    ) async throws {
        let app = try await Application.make(environment)
        do {
            let root = try app.cumulus.attachments.configureTemporaryRoot(variants: ServingVariant.self)
            try await body(app, root)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("a served attachment has its stored type, nosniff, inline and a cache policy")
    func servedAttachmentHeaders() async throws {
        try await withStorage { app, _ in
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
        try await withStorage(Environment(name: "staging", arguments: ["App"])) { app, _ in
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
        try await withStorage { app, root in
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
        try await withStorage { app, _ in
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
        try await withStorage { app, root in
            let image = try await app.cumulus.attachments.store(
                Data(TestImages.png), filename: "a.png", accepting: .images)
            let directory =
                (root + "public/" + String(image.key.description.prefix(2)) + "/"
                    + String(image.key.description.dropFirst(2).prefix(2)) + "/\(image.key)/")
            let before = try FileManager.default.contentsOfDirectory(atPath: directory)
            try await app.testing().test(.GET, "/uploads/\(image.key)/limit-w9999-webp80.webp") { response in
                #expect(response.status == .notFound)
            }
            try await app.testing().test(.GET, "/uploads/\(image.key)/fill-96x96-webp80.png") { response in
                #expect(response.status == .notFound)  // registered spec, wrong extension
            }
            #expect(try FileManager.default.contentsOfDirectory(atPath: directory) == before)

            // A variant already on disk (what #438's builder will leave) is served.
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

    @Test("a registered variant not on disk serves the original in testing and is a 503 elsewhere")
    func variantFallsBackToOriginalWithoutVipsInDevelopment() async throws {
        try await withStorage { app, _ in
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
        try await withStorage(Environment(name: "production", arguments: ["App"])) { app, _ in
            let image = try await app.cumulus.attachments.store(
                Data(TestImages.gif), filename: "a.gif", accepting: .images)
            try await app.testing().test(.GET, image.url(ServingVariant.thumb).description) { response in
                #expect(response.status == .serviceUnavailable)
            }
        }
    }

    @Test("paths outside /uploads/ reach the next responder")
    func otherPathsFallThrough() async throws {
        try await withStorage { app, _ in
            app.get("uploadsish") { _ in "next" }
            try await app.testing().test(.GET, "/uploadsish") { response in
                #expect(response.body.string == "next")
            }
        }
    }
}
