import CumulusView
import Foundation
import Markdown

/// One entry of a guide's table of contents.
struct Section: Equatable {
    let anchor: String
    let title: String
}

/// A guide read from `source/<slug>.md`: its title, its sections, its HTML
/// body and the samples it shows.
struct Guide {
    let slug: String
    let title: String
    let sections: [Section]
    let body: SafeHTML
    let samples: [(sample: Sample, line: Int)]

    /// Reads one guide. `root` is the `guides/` directory. The guide
    /// `active-models.md` takes its samples from `Samples/ActiveModels`.
    static func load(slug: String, root: URL) throws -> Guide {
        let file = "source/\(slug).md"
        let text = try String(contentsOf: root.appendingPathComponent(file), encoding: .utf8)
        var writer = GuideWriter(file: file, directory: "Samples/\(moduleStem(slug))", root: root)
        writer.visit(Document(parsing: text, options: [.parseBlockDirectives]))
        guard writer.errors.isEmpty else { throw GuideErrors(errors: writer.errors) }
        guard let title = writer.title else {
            throw GuideErrors(errors: [
                GuideError(file: file, line: 1, message: "a guide starts with one # heading")
            ])
        }
        return Guide(
            slug: slug, title: title, sections: writer.sections, body: SafeHTML(trusted: writer.html),
            samples: writer.samples)
    }

    /// `active-models` → `ActiveModels`, the guide's directory under `Samples/`.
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

/// Walks a guide's Markdown and writes its HTML.
///
/// A fenced `swift` or template block is refused: that code would be shown
/// without being compiled. `@Sample` shows compiled code instead. Markup with
/// no rule here is refused too, rather than dropped.
private struct GuideWriter: MarkupWalker {
    let file: String
    let directory: String
    let root: URL
    var html = ""
    var title: String?
    var sections: [Section] = []
    var samples: [(sample: Sample, line: Int)] = []
    var errors: [GuideError] = []

    init(file: String, directory: String, root: URL) {
        self.file = file
        self.directory = directory
        self.root = root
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

    mutating func visitBlockDirective(_ directive: BlockDirective) {
        guard directive.name == "Sample" else {
            return fail(
                directive, "unknown directive @\(directive.name); put it in backticks to write about it")
        }
        var parseErrors: [DirectiveArgumentText.ParseError] = []
        let arguments = directive.argumentText.parseNameValueArguments(parseErrors: &parseErrors)
        let values = Dictionary(
            arguments.map { ($0.name, $0.value) }, uniquingKeysWith: { first, _ in first })
        guard parseErrors.isEmpty, let sampleFile = values["file"],
            Set(values.keys).isSubset(of: ["file", "region"])
        else { return fail(directive, "write @Sample(file: \"…\") or @Sample(file: \"…\", region: \"…\")") }
        do throws(Sample.Problem) {
            let sample = try Sample.load(
                file: sampleFile, region: values["region"], directory: directory, root: root)
            samples.append((sample, directive.range?.lowerBound.line ?? 1))
            html += "<figure class=\"sample\"><figcaption>\(Highlighter.escape(sampleFile))</figcaption>"
            html += "<pre><code>\(Highlighter.html(sample))</code></pre></figure>\n"
        } catch {
            fail(directive, error.message)
        }
    }

    mutating func visitCodeBlock(_ block: CodeBlock) {
        if let language = block.language, ["swift", "html", "xml", "rss"].contains(language) {
            return fail(block, "a \(language) block is not compiled; move it to \(directory) and use @Sample")
        }
        html += "<pre><code>\(Highlighter.escape(block.code))</code></pre>\n"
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
