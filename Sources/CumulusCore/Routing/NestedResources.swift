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
/// The path segment comes from the controller's name, as for `Resources`.
/// The parent's placeholder keeps the parent's name (Vapor's router keeps
/// one name per position), so this resource's own placeholder, `param`,
/// must differ from it; boot refuses a repeat with
/// ``RouteError/duplicatePlaceholder(path:name:file:line:)`` (ADR 0057).
/// `create` takes the parent's value, `(Request, Q)`; `destroy` takes both,
/// `(Request, Q, P)`. A value that does not parse is a 404 before any
/// filter runs.
///
/// Both actions return ``FormOutcome`` and check the form token unless the
/// route is listed under `Group(formToken: .skip)`. A browser form reaches
/// `destroy` with a POST to the member path whose URL-encoded body has
/// `_method=delete` (ADR 0027 decision 2). Filters are those of the group
/// the route is listed in, not the parent's: list it beside the parent.
///
/// Only `create` and `destroy` exist; the other actions are added when a
/// port needs them (ADR 0057 decision 2).
public struct NestedResources<
    C: Controller, Q: LosslessStringConvertible & Sendable, P: LosslessStringConvertible & Sendable
>: RouteContent {
    /// The parent's base, then its placeholder, then this resource's segment.
    let base: [String]
    let parentParam: String
    let segment: String
    let param: String
    let create: (@Sendable (Request, Q) async throws -> Response)?
    let destroy: (@Sendable (Request, Q, P) async throws -> Response)?
    let file: String
    let line: Int

    /// Serves, under `<parent>/:<parent param>/<segment>`: `create` at
    /// `POST`, `destroy` at `DELETE /:<param>`. Leave an action out and its
    /// route does not exist. `param` names this resource's placeholder and
    /// must not be the parent's. `file` and `line` locate the declaration in
    /// `app.cumulus.routeTable`.
    public init<Parent: Controller>(
        under parent: Resources<Parent, Q>,
        param: String,
        create: (@Sendable (C) -> @Sendable (Request, Q) async throws -> FormOutcome)? = nil,
        destroy: (@Sendable (C) -> @Sendable (Request, Q, P) async throws -> FormOutcome)? = nil,
        file: String = #fileID, line: Int = #line
    ) {
        let controller = C()
        self.base = parent.base
        self.parentParam = parent.param
        self.segment = Resources<C, String>.segment
        self.param = param
        self.create = create.map { RouteHandler.bind($0, to: controller) }
        self.destroy = destroy.map { RouteHandler.bind($0, to: controller) }
        self.file = file
        self.line = line
    }

    /// The collection path under one parent: `/admin/subscribers/42/subscriber_labelings`.
    /// Rails analogue: `admin_subscriber_subscriber_labelings_path(subscriber)`.
    /// In debug builds, asserts that `create` is declared.
    public func path(_ parent: Q) -> RoutePath {
        assert(create != nil, "\(C.self) has no create action in this NestedResources")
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

        if let create {
            add(
                .POST, collection, "create",
                MethodOverride.handler(
                    create: RouteHandler.member(
                        placeholder: parentParam, constraint: nil, filters: filters, action: create)))
        }
        if let destroy {
            let handler = RouteHandler.member(
                placeholders: parentParam, param, filters: filters, action: destroy)
            add(.DELETE, member, "destroy", handler)
            add(.POST, member, nil, MethodOverride.handler(destroy: handler))
        }
    }
}
