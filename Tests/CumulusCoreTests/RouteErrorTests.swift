import Testing
import Vapor
import VaporTesting

@testable import CumulusCore

/// A member action on a pattern with no placeholder.
private enum NoPlaceholderRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get("feed", PagesController.show)
    }
}

/// A member action on a pattern with two placeholders.
private enum TwoPlaceholderRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get(":a/:b", PagesController.show)
    }
}

/// A collection action on a pattern with a placeholder.
private enum CollectionPlaceholderRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get(":slug", HealthController.show)
    }
}

private enum DuplicateRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get("up", HealthController.show)
        Get("up", HealthController.show)
    }
}

private enum ConflictingNameRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get(":slug", PagesController.show)
        Get(":handle", PagesController.show)
    }
}

/// A root-level placeholder whose name conflicts with `ProseRoutes.page`.
private enum HandleAtRootRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get(":handle", PagesController.show)
    }
}

/// `POST /posts` twice: one resource's `create`, the other's hidden
/// `_method` handler.
private enum HiddenDuplicateRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(create: Admin.PostsController.create)
        Resource("posts", destroy: Admin.SessionsController.destroy)
    }
}

/// `new` and `edit` take `GET /posts/new/edit` (ADR 0037); the `Get` repeats it.
private enum NewEditAliasDuplicateRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(param: "slug", new: Admin.PostsController.new, edit: Admin.PostsController.edit)
        Get("posts/new/edit", HealthController.show)
    }
}

private enum NewEditRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(param: "slug", new: Admin.PostsController.new, edit: Admin.PostsController.edit)
    }
}

private enum NewEditGetRoutes: RouteDefinition {
    static var body: some RouteContent {
        Get("posts/new/edit", HealthController.show)
    }
}

private enum DestroyRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(param: "slug", destroy: Admin.PostsController.destroy)
    }
}

/// Only its hidden `POST /posts/:slug` collides with `DestroyRoutes`.
private enum UpdateRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(param: "slug", update: Admin.PostsController.update)
    }
}

/// A singular and a plural resource that share `GET /posts`.
private enum SharedPathRoutes: RouteDefinition {
    static var body: some RouteContent {
        Resources(index: Admin.PostsController.index)
        Resource("posts", show: Admin.SessionsController.show)
    }
}

/// Placeholder names that differ but never meet at one position.
private enum CompatibleNameRoutes: RouteDefinition {
    static let admin = Namespace("admin")

    static var body: some RouteContent {
        Resources(
            in: admin, param: "slug", show: Admin.PostsController.show, update: Admin.PostsController.update)
        Resources(
            in: admin, param: "id", update: Admin.ThingsController.update,
            destroy: Admin.ThingsController.destroy)
        Get(":name", PagesController.show, constraint: .slug)
    }
}

/// The three boot errors (ADR 0010 §3). Each leaves Vapor's router and
/// `routeTable` as they were: validation runs on the collected table before
/// any route is registered.
@Suite("RouteError")
struct RouteErrorTests {
    @Test("a member action on a pattern with no placeholder throws")
    func aMemberActionWithNoPlaceholderThrows() async throws {
        try await withApp { app in
            let error = #expect(throws: RouteError.self) { try app.cumulus.routes(NoPlaceholderRoutes.self) }
            guard case .placeholderCount(let pattern, let expected, let found, let file, _) = error else {
                Issue.record("expected .placeholderCount, got \(String(describing: error))")
                return
            }
            #expect(pattern == "feed")
            #expect(expected == 1)
            #expect(found == 0)
            #expect(file == "CumulusCoreTests/RouteErrorTests.swift")
            #expect(app.routes.all.isEmpty)
            #expect(app.cumulus.routeTable.isEmpty)
        }
    }

    @Test("a member action on a pattern with two placeholders throws")
    func aMemberActionWithTwoPlaceholdersThrows() async throws {
        try await withApp { app in
            let error = #expect(throws: RouteError.self) { try app.cumulus.routes(TwoPlaceholderRoutes.self) }
            guard case .placeholderCount(let pattern, let expected, let found, _, _) = error else {
                Issue.record("expected .placeholderCount, got \(String(describing: error))")
                return
            }
            #expect(pattern == ":a/:b")
            #expect(expected == 1)
            #expect(found == 2)
        }
    }

