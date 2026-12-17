import CumulusData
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
/// `CumulusView`; templates compiled by the build plugin itself are rendered
/// by `CumulusFixturesTests`.
@Suite("Compiled goldens parity")
struct CompiledGoldenParityTests {
    /// The copies that mirror no golden: `Models.swift` supplies the free names
    /// the mirrored copies resolve against. Excluded by name so a future support
    /// file is added deliberately rather than silently treated as a fixture.
    static let supportFiles: Set<String> = ["Models"]

    /// The number of mirrored copies, pinned so a discovery that resolves
    /// nothing reports red instead of running zero parameterised cases. Bump it
    /// when a copy is deliberately added or removed.
    static let expectedMirroredCount = 35

    static let testsRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // CumulusViewTests
        .deletingLastPathComponent()  // Tests

    static let compiledGoldensDirectory =
        testsRoot
        .appendingPathComponent("CumulusViewTests/CompiledGoldens")

    /// Every fixture whose free names resolve against `CompiledGoldens/Models.swift`,
    /// discovered from the directory rather than listed: a copy dropped in later
    /// compiles, so a hand-maintained list would let it pass unchecked.
    static let mirrored: [String] = {
        let contents =
            (try? FileManager.default.contentsOfDirectory(
                at: compiledGoldensDirectory,
                includingPropertiesForKeys: nil
            )) ?? []

        return
            contents
            .filter { $0.pathExtension == "swift" }
            .map { $0.deletingPathExtension().lastPathComponent }
            .filter { !supportFiles.contains($0) }
            .sorted()
    }()

    /// Raised instead of an unreadable-file error when a copy has no golden, so
    /// the failure names the missing path and the fix.
    struct MissingGolden: Error, CustomStringConvertible {
        let name: String

        var description: String {
            """
            CompiledGoldens/\(name).swift has no golden at \
            Tests/CumulusTemplatesTests/\(CompiledGoldenParityTests.goldenPath(for: name)). \
            Either the fixture was renamed or the copy was added without one; \
            a copy in CompiledGoldens/ that mirrors nothing is not a support \
            file — add it to CompiledGoldenParityTests.supportFiles if it is.
            """
        }
    }

    /// The golden a copy mirrors, relative to `Tests/CumulusTemplatesTests`.
    /// A copy named `<fixture>.<stem>` mirrors a companion template's golden,
    /// `Goldens/<fixture>/<stem>.expected.swift`; every dot after the first
    /// is a directory, so `component-children.components.card` mirrors
    /// `Goldens/component-children/components/card.expected.swift`, and
    /// `layout-basic.layouts.public` mirrors
    /// `Goldens/layout-basic/layouts/public.expected.swift`.
    static func goldenPath(for name: String) -> String {
        guard let dot = name.firstIndex(of: ".") else {
            return "Goldens/\(name)/expected.swift"
        }
        let fixture = name[..<dot]
        let stem = name[name.index(after: dot)...].replacingOccurrences(of: ".", with: "/")
        return "Goldens/\(fixture)/\(stem).expected.swift"
    }

