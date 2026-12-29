import Foundation

/// A guide as plain Markdown, for coding agents (ADR 0118): what its author
/// wrote, with each code block as the page shows it.
///
/// The text around the blocks is copied and not written out again from the
/// parsed document, so nothing in it can change on the way.
struct GuideMarkdown {
    /// A code block that the page shows in another way than it is written.
    private struct Block {
        /// The lines of the guide it takes up, fences included, from 0.
        let range: ClosedRange<Int>
        /// The lines that take its place; none for a block that is all hidden.
        let lines: [String]
    }

    private let source: [String]
    private var blocks: [Block] = []

    init(_ text: String) {
        source = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// Replaces the block on lines `first` to `last` of the guide, counted from
    /// 1, with the lines of `sample` in `shown`. `error` is part of what the
    /// compiler says about a block that is meant to fail.
    mutating func replace(
        _ first: Int, _ last: Int, with sample: Sample, shown: [Int], language: String, file: String,
        error: String? = nil
    ) {
        let fence = source[first - 1].prefix { $0 == "`" || $0 == "~" }
        let indent = sample.indentation(of: shown)
        var lines: [String] = []
        if !shown.isEmpty {
            if let error { lines += ["**Does not compile**, with `error: \(error)`:", ""] }
            lines.append("\(fence)\(language) \(file)")
            lines += shown.map { String(sample.lines[$0].dropFirst(indent)) }
            lines.append(String(fence))
        }
        blocks.append(Block(range: (first - 1)...(last - 1), lines: lines))
    }

    var text: String {
        var lines: [String] = []
        var next = 0
        for block in blocks {
            lines += source[next..<block.range.lowerBound]
            lines += block.lines
            next = block.range.upperBound + 1
            // The blank line before a block that is all hidden is enough.
            if block.lines.isEmpty, next < source.count, source[next].isEmpty { next += 1 }
        }
        return (lines + source[next...]).joined(separator: "\n")
    }
}

/// `llms.txt`: what an agent needs to know first, and a link to each guide's
/// Markdown (<https://llmstxt.org>, ADR 0118).
struct AgentIndex {
    let groups: [GroupedGuides]

    var text: String {
        let lists = groups.map { group in
            let links = group.guides.map { "- [\($0.title)](\($0.slug).md): \($0.summary)" }
            return "## \(group.name)\n\n\(links.joined(separator: "\n"))\n"
        }
        return Self.opening + "\n" + lists.joined(separator: "\n")
    }

    private static let opening = """
        # Cumulus Guides

        > Cumulus is a full-stack web framework for Swift, on top of Vapor and MongoDB, with conventions like those of Ruby on Rails. These guides teach it from the first page to a running server.

        You have probably not seen Cumulus before. Do not guess its API from Vapor, Fluent or Rails: before you write code for a part of an app, read the guide for that part.

        - With no app yet, start with the guides under "Start here". The `cumulus new` command makes an app, and writes an `AGENTS.md` in it with the rules for working on it.
        - In an app that has an `AGENTS.md`, read the guides on disk that it points to. They match the version of Cumulus that the app uses, and the ones here match the newest.
        - The path after a code block's language is the file that the code goes in. A block often shows only a part of its file, without the imports, and a later block can add to the same file.

        """
}
