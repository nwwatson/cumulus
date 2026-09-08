/// Scans template source into tokens. `\{` and `\}` escape literal braces in
/// HTML text (the accepted cost of brace-delimited control flow).
public struct Lexer: Sendable {
    public let source: String

    public init(source: String) {
        self.source = source
    }

    public func tokenize() throws -> [Token] {
        let characters = Array(source)
        var tokens: [Token] = []
        var text = ""
        var index = 0

        func flushText() {
            if !text.isEmpty {
                tokens.append(.text(text))
                text = ""
            }
        }

        while index < characters.count {
            let character = characters[index]

            // Escaped brace: emit the literal, drop the backslash.
            if character == "\\", index + 1 < characters.count,
                characters[index + 1] == "{" || characters[index + 1] == "}"
            {
                text.append(characters[index + 1])
                index += 2
                continue
            }

            if character == "{" {
                flushText()
                index += 1
                var depth = 1
                var expression = ""
                while index < characters.count {
                    let inner = characters[index]
                    if inner == "{" { depth += 1 }
                    if inner == "}" {
                        depth -= 1
                        if depth == 0 { break }
                    }
                    expression.append(inner)
                    index += 1
                }
                guard depth == 0 else {
                    throw LexError(message: "Unterminated '{ … }' interpolation", offset: index)
                }
                index += 1  // consume closing brace
                tokens.append(.interpolation(Self.trim(expression)))
                continue
            }

            if character == "}" {
                throw LexError(message: "Unmatched '}' — escape literal braces as \\}", offset: index)
            }

            text.append(character)
            index += 1
        }

        flushText()
        return tokens
    }

    private static func trim(_ string: String) -> String {
        var result = Substring(string)
        while let first = result.first, first == " " || first == "\n" || first == "\t" || first == "\r" {
            result = result.dropFirst()
        }
        while let last = result.last, last == " " || last == "\n" || last == "\t" || last == "\r" {
            result = result.dropLast()
        }
        return String(result)
    }
}
