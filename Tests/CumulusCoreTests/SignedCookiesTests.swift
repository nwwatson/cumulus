import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: - Support

/// The cookies a browser holds between requests: each response's
/// `Set-Cookie` headers update it, and ``headers`` sends it back. A cookie
/// the response deleted (`Max-Age=0`) is dropped.
struct CookieJar {
    var cookies: [String: String] = [:]

    mutating func absorb(_ response: TestingHTTPResponse) {
        for header in response.headers[.setCookie] {
            let pair = header.prefix { $0 != ";" }
            guard let equals = pair.firstIndex(of: "=") else { continue }
            let name = String(pair[..<equals])
            cookies[name] = header.contains("Max-Age=0") ? nil : String(pair[pair.index(after: equals)...])
        }
    }

    /// The `Cookie` header for the next request.
    var headers: HTTPHeaders {
        guard !cookies.isEmpty else { return [:] }
        return [
            "Cookie": cookies.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(
                separator: "; ")
        ]
    }
}

extension Environment {
    /// Testing with an explicit command line, so `assets` is never in it.
    static let testingApp = Environment(name: "testing", arguments: ["App"])
}

/// A 64-byte `SECRET_KEY_BASE`.
let productionSecret = String(repeating: "0123456789abcdef", count: 4)

/// Makes an app in `environment`, configures secrets from `secret` (unless
/// `configureSecrets` is false), sets a base URL, registers `routes`, runs
/// `test` and shuts the app down.
func withCookieApp<R: RouteDefinition>(
    _ environment: Environment = .testingApp, secret: String? = productionSecret,
    configureSecrets: Bool = true, routes: R.Type, logs: LogRecorder = LogRecorder(),
    setup: (Application) throws -> Void = { _ in },
    _ test: (Application) async throws -> Void
) async throws {
    let app = try await Application.make(
        environment,
        logger: Logger(label: "cumulus.cookies.test") { _ in CapturingLogHandler(recorder: logs) })
    do {
        try setup(app)
        // A production app must say where it is served (ADR 0042 decision 4).
        app.cumulus.baseURL = try BaseURL("https://example.test")
        if configureSecrets { try app.cumulus.secrets.configure(reading: secret) }
        try app.cumulus.routes(routes)
        try await test(app)
    } catch {
        try? await app.asyncShutdown()
        throw error
    }
    try await app.asyncShutdown()
}

/// `string` percent-encoded for a query value.
func queryValue(_ string: String) -> String {
    string.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
}

/// A fixed expiry: `Fri, 15 Jan 2027 08:00:00 GMT`.
let fixedExpiry = Date(timeIntervalSince1970: 1_800_000_000)

/// Reads, writes and deletes the signed cookie named by `?name=`
/// (`session_token` by default). Each answers what a read sees afterwards,
/// or `<nil>`.
struct CookieController: Controller {
    private func name(_ req: Request) -> String {
        req.query[String.self, at: "name"] ?? "session_token"
    }

    private func readBack(_ req: Request) -> String {
        req.signedCookies[name(req)] ?? "<nil>"
    }

    func read(_ req: Request) async throws -> String {
        readBack(req)
    }

    func set(_ req: Request) async throws -> String {
        let expires = req.query[Double.self, at: "expires"].map(Date.init(timeIntervalSince1970:))
        req.signedCookies.set(name(req), req.query[String.self, at: "value"] ?? "", expires: expires)
        return readBack(req)
    }

    func delete(_ req: Request) async throws -> String {
        req.signedCookies.delete(name(req))
        return readBack(req)
    }

    func setThenDelete(_ req: Request) async throws -> String {
        req.signedCookies.set(name(req), "v")
        req.signedCookies.delete(name(req))
        return readBack(req)
    }

    /// Sets a cookie of its own through `response.cookies` beside a signed
    /// one.
    func mixed(_ req: Request) async throws -> Response {
        req.signedCookies.set("session_token", "v")
        let response = Response(status: .ok)
        response.cookies["plain"] = HTTPCookies.Value(string: "x")
        return response
    }
}

/// Sets a cookie and the flash, then redirects by throwing.
private struct SignInRedirect: BeforeFilter {
    func before(_ req: Request) async throws {
        req.signedCookies.set("return_to", "/admin")
        req.flash.alert = "Please sign in."
        throw Abort.redirect(to: RoutePath("/session/new"))
    }
}

