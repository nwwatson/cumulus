import Foundation
import Vapor

extension Request {
    /// The request's signed cookies: read what the browser sent, and set or
    /// delete cookies on the response.
    ///
    /// Rails analogue: `cookies.signed`. ADR 0029 decisions 1 and 6.
    ///
    /// ```swift
    /// req.signedCookies.set("session_token", session.token, expires: session.expiresAt)
    /// let token = req.signedCookies["session_token"]   // String?
    /// req.signedCookies.delete("session_token")
    /// ```
    public var signedCookies: SignedCookies {
        SignedCookies(request: self)
    }
}

/// Cookies signed with HMAC-SHA256 under the key from
/// `app.cumulus.secrets.configure()`.
///
/// Rails analogue: `cookies.signed`. Signed, not encrypted: the browser can
/// read the value, but a changed value, a changed signature, or a value
/// moved to a cookie with another name reads as `nil`. The signature covers
/// `name=value` with the name as sent.
///
/// Every cookie is `HttpOnly`, `SameSite=Lax` and `Path=/`, with no
/// `Domain`. Outside development and testing it is also `Secure`, and its
/// name gains the `__Host-` prefix on the wire; code always uses the short
/// name, and there is no fallback to it when reading.
///
/// The names `flash` and `form_token` are taken: `req.flash` stores its
/// messages in one, and `StartFormToken` the form token in the other. No
/// cookie's name may begin with `authenticity_token`, because Turbo finds
/// its token cookie by that prefix (ADR 0028 decision 4).
///
/// When `configure()` was not called, reads are `nil`, and `set` and
/// `delete` log an error and send nothing.
public struct SignedCookies: Sendable {
    let request: Request

    /// The value of the signed cookie `name`, or `nil` when it is missing or
    /// its signature does not verify. A `set` or `delete` earlier in this
    /// request answers first: the value set, or `nil` after a delete.
    public subscript(name: String) -> String? {
        switch request.pendingCookies[name] {
        case .set(let value, _): value
        case .delete: nil
        case nil: incoming(name)
        }
    }

    /// Sets the signed cookie `name` to `value` on this request's response.
    /// With no `expires`, the cookie ends with the browser session. The last
    /// `set` or `delete` of a name in a request wins.
    public func set(_ name: String, _ value: String, expires: Date? = nil) {
        record(.set(value, expires: expires), for: name)
    }

    /// Deletes the cookie `name` on this request's response.
    public func delete(_ name: String) {
        record(.delete, for: name)
    }

    /// The verified value of `name` as the browser sent it, ignoring this
    /// request's writes.
    func incoming(_ name: String) -> String? {
        guard case .ready(let key, let secure, _) = request.application.cumulus.secrets.state else {
            return nil
        }
        let wireName = Self.wireName(name, secure: secure)
        guard let raw = request.cookies[wireName]?.string else { return nil }
        return Self.verify(raw, wireName: wireName, key: key)
    }

    private func record(_ cookie: PendingCookie, for name: String) {
        guard case .ready = request.application.cumulus.secrets.state else {
            request.logger.error(
                "signed cookie \"\(name)\" was not sent: call try app.cumulus.secrets.configure() in configure"
            )
            return
        }
        request.pendingCookies[name] = cookie
    }

    /// The name on the wire: `__Host-<name>` where `Secure` is on.
    static func wireName(_ name: String, secure: Bool) -> String {
        secure ? "__Host-" + name : name
    }

    /// `base64url(value) + "." + base64url(HMAC-SHA256(wireName=value))`.
    static func sign(_ value: String, wireName: String, key: SymmetricKey) -> String {
        let mac = HMAC<SHA256>.authenticationCode(for: Data("\(wireName)=\(value)".utf8), using: key)
        return Base64URL.encode(value.utf8) + "." + Base64URL.encode(mac)
    }

    /// The value `raw` signs for `wireName`, or `nil` for anything that does
    /// not verify. The MAC comparison is swift-crypto's constant-time one;
    /// never compare MAC bytes with `==`.
    static func verify(_ raw: String, wireName: String, key: SymmetricKey) -> String? {
        guard let dot = raw.lastIndex(of: "."),
            let valueBytes = Base64URL.decode(raw[..<dot]),
            let mac = Base64URL.decode(raw[raw.index(after: dot)...]),
            HMAC<SHA256>.isValidAuthenticationCode(
                mac, authenticating: Data("\(wireName)=".utf8) + valueBytes, using: key)
        else { return nil }
        return String(validating: valueBytes, as: UTF8.self)
    }
}

/// A cookie write waiting for the response.
enum PendingCookie: Sendable, Equatable {
    case set(String, expires: Date?)
    case delete
}

extension Request {
    /// This request's signed-cookie writes, keyed by short name.
    var pendingCookies: [String: PendingCookie] {
        get { storage[PendingCookiesKey.self] ?? [:] }
        set { storage[PendingCookiesKey.self] = newValue }
    }
}

private struct PendingCookiesKey: StorageKey {
    typealias Value = [String: PendingCookie]
}
