/// One attribute of a start tag, in source order.
struct HTMLAttribute: Equatable {
    /// ASCII-lowercased, as the spec's attribute name state does.
    var name: [UInt8]
    /// The value with character references decoded in attribute context. An
    /// attribute with no `=` has an empty value.
    var value: [UInt8]
}

/// A tokenizer output.
enum HTMLToken: Equatable {
    /// Raw text, references not yet decoded: a range of `HTMLTokenizer.bytes`.
    case text(Range<Int>)
    case startTag(name: [UInt8], attributes: [HTMLAttribute], selfClosing: Bool)
    /// End tags carry no attributes: the spec parses and discards them.
    case endTag(name: [UInt8])
    /// A comment, bogus comment, doctype, `<?…>`, `<!…>` or CDATA section.
    /// Its content is never emitted, so it is not kept.
    case comment
    /// A start or end tag that the end of input cut off ("EOF in tag"). The
    /// spec emits nothing for it, and the tag has swallowed the rest of the
    /// input; this token lets the serializer report that loss. Always the
    /// last token.
    case unterminatedTag(name: [UInt8])
}

/// A byte-level HTML tokenizer for the sanitizer. Not an HTML parser: it
/// builds no tree and is not exposed outside CumulusView (ADR 0031).
///
/// It scans UTF-8 bytes, never `Character`. Swift merges a combining mark
/// into the preceding scalar's grapheme, so `"<\u{0338}script>".contains("<")`
/// is `false` while a browser sees the `<` (#16, plan fact 5).
///
/// The safety of the sanitizer does not rest on this matching a browser. The
/// serializer writes only escaped text and allowlisted tags and attributes,
/// so the browser parses that canonical output, never the attacker's input.
/// A divergence here can change how a post looks; it cannot add a tag or an
/// attribute that the serializer did not write.
///
/// Correspondence with the WHATWG HTML Standard, section 13.2.5:
///
/// | Spec state | Modelled as |
/// |---|---|
/// | Data (.1) | `<` opens a tag, `&` a reference, else text |
/// | Tag open (.6) | ASCII letter → start tag; `/` → end tag open; `!` → markup declaration; `?` → bogus comment; else `<` is text |
/// | End tag open (.7) | letter → end tag; `>` → nothing; EOF → `</` is text; else bogus comment |
/// | Tag name (.8) | ends at tab/LF/FF/space, `/`, `>`; ASCII-lowercased; NUL → U+FFFD; EOF drops the tag (`unterminatedTag`) |
/// | Before/in/after attribute name (.32–.34) | name ends at whitespace, `/`, `>`, `=`; a leading `=` and any `"`, `'`, `<` are part of the name, as in the spec |
/// | Before value, double/single/unquoted (.35–.38) | unquoted ends at whitespace or `>` only; backtick is an ordinary byte |
/// | After quoted value (.39), self-closing (.40) | missing whitespace tolerated; `/` not followed by `>` ignored |
/// | Bogus comment (.41) | to the first `>` or EOF |
/// | Markup declaration open (.42) | `--` → comment; anything else (`DOCTYPE`, `[CDATA[`, other) → to the first `>` |
/// | Comment states (.43–.52) | ends at `-->` or `--!>`; `<!-->` and `<!--->` are empty comments; EOF ends it |
/// | RCDATA/RAWTEXT/script/PLAINTEXT, CDATA section, DOCTYPE states | not modelled as states: see the collapses below |
///
/// Collapses, each safe because nothing from these regions reaches the
/// output except through the serializer's canonical writer:
///
/// - (a) A CDATA section is a bogus comment that ends at the first `>`, even
///   inside `svg` or `math`, where a browser would read to `]]>`. Those
///   elements are dropped with their content anyway.
/// - (b) Every DOCTYPE state ends at the first `>`, which the spec's states
///   also do for every DOCTYPE the sanitizer could meet.
/// - (c) Raw-text and RCDATA content (`script`, `style`, `textarea`, …) is
///   handled by the serializer's drop modes, through `skipRawText(endingAt:)`
///   and `skipToEnd()`, not by tokenizer states.
///
/// Input is preprocessed as the spec's input stream is (13.2.3.5): CRLF and a
/// lone CR become LF. The tokenizer then never sees CR.
struct HTMLTokenizer {
    let bytes: [UInt8]
    private(set) var position: Int = 0

