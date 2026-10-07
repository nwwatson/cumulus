import Testing

@testable import CumulusAssets

/// FNV-1a 64 test vectors (ADR 0011 decision 2): pinned so a digest — and
/// so every served asset URL — is the same on every platform and release.
@Suite("AssetDigest")
struct AssetDigestTests {
    @Test("FNV-1a 64 published vectors")
    func publishedVectors() {
        #expect(AssetDigest.fingerprint([]) == "cbf29ce484222325")
        #expect(AssetDigest.fingerprint(Array("a".utf8)) == "af63dc4c8601ec8c")
        #expect(AssetDigest.fingerprint(Array("foobar".utf8)) == "85944171f73967e8")
    }

    @Test("a hash with a leading zero nibble keeps all 16 characters")
    func leadingZeroIsPadded() {
        // FNV-1a 64 of "10" is 0x07f89207b4ba08a4.
        #expect(AssetDigest.fingerprint(Array("10".utf8)) == "07f89207b4ba08a4")
    }

    @Test("every fingerprint is 16 lowercase hex characters")
    func everyFingerprintIsSixteenHexCharacters() {
        let hex = Set("0123456789abcdef")
        for i in 0..<256 {
            let digest = AssetDigest.fingerprint(Array("\(i)".utf8))
            #expect(digest.count == 16)
            #expect(digest.allSatisfy { hex.contains($0) })
        }
    }

    @Test("fingerprintedName inserts the digest before the extension")
    func fingerprintedNameInsertsTheDigest() {
        let contents = Array("a".utf8)
        let digest = "af63dc4c8601ec8c"
        #expect(AssetDigest.fingerprintedName(for: "app.css", contents: contents) == "app-\(digest).css")
        #expect(AssetDigest.fingerprintedName(for: "README", contents: contents) == "README-\(digest)")
        #expect(
            AssetDigest.fingerprintedName(for: "controllers/toc_controller.js", contents: contents)
                == "controllers/toc_controller-\(digest).js")
        #expect(AssetDigest.fingerprintedName(for: "a.b/c", contents: contents) == "a.b/c-\(digest)")
        #expect(
            AssetDigest.fingerprintedName(for: "turbo.min.js", contents: contents) == "turbo.min-\(digest).js"
        )
    }
}
