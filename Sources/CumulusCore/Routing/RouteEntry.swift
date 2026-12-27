import Vapor

/// One registered route, as `app.cumulus.routeTable` reports it.
///
/// Rails analogue: one row of `rails routes`. Swift cannot recover a
/// method's name from a function value, so a `Resources` or `Resource` row
/// names its REST role (`action: "show"`) and a `Root`/`Get` row names the
/// source location that declared it instead (`action: nil`, ADR 0010 §6).
public struct RouteEntry: Sendable, Hashable {
    /// The HTTP method. `update` is two rows, `.PATCH` and `.PUT`.
    public let method: HTTPMethod

    /// The display path: `/`, `/posts/:slug`.
    public let path: String

    /// The controller type's name, without any enclosing type:
    /// `PostsController` for `Admin.PostsController`. A ``Broadcasts`` row,
    /// which has no controller, shows `Broadcasts`.
    public let controller: String

    /// The REST role for a `Resources`, `Resource`, `NestedResources` or
    /// `NestedResource` row (`index`, `new`, `create`, `show`, `edit`,
    /// `update`, `destroy`); `nil` for `Root`, `Get`, `PostRoute`, `Member`
    /// and `NestedMember`.
    public let action: String?

    /// The `#fileID` of the declaration: `App/routes.swift`.
    public let file: String

    /// The line of the declaration.
    public let line: Int

    /// The filters that run first, outermost group first: `["LoadSiteContext"]`.
    public let filters: [String]

    /// The member param's type name (`String`), or `nil` for a collection
    /// route. A ``NestedResources`` or ``NestedMember`` row lists every
    /// placeholder's type, in path order: `ObjectId, ObjectId` (ADR 0057,
    /// ADR 0064).
    public let parameter: String?

    /// The param's constraint (`slug`), or `nil`.
    public let constraint: String?

    /// Whether a request to this route has its form token checked: `false`
    /// for every GET row and for a row declared inside
    /// `Group(formToken: .skip)` (ADR 0032 decision 2, ADR 0033).
    /// `cumulus routes` marks a non-GET row whose check is off with
    /// `formToken: .skip`. No Rails analogue: `rails routes` does not show
    /// `skip_forgery_protection`.
    public let checksFormToken: Bool

    /// The body limit in bytes of a route declared with
    /// `acceptingUploads(upTo:)`, which reads `multipart/form-data` (ADR
    /// 0069 decision 4, ADR 0079); `nil` for every other route, which keeps
    /// the 1 MiB form limit. `cumulus routes` marks such a row with
    /// `uploads: 10mb`. No Rails analogue: `rails routes` shows no body
    /// limit.
    public let uploadLimit: Int?

    /// How the route answers a thrown error: `.json` for a row declared
    /// inside `Group(errors: .json)` (ADR 0070 decision 4), `nil` for ADR
    /// 0039's HTML-or-JSON by `Accept`. `cumulus routes` marks such a row
    /// with `errors: .json`, as the source spells it (ADR 0081). No Rails
    /// analogue: `rails routes` does not show `rescue_from`.
    public let errorFormat: ErrorFormat?

    /// The body limit in bytes of a route declared with
    /// `acceptingBody(upTo:)`, which collects its body after its filters
    /// (ADR 0070 decision 10); `nil` for every other route. A field of its
    /// own, not ``uploadLimit``: such a route refuses multipart. `cumulus
    /// routes` marks the row with `body: 16mb` (ADR 0081). No Rails
    /// analogue: `rails routes` shows no body limit.
    public let bodyLimit: Int?

    /// The media types, lowercased, a route declared with `Get(…, accepts:)`
    /// is chosen for, such as `["application/activity+json"]`; empty for a
    /// plain route (ADR 0103). Two rows may then share a method and path.
    /// `cumulus routes` marks the row with `accepts: [<types>]`. No Rails
    /// analogue: `rails routes` shows a lambda constraint only as a `Proc`.
    public let accepts: [String]

    // `HTTPMethod` is `Equatable` but not `Hashable`; it hashes by its raw
    // value.
    public func hash(into hasher: inout Hasher) {
        hasher.combine(method.rawValue)
        hasher.combine(path)
        hasher.combine(controller)
        hasher.combine(action)
        hasher.combine(file)
        hasher.combine(line)
        hasher.combine(filters)
        hasher.combine(parameter)
        hasher.combine(constraint)
        hasher.combine(checksFormToken)
        hasher.combine(uploadLimit)
        hasher.combine(errorFormat)
        hasher.combine(bodyLimit)
        hasher.combine(accepts)
    }
}
