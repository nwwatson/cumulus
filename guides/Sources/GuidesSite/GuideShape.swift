import Markdown

/// The parts every guide has, in order (ADR 0099): the title, an
/// introduction, what the reader will know, "Before you start", the guide's
/// own sections and "What's next".
///
/// Rails analogue: the Rails Guides guidelines ask for most of these. Here
/// `bin/guides check` refuses a guide without them.
enum GuideShape {
    static let promise = "After reading this guide, you will know:"
    static let start = "Before you start"
    static let end = "What's next"

    /// The faults in one guide's outline. How many guides "What's next" links
    /// to depends on how many there are, so `Site` checks that.
    static func faults(in document: Document, file: String) -> [GuideError] {
        let blocks = Array(document.children)
        guard let title = blocks.first as? Heading, title.level == 1 else {
            return [GuideError(file: file, line: 1, message: "a guide starts with one # heading")]
        }
        var errors: [GuideError] = []
        func fail(_ markup: any Markup, _ message: String) {
            errors.append(GuideError(file: file, line: line(of: markup), message: message))
        }

        let sections = blocks.indices.filter { (blocks[$0] as? Heading)?.level == 2 }
        let opening = blocks[1..<(sections.first ?? blocks.count)]
        if let index = opening.firstIndex(where: { text(of: $0) == promise }) {
            if !opening[..<index].contains(where: { $0 is Paragraph }) {
                fail(blocks[index], "an introduction comes before \"\(promise)\"")
            }
            let next = index + 1 < opening.endIndex ? blocks[index + 1] : nil
            if !(3...5).contains((next as? UnorderedList)?.childCount ?? 0) {
                fail(blocks[index], "\"\(promise)\" is followed by a list of three to five points")
            }
        } else {
            fail(title, "the introduction is followed by \"\(promise)\"")
        }

        if let first = sections.first, text(of: blocks[first]) != start {
            fail(blocks[first], "the first section is \"## \(start)\"")
        }
        if let last = sections.last, text(of: blocks[last]) != end {
            fail(blocks[last], "the last section is \"## \(end)\"")
        }
        if sections.count < 3 {
            fail(title, "a guide has \"## \(start)\", sections of its own and \"## \(end)\"")
        }
        for (position, index) in sections.enumerated() {
            let next = position + 1 < sections.count ? sections[position + 1] : blocks.count
            if next == index + 1 { fail(blocks[index], "this section is empty") }
        }
        return errors
    }

    /// A heading's or paragraph's text, with the straight apostrophe the
    /// author typed: the parser makes it a curly one.
    static func text(of markup: any Markup) -> String? {
        let text = (markup as? Heading)?.plainText ?? (markup as? Paragraph)?.plainText
        return text?.replacing("\u{2019}", with: "'")
    }

    static func line(of markup: any Markup) -> Int { markup.range?.lowerBound.line ?? 1 }
}

/// The three boxes a guide can use (ADR 0099). A block quote names its box in
/// bold: `> **Note:** …`.
enum GuideBox: String, CaseIterable {
    case rails = "Coming from Rails:"
    case note = "Note:"
    case warning = "Warning:"

    init?(_ quote: BlockQuote) {
        guard let paragraph = quote.child(at: 0) as? Paragraph, let label = paragraph.child(at: 0) as? Strong
        else { return nil }
        self.init(rawValue: label.plainText)
    }

    var cssClass: String {
        switch self {
        case .rails: "rails"
        case .note: "note"
        case .warning: "warning"
        }
    }
}

/// Where a link in a guide goes.
enum GuideLink: Equatable {
    /// `https:`, `http:` or `mailto:`; left as written and not checked.
    case external
    /// `writes.md`, `writes.md#a-section`, or `#a-section` in the same guide
    /// (`slug` is nil).
    case guide(slug: String?, anchor: String?)
    case invalid

    init(_ destination: String) {
        if ["https:", "http:", "mailto:"].contains(where: destination.hasPrefix) {
            self = .external
            return
        }
        let parts = destination.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        let file = parts.first.map(String.init) ?? ""
        let anchor = parts.count == 2 ? String(parts[1]) : nil
        if file.isEmpty, let anchor, !anchor.isEmpty {
            self = .guide(slug: nil, anchor: anchor)
        } else if file.hasSuffix(".md"), !file.contains("/"), anchor != "" {
            self = .guide(slug: String(file.dropLast(3)), anchor: anchor)
        } else {
            self = .invalid
        }
    }

    /// The link on the built page: `writes.html#a-section`.
    func href(_ destination: String) -> String {
        guard case .guide(let slug, let anchor) = self else { return destination }
        return (slug.map { "\($0).html" } ?? "") + (anchor.map { "#\($0)" } ?? "")
    }
}
