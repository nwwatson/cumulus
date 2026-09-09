/// Where in the surrounding HTML the emitter currently sits.
///
/// `TemplateCodegen` feeds every text run through this scanner in source
/// order and asks, at each `{ expr }`, what the markup around it is: element
/// text, an attribute value, or a position no interpolation may take. That is
/// the only reason it exists — the escaping *policy* is the value's type
/// (ADR 0002); this decides whether the escaper is running in a place where
/// its five entities are enough.
///
/// It is deliberately dumb. It does not validate HTML, knows no element name
/// but `script` and `style`, and never looks at anything but the characters
/// it is handed:
///
/// - A literal `<` in element text followed by a letter (`x<y`) puts it in
///   `tag` until the next `>`. HTML requires `&lt;` there, so an
///   interpolation caught in that window is a diagnostic rather than a fix.
/// - Component tags never reach it: the lexer turns `<Card …>` into tokens,
///   not text.
///
/// Scanning is per character and carries its progress in the struct, so a run
/// boundary is never a token boundary: `"<a hr"` then `"ef="` leaves the same
/// state as `"<a href="`.
struct MarkupContext {
    /// The markup position a text run ended in — the seven cases codegen
    /// distinguishes.
    enum State: Equatable, Sendable {
        /// Element text, the ordinary case.
        case text
        /// Inside `<!-- … -->`.
        case comment
        /// Inside `<script>` or `<style>`, where markup is not parsed. The
        /// closer is the literal that ends it (`</script`), matched
        /// case-insensitively.
        case rawText(closer: String)
        /// Inside a tag but not in an attribute value: `<a |`, `<a href="x" |`.
        case tag
        /// Just after an attribute's `=`, and any whitespace following it:
        /// `<a href=|`. The one place codegen may insert quotes.
        case attributeValueStart
        /// Inside an unquoted attribute value that has already begun:
        /// `<a href=/t/|`.
        case unquotedValue
        /// Inside a quoted attribute value; `quote` is the character that will
        /// end it.
        case quotedValue(quote: Character)
    }

    /// The state the scanned text so far ends in.
    var state: State {
        switch scan {
        case .text, .tagOpen, .closingTagOpen, .declarationOpen, .commentStartDash, .declaration:
            return .text
        case .comment, .commentDash, .commentDashDash:
            return .comment
        case .tagName, .tag:
            return .tag
        case .attributeValueStart:
            return .attributeValueStart
        case .unquotedValue:
            return .unquotedValue
        case .quotedValue(let quote):
            return .quotedValue(quote: quote)
        case .rawText(let closer, _):
            return .rawText(closer: closer)
        }
    }

    /// The scanner's real state, finer-grained than `State`: the partial
    /// prefixes (`<`, `<!`, `<!-`) are states of their own so no lookahead —
    /// and so no buffering across runs — is ever needed.
    private enum Scan: Equatable {
        case text
        case tagOpen
        case closingTagOpen
        case declarationOpen
        case commentStartDash
        case declaration
        case comment
        case commentDash
        case commentDashDash
        case tagName
        case tag
        case attributeValueStart
        case unquotedValue
        case quotedValue(Character)
        case rawText(closer: String, matched: Int)
    }

    private var scan: Scan = .text
    /// The name of the tag being read, lowercased, so `>` knows whether it
    /// opens raw text.
    private var tagName = ""
    /// Whether that tag is a closing one — `</script>` opens nothing.
    private var isClosingTag = false

    /// Feeds one text run, in source order.
    mutating func scan(_ text: String) {
        for character in text { consume(character) }
    }