    init(preprocessed bytes: [UInt8]) {
        self.bytes = bytes
    }

    /// Normalizes newlines: CRLF and lone CR become LF (13.2.3.5).
    static func normalizingNewlines(_ input: some Collection<UInt8>) -> [UInt8] {
        var output: [UInt8] = []
        output.reserveCapacity(input.count)
        var previousWasCR = false
        for byte in input {
            if byte == carriageReturn {
                output.append(lineFeed)
                previousWasCR = true
                continue
            }
            if byte == lineFeed, previousWasCR {
                previousWasCR = false
                continue
            }
            previousWasCR = false
            output.append(byte)
        }
        return output
    }

    /// The next token, or `nil` at the end of input.
    mutating func next() -> HTMLToken? {
        while position < bytes.count {
            if bytes[position] != lessThan {
                return text()
            }
            guard markupStarts(at: position) else {
                return text()
            }
            if let token = markup() {
                return token
            }
            // `</>` is consumed and yields nothing: loop.
        }
        return nil
    }

    /// Moves past raw text to the first `</name` (ASCII case-insensitive)
    /// that is followed by tab, LF, FF, space, `/` or `>`, leaving that end
    /// tag as the next token. With none, moves to the end of input.
    ///
    /// The spec's script-data escape states are not modelled: a browser can
    /// read further than this does. Whatever follows is tokenized as markup
    /// and passes through the same allowlist.
    mutating func skipRawText(endingAt name: [UInt8]) {
        var index = position
        let end = bytes.count
        while let found = bytes[index..<end].firstIndex(of: lessThan) {
            index = found + 1
            guard index < end, bytes[index] == slash else { continue }
            let nameStart = index + 1
            let nameEnd = nameStart + name.count
            guard nameEnd < end else { break }
            var matches = true
            for offset in 0..<name.count where Self.lowercased(bytes[nameStart + offset]) != name[offset] {
                matches = false
                break
            }
            guard matches else { continue }
            let delimiter = bytes[nameEnd]
            if Self.isWhitespace(delimiter) || delimiter == slash || delimiter == greaterThan {
                position = found
                return
            }
        }
        position = end
    }

    /// Moves to the end of input (`plaintext`, 13.2.5.7's PLAINTEXT state).
    mutating func skipToEnd() {
        position = bytes.count
    }

    // MARK: - States

    /// Text up to the next `<` that starts markup (13.2.5.1).
    private mutating func text() -> HTMLToken {
        let start = position
        var index = position
        let end = bytes.count
        // The byte at `start` is either not `<` or a `<` that starts nothing.
        index += 1
        while let found = bytes[index..<end].firstIndex(of: lessThan) {
            if markupStarts(at: found) {
                position = found
                return .text(start..<found)
            }
            index = found + 1
        }
        position = end
        return .text(start..<end)
    }

    /// Whether the `<` at `index` starts a tag, comment or declaration rather
    /// than being text (13.2.5.6 tag open, 13.2.5.7 end tag open).
    private func markupStarts(at index: Int) -> Bool {
        let next = index + 1
        guard next < bytes.count else { return false }
        let byte = bytes[next]
        if Self.isASCIIAlpha(byte) || byte == exclamation || byte == question {
            return true
        }
        // `</` at EOF is text; `</` before anything else is markup.
        return byte == slash && next + 1 < bytes.count
    }

