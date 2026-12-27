import Foundation
import Testing

@testable import GuidesSite

/// Each case writes a small `guides/` directory and reads it back.
@Suite struct SiteTests {
    private func withGuide<T>(
        _ markdown: String, others: [String: String] = [:], _ body: (URL) throws -> T
    ) throws -> T {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var files = ["source/my-guide.md": markdown, "assets/guides.css": "body {}"]
        for (slug, text) in others { files["source/\(slug).md"] = text }
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        return try body(root)
    }

    /// A guide with every fixed part around `part`, which starts at line 17.
    private func guide(_ part: String, next: String = "Text.") -> String {
        """
        # My guide

        An introduction.

        After reading this guide, you will know:

        - one
        - two
        - three

        ## Before you start

        Text.

        ## First part

        \(part)

        ## What's next

        \(next)

        """
    }

    /// The first block opens at line 17 of the guide; the second adds to the
    /// same file.
    private let twoBlocks = """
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
        let html = try withGuide(guide(twoBlocks)) { root in try Site(root: root).guides[0].body.value }
        #expect(html.contains("<code><span class=\"k\">let</span> x = "))
        #expect(html.contains("&lt;b&gt;"))
        #expect(html.contains("<code><span class=\"k\">let</span> y = "))
        #expect(!html.contains("Foundation"))
        #expect(!html.contains("struct"))
    }

    @Test func blocksThatNameOneFileAreJoinedAndStaleFilesRemoved() throws {
        try withGuide(guide(twoBlocks)) { root in
            let samples = root.appendingPathComponent("Samples/MyGuide")
            #expect(try Site(root: root).extract() == ["MyGuide"])
            let source = try String(contentsOf: samples.appendingPathComponent("A.swift"), encoding: .utf8)
            #expect(source == "import Foundation\n\nstruct A {\n    let x = \"<b>\"\n    let y = 1\n}\n")

            try guide("Text.").write(
                to: root.appendingPathComponent("source/my-guide.md"), atomically: true, encoding: .utf8)
            #expect(try Site(root: root).extract() == [])
            #expect(!FileManager.default.fileExists(atPath: samples.appendingPathComponent("A.swift").path))
        }
    }

    @Test func theSitesPagesLinkRelatively() throws {
        try withGuide(guide("Text.")) { root in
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
        ("```swift\nlet x = 1\n```", 17, "names the file it compiles into"),
        ("```swift a.html\nlet x = 1\n```", 17, "is not a .swift file"),
        ("```swift ../A.swift\nlet x = 1\n```", 17, "is not a path inside"),
        ("<b>raw</b>", 17, "no rule for"),
        ("```swift A.swift fails:\nlet x = 1\n```", 17, "is followed by part of the error"),
        ("```swift A.swift fails: x\n# let x = 1\n```", 17, "shows its mistake"),
        ("```swift A.swift again\nlet x = 1\n```", 17, "an earlier ## section shows"),
        ("```diff\n-a\n+b\n```", 17, "names the file it changes"),
        ("```diff app/A.swift\n-a\n+b\n```", 17, "so it is compiled"),
        ("```diff A.yaml\n+b\n```", 17, "some of the file it changes"),
        ("> A quote.", 17, "a block quote is a box"),
        ("[a](writes.html)", 17, "is not a web address"),
        ("[a](writes.md)", 17, "there is no guide writes.md"),
        ("[a](#nowhere)", 17, "has no section #nowhere"),
    ])
    func aFaultNamesTheGuideAndLine(part: String, line: Int, message: String) throws {
        try withGuide(guide(part)) { root in
            let error = try #require(throws: GuideErrors.self) { try Site(root: root) }
            #expect(error.errors.first?.file == "source/my-guide.md")
            #expect(error.errors.first?.line == line)
            #expect(error.errors.first?.message.contains(message) == true)
        }
    }

    @Test(arguments: [
        ("# My guide", "Text.", 1, "starts with one # heading"),
        ("An introduction.\n\n", "", 3, "an introduction comes before"),
        ("After reading this guide, you will know:", "Points:", 1, "is followed by \"After reading"),
        ("- three\n", "", 5, "a list of three to five points"),
        ("## Before you start", "## Setup", 11, "the first section is"),
        ("## What's next", "## The end", 19, "the last section is"),
        ("## First part\n\nText.\n\n", "", 1, "sections of its own"),
        ("## First part\n\nText.", "## First part", 15, "this section is empty"),
    ])
    func aMissingPartIsRefused(part: String, replacement: String, line: Int, message: String) throws {
        let markdown = guide("Text.")
        try #require(markdown.contains(part))
        try withGuide(markdown.replacing(part, with: replacement)) { root in
            let error = try #require(throws: GuideErrors.self) { try Site(root: root) }
            #expect(error.errors.contains { $0.line == line && $0.message.contains(message) }, "\(error)")
        }
    }

    @Test func whatsNextNamesTwoOrThreeGuides() throws {
        let both = "[A](a.md) and [B](b.md#first-part)"
        let others = ["a": guide("Text.", next: "[M](my-guide.md) [B](b.md)")]
        let b = guide("Text.", next: "[M](my-guide.md) [A](a.md)")
        try withGuide(guide("Text.", next: both), others: others.merging(["b": b]) { $1 }) { root in
            let site = try Site(root: root)
            let page = try #require(site.guides.first { $0.slug == "my-guide" }).body.value
            #expect(page.contains("<a href=\"b.html#first-part\">"))
        }
        try withGuide(guide("Text.", next: "[A](a.md)"), others: others.merging(["b": b]) { $1 }) { root in
            let error = try #require(throws: GuideErrors.self) { try Site(root: root) }
            #expect(
                error.description
                    == "source/my-guide.md:19: error: \"What's next\" links to two or three guides, not 1")
        }
    }

    @Test func aBoxIsNamedByItsLabel() throws {
        let part = "> **Coming from Rails:** a\n\n> **Warning:** b"
        let html = try withGuide(guide(part)) { root in try Site(root: root).guides[0].body.value }
        #expect(html.contains("<aside class=\"box rails\"><p><strong>Coming from Rails:</strong> a</p>"))
        #expect(html.contains("<aside class=\"box warning\">"))
    }

    /// Runs swiftc on code that needs no package, so no build products.
    @Test func aBlockThatIsMeantToFailMustFailWithItsError() throws {
        let part = """
            ```swift A.swift
            let a = 1
            ```

