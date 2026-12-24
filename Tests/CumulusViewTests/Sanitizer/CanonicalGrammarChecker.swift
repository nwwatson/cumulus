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
///   `&amp;`, `&lt;`, `&gt;`, `&quot;`, `&nbsp;`, and with no NUL anywhere;
/// - start tags `<name( attr="value")*>` and end tags `</name>`, names in
///   lowercase and in this file's own copy of the allowlist, values with no
///   `"`, `<` or `>` and the same rule for `&`;
/// - attributes allowed for their element, never `on*`, `data-*`, `style`,
///   `name`, `srcset` or `target`, never repeated;
/// - `href`, `src` and `cite` whose value, decoded with the five entities
///   above, passes this file's own scheme check;
/// - `id` (on `h2`–`h4`) matching `^[a-z0-9]+(-[a-z0-9]+)*$`; `width`,
///   `height` and `frameborder` of ASCII digits only; `loading` of `lazy` or
///   `eager`; `allow` of tokens from the YouTube partial's list, joined by
///   `; `;
/// - `<iframe>` only when the sanitizer had embeds, and only with a `src`
///   that is exactly `https://` + an embed's host + its path prefix + an id
///   of 1–64 bytes from `[A-Za-z0-9_-]`;
/// - balanced tags, `<iframe …>` followed at once by `</iframe>`, depth at
///   most 256;
/// - tables (ADR 0075 decision 8): `table thead tbody tfoot tr th td
///   caption`, with `colspan`/`rowspan` on `th`/`td` of 1 to 4 digits and at
///   most 1000;
/// - `<action-text-attachment …>` (ADR 0075 decision 2) only when the
///   sanitizer had attachment kinds, followed at once by its end tag, with
///   only `sgid content-type url caption alt filename filesize width height
///   presentation` (no `class`, `title` or `lang`); `content-type` required,
///   `type/subtype` from `[a-z0-9.+-]` of at most 127 bytes, or exactly
///   `image/*` (the amendment of 2026-12-16); `sgid` of a listed kind other
///   than `remote_image`, `:` and 1–64 bytes of `[A-Za-z0-9_-]`; without
///   `sgid`, `remote_image` listed and a non-empty `url` with an image
///   scheme; never `url` with `sgid`; `presentation` exactly `gallery`.
///
/// The comment grammar (ADR 0065) is narrower, with its own lists typed
/// again from that ADR: the 15 elements of Prose's `ALLOWED_TAGS` (`br` the
/// only void one), `title` everywhere and `href` on `a`, no `iframe`, and
/// every `<a` starting with exactly ` rel="nofollow noopener"` then
/// ` target="_blank"`. `rel` and `target` anywhere else are violations.
///
/// It works on UTF-8 bytes, like the sanitizer, because `Character`
/// scanning would miss a `<` followed by a combining mark.
enum CanonicalGrammarChecker {
    static let maximumDepth = 256

    /// The checker's own copy of an `HTMLSanitizer.Embed`: the same two
    /// strings, read with this file's own matching rule.
    struct Embed {
        let host: String
        let pathPrefix: String
    }

    /// Which output grammar to check against.
    enum Grammar {
        /// ADR 0031: the rich-text grammar, with the embeds the sanitizer
        /// was given, and (ADR 0075) the attachment kind names it was given.
        case richText(embeds: [Embed], attachments: [String] = [])
        /// ADR 0065: the comment preset's grammar.
        case comment
    }

