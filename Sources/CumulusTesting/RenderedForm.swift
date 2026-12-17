import CumulusCore
import Foundation

/// One form of a rendered page, read as a browser would submit it — so a
/// test can check that every field name the template types matches its
/// `Draft` (ADR 0028 decision 2).
///
/// Rails analogue: none directly. Rails' `form_with` builds the names, so a
/// Rails test needs no such check; the nearest is `assert_select` on the
/// form plus a controller test's `params`. Here the developer types each
/// `name` by hand, and a misspelt optional field decodes as nil and erases
/// the stored value on save, so every form gets a round-trip test:
///
/// ```swift
/// @Test func editFormRoundTrips() throws {
///     let post = Post.filled                       // every Draft field set
///     let context = RenderContext(csrfToken: "test")
///     let html = AdminPostsEdit(post: post, savedSlug: post.slug, categories: [.filled], errors: [])
///         .renderedHTML(context: context)
///
///     let form = try RenderedForm(html, id: "post_form")
///     let draft = try form.decode(Post.Draft.self)
///     #expect(form.unsetFields(of: draft).isEmpty)
///     #expect(form["authenticity_token"] == "test")
///     #expect(form["_method"] == "patch")          // the new page expects nil
///
///     var saved = post
///     saved.apply(draft)
///     #expect(saved == post)
/// }
/// ```
///
/// It is a small scanner for HTML the app itself rendered, not an HTML
/// parser. What it models:
///
/// - One form, found by its `id`, plus controls anywhere on the page whose
///   `form` attribute names it; a control inside it whose `form` names
///   another form is left out.
/// - Disabled controls and options, unchecked checkboxes and radios,
///   nameless controls, buttons and `submit`/`reset`/`image` inputs submit
///   nothing. A checkbox without a `value` submits `on`.
/// - A select submits its last selected option, or with nothing selected
///   its first enabled option; a `multiple` select submits every selected
///   option. An option without a `value` submits its text, trimmed.
/// - A textarea drops one newline right after its start tag.
/// - The five character references Cumulus writes (`&amp;`, `&lt;`, `&gt;`,
///   `&quot;`, `&#39;`) are decoded; any other is left as written.
/// - Comments, `<script>`, `<style>` and `<title>` hold no controls.
/// - A `multipart/form-data` form is read. A named, enabled file input adds
///   no entry and decodes as an input left empty (`nil` for an
///   `UploadedFile?`), and ``unsetFields(of:)`` counts its name as sent
///   (ADR 0085).
///
/// What it refuses, by throwing, rather than guess: a `<fieldset
/// disabled>`, an `<optgroup disabled>`, a form `enctype` other than
/// `application/x-www-form-urlencoded` or `multipart/form-data`, a named,
/// enabled `<input type="file">` in a form that is not multipart, and a list box — a select the form
/// submits, without `multiple`, whose `size` is greater than 1, which a
/// browser submits nothing for when no option is selected. `size` is read
/// as a browser reads it: leading whitespace and a `+` are skipped and
/// anything after the digits is ignored, so `" 3"` and `"3px"` are 3. A
/// `size` of 1 or 0, or one with no leading digits (`""`, `"-3"`, `"abc"`),
/// is read as a drop-down. A `multiple` select is modelled whatever its
/// `size`.
///
/// What it does not model: `<template>` and `<noscript>` content is read as
/// ordinary markup; a browser's per-type value sanitization (it strips
/// newlines from a text input, drops `:00` seconds from a `datetime-local`
/// value, and blanks a value it cannot parse); `dirname` and `_charset_`;
/// the submit button's own name and value; and a submitter's `formenctype`.
///
/// It reads fields only; a token for a request comes from ``TestBrowser``.
/// It sends no request, so it needs neither `VaporTesting` nor `Testing`.
public struct RenderedForm: Sendable {
    /// What the form submits, in page order; values as scanned, with
    /// newlines as `\n`. A `var`, so a framework test can change a value
    /// before submitting.
    package var entries: [(name: String, value: String)]

    /// The names of the named, enabled file inputs that belong to the form.
    /// Not public (ADR 0085): ``decode(_:)`` and ``unsetFields(of:)`` use it.
    let fileInputs: [String]

    /// Reads the form whose `id` is `id` from `html`, a whole rendered page.
    ///
    /// Throws when no form or more than one has the `id`, when a form starts
    /// inside another, when the page ends inside the form, a `<textarea>`,
    /// a `<select>` or a tag, and for each construct listed as refused on
    /// the type.
    public init(_ html: String, id: String) throws {
        var scanner = FormScanner(bytes: Array(html.utf8), id: id)
        entries = try scanner.scan()
        fileInputs = scanner.fileInputs
    }