            ```swift B.swift fails: cannot convert value of type 'Int' to specified type 'String'
            let b: String = a
            ```

            ```swift B.swift fails: cannot convert
            let b: Int = a
            ```

            ```swift B.swift fails: cannot convert
            let b = missing
            ```
            """
        try withGuide(guide(part)) { root in
            let site = try Site(root: root)
            let html = site.guides[0].body.value
            #expect(html.contains("B.swift <strong>Does not compile</strong>"))
            #expect(html.contains("<code>error: cannot convert</code>"))
            #expect(site.guides[0].samples.map(\.path) == ["Samples/MyGuide/A.swift"])
            let error = try #require(throws: GuideErrors.self) { try site.checkFailing(bin: root) }
            #expect(
                error.description == """
                    source/my-guide.md:25: error: this block is meant to fail, and it compiles
                    source/my-guide.md:29: error: this block is meant to fail with "cannot convert", but it \
                    gives: cannot find 'missing' in scope
                    """)
        }
    }

    /// `A.swift` starts over in the second part, where `B.swift` first needs
    /// its new version.
    private func startingOver(first: String) -> String {
        guide(
            """
            ```swift A.swift
            \(first)
            ```

            ## Second part

            ```swift A.swift again
            let a = "two"
            ```

            ```swift B.swift
            let b: String = a
            ```
            """)
    }

    @Test func aFileStartsOverInALaterSection() throws {
        try withGuide(startingOver(first: "let a = 1")) { root in
            let site = try Site(root: root)
            let html = site.guides[0].body.value
            #expect(html.contains("a = <span class=\"n\">1</span>") || html.contains("a = 1"))
            #expect(html.contains("two"))
            #expect(try site.extract() == ["MyGuide"])
            let file = root.appendingPathComponent("Samples/MyGuide/A.swift")
            #expect(try String(contentsOf: file, encoding: .utf8) == "let a = \"two\"\n")
            #expect(try site.checkFailing(bin: root) == 0)
        }
    }

    @Test func anEarlierVersionThatDoesNotCompileIsNamed() throws {
        try withGuide(startingOver(first: "let a: Int = \"one\"")) { root in
            let site = try Site(root: root)
            let error = try #require(throws: GuideErrors.self) { try site.checkFailing(bin: root) }
            #expect(error.errors.map(\.line) == [18])
            #expect(error.description.contains("cannot convert value of type 'String'"))
        }
    }

    @Test func aGuideIsFollowedInAGeneratedApp() throws {
        let part = """
            ```bash
            cumulus new blog
            cd blog
            ```

            ```swift A.swift
            # // hidden
            let a = 1
            ```

            ```swift Generated.swift
            # let standIn = 1
            ```

            ```diff Tests/T.swift
             one
            -two
            +three
            ```
            """
        try withGuide(guide(part)) { root in
            let site = try Site(root: root)
            #expect(try site.generatorCommands(in: "my-guide") == ["cumulus new blog"])
            #expect(site.guides[0].body.value.contains("<del>-two</del>\n<ins>+three</ins>"))

            let app = root.appendingPathComponent("blog")
            let test = app.appendingPathComponent("Tests/T.swift")
            try FileManager.default.createDirectory(
                at: test.deletingLastPathComponent(), withIntermediateDirectories: true)
            try "one\ntwo\nfour\n".write(to: test, atomically: true, encoding: .utf8)
            try site.apply("my-guide", to: app)
            #expect(try String(contentsOf: test, encoding: .utf8) == "one\nthree\nfour\n")
            let a = try String(contentsOf: app.appendingPathComponent("A.swift"), encoding: .utf8)
            #expect(a == "// hidden\nlet a = 1\n")
            #expect(
                !FileManager.default.fileExists(atPath: app.appendingPathComponent("Generated.swift").path))

            // The old lines are gone now.
            let error = try #require(throws: GuideErrors.self) { try site.apply("my-guide", to: app) }
            #expect(error.errors.map(\.line) == [31])
        }
    }

    @Test func aCompilerErrorIsGivenAtItsLineInTheGuide() throws {
        let log = """
            /x/guides/Samples/MyGuide/A.swift:5:9: \u{1B}[1;31merror: \u{1B}[0;0msecond block
            error: /x/guides/Samples/MyGuide/A.swift:1:8 hidden line
            /x/guides/Samples/Other/A.swift:1:8: error: another guide
            a.b.html:1:4: error: a template
            """
        let errors = try withGuide(guide(twoBlocks)) { root in try Site(root: root).guideErrors(in: log) }
        #expect(
            errors == [
                "source/my-guide.md:27:9: error: second block",
                "source/my-guide.md:18:10: error: hidden line",
                "source/my-guide.md:32:4: error: a template",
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
