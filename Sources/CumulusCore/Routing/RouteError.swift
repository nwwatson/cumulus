/// Why `app.cumulus.routes(_:)` refused a route table at boot (ADR 0010 §3).
/// Nothing is registered with Vapor when it throws.
public enum RouteError: Error, Equatable, CustomStringConvertible {
    /// A `Get` pattern whose `:placeholder` count does not match its
    /// action: a collection action takes none, a member action exactly one.
    case placeholderCount(pattern: String, expected: Int, found: Int, file: String, line: Int)

    /// Two routes with the same method and path. A resource with `update` or
    /// `destroy` also takes POST at its path, for `_method` (ADR 0027
    /// decision 2), and one with both `new` and `edit` also takes
    /// `GET <base>/new/edit` (ADR 0037).
    ///
    /// Also two `Get(…, accepts:)` routes on one path that list the same
    /// type; `path` then ends with it: `/posts/:slug (accepts:
    /// application/ld+json)`. A plain route and an `accepts:` route may
    /// share a path, but only in one `routes(_:)` call (ADR 0103).
    case duplicate(method: String, path: String)

    /// A `Get(…, accepts:)` that lists a wildcard, such as `*/*` or
    /// `application/*`. Such a route is chosen only by a type the request
    /// names, so list each type (ADR 0103).
    case wildcardAccepts(path: String, type: String, file: String, line: Int)

    /// Two routes that name the placeholder at one position differently
    /// (`/:slug` and `/:handle`). Vapor's router would trap
    /// (`precondition`) when it builds its trie at the first request; this
    /// is the same refusal as a typed error at boot.
    case conflictingParameterNames(path: String, names: [String])

    /// A route that is not GET, registered before
    /// `app.cumulus.secrets.configure()`. A write needs signed cookies (its
    /// flash, and the form token, ADR 0029 decision 1), so the table is
    /// refused rather than served without them.
    case secretsNotConfigured(method: String, path: String)

    /// A ``PostRoute`` outside `Group(formToken: .skip)`. A route that checks the
    /// form token serves a browser form, which `Resource`/`Resources` and
    /// ``FormOutcome`` answer; `PostRoute` is for callers that send no token
    /// (ADR 0044).
    case postChecksFormToken(path: String, file: String, line: Int)

    /// A route whose path names one placeholder twice: a ``NestedResources``
    /// whose `param` is its parent's, or a ``NestedMember`` under such a
    /// `NestedResources`. `req.parameters` would hold one value for both
    /// (ADR 0057 decision 3, ADR 0064 decision 5).
    case duplicatePlaceholder(path: String, name: String, file: String, line: Int)

    /// A route declared with `acceptingBody(upTo:)` outside
    /// `Group(formToken: .skip)`. The form-token check runs before the
    /// filters and may read a URL-encoded body, so a token-checked route
    /// cannot wait for the filters to collect it (ADR 0070 decision 10).
    case bodyChecksFormToken(path: String, file: String, line: Int)

    /// A route declared with both `acceptingBody(upTo:)` and
    /// `acceptingUploads(upTo:)`: one reads the body after the filters, the
    /// other before them (ADR 0070 decision 10, ADR 0069 decision 4).
    case bodyAndUploads(path: String, file: String, line: Int)

    public var description: String {
        switch self {
        case .placeholderCount(let pattern, let expected, let found, let file, let line):
            "\(file):\(line): route pattern \"\(pattern)\" has \(found) placeholder(s), but its action takes \(expected)"
        case .duplicate(let method, let path):
            "\(method) \(path) is declared twice"
                + (method == "POST"
                    ? " (a resource with update or destroy also answers POST at its path, for _method)" : "")
        case .wildcardAccepts(let path, let type, let file, let line):
            "\(file):\(line): \(path) lists \(type) in accepts:; a wildcard never chooses a route, so list each type"
        case .conflictingParameterNames(let path, let names):
            "routes under \(path) name one placeholder differently (\(names.map { ":\($0)" }.joined(separator: ", "))); use one name"
        case .secretsNotConfigured(let method, let path):
            "\(method) \(path) needs signed cookies; call try app.cumulus.secrets.configure() before app.cumulus.routes(_:)"
        case .postChecksFormToken(let path, let file, let line):
            "\(file):\(line): PostRoute(\"\(path)\") is outside Group(formToken: .skip); a browser form posts to a Resource and answers with FormOutcome"
        case .duplicatePlaceholder(let path, let name, let file, let line):
            "\(file):\(line): \(path) names :\(name) twice; give the NestedResources on this path a param: unlike its parent's"
        case .bodyChecksFormToken(let path, let file, let line):
            "\(file):\(line): \(path) is declared acceptingBody(upTo:) outside Group(formToken: .skip); "
                + "the form-token check reads the body before the filters, so it cannot wait for them"
        case .bodyAndUploads(let path, let file, let line):
            "\(file):\(line): \(path) is declared both acceptingBody(upTo:) and acceptingUploads(upTo:); "
                + "a route reads multipart uploads before its filters or a body after them, not both"
        }
    }
}
