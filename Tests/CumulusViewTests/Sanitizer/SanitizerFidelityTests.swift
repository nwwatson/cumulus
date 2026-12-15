import Foundation
import Testing

@testable import CumulusView

/// What real rich text keeps and loses: Lexxy 0.9.32 output and Prose's
/// YouTube partial, against goldens in `Fixtures/fidelity/` (see its README).
/// The comment preset's golden, swift-markdown output, is in
/// `Fixtures/comment-fidelity/`.
@Suite("HTMLSanitizer fidelity goldens")
struct SanitizerFidelityTests {
    static let cases = [
        "headings", "lists", "code-block", "figure", "links", "inline-formatting", "table", "youtube",
    ]

    @Test("every fixture directory is a case")
    func caseCount() throws {
        let directories = try FileManager.default.contentsOfDirectory(
            at: SanitizerFixtures.url("fidelity"), includingPropertiesForKeys: [.isDirectoryKey]
        )
        .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
        .map(\.lastPathComponent)
        #expect(Set(directories) == Set(Self.cases))
        #expect(Self.cases.count == 8)
    }

    @Test("input sanitizes to expected, and expected is a fixed point", arguments: cases)
    func golden(_ name: String) throws {
        let input = try SanitizerFixtures.text("fidelity/\(name)/input.html")
        let expected = try SanitizerFixtures.text("fidelity/\(name)/expected.html")
        expectSanitized(input, expected, embeds: [SanitizerFixtures.youTube])
        expectSanitized(expected, expected, embeds: [SanitizerFixtures.youTube])
        #expect(HTMLSanitizer(embeds: [SanitizerFixtures.youTube]).removals(in: expected).isEmpty)
    }

    @Test("the YouTube partial keeps its iframe with the embed and no removals")
    func youTubeKept() throws {
        let input = try SanitizerFixtures.text("fidelity/youtube/input.html")
        let sanitizer = HTMLSanitizer(embeds: [SanitizerFixtures.youTube])
        #expect(sanitizer.removals(in: input).isEmpty)
        #expect(
            sanitizer.sanitize(input).value.contains(
                "<iframe src=\"https://www.youtube.com/embed/dQw4w9WgXcQ\""))
    }

    @Test("without embeds the YouTube partial loses its iframe")
    func youTubeDropped() throws {
        let input = try SanitizerFixtures.text("fidelity/youtube/input.html")
        let expected = try SanitizerFixtures.text("fidelity/youtube/expected-no-embeds.html")
        expectSanitized(input, expected)
        expectSanitized(expected, expected)
        #expect(HTMLSanitizer().removals(in: input) == [HTMLSanitizer.Removal(kind: .element("iframe"))])
    }

    @Test("swift-markdown output sanitizes to its comment golden, and the golden is a fixed point")
    func commentMarkdownGolden() throws {
        let input = try SanitizerFixtures.text("comment-fidelity/swift-markdown/input.html")
        let expected = try SanitizerFixtures.text("comment-fidelity/swift-markdown/expected.html")
        let comment = HTMLSanitizer.comment
        expectSanitized(input, expected, with: comment)
        expectSanitized(expected, expected, with: comment)
        #expect(comment.removals(in: expected) == [])
        let removals = comment.removals(in: input).map(\.kind)
        for removal: HTMLSanitizer.Removal.Kind in [
            .element("img"), .element("table"), .element("aside"), .element("script"),
            .attribute(element: "code", name: "class"), .attribute(element: "a", name: "rel"),
            .attribute(element: "a", name: "target"),
        ] {
            #expect(removals.contains(removal), "\(removal)")
        }
    }
}
