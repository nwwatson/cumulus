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
}
