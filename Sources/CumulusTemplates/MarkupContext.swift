/// Where in the surrounding HTML the emitter currently sits.
///
/// `TemplateCodegen` feeds it every text run and asks, at each `{ expr }`,
/// what the markup around it is: element text, an attribute value, or a
/// position no interpolation may take. That is the only reason it exists —
/// the escaping *policy* is the value's type (ADR 0002); this decides whether
/// the escaper is running in a place where its five entities are enough.
///
/// ### Straight lines and branches
///
/// Within one sibling list the feed is linear: text runs are scanned in
/// source order, and scanning carries its progress in the value, so a run
/// boundary is never a token boundary (`"<a hr"` then `"ef="` leaves the same
/// state as `"<a href="`, and `"</scr"` then `"ipt>"` closes a `<script>`).
///
/// At a directive it *branches*, because at runtime only one `@if` arm runs
/// and a loop body runs zero or more times. A context is therefore not one
/// scanner but a set of candidate scanner **paths**: codegen snapshots the
/// context at the directive, scans each arm from that snapshot, and `union`s
/// the arms' exits (plus the entry itself for the arm the template did not
/// write). When the surviving paths disagree, `state` reports `.ambiguous`
/// and an interpolation there is refused rather than decided against one
/// arbitrary path. The paths reconverge — and the set collapses back to one —
/// as soon as the markup that follows brings them to the same place.
///
/// A loop is the one branch whose arm can run again from where it stopped, so
/// one pass says nothing about the rest. If the body leaves only paths the loop
/// was entered in it is *state-neutral* and the context after it is exactly the
/// entry; otherwise the context after it is `unknown` — a path that never
/// clears, so every later interpolation is refused rather than decided against
/// a state no iteration count reaches.
///
/// It is deliberately dumb. It does not validate HTML, knows no element name
/// but `script` and `style`, and never looks at anything but the Unicode
/// scalars it is handed (scalars, not `Character`s: `\r\n` is a single
/// grapheme cluster equal to neither `"\r"` nor `"\n"`, and it has to count
/// as whitespace inside a tag):
///
/// - A `<` in element text followed by an interpolation or a letter is an
///   element name (`x<y` puts it in `elementName` and then `tag` until the next
///   `>`). HTML requires `&lt;` there, so an interpolation caught in that
///   window is refused, never fixed.
/// - Component tags never reach it: the lexer turns `<Card …>` into tokens,
///   not text.
struct MarkupContext: Equatable {
    /// The markup position a text run ended in — the nine cases codegen
    /// distinguishes.
    enum State: Equatable, Sendable {
        /// Element text, the ordinary case. A `<!DOCTYPE …>` declaration
        /// reports this too: the escaper removes `>`, so an interpolation
        /// inside one cannot escape it.
        case text
        /// Inside `<!-- … -->`.
        case comment
        /// Inside `<script>` or `<style>`, where markup is not parsed. The
        /// closer is the literal that ends it (`</script`), matched
        /// case-insensitively.
        case rawText(closer: String)
        /// Inside a tag but not in an attribute value: `<a |`, `<a href="x" |`.
        case tag
        /// Where an element's name is written: just after `<` or `</`, and
        /// anywhere inside the name itself (`<|`, `</|`, `<h|`). No escaping
        /// makes an interpolation safe here — letters, spaces and `=` all pass
        /// the escaper untouched, so a value could spell a whole tag.
        case elementName
        /// Just after an attribute's `=`, and any whitespace following it:
        /// `<a href=|`. The one place codegen may insert quotes.
        case attributeValueStart
        /// Inside an unquoted attribute value that has already begun:
        /// `<a href=/t/|`.
        case unquotedValue
        /// Inside a quoted attribute value; `quote` is the character that will
        /// end it.
        case quotedValue(quote: Character)
        /// The candidate paths disagree — which of the states above holds
        /// depends on which arm ran — or one of them is the `unknown` path a
        /// loop whose body is not state-neutral leaves behind, where the
        /// number of iterations decides and the scanner cannot enumerate the
        /// answers. Not an error to be in — an error to interpolate in.
        case ambiguous
    }

    /// The candidate scanners, deduped: one for a template with no branch
    /// behind it, two or three just after arms that left the markup in
    /// different places.
    private var paths: [Path]

    init() {
        paths = [Path()]
    }

    private init(paths: [Path]) {
        self.paths = paths
    }

