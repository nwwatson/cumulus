import Synchronization
import Testing

@testable import CumulusView

/// A component that writes an attachment's caption as escaped text, as
/// prose-swift's `BlobFigure` will.
private struct CaptionFigure: Template {
    let caption: String?

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<figure><figcaption>")
        buffer.text(caption ?? "")
        buffer.raw("</figcaption></figure>")
    }
}

/// A component that writes a fixed marker and the attachment's id.
private struct Marker: Template {
    let id: String

    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("[")
        buffer.text(id)
        buffer.raw("]")
    }
}

/// A component whose HTML needs attribute escaping (`"`, `<`, `&`).
private struct QuotedEmbed: Template {
    func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        buffer.raw("<div class=\"x-post-embed\"><p title=\"a\">1 &lt; 2 &amp; \"q\"</p></div>")
    }
}

/// The ADR's call shape: a method of a `Sendable` struct passed as the
/// closure (`attachment={ attachments.web }`).
private struct LoadedAttachments: Sendable {
    let known: Set<String>

    func web(_ attachment: RichText.Attachment) -> (any Template)? {
        guard let id = attachment.id, known.contains(id) else { return nil }
        return Marker(id: id)
    }
}

/// ADR 0075 decisions 1, 4, 5 and 7: `RichText` expands a stored body's
/// attachment elements at render, reads them as typed values, and writes the
/// editor's value.
@Suite("RichText")
struct RichTextTests {
    static let post = SanitizerFixtures.post

    static func render(
        _ html: String, _ attachment: @escaping @Sendable (RichText.Attachment) -> (any Template)?
    )
        -> String
    {
        RichText(html: SafeHTML(trusted: html), attachment: attachment).renderedHTML()
    }

    static func attachments(_ html: String) -> [RichText.Attachment] {
        RichText.attachments(in: SafeHTML(trusted: html))
    }

    @Test("T1: a forged reference whose closure returns nil leaves no byte of the element")
    func forgedAttachmentRendersNothing() {
        let stored = Self.post.sanitize(
            "<p>before</p><action-text-attachment sgid=\"blob:ffffffffffffffffffffffffffffffff\" "
                + "content-type=\"image/png\" caption=\"Forged caption\"></action-text-attachment><p>after</p>"
        )
        #expect(stored.value.contains("<action-text-attachment"))
        let output = RichText(html: stored) { _ in nil }.renderedHTML()
        #expect(Array(output.utf8) == Array("<p>before</p><p>after</p>".utf8))
        #expect(!output.contains("Forged"))
        #expect(!output.contains("ffff"))
        #expect(!output.contains("\u{2612}"))
    }

