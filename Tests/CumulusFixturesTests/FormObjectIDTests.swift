import CumulusCore
import CumulusData
import Testing
import Vapor
import VaporTesting

/// A Draft that names other documents by id.
private struct AssignmentDraft: Decodable {
    var ownerID: ObjectID
    var categoryID: ObjectID?
}

/// What a request decoded to, or the reason it was refused.
private func post(_ body: String, _ check: @escaping (HTTPStatus, String) -> Void) async throws {
    try await withApp(configure: { app in
        app.post("assign") { req -> String in
            let draft = try req.form(AssignmentDraft.self)
            return "\(draft.ownerID.hexString) \(draft.categoryID?.hexString ?? "nil")"
        }
    }) { app in
        try await app.testing().test(
            .POST, "/assign", headers: ["Content-Type": "application/x-www-form-urlencoded"],
            body: ByteBuffer(string: body)
        ) { response in
            struct ErrorBody: Decodable { let reason: String }
            let text =
                response.status == .ok
                ? response.body.string : (try? response.content.decode(ErrorBody.self).reason) ?? ""
            check(response.status, text)
        }
    }
}

/// `ObjectID` fields in a Draft decode from their hex form through the
/// public `req.form`, with no BSON special case in CumulusCore: BSON's
/// `ObjectId.init(from:)` reads a string from any decoder that is not its
/// own. Needs no database.
@Suite("req.form ObjectID")
struct FormObjectIDTests {
    static let owner = "507f1f77bcf86cd799439011"
    static let category = "507f191e810c19729de860ea"

    @Test(
        "an ObjectID field decodes, and a bad or missing one is a 400 naming it",
        arguments: [
            ("ownerID=\(owner)&categoryID=\(category)", HTTPStatus.ok, "\(owner) \(category)"),
            ("ownerID=\(owner)&categoryID=", .ok, "\(owner) nil"),
            ("ownerID=\(owner)", .ok, "\(owner) nil"),
            (
                "ownerID=\(owner)&categoryID=nothex", .badRequest,
                FormError.invalid(field: "categoryID").reason
            ),
            ("ownerID=", .badRequest, FormError.invalid(field: "ownerID").reason),
            ("categoryID=\(category)", .badRequest, FormError.missing(field: "ownerID").reason),
        ])
    func objectIDFieldsDecode(body: String, status: HTTPStatus, expected: String) async throws {
        try await post(body) { found, text in
            #expect(found == status)
            #expect(text == expected)
        }
    }
}
