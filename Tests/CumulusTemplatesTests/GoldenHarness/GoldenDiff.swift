/// A readable line diff for golden failures.
///
/// Fixtures are small and single-purpose by design, so the whole file is shown
/// with `-`/`+` markers rather than a windowed unified diff — context is never
/// the thing that is missing when a golden breaks.
enum GoldenDiff {
    private static let lineBudget = 200

    static func format(expected: String, actual: String, label: String) -> String {
        let expectedLines = lines(of: expected)
        let actualLines = lines(of: actual)

        var body = ["--- expected (\(label))", "+++ actual"]
        body.append(contentsOf: markers(expected: expectedLines, actual: actualLines))

        if body.count > lineBudget {
            let dropped = body.count - lineBudget
            body = Array(body.prefix(lineBudget))
            body.append("… \(dropped) more line(s) elided")
        }
        return body.joined(separator: "\n")
    }

    private static func lines(of text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        return text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
    }

    /// Longest-common-subsequence table, then a walk back through it. Fixture
    /// sizes make the quadratic table a non-issue.
    private static func markers(expected: [String], actual: [String]) -> [String] {
        var table = [[Int]](
            repeating: [Int](repeating: 0, count: actual.count + 1),
            count: expected.count + 1
        )
        for i in stride(from: expected.count - 1, through: 0, by: -1) {
            for j in stride(from: actual.count - 1, through: 0, by: -1) {
                if expected[i] == actual[j] {
                    table[i][j] = table[i + 1][j + 1] + 1
                } else {
                    table[i][j] = max(table[i + 1][j], table[i][j + 1])
                }
            }
        }

        var output: [String] = []
        var i = 0
        var j = 0
        while i < expected.count && j < actual.count {
            if expected[i] == actual[j] {
                output.append("  \(expected[i])")
                i += 1
                j += 1
            } else if table[i + 1][j] >= table[i][j + 1] {
                output.append("- \(expected[i])")
                i += 1
            } else {
                output.append("+ \(actual[j])")
                j += 1
            }
        }
        output.append(contentsOf: expected[i...].map { "- \($0)" })
        output.append(contentsOf: actual[j...].map { "+ \($0)" })
        return output
    }
}
