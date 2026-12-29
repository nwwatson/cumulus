/// Scans template source into tokens.
///
/// The ERB analogue is `ERB::Compiler`'s scanner. Two divergences: `\{` and
/// `\}` escape literal braces in HTML text (the accepted cost of
/// brace-delimited control flow, ADR 0002), and every Swift payload is
/// captured verbatim — the lexer delimits constructs, it never interprets the
/// Swift inside them.
///
/// The format (ADR 0012) changes two things and nothing else. `.txt` runs
/// with the markup scanner off: a `<` before a capitalised word is text, not a
/// component tag. And every non-HTML format passes the stream through
/// `LineTrimmer`, which drops lines holding only directive syntax. `@`-words,
/// `{ }`, the `\{ \}` escapes and every `LexError` are the same in all four.
public struct Lexer: Sendable {
    public let source: String
    /// The template's format, which the compiler reads from its view path.
    public let format: TemplateFormat

    public init(source: String, format: TemplateFormat = .html) {
        self.source = source
        self.format = format
    }

    /// Scans the whole template and stops at the first construct it cannot
    /// delimit. That is by design, not a gap: a lexical error loses the
    /// structure after it, and any recovery would report cascades about lines
    /// that are fine — `TemplateCompiler` records the decision and reports this
    /// one error beside whatever else the run produced.
    public func tokenize() throws(LexError) -> [Token] {
        var scanner = TemplateScanner(source: source, format: format)
        let tokens = try scanner.scan()
        return format.trimsDirectiveLines ? LineTrimmer.apply(tokens) : tokens
    }
}

/// The mutable scanning state behind `Lexer`, kept separate so the public type
/// stays an immutable value.
private struct TemplateScanner {
    private var cursor: Cursor
    private var tokens: [Token] = []
    /// Pending HTML, accumulated as whole runs rather than per character;
    /// only an escape (`\{`) forces a split.
    private var text: String = ""
    private var runStart: Int = 0
    private var textPosition = SourcePosition(line: 1, column: 1, offset: 0)
    private let format: TemplateFormat

    init(source: String, format: TemplateFormat) {
        cursor = Cursor(source)
        self.format = format
    }

    mutating func scan() throws(LexError) -> [Token] {
        while let character = cursor.peek() {
            switch character {
            case "\\" where isEscapedBrace:
                closeRun()
                cursor.advance()  // backslash
                if let brace = cursor.advance() { text.append(brace) }
                runStart = cursor.offset
            case "{":
                try scanInterpolation()
            case "}":
                try closeBlock()
            case "@" where directiveWord != nil:
                try scanAtConstruct()
            case "<" where isComponentTag:
                try scanComponentTag()
            default:
                cursor.advance()
            }
        }
        if let unclosed = openBlocks.last {
            switch unclosed.opener {
            case .directive(let keyword):
                throw LexError.unclosedBlock(keyword: keyword, position: unclosed.position)
            case .fill(let name):
                throw LexError.unclosedFill(name: name, position: unclosed.position)
            }
        }
        flushText()
        return tokens
    }

    // MARK: Text

    private var isEscapedBrace: Bool {
        guard let next = cursor.peek(1) else { return false }
        return next == "{" || next == "}"
    }

    /// Adds the source since the last split to the pending text.
    private mutating func closeRun() {
        text += cursor.slice(from: runStart, to: cursor.offset)
    }

    /// Emits the pending text, if any, and restarts the run at the cursor.
    private mutating func flushText() {
        closeRun()
        if !text.isEmpty {
            tokens.append(Token(kind: .text(text), position: textPosition))
            text = ""
        }
        runStart = cursor.offset
        textPosition = cursor.position
    }

    /// Emits a non-text token, flushing whatever text preceded it.
    private mutating func emit(_ kind: TokenKind, at position: SourcePosition) {
        tokens.append(Token(kind: kind, position: position))
        runStart = cursor.offset
        textPosition = cursor.position
    }

    // MARK: Interpolation