    /// Markup at the `<` at `position`. Returns `nil` when it yields no
    /// token (`</>`).
    private mutating func markup() -> HTMLToken? {
        let open = position + 1
        let byte = bytes[open]
        if Self.isASCIIAlpha(byte) {
            return tag(nameStart: open, isEnd: false)
        }
        if byte == exclamation {
            return markupDeclaration(from: open + 1)
        }
        if byte == question {
            return bogusComment(from: open)
        }
        // End tag open (13.2.5.7). `markupStarts` guarantees a byte after `/`.
        let afterSlash = open + 1
        if Self.isASCIIAlpha(bytes[afterSlash]) {
            return tag(nameStart: afterSlash, isEnd: true)
        }
        if bytes[afterSlash] == greaterThan {
            position = afterSlash + 1
            return nil
        }
        return bogusComment(from: afterSlash)
    }

    /// Markup declaration open (13.2.5.42); `index` is just past `<!`.
    private mutating func markupDeclaration(from index: Int) -> HTMLToken {
        if index + 1 < bytes.count, bytes[index] == hyphen, bytes[index + 1] == hyphen {
            return comment(from: index + 2)
        }
        // DOCTYPE, [CDATA[ and anything else: to the first `>` (collapses a, b).
        return bogusComment(from: index)
    }

    /// Bogus comment (13.2.5.41): to the first `>` or the end of input.
    private mutating func bogusComment(from index: Int) -> HTMLToken {
        if let close = bytes[index..<bytes.count].firstIndex(of: greaterThan) {
            position = close + 1
        } else {
            position = bytes.count
        }
        return .comment
    }

    /// Comment states (13.2.5.43–52); `index` is just past `<!--`.
    private mutating func comment(from index: Int) -> HTMLToken {
        let end = bytes.count
        // Comment start (.43): `<!-->`. Comment start dash (.44): `<!--->`.
        if index < end, bytes[index] == greaterThan {
            position = index + 1
            return .comment
        }
        if index + 1 < end, bytes[index] == hyphen, bytes[index + 1] == greaterThan {
            position = index + 2
            return .comment
        }
        var cursor = index
        while let dash = bytes[cursor..<end].firstIndex(of: hyphen) {
            cursor = dash + 1
            guard dash + 2 < end, bytes[dash + 1] == hyphen else { continue }
            if bytes[dash + 2] == greaterThan {
                position = dash + 3
                return .comment
            }
            if bytes[dash + 2] == exclamation, dash + 3 < end, bytes[dash + 3] == greaterThan {
                position = dash + 4
                return .comment
            }
        }
        position = end
        return .comment
    }