enum CookieRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(before: SignInRedirect()) {
            Get("guarded", CookieController.read)
        }
        Get("read", CookieController.read)
        Get("set", CookieController.set)
        Get("delete", CookieController.delete)
        Get("set-then-delete", CookieController.setThenDelete)
        Get("mixed", CookieController.mixed)
    }
}

/// Sets `session_token` to `value` on `app` and answers the raw cookie
/// value the response carried.
func signedValue(_ value: String, on app: Application, name: String = "session_token") async throws -> String
{
    var jar = CookieJar()
    try await app.testing().test(.GET, "/set?name=\(name)&value=\(queryValue(value))") { response in
        jar.absorb(response)
    }
    return try #require(jar.cookies.values.first)
}

/// `text` with its final character replaced by each of the other 63
/// base64url characters, in alphabet order.
func finalCharacterVariants(of text: Substring) -> [String] {
    let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    let stem = text.dropLast()
    return alphabet.filter { $0 != text.last }.map { stem + String($0) }
}

// MARK: - Tests

/// How a sent cookie was altered.
enum Tamper: String, CaseIterable, Sendable, CustomStringConvertible {
    case valueChanged, macChanged, macTruncated, noDot, junk, otherName

    var description: String { rawValue }

    /// The cookie name and value to send, given the genuine signed value of
    /// `session_token`.
    func apply(to signed: String) -> (name: String, value: String) {
        let dot = signed.lastIndex(of: ".")!
        let value = signed[..<dot]
        let mac = signed[signed.index(after: dot)...]
        switch self {
        case .valueChanged:
            return ("session_token", Base64URL.encode(Array("other".utf8)) + "." + mac)
        case .macChanged:
            let flipped: Character = mac.first == "A" ? "B" : "A"
            return ("session_token", value + "." + String(flipped) + mac.dropFirst())
        case .macTruncated:
            return ("session_token", value + "." + mac.dropLast(4))
        case .noDot:
            return ("session_token", String(value + mac))
        case .junk:
            return ("session_token", "!!not-a-cookie!!")
        case .otherName:
            return ("other", signed)
        }
    }
}

