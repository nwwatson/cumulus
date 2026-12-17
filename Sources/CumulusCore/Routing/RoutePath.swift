/// An origin-relative path built by a route value's helper:
/// `Routes.posts.path(post.slug)` → `/posts/hello-world`, or returned by
/// `req.back(or:)` (the page the request came from, ADR 0089
/// decision 5). Either way it is a path on this site, never a URL.
///
/// Rails analogue: what a `*_path` helper returns. It is
/// `CustomStringConvertible`, so a template writes `href={ Routes.root.path() }`
/// and `HTMLBuffer.text(_:)` escapes it like any other value (ADR 0010 §7).
/// For an absolute URL, hand it to `app.cumulus.baseURL`'s
/// ``BaseURL/absolute(_:)`` (ADR 0042 decision 4).
public struct RoutePath: Sendable, Hashable, CustomStringConvertible {
    /// The path, with any query string and fragment: `/posts?page=2#c1`.
    public let description: String

    init(_ description: String) {
        self.description = description
    }

    /// This path with `pairs` appended as a query string, dropping `nil`
    /// values and percent-encoding keys and values:
    /// `Routes.posts.path().query(["page": "2", "q": query])`.
    /// Rails analogue: `posts_path(page: 2, q: query)`.
    ///
    /// The query goes before a fragment ``anchor(_:)`` already added, so
    /// the two may be called in either order.
    public func query(_ pairs: KeyValuePairs<String, String?>) -> RoutePath {
        let items = pairs.compactMap { key, value in
            value.map { "\(Self.encodeSegment(key))=\(Self.encodeSegment($0))" }
        }
        guard !items.isEmpty else { return self }
        let (base, fragment) = splitFragment()
        let separator = base.contains("?") ? "&" : "?"
        return RoutePath(base + separator + items.joined(separator: "&") + fragment)
    }

    /// This path with `#id` appended, replacing any fragment it already has:
    /// `Routes.posts.path(post.slug).anchor("comment_1")` →
    /// `/posts/hello#comment_1`. An empty `id` returns the path unchanged.
    ///
    /// Rails analogue: `post_path(post, anchor: "comment_1")`.
    ///
    /// `id` is percent-encoded outside RFC 3986's fragment set: letters,
    /// digits, `-._~`, `!$&'()*+,;=` and `:@/?` are kept; everything else,
    /// `#`, `%`, a space, `"` and non-ASCII included, is encoded.
    public func anchor(_ id: String) -> RoutePath {
        guard !id.isEmpty else { return self }
        return RoutePath(splitFragment().base + "#" + Self.encodeFragment(id))
    }

    /// `description` split at its first `#`: the path and query, and the
    /// fragment with its `#` (empty when there is none). Path segments and
    /// query values are percent-encoded, so no `#` comes before the
    /// delimiter.
    private func splitFragment() -> (base: String, fragment: String) {
        guard let hash = description.firstIndex(of: "#") else { return (description, "") }
        return (String(description[..<hash]), String(description[hash...]))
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

    /// Percent-encodes every byte outside RFC 3986's fragment set: the
    /// unreserved set, the sub-delims `!$&'()*+,;=`, and `:@/?`.
    static func encodeFragment(_ value: String) -> String {
        var output = ""
        for byte in value.utf8 {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."),
                UInt8(ascii: "_"), UInt8(ascii: "~"), UInt8(ascii: "!"), UInt8(ascii: "$"),
                UInt8(ascii: "&"), UInt8(ascii: "'"), UInt8(ascii: "("), UInt8(ascii: ")"),
                UInt8(ascii: "*"), UInt8(ascii: "+"), UInt8(ascii: ","), UInt8(ascii: ";"),
                UInt8(ascii: "="), UInt8(ascii: ":"), UInt8(ascii: "@"), UInt8(ascii: "/"),
                UInt8(ascii: "?"):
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
