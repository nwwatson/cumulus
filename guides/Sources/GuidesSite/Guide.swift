import CumulusView
import Foundation
import Markdown

/// A `##` or `###` section of a guide.
struct Section: Equatable {
    let anchor: String
    let title: String
    /// 2 for `##`. "On this page" lists only those.
    let level: Int
    /// The section's paragraphs and shown lines of code, for the search.
    var lines: [String] = []
}

/// A guide read from `source/<slug>.md`: its title, its introduction, its
/// sections, its HTML body and the files its code blocks make up.
struct Guide {
    let slug: String
    let title: String
    /// The first paragraph, which the page shows under the title.
    let introduction: SafeHTML
    /// The introduction's first sentence, which describes the guide on the
    /// front page (ADR 0099).
    let summary: String
    /// The text before the first section, for the search.
    let opening: [String]
    let sections: [Section]
    /// Everything after the introduction.
    let body: SafeHTML
    /// The whole guide as Markdown, without the lines the page hides.
    let markdown: String
    /// The guide's module, `ActiveModels` for `active-models.md`. Its files
    /// go in `Samples/ActiveModels`.
    let module: String
    /// The last version of each file.
    let samples: [Sample]
    /// Every version of every file, in the guide's order.
    let versions: [FileVersion]
    /// The blocks that are meant to fail.
    let failing: [FailingBlock]
    /// The files the page shows any of.
    let shownFiles: Set<String>
    /// The diffs, in the guide's order.
    let edits: [FileEdit]
    /// The generator commands among the shell blocks.
    let commands: [String]
    /// The links to other guides and to sections.
    let links: [Link]
    /// The line of `## What's next`.
    let nextLine: Int

