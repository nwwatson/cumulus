/// The one reading of ADR 0075 decision 2's reference grammar, shared by the
/// serializer (which decides whether a stored `<action-text-attachment>` is
/// kept) and `RichText` (which reads it back at render). Internal.
///
/// The decision is made on the **first occurrence** of `sgid`,
/// `content-type` and `url` (ADR 0031 decision 4), on values with U+0000
/// removed and CR written as LF, as for every attribute:
///
/// - `content-type` is required: ASCII-lowercased, `type "/" subtype`, both
///   non-empty, bytes from `[a-z0-9.+-]`, at most 127 bytes; or exactly
///   `image/*`, which Lexxy writes for a pasted `<img>` (ADR 0075's
///   amendment of 2026-12-16).
/// - With `sgid`: `<kind>:<id>`, the kind a well-formed name other than
///   `remote_image` (and, for the sanitizer, one of its kinds), the id 1–64
///   bytes of `[A-Za-z0-9_-]`. A present `sgid` must match, even an empty one.
/// - Without `sgid`: kind `remote_image`, which needs a `url` that passes the
///   `img src` rule and is non-empty after cleaning.
enum SanitizerAttachment {
    /// `action-text-attachment`, as the tokenizer reads it (lowercased).
    static let elementName = Array("action-text-attachment".utf8)

    /// The kind name of an attachment with no `sgid`: Rails' `RemoteImage`.
    static let remoteImageName = Array("remote_image".utf8)

    /// One start tag, read. Every field holds a value that passed its rule;
    /// a field whose value failed is `nil` (the serializer drops it).
    struct Parsed: Equatable {
        var kindName: [UInt8]
        /// `nil` for a remote image.
        var id: [UInt8]?
        /// Cleaned by the `img src` rule; a remote image only.
        var url: [UInt8]?
        /// Lowercased.
        var contentType: [UInt8]
        var caption: [UInt8]?
        var alt: [UInt8]?
        var filename: [UInt8]?
        var filesize: [UInt8]?
        var width: [UInt8]?
        var height: [UInt8]?
        var isGalleryPresentation: Bool
    }

    /// Reads `attributes`, or returns `nil` when the element must be dropped.
    /// `kinds` are the kind names that may be kept; `nil` accepts any
    /// well-formed name (how `RichText` reads a body).
    static func parse(_ attributes: [HTMLAttribute], kinds: Set<[UInt8]>?) -> Parsed? {
        var first: [[UInt8]: [UInt8]] = [:]
        for attribute in attributes where first[attribute.name] == nil {
            first[attribute.name] = SanitizerSerializer.withoutNULAndCR(attribute.value)
        }
        guard let rawType = first[contentTypeName], let contentType = validContentType(rawType) else {
            return nil
        }
        var parsed = Parsed(
            kindName: remoteImageName, id: nil, url: nil, contentType: contentType, caption: nil, alt: nil,
            filename: nil, filesize: nil, width: nil, height: nil, isGalleryPresentation: false)
        if let reference = first[sgidName] {
            guard let split = splitReference(reference), kinds?.contains(split.kind) ?? true else {
                return nil
            }
            parsed.kindName = split.kind
            parsed.id = split.id
        } else {
            guard kinds?.contains(remoteImageName) ?? true,
                let raw = first[urlName],
                let url = SanitizerURL.cleaned(raw, allowing: SanitizerURL.imageSchemes), !url.isEmpty
            else { return nil }
            parsed.url = url
        }
        parsed.caption = first[captionName]
        parsed.alt = first[altName]
        parsed.filename = first[filenameName]
        parsed.filesize = first[filesizeName].flatMap(digits)
        parsed.width = first[widthName].flatMap(digits)
        parsed.height = first[heightName].flatMap(digits)
        parsed.isGalleryPresentation = first[presentationName] == galleryValue
        return parsed
    }

    /// `<kind>:<id>`, split at the first `:`; `nil` unless both halves pass.
    static func splitReference(_ value: [UInt8]) -> (kind: [UInt8], id: [UInt8])? {
        guard let colon = value.firstIndex(of: UInt8(ascii: ":")) else { return nil }
        let kind = Array(value[..<colon])
        let id = Array(value[(colon + 1)...])
        guard isKindName(kind), kind != remoteImageName, isID(id) else { return nil }
        return (kind, id)
    }

    /// `[a-z][a-z0-9_]{0,31}`: an `AttachmentKind` name that can match.
    static func isKindName(_ name: [UInt8]) -> Bool {
        guard let head = name.first, (1...32).contains(name.count), isLowercaseLetter(head) else {
            return false
        }
        return name.allSatisfy { isLowercaseLetter($0) || isDigit($0) || $0 == UInt8(ascii: "_") }
    }

    /// 1–64 bytes of `[A-Za-z0-9_-]`.
    static func isID(_ id: [UInt8]) -> Bool {
        (1...64).contains(id.count)
            && id.allSatisfy {
                HTMLCharacterReferences.isASCIIAlphanumeric($0) || $0 == UInt8(ascii: "_")
                    || $0 == UInt8(ascii: "-")
            }
    }

    /// The lowercased content type, or `nil` when it fails the grammar.
    static func validContentType(_ value: [UInt8]) -> [UInt8]? {
        let lowered = value.map(HTMLTokenizer.lowercased)
        if lowered == anyImageType { return lowered }
        guard lowered.count <= 127, let slash = lowered.firstIndex(of: UInt8(ascii: "/")),
            slash > 0, slash < lowered.count - 1
        else { return nil }
        for (index, byte) in lowered.enumerated() where index != slash {
            guard
                isLowercaseLetter(byte) || isDigit(byte) || byte == UInt8(ascii: ".")
                    || byte == UInt8(ascii: "+") || byte == UInt8(ascii: "-")
            else { return nil }
        }
        return lowered
    }

    /// One or more ASCII digits.
    static func digits(_ value: [UInt8]) -> [UInt8]? {
        !value.isEmpty && value.allSatisfy(isDigit) ? value : nil
    }

    private static func isLowercaseLetter(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(byte)
    }

    private static func isDigit(_ byte: UInt8) -> Bool {
        (UInt8(ascii: "0")...UInt8(ascii: "9")).contains(byte)
    }

    static let sgidName = Array("sgid".utf8)
    static let contentTypeName = Array("content-type".utf8)
    static let urlName = Array("url".utf8)
    static let captionName = Array("caption".utf8)
    static let altName = Array("alt".utf8)
    static let filenameName = Array("filename".utf8)
    static let filesizeName = Array("filesize".utf8)
    static let widthName = Array("width".utf8)
    static let heightName = Array("height".utf8)
    static let presentationName = Array("presentation".utf8)
    static let galleryValue = Array("gallery".utf8)
    /// ADR 0075's amendment of 2026-12-16: the one `type/*` accepted.
    static let anyImageType = Array("image/*".utf8)
}
