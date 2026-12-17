import CumulusTesting
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs

/// What the upload forms set.
private struct AvatarDraft: Decodable, Sendable {
    var name: String
    var avatar: UploadedFile?
}

/// Logs what an action saw: whether the body was collected in memory, and
/// the decoded file with its spool file's state, including whether the spool
/// name is 32 hex digits and free of the client's filename.
private func logForm(_ req: Request, _ action: String) throws(FormError) -> AvatarDraft {
    req.adminLog("\(action) data=\(req.body.data == nil ? "nil" : "set")")
    let draft = try req.form(AvatarDraft.self)
    guard let file = draft.avatar else {
        req.adminLog("name=\(draft.name) no file")
        return draft
    }
    let spool = req.application.cumulus.uploadSpoolDirectory
    let size = (try? FileManager.default.attributesOfItem(atPath: file.spoolPath)[.size] as? NSNumber)?
        .intValue
    let spoolName = URL(fileURLWithPath: file.spoolPath).lastPathComponent
    let stem = URL(fileURLWithPath: file.filename).deletingPathExtension().lastPathComponent
    let hex32 = spoolName.utf8.count == 32 && spoolName.utf8.allSatisfy("0123456789abcdef".utf8.contains)
    req.adminLog(
        "name=\(draft.name) file=\(file.filename) \(file.byteCount) spooled=\(size == file.byteCount)"
            + " inSpool=\(file.spoolPath.hasPrefix(spool)) hex32=\(hex32) nameFree=\(!spoolName.contains(stem))"
    )
    return draft
}

/// An upload resource. Concrete return types: `some` over a file-private
/// type can hang Swift 6.2.4 (#194).
private struct AvatarsController: Controller {
    func index(_ req: Request) async throws -> String {
        req.adminLog("index")
        return "index"
    }

    func create(_ req: Request) async throws -> FormOutcome {
        let draft = try logForm(req, "create")
        if draft.name == "boom" { throw Abort(.internalServerError) }
        return .redirect(to: UploadRoutes.avatars.path().query(["saved": "1"]))
    }

    func update(_ req: Request, id: String) async throws -> FormOutcome {
        _ = try logForm(req, "update \(id)")
        return .redirect(to: UploadRoutes.avatars.path().query(["saved": "1"]))
    }

    func destroy(_ req: Request, id: String) async throws -> FormOutcome {
        req.adminLog("destroy \(id)")
        return .redirect(to: UploadRoutes.avatars.path().query(["saved": "1"]))
    }
}

/// The same form on a route that does not accept uploads.
private struct PlainFormsController: Controller {
    func index(_ req: Request) async throws -> String {
        req.adminLog("index")
        return "index"
    }

    func create(_ req: Request) async throws -> FormOutcome {
        _ = try logForm(req, "create")
        return .redirect(to: UploadRoutes.plainForms.path().query(["saved": "1"]))
    }
}

/// An upload route with a limit small enough to probe byte by byte.
private struct TinyUploadsController: Controller {
    func index(_ req: Request) async throws -> String {
        req.adminLog("index")
        return "index"
    }

    func create(_ req: Request) async throws -> FormOutcome {
        _ = try logForm(req, "create")
        return .redirect(to: UploadRoutes.tinyUploads.path().query(["saved": "1"]))
    }
}

private enum UploadRoutes: RouteDefinition {
    static let avatars = Resources(
        index: AvatarsController.index, create: AvatarsController.create, update: AvatarsController.update,
        destroy: AvatarsController.destroy
    ).acceptingUploads(upTo: "4mb")
    static let plainForms = Resources(index: PlainFormsController.index, create: PlainFormsController.create)
    static let tinyUploads = Resources(
        index: TinyUploadsController.index, create: TinyUploadsController.create
    )
    .acceptingUploads(upTo: 4_096)

    static var body: some RouteContent {
        avatars
        plainForms
        tinyUploads
    }
}

/// An upload resource with `update` only: `_method=delete` has nowhere to go.
private enum UpdateOnlyUploadRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(update: AvatarsController.update).acceptingUploads(upTo: "4mb")
    }
}

// MARK: Helpers

private let multipart = "multipart/form-data; boundary=x"

