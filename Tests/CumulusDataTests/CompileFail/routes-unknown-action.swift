// Compile-fail fixture for CompileFailTests (#112, ADR 0010 §1): a
// `Resources` action the controller does not define must not compile —
// there is no `only:` checked at boot. The line marked `COMPILE-FAIL` is
// the one error; the test also typechecks this file with that line
// removed, which must succeed warning-free. Excluded from the
// CumulusDataTests target in Package.swift.
//
// A CumulusCore fixture living under CumulusDataTests: the harness's
// fixture directory is hard-coded here, and generalising it is not worth a
// shared target for two files.
import CumulusCore
import Vapor

struct PostsController: Controller {
    func index(_ req: Request) async throws -> String { "index" }
    func show(_ req: Request, slug: String) async throws -> String { slug }
}

enum Routes: RouteDefinition {
    static var body: some RouteContent {
        Resources(param: "slug", index: PostsController.index, show: PostsController.show)
        Resources(param: "slug", index: PostsController.index, show: PostsController.edit)  // COMPILE-FAIL
    }
}
