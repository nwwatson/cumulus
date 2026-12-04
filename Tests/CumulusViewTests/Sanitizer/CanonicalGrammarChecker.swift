import Testing

/// The definition of "inert" for the sanitizer's tests: a recogniser for the
/// output grammar of ADR 0031 decision 1, written from the ADR and sharing
/// no code with the sanitizer (not its tokenizer, allowlist, entity table or
/// URL check). If the sanitizer and this checker agree, two independent
/// readings of the ADR agree.
///
/// Accepted output is exactly:
///
/// - text in which `<` and `>` never occur and every `&` begins one of
///   `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&nbsp;`;
/// - start tags `<name( attr="value")*>` and end tags `</name>`, names in
///   lowercase and in this file's own copy of the allowlist, values with no
///   `"`, `<` or `>` and the same rule for `&`;
/// - attributes allowed for their element, never `on*`, `data-*`, `style`,
///   `name`, `srcset` or `target`, never repeated;
/// - `href`, `src` and `cite` whose value, decoded with the five entities
///   above, passes this file's own scheme check;
/// - balanced tags, `<iframe …>` followed at once by `</iframe>`, depth at
///   most 256.
///
/// It works on UTF-8 bytes, like the sanitizer, because `Character`
/// scanning would miss a `<` followed by a combining mark.
enum CanonicalGrammarChecker {
    static let maximumDepth = 256

    /// Written out again here, on purpose, rather than read from
    /// `SanitizerAllowlist`.
    static let elements: Set<String> = [
        "a", "abbr", "acronym", "address", "b", "big", "blockquote", "br", "cite", "code", "dd", "del",
        "dfn", "div", "dl", "dt", "em", "figcaption", "figure", "h1", "h2", "h3", "h4", "h5", "h6", "hr",
        "i", "img", "ins", "kbd", "li", "mark", "ol", "p", "pre", "samp", "small", "span", "strong", "sub",
        "sup", "time", "tt", "ul", "var", "iframe",
    ]
    static let voidElements: Set<String> = ["br", "hr", "img"]
    static let everywhere: Set<String> = ["class", "title", "lang"]
    static let perElement: [String: Set<String>] = [
        "a": ["href"],
        "img": ["src", "alt", "width", "height", "loading"],
        "blockquote": ["cite"],
        "del": ["cite", "datetime"],
        "ins": ["cite", "datetime"],
        "time": ["datetime"],
        "h2": ["id"], "h3": ["id"], "h4": ["id"],
        "iframe": ["src", "width", "height", "frameborder", "allowfullscreen", "loading", "allow"],
    ]
    static let forbiddenNames: Set<String> = ["style", "name", "srcset", "target"]
    static let entities = ["&amp;", "&lt;", "&gt;", "&quot;", "&nbsp;"].map { Array($0.utf8) }

    /// Every way `output` breaks the grammar; empty when it is inert.
    static func violations(in output: String) -> [String] {
        let bytes = Array(output.utf8)
        var problems: [String] = []
        var stack: [String] = []
        var index = 0
        var previousWasIframeStart = false
        while index < bytes.count {
            if previousWasIframeStart {
                if !bytes[index...].starts(with: Array("</iframe>".utf8)) {
                    problems.append("iframe has content")
                }
                previousWasIframeStart = false
            }
            let byte = bytes[index]
            if byte == UInt8(ascii: ">") {
                problems.append("raw > in text at \(index)")
                index += 1
                continue
            }
            if byte == UInt8(ascii: "&") {
                if !entities.contains(where: { bytes[index...].starts(with: $0) }) {
                    problems.append("bare & in text at \(index)")
                }
                index += 1
                continue
            }
            if byte != UInt8(ascii: "<") {
                index += 1
                continue
            }
            guard let close = bytes[index...].firstIndex(of: UInt8(ascii: ">")) else {
                problems.append("unterminated < at \(index)")
                break
            }
            let tag = Array(bytes[(index + 1)..<close])
            index = close + 1
            if tag.first == UInt8(ascii: "/") {
                let name = String(decoding: tag.dropFirst(), as: UTF8.self)
                if !isName(Array(tag.dropFirst())) { problems.append("bad end tag </\(name)>") }
                if stack.last != name {
                    problems.append("unbalanced </\(name)>, open: \(stack.last ?? "none")")
                } else {
                    stack.removeLast()
                }
                continue
            }
            problems += checkStartTag(tag, stack: &stack)
            if stack.last == "iframe" { previousWasIframeStart = true }
            if stack.count > maximumDepth { problems.append("depth \(stack.count)") }
        }
        if !stack.isEmpty { problems.append("unclosed: \(stack.joined(separator: " "))") }
        return problems
    }