    private mutating func scanInterpolation() throws(LexError) {
        let open = cursor.position
        flushText()
        cursor.advance()  // '{'
        guard let expression = try SwiftSourceScanner.scanBalanced(until: "}", from: &cursor) else {
            throw LexError.unterminatedInterpolation(position: open)
        }
        cursor.advance()  // '}'
        emit(.interpolation(Self.trimKeepingLeadingNewlines(expression)), at: open)
    }

    // MARK: @-constructs

    /// The identifier following `@`, when it names a construct this language
    /// knows. A word the table does not hold — `@media`, `@apply`, the domain
    /// in `nick@example.com`, or `@iffy` — is ordinary text, which is what
    /// keeps CSS and email addresses out of the lexer's way.
    private var directiveWord: String? {
        var length = 0
        while let character = cursor.peek(1 + length), Self.isIdentifier(character) {
            length += 1
        }
        guard length > 0 else { return nil }
        let word = cursor.slice(from: cursor.offset + 1, to: cursor.offset + 1 + length)
        return Self.knownWords.contains(word) ? word : nil
    }

    private static let knownWords: Set<String> =
        Set(["template", "layout", "children", "slot", "fill"]).union(
            DirectiveKeyword.allCases.map(\.rawValue))

    private static func isIdentifier(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }

    /// Blocks currently open — a directive's or a `@fill`'s — so a `}` in
    /// text can be told from the one that closes an `@if`. Matching `@else`
    /// to its `@if` is the parser's job (#3), not this stack's.
    private var openBlocks: [(opener: BlockOpener, position: SourcePosition)] = []

    /// What opened a block, so an unclosed one is reported by its own name.
    private enum BlockOpener {
        case directive(DirectiveKeyword)
        case fill(name: String)
    }

    private mutating func closeBlock() throws(LexError) {
        guard let closed = openBlocks.popLast() else {
            throw LexError.unmatchedClosingBrace(position: cursor.position)
        }
        let position = cursor.position
        flushText()
        cursor.advance()  // '}'
        emit(.blockClose, at: position)
        switch closed.opener {
        case .directive(.if), .directive(.else):
            try rejectElseMissingAtSign()
        case .directive, .fill:
            break
        }
    }

    /// Refuses `} else {` and `} else if x {`, where the `@` was forgotten.
    ///
    /// It is judged here, before the `{` is scanned as an interpolation,
    /// because the arm's markup is not Swift: an apostrophe or a quote in it
    /// would fail first, as an unterminated string. An `else` that no `{`
    /// follows is ordinary text; for `else if` the `{` must be on the same
    /// line, so prose that merely starts that way is left alone.
    private func rejectElseMissingAtSign() throws(LexError) {
        var probe = cursor
        while probe.peek()?.isWhitespace == true { probe.advance() }
        let position = probe.position
        guard probe.match("else") else { return }

        var ahead = 0
        while probe.peek(ahead)?.isWhitespace == true { ahead += 1 }
        if probe.peek(ahead) == "{" {
            throw LexError.elseMissingAtSign(isElseIf: false, position: position)
        }

        guard ahead > 0 else { return }
        probe.advance(ahead)
        guard probe.match("if"), let next = probe.peek(), !Self.isIdentifier(next) else { return }
        while let character = probe.peek(), !character.isNewline {
            if character == "{" {
                throw LexError.elseMissingAtSign(isElseIf: true, position: position)
            }
            probe.advance()
        }
    }

