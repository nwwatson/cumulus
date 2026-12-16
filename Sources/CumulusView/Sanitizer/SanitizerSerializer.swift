/// One pass of the sanitizer: tokens in, canonical markup and removals out
/// (ADR 0031 decisions 2–4, and ADR 0065 for the comment policy).
/// `HTMLSanitizer.sanitize` and `removals(in:)` are two views of this one
/// pass.
///
/// The output grammar, which is where safety lives:
///
/// - text with `&`, `<`, `>` escaped (U+00A0 as `&nbsp;`);
/// - only allowlisted elements, each closed or void, balanced, at most
///   `maximumDepth` deep;
/// - only allowlisted attributes, double-quoted, with `&`, `<`, `>`, `"`
///   escaped; under the comment policy every `a` starts with the fixed
///   `rel` and `target`;
/// - `<action-text-attachment …>` only with attachment kinds, followed at
///   once by its end tag (ADR 0075 decision 2);
/// - nothing else: no comments, doctypes, raw-text or foreign elements.
///
/// It is canonical, so a second pass over the output writes the same bytes
/// and removes nothing.
struct SanitizerSerializer {
    let policy: SanitizerPolicy
    let embeds: [(host: [UInt8], pathPrefix: [UInt8])]
    /// Usable attachment kind names (ADR 0075); empty keeps no attachment.
    let attachments: Set<[UInt8]>
    let maximumDepth: Int
    let maximumBytes: Int

    private var output: [UInt8] = []
    /// Names of the open elements, outermost first.
    private var openElements: [[UInt8]] = []
    /// Bytes needed to close every open element.
    private var closingBytes = 0
    private var removals: [HTMLSanitizer.Removal] = []
    private var truncated = false

    init(
        policy: SanitizerPolicy, embeds: [(host: [UInt8], pathPrefix: [UInt8])], attachments: Set<[UInt8]>,
        maximumDepth: Int, maximumBytes: Int
    ) {
        self.policy = policy
        self.embeds = embeds
        self.attachments = attachments
        self.maximumDepth = maximumDepth
        self.maximumBytes = maximumBytes
    }

    /// Runs the pass over `html`.
    static func run(
        _ html: String, policy: SanitizerPolicy, embeds: [(host: [UInt8], pathPrefix: [UInt8])],
        attachments: Set<[UInt8]> = [], maximumDepth: Int, maximumBytes: Int
    ) -> (output: [UInt8], removals: [HTMLSanitizer.Removal]) {
        var pass = SanitizerSerializer(
            policy: policy, embeds: embeds, attachments: attachments, maximumDepth: maximumDepth,
            maximumBytes: maximumBytes)
        pass.process(html)
        return (pass.output, pass.removals)
    }

    private mutating func process(_ html: String) {
        // Read at most `maximumBytes` of input, cut at a scalar boundary. The
        // tokenizer then drops a tag the cut leaves unfinished, so the cut
        // falls at a token boundary.
        let utf8 = html.utf8
        var input: [UInt8]
        if utf8.count > maximumBytes {
            input = Array(utf8.prefix(maximumBytes + 4))
            var cut = maximumBytes
            // Back off while the first excluded byte continues a scalar.
            while cut > 0, input[cut] & 0xC0 == 0x80 {
                cut -= 1
            }
            input.removeSubrange(cut...)
            truncated = true
        } else {
            input = Array(utf8)
        }
        var tokenizer = HTMLTokenizer(preprocessed: HTMLTokenizer.normalizingNewlines(input))
        output.reserveCapacity(min(tokenizer.bytes.count + tokenizer.bytes.count / 8, maximumBytes))

        while let token = tokenizer.next() {
            let fits: Bool
            switch token {
            case .text(let range):
                fits = writeText(tokenizer.bytes[range])
            case .comment:
                removals.append(.init(kind: .comment))
                fits = true
            case .endTag(let name):
                closeElement(named: name)
                fits = true
            case .startTag(let name, let attributes, let selfClosing):
                fits = startElement(
                    name, attributes: attributes, selfClosing: selfClosing, tokenizer: &tokenizer)
            case .unterminatedTag(let name):
                // The tag and everything after it are dropped, as the spec
                // does. When the input was cut at `maximumBytes`, the cut made
                // this tag and `truncated` already reports it.
                if !truncated {
                    removals.append(.init(kind: .element(Self.string(name))))
                }
                fits = true
            }
            guard fits else {
                truncated = true
                break
            }
        }
        while !openElements.isEmpty {
            popElement()
        }
        if truncated {
            removals.append(.init(kind: .truncated))
        }
    }