    /// The value the form submits for `name` — the last one, when several
    /// controls share it, as the decoder reads it — with newlines as sent
    /// (`\r\n`); `nil` when the form submits no such name.
    ///
    /// Any field, read by name: `form["_method"]`, `form["authenticity_token"]`.
    public subscript(name: String) -> String? {
        guard let value = entries.last(where: { $0.name == name })?.value else { return nil }
        return String(decoding: Self.crlf(Array(value.utf8)), as: UTF8.self)
    }

    /// Decodes what the form submits into `type`, with the decoder
    /// `req.form` uses — the same rules, the same ``FormError``.
    ///
    /// Each file input's name is handed over as an input left empty, as the
    /// server reads a browser's submit with no file chosen: an
    /// `UploadedFile?` decodes `nil` (ADR 0085).
    ///
    /// Rails analogue: the `params` a controller test would receive.
    public func decode<T: Decodable>(_ type: T.Type) throws(FormError) -> T {
        let files = Dictionary(
            fileInputs.map { ($0, MultipartBody.FileField.emptyInput) },
            uniquingKeysWith: { first, _ in first })
        return try FormDecoder.decode(type, fromURLEncoded: urlEncodedBody, files: files)
    }

    /// The names of `draft`'s properties that are a nil optional or a
    /// `false` `Bool`, in declaration order. A property named by one of the
    /// form's file inputs is not listed: the form sends that name (ADR 0085).
    ///
    /// On a fixture with every field set and every box checked, this is
    /// empty unless a field name is misspelt in the template, or a `Draft`
    /// field is missing from the form or the fixture. An optional set to
    /// any value, `false` included, is not listed, and neither is a blank
    /// `String`.
    public func unsetFields<Draft>(of draft: Draft) -> [String] {
        Mirror(reflecting: draft).children.compactMap { child in
            guard let label = child.label, !fileInputs.contains(label) else { return nil }
            let mirror = Mirror(reflecting: child.value)
            if mirror.displayStyle == .optional { return mirror.children.isEmpty ? label : nil }
            return (child.value as? Bool) == false ? label : nil
        }
    }

    /// The `application/x-www-form-urlencoded` body a browser would send:
    /// every newline as `\r\n`, then UTF-8 percent-encoded with letters,
    /// digits and `*-._` kept and a space written `+`.
    package var urlEncodedBody: String {
        entries.map { Self.percentEncoded($0.name) + "=" + Self.percentEncoded($0.value) }.joined(
            separator: "&")
    }

    /// `\r\n`, a lone `\r` and a lone `\n` all become `\r\n`, as a browser
    /// writes them in a submitted form.
    static func crlf(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        result.reserveCapacity(bytes.count)
        var index = 0
        while index < bytes.count {
            let byte = bytes[index]
            if byte == .cr || byte == .lf {
                result += [.cr, .lf]
                index += byte == .cr && index + 1 < bytes.count && bytes[index + 1] == .lf ? 2 : 1
            } else {
                result.append(byte)
                index += 1
            }
        }
        return result
    }

    static func percentEncoded(_ text: String) -> String {
        let hex = Array("0123456789ABCDEF".utf8)
        var result: [UInt8] = []
        for byte in crlf(Array(text.utf8)) {
            switch byte {
            case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"),
                UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "*"), UInt8(ascii: "-"),
                UInt8(ascii: "."),
                UInt8(ascii: "_"):
                result.append(byte)
            case UInt8(ascii: " "):
                result.append(UInt8(ascii: "+"))
            default:
                result += [UInt8(ascii: "%"), hex[Int(byte >> 4)], hex[Int(byte & 0x0F)]]
            }
        }
        return String(decoding: result, as: UTF8.self)
    }
}