    private mutating func scanAtConstruct() throws(LexError) {
        guard let word = directiveWord else { return }
        let at = cursor.position

        switch word {
        case "template", "layout", "slot", "fill":
            // The word table is closed, so the raw value always matches.
            guard let construct = LexError.HeaderConstruct(rawValue: word) else {
                cursor.advance()
                return
            }
            // Only a `(` makes it a construct; `@layout` or `@slot` alone is
            // prose.
            guard cursor.peek(1 + word.count) == "(" else {
                cursor.advance()
                return
            }
            flushText()
            cursor.advance(1 + word.count + 1)  // '@', keyword, '('
            // The cursor, not arithmetic on `at`, says where the payload
            // starts: leading whitespace is skipped here rather than trimmed
            // afterwards, so a header written across several lines reports its
            // props on the lines they are written on.
            skipWhitespace()
            let payload = cursor.position
            guard let arguments = try SwiftSourceScanner.scanBalanced(until: ")", from: &cursor)
            else {
                throw LexError.unterminatedArgumentList(construct: construct, position: at)
            }
            cursor.advance()  // ')'
            let raw = RawSwift(source: Self.trim(arguments), position: payload)
            switch construct {
            case .template:
                emit(.templateHeader(raw), at: at)
            case .layout:
                emit(.layout(raw), at: at)
            case .slot:
                emit(.slot(raw), at: at)
            case .fill:
                emit(.fill(raw), at: at)
                try openFillBlock(name: raw.source, at: at)
            }
        case "children":
            flushText()
            cursor.advance(1 + word.count)
            emit(.children, at: at)
        default:
            // The word table is closed, so this is a control-flow keyword.
            guard let keyword = DirectiveKeyword(rawValue: word) else {
                cursor.advance()
                return
            }
            flushText()
            cursor.advance(1 + word.count)  // '@' and the keyword
            guard let control = try SwiftSourceScanner.scanBalanced(until: "{", from: &cursor) else {
                throw LexError.directiveMissingBlock(keyword: keyword, position: at)
            }
            emit(.directive(keyword: keyword, control: Self.trim(control)), at: at)
            let brace = cursor.position
            cursor.advance()  // '{'
            emit(.blockOpen, at: brace)
            openBlocks.append((opener: .directive(keyword), position: at))
        }
    }

    /// Consumes the `{` that must follow `@fill(name)`, across whitespace,
    /// and opens the block it starts (ADR 0009). The whitespace is skipped,
    /// not kept: it sits between the construct and its block, as a
    /// directive's clause does.
    private mutating func openFillBlock(name: String, at: SourcePosition) throws(LexError) {
        skipWhitespace()
        guard cursor.peek() == "{" else {
            throw LexError.fillMissingBlock(name: name, position: at)
        }
        let brace = cursor.position
        cursor.advance()  // '{'
        emit(.blockOpen, at: brace)
        openBlocks.append((opener: .fill(name: name), position: at))
    }

    // MARK: Components

    /// A `<` opens a component only when a capitalized ASCII name follows it,
    /// optionally after `/`. Every other `<` — `<div>`, `<!DOCTYPE`, `<!--`,
    /// `a < b` inside a `<script>` — is text, which is what keeps ordinary
    /// HTML out of the lexer's way. In `.txt` no `<` is a tag at all.
    private var isComponentTag: Bool {
        guard format.scansMarkup else { return false }
        let offset = cursor.peek(1) == "/" ? 2 : 1
        guard let character = cursor.peek(offset) else { return false }
        return character.isUppercase && character.isASCII
    }

    private mutating func scanComponentTag() throws(LexError) {
        let open = cursor.position
        flushText()
        cursor.advance()  // '<'
        let isClosing = cursor.match("/")
        let name = takeIdentifier()

        if isClosing {
            skipWhitespace()
            guard cursor.match(">") else {
                throw LexError.unterminatedComponentTag(name: name, position: open)
            }
            emit(.componentClose(name: name), at: open)
            return
        }

        emit(.componentOpen(name: name), at: open)

        while true {
            skipWhitespace()
            if cursor.matches("/>") {
                let end = cursor.position
                cursor.advance(2)
                emit(.componentTagEnd(selfClosing: true), at: end)
                return
            }
            if cursor.peek() == ">" {
                let end = cursor.position
                cursor.advance()
                emit(.componentTagEnd(selfClosing: false), at: end)
                return
            }
            guard !cursor.isAtEnd else {
                throw LexError.unterminatedComponentTag(name: name, position: open)
            }
            try scanComponentAttribute(component: name, tag: open)
        }
    }