    // MARK: - Elements

    /// Returns `false` when the element would not fit under `maximumBytes`.
    private mutating func startElement(
        _ name: [UInt8], attributes: [HTMLAttribute], selfClosing: Bool,
        tokenizer: inout HTMLTokenizer
    ) -> Bool {
        switch SanitizerAllowlist.rule(forElement: name, policy: policy) {
        case .keep(let isVoid):
            if !isVoid, openElements.count >= maximumDepth {
                // Flattened: the start tag is dropped and its content kept.
                // Nothing remembers it, so its end tag later closes the
                // nearest open ancestor of the same name, if there is one
                // (`<div>…<div>x</div>y` at the limit closes the outer
                // `div` before `y`), or is dropped as a stray end tag.
                removals.append(.init(kind: .element(Self.string(name))))
                return true
            }
            var tag: [UInt8] = [lessThan]
            tag += name
            tag += serializedAttributes(attributes, on: name)
            tag.append(greaterThan)
            let closing = isVoid ? 0 : name.count + 3
            guard output.count + tag.count + closing + closingBytes <= maximumBytes else {
                return false
            }
            output += tag
            if !isVoid {
                openElements.append(name)
                closingBytes += closing
            }
            return true
        case .iframe:
            defer { tokenizer.skipRawText(endingAt: name) }
            guard openElements.count < maximumDepth, matchesEmbed(attributes) else {
                removals.append(.init(kind: .element(Self.string(name))))
                return true
            }
            var element: [UInt8] = Array("<iframe".utf8)
            element += serializedAttributes(attributes, on: name)
            element += Array("></iframe>".utf8)
            guard output.count + element.count + closingBytes <= maximumBytes else {
                return false
            }
            output += element
            return true
        case .attachment where attachments.isEmpty:
            // No kinds: exactly `.strip`, as before ADR 0075 (I3).
            removals.append(.init(kind: .element(Self.string(name))))
            return true
        case .attachment:
            // The element owns its content whether it is kept or dropped:
            // everything to the matching end tag goes, unreported (I3, I9).
            // `/>` does not close it.
            defer { skipNested(name, isForeign: false, tokenizer: &tokenizer) }
            guard openElements.count < maximumDepth,
                let parsed = SanitizerAttachment.parse(attributes, kinds: attachments)
            else {
                removals.append(.init(kind: .element(Self.string(name))))
                return true
            }
            var element: [UInt8] = [lessThan]
            element += name
            element += serializedAttributes(
                attributes, on: name, omitting: parsed.id == nil ? nil : SanitizerAttachment.urlName)
            element += Array("></action-text-attachment>".utf8)
            guard output.count + element.count + closingBytes <= maximumBytes else {
                return false
            }
            output += element
            return true
        case .dropRawText:
            removals.append(.init(kind: .element(Self.string(name))))
            tokenizer.skipRawText(endingAt: name)
            return true
        case .dropToEnd:
            removals.append(.init(kind: .element(Self.string(name))))
            tokenizer.skipToEnd()
            return true
        case .dropNested(let isForeign):
            removals.append(.init(kind: .element(Self.string(name))))
            if !(isForeign && selfClosing) {
                skipNested(name, isForeign: isForeign, tokenizer: &tokenizer)
            }
            return true
        case .dropVoid, .strip:
            removals.append(.init(kind: .element(Self.string(name))))
            return true
        }
    }

    /// Skips tokens to the end tag that closes `name`, counting nested
    /// elements of the same name. Nothing inside is emitted or reported.
    private func skipNested(_ name: [UInt8], isForeign: Bool, tokenizer: inout HTMLTokenizer) {
        var depth = 1
        while let token = tokenizer.next() {
            switch token {
            case .startTag(let inner, _, let selfClosing) where inner == name:
                if !(isForeign && selfClosing) { depth += 1 }
            case .endTag(let inner) where inner == name:
                depth -= 1
                if depth == 0 { return }
            default:
                continue
            }
        }
    }

    /// An end tag closes down to the innermost open element of its name; an
    /// end tag with no open element of its name is dropped.
    private mutating func closeElement(named name: [UInt8]) {
        guard let index = openElements.lastIndex(of: name) else { return }
        while openElements.count > index {
            popElement()
        }
    }

    private mutating func popElement() {
        let name = openElements.removeLast()
        closingBytes -= name.count + 3
        output += [lessThan, slash]
        output += name
        output.append(greaterThan)
    }

