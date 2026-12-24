import Testing

@testable import CumulusView

/// Named cases for each row of ADR 0031's tables and each canonical-form
/// bullet of decision 4.
@Suite("HTMLSanitizer")
struct HTMLSanitizerTests {
    typealias Removal = HTMLSanitizer.Removal
    static let youTube = SanitizerFixtures.youTube
    static let plain = HTMLSanitizer()
    static let post = HTMLSanitizer(embeds: [youTube])

    // MARK: - Elements

    @Test("every kept element round-trips", arguments: SanitizerAllowlist.keptElementNames)
    func keptElement(name: String) {
        if SanitizerAllowlist.voidElementNames.contains(name) {
            expectSanitized("a<\(name)>b", "a<\(name)>b")
        } else {
            expectSanitized("<\(name)>text</\(name)>", "<\(name)>text</\(name)>")
        }
        #expect(Self.plain.removals(in: "<\(name)>x") == [])
    }

    @Test("the kept list is the ADR's 45 names")
    func keptCount() {
        #expect(SanitizerAllowlist.keptElementNames.count == 45)
        #expect(Set(SanitizerAllowlist.keptElementNames).count == 45)
    }

    @Test(
        "elements whose content is not text go with their content",
        arguments: [
            "script", "style", "template", "noscript", "textarea", "title", "xmp", "noembed", "noframes",
            "iframe", "object", "svg", "math", "select",
        ])
    func droppedWithContent(name: String) {
        expectSanitized("a<\(name)>b<p>c</p></\(name)>d", "ad")
        expectSanitized("a<\(name.uppercased()) x=1>b</\(name.uppercased())>d", "ad")
        #expect(Self.plain.removals(in: "a<\(name)>b<p>c</p></\(name)>d") == [Removal(kind: .element(name))])
    }

    @Test("plaintext drops everything after it, and embed is void")
    func plaintextAndEmbed() {
        expectSanitized("a<plaintext>b</plaintext><p>c</p>", "a")
        expectSanitized("a<embed src=\"x.swf\">b</embed>c", "abc")
        #expect(Self.plain.removals(in: "a<embed src=x>b") == [Removal(kind: .element("embed"))])
    }

    @Test("a dropped element with no end tag drops everything after it")
    func droppedUnterminated() {
        expectSanitized("a<script>b<p>c</p>", "a")
        expectSanitized("a<svg><p>c</p>", "a")
        expectSanitized("a<iframe src=x>b", "a")
    }

    @Test("same-name nesting is counted, and foreign roots honour />")
    func nestedDrops() {
        expectSanitized("a<svg><svg></svg>b</svg>c", "ac")
        expectSanitized("a<template><template></template>b</template>c", "ac")
        expectSanitized("a<svg/>b<p>c</p>", "ab<p>c</p>")
        expectSanitized("a<svg><svg/>b</svg>c", "ac")
        expectSanitized("a<math/>b", "ab")
        // template is not foreign: `/>` is ignored, so its content runs to EOF.
        expectSanitized("a<template/>b", "a")
    }

    @Test(
        "other elements lose their tag and keep their content",
        arguments: [
            "strike", "font", "colgroup", "video", "form", "button", "custom-el", "image", "html", "body",
            "q",
        ])
    func stripped(name: String) {
        expectSanitized("a<\(name) class=\"x\">b</\(name)>c", "abc")
        #expect(Self.plain.removals(in: "<\(name) class=x>b</\(name)>") == [Removal(kind: .element(name))])
    }

    @Test("the kept list shares nothing with the elements that switch tokenizer state")
    func noStateSwitchingElementIsKept() {
        #expect(Self.stateSwitching.isDisjoint(with: SanitizerAllowlist.keptElementNames))
        #expect(Self.stateSwitching.isDisjoint(with: SanitizerAllowlist.tableElementNames))
        #expect(Self.stateSwitching.isDisjoint(with: SanitizerAllowlist.formattingElementNames))
    }

