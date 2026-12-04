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

    @Test("base64url refuses text that is not the canonical encoding of its bytes")
    func base64URLRefusesNonCanonicalText() {
        #expect(Base64URL.decode("YQ") == [97])
        #expect(Base64URL.decode("YR") == nil)
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
        for (count, expectedAliases) in [(1, 15), (2, 3), (4, 15), (5, 3), (32, 3)] {
            let text = Base64URL.encode((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 250) })
            // The final character's low `unused` bits belong to no byte; a
            // variant that differs from the genuine one only there is an
            // alias, spelling the same bytes.
            let unused = count % 3 == 1 ? 4 : 2
            let genuine = alphabet.firstIndex(of: text.last!)!
            var aliases = 0
            for variant in finalCharacterVariants(of: text[...]) {
                // Refused, or the canonical spelling of other bytes.
                #expect(
                    Base64URL.decode(variant).map(Base64URL.encode) ?? variant == variant,
                    "\(count) bytes: \(variant)")
                if alphabet.firstIndex(of: variant.last!)! >> unused == genuine >> unused {
                    aliases += 1
                    #expect(Base64URL.decode(variant) == nil, "\(count) bytes, alias: \(variant)")
                }
            }
            #expect(aliases == expectedAliases, "\(count) bytes")
        }
        // With no unused bits every final character is canonical, so a
        // decode that refused everything would fail here.
        for count in [3, 6] {
            let text = Base64URL.encode((0..<count).map { UInt8(truncatingIfNeeded: $0 &* 37 &+ 250) })
            let variants = finalCharacterVariants(of: text[...])
            #expect(variants.count == 63)
            for variant in variants + [text] {
                #expect(Base64URL.decode(variant) != nil, "\(count) bytes: \(variant)")
            }
        }
    }
}
