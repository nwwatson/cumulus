import Foundation
import Testing

@testable import CumulusView

/// `SafeHTML` persists as the markup string alone (ADR 0013, #102).
@Suite("SafeHTML Codable")
struct SafeHTMLTests {
    @Test func encodesAsABareString() throws {
        let data = try JSONEncoder().encode([SafeHTML(trusted: "<em>x</em>")])
        #expect(String(decoding: data, as: UTF8.self) == #"["<em>x<\/em>"]"#)
    }

    @Test func decodesAsTrusted() throws {
        let html = SafeHTML(trusted: "<em>x</em>")
        let decoded = try JSONDecoder().decode(SafeHTML.self, from: JSONEncoder().encode(html))
        #expect(decoded == html)
    }
}
