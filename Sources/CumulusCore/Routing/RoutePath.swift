/// An origin-relative path built by a route value's helper:
/// `Routes.posts.path(post.slug)` → `/posts/hello-world`.
///
/// Rails analogue: what a `*_path` helper returns. It is
/// `CustomStringConvertible`, so a template writes `href={ Routes.root.path() }`
/// and `HTMLBuffer.text(_:)` escapes it like any other value (ADR 0010 §7).
/// For an absolute URL, hand it to `app.cumulus.baseURL`'s
/// ``BaseURL/absolute(_:)`` (ADR 0042 decision 4).
public struct RoutePath: Sendable, Hashable, CustomStringConvertible {
    /// The path, with any query string: `/posts?page=2`.
    public let description: String

    init(_ description: String) {
        self.description = description
    }

    /// This path with `pairs` appended as a query string, dropping `nil`
    /// values and percent-encoding keys and values:
    /// `Routes.posts.path().query(["page": "2", "q": query])`.
    /// Rails analogue: `posts_path(page: 2, q: query)`.
    public func query(_ pairs: KeyValuePairs<String, String?>) -> RoutePath {
        let items = pairs.compactMap { key, value in
            value.map { "\(Self.encodeSegment(key))=\(Self.encodeSegment($0))" }
        }
        guard !items.isEmpty else { return self }
        let separator = description.contains("?") ? "&" : "?"
        return RoutePath(description + separator + items.joined(separator: "&"))
    }

    /// Percent-encodes every byte outside RFC 3986's unreserved set
    /// (`A–Z a–z 0–9 - . _ ~`), so `/`, `&`, `=` and spaces inside a value
    /// cannot change the URL's shape.
    static func encodeSegment(_ value: String) -> String {
        var output = ""
        for byte in value.utf8 {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."),
                UInt8(ascii: "_"), UInt8(ascii: "~"):
                output.unicodeScalars.append(Unicode.Scalar(byte))
            default:
                output += "%" + Self.hexDigits[Int(byte >> 4)] + Self.hexDigits[Int(byte & 0x0F)]
            }
        }
        return output
    }

    private static let hexDigits = "0123456789ABCDEF".map(String.init)

    /// Joins segments into a path: `[]` → `/`, `["posts", "a"]` → `/posts/a`.
    static func joining(_ segments: [String]) -> RoutePath {
        RoutePath("/" + segments.joined(separator: "/"))
    }
}