    // MARK: - Attributes

    /// The first `src` decides; it must match an embed exactly.
    private func matchesEmbed(_ attributes: [HTMLAttribute]) -> Bool {
        guard let source = attributes.first(where: { $0.name == Self.srcName }) else { return false }
        return embeds.contains { embed in
            SanitizerURL.matchesEmbed(source.value, host: embed.host, pathPrefix: embed.pathPrefix)
        }
    }

    /// The kept attributes, each as ` name="value"`. The first occurrence of
    /// a name wins before it is validated (the HTML tokenizer's rule). Under
    /// the comment policy an `a` starts with the fixed `rel` and `target`
    /// (ADR 0065 decision 3), whatever the input held. An attribute named
    /// `omitting` is dropped and reported (`url` on a referenced
    /// attachment, ADR 0075 decision 2).
    private mutating func serializedAttributes(
        _ attributes: [HTMLAttribute], on element: [UInt8], omitting omitted: [UInt8]? = nil
    ) -> [UInt8] {
        var written: [UInt8] = []
        if policy == .comment, element == Self.aName {
            written = Self.commentLinkAttributes
        }
        var seen = Set<[UInt8]>()
        for attribute in attributes {
            guard seen.insert(attribute.name).inserted, attribute.name != omitted,
                let rule = SanitizerAllowlist.rule(forAttribute: attribute.name, on: element, policy: policy)
            else {
                reportAttribute(attribute.name, on: element)
                continue
            }
            let value = Self.withoutNULAndCR(attribute.value)
            let kept: [UInt8]?
            var narrowed = false
            switch rule {
            case .text:
                kept = value
            case .url(let schemes):
                kept = SanitizerURL.cleaned(value, allowing: schemes)
            case .digits:
                kept = !value.isEmpty && value.allSatisfy(Self.isDigit) ? value : nil
            case .loading:
                let lowered = value.map(HTMLTokenizer.lowercased)
                kept = lowered == Self.lazyValue || lowered == Self.eagerValue ? lowered : nil
            case .headingID:
                kept = SanitizerAllowlist.isHeadingID(value) ? value : nil
            case .span:
                kept = SanitizerAllowlist.isSpan(value) ? value : nil
            case .reference:
                kept = value  // checked by `SanitizerAttachment.parse` before we got here
            case .contentType:
                kept = SanitizerAttachment.validContentType(value)
            case .presentation:
                kept = value == SanitizerAttachment.galleryValue ? value : nil
            case .booleanAttribute:
                kept = []
            case .allowList:
                (kept, narrowed) = Self.narrowedAllowList(value)
            case .embedSource:
                kept = value  // matched exactly by `matchesEmbed` before we got here
            case .fixed(let fixedValue):
                // Already written above. An equal value is what the preset
                // writes, so it is not a removal; any other is replaced. The
                // raw value is compared, so a NUL or CR makes it "other".
                if attribute.value.map(HTMLTokenizer.lowercased) != fixedValue {
                    reportAttribute(attribute.name, on: element)
                }
                continue
            }
            guard let kept else {
                reportAttribute(attribute.name, on: element)
                continue
            }
            if narrowed {
                reportAttribute(attribute.name, on: element)
            }
            written.append(space)
            written += attribute.name
            written += [equals, doubleQuote]
            Self.appendEscapedAttributeValue(kept, to: &written)
            written.append(doubleQuote)
        }
        return written
    }

    private mutating func reportAttribute(_ name: [UInt8], on element: [UInt8]) {
        removals.append(.init(kind: .attribute(element: Self.string(element), name: Self.string(name))))
    }

    /// `allow` keeps only `SanitizerAllowlist.allowTokens`, joined by `; `.
    /// Returns `nil` when no token is left, and whether any token was dropped.
    private static func narrowedAllowList(_ value: [UInt8]) -> (kept: [UInt8]?, narrowed: Bool) {
        var kept: [[UInt8]] = []
        var narrowed = false
        for part in value.split(separator: UInt8(ascii: ";"), omittingEmptySubsequences: false) {
            var start = part.startIndex
            var end = part.endIndex
            while start < end, HTMLTokenizer.isWhitespace(part[start]) { start += 1 }
            while end > start, HTMLTokenizer.isWhitespace(part[end - 1]) { end -= 1 }
            guard start < end else { continue }
            let token = Array(part[start..<end])
            if SanitizerAllowlist.allowTokens.contains(token) {
                kept.append(token)
            } else {
                narrowed = true
            }
        }
        guard !kept.isEmpty else { return (nil, true) }
        return (Array(kept.joined(separator: [UInt8(ascii: ";"), space])), narrowed)
    }

