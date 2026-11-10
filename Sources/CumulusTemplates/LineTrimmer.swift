/// Drops the lines of a non-HTML template that hold only directive syntax,
/// with their indentation and line break — ADR 0012's two whitespace rules as
/// one pass over the token stream.
///
/// 1. The line break that ends the `@template(…)` line is not output, so
///    `<?xml` can be a document's first byte.
/// 2. A line whose only content is directive syntax — `@if … {`,
///    `} @else if … {`, `} @else {`, `@for … {`, `@switch … {`, `@case … {`,
///    `@default {`, `}` — is dropped along with its line break.
///
/// Rule 1 is the header's instance of rule 2. Rails analogue: Erubi's `trim`
/// mode, which Rails applies to `robots/index.text.erb`; in `robots.txt` a
/// blank line ends a record, so this is correctness rather than cosmetics.
/// HTML keeps its whitespace: the lexer runs this pass only when
/// `TemplateFormat.trimsDirectiveLines`.
///
/// A *directive group* is a maximal run of `.templateHeader`, `.directive`,
/// `.blockOpen` and `.blockClose` tokens, plus any text of only spaces and
/// tabs between two of them (the `" "` in `} @else {`). An interpolation is
/// output, so a line holding `{ x }` stays; `@children`, `@slot`, `@fill`,
/// `@layout` and component tags are not directive syntax either — codegen
/// refuses them in these formats, and they keep their text for the
/// diagnostic. A group is alone on its line(s) when the text before it is
/// absent or ends in a line break plus spaces and tabs (or is only spaces and
/// tabs at the start of the file), and the text after it is absent, starts
/// with spaces and tabs then a line break, or is only spaces and tabs to the
/// end of the file. Then the text before loses the spaces and tabs after its
/// last line break, and the text after loses its leading spaces and tabs and
/// exactly *one* line break — a blank line after a directive line is the
/// author's and stays (`@template(…)` then an empty line keeps one `\n`).
///
/// A line break is `\n` or `\r\n`, one `Character` either way, so a trimmed
/// text's position moves to the next line's column 1 with its `offset`
/// advanced by the `Character`s removed — what `Cursor` would have reported
/// had the text started there.
enum LineTrimmer {
    static func apply(_ tokens: [Token]) -> [Token] {
        // Characters to remove from the start and the end of each text token,
        // decided against the untrimmed stream so that two groups sharing one
        // text between them (`{\n}`) both see the line break they sit on.
        var leading = [Int](repeating: 0, count: tokens.count)
        var trailing = [Int](repeating: 0, count: tokens.count)

        var index = 0
        while index < tokens.count {
            guard isDirectiveSyntax(tokens[index].kind) else {
                index += 1
                continue
            }
            let start = index
            var end = index
            var probe = index + 1
            while probe < tokens.count {
                if isDirectiveSyntax(tokens[probe].kind) {
                    end = probe
                    probe += 1
                } else if probe + 1 < tokens.count, isBlank(tokens[probe].kind),
                    isDirectiveSyntax(tokens[probe + 1].kind)
                {
                    end = probe + 1
                    probe += 2
                } else {
                    break
                }
            }
            index = end + 1

            guard let before = cutBefore(start, in: tokens), let after = cutAfter(end, in: tokens) else {
                continue
            }
            if start > 0 { trailing[start - 1] = before }
            if end + 1 < tokens.count { leading[end + 1] = after }
        }

        var result: [Token] = []
        result.reserveCapacity(tokens.count)
        for (offset, token) in tokens.enumerated() {
            guard case .text(let value) = token.kind, leading[offset] + trailing[offset] > 0 else {
                result.append(token)
                continue
            }
            let characters = Array(value)
            let kept = characters.dropFirst(leading[offset]).dropLast(trailing[offset])
            guard !kept.isEmpty else { continue }
            // A leading cut always ends at a line break: the only cut that does
            // not is "spaces to the end of the file", which empties the token.
            let position =
                leading[offset] == 0
                ? token.position
                : SourcePosition(
                    line: token.position.line + 1,
                    column: 1,
                    offset: token.position.offset + leading[offset]
                )
            result.append(Token(kind: .text(String(kept)), position: position))
        }
        return result
    }

    /// The trailing cut the text before a group needs for the group to be
    /// alone on its line, or `nil` when something else shares the line.
    private static func cutBefore(_ start: Int, in tokens: [Token]) -> Int? {
        guard start > 0 else { return 0 }
        guard case .text(let value) = tokens[start - 1].kind else { return nil }
        let characters = Array(value)
        var count = 0
        for character in characters.reversed() {
            if isSpaceOrTab(character) {
                count += 1
            } else if isLineBreak(character) {
                return count
            } else {
                return nil
            }
        }
        // Only spaces and tabs: the group is alone only at the file's start.
        return start - 1 == 0 ? count : nil
    }

    /// The leading cut the text after a group needs for the group to be
    /// alone on its line, or `nil` when something else shares the line.
    private static func cutAfter(_ end: Int, in tokens: [Token]) -> Int? {
        guard end + 1 < tokens.count else { return 0 }
        guard case .text(let value) = tokens[end + 1].kind else { return nil }
        var count = 0
        for character in value {
            if isSpaceOrTab(character) {
                count += 1
            } else if isLineBreak(character) {
                return count + 1
            } else {
                return nil
            }
        }
        // Only spaces and tabs: the group is alone only at the file's end.
        return end + 2 == tokens.count ? count : nil
    }

    private static func isDirectiveSyntax(_ kind: TokenKind) -> Bool {
        switch kind {
        case .templateHeader, .directive, .blockOpen, .blockClose:
            return true
        case .text, .interpolation, .layout, .children, .slot, .fill, .componentOpen,
            .componentAttribute, .componentTagEnd, .componentClose:
            return false
        }
    }

    /// Text of one or more spaces and tabs and nothing else.
    private static func isBlank(_ kind: TokenKind) -> Bool {
        guard case .text(let value) = kind else { return false }
        return !value.isEmpty && value.allSatisfy(isSpaceOrTab)
    }

    private static func isSpaceOrTab(_ character: Character) -> Bool {
        character == " " || character == "\t"
    }

    private static func isLineBreak(_ character: Character) -> Bool {
        character == "\n" || character == "\r\n"
    }
}
