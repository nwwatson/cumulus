import Vapor

/// Where the app is served, for URLs built with no request: a validated
/// origin (`https://example.com`, `http://localhost:8080`) that
/// ``absolute(_:)`` joins to a ``RoutePath`` (ADR 0042 decision 4).
///
/// Rails analogue: `default_url_options` (`config.action_mailer.default_url_options`).
/// It diverges on purpose: there is one validated origin rather than a hash
/// per environment, and a production app that never sets it refuses to boot.
///
/// ```swift
/// // configure.swift
/// if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }
///
/// // a mailer
/// let link = baseURL.absolute(Routes.posts.path(post.slug))   // "https://example.com/posts/hello"
/// ```
public struct BaseURL: Sendable, Equatable, CustomStringConvertible {
    /// The origin: lower-case scheme and host, the port if one was given,
    /// and no trailing `/`, as in `https://example.com`. Read it to build a
    /// URL whose path is not a route, such as an `/uploads/…` image in an
    /// OpenGraph tag. Join a route with ``absolute(_:)`` instead, so the path
    /// stays checked against the routes (ADR 0050).
    ///
    /// Rails analogue: `request.base_url`, or `root_url` without its
    /// trailing `/`, both built from `default_url_options` instead of the
    /// request's `Host` header.
    public let origin: String

    /// The same string as ``origin``, so `"\(baseURL)"` interpolates it.
    public var description: String { origin }

    /// Validates `string` as an origin: `http` or `https` (any case), `://`,
    /// a host of ASCII letters, digits, `-` and `.`, an optional `:port`
    /// (1–65535) and an optional trailing `/`, which is dropped. The scheme
    /// and host are stored lower-case.
    ///
    /// Throws ``BaseURLError/notAnOrigin(value:)`` for anything else: another
    /// scheme, a user, a path, a query or fragment, whitespace or a control
    /// character, an empty host or a bracketed IPv6 address.
    public init(_ string: String) throws(BaseURLError) {
        guard let origin = Self.parse(string) else { throw .notAnOrigin(value: string) }
        self.origin = origin
    }

    /// `path` as an absolute URL on this origin:
    /// `https://example.com/posts/hello?ref=mail`.
    ///
    /// Rails analogue: a `*_url` helper (`post_url(post)`). The path part is
    /// still built by a route value's helper, so it is checked against the
    /// route table (ADR 0010).
    public func absolute(_ path: RoutePath) -> String {
        origin + path.description
    }

    /// The normalised origin, or `nil` when `string` is not one. Parsed by
    /// hand over UTF-8: Foundation's `URLComponents` percent-encodes invalid
    /// input on recent platforms instead of refusing it.
    private static func parse(_ string: String) -> String? {
        var rest = Substring(string)
        let scheme: String
        if rest.lowercased().hasPrefix("https://") {
            scheme = "https"
            rest = rest.dropFirst("https://".count)
        } else if rest.lowercased().hasPrefix("http://") {
            scheme = "http"
            rest = rest.dropFirst("http://".count)
        } else {
            return nil
        }
        if rest.hasSuffix("/") { rest = rest.dropLast() }

        let hostPart: Substring
        var port: Substring?
        if let colon = rest.firstIndex(of: ":") {
            hostPart = rest[..<colon]
            port = rest[rest.index(after: colon)...]
        } else {
            hostPart = rest
        }
        guard !hostPart.isEmpty, hostPart.utf8.allSatisfy(isHostByte) else { return nil }
        var origin = scheme + "://" + hostPart.lowercased()
        if let port {
            guard (1...5).contains(port.utf8.count),
                port.utf8.allSatisfy({ $0 >= UInt8(ascii: "0") && $0 <= UInt8(ascii: "9") }),
                let number = Int(port), (1...65535).contains(number)
            else { return nil }
            origin += ":" + port
        }
        return origin
    }

    private static func isHostByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
            UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."):
            true
        default:
            false
        }
    }
}