    /// Written out again here, on purpose, rather than read from
    /// `SanitizerAllowlist`.
    static let elements: Set<String> = [
        "a", "abbr", "acronym", "address", "b", "big", "blockquote", "br", "cite", "code", "dd", "del",
        "dfn", "div", "dl", "dt", "em", "figcaption", "figure", "h1", "h2", "h3", "h4", "h5", "h6", "hr",
        "i", "img", "ins", "kbd", "li", "mark", "ol", "p", "pre", "samp", "small", "span", "strong", "sub",
        "sup", "time", "tt", "ul", "var", "iframe",
        // ADR 0075 decision 8
        "table", "thead", "tbody", "tfoot", "tr", "th", "td", "caption",
        // ADR 0093
        "s", "u",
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
        "th": ["colspan", "rowspan"], "td": ["colspan", "rowspan"],
        "iframe": ["src", "width", "height", "frameborder", "allowfullscreen", "loading", "allow"],
    ]
    static let forbiddenNames: Set<String> = ["style", "name", "srcset", "target"]
    static let digitAttributes: Set<String> = ["width", "height", "frameborder", "filesize"]
    /// ADR 0075 decision 2, written out again here.
    static let attachmentElement = "action-text-attachment"
    static let attachmentAttributes: Set<String> = [
        "sgid", "content-type", "url", "caption", "alt", "filename", "filesize", "width", "height",
        "presentation",
    ]
    static let loadingValues: Set<String> = ["lazy", "eager"]
    static let allowTokens: Set<String> = [
        "accelerometer", "autoplay", "clipboard-write", "encrypted-media", "gyroscope",
        "picture-in-picture", "web-share",
    ]
    static let entities = ["&amp;", "&lt;", "&gt;", "&quot;", "&nbsp;"].map { Array($0.utf8) }

    /// ADR 0065 decision 2, written out again here rather than read from
    /// `SanitizerAllowlist`.
    static let commentElements: Set<String> = [
        "p", "strong", "em", "a", "code", "pre", "ul", "ol", "li", "blockquote", "br", "h1", "h2", "h3",
        "del",
    ]
    static let commentVoidElements: Set<String> = ["br"]
    static let commentEverywhere: Set<String> = ["title"]
    static let commentPerElement: [String: Set<String>] = ["a": ["href"]]
    /// ADR 0065 decision 3: the first two attributes of every `a`, in order.
    static let commentLinkPrefix: [(name: String, value: String)] = [
        ("rel", "nofollow noopener"), ("target", "_blank"),
    ]

    /// Every way `output` breaks the rich-text grammar; empty when it is
    /// inert. `embeds` are the ones the sanitizer that wrote `output` was
    /// given: with none, any `<iframe>` is a violation.
    static func violations(in output: String, embeds: [Embed]) -> [String] {
        violations(in: output, grammar: .richText(embeds: embeds))
    }

    /// Every way `output` breaks `grammar`; empty when it is inert.
    static func violations(in output: String, grammar: Grammar) -> [String] {
        let bytes = Array(output.utf8)
        var problems: [String] = []
        // NUL only. The sanitizer writes other C0 controls through as text
        // (corpus `dompurify-L183`, `entity-control-reference`), so the review's
        // wider rule would reject real output; that is an open question for
        // PR #237, not something to settle by loosening a corpus expectation.
        if bytes.contains(0) { problems.append("NUL in output") }
        var stack: [String] = []
        var index = 0
        // The end tag that must follow at once: an iframe's or an attachment's.
        var requiredEnd: String?
        while index < bytes.count {
            if let end = requiredEnd {
                if !bytes[index...].starts(with: Array(end.utf8)) {
                    problems.append("\(end) does not follow at once: the element has content")
                }
                requiredEnd = nil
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
                if !isName(Array(tag.dropFirst())) && name != attachmentElement {
                    problems.append("bad end tag </\(name)>")
                }
                if stack.last != name {
                    problems.append("unbalanced </\(name)>, open: \(stack.last ?? "none")")
                } else {
                    stack.removeLast()
                }
                continue
            }
            let depthBefore = stack.count
            problems += checkStartTag(tag, grammar: grammar, stack: &stack)
            if stack.count > depthBefore, let last = stack.last, last == "iframe" || last == attachmentElement
            {
                requiredEnd = "</\(last)>"
            }
            if stack.count > maximumDepth { problems.append("depth \(stack.count)") }
        }
        if !stack.isEmpty { problems.append("unclosed: \(stack.joined(separator: " "))") }
        return problems
    }

