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
    ///
    /// A POST, PATCH or PUT route accepts a body of up to 1 MiB — or
    /// `app.routes.defaultMaxBodySize`, if that is larger when this runs —
    /// so a long article fits; more is Vapor's 413. Other methods keep
    /// Vapor's default (16 KB). Raise `defaultMaxBodySize` before this call
    /// for it to count. A route declared with `acceptingUploads(upTo:)`
    /// instead streams its body and reads it whole before anything else:
    /// `multipart/form-data` up to its declared limit, file parts spooled to
    /// disk, and any other body collected as above, never past that limit
    /// (ADR 0069 decision 4). Multipart anywhere else is `req.form`'s 415.
    /// A route declared with `acceptingBody(upTo:)` streams its body too, and
    /// collects it up to its limit after its filters, just before the
    /// action; it boots only inside `Group(formToken: .skip)` (ADR 0070
    /// decision 10).
    ///
    /// A route inside `Group(errors: .json)` answers every error it throws,
    /// the form token's, the param's, any filter's and the action's, as
    /// `{"error": …}` with its status (ADR 0070 decision 4; ``ErrorFormat``).
    ///
    /// Every route that is not GET checks the form token first — after an
    /// upload route has read its body, before `_method` is read, before the
    /// param is parsed and before any filter — unless it is inside
    /// `Group(formToken: .skip)`. A request whose
    /// `authenticity_token` field or `X-CSRF-Token` header does not equal its
    /// signed `form_token` cookie gets a fixed 422 page and the action does
    /// not run (Rails' `protect_from_forgery`; ADR 0029 decision 7, ADR 0032
    /// decision 2). `StartFormToken` gives the browser the cookie. Routes
    /// added with plain `app.post` are not checked.
    ///
    /// A route that is not GET needs signed cookies, so this throws
    /// ``RouteError/secretsNotConfigured(method:path:)`` unless
    /// `app.cumulus.secrets.configure()` was called first (ADR 0029
    /// decision 1).
    ///
    /// Outside development and testing, the app then refuses to boot unless
    /// ``baseURL`` was set (ADR 0042 decision 4): see
    /// ``BaseURLError/notSet(environment:)``. A table with an upload route
    /// is likewise refused at boot there unless
    /// `app.cumulus.attachments.configure(root:)` was called, before or
    /// after this: see
    /// ``AttachmentError/uploadRouteWithoutStorage(method:path:environment:)``.
    public func routes<R: RouteDefinition>(_ table: R.Type) throws {
        var registrar = RouteRegistrar()
        R.body.collect(into: &registrar)
        var entries = routeTable
        var hidden = application.storage[HiddenRoutesKey.self] ?? []
        let taken = entries.map { ($0.method, $0.path) } + hidden
        try RouteValidation.validate(registrar.routes, after: taken)
        if secrets.state == nil, let write = registrar.routes.first(where: { $0.method != .GET }) {
            throw RouteError.secretsNotConfigured(method: write.method.rawValue, path: write.path)
        }
        // Once per filter type, so a framework filter can register what it
        // needs (`RateLimit`'s collection) before anything is served.
        var hooked: Set<ObjectIdentifier> = []
        for filter in registrar.routes.flatMap(\.filters) {
            guard let hook = filter as? any RouteBootHook,
                hooked.insert(ObjectIdentifier(type(of: filter))).inserted
            else { continue }
            hook.registered(on: application)
        }
        let collectLimit = max(formBodyLimit, application.routes.defaultMaxBodySize.value)
        let formBody = HTTPBodyStreamStrategy.collect(maxSize: ByteCount(value: collectLimit))
        // Every route on a path that has an `accepts:` route is served by one
        // Vapor handler, which picks between them (ADR 0103).
        let negotiated = Set(registrar.routes.filter { !$0.accepts.isEmpty }.map(RouteValidation.key))
        var candidates: [String: [AcceptRouting.Candidate]] = [:]
        var paths: [(key: String, components: [PathComponent])] = []
        for route in registrar.routes {
            let components: [PathComponent] = route.segments.map {
                switch $0 {
                case .constant(let value): .constant(value)
                case .parameter(let name): .parameter(name)
                }
            }
            let body: HTTPBodyStreamStrategy =
                switch route.method {
                case .POST, .PATCH, .PUT: formBody
                default: .collect
                }
            // One expression for the handler wrap and the table entry, so
            // `cumulus routes` cannot disagree with what runs.
            let checksFormToken = route.method != .GET && route.checksFormToken
            var handler = checksFormToken ? FormToken.guarding(route.handler) : route.handler
            if let limit = route.uploadLimit {
                handler = UploadBody.reading(limit: limit, collectLimit: collectLimit, then: handler)
            }
            // Outermost, so the token's, an upload's and the param's thrown
            // errors are JSON too (ADR 0070 decision 4).
            if route.errorFormat == .json {
                handler = JSONErrors.wrapping(handler)
            }
            let key = RouteValidation.key(route)
            if negotiated.contains(key) {
                if candidates[key] == nil { paths.append((key, components)) }
                candidates[key, default: []].append(.init(accepts: route.accepts, handler: handler))
            } else {
                let streams = route.uploadLimit != nil || route.bodyLimit != nil
                application.on(route.method, components, body: streams ? .stream : body, use: handler)
            }
            guard route.listed else {
                hidden.append((route.method, route.path))
                continue
            }
            entries.append(
                RouteEntry(
                    method: route.method, path: route.path, controller: route.controller,
                    action: route.action,
                    file: route.file, line: route.line,
                    filters: route.filters.map { String(describing: type(of: $0)) },
                    parameter: route.parameter, constraint: route.constraint?.description,
                    checksFormToken: checksFormToken, uploadLimit: route.uploadLimit,
                    errorFormat: route.errorFormat, bodyLimit: route.bodyLimit,
                    accepts: route.accepts.map(AcceptRouting.name)))
        }
        for (key, components) in paths {
            application.on(.GET, components, use: AcceptRouting.handler(choosing: candidates[key] ?? []))
        }
        application.storage[RouteTableKey.self] = entries
        application.storage[HiddenRoutesKey.self] = hidden
        // An upload route needs attachment storage outside development and
        // testing (ADR 0082 decision 11); checked at boot, so `configure`
        // may set storage before or after this call.
        if let upload = registrar.routes.first(where: { $0.uploadLimit != nil }) {
            AttachmentBootHandler.recordUploadRoute(
                method: upload.method.rawValue, path: upload.path, on: application)
        }
        // Vapor registers its stock `routes` command in `Application.init`;
        // this runs later, from `configure`, and replaces it. `use` is a
        // dictionary set, so a second `routes(_:)` call is harmless. This
        // wins only because Vapor's stock `routes` is async-only:
        // `Application.execute()` merges sync commands over async ones, so a
        // future sync stock `routes` would shadow this one.
        application.asyncCommands.use(RouteTableCommand(), as: "routes")
        // The one call every app makes, so the base URL's boot refusal
        // (ADR 0042 decision 4) is installed here, once per application.
        installBaseURLBootHandler()
        // The broadcast broker and the handler that ends its streams on
        // shutdown (ADR 0071 decision 9), created while configuring so no
        // request or job creates them lazily.
        streams.installOnce()
    }

    /// Every route registered through ``routes(_:)``, in registration order,
    /// except the POST handlers that exist only for `_method` and the
    /// `GET <base>/new/edit` alias (ADR 0037 decision 2) — what
    /// `App routes` / `cumulus routes` prints. Rails analogue: `rails routes`.
    public var routeTable: [RouteEntry] {
        application.storage[RouteTableKey.self] ?? []
    }
}