/// Boots `routes` with a form-token page and the spool directory in a fresh
/// temp directory, and hands the test the app, the log and that directory.
private func withUploadRoutes<R: RouteDefinition>(
    _ routes: R.Type, _ test: (Application, RouteLog, String) async throws -> Void
) async throws {
    let log = RouteLog()
    try await withSpoolDirectory { spool in
        try await withApp(configure: { app in
            app.storage[AdminLogKey.self] = log
            addFormTokenPage(to: app)
            app.cumulus.uploadSpoolDirectory = spool
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(routes)
        }) { app in
            try await test(app, log, spool)
        }
    }
}

/// A form with a name, a file of `size` bytes of `A` and `extra` parts.
/// The filename's stem holds letters that are not hex digits: `logForm`
/// looks for it in the spool name, which is random hex, and a hex stem
/// such as `ada` turns up there by chance (#530).
private func avatarForm(
    name: String = "Ada", size: Int = 100, before: [MultipartFixture.Part] = [],
    after: [MultipartFixture.Part] = []
) -> [UInt8] {
    MultipartFixture.body(
        before + [
            MultipartFixture.text("name", name),
            MultipartFixture.file(
                "avatar", filename: "portrait.png", bytes: Array(repeating: 65, count: size)),
        ] + after)
}

/// `browser`'s headers for a multipart POST, the token in the header.
private func headerTokenHeaders(_ browser: TestBrowser, contentType: String = multipart) -> HTTPHeaders {
    formTokenHeaders(browser, contentType: contentType)
}

/// `browser`'s headers for a multipart POST with no `X-CSRF-Token`.
private func fieldOnlyHeaders(_ browser: TestBrowser) -> HTTPHeaders {
    var headers = formTokenHeaders(browser, contentType: multipart)
    headers.remove(name: "X-CSRF-Token")
    return headers
}

/// The `reason` in Vapor's JSON error body.
private func reason(of response: TestingHTTPResponse) throws -> String {
    struct ErrorBody: Decodable { let reason: String }
    return try response.content.decode(ErrorBody.self).reason
}

// MARK: Tests