    private static func checkStartTag(_ tag: [UInt8], grammar: Grammar, stack: inout [String]) -> [String] {
        var problems: [String] = []
        var cursor = 0
        while cursor < tag.count, tag[cursor] != UInt8(ascii: " ") { cursor += 1 }
        let nameBytes = Array(tag[..<cursor])
        let name = String(decoding: nameBytes, as: UTF8.self)
        let embeds: [Embed]
        var kinds: [String] = []
        let allowed: Set<String>
        let isVoid: Bool
        let isComment: Bool
        switch grammar {
        case .richText(let richTextEmbeds, let attachmentKinds):
            embeds = richTextEmbeds
            kinds = attachmentKinds
            if name == attachmentElement {
                // The one allowed name with `-`, and only with kinds.
                guard !attachmentKinds.isEmpty else { return ["<\(name)> with no attachment kinds"] }
                allowed = attachmentAttributes
            } else {
                guard isName(nameBytes), elements.contains(name) else {
                    return ["element <\(name)> not allowed"]
                }
                allowed = everywhere.union(perElement[name] ?? [])
            }
            isVoid = voidElements.contains(name)
            isComment = false
        case .comment:
            guard isName(nameBytes), commentElements.contains(name) else {
                return ["element <\(name)> not allowed"]
            }
            embeds = []
            allowed = commentEverywhere.union(commentPerElement[name] ?? [])
            isVoid = commentVoidElements.contains(name)
            isComment = true
        }
        if name == "iframe", embeds.isEmpty {
            problems.append("<iframe> with no embeds")
        }
        var seen: Set<String> = []
        var values: [String: [UInt8]] = [:]
        var order: [String] = []
        var position = 0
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
            if values[attribute] == nil { values[attribute] = value }
            cursor = valueEnd + 1
            defer { position += 1 }
            order.append(attribute)
            // The comment grammar's fixed `rel` and `target`: only as the
            // first two attributes of an `a`, with exactly these values.
            let isFixedLinkAttribute =
                isComment && name == "a" && position < commentLinkPrefix.count
                && commentLinkPrefix[position].name == attribute
            if isFixedLinkAttribute {
                if value != Array(commentLinkPrefix[position].value.utf8) {
                    problems.append("<a>: \(attribute)=\"\(String(decoding: value, as: UTF8.self))\"")
                }
            } else if !allowed.contains(attribute) || attribute.hasPrefix("on")
                || attribute.hasPrefix("data-") || forbiddenNames.contains(attribute)
                || (isComment && (attribute == "rel" || attribute == "target"))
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
            let text = String(decoding: value, as: UTF8.self)
            if name == "iframe", attribute == "src" {
                if !embeds.contains(where: { matchesEmbed(value, $0) }) {
                    problems.append("<iframe>: src=\"\(text)\" matches no embed")
                }
            } else if ["href", "src", "cite"].contains(attribute)
                || (name == attachmentElement && attribute == "url"),
                !urlIsAllowed(value, attribute: attribute, on: name)
            {
                problems.append("<\(name)>: \(attribute)=\"\(text)\"")
            }
            if name == attachmentElement {
                problems += attachmentValueProblems(attribute, value)
            } else if !valueIsAllowed(value, attribute: attribute) {
                problems.append("<\(name)>: \(attribute)=\"\(text)\" is not a valid value")
            }
        }
        if name == "iframe", !seen.contains("src") { problems.append("<iframe> without src") }
        if name == attachmentElement {
            problems += attachmentReferenceProblems(values, kinds: kinds)
        }
        if isComment, name == "a" {
            if Array(order.prefix(commentLinkPrefix.count)) != commentLinkPrefix.map(\.name) {
                problems.append("<a> does not start with rel then target")
            }
        }
        if !isVoid { stack.append(name) }
        return problems
    }

    /// `id`, `width`, `height`, `frameborder`, `loading` and `allow`; any
    /// other attribute's value is checked only for escaping, above.
    static func valueIsAllowed(_ value: [UInt8], attribute: String) -> Bool {
        let text = String(decoding: value, as: UTF8.self)
        switch attribute {
        case "id":
            // ^[a-z0-9]+(-[a-z0-9]+)*$
            let runs = value.split(separator: UInt8(ascii: "-"), omittingEmptySubsequences: false)
            return runs.allSatisfy { run in
                !run.isEmpty
                    && run.allSatisfy {
                        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
                            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                    }
            }
        case _ where digitAttributes.contains(attribute):
            return !value.isEmpty && value.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
        case "loading":
            return loadingValues.contains(text)
        case "colspan", "rowspan":
            // ADR 0075 decision 8: digits, at most 1000; 1 to 4 bytes.
            guard (1...4).contains(value.count),
                value.allSatisfy({ (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) })
            else { return false }
            return Int(text).map { $0 <= 1000 } ?? false
        case "allow":
            // token *( "; " token ), split on bytes.
            let parts = value.split(separator: UInt8(ascii: ";"), omittingEmptySubsequences: false)
            for (offset, part) in parts.enumerated() {
                var token = part[...]
                if offset > 0 {
                    guard token.first == UInt8(ascii: " ") else { return false }
                    token = token.dropFirst()
                }
                guard allowTokens.contains(String(decoding: token, as: UTF8.self)) else { return false }
            }
            return true
        default:
            return true
        }
    }

    /// ADR 0075 decision 2's value rules for one attribute of the element.
    static func attachmentValueProblems(_ attribute: String, _ value: [UInt8]) -> [String] {
        let text = String(decoding: value, as: UTF8.self)
        let ok: Bool
        switch attribute {
        case "content-type":
            ok = isContentType(value)
        case "filesize", "width", "height":
            ok = !value.isEmpty && value.allSatisfy { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
        case "presentation":
            ok = text == "gallery"
        default:
            ok = true
        }
        return ok ? [] : ["<\(attachmentElement)>: \(attribute)=\"\(text)\" is not a valid value"]
    }

    /// `type/subtype`, both from `[a-z0-9.+-]`, at most 127 bytes, or
    /// exactly `image/*`.
    static func isContentType(_ value: [UInt8]) -> Bool {
        if value == Array("image/*".utf8) { return true }
        let parts = value.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: false)
        return value.count <= 127 && parts.count == 2
            && parts.allSatisfy { part in
                !part.isEmpty
                    && part.allSatisfy {
                        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
                            || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                            || [UInt8(ascii: "."), UInt8(ascii: "+"), UInt8(ascii: "-")].contains($0)
                    }
            }
    }

    /// The element's reference: a `sgid` of a listed kind, or a remote image.
    static func attachmentReferenceProblems(_ values: [String: [UInt8]], kinds: [String]) -> [String] {
        var problems: [String] = []
        if values["content-type"] == nil { problems.append("<\(attachmentElement)> without content-type") }
        if let sgid = values["sgid"] {
            if values["url"] != nil { problems.append("<\(attachmentElement)>: url with sgid") }
            let parts = sgid.split(separator: UInt8(ascii: ":"), omittingEmptySubsequences: false)
            let kind = String(decoding: parts.first ?? [], as: UTF8.self)
            let validID =
                parts.count == 2 && (1...64).contains(parts[1].count)
                && parts[1].allSatisfy {
                    (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
                        || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0)
                        || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                        || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "-")
                }
            if !validID || kind == "remote_image" || !kinds.contains(kind) {
                problems.append("<\(attachmentElement)>: sgid=\"\(String(decoding: sgid, as: UTF8.self))\"")
            }
        } else {
            if !kinds.contains("remote_image") {
                problems.append("<\(attachmentElement)>: no sgid, no remote_image")
            }
            let url = values["url"].map { String(decoding: $0, as: UTF8.self) } ?? ""
            if url.utf8.allSatisfy({ $0 <= 0x20 }) {
                problems.append("<\(attachmentElement)>: no sgid and no url")
            }
        }
        return problems
    }

    /// `https://` + host + path prefix + 1–64 bytes of `[A-Za-z0-9_-]`, and
    /// nothing else. An embed whose host is empty or not `[a-z0-9.-]`, or
    /// whose prefix does not start with `/`, matches nothing.
    static func matchesEmbed(_ value: [UInt8], _ embed: Embed) -> Bool {
        let host = Array(embed.host.utf8)
        let usableHost =
            !host.isEmpty
            && host.allSatisfy {
                (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
                    || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                    || $0 == UInt8(ascii: ".") || $0 == UInt8(ascii: "-")
            }
        guard usableHost, embed.pathPrefix.utf8.first == UInt8(ascii: "/") else { return false }
        let prefix = Array("https://".utf8) + host + Array(embed.pathPrefix.utf8)
        guard value.starts(with: prefix) else { return false }
        let id = value.dropFirst(prefix.count)
        return (1...64).contains(id.count)
            && id.allSatisfy {
                (UInt8(ascii: "a")...UInt8(ascii: "z")).contains($0)
                    || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains($0)
                    || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                    || $0 == UInt8(ascii: "_") || $0 == UInt8(ascii: "-")
            }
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
        let schemes: Set<String> =
            element == "img" || attribute == "url" ? ["http", "https"] : ["http", "https", "mailto", "tel"]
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
    static let youTube = [SanitizerFixtures.youTubeChecked]

    /// Each is rejected even with the YouTube embed, so the rule that
    /// rejects it is the one the case is about.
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
            // iframe src: only an embed's exact form (PR #237 review, R2)
            "<iframe src=\"https://evil.example/embed/abc\"></iframe>",
            "<iframe src=\"https://www.youtube.com.evil.example/embed/abc\"></iframe>",
            "<iframe src=\"https://www.youtube.com/watch/abc\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/abc?autoplay=1\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/abc#t\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/a.c\"></iframe>",
            "<iframe src=\"http://www.youtube.com/embed/abc\"></iframe>",
            "<iframe src=\"https://www.youtube.com:443/embed/abc\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/abc&amp;x\"></iframe>",
            "<iframe allowfullscreen=\"\"></iframe>",
            // attribute values
            "<h2 id=\"Getting-Started\">a</h2>",
            "<h3 id=\"a b\">a</h3>",
            "<h4 id=\"a--b\">a</h4>",
            "<h2 id=\"-a\">a</h2>",
            "<h2 id=\"a-\">a</h2>",
            "<h2 id=\"\">a</h2>",
            "<img src=\"/a.png\" width=\"100px\">",
            "<img src=\"/a.png\" height=\"\">",
            "<img src=\"/a.png\" width=\"-1\">",
            "<iframe src=\"https://www.youtube.com/embed/abc\" frameborder=\"no\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/abc\" height=\"1e3\"></iframe>",
            "<img src=\"/a.png\" loading=\"auto\">",
            "<img src=\"/a.png\" loading=\"LAZY\">",
            "<iframe src=\"https://www.youtube.com/embed/abc\" loading=\"\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/abc\" allow=\"camera\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/abc\" allow=\"autoplay; camera\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/abc\" allow=\"autoplay;web-share\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/abc\" allow=\"\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/abc\" allow=\"autoplay; \"></iframe>",
            // tables (ADR 0075 decision 8)
            "<table background=\"x\"></table>",
            "<td style=\"x\"></td>",
            "<td colspan=\"1001\"></td>",
            "<td rowspan=\"00001\"></td>",
            "<td colspan=\"2x\"></td>",
            "<td colspan=\"\"></td>",
            "<tr colspan=\"2\"></tr>",
            "<colgroup></colgroup>",
            "<col>",
            // NUL
            "a\u{0}b",
            "<p title=\"a\u{0}b\">x</p>",
        ])
    func rejects(output: String) {
        #expect(!CanonicalGrammarChecker.violations(in: output, embeds: Self.youTube).isEmpty, "\(output)")
    }

    @Test("an id of 65 bytes matches no embed; 64 does")
    func embedIDLength() {
        let frame = { (id: String) in "<iframe src=\"https://www.youtube.com/embed/\(id)\"></iframe>" }
        let sixtyFour = String(repeating: "a", count: 64)
        #expect(CanonicalGrammarChecker.violations(in: frame(sixtyFour), embeds: Self.youTube) == [])
        #expect(!CanonicalGrammarChecker.violations(in: frame(sixtyFour + "a"), embeds: Self.youTube).isEmpty)
    }

    @Test("an iframe is rejected outright when the sanitizer had no embeds")
    func iframeWithoutEmbeds() {
        let frame = "<iframe src=\"https://www.youtube.com/embed/abc\"></iframe>"
        #expect(CanonicalGrammarChecker.violations(in: frame, embeds: Self.youTube) == [])
        #expect(!CanonicalGrammarChecker.violations(in: frame, embeds: []).isEmpty)
    }

    @Test("an embed with an unusable host or path prefix matches nothing")
    func unusableEmbeds() {
        let frame = "<iframe src=\"https://www.youtube.com/embed/abc\"></iframe>"
        let comEvil = "<iframe src=\"https://www.youtube.comevil/abc\"></iframe>"
        let unusable: [CanonicalGrammarChecker.Embed] = [
            .init(host: "www.youtube.com", pathPrefix: ""),
            .init(host: "www.youtube.com", pathPrefix: "embed/"),
            .init(host: "WWW.YOUTUBE.COM", pathPrefix: "/embed/"),
            .init(host: "", pathPrefix: "/www.youtube.com/embed/"),
        ]
        for embed in unusable {
            #expect(!CanonicalGrammarChecker.violations(in: frame, embeds: [embed]).isEmpty, "\(embed)")
            #expect(!CanonicalGrammarChecker.violations(in: comEvil, embeds: [embed]).isEmpty, "\(embed)")
        }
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
            "<h3 id=\"step-2\">x</h3>",
            "<img src=\"/a.png\" width=\"640\" height=\"0\" loading=\"eager\">",
            "<iframe src=\"https://www.youtube.com/embed/abc\" allowfullscreen=\"\"></iframe>",
            "<iframe src=\"https://www.youtube.com/embed/a_-9Z\" title=\"v\" width=\"560\" height=\"315\" "
                + "frameborder=\"0\" loading=\"lazy\" allow=\"accelerometer; autoplay; clipboard-write; "
                + "encrypted-media; gyroscope; picture-in-picture; web-share\"></iframe>",
            "tab\tLF\nend",
            "<table class=\"t\"><caption>c</caption><thead><tr><th colspan=\"2\" rowspan=\"1000\">h</th></tr>"
                + "</thead><tbody><tr><td colspan=\"0999\">d</td></tr></tbody><tfoot></tfoot></table>",
        ])
    func accepts(output: String) {
        #expect(CanonicalGrammarChecker.violations(in: output, embeds: Self.youTube) == [], "\(output)")
    }

    /// `<a rel="nofollow noopener" target="_blank"`: how every comment `a`
    /// must start.
    static let link = "<a rel=\"nofollow noopener\" target=\"_blank\""

    @Test(
        "the comment grammar rejects outputs the comment preset must never write",
        arguments: [
            "<a href=\"/x\">x</a>",
            "<a target=\"_blank\" rel=\"nofollow noopener\">x</a>",
            "<a rel=\"nofollow\" target=\"_blank\">x</a>",
            "<a rel=\"nofollow noopener\" target=\"_self\">x</a>",
            "<a rel=\"nofollow noopener\">x</a>",
            CanonicalGrammarCheckerTests.link + " rel=\"nofollow noopener\">x</a>",
            CanonicalGrammarCheckerTests.link + " href=\"javascript:x\">x</a>",
            "<p rel=\"nofollow noopener\">x</p>",
            "<div>x</div>",
            "<img src=\"/a.png\">",
            "<hr>",
            "<h4>x</h4>",
            "<p class=\"x\">x</p>",
            "<p lang=\"en\">x</p>",
            "<h2 id=\"a\">x</h2>",
            "<blockquote cite=\"/\">x</blockquote>",
            "<del datetime=\"x\">x</del>",
            "<code class=\"language-swift\">x</code>",
            "<iframe src=\"https://www.youtube.com/embed/abc\"></iframe>",
            "<br/>",
            "<script>alert(1)</script>",
        ])
    func rejectsComment(output: String) {
        #expect(!CanonicalGrammarChecker.violations(in: output, grammar: .comment).isEmpty, "\(output)")
    }

    @Test(
        "the comment grammar accepts the comment preset's canonical outputs",
        arguments: [
            "",
            "plain &amp; &lt;b&gt; &nbsp; &quot; \"quoted\"",
            "<p>x</p>", "<strong>x</strong>", "<em>x</em>", "<code>x</code>", "<pre>x</pre>",
            "<ul>x</ul>", "<ol>x</ol>", "<li>x</li>", "<blockquote>x</blockquote>", "<br>", "<h1>x</h1>",
            "<h2>x</h2>", "<h3>x</h3>", "<del>x</del>", CanonicalGrammarCheckerTests.link + ">x</a>",
            "<p title=\"a &quot;b&quot;\">x<br>y</p>",
            CanonicalGrammarCheckerTests.link
                + " href=\"https://example.com/?a=1&amp;b=2\" title=\"t\">x</a>",
        ])
    func acceptsComment(output: String) {
        #expect(CanonicalGrammarChecker.violations(in: output, grammar: .comment) == [], "\(output)")
    }

    @Test("the rich-text grammar still rejects a comment link")
    func richTextRejectsCommentLink() {
        let output = Self.link + " href=\"/x\">x</a>"
        #expect(!CanonicalGrammarChecker.violations(in: output, embeds: Self.youTube).isEmpty)
        #expect(!CanonicalGrammarChecker.violations(in: output, embeds: []).isEmpty)
    }

    static let attachment =
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\"></action-text-attachment>"

    static let attachmentRejects: [String] = [
        "<action-text-attachment sgid=\"blob:abc\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"text/html; x\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"text/*\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"IMAGE/PNG\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"application/"
            + String(repeating: "x", count: 116) + "\"></action-text-attachment>",
        "<action-text-attachment sgid=\"video:abc\" content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment sgid=\"remote_image:abc\" content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:\" content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:a:b\" content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:" + String(repeating: "a", count: 65)
            + "\" content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" url=\"/a.png\" content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment url=\"javascript:x\" content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment url=\"data:image/png,x\" content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment url=\"\" content-type=\"image/png\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" class=\"x\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" title=\"x\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" content=\"x\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" href=\"/\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" previewable=\"true\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" data-sgid=\"x\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" presentation=\"x\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\" filesize=\"1e3\"></action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\">x</action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\">",
        "<action-text-attachmentx sgid=\"blob:abc\" content-type=\"image/png\"></action-text-attachmentx>",
    ]

    @Test("the attachment grammar rejects what ADR 0075 decision 2 forbids", arguments: attachmentRejects)
    func rejectsAttachment(output: String) {
        #expect(
            !CanonicalGrammarChecker.violations(in: output, grammar: SanitizerFixtures.postGrammar).isEmpty,
            "\(output)")
    }

    static let attachmentAccepts: [String] = [
        CanonicalGrammarCheckerTests.attachment,
        "<p>a</p>" + CanonicalGrammarCheckerTests.attachment + "<p>b</p>",
        "<action-text-attachment sgid=\"x_post:6760a1f2c3d4e5f6a7b8c9d1\" content-type=\"text/html\">"
            + "</action-text-attachment>",
        "<action-text-attachment sgid=\"blob:abc\" alt=\"\" caption=\"a &amp; &lt;b&gt;\" content-type=\"image/png\" "
            + "filename=\"a.png\" filesize=\"1\" width=\"2\" height=\"3\" presentation=\"gallery\">"
            + "</action-text-attachment>",
        "<action-text-attachment url=\"https://e.com/a.jpg\" content-type=\"image/*\"></action-text-attachment>",
        "<action-text-attachment url=\"/a.png\" content-type=\"image/png\"></action-text-attachment>",
        "<div class=\"attachment-gallery attachment-gallery--1\">" + CanonicalGrammarCheckerTests.attachment
            + "</div>",
        "<table><tr><td colspan=\"2\">x</td></tr></table>",
    ]

    @Test(
        "the attachment grammar accepts referenced elements, remote images and tables",
        arguments: attachmentAccepts)
    func acceptsAttachment(output: String) {
        #expect(
            CanonicalGrammarChecker.violations(in: output, grammar: SanitizerFixtures.postGrammar) == [],
            "\(output)")
    }

    @Test("the element is a violation without kinds, and remote images need remote_image")
    func attachmentNeedsKinds() {
        #expect(!CanonicalGrammarChecker.violations(in: Self.attachment, embeds: Self.youTube).isEmpty)
        #expect(!CanonicalGrammarChecker.violations(in: Self.attachment, grammar: .comment).isEmpty)
        let remote =
            "<action-text-attachment url=\"/a.png\" content-type=\"image/png\"></action-text-attachment>"
        #expect(
            !CanonicalGrammarChecker.violations(
                in: remote, grammar: .richText(embeds: [], attachments: ["blob"])
            )
            .isEmpty)
    }

    @Test("depth is at most 256")
    func depth() {
        let deep = String(repeating: "<div>", count: 257) + String(repeating: "</div>", count: 257)
        let limit = String(repeating: "<div>", count: 256) + String(repeating: "</div>", count: 256)
        #expect(!CanonicalGrammarChecker.violations(in: deep, embeds: []).isEmpty)
        #expect(CanonicalGrammarChecker.violations(in: limit, embeds: []) == [])
    }
}