/// The smallest body a POST, PATCH or PUT route accepts: 1 MiB, nginx's
/// default `client_max_body_size` and so the limit most Rails apps run
/// behind (ADR 0027 decision 3). URL-encoding roughly doubles HTML, so a
/// 300 KB article fits. GET and DELETE keep Vapor's 16 KB: the body is
/// collected before any filter runs, so an unauthenticated request can make
/// the server buffer this much.
///
/// An upload route (`acceptingUploads(upTo:)`, ADR 0069 decision 4) keeps
/// this as the cap on its text parts together, and on any body that is not
/// multipart; its file parts go to disk up to the route's own limit. So an
/// unauthenticated request to an upload route costs at most that limit in
/// disk writes, removed when the request ends. In memory it costs at most 1 MiB
/// of text parts and file-part names and types, plus 16 KiB of header bytes for
/// the part being read, plus Vapor's buffered chunks (high-water mark 20), plus
/// the reader's own copies of the chunk it is handling: a few times that one
/// chunk's size, whatever the route's limit, freed before the next chunk is
/// read. The body is read before the form token and the filters.
let formBodyLimit = 1_048_576

private struct RouteTableKey: StorageKey {
    typealias Value = [RouteEntry]
}

/// The routes that are served but not in `routeTable`. A later table must
/// not reuse their paths.
private struct HiddenRoutesKey: StorageKey {
    typealias Value = [(HTTPMethod, String)]
}

