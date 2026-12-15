import CumulusView
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// Path helpers are methods on the route values (ADR 0010 §7). The debug
/// `assert`s in the helpers of an action the resource does not declare
/// are not tested: Swift Testing cannot catch an assertion failure.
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

    @Test("a namespace prefixes every helper")
    func aNamespacePrefixesEveryHelper() {
        #expect(AdminRoutes.root.path().description == "/admin")
        #expect(AdminRoutes.posts.path().description == "/admin/posts")
        #expect(AdminRoutes.posts.newPath().description == "/admin/posts/new")
        #expect(AdminRoutes.posts.path("a-post").description == "/admin/posts/a-post")
        #expect(AdminRoutes.posts.editPath("a-post").description == "/admin/posts/a-post/edit")
        #expect(AdminRoutes.session.path().description == "/admin/session")
        #expect(AdminRoutes.session.newPath().description == "/admin/session/new")
        #expect(DeepRoutes.root.path().description == "/admin/blog")
        #expect(DeepRoutes.posts.editPath("x").description == "/admin/blog/posts/x/edit")
        #expect(DeepRoutes.session.path().description == "/admin/blog/session")
    }

    @Test("new and edit helpers work without a namespace")
    func newAndEditHelpersWithoutANamespace() {
        #expect(PlainAdminRoutes.posts.path().description == "/posts")
        #expect(PlainAdminRoutes.posts.newPath().description == "/posts/new")
        #expect(PlainAdminRoutes.posts.editPath("a/b c").description == "/posts/a%2Fb%20c/edit")
        #expect(FullSessionRoutes.session.path().description == "/session")
        #expect(FullSessionRoutes.session.newPath().description == "/session/new")
        #expect(FullSessionRoutes.session.editPath().description == "/session/edit")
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

    @Test("anchor appends a fragment, after any query")
    func anchorAppendsAFragment() {
        #expect(ProseRoutes.posts.path("a").anchor("comment_1").description == "/posts/a#comment_1")
        #expect(
            ProseRoutes.posts.path().query(["page": "2"]).anchor("c1").description == "/posts?page=2#c1")
        #expect(ProseRoutes.posts.path("a").anchor("").description == "/posts/a")
    }

    @Test("query after anchor goes before the fragment")
    func queryAfterAnchorGoesBeforeTheFragment() {
        #expect(
            ProseRoutes.posts.path("a").anchor("c1").query(["page": "2"]).description == "/posts/a?page=2#c1")
        #expect(
            ProseRoutes.posts.path().query(["page": "2"]).anchor("c1").query(["q": "x"]).description
                == "/posts?page=2&q=x#c1")
    }

    @Test("a second anchor replaces the first")
    func aSecondAnchorReplacesTheFirst() {
        #expect(ProseRoutes.posts.path("a").anchor("one").anchor("two").description == "/posts/a#two")
        #expect(ProseRoutes.posts.path("a").anchor("one").anchor("").description == "/posts/a#one")
    }

    @Test("an anchor is percent-encoded outside RFC 3986's fragment set")
    func anchorIsPercentEncoded() {
        #expect(ProseRoutes.root.path().anchor(#"a#b%c d"e"#).description == "/#a%23b%25c%20d%22e")
        #expect(ProseRoutes.root.path().anchor("é").description == "/#%C3%A9")
        #expect(ProseRoutes.root.path().anchor("a:b@c/d?e").description == "/#a:b@c/d?e")
        #expect(ProseRoutes.root.path().anchor("!$&'()*+,;=").description == "/#!$&'()*+,;=")
        #expect(ProseRoutes.root.path().anchor("A-z_0.9~").description == "/#A-z_0.9~")
    }

    @Test("an anchored redirect carries the fragment in Location")
    func anchorInARedirect() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            let response = try await FormOutcome.redirect(to: ProseRoutes.posts.path("a").anchor("comment_1"))
                .encodeResponse(for: Request(application: app, on: app.eventLoopGroup.next()))
            #expect(response.status == .seeOther)
            #expect(response.headers.first(name: .location) == "/posts/a#comment_1")
        }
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
