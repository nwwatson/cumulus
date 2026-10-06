import CumulusView
import Foundation
import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

private enum Current {
    static let token = RequestLocal<String>()
}

/// Line of `Current.token`'s declaration, for the message assertions.
private let tokenLine = #line - 4

private struct LoadToken: BeforeFilter {
    func before(_ req: Request) async throws {
        Current.token.value = req.headers.first(name: "X-Token") ?? "none"
    }
}

private struct TokenPage: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.text(Current.token.value)
    }
}

private struct EchoController: Controller {
    func show(_ req: Request) async throws -> some AsyncResponseEncodable {
        await Task.yield()
        return render(TokenPage())
    }
}

private enum TokenRoutes: RouteDefinition {
    static var body: some RouteContent {
        Group(before: LoadToken()) {
            Get("echo", EchoController.show)
        }
    }
}

private let site = "CumulusCoreTests/RequestLocalTests.swift:\(tokenLine)"

@Suite("RequestLocal")
struct RequestLocalTests {
    @Test("a filter's value reaches the template the action renders")
    func aFilterValueReachesTheTemplate() async throws {
        try await withApp { app in
            try app.cumulus.routes(TokenRoutes.self)
            try await app.testing().test(
                .GET, "/echo", headers: ["X-Token": "abc"],
                afterResponse: { response in
                    #expect(response.status == .ok)
                    #expect(response.headers.first(name: .contentType) == "text/html; charset=utf-8")
                    #expect(response.body.string == "abc")
                })
        }
    }

    @Test("fifty concurrent requests each see their own value")
    func fiftyConcurrentRequestsEachSeeTheirOwnValue() async throws {
        try await withApp { app in
            try app.cumulus.routes(TokenRoutes.self)
            let tester = try app.testing()
            try await withThrowingTaskGroup(of: Void.self) { group in
                for i in 0..<50 {
                    group.addTask {
                        try await tester.test(
                            .GET, "/echo", headers: ["X-Token": "t\(i)"],
                            afterResponse: { response in
                                #expect(response.body.string == "t\(i)")
                            })
                    }
                }
                try await group.waitForAll()
            }
        }
    }

    @Test("run scopes a value for the body only")
    func runScopesAValueForTheBodyOnly() {
        let seen = RequestScope.run { () -> String in
            Current.token.value = "inside"
            return Current.token.value
        }
        #expect(seen == "inside")
        #expect(RequestScope.current == nil)
    }

    @Test("the messages name the declaration site")
    func theMessagesNameTheDeclarationSite() {
        #expect(
            Current.token.unscopedMessage("read")
                == "RequestLocal<String> declared at \(site) was read outside a request scope; "
                + "only before filters, the action and the render it returns run inside one — "
                + "wrap other callers in RequestScope.run")
        #expect(Current.token.unscopedMessage("set").contains("was set outside a request scope"))
        #expect(
            Current.token.unsetMessage
                == "RequestLocal<String> declared at \(site) was read before anything set it; "
                + "set .value in a BeforeFilter on the route's Group")
    }

    @Test("reading outside a scope traps with the message")
    func readingOutsideAScopeTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            _ = Current.token.value
        }
        let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
        #expect(stderr.contains(Current.token.unscopedMessage("read")))
    }

    @Test("setting outside a scope traps with the message")
    func settingOutsideAScopeTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            Current.token.value = "x"
        }
        let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
        #expect(stderr.contains(Current.token.unscopedMessage("set")))
    }

    @Test("reading before a filter set it traps with the message")
    func readingBeforeAFilterSetItTraps() async throws {
        let result = await #expect(processExitsWith: .failure, observing: [\.standardErrorContent]) {
            RequestScope.run { _ = Current.token.value }
        }
        let stderr = String(decoding: try #require(result).standardErrorContent, as: UTF8.self)
        #expect(stderr.contains(Current.token.unsetMessage))
    }
}
