/// Finds the end of a Swift expression without interpreting it.
///
/// The lexer captures every expression — `{ … }` interpolation, a directive's
/// control clause, `@template( … )`, a component attribute — as raw source for
/// the Swift compiler to type-check later. The only Swift the scanner
/// understands is what it must, to know which brace is the *closing* one:
/// string literals (plain, multiline, raw with any number of `#`, and their
/// `\( … )` interpolations), line and nested block comments, and nested
/// `()`, `[]`, `{}`.
///
/// It validates nothing. A nonsense-but-balanced expression scans cleanly and
/// fails later, at the template line, in the Swift compiler.
///
/// **Not understood: regex literals.** A `/` is read as an operator, so a
/// regex literal containing a closing delimiter truncates the captured
/// expression silently — `{ a = /}/ }` captures `" a = /"`, because the `}`
/// inside the literal ends the interpolation. Extended delimiters do not help:
/// `#/}/#` and `##/}/##` truncate the same way. Telling a regex literal from
/// division needs parser feedback that a delimiting lexer does not have (the
/// Swift compiler's own lexer has the same dependency), so a template that
/// needs a regex writes `Regex { … }` — which scans correctly, being ordinary
/// braces — or binds the literal to a `let` outside the template.
enum SwiftSourceScanner {
    /// Consumes Swift source up to the first `closer` that is not nested
    /// inside brackets, a string literal, or a comment, leaving the cursor
    /// *on* that closer.
    ///
    /// Returns the captured source, or `nil` if the source ended first — the
    /// caller knows which construct was open and reports it.
    static func scanBalanced(until closer: Character, from cursor: inout Cursor) throws(LexError) -> String? {
        let start = cursor.offset
        var depth = 0

        while let character = cursor.peek() {
            if depth == 0, character == closer {
                return cursor.slice(from: start, to: cursor.offset)
            }

            switch character {
            case "\"":
                try scanStringLiteral(hashes: 0, from: &cursor)
            case "#":
                let hashes = countHashes(from: cursor)
                if cursor.peek(hashes) == "\"" {
                    cursor.advance(hashes)
                    try scanStringLiteral(hashes: hashes, from: &cursor)
                } else {
                    cursor.advance()
                }
            case "/":
                if cursor.peek(1) == "/" {
                    scanLineComment(from: &cursor)
                } else if cursor.peek(1) == "*" {
                    try scanBlockComment(from: &cursor)
                } else {
                    cursor.advance()
                }
            case "(", "[", "{":
                depth += 1
                cursor.advance()
            case ")", "]", "}":
                // An unbalanced closer at depth 0 is nonsense Swift, not a
                // lexing error: consume it and let the Swift compiler judge.
                if depth > 0 { depth -= 1 }
                cursor.advance()
            default:
                cursor.advance()
            }
        }
        return nil
    }

    /// Consumes a string literal, cursor on its opening `"`.
    ///
    /// `hashes` is the count of `#` already consumed before the quote: a raw
    /// string closes on `"` followed by that many `#`, and its escapes are
    /// written `\###`-style with the same count.
    private static func scanStringLiteral(hashes: Int, from cursor: inout Cursor) throws(LexError) {
        let start = cursor.position
        cursor.advance()  // opening quote

        var isMultiline = false
        if cursor.peek() == "\"", cursor.peek(1) == "\"" {
            cursor.advance(2)
            isMultiline = true
        }

        while let character = cursor.peek() {
            if character == "\\", hashesFollow(count: hashes, at: 1, in: cursor) {
                cursor.advance(1 + hashes)  // backslash and its hashes
                if cursor.peek() == "(" {
                    cursor.advance()
                    guard try scanBalanced(until: ")", from: &cursor) != nil else {
                        throw LexError.unterminatedStringLiteral(position: start)
                    }
                    cursor.advance()  // closing paren
                } else {
                    cursor.advance()  // the escaped character
                }
                continue
            }

            if character == "\"" {
                let quotes = isMultiline ? 3 : 1
                if closingQuotes(count: quotes, hashes: hashes, in: cursor) {
                    cursor.advance(quotes + hashes)
                    return
                }
                // A lone `"` inside `"""…"""` is ordinary text.
                cursor.advance()
                continue
            }

            // Only a multiline literal may span lines; stopping here keeps a
            // stray quote from swallowing the rest of the template.
            if character.isNewline, !isMultiline {
                throw LexError.unterminatedStringLiteral(position: start)
            }

            cursor.advance()
        }
        throw LexError.unterminatedStringLiteral(position: start)
    }

    private static func scanLineComment(from cursor: inout Cursor) {
        while let character = cursor.peek(), !character.isNewline {
            cursor.advance()
        }
    }

    /// Consumes `/* … */`, which nests in Swift.
    private static func scanBlockComment(from cursor: inout Cursor) throws(LexError) {
        let start = cursor.position
        cursor.advance(2)  // opening delimiter
        var depth = 1

        while !cursor.isAtEnd {
            if cursor.match("/*") {
                depth += 1
            } else if cursor.match("*/") {
                depth -= 1
                if depth == 0 { return }
            } else {
                cursor.advance()
            }
        }
        throw LexError.unterminatedBlockComment(position: start)
    }

    /// The length of the `#` run at the cursor.
    private static func countHashes(from cursor: Cursor) -> Int {
        var count = 0
        while cursor.peek(count) == "#" { count += 1 }
        return count
    }

    /// True when exactly `count` `#` characters sit at `offset` from the
    /// cursor — exactly, because `#"a"##` closes at the first `#`.
    private static func hashesFollow(count: Int, at offset: Int, in cursor: Cursor) -> Bool {
        for distance in 0..<count where cursor.peek(offset + distance) != "#" {
            return false
        }
        return true
    }

    /// True when the cursor sits on the literal's closing delimiter: `count`
    /// quotes followed by the literal's `#` count.
    private static func closingQuotes(count: Int, hashes: Int, in cursor: Cursor) -> Bool {
        for distance in 0..<count where cursor.peek(distance) != "\"" {
            return false
        }
        return hashesFollow(count: hashes, at: count, in: cursor)
    }
}
