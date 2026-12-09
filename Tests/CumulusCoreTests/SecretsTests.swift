import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: - Support

/// A write action, so a table has a route that is not GET.
private struct WritesController: Controller {
    func create(_ req: Request) async throws -> FormOutcome {
        .redirect(to: RoutePath("/"))
    }
}

private enum WriteRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get("read", CookieController.read)
        Resources(create: WritesController.create)
    }
}

/// Sets `req.flash` and renders nothing.
private struct FlashWriterController: Controller {
    func index(_ req: Request) async throws -> String {
        req.flash.notice = "Saved."
        return "ok"
    }
}

private enum FlashWriterRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get("flash", FlashWriterController.index)
        Get("set", CookieController.set)
        Get("read", CookieController.read)
    }
}

// MARK: - Tests

/// `app.cumulus.secrets` (ADR 0029 decision 1).
@Suite("Secrets")
struct SecretsTests {
    @Test(
        "testing and development boot with no value, and a second configure adds nothing",
        arguments: [Environment.testingApp, .developmentApp])
    func localEnvironmentsBoot(environment: Environment) async throws {
        try await withCookieApp(environment, secret: nil, routes: CookieRoutes.self) { app in
            try app.cumulus.secrets.configure(reading: nil)
            try await app.testing().test(.GET, "/set?value=v") { response in
                #expect(response.headers[.setCookie].count == 1)
            }
        }
    }

    @Test(
        "production and staging refuse to boot without a long enough value",
        arguments: ["production", "staging"], [nil, "", String(repeating: "x", count: 31)])
    func otherEnvironmentsRefuse(name: String, value: String?) async throws {
        let app = try await Application.make(Environment(name: name, arguments: ["App"]))
        let expected: SecretsError =
            switch value {
            case nil, "": .missing(variable: "SECRET_KEY_BASE", environment: name)
            default: .tooShort(variable: "SECRET_KEY_BASE", bytes: 31)
            }
        #expect(throws: expected) { try app.cumulus.secrets.configure(reading: value) }
        try await app.asyncShutdown()
    }

    @Test("32 bytes boots in production", arguments: ["production", "staging"])
    func thirtyTwoBytesBoots(name: String) async throws {
        try await withCookieApp(
            Environment(name: name, arguments: ["App"]), secret: String(repeating: "x", count: 32),
            routes: CookieRoutes.self
        ) { app in
            try await app.testing().test(.GET, "/set?value=v") { response in
                #expect(response.headers[.setCookie].first?.hasPrefix("__Host-session_token=") == true)
            }
        }
    }

    @Test("the error names the variable and the fix, never the value")
    func errorText() {
        let missing = SecretsError.missing(variable: "SECRET_KEY_BASE", environment: "production").description
        let short = SecretsError.tooShort(variable: "SECRET_KEY_BASE", bytes: 5).description
        for text in [missing, short] {
            #expect(text.contains("SECRET_KEY_BASE"))
            #expect(text.contains("at least 32 bytes"))
            #expect(text.contains("openssl rand -hex 64"))
        }
        #expect(missing.contains("production"))
        #expect(short.contains("5 bytes"))
        #expect(!short.contains("hunter2"))
    }

    @Test(
        "notConfigured names the feature, the call that turns it on and the variable",
        arguments: ["StartFormToken", "SignedMessage"])
    func notConfiguredText(feature: String) {
        let text = SecretsError.notConfigured(feature: feature).description
        #expect(text.contains(feature))
        #expect(text.contains("try app.cumulus.secrets.configure()"))
        #expect(text.contains("SECRET_KEY_BASE"))
    }

    @Test("the key matters: another key reads nil, the same key reads back")
    func theKeyMatters() async throws {
        let other = String(repeating: "fedcba9876543210", count: 4)
        try await withCookieApp(.production(), routes: CookieRoutes.self) { first in
            let signed = try await signedValue("token", on: first)
            let cookie: HTTPHeaders = ["Cookie": "__Host-session_token=\(signed)"]
            try await withCookieApp(.production(), secret: other, routes: CookieRoutes.self) { second in
                try await second.testing().test(.GET, "/read", headers: cookie) { response in
                    #expect(response.body.string == "<nil>")
                }
            }
            try await withCookieApp(.production(), routes: CookieRoutes.self) { third in
                try await third.testing().test(.GET, "/read", headers: cookie) { response in
                    #expect(response.body.string == "token")
                }
            }
        }
    }

    @Test("App assets build in production needs no value, and write routes then register")
    func assetsBuildIsExempt() async throws {
        try await withCookieApp(
            .production(["App", "assets", "build"]), secret: nil, routes: WriteRoutes.self
        ) { app in
            #expect(app.cumulus.routeTable.map(\.method) == [.GET, .POST])
        }
    }

    @Test("a write route without configure() throws, and registers nothing")
    func writeRouteNeedsSecrets() async throws {
        try await withApp { app in
            #expect(throws: RouteError.secretsNotConfigured(method: "POST", path: "/writes")) {
                try app.cumulus.routes(WriteRoutes.self)
            }
            #expect(app.cumulus.routeTable.isEmpty)
        }
    }

    @Test("GET routes only, no configure(): boots, reads nothing, and writes log an error and send nothing")
    func getOnlyAppBoots() async throws {
        let signed = try await {
            var value = ""
            try await withCookieApp(routes: CookieRoutes.self) { app in
                value = try await signedValue("v", on: app)
            }
            return value
        }()
        let logs = LogRecorder()
        try await withCookieApp(configureSecrets: false, routes: FlashWriterRoutes.self, logs: logs) { app in
            try await app.testing().test(.GET, "/read", headers: ["Cookie": "session_token=\(signed)"]) {
                response in
                #expect(response.body.string == "<nil>")
            }
            try await app.testing().test(.GET, "/set?value=v") { response in
                #expect(response.status == .ok)
                #expect(response.body.string == "<nil>")
                #expect(response.headers[.setCookie].isEmpty)
            }
            #expect(logs.errors.count == 1)
            #expect(logs.errors.first?.contains("app.cumulus.secrets.configure()") == true)
            try await app.testing().test(.GET, "/flash") { response in
                #expect(response.status == .ok)
                #expect(response.headers[.setCookie].isEmpty)
            }
            #expect(logs.errors.count == 2)
        }
    }
}
