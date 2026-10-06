// Compile-fail fixture for CompileFailTests (#112, ADR 0010 §7): a `Get`
// whose pattern has no placeholder has no `path(_:)` helper, so passing it
// a value must not compile. The line marked `COMPILE-FAIL` is the one
// error; the test also typechecks this file with that line removed, which
// must succeed warning-free. Excluded from the CumulusDataTests target in
// Package.swift.
//
// A CumulusCore fixture living under CumulusDataTests: the harness's
// fixture directory is hard-coded here, and generalising it is not worth a
// shared target for two files.
import CumulusCore
import Vapor

struct HealthController: Controller {
    func show(_ req: Request) async throws -> String { "ok" }
}

enum Routes: RouteDefinition {
    static let up = Get("up", HealthController.show)

    static var body: some RouteContent {
        up
    }
}

func links() -> [RoutePath] {
    let good = Routes.up.path()
    let bad = Routes.up.path("x")  // COMPILE-FAIL
    return [good]
}
