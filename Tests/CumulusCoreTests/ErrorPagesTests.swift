import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: - Support

/// A fresh `public/`-like directory holding `pages` (file name → contents).
private func publicDirectory(_ pages: [String: String] = [:]) throws -> String {
    let directory = FileManager.default.temporaryDirectory
        .appendingPathComponent("cumulus-error-pages-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    for (name, contents) in pages {
        try contents.write(to: directory.appendingPathComponent(name), atomically: true, encoding: .utf8)
    }
    return directory.path + "/"
}

private let notFoundPage = "<!DOCTYPE html><title>Gone</title><h1>Prose: not here</h1>"
private let serverErrorPage = "<!DOCTYPE html><h1>Prose: broke</h1>"

/// A JSON scalar, to compare Vapor's error body without depending on key order.
private enum AnyCodableValue: Decodable, Equatable {
    case bool(Bool)
    case string(String)

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) {
            self = .bool(bool)
        } else {
            self = .string(try container.decode(String.self))
        }
    }
}

/// An error that is not an `AbortError`, so it answers 500.
private struct Boom: Error {}

/// An error whose text needs escaping.
private struct Unsafe: Error, CustomStringConvertible {
    var description: String { "<script>alert('x')</script> & more" }
}

private let developmentApp = Environment(name: "development", arguments: ["App"])
private let productionApp = Environment(name: "production", arguments: ["App"])

