// Compile-fail fixture for CompileFailTests (#482, ADR 0077 decision 1):
// `FormOutcome.redirect(toExternal:)` takes a `URL`, never a `String`, so a
// form field or query value (which decodes as a `String`) needs a visible
// conversion before it can send the browser off-site. The line marked
// `COMPILE-FAIL` is the one error; the test also typechecks this file with
// that line removed, which must succeed warning-free. Excluded from the
// CumulusDataTests target in Package.swift.
//
// A CumulusCore fixture living under CumulusDataTests, as its `routes-…`
// siblings are: the harness's fixture directory is hard-coded here.
import CumulusCore
import Foundation
import Vapor

struct CheckoutsController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        let typed = req.query[String.self, at: "url"] ?? ""  // as a form field decodes
        _ = try FormOutcome.redirect(toExternal: typed)  // COMPILE-FAIL
        guard typed.isEmpty else { throw Abort(.badRequest) }
        let url = URL(string: "https://checkout.stripe.test/c/pay/cs_test_1")!
        return try .redirect(toExternal: url)
    }
}

enum Routes: RouteDefinition {
    static let checkouts = Resources(create: CheckoutsController.create)

    static var body: some RouteContent {
        checkouts
    }
}