/// `req.signedCookies` (ADR 0029 decisions 1 and 6).
@Suite("Signed cookies")
struct SignedCookiesTests {
    @Test(
        "a value set on one response reads back on the next request",
        arguments: ["plain", #"say "hi""#, "café crème", "a;b=c", ""])
    func roundTrip(value: String) async throws {
        try await withCookieApp(routes: CookieRoutes.self) { app in
            var jar = CookieJar()
            try await app.testing().test(.GET, "/set?value=\(queryValue(value))") { response in
                #expect(response.body.string == value)
                jar.absorb(response)
            }
            try await app.testing().test(.GET, "/read", headers: jar.headers) { response in
                #expect(response.status == .ok)
                #expect(response.body.string == value)
            }
        }
    }

    @Test("an altered cookie reads as nil, not as an error page", arguments: Tamper.allCases)
    func tamperedCookieReadsNil(tamper: Tamper) async throws {
        try await withCookieApp(routes: CookieRoutes.self) { app in
            let signed = try await signedValue("secret-token", on: app)
            let (name, value) = tamper.apply(to: signed)
            try await app.testing().test(.GET, "/read?name=\(name)", headers: ["Cookie": "\(name)=\(value)"])
            {
                response in
                #expect(response.status == .ok)
                #expect(response.body.string == "<nil>")
            }
        }
    }

    /// Base64url's final character can carry bits that belong to no byte;
    /// a cookie with those bits changed is still an altered cookie.
    @Test(
        "a cookie whose final value or MAC character was altered reads as nil",
        arguments: ["x", "xy", "secret-token"])
    func finalCharacterTamperReadsNil(value: String) async throws {
        try await withCookieApp(routes: CookieRoutes.self) { app in
            let signed = try await signedValue(value, on: app)
            let dot = signed.lastIndex(of: ".")!
            let valueHalf = signed[..<dot]
            let macHalf = signed[signed.index(after: dot)...]
            let altered =
                finalCharacterVariants(of: macHalf).map { valueHalf + "." + $0 }
                + finalCharacterVariants(of: valueHalf).map { $0 + "." + macHalf }
            #expect(altered.count == 126)
            for cookie in altered {
                try await app.testing().test(.GET, "/read", headers: ["Cookie": "session_token=\(cookie)"]) {
                    response in
                    #expect(response.status == .ok, "\(cookie)")
                    #expect(response.body.string == "<nil>", "\(cookie)")
                }
            }
            try await app.testing().test(.GET, "/read", headers: ["Cookie": "session_token=\(signed)"]) {
                response in
                #expect(response.body.string == value)
            }
        }
    }

    @Test("in testing the header has HttpOnly, SameSite=Lax and Path=/, and no Secure or Domain")
    func testingHeader() async throws {
        try await withCookieApp(routes: CookieRoutes.self) { app in
            try await app.testing().test(
                .GET, "/set?value=v&expires=\(Int(fixedExpiry.timeIntervalSince1970))"
            ) {
                response in
                let headers = response.headers[.setCookie]
                #expect(headers.count == 1)
                let header = try #require(headers.first)
                let value = String(header.prefix { $0 != ";" }.dropFirst("session_token=".count))
                #expect(
                    header
                        == "session_token=\(value); Expires=Fri, 15 Jan 2027 08:00:00 GMT; Path=/; HttpOnly; SameSite=Lax"
                )
            }
        }
    }

    @Test("in production the name has __Host- and the header has Secure")
    func productionHeader() async throws {
        try await withCookieApp(.production(), routes: CookieRoutes.self) { app in
            var jar = CookieJar()
            try await app.testing().test(.GET, "/set?value=v") { response in
                let header = try #require(response.headers[.setCookie].first)
                let value = String(header.prefix { $0 != ";" }.dropFirst("__Host-session_token=".count))
                #expect(header == "__Host-session_token=\(value); Path=/; Secure; HttpOnly; SameSite=Lax")
                #expect(!header.contains("Domain"))
                jar.absorb(response)
            }
            try await app.testing().test(.GET, "/read", headers: jar.headers) { response in
                #expect(response.body.string == "v")
            }
            let value = try #require(jar.cookies["__Host-session_token"])
            try await app.testing().test(.GET, "/read", headers: ["Cookie": "session_token=\(value)"]) {
                response in
                #expect(response.body.string == "<nil>")
            }
        }
    }

    @Test(
        "delete expires the cookie at the epoch",
        arguments: [
            (
                Environment.testingApp,
                "session_token=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/; HttpOnly; SameSite=Lax"
            ),
            (
                Environment.production(),
                "__Host-session_token=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/; Secure; HttpOnly; SameSite=Lax"
            ),
        ])
    func deleteHeader(environment: Environment, expected: String) async throws {
        try await withCookieApp(environment, routes: CookieRoutes.self) { app in
            try await app.testing().test(.GET, "/delete") { response in
                #expect(response.headers[.setCookie] == [expected])
            }
        }
    }

    @Test("a read sees this request's set and delete")
    func readSeesThisRequestsWrites() async throws {
        try await withCookieApp(routes: CookieRoutes.self) { app in
            var jar = CookieJar()
            try await app.testing().test(.GET, "/set?value=new") { response in
                #expect(response.body.string == "new")
                jar.absorb(response)
            }
            try await app.testing().test(.GET, "/delete", headers: jar.headers) { response in
                #expect(response.body.string == "<nil>")
            }
        }
    }

    @Test("set then delete of one name sends one header")
    func setThenDeleteSendsOneHeader() async throws {
        try await withCookieApp(routes: CookieRoutes.self) { app in
            try await app.testing().test(.GET, "/set-then-delete") { response in
                #expect(response.body.string == "<nil>")
                #expect(response.headers[.setCookie].count == 1)
                #expect(response.headers[.setCookie].first?.hasPrefix("session_token=; ") == true)
            }
        }
    }

    @Test("a filter's thrown redirect carries its cookie and its flash")
    func thrownRedirectKeepsCookies() async throws {
        try await withCookieApp(routes: CookieRoutes.self) { app in
            try await app.testing().test(.GET, "/guarded") { response in
                #expect(response.status == .seeOther)
                #expect(response.headers.first(name: .location) == "/session/new")
                let names = response.headers[.setCookie].map { String($0.prefix { $0 != "=" }) }
                #expect(names == ["flash", "return_to"])
            }
        }
    }

    @Test("a cookie the action set itself survives beside a signed one")
    func appCookieSurvives() async throws {
        try await withCookieApp(routes: CookieRoutes.self) { app in
            try await app.testing().test(.GET, "/mixed") { response in
                let headers = response.headers[.setCookie]
                #expect(headers.count == 2)
                #expect(headers.contains { $0.hasPrefix("plain=x") })
                #expect(headers.contains { $0.hasPrefix("session_token=") })
            }
        }
    }
}
