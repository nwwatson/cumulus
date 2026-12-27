import Foundation
import Testing

@testable import GuidesSite

/// Each case writes a small `guides/` directory and reads it back.
@Suite struct SiteTests {
    private func withGuide<T>(
        _ markdown: String, _ body: (URL) throws -> T
    ) throws -> T {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let files = ["source/my-guide.md": markdown, "assets/guides.css": "body {}"]
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return try body(root)
    }

    /// Line 3 opens the first block; the second adds to the same file.
    private let twoBlocks = """
        # T

        ```swift A.swift
        # import Foundation
        #
        # struct A {
            let x = "<b>"
        ```

        Then:

        ```swift A.swift
            let y = 1
        # }
        ```

        ```html views/a/b.html
        <p>{ a }</p>
        ```

        """

    @Test func aBlockIsShownHighlightedWithoutItsHiddenLinesOrIndentation() throws {
        let html = try withGuide(twoBlocks) { root in try Site(root: root).guides[0].body.value }
        #expect(html.contains("<code><span class=\"k\">let</span> x = "))
        #expect(html.contains("&lt;b&gt;"))
        #expect(html.contains("<code><span class=\"k\">let</span> y = "))
        #expect(!html.contains("Foundation"))
        #expect(!html.contains("struct"))
    }

    @Test func blocksThatNameOneFileAreJoinedAndStaleFilesRemoved() throws {
        try withGuide(twoBlocks) { root in
            let samples = root.appendingPathComponent("Samples/MyGuide")
            #expect(try Site(root: root).extract() == ["MyGuide"])
            let source = try String(contentsOf: samples.appendingPathComponent("A.swift"), encoding: .utf8)
            #expect(source == "import Foundation\n\nstruct A {\n    let x = \"<b>\"\n    let y = 1\n}\n")

            try "# T\n".write(
                to: root.appendingPathComponent("source/my-guide.md"), atomically: true, encoding: .utf8)
            #expect(try Site(root: root).extract() == [])
            #expect(!FileManager.default.fileExists(atPath: samples.appendingPathComponent("A.swift").path))
        }
    }

    @Test func theSitesPagesLinkRelatively() throws {
        try withGuide("# My guide\n\n## First part\n\nText.\n") { root in
            let output = root.appendingPathComponent("out")
            try Site(root: root).write(to: output)
            let page = try String(contentsOf: output.appendingPathComponent("my-guide.html"), encoding: .utf8)
            let index = try String(contentsOf: output.appendingPathComponent("index.html"), encoding: .utf8)
            #expect(page.contains("<a href=\"#first-part\">First part</a>"))
            #expect(page.contains("<h2 id=\"first-part\">"))
            #expect(index.contains("<a href=\"my-guide.html\">My guide</a>"))
            #expect(!(page + index).contains("=\"/"))
        }
    }

    @Test(arguments: [
        ("# T\n\n```swift\nlet x = 1\n```\n", 3, "names the file it compiles into"),
        ("# T\n\n```swift a.html\nlet x = 1\n```\n", 3, "is not a .swift file"),
        ("# T\n\n```swift ../A.swift\nlet x = 1\n```\n", 3, "is not a path inside"),
        ("# T\n\n<b>raw</b>\n", 3, "no rule for"),
        ("Text only.\n", 1, "starts with one # heading"),
    ])
    func aFaultNamesTheGuideAndLine(markdown: String, line: Int, message: String) throws {
        try withGuide(markdown) { root in
            let error = try #require(throws: GuideErrors.self) { try Site(root: root) }
            #expect(error.errors.first?.file == "source/my-guide.md")
            #expect(error.errors.first?.line == line)
            #expect(error.errors.first?.message.contains(message) == true)
        }
    }

    @Test func aCompilerErrorIsGivenAtItsLineInTheGuide() throws {
        let log = """
            /x/guides/Samples/MyGuide/A.swift:5:9: \u{1B}[1;31merror: \u{1B}[0;0msecond block
            error: /x/guides/Samples/MyGuide/A.swift:1:8 hidden line
            /x/guides/Samples/Other/A.swift:1:8: error: another guide
            a.b.html:1:4: error: a template
            """
        let errors = try withGuide(twoBlocks) { root in try Site(root: root).guideErrors(in: log) }
        #expect(
            errors == [
                "source/my-guide.md:13:9: error: second block",
                "source/my-guide.md:4:10: error: hidden line",
                "source/my-guide.md:18:4: error: a template",
            ])
    }

    @Test func templateHighlightingKeepsTheSource() {
        let source = "@template(a: String)\n<p class=\"x\">{ a }</p>\n@if a.isEmpty {\n  <!-- none -->\n}\n"
        let spans = Highlighter.template(source, path: "a.html")
        #expect(spans.map(\.text).joined() == source)
        #expect(spans.contains(Highlighter.Span("{ a }", "e")))
        #expect(spans.contains(Highlighter.Span("<!-- none -->", "c")))
    }
}
