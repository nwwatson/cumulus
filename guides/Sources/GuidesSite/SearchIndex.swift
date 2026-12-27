import Foundation

/// The text of every section, for `assets/search.js`.
///
/// It is written as a plain script that sets a variable, because a page opened
/// from a local folder can load a script but cannot fetch a JSON file
/// (ADR 0110).
struct SearchIndex {
    /// One section, or the text before a guide's first section.
    struct Entry: Codable, Equatable {
        let guide: String
        /// `nil` for the text before the first section.
        let section: String?
        let url: String
        /// Its paragraphs and shown lines of code.
        let lines: [String]
    }

    let entries: [Entry]

    init(guides: [Guide]) {
        entries = guides.flatMap { guide in
            [
                Entry(
                    guide: guide.title, section: nil, url: "\(guide.slug).html",
                    lines: Self.shown(guide.opening))
            ]
                + guide.sections.map {
                    Entry(
                        guide: guide.title, section: $0.title, url: "\(guide.slug).html#\($0.anchor)",
                        lines: Self.shown($0.lines))
                }
        }
    }

    /// Lines without their indentation, and without the blank ones.
    private static func shown(_ lines: [String]) -> [String] {
        lines.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    func script() throws -> String {
        let encoder = JSONEncoder()
        // Sorted, so the same guides give the same file.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return "window.guidesSearchIndex = \(String(decoding: try encoder.encode(entries), as: UTF8.self));\n"
    }
}
