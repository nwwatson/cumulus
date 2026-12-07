import CumulusTesting
import CumulusView
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// Where ``addFormTokenPage(to:)`` serves its page.
let formTokenPagePath = "/__form_token_page"

/// A page that writes `context.csrfMetaTags`, as a form page's layout does.
struct FormTokenPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<head>\n")
        buffer.text(context.csrfMetaTags)
        buffer.raw("\n</head>")
    }
}

/// Answers `GET` ``formTokenPagePath`` the way a route behind
/// `StartFormToken` that renders ``FormTokenPage`` would, and passes
/// everything else on.
///
/// A middleware rather than a route, so a suite's tables stay exactly as
/// they were: not a row in `app.cumulus.routeTable`, and not an entry in
/// `app.routes.all`, which several suites pin.
private struct FormTokenPageMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        guard request.method == .GET, request.url.path == formTokenPagePath else {
            return try await next.respond(to: request)
        }
        try await StartFormToken().before(request)
        return try await Rendered(page: FormTokenPage(), status: .ok, notice: nil, alert: nil)
            .encodeResponse(for: request)
    }
}

/// Lets ``formTokenBrowser(_:)`` get a real form token from `app`, for
/// suites whose tables have no form page. Call it while configuring.
func addFormTokenPage(to app: Application) {
    app.middleware.use(FormTokenPageMiddleware())
}

/// A ``TestBrowser`` that has loaded the token page through `tester`: it
/// holds the real `form_token` cookie and its token, so `browser.headers`
/// passes the check on any write route.
func formTokenBrowser(_ tester: any TestingApplicationTester) async throws -> TestBrowser {
    var browser = TestBrowser()
    try await tester.test(.GET, formTokenPagePath, headers: browser.headers) { response in
        browser.absorb(response.headers, body: response.body)
    }
    #expect(browser.formToken != nil, "the token page gave no token: call addFormTokenPage(to:)")
    return browser
}

/// `browser.headers` with `Content-Type` set to `contentType`, if any.
func formTokenHeaders(_ browser: TestBrowser, contentType: String? = nil) -> HTTPHeaders {
    var headers = browser.headers
    if let contentType { headers.replaceOrAdd(name: .contentType, value: contentType) }
    return headers
}
