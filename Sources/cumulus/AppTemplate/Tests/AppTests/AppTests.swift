import Foundation
import Testing
import Vapor
import VaporTesting

@testable import App

/// Boots the app the way it boots for real and proves a route reaches a
/// compiled template through the `Controller` / `render(_:)` bridge
/// (ADR 0006), and that `public/` is served on a case-sensitive filesystem.
/// Booting through `configure` connects to the database, so these need the
/// test database (`CUMULUS_TEST_MONGO_URL`, see `.env.example`).
@Suite("App")
struct AppTests {
    @Test("GET / renders the home page")
    func getRootRendersTheHomePage() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                    #expect(response.body.string.contains(#"<p class="greeting">Hello, world!</p>"#))
                }
            )
        }
    }

    @Test("the layout tracks the stylesheet and renders the importmap")
    func layoutRendersTheImportmap() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/",
                afterResponse: { response in
                    let body = response.body.string
                    #expect(
                        body.contains(
                            #"<link rel="stylesheet" href="/assets/tailwind.css" data-turbo-track="reload">"#)
                    )
                    #expect(body.contains(#"<script type="importmap" data-turbo-track="reload">"#))
                    #expect(body.contains(#"<script type="module">import "application"</script>"#))
                }
            )
        }
    }

    @Test("the importmap is valid JSON and every pin is served")
    func theImportmapIsValidAndServed() async throws {
        try await withApp(configure: configure) { app in
            var imports: [String: String] = [:]
            try await app.testing().test(
                .GET, "/",
                afterResponse: { response in
                    let body = response.body.string
                    let open = #"<script type="importmap" data-turbo-track="reload">"#
                    guard let start = body.range(of: open),
                        let end = body.range(of: "</script>", range: start.upperBound..<body.endIndex),
                        let object = try? JSONSerialization.jsonObject(
                            with: Data(body[start.upperBound..<end.lowerBound].utf8))
                            as? [String: [String: String]],
                        let found = object["imports"]
                    else {
                        Issue.record("no valid importmap JSON in the page")
                        return
                    }
                    imports = found
                }
            )
            #expect(
                Set(imports.keys) == [
                    "application", "@hotwired/turbo", "@hotwired/stimulus", "@hotwired/stimulus-loading",
                    "controllers", "controllers/application",
                ])
            for (name, path) in imports {
                try await app.testing().test(
                    .GET, path,
                    afterResponse: { response in
                        #expect(response.status == .ok, "\(name) at \(path)")
                        #expect(
                            response.headers.first(name: .contentType)?.contains("javascript") == true,
                            "\(name) at \(path)")
                        #expect(!response.body.string.isEmpty, "\(name) at \(path)")
                        if name == "@hotwired/turbo" {
                            #expect(response.body.string.hasPrefix("/*!\nTurbo 8.0.23"))
                        }
                    }
                )
            }
        }
    }

    @Test("GET /up answers ok")
    func getUpAnswersOk() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/up",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.body.string == "ok")
                    #expect(response.headers.first(name: .contentType)?.hasPrefix("text/plain") == true)
                }
            )
        }
    }

    @Test("GET /robots.txt is served from public/")
    func getRobotsTxtIsServedFromPublic() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/robots.txt",
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.first(name: .cacheControl) == "no-cache")
                    #expect(
                        response.body.string
                            == """
                            # See https://www.robotstxt.org/robotstxt.html for documentation on how to use the robots.txt file
                            User-agent: *

                            """)
                }
            )
        }
    }

    @Test("GET /assets/missing.css is 404")
    func getMissingAssetIs404() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/assets/missing.css",
                afterResponse: { response in
                    #expect(response.status == .notFound)
                }
            )
        }
    }

    @Test("an unknown route answers public/404.html")
    func unknownRouteIs404() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/nope",
                afterResponse: { response in
                    #expect(response.status == .notFound)
                    #expect(response.headers.contentType == .html)
                    #expect(response.body.string.contains("doesn&#39;t exist"))
                }
            )
        }
    }

    @Test("an unknown route answers JSON when the request asks for it")
    func unknownRouteIsJSONOnRequest() async throws {
        try await withApp(configure: configure) { app in
            try await app.testing().test(
                .GET, "/nope", headers: ["Accept": "application/json"],
                afterResponse: { response in
                    #expect(response.status == .notFound)
                    #expect(response.headers.contentType == .json)
                }
            )
        }
    }
}