    private static func checkStartTag(_ tag: [UInt8], stack: inout [String]) -> [String] {
        var problems: [String] = []
        var cursor = 0
        while cursor < tag.count, tag[cursor] != UInt8(ascii: " ") { cursor += 1 }
        let nameBytes = Array(tag[..<cursor])
        let name = String(decoding: nameBytes, as: UTF8.self)
        guard isName(nameBytes), elements.contains(name) else {
            return ["element <\(name)> not allowed"]
        }
        let allowed = everywhere.union(perElement[name] ?? [])
        var seen: Set<String> = []
        // ( attr="value")*
        while cursor < tag.count {
            guard tag[cursor] == UInt8(ascii: " ") else {
                problems.append("<\(name)>: expected a space at \(cursor)")
                break
            }
            cursor += 1
            let nameStart = cursor
            while cursor < tag.count, tag[cursor] != UInt8(ascii: "=") { cursor += 1 }
            let attribute = String(decoding: tag[nameStart..<cursor], as: UTF8.self)
            guard cursor + 1 < tag.count, tag[cursor + 1] == UInt8(ascii: "\"") else {
                problems.append("<\(name)>: \(attribute) is not =\"…\"")
                break
            }
            let valueStart = cursor + 2
            guard let valueEnd = tag[valueStart...].firstIndex(of: UInt8(ascii: "\"")) else {
                problems.append("<\(name)>: unterminated value")
                break
            }
            let value = Array(tag[valueStart..<valueEnd])
            cursor = valueEnd + 1
            if !allowed.contains(attribute) || attribute.hasPrefix("on") || attribute.hasPrefix("data-")
                || forbiddenNames.contains(attribute)
            {
                problems.append("<\(name)>: attribute \(attribute) not allowed")
            }
            if !seen.insert(attribute).inserted { problems.append("<\(name)>: duplicate \(attribute)") }
            if value.contains(UInt8(ascii: "<")) || value.contains(UInt8(ascii: ">")) {
                problems.append("<\(name)>: < or > in \(attribute)")
            }
            for (offset, byte) in value.enumerated() where byte == UInt8(ascii: "&") {
                if !entities.contains(where: { value[offset...].starts(with: $0) }) {
                    problems.append("<\(name)>: bare & in \(attribute)")
                }
            }
            if ["href", "src", "cite"].contains(attribute),
                !urlIsAllowed(value, attribute: attribute, on: name)
            {
                problems.append("<\(name)>: \(attribute)=\"\(String(decoding: value, as: UTF8.self))\"")
            }
        }
        if !voidElements.contains(name) { stack.append(name) }
        return problems
    }

    /// Decodes the five entities, strips what the URL parser strips and
    /// checks the scheme, independently of `SanitizerURL`.
    static func urlIsAllowed(_ raw: [UInt8], attribute: String, on element: String) -> Bool {
        var decoded = String(decoding: raw, as: UTF8.self)
        for (entity, character) in [
            ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&nbsp;", "\u{A0}"), ("&amp;", "&"),
        ] {
            decoded = decoded.replacingAll(entity, with: character)
        }
        var bytes = Array(decoded.utf8).filter { $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }
        while let first = bytes.first, first <= 0x20 { bytes.removeFirst() }
        while let last = bytes.last, last <= 0x20 { bytes.removeLast() }
        if element == "iframe" {
            return bytes.starts(with: Array("https://".utf8))
        }
        let schemes: Set<String> =
            element == "img" ? ["http", "https"] : ["http", "https", "mailto", "tel"]
        guard let colon = bytes.firstIndex(of: UInt8(ascii: ":")) else { return true }
        if let delimiter = bytes.firstIndex(where: { [0x2F, 0x3F, 0x23].contains($0) }), delimiter < colon {
            return true
        }
        return schemes.contains(String(decoding: bytes[..<colon], as: UTF8.self).lowercased())
    }

