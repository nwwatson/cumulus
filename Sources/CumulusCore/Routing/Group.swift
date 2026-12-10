import Vapor

/// Routes that share before filters.
///
/// Rails analogue: `before_action` in a controller every one of those routes
/// inherits from. Filters run in argument order, an outer group's before an
/// inner group's, and all of them before the action; a thrown error becomes
/// the response (ADR 0010 §4).
///
/// ```swift
/// static var body: some RouteContent {
///     Group(before: LoadSiteContext()) {
///         root
///         posts
///     }
///     Get("up", HealthController.show)  // no filters
/// }
/// ```
///
/// `formToken: .skip` turns the form-token check off for every route in
/// `body`, inner groups included, for requests that cannot carry a token,
/// such as a webhook. Its filters still run (ADR 0029 decision 7):
///
/// ```swift
/// Group(formToken: .skip) {
///     Resources(create: StripeWebhooksController.create)   // POST /stripe_webhooks
/// }
/// ```
///
/// A mail provider's one-click unsubscribe POST (RFC 8058) is the other
/// case: it arrives with no cookie, and the signed link in its URL is the
/// credential. Put `.skip` on those routes only, never on the group that
/// holds the site's browser forms (ADR 0041 decision 4). Its POST answers
/// 200, because RFC 8058 forbids a redirect, so it is a ``PostRoute``, which
/// boots only inside a `.skip` group (ADR 0044):
///
/// ```swift
/// Group(formToken: .skip) {
///     Get("unsubscribe", UnsubscribesController.show)
///     PostRoute("unsubscribe", UnsubscribesController.create)
/// }
/// ```
///
/// MongoKitten also declares a `Group`: a file that imports both must write
/// `CumulusCore.Group` (ADR 0024).
public struct Group: RouteContent {
    let filters: [any BeforeFilter]
    let formToken: FormTokenCheck?
    let body: RouteList

    /// Runs `filters`, in order, before every route in `body`. Write `body`
    /// as a trailing closure; the label exists only because a parameter
    /// after a variadic one must have one.
    ///
    /// `formToken` is `nil`, the default, to leave the check as the
    /// enclosing groups have it — on, unless one of them skips it — or
    /// `.skip` to turn it off for `body` (Rails analogue:
    /// `skip_forgery_protection`). There is no way to turn it back on
    /// inside a skipped group.
    public init(
        before filters: any BeforeFilter..., formToken: FormTokenCheck? = nil,
        @RouteBuilder body: () -> RouteList
    ) {
        self.filters = filters
        self.formToken = formToken
        self.body = body()
    }

    public func collect(into registrar: inout RouteRegistrar) {
        let first = registrar.routes.count
        registrar.filters.append(contentsOf: filters)
        body.collect(into: &registrar)
        registrar.filters.removeLast(filters.count)
        if formToken == .skip {
            for index in first..<registrar.routes.count {
                registrar.routes[index].checksFormToken = false
            }
        }
    }
}

/// How a `Group` changes the form-token check for its routes (ADR 0032
/// decision 3).
///
/// Rails analogue: `skip_forgery_protection`. It has one case, so an inner
/// group cannot turn the check back on: Rails' `protect_from_forgery` undo
/// has no spelling here.
public enum FormTokenCheck: Sendable, Hashable {
    /// No form-token check for the group's routes, inner groups included.
    case skip
}
