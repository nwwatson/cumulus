import Vapor

/// A RESTful resource nested under a member of a ``Resources``: the routes
/// for the actions you pass, and their path helpers.
///
/// Rails analogue:
/// `resources :subscribers do resources :subscriber_labelings, only: [:create, :destroy] end`,
/// with `subscriber_subscriber_labelings_path(subscriber)` and
/// `subscriber_subscriber_labeling_path(subscriber, labeling)`.
///
/// ```swift
/// static let subscribers = Resources(in: admin, index: SubscribersController.index, show: SubscribersController.show)
/// static let subscriberLabelings = NestedResources(
///     under: subscribers, param: "label_id",
///     create: SubscriberLabelingsController.create,
///     destroy: SubscriberLabelingsController.destroy)
/// Routes.subscriberLabelings.path(subscriber.id)            // "/admin/subscribers/<id>/subscriber_labelings"
/// Routes.subscriberLabelings.path(subscriber.id, label.id)  // "/admin/subscribers/<id>/subscriber_labelings/<label id>"
/// ```
///
/// Five actions, in Rails' order (ADR 0057, ADR 0064 decision 1):
/// - `index` at `GET <collection>`, `(Request, Q) -> any AsyncResponseEncodable`;
/// - `create` at `POST <collection>`, `(Request, Q) -> any WriteResponse`;
/// - `show` at `GET <collection>/:<param>`, `(Request, Q, P) -> any AsyncResponseEncodable`;
/// - `update` at `PATCH` and `PUT <collection>/:<param>`, `(Request, Q, P) -> any WriteResponse`;
/// - `destroy` at `DELETE <collection>/:<param>`, `(Request, Q, P) -> any WriteResponse`.
///
/// `new` and `edit` do not exist; they are added when a port needs them
/// (ADR 0064 decision 1).
///
/// The path segment comes from the controller's name, as for `Resources`.
/// The parent's placeholder keeps the parent's name (Vapor's router keeps
/// one name per position), so this resource's own placeholder, `param`,
/// must differ from it; boot refuses a repeat with
/// ``RouteError/duplicatePlaceholder(path:name:file:line:)`` (ADR 0057).
/// A value that does not parse is a 404 before any filter runs.
///
/// The writes return ``FormOutcome``, or ``JSONResponse`` for a JSON client
/// (ADR 0070 decision 2), and check the form token unless the
/// route is listed under `Group(formToken: .skip)`. A browser form reaches
/// `update` with a POST to the member path whose URL-encoded body has
/// `_method=patch` (or `put`), and `destroy` with `_method=delete` (ADR 0027
/// decision 2). Filters are those of the group the route is listed in, not
/// the parent's: list it beside the parent.
///
/// When only `index` and `create` are declared, no action names `P`, so
/// the declaration annotates the type:
/// `static let versions: NestedResources<VersionsController, String, ObjectId> = NestedResources(…)`
/// (ADR 0064 decision 9).
public struct NestedResources<
    C: Controller, Q: LosslessStringConvertible & Sendable, P: LosslessStringConvertible & Sendable
