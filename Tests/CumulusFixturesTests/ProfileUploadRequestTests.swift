import CumulusCore
import CumulusData
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

/// The fixture's profile form end to end (#436, #437; ADR 0069 decisions 4,
/// 5, 8, 9 and 11): load the edit page, submit a `multipart/form-data` body
/// with a file and `_method=patch` built by `TestBrowser.multipart`, follow
/// the redirect, and read the stored avatar back from its `/uploads/` URL.
/// The token travels in the body's field only, as a browser with JavaScript
/// off sends it.
///
/// The profile is the fixture's one `Profile` document, so the suite is
/// serialized and empties `profiles` before and after each test; no other
/// suite writes it.
@Suite(
    "Profile upload requests", .serialized,
    .enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })
struct ProfileUploadRequestTests {
    /// The fixture app with `profiles` empty, its database, and its
    /// attachment root.
    private func withProfiles(_ test: (Application, Database, String) async throws -> Void) async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            let db = try #require(app.cumulus.database.current)
            try? await db.mongo[Profile.collection].drop()
            let spool = app.cumulus.uploadSpoolDirectory
            #expect(spool.hasSuffix("tmp/uploads/"))
            let root = String(spool.dropLast("tmp/uploads/".count))
            do {
                try await test(app, db, root)
            } catch {
                try? await db.mongo[Profile.collection].drop()
                throw error
            }
            try? await db.mongo[Profile.collection].drop()
        }
    }

    /// Loads the edit page into `browser` and returns its HTML.
    private func loadEdit(_ app: Application, into browser: inout TestBrowser) async throws -> String {
        var html = ""
        try await app.testing().test(.GET, Routes.profile.editPath().description, headers: browser.headers) {
            response in
            #expect(response.status == .ok)
            browser.absorb(response.headers, body: response.body)
            html = response.body.string
        }
        return html
    }

    /// Submits `form` to `/profile`, expects the 303 to the edit page, and
    /// returns that page's HTML.
    private func submit(
        _ form: (headers: HTTPHeaders, body: ByteBuffer), _ app: Application, _ browser: inout TestBrowser
    ) async throws -> String {
        try await app.testing().test(
            .POST, Routes.profile.path().description, headers: form.headers, body: form.body
        ) { response in
            #expect(response.status == .seeOther)
            #expect(response.headers.first(name: .location) == "/profile/edit")
            browser.absorb(response.headers, body: response.body)
        }
        return try await loadEdit(app, into: &browser)
    }

    /// The text between `start` and the next `end` in `html`, or "".
    private func between(_ start: String, _ end: String, in html: String) -> String {
        guard let from = html.range(of: start)?.upperBound, let to = html[from...].range(of: end)?.lowerBound
        else { return "" }
        return String(html[from..<to])
    }

    @Test("the edit page's multipart form stores an avatar through _method=patch, served from /uploads/")
    func uploadsAFile() async throws {
        try await withProfiles { app, db, _ in
            var browser = TestBrowser()
            let html = try await loadEdit(app, into: &browser)
            #expect(browser.formToken != nil)
            #expect(html.contains(#"enctype="multipart/form-data""#))
            #expect(html.contains(#"<input type="file" name="avatar">"#))
            #expect(!html.contains(#"<img id="avatar""#))
            let form = browser.multipart(
                fields: ["_method": "patch", "name": "Ada"],
                files: [
                    "avatar": .init(filename: "../ada.png", contentType: "image/png", bytes: TestImages.png)
                ])
            #expect(form.headers.first(name: "X-CSRF-Token") == nil)
            let page = try await submit(form, app, &browser)
            #expect(between(#"<p id="notice">"#, "</p>", in: page) == "Saved Ada.")
            let stored = try #require(try await Profile.first(on: db)?.avatar)
            #expect(stored.filename == "ada.png")
            #expect(stored.contentType == .png)
            let src = between(#"<img id="avatar" src=""#, "\"", in: page)
            #expect(src == stored.url.description)
            try await app.testing().test(.GET, src) { response in
                #expect(response.status == .ok)
                #expect(response.headers.first(name: .contentType) == "image/png")
                #expect(Array(response.body.readableBytesView) == TestImages.png)
            }
            #expect(spoolContents(app.cumulus.uploadSpoolDirectory).isEmpty)
        }
    }

    @Test("an empty file input, or none, saves the name and keeps the stored avatar")
    func noFile() async throws {
        try await withProfiles { app, db, _ in
            var browser = TestBrowser()
            _ = try await loadEdit(app, into: &browser)
            let first = browser.multipart(
                fields: ["_method": "patch", "name": "Ada"],
                files: ["avatar": .init(filename: "ada.gif", contentType: "image/gif", bytes: TestImages.gif)]
            )
            _ = try await submit(first, app, &browser)
            let avatar = try #require(try await Profile.first(on: db)?.avatar)

            let empty = browser.multipart(
                fields: ["_method": "patch", "name": "Grace"],
                files: ["avatar": .init(filename: "", contentType: "application/octet-stream", bytes: [])])
            let page = try await submit(empty, app, &browser)
            #expect(between(#"<p id="notice">"#, "</p>", in: page) == "Saved Grace.")
            let none = browser.multipart(fields: ["_method": "patch", "name": "Hedy"])
            _ = try await submit(none, app, &browser)
            let profile = try #require(try await Profile.first(on: db))
            #expect(profile.name == "Hedy")
            #expect(profile.avatar == avatar)
            #expect(await app.cumulus.attachments.exists(avatar))
            #expect(spoolContents(app.cumulus.uploadSpoolDirectory).isEmpty)
        }
    }

    @Test("a file that is not a raster image is the 422 form, whatever it claims to be")
    func contentTypeIsSniffedNotDeclared() async throws {
        try await withProfiles { app, db, root in
            var browser = TestBrowser()
            _ = try await loadEdit(app, into: &browser)
            let html = Array("<!DOCTYPE html><script>alert(1)</script>".utf8)
            for bytes in [html, Array(repeating: 7, count: 1_234)] {
                let form = browser.multipart(
                    fields: ["_method": "patch", "name": "Ada"],
                    files: ["avatar": .init(filename: "x.png", contentType: "image/png", bytes: bytes)])
                try await app.testing().test(
                    .POST, Routes.profile.path().description, headers: form.headers, body: form.body
                ) { response in
                    #expect(response.status == .unprocessableEntity)
                    #expect(
                        response.body.string.contains(
                            "<li>Avatar must be a JPEG, PNG, GIF or WebP image</li>"))
                    #expect(!response.body.string.contains(#"<img id="avatar""#))
                }
            }
            #expect(try await Profile.count(on: db) == 0)
            #expect(((try? FileManager.default.contentsOfDirectory(atPath: root + "public")) ?? []).isEmpty)
            #expect(spoolContents(app.cumulus.uploadSpoolDirectory).isEmpty)
        }
    }
}

/// The token check runs before the action, so this needs no MongoDB.
@Suite("Profile upload token")
struct ProfileUploadTokenTests {
    @Test("without the token the upload is the 422 page")
    func withoutTheTokenIs422() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            let stranger = TestBrowser()
            let form = stranger.multipart(
                fields: ["_method": "patch", "name": "Ada"],
                files: ["avatar": .init(filename: "a.png", contentType: "image/png", bytes: TestImages.png)])
            try await app.testing().test(
                .POST, Routes.profile.path().description, headers: form.headers, body: form.body
            ) { response in
                #expect(response.status == .unprocessableEntity)
            }
            #expect(spoolContents(app.cumulus.uploadSpoolDirectory).isEmpty)
        }
    }
}

/// The names of the files in `directory`; empty when it does not exist.
private func spoolContents(_ directory: String) -> [String] {
    (try? FileManager.default.contentsOfDirectory(atPath: directory)) ?? []
}
