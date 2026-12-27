import CumulusView
import Foundation
import Markdown

/// One entry of a guide's table of contents.
struct Section: Equatable {
    let anchor: String
    let title: String
}

/// A guide read from `source/<slug>.md`: its title, its sections, its HTML
/// body and the files its code blocks make up.
struct Guide {
    let slug: String
    let title: String
    let sections: [Section]
    let body: SafeHTML
    /// The guide's module, `ActiveModels` for `active-models.md`. Its files
    /// go in `Samples/ActiveModels`.
    let module: String
    let samples: [Sample]

    /// Reads one guide. `root` is the `guides/` directory.
    static func load(slug: String, root: URL) throws -> Guide {
        let file = "source/\(slug).md"
        let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
        let module = moduleStem(slug)
        let document = Document(parsing: text)
        // Two passes: a block is coloured with all of its file in view, and
        // later blocks can add to that file.
        var samples = SampleCollector(file: file, directory: "Samples/\(module)")
        samples.visit(document)
        var writer = GuideWriter(file: file, samples: samples)
        writer.visit(document)
        let errors = (samples.errors + writer.errors).sorted { $0.line < $1.line }
        guard errors.isEmpty else { throw GuideErrors(errors: errors) }
        guard let title = writer.title else {
            throw GuideErrors(errors: [
                GuideError(file: file, line: 1, message: "a guide starts with one # heading")
            ])
        }
        return Guide(
            slug: slug, title: title, sections: writer.sections, body: SafeHTML(trusted: writer.html),
            module: module, samples: samples.files.values.sorted { $0.path < $1.path })
    }

    /// `active-models` → `ActiveModels`.
    static func moduleStem(_ slug: String) -> String {
        slug.split(whereSeparator: { $0 == "-" || $0 == "_" })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
    }
}

/// Every fault found in one guide.
public struct GuideErrors: Error, CustomStringConvertible {
    public let errors: [GuideError]
    public var description: String { errors.map(\.description).joined(separator: "\n") }
}

extension CodeBlock {
    /// The Markdown line of the block's first line of code.
    fileprivate var firstLine: Int { (range?.lowerBound.line ?? 0) + 1 }
}

/// Puts a guide's code blocks together into the files they name.
///
/// A `swift` or template block that names no file is refused: that code would
/// be shown without being compiled.
private struct SampleCollector: MarkupWalker {
    let file: String
    let directory: String
    var files: [String: Sample] = [:]
    /// The lines each block shows, by the block's `firstLine`.
    var shown: [Int: [Int]] = [:]
    var errors: [GuideError] = []

    mutating func visitCodeBlock(_ block: CodeBlock) {
        switch Fence(block.language) {
        case .plain: break
        case .invalid(let message):
            errors.append(GuideError(file: file, line: block.firstLine - 1, message: message))
        case .sample(let name):
            shown[block.firstLine] = files[name, default: Sample(path: "\(directory)/\(name)")]
                .append(block.code, from: block.firstLine)
        }
    }
}

/// Walks a guide's Markdown and writes its HTML. Markup with no rule here is
/// refused, rather than dropped.
private struct GuideWriter: MarkupWalker {
    let file: String
    let samples: SampleCollector
    var html = ""
    var title: String?
    var sections: [Section] = []
    var errors: [GuideError] = []

    init(file: String, samples: SampleCollector) {
        self.file = file
        self.samples = samples
    }

    private mutating func fail(_ markup: any Markup, _ message: String) {
        errors.append(GuideError(file: file, line: markup.range?.lowerBound.line ?? 1, message: message))
    }

    private mutating func wrap(_ tag: String, _ markup: any Markup, attributes: String = "") {
        html += "<\(tag)\(attributes)>"
        descendInto(markup)
        html += "</\(tag)>"
    }

    mutating func defaultVisit(_ markup: any Markup) {
        if markup is Document { return descendInto(markup) }
        fail(markup, "no rule for \(type(of: markup)) in a guide")
    }

    mutating func visitHeading(_ heading: Heading) {
        if heading.level == 1 {
            if title != nil { fail(heading, "a guide has one # heading") }
            title = heading.plainText
            return
        }
        let words = heading.plainText.lowercased().split { !$0.isLetter && !$0.isNumber }
        let anchor = words.joined(separator: "-")
        if sections.contains(where: { $0.anchor == anchor }) {
            fail(heading, "two headings share #\(anchor)")
        }
        sections.append(Section(anchor: anchor, title: heading.plainText))
        wrap("h\(heading.level)", heading, attributes: " id=\"\(Highlighter.escape(anchor))\"")
        html += "\n"
    }

    mutating func visitCodeBlock(_ block: CodeBlock) {
        guard case .sample(let file) = Fence(block.language) else {
            html += "<pre><code>\(Highlighter.escape(block.code))</code></pre>\n"
            return
        }
        guard let sample = samples.files[file], let shown = samples.shown[block.firstLine], !shown.isEmpty
        else { return }
        html += "<figure class=\"sample\"><figcaption>\(Highlighter.escape(file))</figcaption>"
        html += "<pre><code>\(Highlighter.html(sample, shown: shown))</code></pre></figure>\n"
    }

    mutating func visitParagraph(_ paragraph: Paragraph) {
        wrap("p", paragraph)
        html += "\n"
    }
    mutating func visitUnorderedList(_ list: UnorderedList) { wrap("ul", list) }
    mutating func visitOrderedList(_ list: OrderedList) { wrap("ol", list) }
    mutating func visitListItem(_ item: ListItem) { wrap("li", item) }
    mutating func visitBlockQuote(_ quote: BlockQuote) { wrap("blockquote", quote) }
    mutating func visitEmphasis(_ emphasis: Emphasis) { wrap("em", emphasis) }
    mutating func visitStrong(_ strong: Strong) { wrap("strong", strong) }
    mutating func visitText(_ text: Text) { html += Highlighter.escape(text.string) }
    mutating func visitSoftBreak(_ softBreak: SoftBreak) { html += "\n" }
    mutating func visitInlineCode(_ code: InlineCode) {
        html += "<code>\(Highlighter.escape(code.code))</code>"
    }
    mutating func visitLink(_ link: Link) {
        wrap("a", link, attributes: " href=\"\(Highlighter.escape(link.destination ?? ""))\"")
    }
}
