import Testing

@testable import CumulusTemplates

/// The scanner in isolation: given a cursor sitting just after an opening
/// delimiter, it must find the *matching* closer and step over everything
/// Swift can hide a brace inside.
@Suite("Swift source scanner")
struct SwiftSourceScannerTests {
    /// Scans `source` — which must start just after the opener — up to the
    /// first unnested `closer`, returning the captured source.
    private func scan(_ source: String, until closer: Character = "}") throws -> String? {
        var cursor = Cursor(source)
        return try SwiftSourceScanner.scanBalanced(until: closer, from: &cursor)
    }

    struct ScanCase: Sendable, CustomTestStringConvertible {
        let name: String
        let source: String
        let expected: String

        var testDescription: String { name }
    }

    static let cases: [ScanCase] = [
        ScanCase(name: "plain expression", source: " post.title }", expected: " post.title "),
        ScanCase(
            name: "brace inside a string literal",
            source: #" "}" }"#,
            expected: #" "}" "#
        ),
        ScanCase(
            name: "escaped quote inside a string literal",
            source: #" "a\"} b" }"#,
            expected: #" "a\"} b" "#
        ),
        ScanCase(
            name: "brace inside a raw string literal",
            source: ##" #"}"# }"##,
            expected: ##" #"}"# "##
        ),
        ScanCase(
            name: "brace inside a double-hashed raw string",
            source: ###" ##"a"# }"## }"###,
            expected: ###" ##"a"# }"## "###
        ),
        ScanCase(
            name: "backslash is literal inside a raw string",
            source: ##" #"\"# }"##,
            expected: ##" #"\"# "##
        ),
        ScanCase(
            name: "brace inside a multiline string literal",
            source: "\"\"\"\n} \" still text\n\"\"\" }",
            expected: "\"\"\"\n} \" still text\n\"\"\" "
        ),
        ScanCase(
            name: "brace inside a line comment",
            source: " x // }\n }",
            expected: " x // }\n "
        ),
        ScanCase(
            name: "quote inside a line comment does not open a string",
            source: " x // it's }\n }",
            expected: " x // it's }\n "
        ),
        ScanCase(
            name: "brace inside a block comment",
            source: " /* } */ x }",
            expected: " /* } */ x "
        ),
        ScanCase(
            name: "nested block comments",
            source: " /* /* } */ still comment */ x }",
            expected: " /* /* } */ still comment */ x "
        ),
        ScanCase(
            name: "quote inside a block comment does not open a string",
            source: " /* don't } */ x }",
            expected: " /* don't } */ x "
        ),
        ScanCase(
            name: "closure braces nest",
            source: " items.map { $0.name } }",
            expected: " items.map { $0.name } "
        ),
        ScanCase(
            name: "string interpolation containing a closure",
            source: #" "\(items.map { $0.name }.joined())" }"#,
            expected: #" "\(items.map { $0.name }.joined())" "#
        ),
        ScanCase(
            name: "raw string interpolation uses hashed backslash",
            source: ##" #"\#(a { $0 })"# }"##,
            expected: ##" #"\#(a { $0 })"# "##
        ),
        ScanCase(
            name: "unhashed backslash-paren in a raw string is literal",
            source: ##" #"\(} "# }"##,
            expected: ##" #"\(} "# "##
        ),
        ScanCase(
            name: "hash that is not a raw string",
            source: " #selector(a) }",
            expected: " #selector(a) "
        ),
        ScanCase(
            name: "nonsense but balanced Swift lexes cleanly",
            source: " if let user = = currentUser + ) ] }",
            expected: " if let user = = currentUser + ) ] "
        ),
        ScanCase(
            name: "brackets and parens nest",
            source: " f([a: { 1 }], (b)) }",
            expected: " f([a: { 1 }], (b)) "
        ),
    ]

    @Test(arguments: cases)
    func scans(_ testCase: ScanCase) throws {
        #expect(try scan(testCase.source) == testCase.expected)
    }

    @Test("a directive's control expression stops at the block brace")
    func scansUntilOpeningBrace() throws {
        let scanned = try scan(#" post.tags.contains(where: { $0.name == "{" }) {"#, until: "{")
        #expect(scanned == #" post.tags.contains(where: { $0.name == "{" }) "#)
    }

    @Test("running out of source returns nil rather than throwing")
    func endOfSourceIsNil() throws {
        #expect(try scan(" post.title") == nil)
    }

    @Test("an unterminated string literal is an error at the opening quote")
    func unterminatedStringLiteral() throws {
        var cursor = Cursor("\n\"oops }")
        let error = #expect(throws: LexError.self) {
            _ = try SwiftSourceScanner.scanBalanced(until: "}", from: &cursor)
        }
        #expect(error == .unterminatedStringLiteral(position: SourcePosition(line: 2, column: 1, offset: 1)))
    }

    @Test("a single-line string literal cannot span a newline")
    func stringLiteralStopsAtNewline() throws {
        var cursor = Cursor("\"oops\n\" }")
        #expect(
            throws: LexError.unterminatedStringLiteral(
                position: SourcePosition(line: 1, column: 1, offset: 0))
        ) {
            _ = try SwiftSourceScanner.scanBalanced(until: "}", from: &cursor)
        }
    }

    @Test("an unterminated block comment is an error at the opening delimiter")
    func unterminatedBlockComment() throws {
        var cursor = Cursor("a /* oops }")
        #expect(
            throws: LexError.unterminatedBlockComment(position: SourcePosition(line: 1, column: 3, offset: 2))
        ) {
            _ = try SwiftSourceScanner.scanBalanced(until: "}", from: &cursor)
        }
    }
}
