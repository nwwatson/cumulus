import Vapor

/// An application's route table: which URLs reach which actions, in which
/// order, behind which filters (ADR 0010).
///
/// Rails analogue: `config/routes.rb` plus the `*_path` helpers it
/// generates. A route you link to is a `static let`; its helpers are its
/// methods. `body` lists every route again, in registration order:
///
/// ```swift
/// enum Routes: RouteDefinition {
///     static let root = Root(PostsController.index)
///     static let posts = Resources(param: "slug", index: PostsController.index, show: PostsController.show)
///
///     static var body: some RouteContent {
///         Group(before: LoadSiteContext()) {
///             root
///             posts
///         }
///         Get("up", HealthController.show)
///     }
/// }
///
/// try app.cumulus.routes(Routes.self)
/// ```
///
/// Swift cannot enumerate a type's statics, so a `static let` missing from
/// `body` is not served: keep the two lists adjacent.
public protocol RouteDefinition {
    /// The route content `body` builds.
    associatedtype Body: RouteContent

    /// The routes, in registration order.
    @RouteBuilder static var body: Body { get }
}

/// Something a ``RouteBuilder`` body can list: `Root`, `Get`, `PostRoute`,
/// `Resources`, `Resource`, `Member`, `NestedResources`, `NestedResource`,
/// `NestedMember`, `Broadcasts` and `Group`. (`Namespace` is not one: it is passed as `in:`.)
///
/// `collect(into:)` is implemented by those values; app code never
/// calls it, and never conforms a type of its own.
public protocol RouteContent: Sendable {
    /// Appends this content's routes to `registrar`.
    func collect(into registrar: inout RouteRegistrar)
}

/// The state `collect(into:)` threads through a route table: the filters of
/// the enclosing groups, and the routes collected so far. Opaque to app
/// code.
public struct RouteRegistrar: Sendable {
    /// The enclosing groups' filters, outermost first.
    var filters: [any BeforeFilter] = []

    /// The routes collected so far, in declaration order.
    var routes: [PendingRoute] = []

    init() {}
}

/// A route collected from a table but not yet registered with Vapor.
struct PendingRoute: Sendable {
    /// A path component: a literal or a named placeholder.
    enum Segment: Sendable, Equatable {
        case constant(String)
        case parameter(String)
    }

    var method: HTTPMethod
    var segments: [Segment]
    /// How many placeholders the action's arity requires.
    var expectedPlaceholders: Int
    /// The pattern as written, for ``RouteError/placeholderCount(pattern:expected:found:file:line:)``.
    var pattern: String
    var controller: String
    var action: String?
    var file: String
    var line: Int
    var filters: [any BeforeFilter]
    var parameter: String?
    var constraint: ParamConstraint?
    /// The media types a `Get(…, accepts:)` route is chosen for; empty for a
    /// plain route, which every other request on its path gets (ADR 0103).
    var accepts: [HTTPMediaType] = []
    /// Whether the route is a row in `routeTable`. False only for the POST
    /// handler that exists just for `_method` (ADR 0027 decision 2) and the
    /// `GET <base>/new/edit` alias (ADR 0037).
    var listed = true
    /// Whether a non-GET route checks the form token before anything else
    /// runs. False only inside `Group(formToken: .skip)`, which sets it
    /// once collected; nothing sets it back (ADR 0032 decision 3).
    var checksFormToken = true
    /// How the route answers a thrown error: `.json` inside
    /// `Group(errors: .json)`, which sets it once collected; `nil`
    /// otherwise, for ADR 0039's answer (ADR 0070 decision 4).
    var errorFormat: ErrorFormat?
    /// Param → constraint → parse → filters → action → encode.
    var handler: @Sendable (Request) async throws -> Response
    /// Whether the route must sit inside `Group(formToken: .skip)`: true
    /// only for ``PostRoute``, whose action may answer 200 (ADR 0044).
    var requiresSkippedFormToken = false
    /// The body limit in bytes of a POST, PATCH or PUT route declared with
    /// `acceptingUploads(upTo:)`; such a route streams its body (ADR 0069
    /// decision 4). `nil` for every other route.
    var uploadLimit: Int?
    /// The body limit in bytes of a POST, PATCH or PUT route declared with
    /// `acceptingBody(upTo:)`: the route streams its body and its handler
    /// collects it after the filters (ADR 0070 decision 10). `nil` for
    /// every other route.
    var bodyLimit: Int?

    /// The display path: `/`, `/posts/:slug`.
    var path: String { Self.display(segments) }

    static func display(_ segments: [Segment]) -> String {
        "/"
            + segments.map {
                switch $0 {
                case .constant(let value): value
                case .parameter(let name): ":\(name)"
                }
            }.joined(separator: "/")
    }

    /// Splits a `Get` pattern: `:name` is a placeholder, anything else a
    /// literal. `*` and `**` are not interpreted.
    static func parse(_ pattern: String) -> [Segment] {
        pattern.split(separator: "/").map { part in
            part.hasPrefix(":") ? .parameter(String(part.dropFirst())) : .constant(String(part))
        }
    }
}

/// A list of route content: what a ``RouteBuilder`` body produces.
public struct RouteList: RouteContent {
    let contents: [any RouteContent]

    public func collect(into registrar: inout RouteRegistrar) {
        for content in contents { content.collect(into: &registrar) }
    }
}

/// Builds a route table from a list of route values. One route per line;
/// no `if` or `for`, because no route is conditional (ADR 0010 §6).
@resultBuilder
public enum RouteBuilder {
    public static func buildExpression(_ expression: some RouteContent) -> any RouteContent {
        expression
    }

    public static func buildBlock(_ components: any RouteContent...) -> RouteList {
        RouteList(contents: components)
    }
}