    static let stateSwitching: Set<String> = [
        "script", "style", "title", "textarea", "xmp", "iframe", "noembed", "noframes", "noscript",
        "plaintext",
    ]

    // MARK: - Strikethrough and underline (ADR 0093)

    @Test("s and u are kept in rich text with the global attributes only, and never in a comment")
    func formattingElements() {
        #expect(SanitizerAllowlist.formattingElementNames == ["s", "u"])
        for name in SanitizerAllowlist.formattingElementNames {
            expectSanitized(
                "<\(name) class=\"c\" title=\"t\" lang=\"en\" style=\"color:red\" onclick=\"x\" cite=\"/x\">a</\(name)>",
                "<\(name) class=\"c\" title=\"t\" lang=\"en\">a</\(name)>")
            #expect(Self.plain.removals(in: "<\(name)>x</\(name)>") == [])
            #expect(
                HTMLSanitizer.comment.removals(in: "<\(name)>x</\(name)>")
                    == [Removal(kind: .element(name))])
        }
    }

    // MARK: - Tables (ADR 0075 decision 8)

    @Test("every table element round-trips", arguments: SanitizerAllowlist.tableElementNames)
    func tableElement(name: String) {
        expectSanitized(
            "<\(name) class=\"c\" title=\"t\" lang=\"en\">text</\(name)>",
            "<\(name) class=\"c\" title=\"t\" lang=\"en\">text</\(name)>")
        #expect(Self.plain.removals(in: "<\(name)>x</\(name)>") == [])
        #expect(HTMLSanitizer.comment.removals(in: "<\(name)>x</\(name)>") == [Removal(kind: .element(name))])
    }

    @Test("the table list is ADR 0075's eight names, apart from the 45")
    func tableCount() {
        #expect(
            SanitizerAllowlist.tableElementNames == [
                "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption",
            ])
        #expect(
            Set(SanitizerAllowlist.tableElementNames).isDisjoint(with: SanitizerAllowlist.keptElementNames))
        #expect(SanitizerAllowlist.keptElementNames.count == 45)
    }

    @Test(
        "colspan and rowspan take 1 to 4 digits, at most 1000, on th and td only",
        arguments: [
            ("1", true), ("1000", true), ("0999", true), ("2", true), ("1001", false), ("99999", false),
            ("00001", false), ("2x", false), ("", false), (" 2", false), ("-1", false),
        ])
    func spans(value: String, kept: Bool) {
        for cell in ["th", "td"] {
            for name in ["colspan", "rowspan"] {
                let input = "<\(cell) \(name)=\"\(value)\">x</\(cell)>"
                expectSanitized(input, kept ? input : "<\(cell)>x</\(cell)>")
                #expect(
                    Self.plain.removals(in: input)
                        == (kept ? [] : [Removal(kind: .attribute(element: cell, name: name))]))
            }
        }
        for element in ["table", "tr", "p"] {
            expectSanitized(
                "<\(element) colspan=\"2\" rowspan=\"2\">x</\(element)>", "<\(element)>x</\(element)>")
        }
    }

    @Test("T13: table attributes outside the list are dropped; colgroup and col are stripped")
    func tableAttributes() {
        expectSanitized(
            "<table background=\"javascript:alert(1)\" style=\"background:url(x)\"><tr><td style=\"color:red\" "
                + "onmouseover=\"alert(1)\">a</td></tr></table>",
            "<table><tr><td>a</td></tr></table>")
        expectSanitized(
            "<table><colgroup><col style=\"width: 92px;\"><col></colgroup><tr><td>a</td></tr></table>",
            "<table><tr><td>a</td></tr></table>")
        #expect(
            Self.plain.removals(in: "<table background=\"x\" style=\"y\"><td style=\"z\" onmouseover=\"w\">")
                == [
                    Removal(kind: .attribute(element: "table", name: "background")),
                    Removal(kind: .attribute(element: "table", name: "style")),
                    Removal(kind: .attribute(element: "td", name: "style")),
                    Removal(kind: .attribute(element: "td", name: "onmouseover")),
                ])
        #expect(
            Self.plain.removals(in: "<colgroup><col style=\"x\"></colgroup>") == [
                Removal(kind: .element("colgroup")), Removal(kind: .element("col")),
            ])
    }

    // MARK: - Attributes

    @Test(
        "class, title and lang are kept on every kept element", arguments: SanitizerAllowlist.keptElementNames
    )
    func globalAttributes(name: String) {
        let attributes = " class=\"c\" title=\"t\" lang=\"en\""
        if SanitizerAllowlist.voidElementNames.contains(name) {
            expectSanitized("<\(name)\(attributes)>", "<\(name)\(attributes)>")
        } else {
            expectSanitized("<\(name)\(attributes)>x</\(name)>", "<\(name)\(attributes)>x</\(name)>")
        }
    }

    @Test(
        "each per-element attribute is kept on its element and dropped elsewhere",
        arguments: [
            ("a", "href", "/x"), ("img", "src", "/x.png"), ("img", "alt", "x"), ("img", "width", "10"),
            ("img", "height", "10"), ("img", "loading", "lazy"), ("blockquote", "cite", "/x"),
            ("del", "cite", "/x"), ("ins", "cite", "/x"), ("time", "datetime", "2025-01-01"),
            ("del", "datetime", "2025-01-01"), ("ins", "datetime", "2025-01-01"), ("h2", "id", "x"),
            ("h3", "id", "x"), ("h4", "id", "x"),
        ])
    func perElementAttribute(element: String, attribute: String, value: String) {
        let close = element == "img" ? "" : "x</\(element)>"
        expectSanitized(
            "<\(element) \(attribute)=\"\(value)\">\(close)", "<\(element) \(attribute)=\"\(value)\">\(close)"
        )
        expectSanitized("<span \(attribute)=\"\(value)\">x</span>", "<span>x</span>")
        #expect(
            Self.plain.removals(in: "<span \(attribute)=\"\(value)\">x</span>")
                == [Removal(kind: .attribute(element: "span", name: attribute))])
    }

    @Test(
        "dropped attributes: data-*, style, on*, name, target, rel, srcset, xml:lang, abbr, id",
        arguments: [
            "data-turbo-method", "data-controller", "data-action", "data-x", "style", "onclick", "onerror",
            "name", "target", "rel", "srcset", "xml:lang", "abbr", "id", "sgid", "content", "contenteditable",
            "value", "start", "poster", "controls",
        ])
    func droppedAttribute(name: String) {
        expectSanitized("<a href=\"/x\" \(name)=\"v\">x</a>", "<a href=\"/x\">x</a>")
        expectSanitized("<img src=\"/x.png\" \(name)=\"v\">", "<img src=\"/x.png\">")
        #expect(
            Self.plain.removals(in: "<p \(name)=\"v\">x</p>") == [
                Removal(kind: .attribute(element: "p", name: name))
            ])
    }

    @Test("width, height and frameborder take digits only; loading takes lazy or eager")
    func valueRules() {
        expectSanitized("<img width=\"100%\" height=\" 10\">", "<img>")
        expectSanitized("<img width=\"\" height=\"10px\">", "<img>")
        expectSanitized("<img loading=\"LAZY\">", "<img loading=\"lazy\">")
        expectSanitized("<img loading=\"eager\">", "<img loading=\"eager\">")
        expectSanitized("<img loading=\"auto\">", "<img>")
        #expect(
            Self.plain.removals(in: "<img width=\"100%\" loading=\"auto\">") == [
                Removal(kind: .attribute(element: "img", name: "width")),
                Removal(kind: .attribute(element: "img", name: "loading")),
            ])
    }

    @Test("the first occurrence of a name wins before it is validated")
    func firstOccurrenceWins() {
        expectSanitized("<a href=\"javascript:x\" href=\"/ok\">x</a>", "<a>x</a>")
        expectSanitized("<a href=\"/ok\" HREF=\"/second\">x</a>", "<a href=\"/ok\">x</a>")
        #expect(
            Self.plain.removals(in: "<a href=\"javascript:x\" href=\"/ok\">x</a>") == [
                Removal(kind: .attribute(element: "a", name: "href")),
                Removal(kind: .attribute(element: "a", name: "href")),
            ])
    }

    // MARK: - URLs

    @Test(
        "href and cite allow http, https, mailto, tel and no scheme",
        arguments: [
            "http://e.com", "https://e.com/a?b=c#d", "mailto:a@e.com", "tel:+15551234", "/path", "#frag",
            "//e.com/x", "relative/path", "?q=1", "HTTPS://E.COM", "path/with:colon", "",
        ])
    func allowedLinks(url: String) {
        expectSanitized("<a href=\"\(url)\">x</a>", "<a href=\"\(url)\">x</a>")
        expectSanitized(
            "<blockquote cite=\"\(url)\">x</blockquote>", "<blockquote cite=\"\(url)\">x</blockquote>")
    }

    @Test(
        "other schemes fail and the attribute is dropped",
        arguments: [
            "javascript:alert(1)", "JAVASCRIPT:x", "vbscript:x", "data:text/html,x", "file:///etc/passwd",
            "ftp://e.com", "foo:bar", ":x", "java\u{0}script:x", "jav\u{1}ascript:x", "\u{A0}javascript:x",
        ])
    func refusedLinks(url: String) {
        expectSanitized("<a href=\"\(url)\">x</a>", "<a>x</a>")
        #expect(
            Self.plain.removals(in: "<a href=\"\(url)\">x</a>") == [
                Removal(kind: .attribute(element: "a", name: "href"))
            ])
    }

    @Test("img src allows http, https and no scheme; never data:, mailto: or tel:")
    func imageSources() {
        expectSanitized("<img src=\"https://e.com/a.png\">", "<img src=\"https://e.com/a.png\">")
        expectSanitized("<img src=\"files/a.png\">", "<img src=\"files/a.png\">")
        expectSanitized("<img src=\"data:image/png;base64,AAAA\">", "<img>")
        expectSanitized("<img src=\"mailto:a@e.com\">", "<img>")
        expectSanitized("<img src=\"tel:1\">", "<img>")
    }

    @Test("URLs are checked after decoding and emitted as cleaned")
    func urlCleaning() {
        expectSanitized("<a href=\"javascript&colon;x\">x</a>", "<a>x</a>")
        expectSanitized("<a href=\"jav&#x09;ascript:x\">x</a>", "<a>x</a>")
        expectSanitized("<a href=\"&#1;&#32;javascript:x\">x</a>", "<a>x</a>")
        expectSanitized("<a href=\" \thttps://e.com/a\nb \">x</a>", "<a href=\"https://e.com/ab\">x</a>")
        expectSanitized(
            "<a href=\"/a?x=1&amp;y=2&copy=3\">x</a>", "<a href=\"/a?x=1&amp;y=2&amp;copy=3\">x</a>")
    }

    // MARK: - Embeds

    @Test("a matching iframe is kept, emitted empty, with its allowed attributes")
    func matchingIframe() {
        expectSanitized(
            "<iframe src=\"https://www.youtube.com/embed/dQw4w9WgXcQ\" title=\"T\" width=\"560\" height=\"315\""
                + " frameborder=\"0\" allowfullscreen loading=\"lazy\" class=\"c\">fallback <b>x</b></iframe>after",
            "<iframe src=\"https://www.youtube.com/embed/dQw4w9WgXcQ\" title=\"T\" width=\"560\" height=\"315\""
                + " frameborder=\"0\" allowfullscreen=\"\" loading=\"lazy\" class=\"c\"></iframe>after",
            embeds: [Self.youTube])
        #expect(Self.post.removals(in: "<iframe src=\"https://www.youtube.com/embed/abc\">x</iframe>") == [])
    }

    @Test(
        "an iframe whose src is not exactly https://host + prefix + id is dropped",
        arguments: [
            "http://www.youtube.com/embed/abc", "https://www.youtube.com:443/embed/abc",
            "https://user@www.youtube.com/embed/abc", "https://www.youtube.com/embed/abc?autoplay=1",
            "https://www.youtube.com/embed/abc#t=1", "https://www.youtube.com/embed/abc/",
            "https://WWW.YOUTUBE.COM/embed/abc", "https://www.youtube.com/embed/",
            "https://www.youtube.com/embed/" + String(repeating: "a", count: 65),
            "https://www.youtube.com.evil.com/embed/abc", "https://www.youtube.com/EMBED/abc",
            " https://www.youtube.com/embed/abc", "https://www.youtube.com/embed/a%62c",
            "https://www.youtube.com/embed/abc\u{0}", "//www.youtube.com/embed/abc", "javascript:x",
            // ADR 0075 T8
            "https://www.youtube-nocookie.com/embed/x", "https://www.youtube.com/embed/..%2Fx",
        ])
    func refusedIframe(src: String) {
        expectSanitized("a<iframe src=\"\(src)\">b</iframe>c", "ac", embeds: [Self.youTube])
        #expect(
            Self.post.removals(in: "<iframe src=\"\(src)\"></iframe>") == [Removal(kind: .element("iframe"))])
    }

    @Test("T8: srcdoc, sandbox and name are dropped from a kept iframe")
    func keptIframeLosesSrcdoc() {
        let src = "<iframe src=\"https://www.youtube.com/embed/abc\""
        let input =
            src + " srcdoc=\"<script>alert(1)</script>\" sandbox=\"allow-scripts\" name=\"x\"></iframe>"
        expectSanitized(input, src + "></iframe>", embeds: [Self.youTube])
        #expect(
            Self.post.removals(in: input) == [
                Removal(kind: .attribute(element: "iframe", name: "srcdoc")),
                Removal(kind: .attribute(element: "iframe", name: "sandbox")),
                Removal(kind: .attribute(element: "iframe", name: "name")),
            ])
    }

    @Test("ids of 1 and 64 bytes match; the src may be written with references")
    func embedIDBounds() {
        let sixtyFour = String(repeating: "a", count: 64)
        expectSanitized(
            "<iframe src=\"https://www.youtube.com/embed/\(sixtyFour)\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/\(sixtyFour)\"></iframe>", embeds: [Self.youTube])
        expectSanitized(
            "<iframe src=\"https&#58;//www.youtube.com/embed/a_-9Z\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/a_-9Z\"></iframe>", embeds: [Self.youTube])
    }

    @Test("without embeds, or with an unusable one, every iframe is dropped")
    func noEmbeds() {
        let frame = "a<iframe src=\"https://www.youtube.com/embed/abc\"></iframe>b"
        expectSanitized(frame, "ab")
        expectSanitized(frame, "ab", embeds: [HTMLSanitizer.Embed(host: "www.youtube.com", pathPrefix: "")])
        expectSanitized(
            "<iframe src=\"https://www.youtube.comevil/abc\"></iframe>", "",
            embeds: [HTMLSanitizer.Embed(host: "www.youtube.com", pathPrefix: "")])
        expectSanitized(frame, "ab", embeds: [HTMLSanitizer.Embed(host: "", pathPrefix: "/embed/")])
        expectSanitized(
            frame, "ab", embeds: [HTMLSanitizer.Embed(host: "WWW.YOUTUBE.COM", pathPrefix: "/embed/")])
        expectSanitized(
            frame, "ab", embeds: [HTMLSanitizer.Embed(host: "www.youtube.com", pathPrefix: "embed/")])
        // Another usable embed admits its own host only.
        let vimeo = HTMLSanitizer.Embed(host: "player.vimeo.com", pathPrefix: "/video/")
        expectSanitized(frame, "ab", embeds: [vimeo])
        expectSanitized(
            "<iframe src=\"https://player.vimeo.com/video/123\"></iframe>",
            "<iframe src=\"https://player.vimeo.com/video/123\"></iframe>", embeds: [vimeo, Self.youTube])
    }

    @Test("allow keeps only the partial's tokens, joined by '; '")
    func allowFilter() {
        let src = "<iframe src=\"https://www.youtube.com/embed/abc\""
        expectSanitized(
            src + " allow=\"accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; "
                + "picture-in-picture; web-share\"></iframe>",
            src + " allow=\"accelerometer; autoplay; clipboard-write; encrypted-media; gyroscope; "
                + "picture-in-picture; web-share\"></iframe>", embeds: [Self.youTube])
        expectSanitized(
            src + " allow=\"autoplay;camera; microphone ;web-share;\"></iframe>",
            src + " allow=\"autoplay; web-share\"></iframe>", embeds: [Self.youTube])
        expectSanitized(src + " allow=\"camera\"></iframe>", src + "></iframe>", embeds: [Self.youTube])
        #expect(
            Self.post.removals(in: src + " allow=\"autoplay; camera\"></iframe>")
                == [Removal(kind: .attribute(element: "iframe", name: "allow"))])
        #expect(Self.post.removals(in: src + " allow=\"autoplay;web-share\"></iframe>") == [])
    }

    // MARK: - Heading ids

    @Test(
        "heading ids are kept only when they match ^[a-z0-9]+(-[a-z0-9]+)*$",
        arguments: [
            ("getting-started", true), ("a", true), ("step-2", true), ("going-further-2", true),
            ("", false), ("-a", false), ("a-", false), ("a--b", false), ("A", false), ("a b", false),
            ("a_b", false), ("caf\u{E9}", false), ("comments", true),
        ])
    func headingIDs(id: String, kept: Bool) {
        for level in ["h2", "h3", "h4"] {
            expectSanitized(
                "<\(level) id=\"\(id)\">x</\(level)>",
                kept ? "<\(level) id=\"\(id)\">x</\(level)>" : "<\(level)>x</\(level)>")
        }
        expectSanitized("<h1 id=\"\(id)\">x</h1>", "<h1>x</h1>")
    }

    // MARK: - Canonical form (decision 4)

    @Test("names are lowercased, values double-quoted and escaped")
    func lowercaseAndQuoting() {
        expectSanitized("<P CLASS=a TITLE='b \"c\"'>x</P>", "<p class=\"a\" title=\"b &quot;c&quot;\">x</p>")
        expectSanitized("<p title=\"a<b>&amp;c\">x</p>", "<p title=\"a&lt;b&gt;&amp;c\">x</p>")
        expectSanitized("<p title=`x`>y</p>", "<p title=\"`x`\">y</p>")
        expectSanitized("<p class>y</p>", "<p class=\"\">y</p>")
    }

    @Test("void elements are written <br>, not <br/>")
    func voidElements() {
        expectSanitized("a<br/>b<BR />c<hr/><img src=\"/a.png\"/>", "a<br>b<br>c<hr><img src=\"/a.png\">")
        expectSanitized("a</br>b", "ab")
        #expect(Self.plain.removals(in: "a<br/>b<hr />") == [])
    }

    @Test("entities are decoded, then only & < > and U+00A0 re-escaped")
    func entities() {
        expectSanitized(
            "&lt;b&gt; &amp; &quot; &#39; &copy; &nbsp; &#x41;", "&lt;b&gt; &amp; \" ' \u{A9} &nbsp; A")
        expectSanitized("a\u{A0}b", "a&nbsp;b")
        expectSanitized("a > b", "a &gt; b")
        expectSanitized("a < b", "a &lt; b")
        expectSanitized("AT&T &bogus; & ;", "AT&amp;T &amp;bogus; &amp; ;")
    }

    @Test("unclosed elements are closed, stray end tags dropped")
    func balancing() {
        expectSanitized("<p><b>x", "<p><b>x</b></p>")
        expectSanitized("x</p></div>y", "xy")
        expectSanitized("<div><p>a</div>b", "<div><p>a</p></div>b")
        expectSanitized("<b><i>a</b>c</i>", "<b><i>a</i></b>c")
        #expect(Self.plain.removals(in: "<p><b>x</div>") == [])
    }

    @Test("comments, doctypes, CDATA and processing instructions are removed and reported")
    func comments() {
        // CDATA outside foreign content is a bogus comment to the first `>`.
        expectSanitized("a<!-- x -->b<!DOCTYPE html>c<![CDATA[d]]>e<?php x ?>f", "abcef")
        #expect(
            Self.plain.removals(in: "a<!-- x -->b<!DOCTYPE html>c") == [
                Removal(kind: .comment), Removal(kind: .comment),
            ])
    }

    @Test("CR and CRLF become LF; NUL is removed from text and values")
    func newlinesAndNUL() {
        expectSanitized("a\r\nb\rc", "a\nb\nc")
        expectSanitized("a&#13;b", "a\nb")
        expectSanitized("a\u{0}b<p title=\"c\u{0}d\">e</p>", "ab<p title=\"cd\">e</p>")
        #expect(Self.plain.removals(in: "a\r\nb") == [])
    }

    /// PR #237 review, R1: the bytes are still dropped, but `[]` must keep
    /// meaning "nothing lost".
    @Test("a tag cut off by the end of input is dropped with the rest of the input, and reported")
    func tagCutOffByEndOfInput() {
        let quoted = "keep <p title=\"oops>rest <b>bold</b> end"
        expectSanitized(quoted, "keep ")
        #expect(Self.plain.removals(in: quoted) == [Removal(kind: .element("p"))])
        let unquoted = "<img src=x onerror=alert(1)//"
        expectSanitized(unquoted, "")
        #expect(Self.plain.removals(in: unquoted) == [Removal(kind: .element("img"))])
        // An end tag cut off the same way, and a bare name at the end.
        expectSanitized("a</p title=\"x>b", "a")
        #expect(Self.plain.removals(in: "a</p title=\"x>b") == [Removal(kind: .element("p"))])
        #expect(Self.plain.removals(in: "a<div") == [Removal(kind: .element("div"))])
        // Inside content that is dropped anyway, only the dropped element is reported.
        #expect(Self.plain.removals(in: "<svg><a title=\"x") == [Removal(kind: .element("svg"))])
    }

    @Test("removals come in document order, one per occurrence")
    func removalOrder() {
        #expect(
            Self.plain.removals(in: "<q>a</q><p onclick=x style=y>b</p><!--c--><script>d</script><q>e</q>")
                == [
                    Removal(kind: .element("q")),
                    Removal(kind: .attribute(element: "p", name: "onclick")),
                    Removal(kind: .attribute(element: "p", name: "style")),
                    Removal(kind: .comment),
                    Removal(kind: .element("script")),
                    Removal(kind: .element("q")),
                ])
    }

    // MARK: - Limits

    @Test("nesting deeper than 256 is flattened and reported once per element")
    func depthLimit() {
        func nested(_ count: Int) -> String {
            String(repeating: "<div>", count: count) + "x" + String(repeating: "</div>", count: count)
        }
        let output257 = Self.plain.sanitize(nested(257)).value
        #expect(Array(output257.utf8) == Array(nested(256).utf8))
        #expect(Self.plain.removals(in: nested(257)) == [Removal(kind: .element("div"))])
        #expect(
            Self.plain.removals(in: nested(300))
                == Array(repeating: Removal(kind: .element("div")), count: 44))
        #expect(
            CanonicalGrammarChecker.violations(in: Self.plain.sanitize(nested(300)).value, embeds: []) == [])
        // A void element at the limit is still written.
        expectSanitized(
            String(repeating: "<p>", count: 256) + "<br>",
            String(repeating: "<p>", count: 256) + "<br>" + String(repeating: "</p>", count: 256))
    }

    @Test("input over the limit is cut at a token boundary, closed and reported")
    func inputLimit() {
        let small = HTMLSanitizer(embeds: [], maximumDepth: 256, maximumBytes: 32)
        let input = "<p>0123456789</p><p class=\"abcdefghij\">x</p>"
        let output = small.sanitize(input).value
        #expect(Array(output.utf8) == Array("<p>0123456789</p>".utf8))
        // The cut leaves `<p class="abcde` unfinished: that is the truncation,
        // reported once, not also as a tag cut off by the end of input.
        #expect(small.removals(in: input) == [Removal(kind: .truncated)])
        #expect(small.removals(in: output) == [])
        // A cut inside a multi-byte scalar backs off to the scalar's start.
        let wide = HTMLSanitizer(embeds: [], maximumDepth: 256, maximumBytes: 5)
        #expect(Array(wide.sanitize("ab\u{1F600}c").value.utf8) == Array("ab".utf8))
    }

    @Test("text that grows past the limit through escaping is cut and is still a fixed point")
    func outputLimit() {
        let small = HTMLSanitizer(embeds: [], maximumDepth: 256, maximumBytes: 30)
        let input = "<p>" + String(repeating: "<", count: 20) + "</p>"
        let output = small.sanitize(input).value
        #expect(output.utf8.count <= 30)
        #expect(Array(output.utf8) == Array(("<p>" + String(repeating: "&lt;", count: 5) + "</p>").utf8))
        #expect(small.removals(in: input).last == Removal(kind: .truncated))
        #expect(Array(small.sanitize(output).value.utf8) == Array(output.utf8))
        #expect(small.removals(in: output) == [])
    }

    @Test("a 4 MiB realistic body is sanitized in linear time", .timeLimit(.minutes(1)))
    func realLimit() {
        let paragraph =
            "<h2 id=\"a-heading\">A heading</h2><p>Some <strong>bold</strong> and <a href=\"https://e.com/?a=1&amp;b=2\">"
            + "a link</a> &amp; text.</p><figure><img src=\"files/a.png\" alt=\"A\" loading=\"lazy\"><figcaption>"
            + "Caption</figcaption></figure>\n"
        let body = String(repeating: paragraph, count: HTMLSanitizer.maximumBytes / paragraph.utf8.count + 10)
        let output = Self.plain.sanitize(body).value
        #expect(output.utf8.count <= HTMLSanitizer.maximumBytes)
        #expect(Self.plain.removals(in: body).last == Removal(kind: .truncated))
        #expect(Self.plain.removals(in: output) == [])
    }

    /// From the plan's regression list; it lives here rather than in
    /// `regressions.jsonl` because its `expected` would be 4 MiB.
    @Test("2 MiB of < is cut to fit the limit and stays a fixed point", .timeLimit(.minutes(1)))
    func twoMiBOfLessThan() {
        let input = String(repeating: "<", count: 2 * 1024 * 1024)
        let output = Self.plain.sanitize(input).value
        #expect(output.utf8.count == HTMLSanitizer.maximumBytes)
        #expect(output.utf8.allSatisfy { "&lt;".utf8.contains($0) })
        #expect(Self.plain.removals(in: input) == [Removal(kind: .truncated)])
        #expect(Array(Self.plain.sanitize(output).value.utf8) == Array(output.utf8))
        #expect(Self.plain.removals(in: output) == [])
    }

    @Test("100,000 attributes on one tag", .timeLimit(.minutes(1)))
    func manyAttributes() {
        var tag = "<p"
        for index in 0..<100_000 {
            tag += " a\(index)=\"v\""
        }
        tag += " class=\"k\">x</p>"
        expectSanitized(tag, "<p class=\"k\">x</p>")
        #expect(Self.plain.removals(in: tag).count == 100_000)
    }
}