    @Test("a collection action on a pattern with a placeholder throws")
    func aCollectionActionWithAPlaceholderThrows() async throws {
        try await withApp { app in
            let error = #expect(throws: RouteError.self) {
                try app.cumulus.routes(CollectionPlaceholderRoutes.self)
            }
            guard case .placeholderCount(_, let expected, let found, _, _) = error else {
                Issue.record("expected .placeholderCount, got \(String(describing: error))")
                return
            }
            #expect(expected == 0)
            #expect(found == 1)
        }
    }

    @Test("a duplicate method and path throws")
    func aDuplicateThrows() async throws {
        try await withApp { app in
            #expect(throws: RouteError.duplicate(method: "GET", path: "/up")) {
                try app.cumulus.routes(DuplicateRoutes.self)
            }
            #expect(app.routes.all.isEmpty)
        }
    }

    @Test("two placeholder names at one position throw")
    func conflictingParameterNamesThrow() async throws {
        try await withApp { app in
            #expect(throws: RouteError.conflictingParameterNames(path: "/", names: ["slug", "handle"])) {
                try app.cumulus.routes(ConflictingNameRoutes.self)
            }
            #expect(app.routes.all.isEmpty)
        }
    }

    @Test("a second routes(_:) call with the same table throws .duplicate")
    func aSecondCallWithTheSameTableThrows() async throws {
        try await withApp { app in
            try app.cumulus.routes(ProseRoutes.self)
            #expect(throws: RouteError.duplicate(method: "GET", path: "/")) {
                try app.cumulus.routes(ProseRoutes.self)
            }
            #expect(app.cumulus.routeTable.count == 12)
            #expect(app.routes.all.count == 12)
        }
    }

    @Test("a second routes(_:) call that renames a registered placeholder throws")
    func aSecondCallWithAConflictingNameThrows() async throws {
        try await withApp { app in
            try app.cumulus.routes(ProseRoutes.self)
            #expect(throws: RouteError.conflictingParameterNames(path: "/", names: ["slug", "handle"])) {
                try app.cumulus.routes(HandleAtRootRoutes.self)
            }
            #expect(app.cumulus.routeTable.count == 12)
            #expect(app.routes.all.count == 12)
        }
    }

    @Test("a hidden _method handler takes its path, and the message says why")
    func aHiddenHandlerTakesItsPath() async throws {
        try await withApp { app in
            let expected = RouteError.duplicate(method: "POST", path: "/posts")
            #expect(throws: expected) { try app.cumulus.routes(HiddenDuplicateRoutes.self) }
            #expect(app.routes.all.isEmpty)
            #expect(app.cumulus.routeTable.isEmpty)
            #expect(
                expected.description
                    == "POST /posts is declared twice (a resource with update or destroy also answers POST at its path, for _method)"
            )
            #expect(
                RouteError.duplicate(method: "GET", path: "/up").description == "GET /up is declared twice")
        }
    }

    @Test("a hidden _method handler is still taken in a second routes(_:) call")
    func aHiddenHandlerIsTakenInASecondCall() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(DestroyRoutes.self)
            #expect(throws: RouteError.duplicate(method: "POST", path: "/posts/:slug")) {
                try app.cumulus.routes(UpdateRoutes.self)
            }
            #expect(app.cumulus.routeTable.count == 1)
            #expect(app.routes.all.count == 2)
        }
    }

    @Test("a hand-written Get at the new/edit alias path throws")
    func theAliasTakesItsPath() async throws {
        try await withApp { app in
            #expect(throws: RouteError.duplicate(method: "GET", path: "/posts/new/edit")) {
                try app.cumulus.routes(NewEditAliasDuplicateRoutes.self)
            }
            #expect(app.routes.all.isEmpty)
            #expect(app.cumulus.routeTable.isEmpty)
        }
    }

    @Test("the new/edit alias is still taken in a second routes(_:) call")
    func theAliasIsTakenInASecondCall() async throws {
        try await withApp { app in
            try app.cumulus.routes(NewEditRoutes.self)
            #expect(throws: RouteError.duplicate(method: "GET", path: "/posts/new/edit")) {
                try app.cumulus.routes(NewEditGetRoutes.self)
            }
            #expect(app.cumulus.routeTable.count == 2)
            #expect(app.routes.all.count == 3)
        }
    }

    @Test("a singular and a plural resource at one path throw .duplicate")
    func aSharedPathThrows() async throws {
        try await withApp { app in
            #expect(throws: RouteError.duplicate(method: "GET", path: "/posts")) {
                try app.cumulus.routes(SharedPathRoutes.self)
            }
        }
    }

    @Test("different placeholder names at different positions boot")
    func compatibleNamesBoot() async throws {
        try await withApp { app in
            try app.cumulus.secrets.configure()
            try app.cumulus.routes(CompatibleNameRoutes.self)
            #expect(app.cumulus.routeTable.count == 7)
            #expect(app.routes.all.count == 9)
        }
    }

    @Test("the acceptingBody refusals name the route and the fix (ADR 0070 decision 10)")
    func acceptingBodyDescriptions() {
        #expect(
            RouteError.bodyChecksFormToken(path: "/mcp", file: "App/routes.swift", line: 9).description
                == "App/routes.swift:9: /mcp is declared acceptingBody(upTo:) outside Group(formToken: .skip); "
                + "the form-token check reads the body before the filters, so it cannot wait for them")
        #expect(
            RouteError.bodyAndUploads(path: "/mcp", file: "App/routes.swift", line: 9).description
                == "App/routes.swift:9: /mcp is declared both acceptingBody(upTo:) and acceptingUploads(upTo:); "
                + "a route reads multipart uploads before its filters or a body after them, not both")
    }
}
