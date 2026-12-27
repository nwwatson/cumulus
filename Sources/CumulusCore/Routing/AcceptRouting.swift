import Vapor

/// Chooses between the `GET` routes that share a path by the request's
/// `Accept` header (ADR 0103).
enum AcceptRouting {
    /// One of the routes on the path: the types it was declared with, none
    /// for the plain route, and everything it runs.
    struct Candidate: Sendable {
        let accepts: [HTTPMediaType]
        let handler: RouteHandler.Handler
    }

    /// The one handler Vapor gets for the path. It runs the route whose type
    /// the request names, else the plain one, else answers 404, and marks the
    /// response as depending on `Accept`.
    static func handler(choosing candidates: [Candidate]) -> RouteHandler.Handler {
        // Boot refused a type listed twice, so at most one route matches a
        // type; a request that names types of two routes gets the first
        // declared.
        let typed = candidates.filter { !$0.accepts.isEmpty }
            .map { (types: Set($0.accepts.map(name)), handler: $0.handler) }
        let plain = candidates.first { $0.accepts.isEmpty }?.handler
        return { req in
            let named = Set(req.headers.accept.map { name($0.mediaType) })
            guard let chosen = typed.first(where: { !$0.types.isDisjoint(with: named) })?.handler ?? plain
            else { throw Abort(.notFound) }
            let response = try await chosen(req)
            addVary(to: response)
            return response
        }
    }

    /// `type/subtype`, lowercased and without parameters. Names are compared,
    /// not `HTTPMediaType`s: its `==` treats `*` as equal to anything, so
    /// every browser's `*/*` would match.
    static func name(_ type: HTTPMediaType) -> String {
        "\(type.type)/\(type.subType)".lowercased()
    }

    /// Adds `Accept` to the response's `Vary`, keeping what the action set.
    private static func addVary(to response: Response) {
        let present = response.headers[canonicalForm: .vary]
        guard !present.contains(where: { $0 == "*" || $0.lowercased() == "accept" }) else { return }
        response.headers.replaceOrAdd(
            name: .vary, value: (present.map(String.init) + ["Accept"]).joined(separator: ", "))
    }
}
