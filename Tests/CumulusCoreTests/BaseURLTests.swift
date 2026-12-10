import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// `BaseURL` and `app.cumulus.baseURL` (ADR 0042 decision 4): the one origin
/// absolute URLs are built from when there is no request, and the boot
/// refusal outside development and testing.
@Suite("BaseURL")
struct BaseURLTests {
    @Test(
        "an http or https origin is accepted and normalised",
        arguments: [
            ("http://localhost:8080", "http://localhost:8080"),
            ("https://example.com", "https://example.com"),
            ("HTTPS://Example.COM", "https://example.com"),
            ("https://example.com/", "https://example.com"),
            ("http://127.0.0.1:65535/", "http://127.0.0.1:65535"),
            ("https://my-site.example.org:1", "https://my-site.example.org:1"),
        ])
    func acceptsAnOrigin(input: String, origin: String) throws {
        #expect(try BaseURL(input).origin == origin)
    }

    @Test("origin and description are the normalised origin, public to apps (ADR 0050)")
    func originIsReadable() async throws {
        let withPort = try BaseURL("HTTP://Example.com:8443/")
        #expect(withPort.origin == "http://example.com:8443")
        #expect(withPort.description == "http://example.com:8443")
        #expect("\(withPort)/uploads/a.png" == "http://example.com:8443/uploads/a.png")

        let app = try await Application.make(.testing)
        #expect(app.cumulus.baseURL.origin == "http://localhost:8080")
        #expect(app.cumulus.baseURL.description == "http://localhost:8080")
        try await app.asyncShutdown()
    }

    @Test(
        "anything but an origin is refused",
        arguments: [
            "ftp://x", "example.com", "https://", "https://a/b", "https://a?x=1", "https://a#f",
            "https://user@a", "https://a:0", "https://a:70000", "https://a b", "https://a\n",
            "https://a\r\nb", "https://a:", "https://a:123456", "https://[::1]", "https://a//", "",
            " https://a", "https:/a", "https://a_b",
        ])
    func refusesAnythingButAnOrigin(input: String) {
        #expect(throws: BaseURLError.notAnOrigin(value: input)) { try BaseURL(input) }
    }

    @Test("absolute(_:) joins the origin and a route path, query included")
    func absoluteJoinsOriginAndPath() throws {
        let path = ProseRoutes.posts.path("hello world").query(["ref": "mail", "to": "a@b.c"])
        #expect(
            try BaseURL("https://example.com/").absolute(path)
                == "https://example.com/posts/hello%20world?ref=mail&to=a%40b.c")
        #expect(
            try BaseURL("http://localhost:8080").absolute(ProseRoutes.root.path()) == "http://localhost:8080/"
        )
    }

    @Test("the error names the setting and the line to add, for the environment it refused in")
    func errorText() {
        let notSet = BaseURLError.notSet(environment: "production").description
        #expect(notSet.contains("app.cumulus.baseURL"))
        #expect(notSet.contains("production"))
        #expect(notSet.contains("try BaseURL("))
        let bad = BaseURLError.notAnOrigin(value: "ftp://x").description
        #expect(bad.contains("ftp://x"))
        #expect(bad.contains("http"))
    }

    @Test(
        "development and testing default to http://localhost:8080 and boot",
        arguments: ["development", "testing"])
    func defaultsInDevelopmentAndTesting(name: String) async throws {
        let app = try await Application.make(Environment(name: name, arguments: ["App"]))
        do {
            #expect(app.cumulus.baseURL == (try BaseURL("http://localhost:8080")))
            try app.cumulus.routes(ProseRoutes.self)
            _ = try app.testing()
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("a production boot without a base URL fails, naming the setting")
    func productionBootWithoutBaseURLFails() async throws {
        try await expectBootRefused(in: "production")
    }

    @Test("staging is refused too: every environment but development and testing")
    func stagingIsRefusedToo() async throws {
        try await expectBootRefused(in: "staging")
    }

    @Test("a production boot with a base URL succeeds and reads it back")
    func productionBootWithBaseURLSucceeds() async throws {
        let app = try await Application.make(Environment(name: "production", arguments: ["App"]))
        do {
            app.cumulus.baseURL = try BaseURL("https://example.test")
            try app.cumulus.routes(ProseRoutes.self)
            _ = try app.testing()
            #expect(app.cumulus.baseURL.origin == "https://example.test")
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    @Test("App assets build in production boots without a base URL")
    func assetsCommandIsExempt() async throws {
        let app = try await Application.make(
            Environment(name: "production", arguments: ["App", "assets", "build"]))
        do {
            try app.cumulus.routes(ProseRoutes.self)
            _ = try app.testing()
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }

    private func expectBootRefused(in name: String) async throws {
        let app = try await Application.make(Environment(name: name, arguments: ["App"]))
        do {
            try app.cumulus.routes(ProseRoutes.self)
            let error = #expect(throws: BaseURLError.self) { _ = try app.testing() }
            #expect(error == .notSet(environment: name))
            #expect(error?.description.contains("app.cumulus.baseURL") == true)
        } catch {
            try? await app.asyncShutdown()
            throw error
        }
        try await app.asyncShutdown()
    }
}