    @Test("T11: a caption is written by the component as escaped text")
    func captionIsEscaped() {
        let stored = Self.post.sanitize(
            "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" "
                + "caption=\"&lt;/figcaption&gt;&lt;script&gt;x&lt;/script&gt;\"></action-text-attachment>")
        let output = RichText(html: stored) { CaptionFigure(caption: $0.caption) }.renderedHTML()
        #expect(
            Array(output.utf8)
                == Array(
                    "<figure><figcaption>&lt;/figcaption&gt;&lt;script&gt;x&lt;/script&gt;</figcaption></figure>"
                        .utf8
                ))
    }

    @Test("a body with no attachment is passed through byte for byte")
    func passThroughIsByteIdentical() throws {
        var bodies = [
            "", "plain", "a\r\nb\rc", "caf\u{E9} \u{1F600} \u{4E2D}", "<\u{338}action-text-attachment>",
            "<p>x</p><action-text-attachmentx>y", "a < b & c",
        ]
        for name in [
            "headings", "lists", "code-block", "figure", "links", "inline-formatting", "table", "youtube",
        ] {
            bodies.append(try SanitizerFixtures.text("fidelity/\(name)/expected.html"))
        }
        for body in bodies {
            let output = Self.render(body) { _ in Marker(id: "never") }
            #expect(Array(output.utf8) == Array(body.utf8), "\(body.debugDescription)")
            #expect(Self.attachments(body).isEmpty)
            #expect(
                Array(RichText.editorHTML(SafeHTML(trusted: body)) { _ in .unchanged }.utf8)
                    == Array(body.utf8))
        }
        // Bytes around an attachment are copied as they are, CR included.
        let mixed =
            "a\r\n\u{1F600}<action-text-attachment sgid=\"blob:x\" content-type=\"image/png\"></action-text-attachment>\rb"
        #expect(
            Array(Self.render(mixed) { Marker(id: $0.id ?? "") }.utf8) == Array("a\r\n\u{1F600}[x]\rb".utf8))
    }

    @Test("attachments(in:) returns typed values in document order, duplicates kept")
    func attachmentsInDocumentOrder() throws {
        let stored = Self.post.sanitize(
            try SanitizerFixtures.text("fidelity/lexxy-image/input.html")
                + "<action-text-attachment url=\"https://e.com/a.jpg\" content-type=\"image/*\" alt=\"A\" "
                + "filename=\"a.jpg\" width=\"10\" height=\"20\"></action-text-attachment>"
                + "<action-text-attachment sgid=\"x_post:6760a1f2c3d4e5f6a7b8c9d1\" content-type=\"text/html\">"
                + "</action-text-attachment>"
                + "<action-text-attachment sgid=\"x_post:6760a1f2c3d4e5f6a7b8c9d1\" content-type=\"text/html\">"
                + "</action-text-attachment>")
        let found = RichText.attachments(in: stored)
        #expect(found.count == 4)
        guard found.count == 4 else { return }
        #expect(
            found.map(\.kind) == [
                SanitizerFixtures.blob, .remoteImage, SanitizerFixtures.xPost, SanitizerFixtures.xPost,
            ])
        let image = found[0]
        #expect(image.id == "3f9a1c2e4b5d6f708192a3b4c5d6e7f8")
        #expect(image.url == nil)
        #expect(image.contentType == "image/png")
        #expect(image.caption == "The board")
        #expect(image.alt == "board.png")
        #expect(image.filename == "board.png")
        #expect(image.byteSize == 48213)
        #expect(image.width == 1600)
        #expect(image.height == 900)
        #expect(image.presentation == nil)
        let remote = found[1]
        #expect(remote.id == nil)
        #expect(remote.url == "https://e.com/a.jpg")
        #expect(remote.contentType == "image/*")
        #expect(remote.caption == nil)
        #expect(remote.byteSize == nil)
        #expect(found[2] == found[3])
        #expect(found[2].id == "6760a1f2c3d4e5f6a7b8c9d1")
    }

    @Test("presentation is .gallery only for a direct child of a gallery div (I8)")
    func galleryDetection() throws {
        let gallery = RichText.attachments(
            in: Self.post.sanitize(try SanitizerFixtures.text("fidelity/lexxy-gallery/input.html")))
        #expect(gallery.map(\.presentation) == [.gallery, .gallery])

        let element = { (attributes: String) in
            "<action-text-attachment sgid=\"blob:a\" content-type=\"image/png\"\(attributes)></action-text-attachment>"
        }
        let galleryOpen = "<div class=\"attachment-gallery attachment-gallery--2\">"
        let cases: [(String, RichText.Attachment.Presentation?)] = [
            (galleryOpen + element("") + "</div>", .gallery),
            (galleryOpen + "<p>" + element(" presentation=\"gallery\"") + "</p></div>", nil),
            (galleryOpen + "</div>" + element(" presentation=\"gallery\""), nil),
            (element(" presentation=\"gallery\""), nil),
            ("<div class=\"attachment-gallery-x\">" + element("") + "</div>", nil),
            ("<div class=\"x\tattachment-gallery\">" + element("") + "</div>", .gallery),
            ("<p class=\"attachment-gallery\">" + element("") + "</p>", nil),
            (galleryOpen + "<br>" + element("") + "</div>", .gallery),
        ]
        for (body, presentation) in cases {
            #expect(Self.attachments(body).map(\.presentation) == [presentation], "\(body)")
        }
    }

    @Test("editorHTML round-trips through the sanitizer; nil removes; content is attribute-escaped")
    func editorHTMLRoundTrip() throws {
        for name in [
            "lexxy-image", "lexxy-gallery", "lexxy-remote-image", "lexxy-x-embed", "lexxy-youtube-embed",
        ] {
            let stored = Self.post.sanitize(try SanitizerFixtures.text("fidelity/\(name)/input.html"))
            let editor = RichText.editorHTML(stored) { attachment in
                switch attachment.kind {
                case SanitizerFixtures.blob:
                    .file(
                        url: "/uploads/\(attachment.id ?? "")/column.webp",
                        filename: attachment.filename ?? "",
                        byteSize: attachment.byteSize ?? 0, previewable: true)
                case SanitizerFixtures.xPost, SanitizerFixtures.youTubeVideo:
                    .content(QuotedEmbed())
                default:
                    .unchanged
                }
            }
            #expect(
                Array(Self.post.sanitize(editor).value.utf8) == Array(stored.value.utf8), "\(name): \(editor)"
            )
            #expect(
                Self.post.removals(in: editor).allSatisfy { removal in
                    if case .attribute(element: "action-text-attachment", _) = removal.kind { return true }
                    return false
                })
        }

        let image = Self.post.sanitize(try SanitizerFixtures.text("fidelity/lexxy-image/input.html"))
        let file = RichText.editorHTML(image) { _ in
            .file(url: "/uploads/k/column.webp", filename: "board.png", byteSize: 48213, previewable: true)
        }
        #expect(
            Array(file.utf8)
                == Array(
                    ("<p>Here is the board.</p><action-text-attachment sgid=\"blob:3f9a1c2e4b5d6f708192a3b4c5d6e7f8\" "
                        + "alt=\"board.png\" caption=\"The board\" content-type=\"image/png\" filename=\"board.png\" "
                        + "filesize=\"48213\" width=\"1600\" height=\"900\" presentation=\"gallery\" "
                        + "url=\"/uploads/k/column.webp\" previewable=\"true\"></action-text-attachment>"
                        + "<p>After the board.</p>\n").utf8))

        let embed = Self.post.sanitize(
            "<action-text-attachment sgid=\"x_post:1\" content-type=\"text/html\"></action-text-attachment>")
        let content = RichText.editorHTML(embed) { _ in .content(QuotedEmbed()) }
        #expect(
            Array(content.utf8)
                == Array(
                    ("<action-text-attachment sgid=\"x_post:1\" content-type=\"text/html\" content=\"&lt;div "
                        + "class=&quot;x-post-embed&quot;&gt;&lt;p title=&quot;a&quot;&gt;1 &amp;lt; 2 &amp;amp; "
                        + "&quot;q&quot;&lt;/p&gt;&lt;/div&gt;\"></action-text-attachment>").utf8))

        let removed = RichText.editorHTML(SafeHTML(trusted: "a" + embed.value + "b")) { _ in nil }
        #expect(Array(removed.utf8) == Array("ab".utf8))
    }

    @Test("an attachment in hand-built SafeHTML is parsed, not copied")
    func handBuiltSafeHTMLIsParsedNotCopied() {
        let html =
            "<p>x</p><action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" onclick=\"alert(1)\">"
            + "<action-text-attachment sgid=\"blob:inner\" content-type=\"image/png\"></action-text-attachment>"
            + "<script>alert(2)</script></action-text-attachment><p>y</p>"
        let calls = Counter()
        let output = Self.render(html) { attachment in
            calls.increment()
            return Marker(id: attachment.id ?? "")
        }
        #expect(Array(output.utf8) == Array("<p>x</p>[abc]<p>y</p>".utf8))
        #expect(calls.value == 1)
        #expect(Self.attachments(html).map(\.id) == ["abc"])
    }

    @Test("an element whose reference or content type does not parse renders nothing")
    func unparseableElementRendersNothing() {
        for element in [
            "<action-text-attachment sgid=\"blob:abc\"></action-text-attachment>",
            "<action-text-attachment sgid=\"bad\" content-type=\"image/png\">text</action-text-attachment>",
            "<action-text-attachment url=\"javascript:alert(1)\" content-type=\"image/png\"></action-text-attachment>",
            "<action-text-attachment sgid=\"blob:abc\" content-type=\"text/html; x\"></action-text-attachment>",
            "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\"",
        ] {
            let output = Self.render("a" + element + "b") { _ in Marker(id: "called") }
            #expect(Array(output.utf8) == Array((element.hasSuffix("\"") ? "a" : "ab").utf8), "\(element)")
            #expect(Self.attachments(element).isEmpty)
        }
    }

    @Test("the element name is matched ASCII case-insensitively")
    func uppercaseElementName() {
        let html =
            "<ACTION-TEXT-ATTACHMENT SGID=\"blob:abc\" CONTENT-TYPE=\"IMAGE/PNG\"></Action-Text-Attachment>z"
        #expect(Array(Self.render(html) { Marker(id: $0.id ?? "") }.utf8) == Array("[abc]z".utf8))
        #expect(Self.attachments(html).map(\.contentType) == ["image/png"])
    }

    @Test("markup inside script, style, textarea or plaintext is not an attachment")
    func markupInsideScriptIsNotAnAttachment() {
        let element =
            "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\"></action-text-attachment>"
        for (open, close) in [
            ("<script>", "</script>"), ("<style>", "</style>"), ("<textarea>", "</textarea>"),
            ("<noscript>", "</noscript>"), ("<plaintext>", ""),
        ] {
            let html = open + "var s = '" + element + "';" + close + "<p>x</p>"
            #expect(
                Array(Self.render(html) { _ in Marker(id: "called") }.utf8) == Array(html.utf8), "\(open)")
            #expect(Self.attachments(html).isEmpty)
        }
    }

    @Test("a method of a Sendable struct is accepted as the closure")
    func methodReferenceIsAccepted() {
        let loaded = LoadedAttachments(known: ["abc"])
        let html =
            "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\"></action-text-attachment>"
            + "<action-text-attachment sgid=\"blob:def\" content-type=\"image/png\"></action-text-attachment>"
        let output = RichText(html: SafeHTML(trusted: html), attachment: loaded.web).renderedHTML()
        #expect(Array(output.utf8) == Array("[abc]".utf8))
    }
}

/// Counts closure calls from a `@Sendable` closure in a test.
private final class Counter: Sendable {
    private let count = Mutex(0)

    var value: Int { count.withLock { $0 } }

    func increment() { count.withLock { $0 += 1 } }
}
