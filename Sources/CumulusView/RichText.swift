/// A stored rich-text body with each `<action-text-attachment>` expanded at
/// render by an app closure (ADR 0075 decisions 1 and 4).
///
/// The body is `SafeHTML` from `HTMLSanitizer` with attachment kinds, so it
/// holds each attachment as an empty reference element. `RichText` copies
/// the body's bytes and replaces each element with the template the closure
/// returns for it; `nil` renders nothing, not even a placeholder. The
/// element's attributes reach the closure only as the typed values of
/// `RichText.Attachment`, never as markup.
///
/// ```html
/// <RichText html={ post.bodyHTML } attachment={ attachments.web } />
/// ```
///
/// ```swift
/// func web(_ attachment: RichText.Attachment) -> (any Template)? {
///     switch attachment.kind {
///     case .blob: images[attachment.id ?? ""].map { BlobFigure(image: $0, caption: attachment.caption) }
///     default: nil
///     }
/// }
/// ```
///
/// Rails analogue: `ActionText::Content#render_attachments`, which renders
/// each attachable's partial (`to_attachable_partial_path`). The divergences
/// are deliberate: the expansion is a typed closure that switches over the
/// kinds the app declared, not a partial found from a class name; a missing
/// or forged reference renders nothing where Rails renders "☒"; and the
/// reference is not a signed global id, so the closure is where authority is
/// checked.
public struct RichText: Template {
    let html: SafeHTML
    let attachment: @Sendable (Attachment) -> (any Template)?

    /// Renders `html`, replacing each attachment element with
    /// `attachment(element)`, or with nothing when that is `nil`.
    ///
    /// Rails analogue: `render_action_text_content(content)`, with the
    /// partial lookup replaced by `attachment`.
    public init(html: SafeHTML, attachment: @escaping @Sendable (Attachment) -> (any Template)?) {
        self.html = html
        self.attachment = attachment
    }

    /// One `<action-text-attachment>` of a body, read as typed values.
    ///
    /// Rails analogue: `ActionText::Attachment`, with the attachable not yet
    /// resolved: the app resolves `kind` and `id` itself, before the
    /// render, so one query per kind serves the whole body.
    public struct Attachment: Sendable, Hashable {
        /// The `<kind>` of `sgid="<kind>:<id>"`, or `.remoteImage` when the
        /// element has no `sgid`.
        public let kind: HTMLSanitizer.AttachmentKind
        /// The `<id>` of `sgid`: 1–64 characters of `[A-Za-z0-9_-]`. `nil`
        /// for `.remoteImage`. Nothing says it names a record: the closure
        /// decides.
        public let id: String?
        /// The image URL of a `.remoteImage`, which passed the `img src`
        /// rule. `nil` for every other kind.
        public let url: String?
        /// `content-type`, lowercased: `type/subtype`, or `image/*`.
        public let contentType: String
        /// `caption`, as text: write it with `buffer.text`, never raw.
        public let caption: String?
        /// `alt`, as text.
        public let alt: String?
        /// `filename`, as text: the figcaption's fallback and the editor's.
        public let filename: String?
        /// `filesize`, in bytes.
        public let byteSize: Int?
        /// `.gallery` only when the element sits directly inside Lexxy's
        /// `<div class="attachment-gallery …">`. The stored `presentation`
        /// attribute is not read for this: Lexxy writes it on every image.
        public let presentation: Presentation?
        /// `width`, in pixels.
        public let width: Int?
        /// `height`, in pixels.
        public let height: Int?

        /// How the element is laid out.
        ///
        /// Rails analogue: `ActionText::Attachment`'s `presentation`, which
        /// `_blob.html.erb` reads as `in_gallery`.
        public enum Presentation: Sendable, Hashable {
            /// A direct child of a Lexxy gallery `div`.
            case gallery
        }
    }

    /// What `editorHTML(_:fields:)` adds to one element, so Lexxy can import
    /// it.
    ///
    /// Rails analogue: what Lexxy's `rich_text_area_tag` fills in for each
    /// attachment before the editor loads.
    public enum EditorFields: Sendable {
        /// An uploaded file: Lexxy imports it as an image or file node.
        /// `url`, `filename`, `filesize` and `previewable` are written.
        case file(url: String, filename: String, byteSize: Int, previewable: Bool)
        /// An embed: the template's HTML is written into `content`,
        /// attribute-escaped, which Lexxy imports as a custom node.
        case content(any Template)
        /// Nothing is added (a remote image already has its `url`).
        case unchanged
    }

    /// Every attachment element of `html`, in document order, duplicates
    /// kept. An element whose reference or content type does not parse is
    /// left out, as `RichText` renders nothing for it.
    ///
    /// Rails analogue: `ActionText::Content#attachments`.
    public static func attachments(in html: SafeHTML) -> [Attachment] {
        let bytes = Array(html.value.utf8)
        guard containsAttachment(bytes) else { return [] }
        return segments(of: bytes).compactMap { segment in
            if case .element(let parsed?, _) = segment { return parsed }
            return nil
        }
    }

