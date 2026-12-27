import Foundation
import Markdown

/// A change to a file the reader's app has and the guide does not compile,
/// such as a generated test, shown as a diff: ```` ```diff Tests/AppTests/PostsTests.swift ````.
struct FileEdit: Equatable {
    /// The file's path in the reader's app.
    let name: String
    /// The line of the block's fence in the Markdown.
    let line: Int
    /// The block's lines, each starting with ` `, `-` or `+`.
    let lines: [String]

    /// What the file holds before the change, and after it.
    var old: [String] { lines.filter { !$0.hasPrefix("+") }.map { String($0.dropFirst()) } }
    var new: [String] { lines.filter { !$0.hasPrefix("-") }.map { String($0.dropFirst()) } }

    init(name: String, line: Int, code: String) {
        self.name = name
        self.line = line
        var lines = code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if lines.last == "" { lines.removeLast() }
        self.lines = lines
    }

    /// Why the block is not a change, if it is not.
    var fault: String? {
        guard lines.allSatisfy({ $0.isEmpty || " -+".contains($0.first ?? "x") }) else {
            return "a line of a diff starts with a space, - or +"
        }
        guard old.contains(where: { !$0.isEmpty }) else {
            return "a diff shows some of the file it changes, so the reader can find the place"
        }
        return old == new ? "this diff changes nothing" : nil
    }

    /// `text` with the change made, or `nil` when the old lines are not there
    /// exactly once.
    func applied(to text: String) -> String? {
        let all = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard all.count >= old.count else { return nil }
        let places = (0...(all.count - old.count)).filter { Array(all[$0..<($0 + old.count)]) == old }
        guard places.count == 1, let place = places.first else { return nil }
        return (all[..<place] + new + all[(place + old.count)...]).joined(separator: "\n")
    }
}

/// Turns an app the generators wrote into the one a reader has at the end of
/// a guide, so the finished app's own tests can run (`bin/guides follow`).
extension Site {
    /// The guide's `cumulus new` and `cumulus g` commands, in order.
    public func generatorCommands(in slug: String) throws -> [String] {
        try guide(slug).commands
    }

    /// Writes the last version of every file the guide shows into `app`, then
    /// makes the guide's diffs. A file the guide compiles but never shows
    /// stands in for a generated one, so the app keeps its own.
    public func apply(_ slug: String, to app: URL) throws {
        let guide = try guide(slug)
        let latest = guide.files(after: .max)
        for (name, sample) in latest where guide.shownFiles.contains(name) {
            let file = app.appendingPathComponent(name)
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try sample.source.write(to: file, atomically: true, encoding: .utf8)
        }
        var errors: [GuideError] = []
        for edit in guide.edits {
            let file = app.appendingPathComponent(edit.name)
            if let text = try? String(contentsOf: file, encoding: .utf8), let changed = edit.applied(to: text)
            {
                try changed.write(to: file, atomically: true, encoding: .utf8)
            } else {
                errors.append(
                    GuideError(
                        file: "source/\(slug).md", line: edit.line,
                        message: "the app's \(edit.name) does not hold this diff's old lines exactly once"))
            }
        }
        guard errors.isEmpty else { throw GuideErrors(errors: errors) }
    }

    private func guide(_ slug: String) throws -> Guide {
        guard let guide = guides.first(where: { $0.slug == slug }) else {
            throw GuideErrors(errors: [
                GuideError(file: "source/\(slug).md", line: 1, message: "there is no such guide")
            ])
        }
        return guide
    }
}