>: RouteContent {
    /// The parent's base, then its placeholder, then this resource's segment.
    let base: [String]
    let parentParam: String
    let segment: String
    let param: String
    let index: (@Sendable (Request, Q) async throws -> Response)?
    let create: (@Sendable (Request, Q) async throws -> Response)?
    let show: (@Sendable (Request, Q, P) async throws -> Response)?
    let update: (@Sendable (Request, Q, P) async throws -> Response)?
    let destroy: (@Sendable (Request, Q, P) async throws -> Response)?
    let file: String
    let line: Int

    /// Serves, under `<parent>/:<parent param>/<segment>`: `index` at `GET`,
    /// `create` at `POST`, `show` at `GET /:<param>`, `update` at `PATCH` and
    /// `PUT /:<param>`, `destroy` at `DELETE /:<param>`. Leave an action out and its
    /// route does not exist. `param` names this resource's placeholder and
    /// must not be the parent's. `file` and `line` locate the declaration in
    /// `app.cumulus.routeTable`.
    public init<Parent: Controller>(
        under parent: Resources<Parent, Q>,
        param: String,
        index: (@Sendable (C) -> @Sendable (Request, Q) async throws -> any AsyncResponseEncodable)? = nil,
        create: (@Sendable (C) -> @Sendable (Request, Q) async throws -> any WriteResponse)? = nil,
        show: (@Sendable (C) -> @Sendable (Request, Q, P) async throws -> any AsyncResponseEncodable)? = nil,
        update: (@Sendable (C) -> @Sendable (Request, Q, P) async throws -> any WriteResponse)? = nil,
        destroy: (@Sendable (C) -> @Sendable (Request, Q, P) async throws -> any WriteResponse)? = nil,
        file: String = #fileID, line: Int = #line
    ) {
        let controller = C()
        self.base = parent.base
        self.parentParam = parent.param
        self.segment = Resources<C, String>.segment
        self.param = param
        self.index = index.map { RouteHandler.bind($0, to: controller) }
        self.create = create.map { RouteHandler.bind($0, to: controller) }
        self.show = show.map { RouteHandler.bind($0, to: controller) }
        self.update = update.map { RouteHandler.bind($0, to: controller) }
        self.destroy = destroy.map { RouteHandler.bind($0, to: controller) }
        self.file = file
        self.line = line
    }

    /// The collection path under one parent: `/admin/subscribers/42/subscriber_labelings`.
    /// Rails analogue: `admin_subscriber_subscriber_labelings_path(subscriber)`.
    /// Logs an error unless `index` or `create` is declared.
    public func path(_ parent: Q) -> RoutePath {
        if index == nil && create == nil {
            UnservedPath.report(
                "\(C.self) has no index or create action in this NestedResources", file: file, line: line)
        }
        return RoutePath.joining(base + [RoutePath.encodeSegment(parent.description), segment])
    }

    /// A member path, both values percent-encoded:
    /// `/admin/subscribers/42/subscriber_labelings/7`. Rails analogue:
    /// `admin_subscriber_subscriber_labeling_path(subscriber, labeling)`.
    public func path(_ parent: Q, _ value: P) -> RoutePath {
        RoutePath.joining(
            base + [
                RoutePath.encodeSegment(parent.description), segment,
                RoutePath.encodeSegment(value.description),
            ])
    }

    public func collect(into registrar: inout RouteRegistrar) {
        let filters = registrar.filters
        let collection: [PendingRoute.Segment] =
            base.map { .constant($0) } + [.parameter(parentParam), .constant(segment)]
        let member = collection + [.parameter(param)]
        let parentType = String(describing: Q.self)
        func add(
            _ method: HTTPMethod, _ segments: [PendingRoute.Segment], _ role: String?,
            _ handler: @escaping RouteHandler.Handler
        ) {
            let isMember = segments.count == member.count
            registrar.routes.append(
                PendingRoute(
                    method: method, segments: segments, expectedPlaceholders: isMember ? 2 : 1,
                    pattern: String(PendingRoute.display(segments).dropFirst()),
                    controller: String(describing: C.self), action: role, file: file, line: line,
                    filters: filters,
                    parameter: isMember ? "\(parentType), \(String(describing: P.self))" : parentType,
                    constraint: nil, listed: role != nil, handler: handler))
        }

        if let index {
            add(
                .GET, collection, "index",
                RouteHandler.member(
                    placeholder: parentParam, constraint: nil, filters: filters, action: index))
        }
        if let create {
            add(
                .POST, collection, "create",
                MethodOverride.handler(
                    create: RouteHandler.member(
                        placeholder: parentParam, constraint: nil, filters: filters, action: create)))
        }
        if let show {
            add(
                .GET, member, "show",
                RouteHandler.member(placeholders: parentParam, param, filters: filters, action: show))
        }
        let updateHandler = update.map {
            RouteHandler.member(placeholders: parentParam, param, filters: filters, action: $0)
        }
        let destroyHandler = destroy.map {
            RouteHandler.member(placeholders: parentParam, param, filters: filters, action: $0)
        }
        if let updateHandler {
            add(.PATCH, member, "update", updateHandler)
            add(.PUT, member, "update", updateHandler)
        }
        if let destroyHandler {
            add(.DELETE, member, "destroy", destroyHandler)
        }
        if updateHandler != nil || destroyHandler != nil {
            add(.POST, member, nil, MethodOverride.handler(update: updateHandler, destroy: destroyHandler))
        }
    }
}