    private static func isName(_ bytes: [UInt8]) -> Bool {
        !bytes.isEmpty
            && bytes.allSatisfy {
                (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
                    || (UInt8(ascii: "1")...UInt8(ascii: "6")).contains($0)
            }
    }
}

extension String {
    /// Byte-wise replacement, so it does not depend on Foundation or on
    /// grapheme boundaries.
    fileprivate func replacingAll(_ target: String, with replacement: String) -> String {
        let source = Array(utf8)
        let needle = Array(target.utf8)
        var result: [UInt8] = []
        var index = 0
        while index < source.count {
            if source[index...].starts(with: needle) {
                result += Array(replacement.utf8)
                index += needle.count
            } else {
                result.append(source[index])
                index += 1
            }
        }
        return String(decoding: result, as: UTF8.self)
    }
}

/// Without these, a checker that accepts everything would pass the corpus.
@Suite("HTMLSanitizer grammar checker")
struct CanonicalGrammarCheckerTests {
    @Test(
        "rejects outputs that are not inert",
        arguments: [
            "<script>alert(1)</script>",
            "<p onclick=\"x\">a</p>",
            "<a href=\"javascript:x\">a</a>",
            "<a href=\"jav&#x09;ascript:x\">a</a>",
            "<a href=\"JaVaScRiPt:x\">a</a>",
            "<a href=\" javascript:x\">a</a>",
            "<img src=\"data:image/png;base64,AAAA\">",
            "<p>a",
            "<p>a</div>",
            "</p>",
            "a < b",
            "a > b",
            "a & b",
            "<p title=\"a\"b\">x</p>",
            "<p title=x>a</p>",
            "<p title='x'>a</p>",
            "<p data-turbo-method=\"delete\">a</p>",
            "<p style=\"x\">a</p>",
            "<a name=\"x\">a</a>",
            "<a href=\"/\" target=\"_blank\">a</a>",
            "<img srcset=\"a.png 2x\">",
            "<p id=\"x\">a</p>",
            "<p class=\"a\" class=\"b\">a</p>",
            "<P>a</P>",
            "<br/>",
            "<iframe src=\"https://www.youtube.com/embed/x\">a</iframe>",
            "<iframe src=\"https://www.youtube.com/embed/x\"><p></p></iframe>",
            "<svg></svg>",
            "<!-- x -->",
            "<\u{338}script>",
            "<p title=\"&#106;\">a</p>",
        ])
    func rejects(output: String) {
        #expect(!CanonicalGrammarChecker.violations(in: output).isEmpty, "\(output)")
    }

    @Test(
        "accepts canonical outputs",
        arguments: [
            "",
            "plain &amp; &lt;b&gt; &nbsp; \"quoted\" 'single'",
            "<p class=\"x\" title=\"a &quot;b&quot; &amp; c\">a<br>b</p>",
            "<a href=\"https://example.com/?a=1&amp;b=2\">x</a>",
            "<a href=\"/relative\">x</a><a href=\"#frag\">y</a><a href=\"mailto:a@b.c\">z</a>",
            "<img src=\"files/a.png\" alt=\"\" loading=\"lazy\">",
            "<h2 id=\"getting-started\">x</h2>",
            "<iframe src=\"https://www.youtube.com/embed/abc\" allowfullscreen=\"\"></iframe>",
        ])
    func accepts(output: String) {
        #expect(CanonicalGrammarChecker.violations(in: output) == [], "\(output)")
    }

    @Test("depth is at most 256")
    func depth() {
        let deep = String(repeating: "<div>", count: 257) + String(repeating: "</div>", count: 257)
        let limit = String(repeating: "<div>", count: 256) + String(repeating: "</div>", count: 256)
        #expect(!CanonicalGrammarChecker.violations(in: deep).isEmpty)
        #expect(CanonicalGrammarChecker.violations(in: limit) == [])
    }
}
