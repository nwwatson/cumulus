import Vapor

/// Lets an HTML form, which can only send GET and POST, reach `update` and
/// `destroy` (ADR 0027 decision 2).
///
/// Rails analogue: `Rack::MethodOverride`. Vapor picks a route before it
/// runs middleware, so the choice is made inside the POST handler instead.
/// The form-token check wraps that handler, so it runs before `_method` is
/// read: a POST with no valid token is a 422 whatever `_method` says (ADR
/// 0029 decision 7).
enum MethodOverride {
    /// What a POST's `_method` field asks for.
    enum Choice: Equatable {
        /// No `_method`.
        case absent
        case update
        case destroy
        /// Present, but not a value we know.
        case unknown
        /// The body is not a URL-encoded form that can be read at all, so
        /// whether it names `_method` cannot be known.
        case unreadable
    }

    private struct Field: Decodable {
        let _method: String?
    }

    /// Reads `_method` from a URL-encoded body. The query string, headers
    /// and other kinds of body never count. Vapor has already collected the
    /// body by the time a handler runs.
    static func choice(for req: Request) -> Choice {
        guard req.hasURLEncodedForm, req.body.data != nil else { return .absent }
        guard let field = try? req.content.decode(Field.self, as: .urlEncodedForm) else { return .unreadable }
        return switch field._method?.lowercased() {
        case nil: .absent
        case "patch", "put": .update
        case "delete": .destroy
        default: .unknown
        }
    }

    /// The one handler for a POST to a resource: picks one action's handler
    /// and runs it. The pick comes first, so a 400 or a 404 runs no filter.
    /// An unreadable body is the same ``FormError/unreadable`` `req.form`
    /// throws, so one fault has one answer whichever handler meets it.
    static func handler(
        create: RouteHandler.Handler? = nil, update: RouteHandler.Handler? = nil,
        destroy: RouteHandler.Handler? = nil
    ) -> RouteHandler.Handler {
        { req in
            let chosen =
                switch choice(for: req) {
                case .absent: create
                case .update: update
                case .destroy: destroy
                case .unknown: throw Abort(.badRequest)
                case .unreadable: throw FormError.unreadable
                }
            guard let chosen else { throw Abort(.notFound) }
            return try await chosen(req)
        }
    }
}