    /// A link to another guide or to a section, and whether it is in
    /// "What's next".
    struct Link: Equatable {
        let line: Int
        /// The guide's slug; this guide's own for `#a-section`.
        let slug: String
        let anchor: String?
        let isNext: Bool
    }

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
        var writer = GuideWriter(file: file, slug: slug, text: text, samples: samples)
        writer.visit(document)
        let shape = GuideShape.faults(in: document, file: file)
        let errors = (samples.errors + writer.errors + shape).sorted { $0.line < $1.line }
        // `GuideShape` has refused a guide with no title.
        guard errors.isEmpty, let title = writer.title else { throw GuideErrors(errors: errors) }
        return Guide(
            slug: slug, title: title, introduction: SafeHTML(trusted: writer.introduction),
            summary: firstSentence(of: writer.opening.first ?? ""), opening: writer.opening,
            sections: writer.sections, body: SafeHTML(trusted: writer.html),
            markdown: writer.markdown.text,
            module: module, samples: samples.latest.values.sorted { $0.path < $1.path },
            versions: samples.versions,
            failing: samples.failing.values.sorted { $0.line < $1.line },
            shownFiles: Set(
                samples.shown.values.filter { !$0.lines.isEmpty }.map { samples.versions[$0.version].name }),
            edits: samples.edits, commands: samples.commands, links: writer.links,
            nextLine: writer.sectionLine)
    }

    /// `One. Two.` → `One.`
    static func firstSentence(of text: String) -> String {
        text.firstMatch(of: #/^.*?[.!?](?=\s|$)/#).map { String($0.output) } ?? text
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
    var versions: [FileVersion] = []
    /// Which version each block belongs to and the lines it shows, by the
    /// block's `firstLine`.
    var shown: [Int: (version: Int, lines: [Int])] = [:]
    /// The `##` sections read so far.
    var section = 0
    /// The blocks that are meant to fail, by the block's `firstLine`.
    var failing: [Int: FailingBlock] = [:]
    var edits: [FileEdit] = []
    var commands: [String] = []
    var errors: [GuideError] = []

    /// The last version of each file, by name.
    var latest: [String: Sample] {
        Dictionary(versions.map { ($0.name, $0.sample) }, uniquingKeysWith: { $1 })
    }

    mutating func visitHeading(_ heading: Heading) {
        if heading.level == 2 { section += 1 }
    }

    /// The version a block adds to, or `nil` when it cannot start one there:
    /// a version is compiled as it stands at the end of its section, so a
    /// section holds one version of a file.
    private mutating func version(of name: String, again: Bool, line: Int) -> Int? {
        let last = versions.lastIndex { $0.name == name }
        if let last, !again { return last }
        if again, last.map({ versions[$0].section >= section }) ?? true {
            let message = "`again` starts over a file that an earlier ## section shows"
            errors.append(GuideError(file: file, line: line, message: message))
            return nil
        }
        versions.append(
            FileVersion(name: name, section: section, sample: Sample(path: "\(directory)/\(name)")))
        return versions.count - 1
    }

    mutating func visitCodeBlock(_ block: CodeBlock) {
        switch Fence(block.language) {
        case .plain:
            guard block.language == "bash" else { return }
            commands += block.code.split(separator: "\n").map(String.init)
                .filter { $0.hasPrefix("cumulus new ") || $0.hasPrefix("cumulus g ") }
        case .edit(let name):
            let edit = FileEdit(name: name, line: block.firstLine - 1, code: block.code)
            if let fault = edit.fault {
                errors.append(GuideError(file: file, line: edit.line, message: fault))
            }
            edits.append(edit)
        case .invalid(let message):
            errors.append(GuideError(file: file, line: block.firstLine - 1, message: message))
        case .sample(let name, let again):
            guard let version = version(of: name, again: again, line: block.firstLine - 1) else { return }
            let lines = versions[version].sample.append(block.code, from: block.firstLine)
            shown[block.firstLine] = (version, lines)
        case .failing(let name, let error):
            var sample = Sample(path: "\(directory)/\(name)")
            let lines = sample.append(block.code, from: block.firstLine)
            failing[block.firstLine] = FailingBlock(
                name: name, expected: error, line: block.firstLine - 1, section: section, sample: sample,
                shown: lines)
        }
    }
}

/// Walks a guide's Markdown and writes its HTML. Markup with no rule here is
/// refused, rather than dropped.
private struct GuideWriter: MarkupWalker {
    let file: String
    let slug: String
    let samples: SampleCollector
    var html = ""
    var markdown: GuideMarkdown
    var introduction = ""
    var title: String?
    /// The text before the first section, for the search.
    var opening: [String] = []
    /// The `##` section being read.
    var section: String?
    var sectionLine = 1
    var sections: [Section] = []
    var links: [Guide.Link] = []
    var errors: [GuideError] = []

    init(file: String, slug: String, text: String, samples: SampleCollector) {
        self.file = file
        self.slug = slug
        self.samples = samples
        markdown = GuideMarkdown(text)
    }

    private mutating func fail(_ markup: any Markup, _ message: String) {
        errors.append(GuideError(file: file, line: markup.range?.lowerBound.line ?? 1, message: message))
    }

    /// Adds to the text the search finds in the section being read.
    private mutating func index(_ lines: [String]) {
        if sections.isEmpty {
            opening += lines
        } else {
            sections[sections.count - 1].lines += lines
        }
    }

    /// What a reader sees of some markup. `plainText` keeps the backticks.
    private func shownText(_ markup: any Markup) -> String {
        switch markup {
        case let text as Text: text.string
        case let code as InlineCode: code.code
        case is SoftBreak: " "
        default: markup.children.map(shownText).joined()
        }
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
            title = shownText(heading)
            return
        }
        let words = heading.plainText.lowercased().split { !$0.isLetter && !$0.isNumber }
        let anchor = words.joined(separator: "-")
        if sections.contains(where: { $0.anchor == anchor }) {
            fail(heading, "two headings share #\(anchor)")
        }
        if heading.level == 2 {
            section = GuideShape.text(of: heading)
            sectionLine = GuideShape.line(of: heading)
        }
        sections.append(Section(anchor: anchor, title: shownText(heading), level: heading.level))
        wrap("h\(heading.level)", heading, attributes: " id=\"\(Highlighter.escape(anchor))\"")
        html += "\n"
    }

    mutating func visitCodeBlock(_ block: CodeBlock) {
        switch Fence(block.language) {
        case .plain:
            index(block.code.split(separator: "\n").map(String.init))
            html += "<pre><code>\(Highlighter.escape(block.code))</code></pre>\n"
        case .sample(let file, _):
            guard let (version, shown) = samples.shown[block.firstLine] else { return }
            let sample = samples.versions[version].sample
            replace(block, with: sample, shown: shown, file: file)
            guard !shown.isEmpty else { return }
            index(shown.map { sample.lines[$0] })
            html += "<figure class=\"sample\"><figcaption>\(Highlighter.escape(file))</figcaption>"
            html += "<pre><code>\(Highlighter.html(sample, shown: shown))</code></pre></figure>\n"
        case .failing(let file, let error):
            guard let failing = samples.failing[block.firstLine] else { return }
            let (sample, shown) = (failing.sample, failing.shown)
            guard !shown.isEmpty else {
                return fail(block, "a block that is meant to fail shows its mistake")
            }
            replace(block, with: sample, shown: shown, file: file, error: error)
            index(shown.map { sample.lines[$0] } + [error])
            html += "<figure class=\"sample failing\"><figcaption>\(Highlighter.escape(file)) "
            html += "<strong>Does not compile</strong></figcaption>"
            html += "<pre><code>\(Highlighter.html(sample, shown: shown))</code></pre>"
            html += "<p class=\"error\"><code>\(Highlighter.escape("error: \(error)"))</code></p></figure>\n"
        case .edit(let file):
            index(block.code.split(separator: "\n").map(String.init))
            let lines = block.code.split(separator: "\n", omittingEmptySubsequences: false).map { line in
                let text = Highlighter.escape(String(line))
                return line.hasPrefix("+")
                    ? "<ins>\(text)</ins>" : line.hasPrefix("-") ? "<del>\(text)</del>" : text
            }
            html += "<figure class=\"sample diff\"><figcaption>\(Highlighter.escape(file))</figcaption>"
            html += "<pre><code>\(lines.joined(separator: "\n"))</code></pre></figure>\n"
        case .invalid: break
        }
    }

    /// Puts what the page shows of a block in the guide's Markdown.
    private mutating func replace(
        _ block: CodeBlock, with sample: Sample, shown: [Int], file: String, error: String? = nil
    ) {
        guard let range = block.range else { return }
        guard range.lowerBound.column == 1 else {
            return fail(block, "a block of compiled code is not inside a list or a box")
        }
        let language = block.language?.prefix { !$0.isWhitespace } ?? ""
        markdown.replace(
            range.lowerBound.line, range.upperBound.line, with: sample, shown: shown,
            language: String(language), file: file, error: error)
    }

    mutating func visitParagraph(_ paragraph: Paragraph) {
        // The first paragraph goes under the title, apart from the body.
        let isIntroduction = opening.isEmpty && sections.isEmpty
        let before = html
        index([shownText(paragraph)])
        wrap("p", paragraph)
        html += "\n"
        if isIntroduction {
            introduction = String(html.dropFirst(before.count))
            html = before
        }
    }
    mutating func visitUnorderedList(_ list: UnorderedList) { wrap("ul", list) }
    mutating func visitOrderedList(_ list: OrderedList) { wrap("ol", list) }
    mutating func visitListItem(_ item: ListItem) { wrap("li", item) }
    mutating func visitBlockQuote(_ quote: BlockQuote) {
        guard let box = GuideBox(quote) else {
            let labels = GuideBox.allCases.map { "**\($0.rawValue)**" }.joined(separator: ", ")
            return fail(quote, "a block quote is a box, and starts with one of \(labels)")
        }
        wrap("aside", quote, attributes: " class=\"box \(box.cssClass)\"")
    }
    mutating func visitEmphasis(_ emphasis: Emphasis) { wrap("em", emphasis) }
    mutating func visitStrong(_ strong: Strong) { wrap("strong", strong) }
    mutating func visitText(_ text: Text) { html += Highlighter.escape(text.string) }
    mutating func visitSoftBreak(_ softBreak: SoftBreak) { html += "\n" }
    mutating func visitInlineCode(_ code: InlineCode) {
        html += "<code>\(Highlighter.escape(code.code))</code>"
    }
    mutating func visitLink(_ link: Link) {
        let destination = link.destination ?? ""
        let target = GuideLink(destination)
        switch target {
        case .external: break
        case .guide(let other, let anchor):
            links.append(
                Guide.Link(
                    line: GuideShape.line(of: link), slug: other ?? slug, anchor: anchor,
                    isNext: section == GuideShape.end))
        case .invalid:
            fail(
                link,
                "\(destination) is not a web address, another guide (writes.md) or a section (#a-section)")
        }
        wrap("a", link, attributes: " href=\"\(Highlighter.escape(target.href(destination)))\"")
    }
}
