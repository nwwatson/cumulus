import Vapor

extension Request {
    /// The page this request came from, as a same-origin path, or
    /// `fallback`: `/posts/a?page=2` for
    /// `Referer: https://example.test/posts/a?page=2`.
    ///
    /// Rails analogue: `redirect_back fallback_location: root_path, notice: "…"`
    /// (or `redirect_back_or_to`) becomes
    /// `.redirect(to: req.back(or: Routes.root.path()), notice: "…")`. The
    /// result is a ``RoutePath``, so it goes into every outcome that takes
    /// one, the Turbo Stream one included (ADR 0089):
    ///
    /// ```swift
    /// return .stream(
    ///     .replace("handle_form", HandleDisplay(identity: identity)),
    ///     orRedirect: req.back(or: Routes.root.path()), notice: "Handle updated.")
    /// ```
    ///
    /// A GET action passes the path to Vapor's redirect, which takes a
    /// `String`: `req.redirect(to: req.back(or: Routes.root.path()).description)`.
    ///
    /// The `Referer` is followed only when all of these hold; otherwise the
    /// answer is `fallback`:
    ///
    /// 1. There is exactly one `Referer` header line, and it parses (strict
    ///    RFC 3986) as an absolute URL whose scheme, without case, is
    ///    `http` or `https`. A relative (`/x`), scheme-relative
    ///    (`//evil.example`), malformed or repeated `Referer` is not
    ///    followed; Rails follows a relative one. Strict parsing also refuses
    ///    a raw `[`, `]`, `|`, `^` or `\` in the path or query, so a
    ///    hand-written link such as `?tag[]=a` is not followed. Links built
    ///    with `RoutePath.query(_:)`, and GET forms, are percent-encoded and
    ///    unaffected.
    /// 2. Its host equals the host of the request's single `Host` header,
    ///    compared without case and ignoring any port. No `Host` header
    ///    means the fallback.
    /// 3. Its path starts with `/` and the second character is neither `/`
    ///    nor `\` (an empty path is `/`).
    ///
    /// The result is the `Referer`'s percent-encoded path plus `?query` when
    /// it has a non-empty one; the fragment is dropped. **It is a path only,
    /// never the URL** (a divergence from Rails, which redirects to the
    /// whole `Referer`), so even a forged `Host` header cannot send the
    /// browser to another site.
    ///
    /// Behind a proxy that rewrites `Host` to an internal name, every
    /// `Referer` looks off-site and every reader gets `fallback`: safe, only
    /// less helpful. `app.cumulus.baseURL` is not consulted.
    ///
    /// An in-memory test request carries no `Host` header, so it always
    /// gets `fallback`; a test of the redirect back sends `Host` and
    /// `Referer` itself.
    public func back(or fallback: RoutePath) -> RoutePath {
        let referers = headers[.referer]
        let hosts = headers[.host]
        guard referers.count == 1, hosts.count == 1,
            let host = Self.hostOfHostHeader(hosts[0]), !host.isEmpty,
            let components = URLComponents(string: referers[0], encodingInvalidCharacters: false),
            let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let refererHost = components.encodedHost?.lowercased(), !refererHost.isEmpty,
            refererHost == host.lowercased()
        else { return fallback }
        let path = components.percentEncodedPath.isEmpty ? "/" : components.percentEncodedPath
        let bytes = Array(path.utf8)
        // Defence in depth: strict parsing already refuses a raw `\`, but
        // the first-byte guard and the `\` arm below stay in case the
        // parser changes.
        guard bytes[0] == UInt8(ascii: "/") else { return fallback }
        if bytes.count > 1, bytes[1] == UInt8(ascii: "/") || bytes[1] == UInt8(ascii: "\\") {
            return fallback
        }
        if let query = components.percentEncodedQuery, !query.isEmpty {
            return RoutePath(path + "?" + query)
        }
        return RoutePath(path)
    }

    /// The host part of a `Host` header value, port dropped and not
    /// validated: `[::1]` for `[::1]:8080`, `example.test` for
    /// `example.test:8080`. `nil` for an IPv6 literal with no closing `]`.
    private static func hostOfHostHeader(_ value: String) -> Substring? {
        if value.hasPrefix("[") {
            guard let close = value.firstIndex(of: "]") else { return nil }
            return value[...close]
        }
        return value.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first
    }
}
