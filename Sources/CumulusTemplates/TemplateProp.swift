/// One prop from a `@template(…)` header: `post: Post`, `currentUser: User?`,
/// `children: Slot`.
///
/// The Rails analogue is a `locals:` magic comment entry; the divergence is
/// that the type is real Swift the compiler checks, so the header is the
/// template's complete typed contract (ADR 0002).
///
/// Four labels are reserved, whatever their type: `children`, which must be
/// typed `Slot` because it names the slot a wrapping template renders;
/// `layout`, because the generated `render` uses it for the value of
/// `@layout(…)` (ADR 0004); and `buffer` and `context`, because they are
/// `render(into:context:)`'s own parameters — declared in every generated
/// template, not only ones that use `@layout(…)`. `render` is deliberately
/// *not* reserved: the generated method's full name is `render(into:context:)`,
/// which does not collide with a stored property named `render`. Rails
/// analogue: none — ERB locals shadow nothing, because `yield` is not a
/// local.
///
/// A prop typed exactly `Slot?` is a named slot (ADR 0009) — the Rails
/// analogue is `yield :head` / `content_for :head`. Any other label typed
/// plain `Slot` is refused (`ParseError.plainSlotProp`): a named slot is
/// optional, and only `children` is a plain `Slot`. Both rules compare the
/// text, so `Optional<Slot>` and `CumulusView.Slot` are ordinary props.
///
/// `type` is the raw source the developer wrote, captured verbatim like every
/// other Swift payload in this compiler — `"User?"`, `"[Post]"`,
/// `"Dictionary<String, [Int]>"`. Codegen emits it unchanged into the
/// generated struct and the Swift compiler resolves it, so the template
/// compiler never needs to understand it.
public struct TemplateProp: Equatable, Sendable {
    /// The prop's name, which is also its label at a component call site.
    public let label: String
    /// The prop's type, as written.
    public let type: String
    /// Whether the prop may be omitted — **a syntactic hint, not a semantic
    /// guarantee.**
    ///
    /// True when `type` ends in a `?` (`User?`, `[User]?`, `(Int, String)?`),
    /// or ends in a `>` and begins `Optional<` or `Swift.Optional<`. Two
    /// tests on the whole string, and that is the whole detection — so it
    /// reads every one of these as **non-optional**:
    ///
    /// - `User!` — an implicitly-unwrapped optional buys nothing on a `let`
    ///   stored property and the form is on its way out of the language.
    /// - `[User?]`, `[Optional<User>]`, `Dictionary<String, User?>` — the
    ///   tests look at the ends of the whole string, so an optional nested
    ///   inside a collection is invisible.
    /// - `User?.Type`, `Swift.Optional<User>.Type` — the text ends in `Type`,
    ///   neither `?` nor `>`.
    /// - `(User?)`, `(Optional<User>)` — the text ends in `)`, neither `?`
    ///   nor `>`. Peeling the parentheses would mean telling a one-element
    ///   parenthesised type from a tuple (`(Int, User?)`) or a function
    ///   type (`(Int) -> User?`), and that is a Swift type parser.
    /// - `Optional < User >` — the prefix test wants `Optional<` with no
    ///   space, and this compiler parses no Swift types.
    ///
    /// What text cannot see, it does not report either: a `typealias
    /// MaybeUser = User?`, a generic parameter constrained to an optional, or
    /// any optionality that only exists after type resolution all read as
    /// non-optional here. That is acceptable because nothing about
    /// *correctness* rests on this flag — codegen emits `type` verbatim
    /// either way. It exists so a later stage can ask "may this prop be
    /// omitted?" without re-parsing Swift.
    public let isOptional: Bool
    /// Where the prop's first character sits in the template.
    public let position: SourcePosition

    public init(label: String, type: String, isOptional: Bool, position: SourcePosition) {
        self.label = label
        self.type = type
        self.isOptional = isOptional
        self.position = position
    }
}

extension TemplateProp {
    /// Splits a `@template(…)` prop list into typed props.
    ///
    /// `source` is the raw prop list the lexer captured, and `start` is where
    /// its first character sits in the template. Entries are separated by
    /// commas that are not nested inside `()`, `[]`, `{}`, `<>`, a string
    /// literal or a comment — so `index: Dictionary<String, [Int]>` and
    /// `render: (Int, String) -> Bool` are each one prop. A trailing comma is
    /// tolerated, as Swift tolerates one in an argument list.
    ///
    /// Positions: `start` is where the lexer's cursor found the list's first
    /// character — not a count of `@template(`'s width — so an entry on the
    /// list's first line is reported at `start` plus its own column offset,
    /// and an entry on any later line carries that line's number and its own
    /// column, counted in `Character`s through newlines and tabs. A prop's
    /// reported line and column are therefore the ones a developer's editor
    /// shows for that prop, in a single-line and a multi-line header alike,
    /// including a header written `@template(  post: Post)` with a gap after
    /// the paren.
    ///
    /// An entry whose Swift does not scan — an unterminated string literal —
    /// is `ParseError.malformedProp` at that entry. Through the compiler the
    /// lexer has already scanned the same list and reported the literal
    /// itself, so this is the answer only for a direct call.
    public static func parseList(
        _ source: String,
        startingAt start: SourcePosition
    ) throws(ParseError) -> [TemplateProp] {
        var cursor = Cursor(source)
        var props: [TemplateProp] = []

        while true {
            while let character = cursor.peek(), character.isWhitespace { cursor.advance() }
            guard !cursor.isAtEnd else { break }

            let entry = cursor.position
            let text: String
            do {
                text = try scanEntry(from: &cursor)
            } catch {
                throw ParseError.malformedProp(
                    source: trim(cursor.slice(from: entry.offset, to: cursor.characters.count)),
                    position: absolute(entry, in: start)
                )
            }
            props.append(try parse(trim(text), at: absolute(entry, in: start)))

            guard cursor.match(",") else { break }
        }
        return props
    }

