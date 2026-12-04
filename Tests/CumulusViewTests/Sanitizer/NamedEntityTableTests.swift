import Foundation
import Testing

@testable import CumulusView

/// The generated `HTMLNamedEntities` table equals the vendored WHATWG JSON.
@Suite("HTMLSanitizer named entity table")
struct NamedEntityTableTests {
    struct Entry: Decodable {
        let codepoints: [UInt32]
    }

    static func vendored() throws -> [String: Entry] {
        try JSONDecoder().decode(
            [String: Entry].self, from: SanitizerFixtures.data("whatwg/entities.json"))
    }

    @Test("the vendored table has the 2,231 entries the spec lists")
    func vendoredCount() throws {
        #expect(try Self.vendored().count == 2_231)
    }

    @Test("every vendored entry is in the generated table with the same code points")
    func everyEntryMatches() throws {
        let vendored = try Self.vendored()
        #expect(HTMLNamedEntities.table.count == vendored.count)
        for (key, entry) in vendored {
            let name = Array(key.utf8.dropFirst())  // drop the "&"
            var expected: [UInt8] = []
            for point in entry.codepoints {
                HTMLCharacterReferences.appendUTF8(point, to: &expected)
            }
            #expect(HTMLNamedEntities.table[name] == expected, "\(key)")
        }
    }

    @Test("names without a semicolon are kept apart from names with one")
    func legacyNames() {
        #expect(HTMLNamedEntities.legacy.count == 106)
        #expect(HTMLNamedEntities.legacy[Array("amp".utf8)] == Array("&".utf8))
        #expect(HTMLNamedEntities.legacy[Array("amp;".utf8)] == nil)
        #expect(HTMLNamedEntities.table[Array("notin;".utf8)] == Array("\u{2209}".utf8))
        #expect(HTMLNamedEntities.table[Array("notin".utf8)] == nil)
        #expect(HTMLNamedEntities.longestLegacyName == 6)
        #expect(HTMLNamedEntities.longestName == 32)
    }
}
