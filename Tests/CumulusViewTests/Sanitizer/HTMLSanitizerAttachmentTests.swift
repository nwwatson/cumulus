import Testing

@testable import CumulusView

/// ADR 0075 decision 2: `<action-text-attachment>` under a sanitizer with
/// attachment kinds, and unchanged behaviour without them. Each kept output
/// is also checked against `CanonicalGrammarChecker` with the kinds, as a
/// fixed point, and with nothing left to remove.
@Suite("HTMLSanitizer attachments")
struct HTMLSanitizerAttachmentTests {
    typealias Removal = HTMLSanitizer.Removal
    static let post = SanitizerFixtures.post
    static let element = "action-text-attachment"
    static let blobSgid = "sgid=\"blob:3f9a1c2e4b5d6f708192a3b4c5d6e7f8\""

    static func attachment(_ attributes: String, _ content: String = "") -> String {
        "<action-text-attachment \(attributes)>\(content)</action-text-attachment>"
    }

    /// Expects `post` to turn `input` into `expected` with exactly `removals`,
    /// and the output to be inert, a fixed point, and free of removals.
    static func expectPost(
        _ input: String, _ expected: String, removals: [Removal.Kind]? = nil,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        expectSanitized(input, expected, with: post, sourceLocation: sourceLocation)
        let output = post.sanitize(input).value
        if let removals {
            #expect(
                post.removals(in: input).map(\.kind) == removals, "removals in \(input)",
                sourceLocation: sourceLocation)
        }
        #expect(
            CanonicalGrammarChecker.violations(in: output, grammar: SanitizerFixtures.postGrammar) == [],
            "grammar: \(output)", sourceLocation: sourceLocation)
        #expect(
            Array(post.sanitize(output).value.utf8) == Array(output.utf8), "not a fixed point: \(output)",
            sourceLocation: sourceLocation)
        #expect(
            post.removals(in: output) == [], "removals in output \(output)", sourceLocation: sourceLocation)
    }

    @Test("only decision 2's attributes are kept, in source order, and every other one is reported")
    func attachmentAttributeAllowlist() {
        let input = Self.attachment(
            "class=\"c\" \(Self.blobSgid) style=\"color:red\" previewable=\"true\" id=\"i\" "
                + "url=\"/rails/active_storage/blobs/redirect/x/board.png\" title=\"t\" alt=\"board.png\" "
                + "lang=\"en\" caption=\"The board\" onclick=\"alert(1)\" content-type=\"image/png\" "
                + "data-sgid=\"blob:x\" filename=\"board.png\" data-direct-upload-id=\"7\" filesize=\"48213\" "
                + "href=\"https://e.com/\" width=\"1600\" content=\"&lt;p&gt;x&lt;/p&gt;\" height=\"900\" "
                + "presentation=\"gallery\"")
        let expected = Self.attachment(
            "\(Self.blobSgid) alt=\"board.png\" caption=\"The board\" content-type=\"image/png\" "
                + "filename=\"board.png\" filesize=\"48213\" width=\"1600\" height=\"900\" presentation=\"gallery\""
        )
        let dropped = [
            "class", "style", "previewable", "id", "url", "title", "lang", "onclick", "data-sgid",
            "data-direct-upload-id", "href", "content",
        ]
        Self.expectPost(
            input, expected,
            removals: dropped.map { .attribute(element: Self.element, name: $0) })
    }

    @Test("content cannot smuggle markup: it is dropped and the element is otherwise kept")
    func attachmentContentCannotSmuggleHTML() {
        let kept = Self.attachment("sgid=\"x_post:6760a1f2c3d4e5f6a7b8c9d1\" content-type=\"text/html\"")
        for content in [
            "&lt;script&gt;alert(1)&lt;/script&gt;",
            "&lt;img src=x onerror=alert(1)&gt;",
            "&lt;a href=&quot;&amp;#106;avascript&amp;colon;alert(1)&quot;&gt;x&lt;/a&gt;",
            "&#x6a;avascript:alert(1)",
            // JSON.stringify(html), as Prose's action_text.js writes it
            "&quot;&lt;div class=\\&quot;x\\&quot;&gt;&lt;script&gt;alert(1)&lt;/script&gt;&lt;/div&gt;&quot;",
        ] {
            let input = Self.attachment(
                "sgid=\"x_post:6760a1f2c3d4e5f6a7b8c9d1\" content-type=\"text/html\" content=\"\(content)\"")
            Self.expectPost(input, kept, removals: [.attribute(element: Self.element, name: "content")])
            let output = Self.post.sanitize(input).value.lowercased()
            for needle in ["script", "onerror", "javascript"] {
                #expect(!output.contains(needle), "\(needle) in \(output)")
            }
        }
    }

    @Test(
        "a reference that does not match drops the element, reported once",
        arguments: [
            "export:3f9a1c2e4b5d6f708192a3b4c5d6e7f8",
            "BAh7CEkiCGdpZAY6BkVUSSIsZ2lkOi8vcHJvc2UvQmxvYi8xBjsAVA==--9f2c",
            "blob:", "blob:a:b", "Blob:abc", "", "remote_image:abc", "video:abc", ":abc", "blob",
            "blob:" + String(repeating: "a", count: 65), "blob:a.b", "blob:a b",
        ])
    func referenceGrammar(sgid: String) {
        let input =
            "a" + Self.attachment("sgid=\"\(sgid)\" url=\"https://e.com/a.png\" content-type=\"image/png\"")
            + "b"
        Self.expectPost(input, "ab", removals: [.element(Self.element)])
    }

    @Test("a 64-byte id is kept; a doubled sgid is decided by its first value")
    func referenceBoundsAndDuplicates() {
        let sixtyFour = "sgid=\"blob:\(String(repeating: "a", count: 64))\" content-type=\"image/png\""
        Self.expectPost(Self.attachment(sixtyFour), Self.attachment(sixtyFour), removals: [])
        Self.expectPost(
            "a" + Self.attachment("sgid=\"nope\" \(Self.blobSgid) content-type=\"image/png\"") + "b", "ab",
            removals: [.element(Self.element)])
        Self.expectPost(
            Self.attachment("\(Self.blobSgid) sgid=\"nope\" content-type=\"image/png\""),
            Self.attachment("\(Self.blobSgid) content-type=\"image/png\""),
            removals: [.attribute(element: Self.element, name: "sgid")])
        Self.expectPost(
            Self.attachment("sgid=\"blob&#58;abc\" content-type=\"image/png\""),
            Self.attachment("sgid=\"blob:abc\" content-type=\"image/png\""), removals: [])
    }

    @Test("a remote image needs an allowed, non-empty url; url on a referenced element is dropped")
    func remoteImage() {
        for url in ["http://e.com/a.png", "https://e.com/a.png", "/uploads/a.png", "a.png"] {
            let kept = Self.attachment("url=\"\(url)\" content-type=\"image/png\"")
            Self.expectPost(kept, kept, removals: [])
        }
        for url in [
            "javascript:alert(1)", "data:image/png;base64,AAAA", "java&#x09;script:alert(1)", "", " ",
            "mailto:a@e.com",
        ] {
            Self.expectPost(
                "a" + Self.attachment("url=\"\(url)\" content-type=\"image/png\"") + "b", "ab",
                removals: [.element(Self.element)])
        }
        Self.expectPost(
            "a" + Self.attachment("content-type=\"image/png\" caption=\"c\"") + "b", "ab",
            removals: [.element(Self.element)])
        let withoutRemote = HTMLSanitizer(attachments: [SanitizerFixtures.blob])
        expectSanitized(
            "a" + Self.attachment("url=\"https://e.com/a.png\" content-type=\"image/png\"") + "b", "ab",
            with: withoutRemote)
        Self.expectPost(
            Self.attachment("\(Self.blobSgid) url=\"https://e.com/a.png\" content-type=\"image/png\""),
            Self.attachment("\(Self.blobSgid) content-type=\"image/png\""),
            removals: [.attribute(element: Self.element, name: "url")])
    }

    @Test("content-type is required and checked; presentation, filesize, width, height follow their rules")
    func contentTypeAndValueGrammars() {
        for type in [
            "text/html; charset=x", "application/" + String(repeating: "x", count: 116), "image/", "/png",
            "image",
            "text/*", "*/*", "image/**", "image/png/x", "", "image /png",
        ] {
            Self.expectPost(
                "a" + Self.attachment("\(Self.blobSgid) content-type=\"\(type)\"") + "b", "ab",
                removals: [.element(Self.element)])
        }
        let longest = "application/" + String(repeating: "x", count: 115)
        Self.expectPost(
            Self.attachment("\(Self.blobSgid) content-type=\"\(longest)\""),
            Self.attachment("\(Self.blobSgid) content-type=\"\(longest)\""), removals: [])
        // Lowercasing is not a removal, as for `loading`.
        Self.expectPost(
            Self.attachment("\(Self.blobSgid) content-type=\"IMAGE/PNG\""),
            Self.attachment("\(Self.blobSgid) content-type=\"image/png\""), removals: [])
        // ADR 0075's amendment of 2026-12-16: Lexxy's pasted <img>.
        Self.expectPost(
            Self.attachment("url=\"https://e.com/a.jpg\" content-type=\"Image/*\""),
            Self.attachment("url=\"https://e.com/a.jpg\" content-type=\"image/*\""), removals: [])
        Self.expectPost(
            Self.attachment(
                "\(Self.blobSgid) content-type=\"image/png\" presentation=\"gallery x\" width=\"100%\" "
                    + "height=\"10px\" filesize=\"1e3\""),
            Self.attachment("\(Self.blobSgid) content-type=\"image/png\""),
            removals: ["presentation", "width", "height", "filesize"].map {
                .attribute(element: Self.element, name: $0)
            })
        Self.expectPost(
            Self.attachment("\(Self.blobSgid) content-type=\"image/png\" presentation=\"Gallery\""),
            Self.attachment("\(Self.blobSgid) content-type=\"image/png\""),
            removals: [.attribute(element: Self.element, name: "presentation")])
    }

    @Test("the element is emitted empty: its content goes, unreported when it is kept")
    func emittedEmpty() {
        let kept = Self.attachment("\(Self.blobSgid) content-type=\"image/png\"")
        let open = "<action-text-attachment \(Self.blobSgid) content-type=\"image/png\">"
        for content in [
            "text", "<p>markup</p>", "<script>alert(1)</script>",
            Self.attachment("sgid=\"blob:def\" content-type=\"image/png\"", "inner") + "after-inner",
        ] {
            Self.expectPost(open + content + "</action-text-attachment>after", kept + "after", removals: [])
        }
        // Unterminated: the rest of the input is the element's content (I3).
        Self.expectPost("a" + open + "<p>rest</p>", "a" + kept, removals: [])
        // `/>` does not close it.
        Self.expectPost(
            "<action-text-attachment \(Self.blobSgid) content-type=\"image/png\"/>x</action-text-attachment>y",
            kept + "y", removals: [])
        // A dropped element takes its content too.
        Self.expectPost(
            "a<action-text-attachment sgid=\"nope\"><p>x</p></action-text-attachment>b", "ab",
            removals: [.element(Self.element)])
    }

    @Test(
        "an invalid kind matches nothing",
        arguments: ["Blob", "", String(repeating: "a", count: 33), "a:b", "1blob", "blob-x"])
    func invalidKindMatchesNothing(name: String) {
        let sanitizer = HTMLSanitizer(attachments: [HTMLSanitizer.AttachmentKind(name)])
        let input = "a" + Self.attachment("sgid=\"\(name):abc\" content-type=\"image/png\"") + "b"
        #expect(Array(sanitizer.sanitize(input).value.utf8) == Array("ab".utf8))
        #expect(sanitizer.removals(in: input) == [Removal(kind: .element(Self.element))])
        // A 32-byte name is the longest that matches.
        let longest = String(repeating: "a", count: 32)
        let kept = Self.attachment("sgid=\"\(longest):abc\" content-type=\"image/png\"")
        expectSanitized(kept, kept, with: HTMLSanitizer(attachments: [HTMLSanitizer.AttachmentKind(longest)]))
    }

    @Test("srcset, sizes and decoding are never stored")
    func srcsetSizesDecodingNeverStored() {
        Self.expectPost(
            "<img src=\"/a.png\" srcset=\"/a.png 1x, javascript:alert(1) 2x\" sizes=\"100vw\" decoding=\"async\">",
            "<img src=\"/a.png\">",
            removals: ["srcset", "sizes", "decoding"].map { .attribute(element: "img", name: $0) })
    }

    @Test("the comment preset ignores attachments, tables and figures, exactly as before")
    func commentPresetIgnoresAttachments() {
        let comment = HTMLSanitizer.comment
        let image = Self.attachment(
            "\(Self.blobSgid) previewable=\"true\" url=\"/x/board.png\" alt=\"board.png\" caption=\"The board\" "
                + "content-type=\"image/png\" filename=\"board.png\" filesize=\"48213\" presentation=\"gallery\""
        )
        let xEmbed = Self.attachment(
            "sgid=\"x_post:6760a1f2c3d4e5f6a7b8c9d1\" content-type=\"text/html\" "
                + "content=\"&lt;iframe src=x&gt;&lt;/iframe&gt;\"", "Hello")
        let table =
            "<figure class=\"lexxy-content__table-wrapper\"><table><tbody><tr><th><p>Name</p></th>"
            + "<td><p>alpha</p></td></tr></tbody></table></figure>"
        // Literal expectations: what `.comment` returned before #443.
        for (input, expected) in [
            (image, ""), (xEmbed, "Hello"), (table, "<p>Name</p><p>alpha</p>"),
        ] {
            expectSanitized(input, expected, with: comment)
            let output = comment.sanitize(input).value
            for needle in ["action-text-attachment", "table", "figure", "iframe"] {
                #expect(!output.contains(needle), "\(needle) in \(output)")
            }
        }
        #expect(comment.removals(in: image) == [Removal(kind: .element(Self.element))])
    }

    @Test("without kinds the element is stripped and its text kept, as before")
    func kindsOffIsUnchanged() {
        let input =
            "a" + Self.attachment("\(Self.blobSgid) content-type=\"image/png\"", "text <b>bold</b>") + "b"
        for sanitizer in [HTMLSanitizer(), HTMLSanitizer(embeds: [SanitizerFixtures.youTube])] {
            expectSanitized(input, "atext <b>bold</b>b", with: sanitizer)
            // The stray end tag is not a removal.
            #expect(sanitizer.removals(in: input) == [Removal(kind: .element(Self.element))])
        }
    }

    @Test("at the depth limit the element is dropped; at a small byte limit the output is a fixed point")
    func depthAndByteLimits() {
        let kinds: Set<HTMLSanitizer.AttachmentKind> = [SanitizerFixtures.blob]
        let shallow = HTMLSanitizer(embeds: [], attachments: kinds, maximumDepth: 1, maximumBytes: 1 << 20)
        let kept = Self.attachment("sgid=\"blob:abc\" content-type=\"image/png\"")
        expectSanitized(kept, kept, with: shallow)
        expectSanitized("<p>" + kept + "x</p>", "<p>x</p>", with: shallow)
        #expect(shallow.removals(in: "<p>" + kept + "</p>") == [Removal(kind: .element(Self.element))])

        let small = HTMLSanitizer(embeds: [], attachments: kinds, maximumDepth: 8, maximumBytes: 64)
        let input = "<p>ab</p>" + kept
        let output = small.sanitize(input).value
        #expect(output.utf8.count <= 64)
        #expect(Array(output.utf8) == Array("<p>ab</p>".utf8))
        #expect(small.removals(in: input).last == Removal(kind: .truncated))
        #expect(Array(small.sanitize(output).value.utf8) == Array(output.utf8))
        #expect(small.removals(in: output) == [])
    }
}
