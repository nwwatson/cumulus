import CumulusView
import Testing

@testable import CumulusCore

/// Path helpers are methods on the route values (ADR 0010 §7). The debug
/// `assert` in `Resources.path()` for a resource with no collection action
/// is not tested: Swift Testing cannot catch an assertion failure.
@Suite("RoutePath")
struct RoutePathTests {
    @Test("helpers build each route's path")
    func helpersBuildEachRoutesPath() {
        #expect(ProseRoutes.root.path().description == "/")
        #expect(ProseRoutes.posts.path().description == "/posts")
        #expect(ProseRoutes.posts.path("hello-world").description == "/posts/hello-world")
        #expect(ProseRoutes.authors.path("ada").description == "/authors/ada")
        #expect(ProseRoutes.categories.path("swift").description == "/categories/swift")
        #expect(ProseRoutes.feed.path().description == "/feed.xml")
        #expect(ProseRoutes.page.path("about").description == "/about")
        #expect(FilterRoutes.things.path(7).description == "/things/7")
    }

    @Test("a param is percent-encoded outside RFC 3986's unreserved set")
    func aParamIsPercentEncoded() {
        #expect(ProseRoutes.posts.path("a/b c").description == "/posts/a%2Fb%20c")
        #expect(ProseRoutes.posts.path("a-b_c.d~e").description == "/posts/a-b_c.d~e")
        #expect(ProseRoutes.posts.path("é").description == "/posts/%C3%A9")
    }

    @Test("query drops nil values and encodes the rest")
    func queryDropsNilValuesAndEncodesTheRest() {
        let none: String? = nil
        #expect(ProseRoutes.posts.path().query(["page": "2", "q": none]).description == "/posts?page=2")
        #expect(ProseRoutes.posts.path().query(["q": "a&b=c"]).description == "/posts?q=a%26b%3Dc")
        #expect(ProseRoutes.posts.path().query(["q": none]).description == "/posts")
        #expect(
            ProseRoutes.posts.path().query(["page": "2"]).query(["q": "x"]).description == "/posts?page=2&q=x"
        )
    }

    @Test("RoutePath renders through HTMLBuffer.text escaped like any value")
    func routePathRendersThroughHTMLBuffer() {
        var buffer = HTMLBuffer()
        buffer.raw("<a href=\"")
        buffer.text(ProseRoutes.posts.path().query(["page": "2", "tag": "x"]))
        buffer.raw("\">")
        buffer.text(ProseRoutes.posts.path("x"))
        buffer.raw("</a>")
        let html = buffer.withUnsafeBytes { String(decoding: $0, as: UTF8.self) }
        #expect(html == "<a href=\"/posts?page=2&amp;tag=x\">/posts/x</a>")
    }
}
