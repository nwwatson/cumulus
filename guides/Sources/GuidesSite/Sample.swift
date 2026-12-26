import Foundation

/// A compiled file, or a marked region of one, that a guide shows.
///
/// A region sits between two comment lines, `guide:begin <name>` and
/// `guide:end <name>`, in the file's own comment syntax.
struct Sample: Equatable {
    /// The file's path under `guides/`, for example `Samples/Trial/Post.swift`.
    let path: String
    /// The whole file. A highlighter reads all of it, so a region is coloured
    /// in context.
    let source: String
    /// The 1-based lines the guide shows.
    let lines: ClosedRange<Int>

    struct Problem: Error, Equatable {
        let message: String
    }

    static func load(file: String, region: String?, directory: String, root: URL) throws(Problem) -> Sample {
        let path = "\(directory)/\(file)"
        guard !file.split(separator: "/").contains("..") else {
            throw Problem(message: "sample file \(file) leaves \(directory)")
        }
        guard let source = try? String(contentsOf: root.appendingPathComponent(path), encoding: .utf8) else {
            throw Problem(message: "no sample file \(path)")
        }
        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        guard let region else {
            let last = lines.last == "" ? lines.count - 1 : lines.count
            guard last >= 1 else { throw Problem(message: "sample file \(path) is empty") }
            return Sample(path: path, source: source, lines: 1...last)
        }
        func marker(_ edge: String) throws(Problem) -> Int {
            let found = lines.indices.filter { index in
                let words = lines[index].split(whereSeparator: \.isWhitespace)
                return words.indices.dropLast().contains {
                    words[$0] == "guide:\(edge)" && words[$0 + 1] == region
                }
            }
            guard let first = found.first, found.count == 1 else {
                throw Problem(
                    message: "\(path) has \(found.count) `guide:\(edge) \(region)` lines, expected 1")
            }
            return first + 1
        }
        let begin = try marker("begin")
        let end = try marker("end")
        guard end - begin >= 2 else { throw Problem(message: "region \(region) of \(path) is empty") }
        return Sample(path: path, source: source, lines: (begin + 1)...(end - 1))
    }
}
