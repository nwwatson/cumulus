import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

// MARK: Stubs

/// Prose's newsletters (#310): seven actions plus member writes.
struct NewslettersController: Controller {
    func index(_ req: Request) async throws -> String {
        req.adminLog("index")
        return "index"
    }

    func show(_ req: Request, id: Int) async throws -> String {
        req.adminLog("show \(id)")
        return "show \(id)"
    }

    func new(_ req: Request) async throws -> String {
        req.adminLog("new")
        return "new"
    }

    func sendNewsletter(_ req: Request, id: Int) async throws -> FormOutcome {
        req.adminLog("send \(id)")
        return .redirect(to: MemberRoutes.newsletters.path(), notice: "Sending.")
    }

    func schedule(_ req: Request, id: Int) async throws -> FormOutcome {
        req.adminLog("schedule \(id)")
        return .redirect(to: MemberRoutes.newsletters.path(id))
    }
}

struct SubscribersController: Controller {
    func show(_ req: Request, id: Int) async throws -> String {
        req.adminLog("show \(id)")
        return "show \(id)"
    }
}

/// Prose's `subscriber_labelings` nested under subscribers (#309).
struct SubscriberLabelingsController: Controller {
    func create(_ req: Request, subscriberID: Int) async throws -> FormOutcome {
        req.adminLog("create \(subscriberID)")
        return .redirect(to: MemberRoutes.subscribers.path(subscriberID))
    }

    func destroy(_ req: Request, subscriberID: Int, labelID: Int) async throws -> FormOutcome {
        req.adminLog("destroy \(subscriberID) \(labelID)")
        return .redirect(to: MemberRoutes.subscribers.path(subscriberID))
    }
}

// MARK: Tables

/// The shape of Prose's admin newsletters and subscribers (ADR 0057).
enum MemberRoutes: RouteDefinition {
    static let admin = Namespace("admin")
    static let newsletters = Resources(
        in: admin, index: NewslettersController.index, new: NewslettersController.new,
        show: NewslettersController.show)
    static let sendNewsletter = Member(
        of: newsletters, post: "send_newsletter", NewslettersController.sendNewsletter)
    static let scheduleNewsletter = Member(
        of: newsletters, post: "schedule/now", NewslettersController.schedule)
    static let subscribers = Resources(in: admin, show: SubscribersController.show)
    static let subscriberLabelings = NestedResources(
        under: subscribers, param: "label_id",
        create: SubscriberLabelingsController.create,
        destroy: SubscriberLabelingsController.destroy)

    static var body: some RouteContent {
        CumulusCore.Group(before: Note("A")) {
            newsletters
            sendNewsletter
            scheduleNewsletter
            subscribers
            subscriberLabelings
        }
    }
}

private enum SkippedMemberRoutes: RouteDefinition {
    static var body: some RouteContent {
        CumulusCore.Group(formToken: .skip) {
            MemberRoutes.sendNewsletter
            MemberRoutes.subscriberLabelings
        }
    }
}

private enum RepeatedPlaceholderRoutes: RouteDefinition {
    static let labelings = NestedResources(
        under: MemberRoutes.subscribers, param: "id",
        destroy: SubscriberLabelingsController.destroy)

    static var body: some RouteContent { labelings }
}

// MARK: Tests

