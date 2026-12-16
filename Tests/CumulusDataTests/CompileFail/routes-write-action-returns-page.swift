// Compile-fail fixture for CompileFailTests (#207, ADR 0027 decision 4): a
// `create` that returns a plain page instead of a `WriteResponse`
// (`FormOutcome` or `JSONResponse`, ADR 0070 decision 2) must not compile. The line marked `COMPILE-FAIL` is the one error; the test also
// typechecks this file with that line removed, which must succeed
// warning-free. Excluded from the CumulusDataTests target in Package.swift.
//
// A CumulusCore fixture living under CumulusDataTests: the harness's
// fixture directory is hard-coded here, and generalising it is not worth a
// shared target.
import CumulusCore
import Vapor

struct PostsController: Controller {
    func index(_ req: Request) async throws -> String { "index" }

    func create(_ req: Request) async throws -> FormOutcome { .redirect(to: Routes.posts.path()) }

    func update(_ req: Request, slug: String) async throws -> FormOutcome {
        .redirect(to: Routes.posts.path())
    }

    func destroy(_ req: Request, slug: String) async throws -> FormOutcome {
        .redirect(to: Routes.posts.path())
    }

    func page(_ req: Request) async throws -> some AsyncResponseEncodable { "page" }
}

enum Routes: RouteDefinition {
    static let posts = Resources(
        param: "slug", index: PostsController.index, create: PostsController.create,
        update: PostsController.update, destroy: PostsController.destroy)

    static var body: some RouteContent {
        posts
        Resources(create: PostsController.page)  // COMPILE-FAIL
    }
}