    /// The context a loop whose body is not state-neutral leaves behind: a
    /// single path that ignores every scalar it is handed, so the markup after
    /// such a loop stays `.ambiguous` to the end of the file.
    ///
    /// A second iteration enters the body in the state the first one left, and
    /// the set of states reachable over *all* iteration counts is not one this
    /// scanner computes (`TemplateCodegen` explains why it does not try). This
    /// is the honest answer rather than a guess.
    static let unknown = MarkupContext(paths: [Path(unknown: ())])

    /// The state the scanned text so far ends in: `.ambiguous` when the
    /// candidate paths do not agree on one, or when one of them is the
    /// `unknown` path.
    var state: State {
        let first = paths[0].state
        for path in paths.dropFirst() where path.state != first { return .ambiguous }
        return first
    }

    /// Feeds one text run to every candidate path, in source order.
    mutating func scan(_ text: String) {
        guard !text.isEmpty else { return }
        for index in paths.indices { paths[index].scan(text) }
        dedupe()
    }

    /// The context after a branch whose arms left `self` and `other`: markup
    /// that follows has to be safe on either path.
    func union(_ other: MarkupContext) -> MarkupContext {
        var result = self
        for path in other.paths where !result.paths.contains(path) { result.paths.append(path) }
        return result
    }

    /// Whether every path of `self` is also a path of `other` — how the loop
    /// rule asks "would a second iteration enter the body in a state the body
    /// was not scanned in?".
    func isSubset(of other: MarkupContext) -> Bool {
        paths.allSatisfy { other.paths.contains($0) }
    }

    /// Path equality means "would behave identically from here on", so two
    /// arms that end in the same place collapse to one candidate.
    private mutating func dedupe() {
        var unique: [Path] = []
        for path in paths where !unique.contains(path) { unique.append(path) }
        paths = unique
    }

    /// One candidate scanner: the whole markup state a single runtime path
    /// through the template would be in.
    ///
    /// Every field has to be reset the moment it stops mattering — see
    /// `closeTag()` — because `Equatable` here is the join's dedup key, and a
    /// stale field would make two paths that behave identically compare
    /// unequal.
    private struct Path: Equatable {
        /// The scanner's real state, finer-grained than `State`: the partial
        /// prefixes (`<`, `<!`, `<!-`) are states of their own so no
        /// lookahead — and so no buffering across runs — is ever needed.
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
            case quotedValue(Unicode.Scalar)
            case rawText(closer: String, matched: Int)
            /// Nowhere in particular: the state after a loop whose body moved
            /// the markup. Consumes everything and changes nothing.
            case unknown
        }

        private var scan: Scan = .text
        /// The name of the tag being read, lowercased, so `>` knows whether it
        /// opens raw text. Empty outside a tag.
        private var tagName = ""
        /// Whether that tag is a closing one — `</script>` opens nothing.
        private var isClosingTag = false

        init() {}

        /// The poison path. Spelled with a label so it cannot be built by
        /// accident.
        init(unknown: ()) {
            scan = .unknown
        }

        var state: State {
            switch scan {
            case .text, .declarationOpen, .commentStartDash, .declaration:
                return .text
            case .comment, .commentDash, .commentDashDash:
                return .comment
            case .tagOpen, .closingTagOpen, .tagName:
                return .elementName
            case .tag:
                return .tag
            case .attributeValueStart:
                return .attributeValueStart
            case .unquotedValue:
                return .unquotedValue
            case .quotedValue(let quote):
                return .quotedValue(quote: Character(quote))
            case .rawText(let closer, _):
                return .rawText(closer: closer)
            case .unknown:
                return .ambiguous
            }
        }

        mutating func scan(_ text: String) {
            for scalar in text.unicodeScalars { consume(scalar) }
        }

