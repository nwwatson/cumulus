// Compile-fail fixture for CompileFailTests (#207, ADR 0027 decision 4): the
// singular `Resource`'s `destroy` (a sign-out) that returns a plain page
// instead of a `WriteResponse` (`FormOutcome` or `JSONResponse`, ADR 0070
// decision 2) must not compile. Its sibling
// `routes-write-action-returns-page.swift` pins `Resources(create:)`; this
// one pins the other initializer and a write slot that is not `create`. The
// line marked `COMPILE-FAIL` is the one error; the test also typechecks
// this file with that line removed, which must succeed warning-free.
// Excluded from the CumulusDataTests target in Package.swift.
import CumulusCore
import Vapor

struct SessionsController: Controller {
    func new(_ req: Request) async throws -> String { "new" }

    func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.session.newPath()) }

    func destroy(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.session.newPath()) }

    func page(_ req: Request) async throws -> some AsyncResponseEncodable { "signed out" }
}

enum Routes: RouteDefinition {
    static let session = Resource(
        "session", new: SessionsController.new, create: SessionsController.create,
        destroy: SessionsController.destroy)

    static var body: some RouteContent {
        session
        Resource("signout", destroy: SessionsController.page)  // COMPILE-FAIL
    }
}
