import CumulusData
import Foundation
import Vapor

/// A bearer token for the fixture's JSON API (#439, ADR 0070 decision 5):
/// the Prose `ApiToken` cut to what the auth filter reads. Only the
/// SHA-256 digest of the raw token is stored; the raw token is the test's.
/// Rails analogue: Prose's `ApiToken` with `has_secure_token`-style
/// digests.
@Model("api_tokens")
struct ApiToken: Equatable {
    var id: ObjectID
    var name: String
    var tokenDigest: String
    var revokedAt: Date?

    /// `tokenDigest_1`, unique: the filter finds a token by an indexed
    /// equality match, never by comparing in Swift.
    static var indexes: [Index<ApiToken>] { [Index(\.tokenDigest, unique: true)] }

    /// Tokens that have not been revoked.
    static var active: Query<ApiToken> { ApiToken.where(\.revokedAt == nil) }

    /// `token`'s SHA-256 as lowercase hex, what `tokenDigest` stores.
    static func digest(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).hex
    }
}