    /// Consumes one entry, leaving the cursor on the comma that ends it or at
    /// the end of the source.
    ///
    /// `SwiftSourceScanner` already knows which commas are nested in brackets,
    /// string literals and comments; the only thing it does not track is
    /// generic `<>`, so an entry that ends with unbalanced angle brackets
    /// swallows the comma and keeps scanning.
    private static func scanEntry(from cursor: inout Cursor) throws(LexError) -> String {
        let start = cursor.offset
        var angleDepth = 0

        while true {
            let chunkStart = cursor.offset
            let found = try SwiftSourceScanner.scanBalanced(until: ",", from: &cursor)
            let chunk = found ?? cursor.slice(from: chunkStart, to: cursor.offset)
            angleDepth += angleDelta(chunk)

            guard found != nil, angleDepth > 0 else { break }
            cursor.advance()  // a comma inside '<…>'
        }
        return cursor.slice(from: start, to: cursor.offset)
    }

    /// How far `text` opens or closes generic brackets. `->` is consumed
    /// whole, so a function type's arrow never closes a generic.
    private static func angleDelta(_ text: String) -> Int {
        let characters = Array(text)
        var delta = 0
        var index = 0

        while index < characters.count {
            if characters[index] == "-", index + 1 < characters.count, characters[index + 1] == ">" {
                index += 2
                continue
            }
            if characters[index] == "<" { delta += 1 }
            if characters[index] == ">" { delta -= 1 }
            index += 1
        }
        return delta
    }

    /// Labels no prop may take, of any type: names the generated struct or
    /// its `render` declares itself. `layout` is the local ADR 0004's
    /// `var layout = <expr>` introduces for `@layout(…)`; `buffer` and
    /// `context` are `render(into buffer: inout HTMLBuffer, context:
    /// RenderContext)`'s own parameters, declared whether or not the
    /// template uses `@layout(…)`.
    static let reservedLabels: Set<String> = ["layout", "buffer", "context"]

    private static func parse(_ entry: String, at position: SourcePosition) throws(ParseError) -> TemplateProp
    {
        let characters = Array(entry)
        guard let colon = indexOfTopLevel(":", in: characters) else {
            throw ParseError.malformedProp(source: entry, position: position)
        }

        let label = trim(String(characters[0..<colon]))
        let type = trim(String(characters[(colon + 1)...]))
        guard isIdentifier(label) else {
            throw ParseError.malformedProp(source: entry, position: position)
        }
        guard indexOfTopLevel("=", in: Array(type)) == nil else {
            throw ParseError.propDefaultValueUnsupported(label: label, position: position)
        }
        guard !type.isEmpty else {
            throw ParseError.propMissingType(label: label, position: position)
        }
        // ADR 0004: `children` names the slot a wrapping template renders.
        guard label != "children" || type == "Slot" else {
            throw ParseError.reservedPropName(label: label, position: position)
        }
        // The generated `render` declares these; a prop so named would be
        // shadowed inside the body whatever its type.
        guard !reservedLabels.contains(label) else {
            throw ParseError.reservedPropName(label: label, position: position)
        }
        // ADR 0009: a named slot is `Slot?`; only `children` is a plain
        // `Slot`. Text-exact, like the `children` rule above.
        guard label == "children" || type != "Slot" else {
            throw ParseError.plainSlotProp(label: label, position: position)
        }
        return TemplateProp(
            label: label,
            type: type,
            isOptional: isOptional(type),
            position: position
        )
    }

    /// See `isOptional`'s documentation for what this deliberately misses.
    private static func isOptional(_ type: String) -> Bool {
        if type.hasSuffix("?") { return true }
        guard type.hasSuffix(">") else { return false }
        return type.hasPrefix("Optional<") || type.hasPrefix("Swift.Optional<")
    }

    /// The first `character` that is not nested inside brackets, ignoring the
    /// `>` of a `->`. Comparison operators cannot appear in a type, so `=`
    /// found this way is always a default value.
    private static func indexOfTopLevel(_ character: Character, in source: [Character]) -> Int? {
        var depth = 0
        var index = 0

        while index < source.count {
            if source[index] == "-", index + 1 < source.count, source[index + 1] == ">" {
                index += 2
                continue
            }
            switch source[index] {
            case "(", "[", "{", "<": depth += 1
            case ")", "]", "}", ">": depth -= 1
            case character where depth == 0: return index
            default: break
            }
            index += 1
        }
        return nil
    }

    /// Whether `label` is one Swift identifier as this compiler spells one:
    /// a letter or `_`, then letters, digits and `_`. The parser uses it for
    /// a `@slot(…)` / `@fill(…)` name too.
    static func isIdentifier(_ label: String) -> Bool {
        guard let first = label.first, first.isLetter || first == "_" else { return false }
        return label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }

    /// Where an entry sits in the template: the prop list's first line is
    /// offset by where the list started, later lines carry their own columns.
    private static func absolute(
        _ relative: SourcePosition,
        in start: SourcePosition
    ) -> SourcePosition {
        guard relative.line > 1 else {
            return SourcePosition(
                line: start.line,
                column: start.column + relative.column - 1,
                offset: start.offset + relative.offset
            )
        }
        return SourcePosition(
            line: start.line + relative.line - 1,
            column: relative.column,
            offset: start.offset + relative.offset
        )
    }

    private static func trim(_ string: String) -> String {
        var result = Substring(string)
        while let first = result.first, first.isWhitespace { result = result.dropFirst() }
        while let last = result.last, last.isWhitespace { result = result.dropLast() }
        return String(result)
    }
}
