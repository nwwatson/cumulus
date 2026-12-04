import Testing

@testable import CumulusCore

/// `SecureToken.urlSafe(bytes:)` (ADR 0029 decision 4). That the bytes come
/// from a CSPRNG is a fact of the code (`SystemRandomNumberGenerator`), not
/// something a test can show.
@Suite("SecureToken")
struct SecureTokenTests {
    @Test("32 bytes give 43 base64url characters")
    func thirtyTwoBytesGiveFortyThreeCharacters() {
        #expect(SecureToken.urlSafe(bytes: 32).count == 43)
    }

    @Test(
        "the length is base64 with no padding",
        arguments: [(1, 2), (2, 3), (3, 4), (16, 22)])
    func theLengthHasNoPadding(bytes: Int, characters: Int) {
        #expect(SecureToken.urlSafe(bytes: bytes).count == characters)
    }

    @Test("only A-Z, a-z, 0-9, - and _ appear")
    func onlyURLSafeCharactersAppear() {
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        for _ in 0..<200 {
            let token = SecureToken.urlSafe(bytes: 32)
            #expect(token.allSatisfy { allowed.contains($0) }, "\(token)")
        }
    }

    @Test("1,000 tokens are distinct")
    func tokensAreDistinct() {
        let tokens = (0..<1_000).map { _ in SecureToken.urlSafe(bytes: 32) }
        #expect(Set(tokens).count == 1_000)
    }

    @Test("base64url round-trips and refuses junk")
    func base64URLRoundTrips() {
        for count in 0..<40 {
            let bytes = (0..<count).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 250) }
            #expect(Base64URL.decode(Base64URL.encode(bytes)) == bytes)
        }
        #expect(Base64URL.decode("a+b/") == nil)
        #expect(Base64URL.decode("ab==") == nil)
        #expect(Base64URL.decode("a") == nil)
        #expect(Base64URL.decode("a b") == nil)
    }
}