/// Multipart forms on real requests (ADR 0069 decisions 4 and 5, #436, #230).
@Suite("Multipart requests")
struct MultipartRequestTests {
    @Test(
        "a malformed multipart body on an upload route is req.form's 400, before the token and any action",
        arguments: [
            "no boundary", "boundary=", #"boundary="""#, "cut mid-file", "cut after the last part's data",
            "cut at --x", "cut at --x-", "no name", "no Content-Disposition", "LF line endings",
            "empty body", "name=Ada", "BOUNDARY=x, upper-case name",
        ])
    func malformedMultipartIs400(row: String) async throws {
        let whole = avatarForm()
        var contentType = multipart
        let bytes: [UInt8]
        switch row {
        case "no boundary":
            contentType = "multipart/form-data"
            bytes = whole
        case "boundary=":
            contentType = "multipart/form-data; boundary="
            bytes = whole
        case #"boundary="""#:
            contentType = #"multipart/form-data; boundary="""#
            bytes = whole
        case "cut mid-file": bytes = Array(whole.prefix(whole.count - 40))
        case "cut after the last part's data": bytes = Array(whole.prefix(whole.count - 9))
        case "cut at --x": bytes = Array(whole.prefix(whole.count - 4))
        case "cut at --x-": bytes = Array(whole.prefix(whole.count - 3))
        case "no name":
            bytes = MultipartFixture.body([MultipartFixture.Part(name: nil, body: [65])])
        case "no Content-Disposition":
            bytes = MultipartFixture.body([
                MultipartFixture.Part(name: "a", body: [65], hasDisposition: false)
            ])
        case "LF line endings":
            bytes = Array(
                String(decoding: whole, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n").utf8)
        case "empty body": bytes = []
        case "name=Ada": bytes = Array("name=Ada".utf8)
        default:
            // The parameter's name is matched without case, so this body is
            // read; it is cut short, so it is refused by the reader, not for
            // a missing boundary.
            contentType = "Multipart/Form-Data; BOUNDARY=x"
            bytes = Array(whole.prefix(whole.count - 3))
        }
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            // No token at all: the body is read, and refused, first.
            var headers = HTTPHeaders()
            headers.replaceOrAdd(name: .contentType, value: contentType)
            try await app.testing().test(
                .POST, "/avatars", headers: headers, body: ByteBuffer(bytes: bytes)
            ) { response in
                #expect(response.status == .badRequest)
                let found = try reason(of: response)
                #expect(found == FormError.unreadable.reason)
            }
            #expect(log.all.isEmpty)
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("the boundary parameter's name is matched without case")
    func boundaryNameIgnoresCase() async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/avatars",
                headers: headerTokenHeaders(browser, contentType: "Multipart/Form-Data; BOUNDARY=x"),
                body: ByteBuffer(bytes: avatarForm())
            ) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.all.count == 2)
            #expect(log.all.last?.hasPrefix("name=Ada file=portrait.png 100 spooled=true") == true)
        }
    }

    @Test(
        "a wildcard content type is 415 from req.form, after the action starts",
        arguments: ["multipart/*", "*/*"])
    func wildcardIs415(contentType: String) async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/avatars", headers: headerTokenHeaders(browser, contentType: contentType),
                body: ByteBuffer(bytes: avatarForm())
            ) { response in
                #expect(response.status == .unsupportedMediaType)
            }
            #expect(log.all == ["create data=set"])
        }
    }

    @Test("a bodyless multipart POST to a running server is a 400")
    func noBodyIs400() async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, _ in
            let tester = try app.testing(method: .running(port: 0))
            let browser = try await formTokenBrowser(tester)
            try await tester.test(.POST, "/avatars", headers: headerTokenHeaders(browser)) { response in
                #expect(response.status == .badRequest)
            }
            #expect(log.all.isEmpty)
            // The server still answers.
            try await tester.test(.GET, "/avatars") { response in #expect(response.status == .ok) }
        }
    }

    @Test(
        "_method in a multipart body reaches update or destroy, under the URL-encoded rules",
        arguments: [
            ("patch", HTTPStatus.seeOther, ["update 7 data=set", "name=Ada file=portrait.png 100"]),
            ("PUT", .seeOther, ["update 7 data=set", "name=Ada file=portrait.png 100"]),
            ("delete", .seeOther, ["destroy 7"]),
            ("bogus", .badRequest, []),
        ])
    func multipartMethodOverride(method: String, status: HTTPStatus, expected: [String]) async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let browser = try await formTokenBrowser(app.testing())
            // `_method` after the file part: part order is the browser's.
            for body in [
                avatarForm(before: [MultipartFixture.text("_method", method)]),
                avatarForm(after: [MultipartFixture.text("_method", method)]),
            ] {
                try await app.testing().test(
                    .POST, "/avatars/7", headers: headerTokenHeaders(browser), body: ByteBuffer(bytes: body)
                ) { response in
                    #expect(response.status == status)
                }
            }
            let found = log.all
            let twice = expected + expected
            #expect(found.count == twice.count)
            #expect(zip(found, twice).allSatisfy { $0.hasPrefix($1) }, "\(found)")
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("a multipart _method whose action is not declared is a 404, and none is a 404 at a member path")
    func multipartMethodOverrideNotDeclared() async throws {
        try await withUploadRoutes(UpdateOnlyUploadRoutes.self) { app, log, _ in
            let browser = try await formTokenBrowser(app.testing())
            for (method, status) in [("delete", HTTPStatus.notFound), ("patch", .seeOther)] {
                try await app.testing().test(
                    .POST, "/avatars/7", headers: headerTokenHeaders(browser),
                    body: ByteBuffer(bytes: avatarForm(before: [MultipartFixture.text("_method", method)]))
                ) { response in
                    #expect(response.status == status)
                }
            }
            try await app.testing().test(
                .POST, "/avatars/7", headers: headerTokenHeaders(browser),
                body: ByteBuffer(bytes: avatarForm())
            ) { response in
                #expect(response.status == .notFound)
            }
            #expect(log.all.count == 2)
            #expect(log.all.first == "update 7 data=set")
        }
    }

    /// Big enough that a running server streams it rather than handing it
    /// over collected, so the action can show it was never in memory.
    @Test("a multipart _method is found without the file part in memory")
    func multipartMethodOverrideStreams() async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let tester = try app.testing(method: .running(port: 0))
            let browser = try await formTokenBrowser(tester)
            try await tester.test(
                .POST, "/avatars/7", headers: headerTokenHeaders(browser),
                body: ByteBuffer(
                    bytes: avatarForm(size: 1_500_000, after: [MultipartFixture.text("_method", "patch")]))
            ) { response in
                #expect(response.status == .ok)
                #expect(response.body.string == "index")
            }
            #expect(
                log.all == [
                    "update 7 data=nil",
                    "name=Ada file=portrait.png 1500000 spooled=true inSpool=true hex32=true nameFree=true",
                    "index",
                ])
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("the authenticity_token field of a multipart body passes the form-token check")
    func multipartFormTokenField() async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, _ in
            let browser = try await formTokenBrowser(app.testing())
            let token = try #require(browser.formToken)
            try await app.testing().test(
                .POST, "/avatars/7", headers: fieldOnlyHeaders(browser),
                body: ByteBuffer(
                    bytes: avatarForm(
                        before: [MultipartFixture.text("authenticity_token", token)],
                        after: [MultipartFixture.text("_method", "patch")]))
            ) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.all.first == "update 7 data=set")
        }
    }

    @Test("a multipart POST with neither the field nor X-CSRF-Token is the 422 page, and leaves no file")
    func multipartWithoutTokenIs422() async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let browser = try await formTokenBrowser(app.testing())
            for token in [nil, "forged"] as [String?] {
                let before = token.map { [MultipartFixture.text("authenticity_token", $0)] } ?? []
                // A file part named like the token is not the field.
                let after = [
                    MultipartFixture.file("authenticity_token", bytes: Array((browser.formToken ?? "").utf8))
                ]
                try await app.testing().test(
                    .POST, "/avatars", headers: fieldOnlyHeaders(browser),
                    body: ByteBuffer(bytes: avatarForm(before: before, after: after))
                ) { response in
                    #expect(response.status == .unprocessableEntity)
                    #expect(response.body.string == FormToken.rejectionPage)
                }
            }
            #expect(log.all.isEmpty)
            #expect(spoolContents(spool).isEmpty)
        }
    }

    /// The overhead of ``avatarForm(size:)``'s parts around the file bytes.
    private static let formOverhead = avatarForm(size: 0).count

    @Test("an upload route takes exactly its limit; one byte over is a 413 before any action")
    func uploadOverLimitIs413() async throws {
        let exact = avatarForm(size: 4_096 - Self.formOverhead)
        let over = avatarForm(size: 4_097 - Self.formOverhead)
        #expect(exact.count == 4_096)
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let tester = try app.testing(method: .running(port: 0))
            let browser = try await formTokenBrowser(tester)
            try await tester.test(
                .POST, "/tiny_uploads", headers: headerTokenHeaders(browser), body: ByteBuffer(bytes: exact)
            ) { response in
                #expect(response.status == .ok)
                #expect(response.body.string == "index")
            }
            #expect(log.all.count == 3)
            try await tester.test(
                .POST, "/tiny_uploads", headers: headerTokenHeaders(browser), body: ByteBuffer(bytes: over)
            ) { response in
                #expect(response.status == .payloadTooLarge)
            }
            #expect(log.all.count == 3)
            #expect(spoolContents(spool).isEmpty)
            // The server still answers.
            try await tester.test(.GET, "/tiny_uploads") { response in #expect(response.status == .ok) }
            #expect(log.all.count == 4)
        }
        // In memory the wrapper counts for itself: Vapor's collect limit
        // never applies there.
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/tiny_uploads", headers: headerTokenHeaders(browser), body: ByteBuffer(bytes: over)
            ) { response in
                #expect(response.status == .payloadTooLarge)
            }
            // The in-memory tester sets `Content-Length` to the body it is
            // given, so a declared length over the limit is proven by the
            // running-server row above; the reader's own count, at the first
            // byte over, by `MultipartDecodingTests.limitIsExact`.
            #expect(log.all.isEmpty)
            #expect(spoolContents(spool).isEmpty)
        }
    }

    /// The long part follows a spooled file and is followed by 2 MB, so the
    /// server refuses it mid-stream and must remove that file.
    @Test(
        "a part whose headers pass 16 KiB is req.form's 400 on a running server; one under is read",
        arguments: [
            "file part, long header value", "file part, long name", "text part, long header value",
            "a header name that never ends", "a header just under 16 KiB",
        ])
    func longPartHeaderIs400(row: String) async throws {
        let pad = String(repeating: "a", count: 100_000)
        let fileBytes: [UInt8] = Array(repeating: 67, count: 2_000_000)
        var padded = MultipartFixture.file("other", bytes: fileBytes)
        padded.extraHeaders = ["X-Pad: " + pad]
        var paddedText = MultipartFixture.text("note", "hello")
        paddedText.extraHeaders = ["X-Pad: " + pad]
        var underText = MultipartFixture.text("note", "hello")
        underText.extraHeaders = ["X-Pad: " + String(repeating: "a", count: 16_000)]
        let bytes: [UInt8] =
            switch row {
            case "file part, long header value": avatarForm(after: [padded])
            case "file part, long name":
                avatarForm(after: [MultipartFixture.file(pad, bytes: fileBytes)])
            case "text part, long header value": avatarForm(after: [paddedText])
            case "a header just under 16 KiB": avatarForm(after: [underText])
            default:
                Array(avatarForm().dropLast(Array("--x--\r\n".utf8).count)) + Array("--x\r\n".utf8)
                    + Array(pad.utf8) + fileBytes
            }
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let tester = try app.testing(method: .running(port: 0))
            let browser = try await formTokenBrowser(tester)
            try await tester.test(
                .POST, "/avatars", headers: headerTokenHeaders(browser), body: ByteBuffer(bytes: bytes)
            ) { response in
                if row == "a header just under 16 KiB" {
                    #expect(response.status == .ok)
                } else {
                    #expect(response.status == .badRequest)
                    let found = try reason(of: response)
                    #expect(found == FormError.unreadable.reason)
                }
            }
            #expect(log.all.count == (row == "a header just under 16 KiB" ? 3 : 0))
            if row != "a header just under 16 KiB" {
                // Every refused row spools the avatar before its long part.
                #expect(FileManager.default.fileExists(atPath: spool))
            }
            #expect(spoolContents(spool).isEmpty)
            // The server still answers.
            try await tester.test(.GET, "/avatars") { response in #expect(response.status == .ok) }
        }
    }

    /// #502: bodies refused part-way, after a spooled file, on a running
    /// server. Each is over 1 MB, so it is read in several chunks, and its
    /// `Content-Length` is under the route's limit, so only the reader can
    /// refuse it: the text cap after the file, a parser syntax error with
    /// 2 MB still to come, or the end check on a body cut short.
    @Test(
        "a stream refused part-way after a spooled file leaves no file, and the server still answers",
        arguments: [
            "413: 1.2 MiB of text after a 1 MB file, 3 MB in all",
            "400: a syntax error after a 1 MB file, 2 MB still to come", "400: a 2 MB body cut 5 bytes short",
        ])
    func droppedPartWayIsRefused(row: String) async throws {
        let closing = Array("--x--\r\n".utf8)
        let bytes: [UInt8]
        switch row {
        case "413: 1.2 MiB of text after a 1 MB file, 3 MB in all":
            let bio = MultipartFixture.text("bio", String(repeating: "a", count: 1_258_291))
            let unpadded = avatarForm(
                size: 1_000_000, after: [bio, MultipartFixture.file("other", bytes: [])])
            bytes = avatarForm(
                size: 1_000_000,
                after: [
                    bio,
                    MultipartFixture.file(
                        "other", bytes: Array(repeating: 67, count: 3_000_000 - unpadded.count)),
                ])
            #expect(bytes.count == 3_000_000)
        case "400: a syntax error after a 1 MB file, 2 MB still to come":
            // A delimiter followed by a byte that is neither CR nor `-`.
            bytes =
                Array(avatarForm(size: 1_000_000).dropLast(closing.count)) + Array("--xZ".utf8)
                + Array(repeating: 67, count: 2_000_000)
        default:
            bytes = Array(avatarForm(size: 2_000_000).dropLast(5))
        }
        // Over one collected read, within the route's 4mb (4,194,304 bytes).
        #expect(bytes.count > 1_000_000)
        #expect(bytes.count <= 4_194_304)
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let tester = try app.testing(method: .running(port: 0))
            let browser = try await formTokenBrowser(tester)
            try await tester.test(
                .POST, "/avatars", headers: headerTokenHeaders(browser), body: ByteBuffer(bytes: bytes)
            ) { response in
                if row.hasPrefix("413") {
                    #expect(response.status == .payloadTooLarge)
                } else {
                    #expect(response.status == .badRequest)
                    let found = try reason(of: response)
                    #expect(found == FormError.unreadable.reason)
                }
            }
            #expect(log.all.isEmpty)
            #expect(FileManager.default.fileExists(atPath: spool))
            #expect(spoolContents(spool).isEmpty)
            // The server still answers.
            try await tester.test(.GET, "/avatars") { response in #expect(response.status == .ok) }
        }
    }

    /// Only a running server enforces Vapor's collect limit: the in-memory
    /// tester hands over a collected body (see `FormRequestTests.aLongPost`).
    @Test("a route without acceptingUploads keeps the 1 MiB limit; its upload sibling takes the same body")
    func plainRouteKeepsFormLimit() async throws {
        let body = avatarForm(size: 1_100_000)
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let tester = try app.testing(method: .running(port: 0))
            let browser = try await formTokenBrowser(tester)
            try await tester.test(
                .POST, "/plain_forms", headers: headerTokenHeaders(browser), body: ByteBuffer(bytes: body)
            ) { response in
                #expect(response.status == .payloadTooLarge)
            }
            #expect(log.all.isEmpty)
            try await tester.test(
                .POST, "/avatars", headers: headerTokenHeaders(browser), body: ByteBuffer(bytes: body)
            ) { response in
                #expect(response.status == .ok)
            }
            #expect(log.all.count == 3)
            #expect(log.all[1].hasPrefix("name=Ada file=portrait.png 1100000 spooled=true"))
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("multipart on a route without acceptingUploads is req.form's 415, or the token check's 422")
    func multipartOnPlainRouteIs415() async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/plain_forms", headers: headerTokenHeaders(browser),
                body: ByteBuffer(bytes: avatarForm())
            ) { response in
                #expect(response.status == .unsupportedMediaType)
                let found = try reason(of: response)
                #expect(found == FormError.unsupportedContentType.reason)
            }
            #expect(log.all == ["create data=set"])
            let token = try #require(browser.formToken)
            try await app.testing().test(
                .POST, "/plain_forms", headers: fieldOnlyHeaders(browser),
                body: ByteBuffer(
                    bytes: avatarForm(before: [MultipartFixture.text("authenticity_token", token)]))
            ) { response in
                #expect(response.status == .unprocessableEntity)
            }
            #expect(log.all == ["create data=set"])
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("a file part is spooled to disk, not held in memory")
    func uploadSpoolsFilesNotMemory() async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let tester = try app.testing(method: .running(port: 0))
            let browser = try await formTokenBrowser(tester)
            try await tester.test(
                .POST, "/avatars", headers: headerTokenHeaders(browser),
                body: ByteBuffer(bytes: avatarForm(size: 3_000_000))
            ) { response in
                #expect(response.status == .ok)
            }
            #expect(
                log.all == [
                    "create data=nil",
                    "name=Ada file=portrait.png 3000000 spooled=true inSpool=true hex32=true nameFree=true",
                    "index",
                ])
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("spool files are removed when the action throws, and when it succeeds")
    func uploadTempFilesRemovedAfterError() async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, spool in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/avatars", headers: headerTokenHeaders(browser),
                body: ByteBuffer(bytes: avatarForm(name: "boom"))
            ) { response in
                #expect(response.status == .internalServerError)
            }
            #expect(
                log.all == [
                    "create data=set",
                    "name=boom file=portrait.png 100 spooled=true inSpool=true hex32=true nameFree=true",
                ])
            #expect(spoolContents(spool).isEmpty)
            try await app.testing().test(
                .POST, "/avatars", headers: headerTokenHeaders(browser), body: ByteBuffer(bytes: avatarForm())
            ) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.all.count == 4)
            #expect(log.all[3].hasSuffix("spooled=true inSpool=true hex32=true nameFree=true"))
            #expect(spoolContents(spool).isEmpty)
        }
    }

    @Test("a JSON or URL-encoded body on an upload route is collected as on any route (ADR 0070)")
    func jsonOnUploadRouteIsCollected() async throws {
        try await withUploadRoutes(UploadRoutes.self) { app, log, _ in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/avatars", headers: headerTokenHeaders(browser, contentType: "application/json"),
                body: ByteBuffer(string: #"{"name":"Ada"}"#)
            ) { response in
                #expect(response.status == .unsupportedMediaType)
            }
            #expect(log.all == ["create data=set"])
            try await app.testing().test(
                .POST, "/avatars",
                headers: headerTokenHeaders(browser, contentType: "application/x-www-form-urlencoded"),
                body: ByteBuffer(string: "name=Ada")
            ) { response in
                #expect(response.status == .seeOther)
            }
            #expect(log.all.suffix(2) == ["create data=set", "name=Ada no file"])
        }
        try await withUploadRoutes(UploadRoutes.self) { app, log, _ in
            let tester = try app.testing(method: .running(port: 0))
            let browser = try await formTokenBrowser(tester)
            let big = #"{"name":""# + String(repeating: "a", count: 1_100_000) + #""}"#
            try await tester.test(
                .POST, "/avatars", headers: headerTokenHeaders(browser, contentType: "application/json"),
                body: ByteBuffer(string: big)
            ) { response in
                #expect(response.status == .payloadTooLarge)
            }
            #expect(log.all.isEmpty)
        }
    }
}