    /// `html` as the value of Lexxy's `<lexxy-editor value>`: each
    /// attachment element written back with what `fields` returns for it,
    /// and left out when that is `nil`. Everything else is copied byte for
    /// byte. The result is a `String`, escaped again by the attribute it is
    /// written into.
    ///
    /// Saving the editor's value through the same sanitizer keeps only the
    /// attributes in its attachment table. It drops `content` and
    /// `previewable`, which are not in it, and `url` on a kind with an
    /// `sgid` (`url` is kept only on a remote image), as it drops any other
    /// attribute Lexxy adds. It keeps `filename` and `filesize` from
    /// `.file`: each replaced the element's own value in place, or was
    /// appended when the element had none. So a save with no edits stores
    /// the same bytes only when `fields` passes the element's own
    /// `filename` and `byteSize`, and the element already had both.
    ///
    /// Rails analogue: Lexxy's `rich_text_area_tag`, which renders each
    /// custom attachment's partial into its `content` attribute.
    public static func editorHTML(_ html: SafeHTML, fields: (Attachment) -> EditorFields?) -> String {
        let bytes = Array(html.value.utf8)
        guard containsAttachment(bytes) else { return html.value }
        var output: [UInt8] = []
        output.reserveCapacity(bytes.count)
        for segment in segments(of: bytes) {
            switch segment {
            case .verbatim(let range):
                output += bytes[range]
            case .element(nil, _):
                continue
            case .element(let parsed?, let attributes):
                guard let added = fields(parsed) else { continue }
                output += editorElement(parsed, attributes: attributes, fields: added)
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    /// Appends `html` to `buffer` unchanged, except that each attachment
    /// element is replaced with what `attachment` returns for it, rendered
    /// into the same buffer, or with nothing when that is `nil` or the
    /// element does not parse.
    ///
    /// Rails analogue: `ActionText::Content#render_attachments`.
    public func render(into buffer: inout HTMLBuffer, context: RenderContext) {
        let bytes = Array(html.value.utf8)
        guard Self.containsAttachment(bytes) else {
            buffer.raw(html)
            return
        }
        for segment in Self.segments(of: bytes) {
            switch segment {
            case .verbatim(let range):
                buffer.raw(SafeHTML(trusted: String(decoding: bytes[range], as: UTF8.self)))
            case .element(nil, _):
                continue
            case .element(let parsed?, _):
                attachment(parsed)?.render(into: &buffer, context: context)
            }
        }
    }

    // MARK: - The scan

    /// A run of bytes copied as they are, or one attachment element (start
    /// tag to matching end tag) with what it parsed to.
    enum Segment {
        case verbatim(Range<Int>)
        case element(Attachment?, attributes: [HTMLAttribute])
    }

    /// Whether `bytes` hold `<action-text-attachment`, ASCII
    /// case-insensitively: the fast path for a body with none.
    static func containsAttachment(_ bytes: [UInt8]) -> Bool {
        let needle = [UInt8(ascii: "<")] + SanitizerAttachment.elementName
        var index = 0
        while let found = bytes[index...].firstIndex(of: UInt8(ascii: "<")) {
            if found + needle.count <= bytes.count,
                zip(bytes[found..<(found + needle.count)], needle).allSatisfy({
                    HTMLTokenizer.lowercased($0) == $1
                })
            {
                return true
            }
            index = found + 1
        }
        return false
    }

    /// Splits `bytes` with the sanitizer's tokenizer. Newlines are not
    /// normalized, so a verbatim run is the input's own bytes.
    static func segments(of bytes: [UInt8]) -> [Segment] {
        var segments: [Segment] = []
        var tokenizer = HTMLTokenizer(preprocessed: bytes)
        /// Open elements, innermost last, each with whether it is a gallery `div`.
        var open: [(name: [UInt8], isGallery: Bool)] = []
        var runStart = 0

        func flush(to end: Int) {
            if end > runStart { segments.append(.verbatim(runStart..<end)) }
        }

        while true {
            let start = tokenizer.position
            guard let token = tokenizer.next() else { break }
            switch token {
            case .startTag(let name, let attributes, _) where name == SanitizerAttachment.elementName:
                flush(to: start)
                skipNested(name, tokenizer: &tokenizer)
                let parent = open.last
                let parsed = parse(attributes, inGallery: parent?.isGallery == true)
                segments.append(.element(parsed, attributes: attributes))
                runStart = tokenizer.position
            case .unterminatedTag(let name) where name == SanitizerAttachment.elementName:
                // An attachment start tag cut off by the end of input: nothing.
                flush(to: start)
                runStart = tokenizer.position
            case .startTag(let name, let attributes, _):
                if rawTextNames.contains(name) {
                    tokenizer.skipRawText(endingAt: name)
                } else if name == plaintextName {
                    tokenizer.skipToEnd()
                } else if !voidNames.contains(name) {
                    open.append((name, name == divName && isGalleryDiv(attributes)))
                }
            case .endTag(let name):
                if let index = open.lastIndex(where: { $0.name == name }) {
                    open.removeSubrange(index...)
                }
            case .text, .comment, .unterminatedTag:
                continue
            }
        }
        flush(to: bytes.count)
        return segments
    }

    /// Skips to the end tag that closes an attachment, counting nested
    /// attachment start tags; `/>` does not close one (as the sanitizer).
    private static func skipNested(_ name: [UInt8], tokenizer: inout HTMLTokenizer) {
        var depth = 1
        while let token = tokenizer.next() {
            switch token {
            case .startTag(let inner, _, _) where inner == name:
                depth += 1
            case .endTag(let inner) where inner == name:
                depth -= 1
                if depth == 0 { return }
            default:
                continue
            }
        }
    }

    private static func parse(_ attributes: [HTMLAttribute], inGallery: Bool) -> Attachment? {
        guard let parsed = SanitizerAttachment.parse(attributes, kinds: nil) else { return nil }
        func text(_ bytes: [UInt8]?) -> String? { bytes.map { String(decoding: $0, as: UTF8.self) } }
        func number(_ bytes: [UInt8]?) -> Int? { text(bytes).flatMap { Int($0) } }
        return Attachment(
            kind: HTMLSanitizer.AttachmentKind(String(decoding: parsed.kindName, as: UTF8.self)),
            id: text(parsed.id), url: text(parsed.url), contentType: text(parsed.contentType) ?? "",
            caption: text(parsed.caption), alt: text(parsed.alt), filename: text(parsed.filename),
            byteSize: number(parsed.filesize), presentation: inGallery ? .gallery : nil,
            width: number(parsed.width), height: number(parsed.height))
    }

    /// A `div` whose `class` (first occurrence) has the token
    /// `attachment-gallery`: Lexxy's gallery.
    private static func isGalleryDiv(_ attributes: [HTMLAttribute]) -> Bool {
        guard let value = attributes.first(where: { $0.name == classAttributeName })?.value else {
            return false
        }
        return value.split(whereSeparator: HTMLTokenizer.isWhitespace).contains { Array($0) == galleryClass }
    }

    // MARK: - The editor's value

    /// The element written back for Lexxy: its recognised attributes in
    /// stored order (the first occurrence of each, `url` only on a remote
    /// image), then what `fields` adds.
    private static func editorElement(
        _ parsed: Attachment, attributes: [HTMLAttribute], fields: EditorFields
    ) -> [UInt8] {
        var written: [(name: [UInt8], value: [UInt8])] = []
        var seen = Set<[UInt8]>()
        for attribute in attributes where seen.insert(attribute.name).inserted {
            guard
                SanitizerAllowlist.rule(
                    forAttribute: attribute.name, on: SanitizerAttachment.elementName,
                    policy: .richText) != nil
            else { continue }
            if attribute.name == SanitizerAttachment.urlName, parsed.id != nil { continue }
            written.append((attribute.name, SanitizerSerializer.withoutNULAndCR(attribute.value)))
        }
        func set(_ name: [UInt8], _ value: String) {
            if let index = written.firstIndex(where: { $0.name == name }) {
                written[index].value = Array(value.utf8)
            } else {
                written.append((name, Array(value.utf8)))
            }
        }
        switch fields {
        case .file(let url, let filename, let byteSize, let previewable):
            set(SanitizerAttachment.urlName, url)
            set(SanitizerAttachment.filenameName, filename)
            set(SanitizerAttachment.filesizeName, String(byteSize))
            set(previewableName, previewable ? "true" : "false")
        case .content(let template):
            set(contentName, template.renderedHTML())
        case .unchanged:
            break
        }
        var element: [UInt8] = [UInt8(ascii: "<")] + SanitizerAttachment.elementName
        for (name, value) in written {
            element.append(UInt8(ascii: " "))
            element += name
            element += Array("=\"".utf8)
            SanitizerSerializer.appendEscapedAttributeValue(value, to: &element)
            element.append(UInt8(ascii: "\""))
        }
        element += Array("></action-text-attachment>".utf8)
        return element
    }

    private static let rawTextNames: Set<[UInt8]> = Set(
        ["script", "style", "textarea", "title", "xmp", "noembed", "noframes", "noscript", "iframe"].map {
            Array($0.utf8)
        })
    private static let plaintextName = Array("plaintext".utf8)
    /// The HTML void elements: never pushed, as they have no end tag.
    private static let voidNames: Set<[UInt8]> = Set(
        [
            "area", "base", "br", "col", "embed", "hr", "img", "input", "link", "meta", "source", "track",
            "wbr",
        ].map { Array($0.utf8) })
    private static let divName = Array("div".utf8)
    private static let classAttributeName = Array("class".utf8)
    private static let galleryClass = Array("attachment-gallery".utf8)
    private static let previewableName = Array("previewable".utf8)
    private static let contentName = Array("content".utf8)
}
