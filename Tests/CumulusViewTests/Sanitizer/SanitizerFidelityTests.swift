import Foundation
import Testing

@testable import CumulusView

/// What real rich text keeps and loses: Lexxy 0.9.32 output, Prose's
/// YouTube partial and X oEmbed HTML, against goldens in `Fixtures/fidelity/`
/// (see its README). Every case runs under `SanitizerFixtures.post` (ADR
/// 0075's preset with attachment kinds); the cases without an attachment
/// also run under `HTMLSanitizer(embeds: [youTube])` and give the same golden.
/// The comment preset's golden, swift-markdown output, is in
/// `Fixtures/comment-fidelity/`.
@Suite("HTMLSanitizer fidelity goldens")
struct SanitizerFidelityTests {
    /// The cases with no attachment element: the same golden with or
    /// without attachment kinds.
    static let casesWithoutAttachments = [
        "headings", "lists", "code-block", "figure", "links", "inline-formatting", "table", "youtube",
        "x-oembed",
    ]

    /// Lexxy 0.9.32's attachment shapes (ADR 0075).
    static let attachmentCases = [
        "lexxy-image", "lexxy-gallery", "lexxy-remote-image", "lexxy-x-embed", "lexxy-youtube-embed",
    ]

    static let cases = casesWithoutAttachments + attachmentCases

    @Test("every fixture directory is a case")
    func caseCount() throws {
        let directories = try FileManager.default.contentsOfDirectory(
            at: SanitizerFixtures.url("fidelity"), includingPropertiesForKeys: [.isDirectoryKey]
        )
        .filter { try $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true }
        .map(\.lastPathComponent)
        #expect(Set(directories) == Set(Self.cases))
        #expect(Self.cases.count == 14)
    }

    @Test("input sanitizes to expected under post, and expected is a fixed point", arguments: cases)
    func golden(_ name: String) throws {
        let input = try SanitizerFixtures.text("fidelity/\(name)/input.html")
        let expected = try SanitizerFixtures.text("fidelity/\(name)/expected.html")
        let post = SanitizerFixtures.post
        expectSanitized(input, expected, with: post)
        expectSanitized(expected, expected, with: post)
        #expect(post.removals(in: expected).isEmpty)
        #expect(
            CanonicalGrammarChecker.violations(in: expected, grammar: SanitizerFixtures.postGrammar) == [])
    }

    @Test(
        "without attachment kinds the cases with no attachment give the same golden",
        arguments: casesWithoutAttachments)
    func goldenWithoutAttachments(_ name: String) throws {
        let input = try SanitizerFixtures.text("fidelity/\(name)/input.html")
        let expected = try SanitizerFixtures.text("fidelity/\(name)/expected.html")
        expectSanitized(input, expected, embeds: [SanitizerFixtures.youTube])
        expectSanitized(expected, expected, embeds: [SanitizerFixtures.youTube])
        #expect(HTMLSanitizer(embeds: [SanitizerFixtures.youTube]).removals(in: expected).isEmpty)
    }

    /// ADR 0075 decision 6 and T7: the oEmbed HTML is cleaned with
    /// `HTMLSanitizer()`, the preset draft 25 uses.
    @Test("the X oEmbed golden holds under HTMLSanitizer(), dropping data-conversation, dir and the script")
    func xOEmbedUnderPlainRichText() throws {
        let input = try SanitizerFixtures.text("fidelity/x-oembed/input.html")
        let expected = try SanitizerFixtures.text("fidelity/x-oembed/expected.html")
        expectSanitized(input, expected)
        expectSanitized(expected, expected)
        #expect(
            HTMLSanitizer().removals(in: input) == [
                HTMLSanitizer.Removal(kind: .attribute(element: "div", name: "data-controller")),
                HTMLSanitizer.Removal(kind: .attribute(element: "blockquote", name: "data-conversation")),
                HTMLSanitizer.Removal(kind: .attribute(element: "p", name: "dir")),
                HTMLSanitizer.Removal(kind: .element("script")),
            ])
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