/// Why ``RenderedForm`` could not read a page. A test sees its
/// `description`; apps never name the type.
package enum RenderedFormError: Error, Equatable, Sendable, CustomStringConvertible {
    /// No `<form>` start tag has this `id`.
    case formNotFound(id: String)
    /// More than one `<form>` start tag has this `id`.
    case duplicateForm(id: String)
    /// A `<form>` start tag appears before the previous form's `</form>`.
    case nestedForm
    /// The page ends inside the target form, a `<textarea>`, a `<select>`
    /// or a tag; `element` is its name.
    case unterminated(element: String)
    /// Something a browser handles and the scanner does not, as written:
    /// `<fieldset disabled>`, `<optgroup disabled>`, a form `enctype`
    /// other than urlencoded or multipart, or a `<select size>` greater than
    /// 1 without `multiple`.
    case unsupported(_ construct: String)
    /// A named, enabled file input in a form that is not
    /// `multipart/form-data`; `name` is the first such input.
    case fileInputWithoutMultipart(name: String)

    package var description: String {
        switch self {
        case .formNotFound(let id): "No <form> on the page has id=\"\(id)\"."
        case .duplicateForm(let id): "More than one <form> on the page has id=\"\(id)\"."
        case .nestedForm: "A <form> starts inside another <form>."
        case .unterminated(let element): "The page ends inside a <\(element)>."
        case .unsupported(let construct):
            "RenderedForm does not model \(construct), so it cannot say what a browser would submit."
        case .fileInputWithoutMultipart(let name):
            "The file input \"\(name)\" is in a form without enctype=\"multipart/form-data\", so a browser would send only the file's name."
        }
    }
}

// MARK: The scanner

extension UInt8 {
    fileprivate static let cr = UInt8(ascii: "\r")
    fileprivate static let lf = UInt8(ascii: "\n")