/// The one handler shape every route registers (ADR 0010 §6): read and
/// check the param, then run the filters and the action — which encodes its
/// response — in one body, inside one ``RequestScope``, with nothing between
/// them. The scope ends when the handler returns, so Vapor's error
/// middleware (a thrown filter's response) and any streamed body run outside
/// it.
enum RouteHandler {
    typealias Handler = @Sendable (Request) async throws -> Response

    /// A collection action on `controller`, its result encoded.
    static func bind<C: Controller>(
        _ action: @Sendable (C) -> @Sendable (Request) async throws -> any AsyncResponseEncodable,
        to controller: C
    ) -> Handler {
        let bound = action(controller)
        return { req in try await bound(req).encodeResponse(for: req) }
    }

    /// A member action on `controller`, its result encoded.
    static func bind<C: Controller, P: Sendable>(
        _ action: @Sendable (C) -> @Sendable (Request, P) async throws -> any AsyncResponseEncodable,
        to controller: C
    ) -> @Sendable (Request, P) async throws -> Response {
        let bound = action(controller)
        return { req, value in try await bound(req, value).encodeResponse(for: req) }
    }

    /// A two-value member action on `controller` (a ``NestedResources``
    /// member action, or a ``NestedMember``), its result encoded.
    static func bind<C: Controller, Q: Sendable, P: Sendable>(
        _ action: @Sendable (C) -> @Sendable (Request, Q, P) async throws -> any AsyncResponseEncodable,
        to controller: C
    ) -> @Sendable (Request, Q, P) async throws -> Response {
        let bound = action(controller)
        return { req, parent, value in try await bound(req, parent, value).encodeResponse(for: req) }
    }

    /// A collection action behind `filters`. With `deferredBody`, the
    /// route's limit under `acceptingBody(upTo:)`, the body is collected
    /// after the filters and before the action (``DeferredBody``).
    static func collection(
        filters: [any BeforeFilter], deferredBody: Int? = nil,
        action: @escaping @Sendable (Request) async throws -> Response
    ) -> @Sendable (Request) async throws -> Response {
        { req in
            try await RequestScope.run {
                for filter in filters { try await filter.before(req) }
                if let deferredBody { try await DeferredBody.collect(req, limit: deferredBody) }
                return try await action(req)
            }
        }
    }

    static func member<P: LosslessStringConvertible & Sendable>(
        placeholder: String, constraint: ParamConstraint?, filters: [any BeforeFilter],
        deferredBody: Int? = nil,
        action: @escaping @Sendable (Request, P) async throws -> Response
    ) -> @Sendable (Request) async throws -> Response {
        member(
            raw: { $0.parameters.get(placeholder) }, constraint: constraint, filters: filters,
            deferredBody: deferredBody, action: action)
    }

    /// A member action of a nested resource (`show`, `update`, `destroy` or a
    /// ``NestedMember``), reached at a path with two placeholders (ADR 0057,
    /// ADR 0064). Either value failing to parse is a 404 before
    /// any filter.
    static func member<Q: LosslessStringConvertible & Sendable, P: LosslessStringConvertible & Sendable>(
        placeholders outer: String, _ inner: String, filters: [any BeforeFilter],
        action: @escaping @Sendable (Request, Q, P) async throws -> Response
    ) -> @Sendable (Request) async throws -> Response {
        { req in
            guard let rawParent = req.parameters.get(outer), let parent = Q(rawParent),
                let rawValue = req.parameters.get(inner), let value = P(rawValue)
            else { throw Abort(.notFound) }
            return try await RequestScope.run {
                for filter in filters { try await filter.before(req) }
                return try await action(req, parent, value)
            }
        }
    }

    /// A member action reached at an all-literal path, with the raw value
    /// fixed instead of read from a placeholder: the `GET <base>/new/edit`
    /// alias (ADR 0037). The route has no placeholder, so before the filters
    /// run this sets `req.parameters[placeholder]` to `fixed`: filters and the
    /// action see the same parameter as on `<base>/:placeholder/edit`. A value
    /// `P` cannot parse is a 404 before any filter.
    static func member<P: LosslessStringConvertible & Sendable>(
        fixed: String, placeholder: String, filters: [any BeforeFilter],
        action: @escaping @Sendable (Request, P) async throws -> Response
    ) -> @Sendable (Request) async throws -> Response {
        member(
            raw: { _ in fixed }, constraint: nil, filters: filters,
            preset: { $0.parameters.set(placeholder, to: fixed) }, action: action)
    }

