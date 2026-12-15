// Compile-fail fixture for CompileFailTests (#394, ADR 0063 decision 3):
// `FormOutcome.stream` takes `TurboStream` values, never a `Rendered` page,
// so the 200 page ADR 0027 decision 4 forbids still does not compile. The
// line marked `COMPILE-FAIL` is the one error; the test also typechecks this
// file with that line removed, which must succeed warning-free. Excluded
// from the CumulusDataTests target in Package.swift.
//
// A CumulusCore fixture living under CumulusDataTests, as its
// `routes-…returns-page` siblings are: the harness's fixture directory is
// hard-coded here.
import CumulusCore
import CumulusView
import Vapor

struct Page: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<p>page</p>")
    }
}

struct PostsController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        if req.query[String.self, at: "page"] != nil {
            return .stream(render(Page()), orRedirect: Routes.posts.path())  // COMPILE-FAIL
        }
        return .stream(.replace("form", Page()), orRedirect: Routes.posts.path())
    }
}

enum Routes: RouteDefinition {
    static let posts = Resources(create: PostsController.create)

    static var body: some RouteContent {
        posts
    }
}