    static func goldenURL(for name: String) throws -> URL {
        let url =
            testsRoot
            .appendingPathComponent("CumulusTemplatesTests/\(goldenPath(for: name))")
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw MissingGolden(name: name)
        }
        return url
    }

    @Test("the mirrored list is discovered from the directory, and is not empty")
    func mirroredIsDiscovered() {
        #expect(!Self.mirrored.isEmpty, "no compiled copies were discovered — path resolution broke")
        #expect(Self.mirrored.count == Self.expectedMirroredCount)
        #expect(!Self.mirrored.contains("Models"))
    }

    @Test("a copy of a companion template mirrors the companion's golden")
    func companionGoldenPath() {
        #expect(Self.goldenPath(for: "layout-basic") == "Goldens/layout-basic/expected.swift")
        #expect(
            Self.goldenPath(for: "component-children.components.card")
                == "Goldens/component-children/components/card.expected.swift"
        )
        #expect(
            Self.goldenPath(for: "layout-basic.layouts.public")
                == "Goldens/layout-basic/layouts/public.expected.swift"
        )
    }

    @Test("a copy with no golden fails with a readable message")
    func missingGoldenIsReadable() {
        #expect(throws: MissingGolden.self) {
            _ = try Self.goldenURL(for: "no-such-fixture")
        }
        #expect(
            String(describing: MissingGolden(name: "no-such-fixture"))
                .contains("Goldens/no-such-fixture/expected.swift")
        )
    }

    @Test("each compiled copy is its golden, byte for byte", arguments: mirrored)
    func copyMatchesGolden(name: String) throws {
        let golden = try Self.goldenURL(for: name)
        let copy = Self.compiledGoldensDirectory.appendingPathComponent("\(name).swift")

        #expect(
            try normalized(golden) == normalized(copy),
            """
            \(name).swift has drifted from its golden. After a golden refresh, re-copy: \
            cp Tests/CumulusTemplatesTests/\(Self.goldenPath(for: name)) \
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

    /// Also the "a template without `@layout` renders bare" case for #6:
    /// `CodegenProps` declares no layout and renders its own markup only.
    @Test("props reach the markup through the synthesized memberwise init")
    func propsRender() {
        let html = CodegenProps(
            post: Post(title: "Hello"),
            currentUser: User(name: "Nick")
        ).renderedHTML()

        #expect(html.contains("<h1>Hello</h1>"))
        #expect(html.contains("<p>Signed in as Nick</p>"))
    }

    /// ADR 0051: the generated file imports Foundation and CumulusData, so a
    /// prop is typed with `ObjectID` and an expression calls `Date(…)`.
    @Test("a template names ObjectID in a prop and Date in an expression")
    func importedNamesRender() {
        let authorID = ObjectID()
        let html = CodegenImportedNames(
            authors: [authorID: "Ada"],
            authorID: authorID,
            publishedAt: Date(timeIntervalSince1970: 86_400)
        ).renderedHTML()

        #expect(html.contains("<p>Ada</p>"))
        #expect(html.contains("<p>after the epoch</p>"))
    }

    /// ADR 0086: CumulusData re-exports `Attachment`, so a prop names it,
    /// optional or not, without the generated file importing CumulusCore.
    @Test("a template names Attachment in a prop")
    func attachmentPropRenders() throws {
        let json =
            #"{"key":"0123456789abcdef0123456789abcdef","filename":"a.png","contentType":"image/png","byteSize":1}"#
        let image = try JSONDecoder().decode(Attachment.self, from: Data(json.utf8))

        let without = CodegenAttachmentProp(image: image, fallback: nil).renderedHTML()
        #expect(without.contains(#"src="/uploads/0123456789abcdef0123456789abcdef/original.png""#))
        #expect(without.contains(#"alt="a.png""#))
        #expect(!without.contains("<p>"))

        let with = CodegenAttachmentProp(image: image, fallback: image).renderedHTML()
        #expect(with.contains("<p>a.png</p>"))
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

    @Test("a String is escaped and the same content in SafeHTML is not")
    func stringAndSafeHTMLDiverge() {
        let hostile = "<script>alert('x')</script>"
        let html = CodegenEscapingByType(
            post: Post(title: hostile, body: SafeHTML(trusted: hostile))
        ).renderedHTML()

        #expect(html.contains("<h1>&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt;</h1>"))
        #expect(html.contains("<div class=\"body\"><script>alert('x')</script></div>"))
    }

    @Test("an interpolated nil renders nothing, not Optional(...)")
    func nilOptionalRendersNothing() {
        let html = CodegenEscapingByType(post: Post(title: "Hello", subtitle: nil)).renderedHTML()

        #expect(html.contains("<p></p>"))
        #expect(!html.contains("Optional"))
    }

    /// Hostile on purpose: a space in an unquoted value would add an
    /// attribute, a quote would end one, and `<s>` would open an element.
    static let hostileTag = Tag(
        name: "a\"b' onmouseover=alert(1)",
        path: "/t/x y",
        slug: "<s>"
    )

    @Test("an unquoted attribute value is quoted by codegen and escaped by the buffer")
    func unquotedAttributeIsQuotedAndEscaped() {
        let html = CodegenAttributeInterpolation(tag: Self.hostileTag).renderedHTML()

        #expect(
            html.contains(
                "<a href=\"/t/x y\" class=\"tag &lt;s&gt;\" "
                    + "title='a&quot;b&#39; onmouseover=alert(1)'>"
                    + "a&quot;b&#39; onmouseover=alert(1)</a>"
            )
        )
        #expect(!html.contains("<s>"))
    }

    @Test("an attribute opened inside an @if closes its quote inside the block")
    func conditionalAttributeClosesItsQuoteInsideTheBlock() {
        var tag = Self.hostileTag
        tag.isNew = true
        let withAttribute = CodegenAttributeInterpolation(tag: tag).renderedHTML()
        tag.isNew = false
        let without = CodegenAttributeInterpolation(tag: tag).renderedHTML()

        #expect(
            withAttribute.contains(
                "<input value=\"a&quot;b&#39; onmouseover=alert(1)\"  data-new=\"&lt;s&gt;\"  />"
            )
        )
        #expect(without.contains("<input value=\"a&quot;b&#39; onmouseover=alert(1)\"  />"))
        #expect(!without.contains("data-new"))
    }

    @Test("each arm of a conditional attribute value quotes its own value")
    func eachArmQuotesItsOwnAttributeValue() {
        var tag = Self.hostileTag
        tag.isNew = true
        let new = CodegenConditionalAttributeValue(tag: tag).renderedHTML()
        tag.isNew = false
        let old = CodegenConditionalAttributeValue(tag: tag).renderedHTML()

        #expect(new.contains("<a href= \"/t/x y\" >"))
        #expect(old.contains("<a href= \"&lt;s&gt;\" >"))
        #expect(!new.contains("<s>"))
        #expect(!old.contains("<s>"))
    }

    /// Hostile on purpose: a space in an unquoted value would add an
    /// attribute, a quote would end one, and `<` would open a tag or finish
    /// a text element's end tag. `c` is `SafeCSS` (ADR 0021): written as-is
    /// inside `<style>`, a wrongly trusted value still cannot close the
    /// element, because `</` is written `<\/`.
    @Test("values around comments, a static script and text elements are quoted or escaped in place")
    func textRegionsQuoteAndEscape() {
        let hostile = "zz\" onxx=1 </title></textarea></style><b>"
        let html = CodegenTextRegions(
            z: hostile,
            y: "yy onyy=1",
            mode: "x onmouseover=1",
            title: hostile,
            body: hostile,
            c: SafeCSS(trusted: "red; } </style><script>x")
        ).renderedHTML()
        let escaped = "zz&quot; onxx=1 &lt;/title&gt;&lt;/textarea&gt;&lt;/style&gt;&lt;b&gt;"

        #expect(
            html.contains(
                """
                <!--> <a href="\(escaped)">
                <!-- x --!> <b title="yy onyy=1">
                <html data-theme-mode="x onmouseover=1">
                <script>var m = document.documentElement.dataset.themeMode;</script>
                <title>\(escaped)</title>
                <textarea name="body">\(escaped)</textarea>
                <style>.a { color: red; } <\\/style><script>x }</style>
                <a href="\(escaped)">
                """
            )
        )
        #expect(!html.contains("<b>"))
        #expect(!html.contains("</title></textarea>"))
        #expect(!html.contains("</style><script>"))
    }

    /// The issue's probe (#165): a font stack's quotes reach the stylesheet
    /// as quotes inside `<style>`, while the same value is HTML-escaped in
    /// `<title>` and in a `style="…"` attribute, where the browser decodes
    /// it. A `nil` `SafeCSS?` writes nothing.
    @Test("interpolations inside style are CSS, and the same value elsewhere is escaped")
    func styleInterpolationsAreCSS() {
        let html = CodegenStyleCss(
            font: SafeCSS(trusted: "\"Playfair Display\", Georgia, serif"),
            size: 2.5,
            weight: 700,
            accent: nil
        ).renderedHTML()

        #expect(
            html.contains("<style>:root { --font-display: \"Playfair Display\", Georgia, serif; }</style>"))
        #expect(html.contains("h1 { font-size: 2.5rem; font-weight: 700; color: ; }"))
        #expect(
            html.contains(
                "<noscript><style>h1 { font-family: \"Playfair Display\", Georgia, serif; }</style>"))
        #expect(html.contains("<title>&quot;Playfair Display&quot;, Georgia, serif</title>"))
        #expect(
            html.contains("<h1 style=\"font-family: &quot;Playfair Display&quot;, Georgia, serif\">x</h1>"))
    }

    /// ADR 0038: in `<title>` and `<textarea>` content and in attribute
    /// values the generated call is `escaped`, so a body's `.value` holding
    /// `</textarea>` stays in its box and a title holding `</title>` and `"`
    /// stays in its element and attribute; the same `SafeHTML` in element
    /// text and `<noscript>` content is still raw.
    @Test("text-only positions escape the value, element text and noscript keep SafeHTML raw")
    func textOnlyPositionsEscape() {
        let body = #"<p>a</p></textarea><input name="evil" value="1">"#
        let escapedBody =
            "&lt;p&gt;a&lt;/p&gt;&lt;/textarea&gt;&lt;input name=&quot;evil&quot; value=&quot;1&quot;&gt;"
        let html = CodegenTextOnlyPositions(
            post: Post(title: #"A "quoted" </title><b>x"#, body: SafeHTML(trusted: body))
        ).renderedHTML()

        #expect(html.contains("<title>A &quot;quoted&quot; &lt;/title&gt;&lt;b&gt;x</title>"))
        #expect(html.contains("<textarea name=\"body\">\n\(escapedBody)</textarea>"))
        #expect(html.contains("<input type=\"hidden\" name=\"body\" value=\"\(escapedBody)\">"))
        #expect(
            html.contains(
                "<p title=\"A &quot;quoted&quot; &lt;/title&gt;&lt;b&gt;x\">A &quot;quoted&quot; &lt;/title&gt;&lt;b&gt;x</p>"
            )
        )
        #expect(html.contains("<div class=\"body\">\(body)</div>"))
        #expect(html.contains("<noscript>\(body)</noscript>"))
        #expect(html.components(separatedBy: "</title>").count == 2)
        // One closer from the template; the other two are the raw body in
        // `<div>` and `<noscript>`, where trusted markup belongs.
        #expect(html.components(separatedBy: "</textarea>").count == 4)
        #expect(!html.contains("<b>x"))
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

    // MARK: Layouts (#6)

    @Test("a page renders inside its layout, whose props came from the page")
    func pageRendersInsideItsLayout() {
        let html = LayoutBasic(post: Post(title: "Nick & <co>", subtitle: "Sub")).renderedHTML()

        let document =
            "\n<!DOCTYPE html>\n<html>\n"
            + "  <head><title>Nick &amp; &lt;co&gt;</title></head>\n"
            + "  <body><main class=\"site-main\">"
            + "\n\n<article>\n"
            + "  <h1 class=\"post-detail__title\">Nick &amp; &lt;co&gt;</h1>\n  "
            + "\n    <p class=\"post-detail__subtitle\">Sub</p>\n  "
            + "\n</article>\n"
            + "</main></body>\n</html>\n"
        #expect(html == document)
    }

    @Test("a layout constructed without children renders an empty slot")
    func layoutRendersBareWithAnEmptySlot() {
        let html = Layouts.Public(title: "t").renderedHTML()

        #expect(html.contains("<main class=\"site-main\"></main>"))
        #expect(html.contains("<title>t</title>"))
    }

    /// `layout-nested` pins the page → inner → outer chain through real
    /// `@layout(…)` expressions (`threeFileNestedLayoutsWrapInOrder`); this test
    /// still uniquely proves that assigning an outer `children` from Swift works
    /// on a struct that also has its own `@layout`.
    @Test("a layout that declares its own @layout renders its body inside the outer one")
    func nestedLayoutsWrapInOrder() {
        var inner = TemplateHeader(post: Post(title: "Outer"), currentUser: nil)
        inner.children = Slot { buffer, _ in buffer.raw("<p>x</p>") }
        let html = inner.renderedHTML()

        #expect(html.hasPrefix("\n<!DOCTYPE html>"))
        #expect(html.contains("<title>Outer</title>"))
        #expect(
            html.contains(
                "<main class=\"site-main\">\n\n<main class=\"site-main\"><p>x</p></main>\n</main>"
            )
        )
    }

    @Test("a page inside a layout inside a layout renders outer, then inner, then the page")
    func threeFileNestedLayoutsWrapInOrder() {
        let html = LayoutNested(post: Post(title: "Nick & <co>")).renderedHTML()

        let document =
            "\n<!DOCTYPE html>\n<html><head><title>Nick &amp; &lt;co&gt;</title></head>\n"
            + "<body><main class=\"outer\">"
            + "\n\n<section class=\"inner\">"
            + "\n\n<article>Nick &amp; &lt;co&gt;</article>\n"
            + "</section>\n"
            + "</main></body></html>\n"
        #expect(html == document)
    }

    @Test("@children renders the body once per occurrence that runs")
    func childrenRenderOncePerOccurrence() {
        let body = Slot { buffer, _ in buffer.raw("<i>body</i>") }
        var both = LayoutChildrenTwice(title: "")
        both.children = body
        var once = LayoutChildrenTwice(title: "t")
        once.children = body

        let bothHTML = both.renderedHTML()
        #expect(bothHTML.contains("<header><i>body</i></header>"))
        #expect(bothHTML.contains("<footer><i>body</i></footer>"))
        #expect(bothHTML.components(separatedBy: "<i>body</i>").count - 1 == 2)
        #expect(once.renderedHTML().components(separatedBy: "<i>body</i>").count - 1 == 1)
    }

    // MARK: Named slots (#29, ADR 0009)

    /// The `posts/show` shape: a meta tag and a canonical link filled into
    /// the layout's `<head>`, a sidebar filled into an `@if let` wrapper. A
    /// fill body goes through `buffer.text`, so its interpolations escape.
    @Test("filled named slots render where the layout renders them, escaped")
    func namedSlotsFilledRenderInTheirPositions() throws {
        let html = LayoutNamedSlotFilled(post: Post(title: "A & B")).renderedHTML()

        let head = try #require(html.range(of: "</head>"))
        let meta = try #require(html.range(of: "<meta name=\"description\" content=\"A &amp; B\">"))
        #expect(meta.upperBound <= head.lowerBound)
        #expect(html.contains("<link rel=\"canonical\" href=\"A &amp; B\">"))
        #expect(
            html.contains(
                "<aside class=\"layout__sidebar\">\n  <p class=\"sidebar__title\">A &amp; B</p>\n</aside>")
        )
        let main = try #require(html.range(of: "<main class=\"site-main\">"))
        let article = try #require(html.range(of: "<h1 class=\"post-detail__title\">A &amp; B</h1>"))
        #expect(main.upperBound <= article.lowerBound)
        #expect(!html.contains("A & B"))

        let document =
            "\n<!DOCTYPE html>\n<html>\n  <head>\n    <title>A &amp; B</title>\n"
            + "    <meta name=\"viewport\" content=\"width=device-width,initial-scale=1\">\n    "
            + "\n  <meta name=\"description\" content=\"A &amp; B\">\n"
            + "  <script type=\"application/ld+json\">{\"@type\":\"Article\",\"headline\":\"static\"}</script>\n"
            + "  <link rel=\"canonical\" href=\"A &amp; B\">\n"
            + "\n  </head>\n  <body>\n    "
            + "\n      <aside class=\"layout__sidebar\">\n  <p class=\"sidebar__title\">A &amp; B</p>\n</aside>\n    "
            + "\n    <main class=\"site-main\">"
            + "\n\n\n<!-- a comment may sit between fills -->\n\n<article>\n"
            + "  <h1 class=\"post-detail__title\">A &amp; B</h1>\n</article>\n"
            + "</main>\n  </body>\n</html>\n"
        #expect(html == document)
    }

    @Test("named slots left nil render nothing, wrapper included")
    func namedSlotsLeftNilRenderNothing() {
        let html = LayoutNamedSlotNil(post: Post(title: "A & B")).renderedHTML()

        #expect(!html.contains("<meta name=\"description\""))
        #expect(!html.contains("<aside"))
        #expect(html.contains("<title>A &amp; B</title>"))
        #expect(html.contains("<h1 class=\"post-detail__title\">A &amp; B</h1>"))
    }

    // MARK: Components (#7)

    @Test("children render inside the card, in caller, card head, body, card tail order")
    func componentChildrenRenderInsideTheCard() {
        let html = ComponentChildren(posts: [Post(title: "A & <b>"), Post(title: "B")]).renderedHTML()

        let document =
            "\n"
            + "\n<section class=\"card\">\n  <h2 class=\"card__title\">Recent</h2>\n  <div class=\"card__body\">"
            + "\n  "
            + "\n    <p class=\"card__row\">A &amp; &lt;b&gt;</p>\n  "
            + "\n    <p class=\"card__row\">B</p>\n  "
            + "\n"
            + "</div>\n</section>\n"
            + "\n"
            + "\n<section class=\"card\">\n  <h2 class=\"card__title\">Empty</h2>\n  <div class=\"card__body\">"
            + "</div>\n</section>\n"
            + "\n"
        #expect(html == document)
    }

    @Test("a self-closing call on a slot-declaring component renders an empty slot")
    func selfClosingOnASlotDeclaringComponentRendersAnEmptySlot() {
        let html = ComponentChildren(posts: []).renderedHTML()

        #expect(html.contains("<h2 class=\"card__title\">Empty</h2>\n  <div class=\"card__body\"></div>"))
    }

    @Test("components compose: a component calls components in its arms and renders the caller's children")
    func nestedComponentsComposeInOrder() {
        func badge(_ label: String) -> String {
            "\n<span class=\"badge\">\(label)</span>\n"
        }
        func panel(heading: String, badge headingBadge: String, lede: String) -> String {
            "\n"
                + "\n<section class=\"panel\">\n  <h1>\(heading)</h1>\n  "
                + "\n    \(headingBadge)\n  "
                + "\n  <div class=\"panel__body\">"
                + "\n  \(badge("new"))\n  <p class=\"panel__lede\">\(lede)</p>\n"
                + "</div>\n</section>\n"
                + "\n"
        }

        let titled = ComponentNested(post: Post(title: "T & <x>", subtitle: "S")).renderedHTML()
        #expect(titled == panel(heading: "T &amp; &lt;x&gt;", badge: badge("T &amp; &lt;x&gt;"), lede: "S"))

        let untitled = ComponentNested(post: Post(title: "", subtitle: "S")).renderedHTML()
        #expect(untitled == panel(heading: "", badge: badge("untitled"), lede: "S"))
    }

    /// A component is an ordinary `Template`: the init a template call uses is
    /// the one Swift code uses.
    @Test("a component's props are its memberwise init, callable from Swift")
    func componentPropsAreTypedAtTheCallSite() {
        #expect(Badge(label: "x").renderedHTML() == "\n<span class=\"badge\">x</span>\n")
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

    @Test("an expression on the line after its opening brace renders like any other")
    func multilineInterpolation() {
        let html = CodegenMultilineInterpolation(post: Post(title: "Hello")).renderedHTML()

        #expect(html.contains("<h1>Hello</h1>"))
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

/// The non-HTML goldens (ADR 0012), compiled and rendered: the conformance
/// codegen emits is the one CumulusView declares, the trim rules give the
/// bytes a crawler or feed reader sees, and the buffer decides the escaping.
@Suite("Compiled goldens render: XML and text")
struct CompiledNonHTMLGoldenRenderTests {
    @Test("the feed's first byte is its prolog, and its HTML body is escaped as XML text")
    func feedRendersFromItsProlog() {
        let xml = XmlFeed(
            posts: [
                Post(title: "A & B", body: SafeHTML(trusted: "<p>x &amp; y</p>"), subtitle: "Sub"),
                Post(title: "C"),
            ],
            tags: [Tag(name: "swift", path: "/t/swift", slug: "swift")]
        ).renderedXML()

        #expect(xml.hasPrefix(#"<?xml version="1.0" encoding="UTF-8"?>"# + "\n<rss"))
        #expect(
            xml == """
                <?xml version="1.0" encoding="UTF-8"?>
                <rss version="2.0" xmlns:atom="http://www.w3.org/2005/Atom" xmlns:content="http://purl.org/rss/1.0/modules/content/" xmlns:dc="http://purl.org/dc/elements/1.1/">
                  <!-- props: posts, one item each; tags, the categories every item carries -->
                  <channel>
                    <atom:link href="https://example.com/feed" rel="self" type="application/rss+xml"/>
                    <item>
                      <title>A &amp; B</title>
                      <description>Sub</description>
                      <content:encoded>&lt;p&gt;x &amp;amp; y&lt;/p&gt;</content:encoded>
                      <category label="swift"/>
                    </item>
                    <item>
                      <title>C</title>
                      <content:encoded></content:encoded>
                      <category label="swift"/>
                    </item>
                  </channel>
                </rss>

                """
        )
    }

    @Test("forbidden control characters in a title and a tag are substituted, and the feed parses")
    func feedSubstitutesForbiddenCharacters() {
        let xml = XmlFeed(
            posts: [Post(title: "ctl\u{0B}x\u{00}y\u{1F}z")],
            tags: [Tag(name: "t\u{FFFE}g", path: "/t/tg", slug: "tg")]
        ).renderedXML()

        #expect(xml.contains("<title>ctl\u{FFFD}x\u{FFFD}y\u{FFFD}z</title>"))
        #expect(xml.contains("label=\"t\u{FFFD}g\""))
        let forbidden = (Array(0x00...0x08) + [0x0B, 0x0C] + Array(0x0E...0x1F) + [0xFFFE, 0xFFFF])
            .compactMap { Unicode.Scalar($0 as UInt32) }
        #expect(!xml.unicodeScalars.contains(where: forbidden.contains))
        #expect(isWellFormedXML(xml))
    }

    @Test("the media type is the extension's")
    func mediaTypeIsTheExtensions() {
        #expect(XmlFeed.mediaType == .rss)
        #expect(XmlSitemap.mediaType == .xml)
    }

    @Test("the sitemap renders with its default namespace and an escaped URL")
    func sitemapRenders() {
        let xml = XmlSitemap(
            baseURL: "https://example.com",
            tags: [Tag(name: "a", path: "/t/a?x=1&y=2", slug: "a")]
        ).renderedXML()

        #expect(
            xml == """
                <?xml version="1.0" encoding="UTF-8"?>
                <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
                  <!-- props: baseURL, the site root; tags, one url each -->
                  <url>
                    <loc>https://example.com/t/a?x=1&amp;y=2</loc>
                  </url>
                </urlset>

                """
        )
    }

    /// ADR 0012's robots bytes, plus the fixture's three extras: the
    /// interpolation-only first line, the literal `<Robot>` and braces. The
    /// blank line before `Sitemap:` and the final newline are the author's;
    /// a `&` in a URL is not escaped in `text/plain`.
    @Test("the robots text renders both branches byte for byte")
    func robotsRendersBothBranches() {
        let sitemap = "https://example.com/sitemap.xml?a=1&b=2"
        let tail = "# <Robot> is literal here, and so are { braces }\n\nSitemap: \(sitemap)\n"

        #expect(
            TextTrim(block: true, comment: "# robots", sitemapURL: sitemap).renderedText()
                == "# robots\nUser-agent: *\nDisallow: /\n" + tail
        )
        #expect(
            TextTrim(block: false, comment: "# robots", sitemapURL: sitemap).renderedText()
                == "# robots\nUser-agent: *\nAllow: /\nDisallow: /admin/\nDisallow: /mcp\n" + tail
        )
    }
}