    /// Tag name, attribute and self-closing states (13.2.5.8, .32–.40).
    /// `nameStart` is the first letter of the name. End tags are parsed the
    /// same way so a quoted `>` does not end them; their attributes are
    /// discarded. The end of input inside a tag drops the tag (spec: "EOF in
    /// tag") and yields `unterminatedTag`.
    private mutating func tag(nameStart: Int, isEnd: Bool) -> HTMLToken {
        let end = bytes.count
        var index = nameStart
        var name: [UInt8] = []
        while index < end {
            let byte = bytes[index]
            if Self.isWhitespace(byte) || byte == slash || byte == greaterThan { break }
            Self.appendNameByte(byte, to: &name)
            index += 1
        }
        var attributes: [HTMLAttribute] = []
        var selfClosing = false
        while true {
            // Before attribute name (.32).
            while index < end, Self.isWhitespace(bytes[index]) { index += 1 }
            guard index < end else { return droppedAtEndOfInput(name) }
            let byte = bytes[index]
            if byte == greaterThan {
                index += 1
                break
            }
            if byte == slash {
                // Self-closing start tag (.40).
                guard index + 1 < end else { return droppedAtEndOfInput(name) }
                if bytes[index + 1] == greaterThan {
                    selfClosing = true
                    index += 2
                    break
                }
                index += 1
                continue
            }
            // Attribute name (.33). The first byte may be `=`.
            var attributeName: [UInt8] = []
            Self.appendNameByte(byte, to: &attributeName)
            index += 1
            while index < end {
                let byte = bytes[index]
                if Self.isWhitespace(byte) || byte == slash || byte == greaterThan || byte == equals {
                    break
                }
                Self.appendNameByte(byte, to: &attributeName)
                index += 1
            }
            // After attribute name (.34).
            while index < end, Self.isWhitespace(bytes[index]) { index += 1 }
            guard index < end else { return droppedAtEndOfInput(name) }
            guard bytes[index] == equals else {
                if !isEnd {
                    attributes.append(HTMLAttribute(name: attributeName, value: []))
                }
                continue
            }
            // Before attribute value (.35).
            index += 1
            while index < end, Self.isWhitespace(bytes[index]) { index += 1 }
            guard index < end else { return droppedAtEndOfInput(name) }
            let quote = bytes[index]
            let valueRange: Range<Int>
            if quote == doubleQuote || quote == singleQuote {
                // Attribute value, double- or single-quoted (.36, .37).
                let valueStart = index + 1
                guard let close = bytes[valueStart..<end].firstIndex(of: quote) else {
                    return droppedAtEndOfInput(name)
                }
                valueRange = valueStart..<close
                index = close + 1
            } else if quote == greaterThan {
                // Missing value (.35): the tag ends here.
                if !isEnd {
                    attributes.append(HTMLAttribute(name: attributeName, value: []))
                }
                index += 1
                break
            } else {
                // Attribute value, unquoted (.38): ends at whitespace or `>`.
                let valueStart = index
                while index < end, !Self.isWhitespace(bytes[index]), bytes[index] != greaterThan {
                    index += 1
                }
                guard index < end else { return droppedAtEndOfInput(name) }
                valueRange = valueStart..<index
            }
            if !isEnd {
                let value = HTMLCharacterReferences.decode(bytes[valueRange], in: .attribute)
                attributes.append(HTMLAttribute(name: attributeName, value: value))
            }
            // After attribute value, quoted (.39): anything but whitespace,
            // `/` or `>` is a parse error and starts the next name.
        }
        position = index
        if isEnd {
            return .endTag(name: name)
        }
        return .startTag(name: name, attributes: attributes, selfClosing: selfClosing)
    }

    private mutating func droppedAtEndOfInput(_ name: [UInt8]) -> HTMLToken {
        position = bytes.count
        return .unterminatedTag(name: name)
    }

    // MARK: - Bytes

    /// ASCII-lowercases tag and attribute name bytes; NUL becomes U+FFFD, as
    /// in the spec's tag name and attribute name states.
    private static func appendNameByte(_ byte: UInt8, to name: inout [UInt8]) {
        if byte == 0 {
            name.append(contentsOf: [0xEF, 0xBF, 0xBD])
        } else {
            name.append(lowercased(byte))
        }
    }

    static func lowercased(_ byte: UInt8) -> UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte) ? byte + 32 : byte
    }

    /// Tab, LF, FF, space: the spec's whitespace inside tags. CR never
    /// reaches the tokenizer.
    static func isWhitespace(_ byte: UInt8) -> Bool {
        byte == 0x09 || byte == 0x0A || byte == 0x0C || byte == 0x20
    }

    static func isASCIIAlpha(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
            || (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(byte)
    }
}

private let lessThan = UInt8(ascii: "<")
private let greaterThan = UInt8(ascii: ">")
private let slash = UInt8(ascii: "/")
private let exclamation = UInt8(ascii: "!")
private let question = UInt8(ascii: "?")
private let hyphen = UInt8(ascii: "-")
private let equals = UInt8(ascii: "=")
private let doubleQuote = UInt8(ascii: "\"")
private let singleQuote = UInt8(ascii: "'")
private let lineFeed = UInt8(ascii: "\n")
private let carriageReturn = UInt8(ascii: "\r")
