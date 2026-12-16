// Must-compile fixture for CompileFailTests (#439, ADR 0070 decision 2):
// every builder that takes a write action — `Resources`, `Resource`,
// `NestedResources`, `NestedResource`, `Member`, `NestedMember` — accepts
// an action returning `JSONResponse`, one returning `FormOutcome`, and one
// declared `-> any WriteResponse`. It has no `COMPILE-FAIL` line; it must
// typecheck warning-free. `routes-write-action-returns-page.swift` and
// `routes-singular-write-action-returns-page.swift` pin that a page still
// does not. Excluded from the CumulusDataTests target in Package.swift.
//
// A CumulusCore fixture living under CumulusDataTests, as the two above.
import CumulusCore
import Vapor

struct NoteJSON: Encodable, Sendable {
    var title: String
}

struct NotesController: Controller {
    func create(_ req: Request) async throws -> JSONResponse<NoteJSON> { .created(NoteJSON(title: "a")) }

    func update(_ req: Request, id: String) async throws -> FormOutcome { .redirect(to: Routes.notes.path()) }

    func destroy(_ req: Request, id: String) async throws -> JSONResponse<Never> { .noContent }

    func pin(_ req: Request, id: String) async throws -> any WriteResponse {
        id.isEmpty ? JSONResponse.status(.unprocessableEntity, NoteJSON(title: "")) : JSONResponse.noContent
    }
}

struct ProfilesController: Controller {
    func create(_ req: Request) async throws -> any WriteResponse { JSONResponse.ok(NoteJSON(title: "p")) }

    func update(_ req: Request) async throws -> JSONResponse<NoteJSON> { .ok(NoteJSON(title: "p")) }

    func destroy(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.profile.path()) }
}

struct CommentsController: Controller {
    func create(_ req: Request, noteID: String) async throws -> JSONResponse<NoteJSON> {
        .created(NoteJSON(title: noteID))
    }

    func update(_ req: Request, noteID: String, id: String) async throws -> JSONResponse<NoteJSON> {
        .ok(NoteJSON(title: id))
    }

    func destroy(_ req: Request, noteID: String, id: String) async throws -> JSONResponse<Never> {
        .noContent
    }

    func restore(_ req: Request, noteID: String, id: String) async throws -> any WriteResponse {
        JSONResponse.noContent
    }
}

struct LovesController: Controller {
    func create(_ req: Request, noteID: String) async throws -> JSONResponse<NoteJSON> {
        .created(NoteJSON(title: noteID))
    }

    func destroy(_ req: Request, noteID: String) async throws -> any WriteResponse { JSONResponse.noContent }
}

enum Routes: RouteDefinition {
    static let notes = Resources(
        create: NotesController.create, update: NotesController.update, destroy: NotesController.destroy)
    static let pin = Member(of: notes, post: "pin", NotesController.pin)
    static let profile = Resource(
        "profile", create: ProfilesController.create, update: ProfilesController.update,
        destroy: ProfilesController.destroy)
    static let comments = NestedResources(
        under: notes, param: "comment_id", create: CommentsController.create,
        update: CommentsController.update,
        destroy: CommentsController.destroy)
    static let restore = NestedMember(of: comments, post: "restore", CommentsController.restore)
    static let love = NestedResource(
        "love", under: notes, create: LovesController.create, destroy: LovesController.destroy)

    static var body: some RouteContent {
        notes
        pin
        profile
        comments
        restore
        love
    }
}
