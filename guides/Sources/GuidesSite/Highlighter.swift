import CumulusTemplates
import SwiftIDEUtils
import SwiftParser

/// Colours a sample at build time, so the page needs no script.
///
/// Swift is classified by swift-syntax, the parser Swift's own tools use. A
/// template is split by Cumulus's own lexer, and its tags by a small scanner.
enum Highlighter {
    /// The lines of `sample` at the indexes in `shown` as HTML, with their
    /// common indentation removed. The whole file is read, so a block is
    /// coloured in context.
    static func html(_ sample: Sample, shown: [Int]) -> String {
        let spans: [Span]
        switch sample.path.split(separator: ".").last {
        case "swift": spans = swift(sample.source)
        case "html", "xml", "rss", "txt": spans = template(sample.source, path: sample.path)
        default: spans = [Span(sample.source, nil)]
        }
        var lines = [""]
        var plain = [""]
        for span in spans {
            for (index, piece) in span.text.split(separator: "\n", omittingEmptySubsequences: false)
                .enumerated()
            {
                if index > 0 {
                    lines.append("")
                    plain.append("")
                }
                plain[plain.count - 1] += piece
                guard !piece.isEmpty else { continue }
                let text = escape(String(piece))
                lines[lines.count - 1] += span.style.map { "<span class=\"\($0)\">\(text)</span>" } ?? text
            }
        }
        let indent =
            shown.map { plain[$0] }.filter { !$0.allSatisfy(\.isWhitespace) }
            .map { $0.prefix { $0 == " " }.count }.min() ?? 0
        // Indentation is never styled, so it is a plain prefix of the line.
        return shown.map { String(lines[$0].dropFirst(indent)) }.joined(separator: "\n")
    }

    static func escape(_ text: String) -> String {
        text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
            .replacing("\"", with: "&quot;")
    }

    struct Span: Equatable {
        let text: String
        let style: String?

        init(_ text: String, _ style: String?) {
            self.text = text
            self.style = style
        }
    }

    static func swift(_ source: String) -> [Span] {
        let bytes = Array(source.utf8)
        return Parser.parse(source: source).classifications.map { part in
            let text = String(
                decoding: bytes[part.range.lowerBound.utf8Offset..<part.range.upperBound.utf8Offset],
                as: UTF8.self)
            return Span(text, text.allSatisfy(\.isWhitespace) ? nil : style(part.kind))
        }
    }

    private static func style(_ kind: SyntaxClassification) -> String? {
        switch kind {
        case .keyword: "k"
        case .attribute: "a"
        case .type: "t"
        case .stringLiteral, .regexLiteral: "s"
        case .integerLiteral, .floatLiteral: "n"
        case .lineComment, .blockComment, .docLineComment, .docBlockComment: "c"
        default: nil
        }
    }

    static func template(_ source: String, path: String) -> [Span] {
        // A sample that does not lex has already failed the build.
        guard let tokens = try? Lexer(source: source, format: TemplateFormat(viewPath: path)).tokenize()
        else {
            return [Span(source, nil)]
        }
        let characters = Array(source)
        var spans: [Span] = []
        for (index, token) in tokens.enumerated() {
            let end = index + 1 < tokens.count ? tokens[index + 1].position.offset : characters.count
            guard token.position.offset < end else { continue }
            let text = String(characters[token.position.offset..<end])
            switch token.kind {
            case .text: spans += markup(text)
            case .interpolation, .componentAttribute: spans.append(Span(text, "e"))
            case .componentOpen, .componentClose, .componentTagEnd: spans.append(Span(text, "t"))
            case .templateHeader, .layout, .children, .slot, .fill, .directive, .blockOpen, .blockClose:
                spans.append(Span(text, "k"))
            }
        }
        return spans
    }

    /// Splits literal markup into tags, comments and text.
    private static func markup(_ text: String) -> [Span] {
        var spans: [Span] = []
        var rest = Substring(text)
        while let open = rest.firstIndex(of: "<") {
            if open > rest.startIndex { spans.append(Span(String(rest[..<open]), nil)) }
            rest = rest[open...]
            let comment = rest.hasPrefix("<!--")
            let close = rest.firstRange(of: comment ? "-->" : ">")?.upperBound ?? rest.endIndex
            spans.append(Span(String(rest[..<close]), comment ? "c" : "g"))
            rest = rest[close...]
        }
        if !rest.isEmpty { spans.append(Span(String(rest), nil)) }
        return spans
    }
}
