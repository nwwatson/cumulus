import CumulusView
import Foundation
import Testing

/// The compiled half of the codegen goldens (#4).
///
/// `Tests/CumulusTemplatesTests/Goldens/<name>/expected.swift` pins what the
/// emitter *writes*; the copies under `CompiledGoldens/` prove that what it
/// writes is Swift the compiler accepts — under Swift 6 strict concurrency,
/// with `Template: Sendable` — and that it renders what the template says.
/// The compiler's own test target cannot do this: it must not link
/// `CumulusView`, and running a template is #10's build plugin.
@Suite("Compiled goldens parity")
struct CompiledGoldenParityTests {
    /// Every fixture whose free names resolve against `CompiledGoldens/Models.swift`.
    static let mirrored = [
        "plain-html", "html-passthrough", "escaped-braces", "codegen-props",
        "codegen-coalesced-text", "codegen-literal-escapes", "codegen-switch",
        "codegen-multiline-clause",
    ]

    static let testsRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CumulusViewTests
        .deletingLastPathComponent()  // Tests

    @Test("each compiled copy is its golden, byte for byte", arguments: mirrored)
    func copyMatchesGolden(name: String) throws {
        let golden = Self.testsRoot
            .appendingPathComponent("CumulusTemplatesTests/Goldens/\(name)/expected.swift")
        let copy = Self.testsRoot
            .appendingPathComponent("CumulusViewTests/CompiledGoldens/\(name).swift")

        #expect(
            try normalized(golden) == normalized(copy),
            """
            \(name).swift has drifted from its golden. After a golden refresh, re-copy: \
            cp Tests/CumulusTemplatesTests/Goldens/\(name)/expected.swift \
            Tests/CumulusViewTests/CompiledGoldens/\(name).swift
            """
        )
    }

    private func normalized(_ url: URL) throws -> String {
        var text = Substring(try String(contentsOf: url, encoding: .utf8))
        while text.last == "\n" { text = text.dropLast() }
        return String(text)
    }
}

@Suite("Compiled goldens render")
struct CompiledGoldenRenderTests {
    @Test("a headerless template renders its markup verbatim")
    func plainHTML() {
        #expect(
            PlainHtml().renderedHTML() == """
                <!-- props: none — ordinary markup passes through untouched -->
                <section class="card">
                  <a href="/posts">Posts</a>
                </section>

                """
        )
    }

    @Test("props reach the markup through the synthesized memberwise init")
    func propsRender() {
        let html = CodegenProps(
            post: Post(title: "Hello"),
            currentUser: User(name: "Nick")
        ).renderedHTML()

        #expect(html.contains("<h1>Hello</h1>"))
        #expect(html.contains("<p>Signed in as Nick</p>"))
    }

    @Test("an optional prop left nil renders no conditional block")
    func optionalPropRenders() {
        let html = CodegenProps(post: Post(title: "Hello"), currentUser: nil).renderedHTML()

        #expect(html.contains("<h1>Hello</h1>"))
        #expect(!html.contains("Signed in as"))
    }

    @Test("an interpolation escapes — codegen emitted text, not raw")
    func interpolationEscapes() {
        let html = CodegenProps(
            post: Post(title: "<script>alert('x')</script>"),
            currentUser: nil
        ).renderedHTML()

        #expect(html.contains("<h1>&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt;</h1>"))
        #expect(!html.contains("<script>alert"))
    }

    @Test("text on both sides of the header is one coalesced literal")
    func coalescedText() {
        #expect(
            CodegenCoalescedText(title: "Posts").renderedHTML() == """
                <!DOCTYPE html>

                <title>Posts</title>

                """
        )
    }

    @Test("the arm codegen filled with a break renders nothing")
    func emptySwitchArm() {
        let rendered = CodegenSwitch(status: .archived).renderedHTML()

        #expect(!rendered.contains("badge"))
        #expect(!rendered.contains("<em>"))
        #expect(CodegenSwitch(status: .draft).renderedHTML().contains("<em>Draft</em>"))
    }

    @Test("a loop with a multi-line clause renders only the matching rows")
    func multilineClause() {
        let html = CodegenMultilineClause(posts: [
            Post(title: "Visible"),
            Post(title: "Hidden", isVisible: false),
        ]).renderedHTML()

        #expect(html.contains("<li>Visible</li>"))
        #expect(!html.contains("Hidden"))
    }

    @Test("a literal keeps its quotes, tabs, backslashes and unescaped braces")
    func literalEscapes() {
        #expect(
            CodegenLiteralEscapes().renderedHTML().contains(
                """
                <script>
                \tvar greeting = "hi \\(there)";
                \tvar pattern = "\\d+" + "#tag";
                </script>
                <style>.banner { color: red; }</style>
                <p>résumé</p>
                """
            )
        )
    }
}
