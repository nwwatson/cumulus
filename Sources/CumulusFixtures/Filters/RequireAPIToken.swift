import CumulusCore
import CumulusData
import Vapor

/// Lets a request through only with `Authorization: Bearer <token>` naming
/// an active ``ApiToken``, and sets ``Current/apiTokenName`` (#439, ADR 0070
/// decision 5, its sample filter with Prose's two messages). Bearer auth is
/// app code: the framework only reads the header. Rails analogue: Prose's
/// `Api::TokenAuthenticatable#authenticate_api_token!`.
///
/// A session cookie, a `Basic` header or `?access_token=` is not a token:
/// each is the first 401.
struct RequireAPIToken: BeforeFilter {
    func before(_ req: Request) async throws {
        guard let raw = req.headers.bearerAuthorization?.token else {
            throw Abort(.unauthorized, reason: "Missing or invalid Authorization header")
        }
        guard
            let token = try await ApiToken.active.where(\.tokenDigest == ApiToken.digest(raw)).first(
                on: req.db)
        else { throw Abort(.unauthorized, reason: "Invalid API token") }
        Current.apiTokenName.value = token.name
    }
}
