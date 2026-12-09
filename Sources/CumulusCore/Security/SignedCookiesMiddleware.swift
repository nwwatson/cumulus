import CumulusView
import Foundation
import Vapor

/// Writes the request's signed cookies and flash onto its response.
///
/// `app.cumulus.secrets.configure()` installs it at `.beginning`, outside
/// Vapor's `ErrorMiddleware`, so the response it sees is the final one: a
/// thrown redirect keeps its cookies (ADR 0029 decision 2). Each cookie is
/// appended as its own `Set-Cookie` header, so cookies the app set itself
/// are left alone.
struct SignedCookiesMiddleware: AsyncMiddleware {
    func respond(to request: Request, chainingTo next: any AsyncResponder) async throws -> Response {
        let response = try await next.respond(to: request)
        guard case .ready(let key, let secure, _) = request.application.cumulus.secrets.state else {
            return response
        }
        var pending = request.pendingCookies
        let flash = request.flash
        if flash != FlashMessages() {
            pending[FlashCookie.name] = .set(FlashCookie.encode(flash), expires: nil)
        } else if request.flashConsumed,
            request.cookies[SignedCookies.wireName(FlashCookie.name, secure: secure)] != nil
        {
            pending[FlashCookie.name] = .delete
        }
        for (name, cookie) in pending.sorted(by: { $0.key < $1.key }) {
            let wireName = SignedCookies.wireName(name, secure: secure)
            let value =
                switch cookie {
                case .set(let string, let expires):
                    HTTPCookies.Value(
                        string: SignedCookies.sign(string, wireName: wireName, key: key), expires: expires,
                        maxAge: nil, domain: nil, path: "/", isSecure: secure, isHTTPOnly: true,
                        sameSite: .lax)
                case .delete:
                    HTTPCookies.Value(
                        string: "", expires: Date(timeIntervalSince1970: 0), maxAge: 0, domain: nil,
                        path: "/",
                        isSecure: secure, isHTTPOnly: true, sameSite: .lax)
                }
            response.headers.add(name: .setCookie, value: value.serialize(name: wireName))
        }
        return response
    }
}
