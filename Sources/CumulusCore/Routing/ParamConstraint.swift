/// A test a route's placeholder value must pass, checked before any filter
/// runs; a value that fails it is a 404 (ADR 0010 §3).
///
/// Rails analogue: a route's `constraints: { slug: /…/ }`. There is no
/// fall-through: the router has already chosen the route, so a failing
/// value does not try the next one.
///
/// ```swift
/// static let page = Get(":slug", PagesController.show, constraint: .slug)
/// ```
public struct ParamConstraint: Sendable, CustomStringConvertible {
    let test: @Sendable (Substring) -> Bool

    /// The name a route table prints: `slug` for ``slug``, `custom` for a
    /// constraint built with ``init(_:)``.
    public let description: String

    /// A constraint that accepts a value when `test` returns `true`.
    public init(_ test: @escaping @Sendable (Substring) -> Bool) {
        self.init(description: "custom", test: test)
    }

    init(description: String, test: @escaping @Sendable (Substring) -> Bool) {
        self.description = description
        self.test = test
    }

    /// Lowercase ASCII letters and digits in runs joined by single dashes —
    /// `about`, `a-b-c`, `2024`; not `Not-A-Slug`, `a--b`, `-a` or `a-`.
    /// Rails analogue: `/[a-z0-9]+(?:-[a-z0-9]+)*/`, matched by hand.
    public static let slug = ParamConstraint(description: "slug") { value in
        var previousWasDash = true  // rejects a leading dash
        for byte in value.utf8 {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "0")...UInt8(ascii: "9"):
                previousWasDash = false
            case UInt8(ascii: "-") where !previousWasDash:
                previousWasDash = true
            default:
                return false
            }
        }
        return !previousWasDash  // rejects empty and a trailing dash
    }
}