    /// Attribute values: U+0000 removed; CR (only reachable as `&#13;`)
    /// becomes LF, since a raw CR would be folded on the next parse.
    static func withoutNULAndCR(_ value: [UInt8]) -> [UInt8] {
        guard value.contains(where: { $0 == 0 || $0 == 0x0D }) else { return value }
        return value.compactMap { byte in
            byte == 0 ? nil : (byte == 0x0D ? 0x0A : byte)
        }
    }

    /// Escapes `&`, `<`, `>` and `"` for a double-quoted attribute value.
    /// Shared with `RichText.editorHTML`.
    static func appendEscapedAttributeValue(_ value: [UInt8], to output: inout [UInt8]) {
        for byte in value {
            switch byte {
            case UInt8(ascii: "&"): output += ampEscape
            case UInt8(ascii: "<"): output += ltEscape
            case UInt8(ascii: ">"): output += gtEscape
            case UInt8(ascii: "\""): output += quotEscape
            default: output.append(byte)
            }
        }
    }

    // MARK: - Text

    /// Writes a text token: references decoded, U+0000 removed, CR written as
    /// LF, then `&`, `<`, `>` and U+00A0 escaped. Returns `false` when it had
    /// to stop at `maximumBytes`; what fits is written, cut between scalars.
    private mutating func writeText(_ raw: ArraySlice<UInt8>) -> Bool {
        let decoded = HTMLCharacterReferences.decode(raw, in: .text)
        let limit = maximumBytes - closingBytes
        var index = 0
        let count = decoded.count
        while index < count {
            let byte = decoded[index]
            var unitLength = 1
            switch byte {
            case 0:
                index += 1
                continue
            case 0x0D:
                guard output.count + 1 <= limit else { return false }
                output.append(0x0A)
            case UInt8(ascii: "&"):
                guard output.count + Self.ampEscape.count <= limit else { return false }
                output += Self.ampEscape
            case UInt8(ascii: "<"):
                guard output.count + Self.ltEscape.count <= limit else { return false }
                output += Self.ltEscape
            case UInt8(ascii: ">"):
                guard output.count + Self.gtEscape.count <= limit else { return false }
                output += Self.gtEscape
            case 0xC2 where index + 1 < count && decoded[index + 1] == 0xA0:
                unitLength = 2
                guard output.count + Self.nbspEscape.count <= limit else { return false }
                output += Self.nbspEscape
            default:
                unitLength = Self.scalarLength(leadByte: byte)
                guard output.count + unitLength <= limit else { return false }
                output += decoded[index..<min(index + unitLength, count)]
            }
            index += unitLength
        }
        return true
    }

    private static func scalarLength(leadByte byte: UInt8) -> Int {
        switch byte {
        case 0xF0...: return 4
        case 0xE0...: return 3
        case 0xC0...: return 2
        default: return 1
        }
    }

    // MARK: - Bytes

    private static func string(_ bytes: [UInt8]) -> String {
        String(decoding: bytes, as: UTF8.self)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    private static let srcName = Array("src".utf8)
    private static let aName = Array("a".utf8)

    /// ` rel="nofollow noopener" target="_blank"`, from
    /// `SanitizerAllowlist.commentLinkAttributes` in its order.
    private static let commentLinkAttributes: [UInt8] = SanitizerAllowlist.commentLinkAttributes
        .flatMap { attribute -> [UInt8] in
            var written: [UInt8] = [space]
            written += Array(attribute.name.utf8)
            written += [equals, doubleQuote]
            appendEscapedAttributeValue(Array(attribute.value.utf8), to: &written)
            written.append(doubleQuote)
            return written
        }
    private static let lazyValue = Array("lazy".utf8)
    private static let eagerValue = Array("eager".utf8)
    private static let ampEscape = Array("&amp;".utf8)
    private static let ltEscape = Array("&lt;".utf8)
    private static let gtEscape = Array("&gt;".utf8)
    private static let quotEscape = Array("&quot;".utf8)
    private static let nbspEscape = Array("&nbsp;".utf8)
}

private let lessThan = UInt8(ascii: "<")
private let greaterThan = UInt8(ascii: ">")
private let slash = UInt8(ascii: "/")
private let space = UInt8(ascii: " ")
private let equals = UInt8(ascii: "=")
private let doubleQuote = UInt8(ascii: "\"")
