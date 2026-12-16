import CumulusCore
import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusFixtures

/// The fixture's profile form end to end (#436, ADR 0069 decisions 4, 5 and
/// 11): load the edit page, submit a `multipart/form-data` body with a file
/// and `_method=patch` built by `TestBrowser.multipart`, follow the redirect
/// and read the notice. The token travels in the body's field only, as a
/// browser with JavaScript off sends it. No MongoDB: the form has no model.
@Suite("Profile upload requests")
struct ProfileUploadRequestTests {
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
    /// returns the notice that page then shows.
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
        let html = try await loadEdit(app, into: &browser)
        guard let start = html.range(of: #"<p id="notice">"#)?.upperBound,
            let end = html[start...].range(of: "</p>")?.lowerBound
        else { return "" }
        return String(html[start..<end])
    }

    @Test("the edit page's multipart form uploads a file through _method=patch")
    func uploadsAFile() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            var browser = TestBrowser()
            let html = try await loadEdit(app, into: &browser)
            #expect(browser.formToken != nil)
            #expect(html.contains(#"enctype="multipart/form-data""#))
            #expect(html.contains(#"<input type="file" name="avatar">"#))
            let form = browser.multipart(
                fields: ["_method": "patch", "name": "Ada"],
                files: [
                    "avatar": .init(
                        filename: "../ada.png", contentType: "image/png",
                        bytes: Array(repeating: 7, count: 1_234))
                ])
            #expect(form.headers.first(name: "X-CSRF-Token") == nil)
            #expect(try await submit(form, app, &browser) == "Saved Ada with ada.png, 1234 bytes.")
            #expect(spoolContents(app.cumulus.uploadSpoolDirectory).isEmpty)
        }
    }

    @Test("an empty file input, or none, saves with no file")
    func noFile() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            var browser = TestBrowser()
            _ = try await loadEdit(app, into: &browser)
            let empty = browser.multipart(
                fields: ["_method": "patch", "name": "Ada"],
                files: ["avatar": .init(filename: "", contentType: "application/octet-stream", bytes: [])])
            #expect(try await submit(empty, app, &browser) == "Saved Ada with no file.")
            let none = browser.multipart(fields: ["_method": "patch", "name": "Grace"])
            #expect(try await submit(none, app, &browser) == "Saved Grace with no file.")
            #expect(spoolContents(app.cumulus.uploadSpoolDirectory).isEmpty)
        }
    }

    @Test("without the token the upload is the 422 page")
    func withoutTheTokenIs422() async throws {
        try await withApp(configure: CumulusFixtures.configure) { app in
            let stranger = TestBrowser()
            let form = stranger.multipart(
                fields: ["_method": "patch", "name": "Ada"],
                files: ["avatar": .init(filename: "a.png", contentType: "image/png", bytes: [1, 2, 3])])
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