    private mutating func scanComponentAttribute(
        component: String,
        tag: SourcePosition
    ) throws(LexError) {
        let start = cursor.position
        let attribute = takeIdentifier()
        func missingValue() -> LexError {
            .componentAttributeMissingValue(
                attribute: attribute.isEmpty ? String(cursor.peek() ?? " ") : attribute,
                component: component,
                position: start
            )
        }

        // HTML permits whitespace — including a newline — on both sides of an
        // attribute's `=`, and editors and formatters produce it. `Cursor`
        // keeps line and column honest across the skip.
        guard !attribute.isEmpty else { throw missingValue() }
        // The name becomes a Swift argument label, which cannot start with an
        // ASCII digit. This is deliberately narrower than `takeIdentifier`'s
        // `isNumber`: Swift's identifier-head admits every other numeric
        // character (superscripts, Roman numerals, non-Latin digits), so
        // refusing them here would reject labels swiftc accepts.
        if let first = attribute.first, first.isASCII && first.isNumber {
            throw LexError.componentAttributeInvalidName(
                attribute: attribute,
                component: component,
                position: start
            )
        }
        skipWhitespace()
        guard cursor.match("=") else { throw missingValue() }
        skipWhitespace()

        let brace = cursor.position
        if cursor.match("{") {
            guard let expression = try SwiftSourceScanner.scanBalanced(until: "}", from: &cursor)
            else {
                throw LexError.unterminatedAttributeExpression(
                    attribute: attribute,
                    component: component,
                    position: brace
                )
            }
            cursor.advance()  // '}'
            emit(
                .componentAttribute(name: attribute, value: .expression(Self.trim(expression))),
                at: start
            )
            return
        }

        guard let quote = cursor.peek(), quote == "\"" || quote == "'" else { throw missingValue() }
        cursor.advance()
        let valueStart = cursor.offset
        while let character = cursor.peek(), character != quote {
            cursor.advance()
        }
        let literal = cursor.slice(from: valueStart, to: cursor.offset)
        guard cursor.match(quote) else {
            throw LexError.unterminatedComponentTag(name: component, position: tag)
        }
        emit(.componentAttribute(name: attribute, value: .literal(literal)), at: start)
    }

    /// Consumes an identifier — a component or attribute name — at the cursor.
    private mutating func takeIdentifier() -> String {
        let start = cursor.offset
        while let character = cursor.peek(), Self.isIdentifier(character) {
            cursor.advance()
        }
        return cursor.slice(from: start, to: cursor.offset)
    }

    private mutating func skipWhitespace() {
        while let character = cursor.peek(), character.isWhitespace {
            cursor.advance()
        }
    }

    // MARK: Helpers

    private static func trim(_ string: String) -> String {
        var result = Substring(string)
        while let first = result.first, first == " " || first == "\t" || first.isNewline {
            result = result.dropFirst()
        }
        while let last = result.last, last == " " || last == "\t" || last.isNewline {
            result = result.dropLast()
        }
        return String(result)
    }

    /// `trim`, except that the leading whitespace run is reduced to its
    /// newlines rather than removed. An interpolation written `{` at the end of
    /// one line and its expression on the next keeps that line break, so the
    /// `buffer.text(` statement codegen emits spans the same lines and
    /// `#sourceLocation` — which puts the statement on the `{`'s line — reports
    /// the expression on the line it is written on. Only interpolations use it:
    /// directive clauses and component attributes keep the full trim.
    private static func trimKeepingLeadingNewlines(_ string: String) -> String {
        var rest = Substring(string)
        var newlines = ""
        while let first = rest.first, first == " " || first == "\t" || first.isNewline {
            if first.isNewline { newlines.append(first) }
            rest = rest.dropFirst()
        }
        // A blank interpolation stays blank: there is no expression to place.
        let expression = trim(String(rest))
        return expression.isEmpty ? "" : newlines + expression
    }
}
