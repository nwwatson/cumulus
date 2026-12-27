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
}

/// What the words after a code fence ask for.
enum Fence: Equatable {
    /// Shown as written: shell commands, output.
    case plain
    /// Compiled as part of this file.
    case sample(file: String)
    case invalid(String)

    private static let compiled: Set = ["swift", "html", "xml", "rss"]

    init(_ info: String?) {
        let words = (info ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        guard let language = words.first, Self.compiled.contains(language) else {
            self = .plain
            return
        }
        guard words.count == 2 else {
            self = .invalid(
                "a \(language) block names the file it compiles into: ```\(language) Name.\(language)")
            return
        }
        let parts = words[1].split(separator: "/", omittingEmptySubsequences: false)
        if parts.contains("..") || parts.contains("") {
            self = .invalid("\(words[1]) is not a path inside the guide's module")
        } else if !words[1].hasSuffix(".\(language)") {
            self = .invalid("\(words[1]) is not a .\(language) file")
        } else {
            self = .sample(file: words[1])
        }
    }
}