@Suite("Member and NestedResources (ADR 0057)")
struct MemberRoutesTests {
    @Test("the table lists member writes like Get rows and nested writes by role")
    func routeTableRows() async throws {
        try await withAdminRoutes(MemberRoutes.self) { app, _ in
            let rows = app.cumulus.routeTable.filter { $0.method != .GET }.map { entry in
                "\(entry.method.rawValue) \(entry.path) \(entry.controller) \(entry.action ?? "-")"
                    + " \(entry.parameter ?? "-") \(entry.checksFormToken)"
            }
            #expect(
                rows == [
                    "POST /admin/newsletters/:id/send_newsletter NewslettersController - Int true",
                    "POST /admin/newsletters/:id/schedule/now NewslettersController - Int true",
                    "POST /admin/subscribers/:id/subscriber_labelings SubscriberLabelingsController create Int true",
                    "DELETE /admin/subscribers/:id/subscriber_labelings/:label_id SubscriberLabelingsController destroy Int, Int true",
                ])
            let lines = RouteTableFormat.lines(app.cumulus.routeTable)
            let send = try #require(lines.first { $0.contains("/send_newsletter") })
            #expect(send.contains("NewslettersController (CumulusCoreTests/MemberRoutesTests.swift:"))
            // The `_method` handler for the nested member is served, not listed.
            #expect(
                app.routes.all.map(\.description).contains(
                    "POST /admin/subscribers/:id/subscriber_labelings/:label_id"))
        }
    }

    @Test(
        "each write reaches its action with typed values, behind the group's filters",
        arguments: [
            (HTTPMethod.POST, "/admin/newsletters/3/send_newsletter", "send 3"),
            (.POST, "/admin/newsletters/3/schedule/now", "schedule 3"),
            (.POST, "/admin/subscribers/4/subscriber_labelings", "create 4"),
            (.DELETE, "/admin/subscribers/4/subscriber_labelings/9", "destroy 4 9"),
        ])
    func eachWriteReachesItsAction(method: HTTPMethod, path: String, action: String) async throws {
        try await withAdminRoutes(MemberRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                method, path, headers: browser.headers,
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == ["A", action])
        }
    }

    @Test("a browser form reaches the nested destroy through _method=delete")
    func methodOverrideReachesDestroy() async throws {
        try await withAdminRoutes(MemberRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/admin/subscribers/4/subscriber_labelings/9",
                headers: formTokenHeaders(browser, contentType: "application/x-www-form-urlencoded"),
                body: ByteBuffer(string: "_method=delete"),
                afterResponse: { response in
                    #expect(response.status == .seeOther)
                    #expect(response.headers.first(name: .location) == "/admin/subscribers/4")
                })
            #expect(log.all == ["A", "destroy 4 9"])
        }
    }

    @Test("a POST to the nested member path without _method is a 404")
    func plainPostToNestedMemberIs404() async throws {
        try await withAdminRoutes(MemberRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                .POST, "/admin/subscribers/4/subscriber_labelings/9", headers: browser.headers,
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
        }
    }

    @Test(
        "a value that does not parse is a 404 before any filter",
        arguments: [
            (HTTPMethod.POST, "/admin/newsletters/x/send_newsletter"),
            (.POST, "/admin/subscribers/x/subscriber_labelings"),
            (.DELETE, "/admin/subscribers/x/subscriber_labelings/9"),
            (.DELETE, "/admin/subscribers/4/subscriber_labelings/x"),
        ])
    func unparseableValueIs404(method: HTTPMethod, path: String) async throws {
        try await withAdminRoutes(MemberRoutes.self) { app, log in
            let browser = try await formTokenBrowser(app.testing())
            try await app.testing().test(
                method, path, headers: browser.headers,
                afterResponse: { response in #expect(response.status == .notFound) })
            #expect(log.all.isEmpty)
        }
    }

    @Test(
        "a write without the form token is a 422 and runs nothing",
        arguments: [
            (HTTPMethod.POST, "/admin/newsletters/3/send_newsletter"),
            (.POST, "/admin/subscribers/4/subscriber_labelings"),
            (.DELETE, "/admin/subscribers/4/subscriber_labelings/9"),
        ])
    func checksTheFormToken(method: HTTPMethod, path: String) async throws {
        try await withAdminRoutes(MemberRoutes.self) { app, log in
            try await app.testing().test(
                method, path,
                afterResponse: { response in #expect(response.status == .unprocessableEntity) })
            #expect(log.all.isEmpty)
        }
    }

    @Test("under Group(formToken: .skip) the writes take no token")
    func skipTurnsTheCheckOff() async throws {
        try await withAdminRoutes(SkippedMemberRoutes.self) { app, log in
            try await app.testing().test(
                .POST, "/admin/newsletters/3/send_newsletter",
                afterResponse: { response in #expect(response.status == .seeOther) })
            try await app.testing().test(
                .DELETE, "/admin/subscribers/4/subscriber_labelings/9",
                afterResponse: { response in #expect(response.status == .seeOther) })
            #expect(log.all == ["send 3", "destroy 4 9"])
            #expect(app.cumulus.routeTable.allSatisfy { !$0.checksFormToken })
        }
    }

    @Test("a nested param named like its parent's is refused at boot")
    func repeatedPlaceholderRefused() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            #expect {
                try app.cumulus.routes(RepeatedPlaceholderRoutes.self)
            } throws: { error in
                guard case .duplicatePlaceholder(let path, "id", let file, _) = error as? RouteError else {
                    return false
                }
                return path == "/admin/subscribers/:id/subscriber_labelings/:id"
                    && file.hasSuffix("MemberRoutesTests.swift")
            }
            #expect(app.cumulus.routeTable.isEmpty)
            #expect(app.routes.all.isEmpty)
        }
    }

    @Test("the writes still need secrets configured")
    func needsSecrets() async throws {
        try await withApp { app in
            #expect(
                throws: RouteError.secretsNotConfigured(
                    method: "POST", path: "/admin/newsletters/:id/send_newsletter")
            ) {
                try app.cumulus.routes(SkippedMemberRoutes.self)
            }
        }
    }

    @Test("path helpers build each path")
    func paths() {
        #expect(MemberRoutes.sendNewsletter.path(3).description == "/admin/newsletters/3/send_newsletter")
        #expect(MemberRoutes.scheduleNewsletter.path(3).description == "/admin/newsletters/3/schedule/now")
        #expect(
            MemberRoutes.subscriberLabelings.path(4).description
                == "/admin/subscribers/4/subscriber_labelings")
        #expect(
            MemberRoutes.subscriberLabelings.path(4, 9).description
                == "/admin/subscribers/4/subscriber_labelings/9")
    }

    @Test("the refusal names the file, the path and the remedy")
    func refusalDescription() {
        let error = RouteError.duplicatePlaceholder(
            path: "/s/:id/l/:id", name: "id", file: "App/routes.swift", line: 9)
        #expect(
            error.description
                == "App/routes.swift:9: /s/:id/l/:id names :id twice; give the NestedResources on this path a param: unlike its parent's"
        )
    }
}
