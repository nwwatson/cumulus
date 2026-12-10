import Vapor

/// One custom write action on a member of a ``Resources``: a `POST` that
/// checks the form token and answers with ``FormOutcome``.
///
/// Rails analogue: `resources :newsletters do member { post :send_newsletter } end`,
/// and its helper `send_newsletter_newsletter_path(newsletter)`.
///
/// ```swift
/// static let newsletters = Resources(in: admin, index: NewslettersController.index, show: NewslettersController.show)
/// static let sendNewsletter = Member(
///     of: newsletters, post: "send_newsletter", NewslettersController.sendNewsletter)
/// Routes.sendNewsletter.path(newsletter.id)  // "/admin/newsletters/<id>/send_newsletter"
/// ```
///
/// The parent is a value, not a block (ADR 0057): the route reads the
/// parent's base path, its `param` name and its `P`, so nothing is retyped.
/// The action takes the parsed value as its second argument, and a value
/// that does not parse as `P` is a 404 before any filter runs. The segment
/// is written out because Swift cannot read a method's name from a function
/// value; the `routeTable` row names the declaration site, as a `Get` row
/// does.
///
/// The route is its own `static let`, listed in `body` (ADR 0010 §6), and
/// its filters are the ones of the group it is listed in, not its parent's:
/// list it beside the parent. Under `Group(formToken: .skip)` the check is
/// off, as for every route there.
///
/// `POST` only. A member `GET` is a ``Get`` (`Get("admin/newsletters/:id/preview", …)`).
/// When the parent declares `new`, the member value `"new"` is unreachable:
/// the literal `new` wins (ADR 0037, ADR 0057 decision 7).
public struct Member<C: Controller, P: LosslessStringConvertible & Sendable>: RouteContent {
    /// The parent's base: its namespace's segments, then its own.
    let base: [String]
    /// The parent's placeholder name.
    let param: String
    /// The literal segments after the member value.
    let suffix: [String]
    let action: @Sendable (Request, P) async throws -> Response
    let file: String
    let line: Int

    /// Serves `action` at `POST <parent>/:<param>/<segment>`. `segment` is
    /// literal; a `/` in it makes more than one segment
    /// (`"memberships/comp"`). `file` and `line` locate the declaration in
    /// `app.cumulus.routeTable`.
    public init<Parent: Controller>(
        of parent: Resources<Parent, P>,
        post segment: String,
        _ action: @escaping @Sendable (C) -> @Sendable (Request, P) async throws -> FormOutcome,
        file: String = #fileID, line: Int = #line
    ) {
        self.base = parent.base
        self.param = parent.param
        self.suffix = segment.split(separator: "/").map(String.init)
        self.action = RouteHandler.bind(action, to: C())
        self.file = file
        self.line = line
    }

    /// The member's path, `value` percent-encoded:
    /// `/admin/newsletters/42/send_newsletter`. Rails analogue:
    /// `send_newsletter_admin_newsletter_path(newsletter)`.
    public func path(_ value: P) -> RoutePath {
        RoutePath.joining(base + [RoutePath.encodeSegment(value.description)] + suffix)
    }

    public func collect(into registrar: inout RouteRegistrar) {
        let segments: [PendingRoute.Segment] =
            base.map { .constant($0) } + [.parameter(param)] + suffix.map { .constant($0) }
        registrar.routes.append(
            PendingRoute(
                method: .POST, segments: segments, expectedPlaceholders: 1,
                pattern: String(PendingRoute.display(segments).dropFirst()),
                controller: String(describing: C.self), action: nil, file: file, line: line,
                filters: registrar.filters, parameter: String(describing: P.self), constraint: nil,
                handler: RouteHandler.member(
                    placeholder: param, constraint: nil, filters: registrar.filters, action: action)))
    }
}
