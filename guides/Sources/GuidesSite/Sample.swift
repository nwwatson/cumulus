import Foundation

/// A file the gate compiles, put together from a guide's code blocks.
///
/// A block names its file on the fence: ```` ```swift Post.swift ````. Blocks
/// that name the same file are joined in order. A line that starts with `# `
/// is compiled but not shown, the rule rustdoc uses; a lone `#` is a hidden
/// blank line.
struct Sample: Equatable {
    /// Where a line of the file was written.
    struct Origin: Equatable {
        /// The line of the guide's Markdown.
        let line: Int
        let isHidden: Bool
    }

    /// The file's path under `guides/`, for example `Samples/Trial/Post.swift`.
    let path: String
    private(set) var lines: [String] = []
    private(set) var origins: [Origin] = []

    var source: String { lines.joined(separator: "\n") + "\n" }

    init(path: String) { self.path = path }

    /// Adds a block whose first code line is line `first` of the Markdown.
    /// Returns the indexes of the file's lines that the page shows.
    mutating func append(_ code: String, from first: Int) -> [Int] {
        var written = code.split(separator: "\n", omittingEmptySubsequences: false)
        if written.last == "" { written.removeLast() }
        var shown: [Int] = []
        for (index, line) in written.enumerated() {
            let isHidden = line == "#" || line.hasPrefix("# ")
            if !isHidden { shown.append(lines.count) }
            lines.append(String(isHidden ? line.dropFirst(2) : line))
            origins.append(Origin(line: first + index, isHidden: isHidden))
        }
        return shown
    }

    /// The indentation that the lines at the indexes in `shown` have in common,
    /// which a page leaves out.
    func indentation(of shown: [Int]) -> Int {
        shown.map { lines[$0] }.filter { !$0.allSatisfy(\.isWhitespace) }
            .map { $0.prefix { $0 == " " }.count }.min() ?? 0
    }
}

/// One version of a file: a guide that walks through changing a file starts
/// it over with `again` (ADR 0099).
struct FileVersion: Equatable {
    /// The file the reader has, inside the guide's module.
    let name: String
    /// Which `##` section starts this version, counted from 1.
    let section: Int
    var sample: Sample
}

/// What the words after a code fence ask for.
enum Fence: Equatable {
    /// Shown as written: shell commands, output.
    case plain
    /// Compiled as part of this file. `again` starts the file over, so the
    /// blocks before it are an earlier version.
    case sample(file: String, again: Bool)
    /// Compiled apart from the guide, and refused unless every error holds
    /// this text (ADR 0099).
    case failing(file: String, error: String)
    /// A change to a file of the reader's app that no guide compiles
    /// (ADR 0099).
    case edit(file: String)
    case invalid(String)

    private static let compiled: Set = ["swift", "html", "xml", "rss", "txt"]

    init(_ info: String?) {
        let info = info ?? ""
        let words = info.split(whereSeparator: \.isWhitespace).map(String.init)
        if words.first == "diff" {
            let isCompiled = words.count > 1 && words[1].hasPrefix("app/")
            guard words.count == 2, !isCompiled else {
                self = .invalid(
                    isCompiled
                        ? "a file under app/ is shown as a swift or html block, so it is compiled"
                        : "a diff block names the file it changes: ```diff compose.yaml")
                return
            }
            self = .edit(file: words[1])
            return
        }
        guard let language = words.first, Self.compiled.contains(language) else {
            self = .plain
            return
        }
        let again = words.count == 3 && words[2] == "again"
        guard words.count == 2 || again || (words.count > 2 && words[2] == "fails:") else {
            self = .invalid(
                "a \(language) block names the file it compiles into: ```\(language) Name.\(language)")
            return
        }
        let parts = words[1].split(separator: "/", omittingEmptySubsequences: false)
        if parts.contains("..") || parts.contains("") {
            self = .invalid("\(words[1]) is not a path inside the guide's module")
        } else if !words[1].hasSuffix(".\(language)") {
            self = .invalid("\(words[1]) is not a .\(language) file")
        } else if words.count == 2 || again {
            self = .sample(file: words[1], again: again)
        } else if let marker = info.firstRange(of: " fails:"), words.count > 3 {
            let error = info[marker.upperBound...].trimmingCharacters(in: .whitespaces)
            self = .failing(file: words[1], error: error)
        } else {
            self = .invalid("fails: is followed by part of the error the block gives")
        }
    }
}