    private static func member<P: LosslessStringConvertible & Sendable>(
        raw getRaw: @escaping @Sendable (Request) -> String?, constraint: ParamConstraint?,
        filters: [any BeforeFilter], deferredBody: Int? = nil, preset: (@Sendable (Request) -> Void)? = nil,
        action: @escaping @Sendable (Request, P) async throws -> Response
    ) -> @Sendable (Request) async throws -> Response {
        { req in
            guard let raw = getRaw(req), constraint?.test(raw[...]) ?? true,
                let value = P(raw)
            else { throw Abort(.notFound) }
            preset?(req)
            return try await RequestScope.run {
                for filter in filters { try await filter.before(req) }
                if let deferredBody { try await DeferredBody.collect(req, limit: deferredBody) }
                return try await action(req, value)
            }
        }
    }
}

/// The boot-time checks (ADR 0010 §3; ADR 0044 for `PostRoute`; ADR 0057 for a repeated placeholder), run on the collected table
/// before anything reaches Vapor's router.
enum RouteValidation {
    static func validate(_ routes: [PendingRoute], after taken: [(HTTPMethod, String)]) throws {
        for route in routes where route.requiresSkippedFormToken && route.checksFormToken {
            throw RouteError.postChecksFormToken(path: route.path, file: route.file, line: route.line)
        }
        // ADR 0070 decision 10, ADR 0081: a deferred body waits for the
        // filters, which a multipart read or a form-token check cannot.
        for route in routes where route.bodyLimit != nil {
            if route.uploadLimit != nil {
                throw RouteError.bodyAndUploads(path: route.path, file: route.file, line: route.line)
            }
            if route.checksFormToken {
                throw RouteError.bodyChecksFormToken(path: route.path, file: route.file, line: route.line)
            }
        }
        for route in routes {
            let found = route.segments.filter { if case .parameter = $0 { true } else { false } }.count
            if found != route.expectedPlaceholders {
                throw RouteError.placeholderCount(
                    pattern: route.pattern, expected: route.expectedPlaceholders, found: found,
                    file: route.file,
                    line: route.line)
            }
            var names: Set<String> = []
            for case .parameter(let name) in route.segments where !names.insert(name).inserted {
                throw RouteError.duplicatePlaceholder(
                    path: route.path, name: name, file: route.file, line: route.line)
            }
        }

        // A registered route's display path round-trips through `parse`:
        // only a placeholder starts with `:` (or a `Namespace` or `Resource`
        // name that does, which is documented as literal but not checked).
        let all =
            taken.map { ($0.0, PendingRoute.parse($0.1)) }
            + routes.map { ($0.method, $0.segments) }
        // Vapor's trie keeps one name per wildcard position and traps
        // (`precondition`, routing-kit `TrieRouter.buildOrFetchChild`) when a
        // second name arrives — at the first request, when the trie is built.
        // Check here so the failure is a typed error at boot with nothing
        // registered.
        var placeholderNames: [String: String] = [:]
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
        }
        try refuseDuplicates(routes, after: taken)
    }

    /// Two routes on one method and path are refused, unless they are in one
    /// table and `accepts:` tells them apart: at most one plain route, and no
    /// media type listed by two routes (ADR 0103 decision 4).
    private static func refuseDuplicates(_ routes: [PendingRoute], after taken: [(HTTPMethod, String)]) throws
    {
        let earlier = Set(taken.map { key($0.0, PendingRoute.parse($0.1)) })
        var plain: Set<String> = []
        var types: Set<String> = []
        for route in routes {
            let key = key(route)
            let method = route.method.rawValue
            if earlier.contains(key) || (route.accepts.isEmpty && !plain.insert(key).inserted) {
                throw RouteError.duplicate(method: method, path: route.path)
            }
            // A set, so a type repeated inside one list is harmless.
            for type in Set(route.accepts.map(AcceptRouting.name)).sorted() {
                if type.contains("*") {
                    throw RouteError.wildcardAccepts(
                        path: route.path, type: type, file: route.file, line: route.line)
                }
                if !types.insert("\(key) \(type)").inserted {
                    throw RouteError.duplicate(method: method, path: "\(route.path) (accepts: \(type))")
                }
            }
        }
    }

    /// What two routes share when they answer the same requests: the method
    /// and the path with its placeholder names erased.
    static func key(_ route: PendingRoute) -> String {
        key(route.method, route.segments)
    }

    private static func key(_ method: HTTPMethod, _ segments: [PendingRoute.Segment]) -> String {
        "\(method.rawValue) \(shape(segments[...]))"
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
