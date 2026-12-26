import Foundation
import Testing

@testable import GuidesSite

/// Each case writes a small `guides/` directory and reads it back.
@Suite struct SiteTests {
    private func withGuide<T>(
        _ markdown: String, samples: [String: String] = [:], _ body: (URL) throws -> T
    ) throws -> T {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var files = ["source/my-guide.md": markdown, "assets/guides.css": "body {}"]
        for (name, text) in samples { files["Samples/MyGuide/\(name)"] = text }
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return try body(root)
    }

    private let region =
        "import Foundation\n// guide:begin a\n    let x = \"<b>\"\n    // y\n// guide:end a\n"

    @Test func aRegionIsShownHighlightedWithoutItsIndentation() throws {
        let markdown = "# T\n\n@Sample(file: \"A.swift\", region: \"a\")\n"
        let html = try withGuide(markdown, samples: ["A.swift": region]) { root in
            try Site(root: root).guides[0].body.value
        }
        #expect(html.contains("<code><span class=\"k\">let</span> x = "))
        #expect(html.contains("&lt;b&gt;"))
        #expect(!html.contains("guide:begin"))
        #expect(!html.contains("Foundation"))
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
        ("# T\n\n```swift\nlet x = 1\n```\n", 3, "not compiled"),
        ("# T\n\n@Sample(file: \"No.swift\")\n", 3, "no sample file"),
        ("# T\n\n@Sample(file: \"A.swift\", region: \"b\")\n", 3, "has 0 `guide:begin b` lines"),
        ("# T\n\n@Sample(file: \"../A.swift\")\n", 3, "leaves Samples/MyGuide"),
        ("# T\n\n@Model is a macro.\n", 3, "unknown directive @Model"),
        ("# T\n\n<b>raw</b>\n", 3, "no rule for"),
        ("Text only.\n", 1, "starts with one # heading"),
    ])
    func aFaultNamesTheGuideAndLine(markdown: String, line: Int, message: String) throws {
        try withGuide(markdown, samples: ["A.swift": region]) { root in
            let error = try #require(throws: GuideErrors.self) { try Site(root: root) }
            #expect(error.errors.first?.file == "source/my-guide.md")
            #expect(error.errors.first?.line == line)
            #expect(error.errors.first?.message.contains(message) == true)
        }
    }

    @Test func aCompilerErrorIsTracedToTheGuideThatShowsIt() throws {
        let markdown =
            "# T\n\n@Sample(file: \"A.swift\", region: \"a\")\n\n@Sample(file: \"views/a/b.html\")\n"
        let log = """
            /x/guides/Samples/MyGuide/A.swift:3:9: error: shown
            /x/guides/Samples/MyGuide/A.swift:1:1: error: not shown
            a.b.html:1:4: error: a template
            """
        let samples = ["A.swift": region, "views/a/b.html": "<p>{ a }</p>\n"]
        let notes = try withGuide(markdown, samples: samples) { root in
            try Site(root: root).guidesShowing(errorsIn: log)
        }
        #expect(
            notes == [
                "source/my-guide.md:3 shows Samples/MyGuide/A.swift:3",
                "source/my-guide.md:5 shows Samples/MyGuide/views/a/b.html:1",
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
