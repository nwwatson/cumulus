import Vapor

extension Application.Cumulus {
    /// Registers `table`'s routes with Vapor, in `body` order.
    ///
    /// Rails analogue: drawing `config/routes.rb`. Collects the table,
    /// validates it — together with any table registered before — and only
    /// then registers each route with `app.on`, so a ``RouteError`` leaves
    /// Vapor's router untouched:
    ///
    /// ```swift
    /// try app.cumulus.routes(Routes.self)
    /// ```
    public func routes<R: RouteDefinition>(_ table: R.Type) throws {
        var registrar = RouteRegistrar()
        R.body.collect(into: &registrar)
        var entries = routeTable
        try RouteValidation.validate(registrar.routes, after: entries)
        for route in registrar.routes {
            let components: [PathComponent] = route.segments.map {
                switch $0 {
                case .constant(let value): .constant(value)
                case .parameter(let name): .parameter(name)
                }
            }
            application.on(route.method, components, use: route.handler)
            entries.append(
                RouteEntry(
                    method: route.method, path: route.path, controller: route.controller,
                    action: route.action,
                    file: route.file, line: route.line,
                    filters: route.filters.map { String(describing: type(of: $0)) },
                    parameter: route.parameter, constraint: route.constraint?.description))
        }
        application.storage[RouteTableKey.self] = entries
        // Vapor registers its stock `routes` command in `Application.init`;
        // this runs later, from `configure`, and replaces it. `use` is a
        // dictionary set, so a second `routes(_:)` call is harmless. This
        // wins only because Vapor's stock `routes` is async-only:
        // `Application.execute()` merges sync commands over async ones, so a
        // future sync stock `routes` would shadow this one.
        application.asyncCommands.use(RouteTableCommand(), as: "routes")
    }

    /// Every route registered through ``routes(_:)``, in registration order —
    /// what `App routes` / `cumulus routes` prints. Rails analogue: `rails routes`.
    public var routeTable: [RouteEntry] {
        application.storage[RouteTableKey.self] ?? []
    }
}

private struct RouteTableKey: StorageKey {
    typealias Value = [RouteEntry]
}

/// The one handler shape every route registers (ADR 0010 §6): read and
/// check the param, then run the filters and the action — which encodes its
/// response — in one body, inside one ``RequestScope``, with nothing between
/// them. The scope ends when the handler returns, so Vapor's error
/// middleware (a thrown filter's response) and any streamed body run outside
/// it.
enum RouteHandler {
    static func collection(
        filters: [any BeforeFilter], action: @escaping @Sendable (Request) async throws -> Response
    ) -> @Sendable (Request) async throws -> Response {
        { req in
            try await RequestScope.run {
                for filter in filters { try await filter.before(req) }
                return try await action(req)
            }
        }
    }

    static func member<P: LosslessStringConvertible & Sendable>(
        placeholder: String, constraint: ParamConstraint?, filters: [any BeforeFilter],
        action: @escaping @Sendable (Request, P) async throws -> Response
    ) -> @Sendable (Request) async throws -> Response {
        { req in
            guard let raw = req.parameters.get(placeholder), constraint?.test(raw[...]) ?? true,
                let value = P(raw)
            else { throw Abort(.notFound) }
            return try await RequestScope.run {
                for filter in filters { try await filter.before(req) }
                return try await action(req, value)
            }
        }
    }
}

/// The three boot-time checks (ADR 0010 §3), run on the collected table
/// before anything reaches Vapor's router.
enum RouteValidation {
    static func validate(_ routes: [PendingRoute], after existing: [RouteEntry]) throws {
        for route in routes {
            let found = route.segments.filter { if case .parameter = $0 { true } else { false } }.count
            if found != route.expectedPlaceholders {
                throw RouteError.placeholderCount(
                    pattern: route.pattern, expected: route.expectedPlaceholders, found: found,
                    file: route.file,
                    line: route.line)
            }
        }

        // A registered route's display path round-trips through `parse`:
        // only a placeholder starts with `:`.
        let all =
            existing.map { ($0.method, PendingRoute.parse($0.path)) }
            + routes.map { ($0.method, $0.segments) }
        // Vapor's trie keeps one name per wildcard position and traps
        // (`precondition`, routing-kit `TrieRouter.buildOrFetchChild`) when a
        // second name arrives — at the first request, when the trie is built.
        // Check here so the failure is a typed error at boot with nothing
        // registered.
        var placeholderNames: [String: String] = [:]
        var registered: Set<String> = []
        for (method, segments) in all {
            for (position, segment) in segments.enumerated() {
                guard case .parameter(let name) = segment else { continue }
                let key = "\(method.rawValue) \(shape(segments[..<position]))"
                if let previous = placeholderNames[key], previous != name {
                    throw RouteError.conflictingParameterNames(
                        path: PendingRoute.display(Array(segments[..<position])), names: [previous, name])
                }
                placeholderNames[key] = name
            }
            if !registered.insert("\(method.rawValue) \(shape(segments[...]))").inserted {
                throw RouteError.duplicate(method: method.rawValue, path: PendingRoute.display(segments))
            }
        }
    }

    /// A path with its placeholder names erased: `posts/:`.
    private static func shape(_ segments: ArraySlice<PendingRoute.Segment>) -> String {
        segments.map {
            switch $0 {
            case .constant(let value): value
            case .parameter: ":"
            }
        }.joined(separator: "/")
    }
}