    private mutating func consume(_ character: Character) {
        switch scan {
        case .text:
            if character == "<" { scan = .tagOpen }
        case .tagOpen:
            if Self.isASCIILetter(character) {
                beginTag(character, closing: false)
            } else if character == "/" {
                scan = .closingTagOpen
            } else if character == "!" {
                scan = .declarationOpen
            } else if character == "<" {
                scan = .tagOpen
            } else {
                scan = .text
            }
        case .closingTagOpen:
            if Self.isASCIILetter(character) {
                beginTag(character, closing: true)
            } else if character == "<" {
                scan = .tagOpen
            } else {
                scan = .text
            }
        case .declarationOpen:
            if character == "-" {
                scan = .commentStartDash
            } else if character == ">" {
                scan = .text
            } else {
                scan = .declaration
            }
        case .commentStartDash:
            if character == "-" {
                scan = .comment
            } else if character == ">" {
                scan = .text
            } else {
                scan = .declaration
            }
        case .declaration:
            if character == ">" { scan = .text }
        case .comment:
            if character == "-" { scan = .commentDash }
        case .commentDash:
            scan = character == "-" ? .commentDashDash : .comment
        case .commentDashDash:
            if character == ">" {
                scan = .text
            } else if character != "-" {
                scan = .comment
            }
        case .tagName:
            if Self.isTagNameCharacter(character) {
                tagName.append(Character(character.lowercased()))
            } else {
                scan = .tag
                consume(character)
            }
        case .tag:
            if character == ">" {
                closeTag()
            } else if character == "=" {
                scan = .attributeValueStart
            }
        case .attributeValueStart:
            if character == ">" {
                closeTag()
            } else if character == "\"" || character == "'" {
                scan = .quotedValue(character)
            } else if !Self.isWhitespace(character) {
                scan = .unquotedValue
            }
        case .unquotedValue:
            if character == ">" {
                closeTag()
            } else if Self.isWhitespace(character) {
                scan = .tag
            }
        case .quotedValue(let quote):
            if character == quote { scan = .tag }
        case .rawText(let closer, let matched):
            consumeRawText(character, closer: closer, matched: matched)
        }
    }

    private mutating func beginTag(_ first: Character, closing: Bool) {
        tagName = String(first).lowercased()
        isClosingTag = closing
        scan = .tagName
    }

    /// `>` ends a tag. Only an *opening* `<script>` or `<style>` starts a run
    /// of raw text; everything else lands back in element text.
    private mutating func closeTag() {
        if !isClosingTag, tagName == "script" || tagName == "style" {
            scan = .rawText(closer: "</\(tagName)", matched: 0)
        } else {
            scan = .text
        }
    }

    /// Inside `<script>`/`<style>`, the only thing that matters is the closing
    /// tag's name, matched ASCII case-insensitively one character at a time.
    private mutating func consumeRawText(_ character: Character, closer: String, matched: Int) {
        let characters = Array(closer)
        guard matched < characters.count, Self.matches(character, characters[matched]) else {
            // A mismatch restarts the match, allowing for the case where the
            // character that broke it opens the closer itself (`<</script`).
            let restarted = characters.first.map { Self.matches(character, $0) } ?? false
            scan = .rawText(closer: closer, matched: restarted ? 1 : 0)
            return
        }

        let next = matched + 1
        if next == closer.count {
            // `</script` has been consumed: the scanner is now inside that
            // closing tag, whose `>` returns it to element text.
            tagName = String(closer.dropFirst(2))
            isClosingTag = true
            scan = .tagName
        } else {
            scan = .rawText(closer: closer, matched: next)
        }
    }

    private static func matches(_ character: Character, _ expected: Character) -> Bool {
        character == expected || character.lowercased() == String(expected)
    }

    private static func isASCIILetter(_ character: Character) -> Bool {
        ("a"..."z").contains(character) || ("A"..."Z").contains(character)
    }

    /// Enough of the HTML name grammar for the two names this scanner knows,
    /// plus the punctuation frameworks put in custom element names.
    private static func isTagNameCharacter(_ character: Character) -> Bool {
        isASCIILetter(character) || ("0"..."9").contains(character)
            || character == "-" || character == "_" || character == ":" || character == "."
    }

    private static func isWhitespace(_ character: Character) -> Bool {
        character == " " || character == "\t" || character == "\n" || character == "\r"
            || character == "\u{0C}"
    }
}