/// Why a base URL was refused (ADR 0042 decision 4): a value that is not an
/// origin, or an app that boots outside development and testing without
/// setting `app.cumulus.baseURL`. The description names the setting and the
/// line to add.
public enum BaseURLError: Error, Equatable, CustomStringConvertible {
    /// `value` is not an http or https origin with an optional port.
    case notAnOrigin(value: String)

    /// `app.cumulus.baseURL` was never set, and `environment` is neither
    /// development nor testing. Thrown at boot, so the server does not start.
    case notSet(environment: String)

    public var description: String {
        switch self {
        case .notAnOrigin(let value):
            "\"\(value)\" is not a base URL: give an http or https origin with an optional port, "
                + "such as https://example.com or http://localhost:8080, with no path, query or fragment."
        case .notSet(let environment):
            "app.cumulus.baseURL is not set; the \(environment) environment needs it to build absolute URLs. "
                + "In configure, before app.cumulus.routes(_:), add: "
                + "if let url = Environment.get(\"APP_URL\") { app.cumulus.baseURL = try BaseURL(url) } "
                + "and set APP_URL to the origin the app is served at, such as https://example.com."
        }
    }
}

extension Application.Cumulus {
    /// The origin absolute URLs are built from when there is no request:
    /// mail links, and anything else a job writes (ADR 0042 decision 4).
    ///
    /// Rails analogue: `default_url_options`. Defaults to
    /// `http://localhost:8080` (Vapor's default) in development and testing.
    /// In every other environment an app that calls ``routes(_:)`` and never
    /// sets this refuses to boot with ``BaseURLError/notSet(environment:)``,
    /// except `App assets build`. The framework does not read the
    /// environment; `configure.swift` does:
    ///
    /// ```swift
    /// if let url = Environment.get("APP_URL") { app.cumulus.baseURL = try BaseURL(url) }
    /// ```
    public var baseURL: BaseURL {
        get { application.storage[BaseURLKey.self] ?? BaseURL.developmentDefault }
        nonmutating set { application.storage[BaseURLKey.self] = newValue }
    }

    /// Installs ``BaseURLBootHandler`` once per application. Called by
    /// ``routes(_:)``, the one call every app makes.
    func installBaseURLBootHandler() {
        guard application.storage[BaseURLBootHandlerInstalledKey.self] != true else { return }
        application.storage[BaseURLBootHandlerInstalledKey.self] = true
        application.lifecycle.use(BaseURLBootHandler())
    }

    /// Whether the app set ``baseURL`` itself.
    var baseURLIsSet: Bool {
        application.storage[BaseURLKey.self] != nil
    }
}

extension BaseURL {
    /// What ``Application/Cumulus/baseURL`` reads before the app sets it.
    static let developmentDefault = BaseURL(trustedOrigin: "http://localhost:8080")

    private init(trustedOrigin: String) {
        self.origin = trustedOrigin
    }
}

/// Refuses to boot outside development and testing when the app never set
/// `app.cumulus.baseURL` (ADR 0042 decision 4), so no mail goes out with a
/// localhost link. `App assets build` is exempt, as for the manifest
/// (``AssetBootHandler``).
///
/// Only the sync `didBoot` is implemented: the async default forwards to it,
/// and `VaporTesting`'s `app.testing()` calls only the sync path.
struct BaseURLBootHandler: LifecycleHandler {
    func didBoot(_ application: Application) throws {
        let environment = application.environment
        guard environment != .development, environment != .testing,
            !AssetBootHandler.isAssetsCommand(environment.arguments),
            !application.cumulus.baseURLIsSet
        else { return }
        throw BaseURLError.notSet(environment: environment.name)
    }
}

private struct BaseURLKey: StorageKey {
    typealias Value = BaseURL
}

private struct BaseURLBootHandlerInstalledKey: StorageKey {
    typealias Value = Bool
}