/// Makes an app with error pages from `directory`, a few routes that throw,
/// runs `test` and shuts the app down.
private func withErrorPagesApp(
    in directory: String, environment: Environment = .testingApp, logs: LogRecorder = LogRecorder(),
    _ test: (Application) async throws -> Void
) async throws {
    let app = try await Application.make(
        environment,
        logger: Logger(label: "cumulus.error-pages.test") { _ in CapturingLogHandler(recorder: logs) })
    do {
        app.cumulus.errorPages(in: directory)
        app.get("posts", ":slug") { _ -> String in throw Abort(.notFound) }
        app.get("boom") { _ -> String in throw Boom() }
        app.get("unsafe") { _ -> String in throw Unsafe() }
        app.get("field") { _ -> String in throw FormError.missing(field: "title") }
        app.get("sourced") { _ -> String in
            throw Abort(
                .internalServerError, reason: "no author", file: "App/PostsController.swift", line: 18)
        }
        app.get("teapot") { _ -> String in throw Abort(.imATeapot, reason: "secret detail") }
        app.get("moved") { _ -> String in throw Abort.redirect(to: "/elsewhere") }
        app.get("busy") { _ -> String in
            throw Abort(.serviceUnavailable, headers: ["Retry-After": "120"])
        }
        app.get("fine") { _ in "fine" }
        try await test(app)
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

// MARK: - Tests

@Suite("Error pages (ADR 0039)")
struct ErrorPagesTests {
    @Test("a thrown 404 answers public/404.html as HTML, keeping the status")
    func thrownNotFoundServesThePage() async throws {
        let directory = try publicDirectory(["404.html": notFoundPage])
        try await withErrorPagesApp(in: directory) { app in
            try await app.testing().test(.GET, "/posts/a-draft", headers: ["Accept": "text/html"]) {
                response in
                #expect(response.status == .notFound)
                #expect(response.headers.contentType == .html)
                #expect(response.body.string == notFoundPage)
            }
        }
    }

    @Test("a URL no route matches answers public/404.html")
    func unknownRouteServesThePage() async throws {
        let directory = try publicDirectory(["404.html": notFoundPage])
        try await withErrorPagesApp(in: directory) { app in
            try await app.testing().test(.GET, "/colophon") { response in
                #expect(response.status == .notFound)
                #expect(response.headers.contentType == .html)
                #expect(response.body.string == notFoundPage)
            }
        }
    }

    @Test(
        "HTML is the default: no Accept, */*, a browser's and Turbo's header",
        arguments: [
            nil, "*/*",
            "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8",
            "text/vnd.turbo-stream.html, text/html, application/xhtml+xml",
            "application/json;q=0.5, text/html",
        ])
    func htmlIsTheDefault(accept: String?) async throws {
        let directory = try publicDirectory(["404.html": notFoundPage])
        try await withErrorPagesApp(in: directory) { app in
            let headers: HTTPHeaders = accept.map { ["Accept": $0] } ?? [:]
            try await app.testing().test(.GET, "/posts/a-draft", headers: headers) { response in
                #expect(response.headers.contentType == .html)
                #expect(response.body.string == notFoundPage)
            }
        }
    }

    @Test(
        "a request that ranks JSON above HTML gets Vapor's JSON body",
        arguments: ["application/json", "application/json, text/html;q=0.5", "application/*"])
    func jsonOnRequest(accept: String) async throws {
        let directory = try publicDirectory(["404.html": notFoundPage])
        try await withErrorPagesApp(in: directory) { app in
            try await app.testing().test(.GET, "/posts/a-draft", headers: ["Accept": accept]) {
                response in
                #expect(response.status == .notFound)
                #expect(response.headers.contentType == .json)
                let body = try JSONDecoder().decode(
                    [String: AnyCodableValue].self, from: Data(response.body.readableBytesView))
                #expect(body == ["error": .bool(true), "reason": .string("Not Found")])
            }
        }
    }

    @Test("a 500 serves public/500.html and never shows the error")
    func serverErrorServesThePage() async throws {
        let directory = try publicDirectory(["500.html": serverErrorPage])
        try await withErrorPagesApp(in: directory) { app in
            try await app.testing().test(.GET, "/boom") { response in
                #expect(response.status == .internalServerError)
                #expect(response.headers.contentType == .html)
                #expect(response.body.string == serverErrorPage)
            }
        }
    }

    // ADR 0107.
    @Test("in development a 500 shows the error and the request, escaped")
    func developmentShowsTheCause() async throws {
        let directory = try publicDirectory(["500.html": serverErrorPage])
        try await withErrorPagesApp(in: directory, environment: developmentApp) { app in
            try await app.testing().test(.GET, "/unsafe?next=<b>") { response in
                #expect(response.status == .internalServerError)
                #expect(response.headers.contentType == .html)
                #expect(response.headers.first(name: .cacheControl) == "no-store")
                let body = response.body.string
                #expect(body.contains("<h1>500 Internal Server Error</h1>"))
                #expect(
                    body.contains(
                        "Unsafe: &lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt; &amp; more"))
                #expect(body.contains("GET /unsafe?next="))
                #expect(!body.contains("<script>"))
                #expect(!body.contains("next=<b>"))
                #expect(body.contains("public/500.html"))
                // A plain Swift error records no place, so none is shown.
                #expect(!body.contains(".swift"))
            }
        }
    }

    @Test("in development the page names the file and line an error carries")
    func developmentShowsTheSource() async throws {
        try await withErrorPagesApp(in: try publicDirectory(), environment: developmentApp) { app in
            try await app.testing().test(.GET, "/sourced") { response in
                #expect(response.status == .internalServerError)
                #expect(response.body.string.contains("Abort: no author"))
                #expect(response.body.string.contains("App/PostsController.swift:18"))
            }
        }
    }

    @Test("in development a 400 shows its cause; a 404 keeps its page; JSON is unchanged")
    func developmentOtherStatuses() async throws {
        let directory = try publicDirectory(["404.html": notFoundPage])
        try await withErrorPagesApp(in: directory, environment: developmentApp) { app in
            try await app.testing().test(.GET, "/field") { response in
                #expect(response.status == .badRequest)
                #expect(
                    response.body.string.contains(
                        "FormError: The form field &#39;title&#39; is missing."))
            }
            try await app.testing().test(.GET, "/posts/a-draft") { response in
                #expect(response.body.string == notFoundPage)
            }
            try await app.testing().test(.GET, "/boom", headers: ["Accept": "application/json"]) { response in
                #expect(response.headers.contentType == .json)
            }
        }
    }

    @Test("production and testing never show the cause", arguments: [productionApp, .testingApp])
    func otherEnvironmentsHideTheCause(environment: Environment) async throws {
        let directory = try publicDirectory(["500.html": serverErrorPage])
        try await withErrorPagesApp(in: directory, environment: environment) { app in
            for path in ["/boom", "/unsafe", "/sourced"] {
                try await app.testing().test(.GET, path) { response in
                    #expect(response.status == .internalServerError)
                    #expect(response.body.string == serverErrorPage)
                }
            }
            try await app.testing().test(.GET, "/field") { response in
                #expect(response.status == .badRequest)
                #expect(!response.body.string.contains("title&#39;"))
            }
        }
    }

    @Test("only a debug build in development shows the cause")
    func releaseBuildsHideTheCause() {
        #expect(ErrorPagesMiddleware.showsCause(in: developmentApp, isDebugBuild: true))
        #expect(!ErrorPagesMiddleware.showsCause(in: developmentApp, isDebugBuild: false))
        #expect(!ErrorPagesMiddleware.showsCause(in: productionApp, isDebugBuild: true))
        #expect(!ErrorPagesMiddleware.showsCause(in: .testingApp, isDebugBuild: true))
    }

    @Test("with no file for the status, a built-in page names it and hides the reason")
    func builtInFallback() async throws {
        let directory = try publicDirectory()
        try await withErrorPagesApp(in: directory) { app in
            try await app.testing().test(.GET, "/teapot") { response in
                #expect(response.status == .imATeapot)
                #expect(response.headers.contentType == .html)
                let body = response.body.string
                #expect(body.hasPrefix("<!DOCTYPE html>"))
                #expect(body.contains("<h1>418 I&#39;m a teapot</h1>"))
                #expect(!body.contains("secret detail"))
            }
        }
    }

    @Test("an edited page shows on the next error, without a restart")
    func pageIsReadEachTime() async throws {
        let directory = try publicDirectory(["404.html": notFoundPage])
        try await withErrorPagesApp(in: directory) { app in
            try await app.testing().test(.GET, "/posts/a") { response in
                #expect(response.body.string == notFoundPage)
            }
            try "edited".write(toFile: directory + "404.html", atomically: true, encoding: .utf8)
            try await app.testing().test(.GET, "/posts/a") { response in
                #expect(response.body.string == "edited")
            }
        }
    }

    @Test("the error's headers are kept")
    func headersAreKept() async throws {
        let directory = try publicDirectory()
        try await withErrorPagesApp(in: directory) { app in
            try await app.testing().test(.GET, "/busy") { response in
                #expect(response.status == .serviceUnavailable)
                #expect(response.headers.first(name: "Retry-After") == "120")
                #expect(response.headers.contentType == .html)
            }
        }
    }

    @Test("a thrown redirect keeps its status, Location and empty body")
    func redirectIsUntouched() async throws {
        let directory = try publicDirectory(["404.html": notFoundPage])
        try await withErrorPagesApp(in: directory) { app in
            try await app.testing().test(.GET, "/moved") { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/elsewhere")
                #expect(response.headers.contentType != .html)
            }
        }
    }

    @Test("a response that is not an error passes through")
    func successPassesThrough() async throws {
        let directory = try publicDirectory()
        try await withErrorPagesApp(in: directory) { app in
            try await app.testing().test(.GET, "/fine") { response in
                #expect(response.status == .ok)
                #expect(response.body.string == "fine")
            }
        }
    }

    @Test("it takes ErrorMiddleware's place, so signed cookies stay outside it")
    func replacesErrorMiddlewareInPlace() async throws {
        let app = try await Application.make(.testingApp)
        try app.cumulus.secrets.configure(reading: productionSecret)
        let before = app.middleware.resolve()
        let errorIndex = before.firstIndex { $0 is ErrorMiddleware } ?? -1
        #expect(errorIndex > 0)
        guard errorIndex > 0 else { return try await app.asyncShutdown() }

        app.cumulus.errorPages(in: "/tmp/public/")
        let after = app.middleware.resolve()

        #expect(after.count == before.count)
        #expect(!after.contains { $0 is ErrorMiddleware })
        #expect(after[errorIndex] is ErrorPagesMiddleware)
        #expect(after[0] is SignedCookiesMiddleware)

        app.cumulus.errorPages(in: "/srv/public/")
        let again = app.middleware.resolve()
        #expect(again.count == before.count)
        #expect((again[errorIndex] as? ErrorPagesMiddleware)?.directory == "/srv/public/")
        try await app.asyncShutdown()
    }

    @Test("with no ErrorMiddleware left, it is inserted at the beginning")
    func insertedWhenListWasReplaced() async throws {
        let app = try await Application.make(.testingApp)
        app.middleware = Middlewares()
        app.cumulus.errorPages(in: "/tmp/public/")
        let middleware = app.middleware.resolve()
        #expect(middleware.count == 1)
        #expect(middleware.first is ErrorPagesMiddleware)
        try await app.asyncShutdown()
    }
}