        private mutating func consume(_ scalar: Unicode.Scalar) {
            switch scan {
            case .text:
                if scalar == "<" { scan = .tagOpen }
            case .tagOpen:
                if Path.isASCIILetter(scalar) {
                    beginTag(scalar, closing: false)
                } else if scalar == "/" {
                    scan = .closingTagOpen
                } else if scalar == "!" {
                    scan = .declarationOpen
                } else if scalar == "<" {
                    scan = .tagOpen
                } else {
                    scan = .text
                }
            case .closingTagOpen:
                if Path.isASCIILetter(scalar) {
                    beginTag(scalar, closing: true)
                } else if scalar == "<" {
                    scan = .tagOpen
                } else {
                    scan = .text
                }
            case .declarationOpen:
                if scalar == "-" {
                    scan = .commentStartDash
                } else if scalar == ">" {
                    scan = .text
                } else {
                    scan = .declaration
                }
            case .commentStartDash:
                if scalar == "-" {
                    scan = .comment
                } else if scalar == ">" {
                    scan = .text
                } else {
                    scan = .declaration
                }
            case .declaration:
                if scalar == ">" { scan = .text }
            case .comment:
                if scalar == "-" { scan = .commentDash }
            case .commentDash:
                scan = scalar == "-" ? .commentDashDash : .comment
            case .commentDashDash:
                if scalar == ">" {
                    scan = .text
                } else if scalar != "-" {
                    scan = .comment
                }
            case .tagName:
                if Path.isTagNameScalar(scalar) {
                    tagName.unicodeScalars.append(Path.lowercased(scalar))
                } else {
                    scan = .tag
                    consume(scalar)
                }
            case .tag:
                if scalar == ">" {
                    closeTag()
                } else if scalar == "=" {
                    scan = .attributeValueStart
                }
            case .attributeValueStart:
                if scalar == ">" {
                    closeTag()
                } else if scalar == "\"" || scalar == "'" {
                    scan = .quotedValue(scalar)
                } else if !Path.isWhitespace(scalar) {
                    scan = .unquotedValue
                }
            case .unquotedValue:
                if scalar == ">" {
                    closeTag()
                } else if Path.isWhitespace(scalar) {
                    scan = .tag
                }
            case .quotedValue(let quote):
                if scalar == quote { scan = .tag }
            case .rawText(let closer, let matched):
                consumeRawText(scalar, closer: closer, matched: matched)
            case .unknown:
                // Nothing a poisoned path reads can tell it where it is.
                return
            }
        }

        private mutating func beginTag(_ first: Unicode.Scalar, closing: Bool) {
            tagName = String(Character(Path.lowercased(first)))
            isClosingTag = closing
            scan = .tagName
        }

        /// `>` ends a tag. Only an *opening* `<script>` or `<style>` starts a
        /// run of raw text; everything else lands back in element text.
        ///
        /// The tag fields are cleared here, not left behind: two paths back in
        /// element text after `<p>x</p>` and after `<div>y</div>` behave
        /// identically from here on and must compare equal, or every arm of
        /// every directive would look like a disagreement.
        private mutating func closeTag() {
            let opensRawText = !isClosingTag && (tagName == "script" || tagName == "style")
            scan = opensRawText ? .rawText(closer: "</\(tagName)", matched: 0) : .text
            tagName = ""
            isClosingTag = false
        }

        /// Inside `<script>`/`<style>`, the only thing that matters is the
        /// closing tag's name, matched ASCII case-insensitively one scalar at
        /// a time — across text runs, so `</scr{ y }ipt>` closes it too.
        private mutating func consumeRawText(
            _ scalar: Unicode.Scalar,
            closer: String,
            matched: Int
        ) {
            let scalars = Array(closer.unicodeScalars)
            guard matched < scalars.count, Path.matches(scalar, scalars[matched]) else {
                // A mismatch restarts the match, allowing for the case where
                // the scalar that broke it opens the closer itself
                // (`<</script`).
                let restarted = scalars.first.map { Path.matches(scalar, $0) } ?? false
                scan = .rawText(closer: closer, matched: restarted ? 1 : 0)
                return
            }

            let next = matched + 1
            if next == scalars.count {
                // `</script` has been consumed: the scanner is now inside that
                // closing tag, whose `>` returns it to element text.
                tagName = String(closer.dropFirst(2))
                isClosingTag = true
                scan = .tagName
            } else {
                scan = .rawText(closer: closer, matched: next)
            }
        }

        private static func matches(_ scalar: Unicode.Scalar, _ expected: Unicode.Scalar) -> Bool {
            lowercased(scalar) == lowercased(expected)
        }

        /// ASCII-only case folding, spelled out because `CumulusTemplates`
        /// imports nothing — not even Foundation.
        private static func lowercased(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
            guard scalar >= "A", scalar <= "Z" else { return scalar }
            return Unicode.Scalar(scalar.value + 0x20) ?? scalar
        }

        private static func isASCIILetter(_ scalar: Unicode.Scalar) -> Bool {
            (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z")
        }

        /// Enough of the HTML name grammar for the two names this scanner
        /// knows, plus the punctuation frameworks put in custom element names.
        private static func isTagNameScalar(_ scalar: Unicode.Scalar) -> Bool {
            isASCIILetter(scalar) || (scalar >= "0" && scalar <= "9")
                || scalar == "-" || scalar == "_" || scalar == ":" || scalar == "."
        }

        private static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
            scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r"
                || scalar == "\u{0C}"
        }
    }
}