    fileprivate var isASCIILetter: Bool {
        (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(self | 0x20)
    }

    fileprivate var isHTMLWhitespace: Bool {
        self == UInt8(ascii: " ") || self == UInt8(ascii: "\t") || self == .lf || self == .cr || self == 0x0C
    }

    fileprivate var asciiLowercased: UInt8 {
        (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(self) ? self | 0x20 : self
    }
}

/// One start tag: its lowercased name and attributes, the first of two
/// with one name kept. Values are raw bytes, references not yet decoded.
private struct Tag {
    var name: String
    var attributes: [String: [UInt8]] = [:]

    func has(_ attribute: String) -> Bool { attributes[attribute] != nil }

    /// The attribute's value with references decoded.
    func value(_ attribute: String) -> String? {
        attributes[attribute].map(decoded)
    }
}

/// Bytes as text, with the five references Cumulus writes decoded.
private func decoded(_ bytes: some Collection<UInt8>) -> String {
    TestBrowser.decodeReferences(Substring(String(decoding: bytes, as: UTF8.self)))
}

/// `text` read by the HTML standard's rules for parsing non-negative
/// integers: leading ASCII whitespace is skipped, one `+` is allowed, and
/// whatever follows the digits is ignored. `nil` when no digit comes first,
/// as for `""`, `"-3"` or `"abc"`.
private func nonNegativeInteger(_ text: String) -> Int? {
    var rest = text.utf8.drop { [0x20, 0x09, 0x0A, 0x0C, 0x0D].contains($0) }
    if rest.first == UInt8(ascii: "+") { rest = rest.dropFirst() }
    let digits = rest.prefix { (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
    guard !digits.isEmpty else { return nil }
    // A run of digits too long for `Int` is still a size above 1.
    return Int(String(decoding: digits, as: UTF8.self)) ?? Int.max
}

/// An open `<select>` and the options seen so far.
private struct OpenSelect {
    var name: String
    /// Whether it submits at all: named, enabled and in the target form.
    var submits: Bool
    var multiple: Bool
    var options: [(value: String, selected: Bool, disabled: Bool)] = []

    /// What it submits, as ADR 0028 decision 2 and the HTML standard say.
    var values: [String] {
        guard submits else { return [] }
        if multiple { return options.filter { $0.selected && !$0.disabled }.map(\.value) }
        if let chosen = options.last(where: \.selected) { return chosen.disabled ? [] : [chosen.value] }
        return options.first { !$0.disabled }.map { [$0.value] } ?? []
    }
}

private struct FormScanner {
    let bytes: [UInt8]
    let id: String
    var index = 0
    var entries: [(name: String, value: String)] = []
    /// Whether a form is open, and whether it is the target.
    var inForm = false
    var inTarget = false
    var targetsFound = 0
    var multipart = false
    var fileInputs: [String] = []
    var select: OpenSelect?

    init(bytes: [UInt8], id: String) {
        self.bytes = bytes
        self.id = id
    }

    mutating func scan() throws(RenderedFormError) -> [(name: String, value: String)] {
        while index < bytes.count {
            guard bytes[index] == UInt8(ascii: "<") else {
                index += 1
                continue
            }
            if starts(with: "<!--", at: index) {
                index = position(of: "-->", from: index + 4).map { $0 + 3 } ?? bytes.count
            } else if at(index + 1, is: UInt8(ascii: "!")) || at(index + 1, is: UInt8(ascii: "?")) {
                index = position(of: ">", from: index + 2).map { $0 + 1 } ?? bytes.count
            } else if at(index + 1, is: UInt8(ascii: "/")), index + 2 < bytes.count,
                bytes[index + 2].isASCIILetter
            {
                try endTag()
            } else if index + 1 < bytes.count, bytes[index + 1].isASCIILetter {
                try startTag()
            } else {
                index += 1
            }
        }
        if select != nil { throw .unterminated(element: "select") }
        if inTarget { throw .unterminated(element: "form") }
        if targetsFound == 0 { throw .formNotFound(id: id) }
        // At the end, not in `input(_:)`: a `form="id"` input can come before
        // the `<form>` tag, when the enctype is not yet known.
        if !multipart, let name = fileInputs.first { throw .fileInputWithoutMultipart(name: name) }
        return entries
    }

    // MARK: Tags

    private mutating func endTag() throws(RenderedFormError) {
        index += 2
        let name = readName()
        guard let close = position(of: ">", from: index) else { throw .unterminated(element: name) }
        index = close + 1
        switch name {
        case "form":
            inForm = false
            inTarget = false
        case "select":
            if let open = select {
                for value in open.values { entries.append((open.name, value)) }
            }
            select = nil
        default: break
        }
    }

    private mutating func startTag() throws(RenderedFormError) {
        index += 1
        let tag = try readTag()
        switch tag.name {
        case "form": try form(tag)
        case "input": try input(tag)
        case "select":
            let name = tag.value("name") ?? ""
            let submits = !name.isEmpty && !tag.has("disabled") && belongs(tag)
            let multiple = tag.has("multiple")
            if submits, !multiple, let size = tag.value("size"), let rows = nonNegativeInteger(size), rows > 1
            {
                throw .unsupported("<select size=\"\(size)\">")
            }
            select = OpenSelect(name: name, submits: submits, multiple: multiple)
        case "option":
            guard select != nil else { break }
            let value = tag.value("value") ?? optionText()
            select?.options.append((value, tag.has("selected"), tag.has("disabled")))
        case "textarea":
            let content = try rawText(of: "textarea")
            guard let name = tag.value("name"), !name.isEmpty, !tag.has("disabled"), belongs(tag) else {
                break
            }
            entries.append((name, textareaValue(content)))
        case "script", "style", "title":
            _ = try rawText(of: tag.name)
        case "fieldset" where tag.has("disabled"):
            throw .unsupported("<fieldset disabled>")
        case "optgroup" where tag.has("disabled"):
            throw .unsupported("<optgroup disabled>")
        default: break
        }
    }

    private mutating func form(_ tag: Tag) throws(RenderedFormError) {
        if inForm { throw .nestedForm }
        inForm = true
        guard tag.value("id") == id else { return }
        targetsFound += 1
        if targetsFound > 1 { throw .duplicateForm(id: id) }
        inTarget = true
        if let enctype = tag.value("enctype") {
            switch enctype.lowercased() {
            case "application/x-www-form-urlencoded": break
            case "multipart/form-data": multipart = true
            default: throw .unsupported("enctype=\"\(enctype)\"")
            }
        }
    }

    private mutating func input(_ tag: Tag) throws(RenderedFormError) {
        guard let name = tag.value("name"), !name.isEmpty, !tag.has("disabled"), belongs(tag) else { return }
        switch tag.value("type")?.lowercased() ?? "text" {
        case "file": fileInputs.append(name)
        case "submit", "button", "reset", "image": return
        case "checkbox", "radio":
            if tag.has("checked") { entries.append((name, tag.value("value") ?? "on")) }
        default:
            entries.append((name, tag.value("value") ?? ""))
        }
    }

    /// Whether a control belongs to the target form: by its `form`
    /// attribute when it has one, else by sitting inside the form.
    private func belongs(_ tag: Tag) -> Bool {
        if let owner = tag.value("form") { return owner == id }
        return inTarget
    }

    // MARK: Pieces

    /// A tag or attribute name, lowercased: up to whitespace, `/`, `>` or,
    /// for an attribute, `=`.
    private mutating func readName(stoppingAtEquals: Bool = false) -> String {
        let start = index
        while index < bytes.count {
            let byte = bytes[index]
            if byte.isHTMLWhitespace || byte == UInt8(ascii: "/") || byte == UInt8(ascii: ">") { break }
            if stoppingAtEquals, byte == UInt8(ascii: "="), index > start { break }
            index += 1
        }
        return String(decoding: bytes[start..<index].map(\.asciiLowercased), as: UTF8.self)
    }

    /// The rest of a start tag, from its name to just past its `>`.
    private mutating func readTag() throws(RenderedFormError) -> Tag {
        var tag = Tag(name: readName())
        while true {
            while index < bytes.count, bytes[index].isHTMLWhitespace || bytes[index] == UInt8(ascii: "/") {
                index += 1
            }
            guard index < bytes.count else { throw .unterminated(element: tag.name) }
            if bytes[index] == UInt8(ascii: ">") {
                index += 1
                return tag
            }
            let name = readName(stoppingAtEquals: true)
            skipWhitespace()
            var value: [UInt8] = []
            if at(index, is: UInt8(ascii: "=")) {
                index += 1
                skipWhitespace()
                guard index < bytes.count else { throw .unterminated(element: tag.name) }
                let quote = bytes[index]
                if quote == UInt8(ascii: "\"") || quote == UInt8(ascii: "'") {
                    guard let close = position(of: quote, from: index + 1) else {
                        throw .unterminated(element: tag.name)
                    }
                    value = Array(bytes[(index + 1)..<close])
                    index = close + 1
                } else {
                    let start = index
                    while index < bytes.count, !bytes[index].isHTMLWhitespace,
                        bytes[index] != UInt8(ascii: ">")
                    {
                        index += 1
                    }
                    value = Array(bytes[start..<index])
                }
            }
            if tag.attributes[name] == nil { tag.attributes[name] = value }
        }
    }

    /// The content of a raw-text element up to its end tag, which is
    /// consumed. A `<textarea>` without one is an error; any other runs to
    /// the end of the page, as in a browser.
    private mutating func rawText(of name: String) throws(RenderedFormError) -> ArraySlice<UInt8> {
        let closer = Array("</\(name)".utf8)
        var search = index
        while let found = position(of: closer, from: search, ignoringCase: true) {
            let after = found + closer.count
            if after == bytes.count || bytes[after].isHTMLWhitespace || bytes[after] == UInt8(ascii: "/")
                || bytes[after] == UInt8(ascii: ">")
            {
                let content = bytes[index..<found]
                guard let close = position(of: ">", from: after) else { throw .unterminated(element: name) }
                index = close + 1
                return content
            }
            search = found + 1
        }
        if name == "textarea" { throw .unterminated(element: name) }
        let content = bytes[index...]
        index = bytes.count
        return content
    }

    /// A textarea's value: line breaks normalized to `\n` as an HTML parser
    /// does, then one leading `\n` dropped, then references decoded.
    private func textareaValue(_ content: ArraySlice<UInt8>) -> String {
        var normalized: [UInt8] = []
        var position = content.startIndex
        while position < content.endIndex {
            let byte = content[position]
            if byte == .cr {
                normalized.append(.lf)
                position += position + 1 < content.endIndex && content[position + 1] == .lf ? 2 : 1
            } else {
                normalized.append(byte)
                position += 1
            }
        }
        if normalized.first == .lf { normalized.removeFirst() }
        return decoded(normalized)
    }

    /// An option's text up to the next tag, references decoded, with ASCII
    /// whitespace trimmed and collapsed. Leaves the scan where it is.
    private func optionText() -> String {
        let end = position(of: "<", from: index) ?? bytes.count
        let words = decoded(bytes[index..<end]).utf8.split { $0.isHTMLWhitespace }
        return words.map { String(decoding: $0, as: UTF8.self) }.joined(separator: " ")
    }

    private mutating func skipWhitespace() {
        while index < bytes.count, bytes[index].isHTMLWhitespace { index += 1 }
    }

    private func at(_ position: Int, is byte: UInt8) -> Bool {
        position < bytes.count && bytes[position] == byte
    }

    private func starts(with text: String, at position: Int) -> Bool {
        let needle = Array(text.utf8)
        return position + needle.count <= bytes.count
            && Array(bytes[position..<(position + needle.count)]) == needle
    }

    private func position(of byte: UInt8, from start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        return bytes[start...].firstIndex(of: byte)
    }

    private func position(of text: String, from start: Int) -> Int? {
        position(of: Array(text.utf8), from: start, ignoringCase: false)
    }

    private func position(of needle: [UInt8], from start: Int, ignoringCase: Bool) -> Int? {
        guard !needle.isEmpty, start + needle.count <= bytes.count else { return nil }
        for candidate in start...(bytes.count - needle.count) {
            var matches = true
            for offset in 0..<needle.count {
                let byte = bytes[candidate + offset]
                if (ignoringCase ? byte.asciiLowercased : byte) != needle[offset] {
                    matches = false
                    break
                }
            }
            if matches { return candidate }
        }
        return nil
    }
}
