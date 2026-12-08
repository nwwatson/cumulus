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
/// write). When the surviving paths disagree, an interpolation there is
/// refused rather than decided against one arbitrary path. The paths
/// reconverge — and the set collapses back to one — as soon as the markup that
/// follows brings them to the same place.
///
/// A construct that emits *markup* rather than an escaped value — `@children`
/// — asks `isElementText` instead of `verdict`: an escaped string is inert in
/// a quoted value or a `<title>`, where a slot's markup is not.
///
/// A loop is the one branch whose arm can run again from where it stopped, so
/// one pass says nothing about the rest. If the body leaves only paths the loop
/// was entered in it is *state-neutral* and the context after it is exactly the
/// entry; otherwise the context after it is `unknown` — a path that never
/// clears, so every later interpolation is refused rather than decided against
/// a state no iteration count reaches.
///
/// ### A named subset of the HTML tokenizer
///
/// Every scanner state is a state of the WHATWG HTML tokenizer (HTML §13.2.5,
/// "Tokenization"), and `Path.Scan`'s doc carries the correspondence. Where
/// the tokenizer's next state is decided by the *tree builder* rather than by
/// the text — a `<script>`, `<style>`, `<title>`, `<textarea>` or similar start
/// tag switches it into a text region in HTML content and not inside inline
/// SVG or MathML; `<![CDATA[` is a section in foreign content and a bogus
/// comment elsewhere — the path **forks**, one copy per future, and the copies
/// reconverge at the region's end. That is why `state` reports `.ambiguous`
/// inside `<title>` even though codegen emits there: `verdict`, the emission
/// every path agrees on, is what codegen acts on.
///
/// Comments (of every spelling, including bogus comments and `<!DOCTYPE>`),
/// `<script>` and CDATA sections are *recognised* — their exits are found
/// exactly, on literal text — but an interpolation inside one is never
/// judged: it is refused. The escaper leaves `-`, `!`, `]` and letters alone,
/// so a runtime value could finish `-->`, `]]>` or a script's escaped states
/// together with the literal text after it.
///
/// It never looks at anything but the Unicode scalars it is handed (scalars,
/// not `Character`s: `\r\n` is a single grapheme cluster equal to neither
/// `"\r"` nor `"\n"`, and it has to count as whitespace inside a tag):
///
/// - A `<` in element text followed by an interpolation or a letter is an
///   element name (`x<y` puts it in `elementName` and then `tag` until the next
///   `>`). HTML requires `&lt;` there, so an interpolation caught in that
///   window is refused, never fixed.
/// - Component tags never reach it: the lexer turns `<Card …>` into tokens,
///   not text.
struct MarkupContext: Equatable {
    /// The markup position a text run ended in — the cases codegen
    /// distinguishes. What codegen *does* is `Verdict`; this is what one
    /// path reports, and what the paths report together when they agree.
    enum State: Equatable, Sendable {
        /// Element text, the ordinary case.
        case text
        /// Inside an HTML comment in any of its states, a bogus comment
        /// (`<?…>`, `</ …>`, `<!x…>`), a `<!DOCTYPE …>`, a `<![CDATA[ … ]]>`
        /// section, or on the `<!`, `<!-` or `<![CDATA` prefix that opens one.
        /// No interpolation may sit here.
        case comment
        /// Inside the content of an RCDATA element (`<title>`, `<textarea>`)
        /// or a RAWTEXT/PLAINTEXT one (`<style>`, `<xmp>`, `<iframe>`,
        /// `<noembed>`, `<noframes>`, `<noscript>`, `<plaintext>`), with no
        /// end tag in progress. The closer is the literal that ends it
        /// (`</title`), matched ASCII case-insensitively and followed by
        /// whitespace, `/` or `>`. While a closer is partly matched — `<`,
        /// `</tit`, even the whole `</title` awaiting its delimiter — the path
        /// reports `elementName` instead: a value there could finish the end
        /// tag. That includes an ordinary `<` in the text (`<title>a <{ x }`),
        /// which, like `x<y` in element text, needs `&lt;`. What a path here
        /// wants depends on the element (ADR 0021, ADR 0038): RCDATA content
        /// is escaped, `<noscript>` content is plain, `<style>` content is
        /// css, and the content of the other RAWTEXT/PLAINTEXT elements is
        /// refused in this state.
        case rawText(closer: String)
        /// Inside `<script>`, or anywhere after a `<script>` whose content
        /// contains `<!--`. No interpolation may sit here.
        case script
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
        /// depends on which arm ran, or on whether a browser reads a text
        /// element's content as text or as markup — or one of them is the
        /// `unknown` path a loop whose body is not state-neutral leaves behind.
        /// Not an error to be in, and not by itself a refusal: `verdict`
        /// decides that (inside `<title>` the state is ambiguous and the
        /// verdict escaped).
        case ambiguous
    }

    /// What codegen may do with an interpolation here, agreed by every path.
    enum Verdict: Equatable, Sendable {
        /// Emit the escaped value as it stands: every path is in element
        /// text or `<noscript>` content with no closer in progress.
        case plain
        /// Emit the value through `buffer.escaped` (ADR 0038): every path is
        /// individually plain, and at least one is in `<title>`/`<textarea>`
        /// content or a quoted attribute value.
        case escaped
        /// Emit the value as CSS (`buffer.css`, ADR 0021): a path is in
        /// `<style>` content with no closer in progress, and every other path
        /// is in element text or in `<noscript>` content. That path set is
        /// HTML `<style>` and inline-SVG `<style>` alike; the scanner cannot
        /// tell them apart, and the record accepts that limit. The same path
        /// set also comes from a one-armed directive such as
        /// `@if(x) <style> @end { c }`, which also gets css: that is accepted
        /// under ADR 0021 ("beside element text"), not a bug.
        case css
        /// Wrap the escaped value in quotes: every path is at the start of an
        /// attribute value.
        case quoted
        /// Refuse. The state names why: `.script` and `.comment` when any path
        /// is inside such a region; `.rawText` when any path is inside
        /// `<xmp>`, `<iframe>`, `<noembed>`, `<noframes>` or `<plaintext>`
        /// content (ADR 0021); otherwise the in-tag or element-name state
        /// every path refuses in.
        case refuse(State)
        /// Refuse, because the paths want different emissions.
        case ambiguous(Reason)

        /// Which kind of disagreement — it only chooses the message.
        enum Reason: Equatable, Sendable {
            /// Directive arms or loop iterations left the markup in different
            /// places, or a loop left the `unknown` path behind.
            case arms
            /// A text element's two tokenizer futures disagree.
            case textElement
        }
    }

    /// The candidate scanners, deduped: one for a template with no branch
    /// behind it, two or three just after arms that left the markup in
    /// different places or inside a text element.
    private var paths: [Path]

    /// Whether the set holds a fork made at a text element or CDATA opener.
    /// A context-level flag, not a path field — a field would break path
    /// equality and the forked copies would never reconverge. Set when a scan
    /// forks, OR-ed by `union`, cleared whenever the set collapses to one path.
    /// It only chooses the message of a refusal.
    private var hasRegionFork = false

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

    /// What codegen may do with an interpolation at this point in an HTML
    /// template. The combine rule's order is load-bearing for the message,
    /// not only for safety:
    ///
    /// 1. any path inside a script → refuse as `.script`;
    /// 2. else any path inside a comment, bogus comment, DOCTYPE or CDATA
    ///    section → refuse as `.comment`;
    /// 3. else any `unknown` path → ambiguous (arms);
    /// 4. else any path inside `<xmp>`, `<iframe>`, `<noembed>`, `<noframes>`
    ///    or `<plaintext>` content → refuse as `.rawText` (ADR 0021);
    /// 5. else any path inside `<style>` content → css when every other path
    ///    is in element text or in `<noscript>` content with no closer in
    ///    progress, otherwise ambiguous (text element) (ADR 0021);
    /// 6. else every path wants plain or escaped, and one wants escaped →
    ///    escaped (ADR 0038);
    /// 7. else every path wants the same emission → that emission;
    /// 8. else every path refuses → refuse, in the first path's state;
    /// 9. else, if the set holds a text-element fork → ambiguous (text element);
    /// 10. else → ambiguous (arms).
    ///
    /// Plain and escaped are only ever returned when every path is
    /// individually plain or escaped, so whichever path models the browser
    /// sees an inert escaped string.
    var verdict: Verdict {
        let emissions = paths.map(\.emission)
        if let refusal = Self.regionRefusal(in: emissions) { return refusal }
        for case .refuse(.rawText(let closer)) in emissions { return .refuse(.rawText(closer: closer)) }
        if emissions.contains(.css) {
            let othersAreText = paths.allSatisfy { path in
                path.emission == .css || path.state == .text
                    || path.state == .rawText(closer: Path.noscriptCloser)
            }
            return othersAreText ? .css : .ambiguous(.textElement)
        }
        return combine(emissions)
    }

    /// The verdict for an XML or RSS template, which runs the same scanner
    /// over an `XMLBuffer` that has no `css`: rules 1–3 and 6–10 of `verdict`,
    /// with every text element's content plain, as it was before ADR 0021.
    /// XML has no RAWTEXT elements, so the split does not apply there.
    var uniformVerdict: Verdict {
        let emissions = paths.map(\.uniformEmission)
        if let refusal = Self.regionRefusal(in: emissions) { return refusal }
        return combine(emissions)
    }

    /// Rules 1–3, shared by both verdicts: the regions never judged from
    /// inside, then the poison path.
    private static func regionRefusal(in emissions: [Path.Emission]) -> Verdict? {
        if emissions.contains(.refuse(.script)) { return .refuse(.script) }
        if emissions.contains(.refuse(.comment)) { return .refuse(.comment) }
        if emissions.contains(.unknown) { return .ambiguous(.arms) }
        return nil
    }

    /// The last rules of both verdicts: agreement, a shared refusal, then the
    /// disagreement that chooses the message.
    private func combine(_ emissions: [Path.Emission]) -> Verdict {
        if emissions.contains(.escaped), emissions.allSatisfy({ $0 == .plain || $0 == .escaped }) {
            return .escaped
        }
        let first = emissions[0]
        if emissions.allSatisfy({ $0 == first }) {
            switch first {
            case .plain: return .plain
            case .escaped: return .escaped
            case .css: return .css
            case .quoted: return .quoted
            case .refuse(let state): return .refuse(state)
            case .unknown: return .ambiguous(.arms)
            }
        }
        if case .refuse(let state) = first, emissions.allSatisfy(\.isRefusal) {
            return .refuse(state)
        }
        return hasRegionFork ? .ambiguous(.textElement) : .ambiguous(.arms)
    }

    /// Whether every candidate path is in element text (`State.text`): the
    /// only position a construct that emits *markup* rather than an escaped
    /// value — `@children` — may take. Never derived from the collapsed
    /// `state`, even though the two agree today: `state` is what one path
    /// reports, for messages, and a text-element fork, a disagreeing directive
    /// arm, or the `unknown` path each make this false on their own.
    var isElementText: Bool { paths.allSatisfy { $0.state == .text } }

    /// Feeds one text run to every candidate path, in source order. Scalars
    /// drive the outer loop so a path forked mid-run consumes the rest of it.
    mutating func scan(_ text: String) {
        guard !text.isEmpty else { return }
        for scalar in text.unicodeScalars {
            var forks: [Path] = []
            for index in paths.indices {
                if let fork = paths[index].consume(scalar) { forks.append(fork) }
            }
            if !forks.isEmpty {
                paths.append(contentsOf: forks)
                hasRegionFork = true
            }
            dedupe()
        }
    }

    /// The context after a branch whose arms left `self` and `other`: markup
    /// that follows has to be safe on either path.
    func union(_ other: MarkupContext) -> MarkupContext {
        var result = self
        for path in other.paths where !result.paths.contains(path) { result.paths.append(path) }
        result.hasRegionFork = (hasRegionFork || other.hasRegionFork) && result.paths.count > 1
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
        if paths.count == 1 { hasRegionFork = false }
    }

    /// One candidate scanner: the whole markup state a single runtime path
    /// through the template would be in.
    ///
    /// Every field has to be reset the moment it stops mattering — see
    /// `closeTag()` — because `Equatable` here is the join's dedup key, and a
    /// stale field would make two paths that behave identically compare
    /// unequal.
    private struct Path: Equatable {
        /// The tokenizer state this path is in — each case is a named state
        /// (or a justified collapse of several) of WHATWG HTML §13.2.5.
        /// *ws* is tab, LF, FF, CR and space; *alpha* is ASCII alpha; *close*
        /// is `closeTag()`, which forks at a text element's start tag.
        ///
        /// | Case | Tokenizer state | Leaves on | `State` |
        /// |---|---|---|---|
        /// | `data` | data | `<` → `tagOpen` (character references never change structure) | `text` |
        /// | `tagOpen` | tag open | `!` → `markupDeclarationOpen`; `/` → `endTagOpen`; alpha → `tagName`; `?` → `bogusComment`; `<` → stay; else → `data` | `elementName` |
        /// | `endTagOpen` | end tag open | alpha → `tagName` (closing); `>` → `data`; else → `bogusComment` | `elementName` |
        /// | `tagName` | tag name | ws → `beforeAttributeName`; `/` → `selfClosingStartTag`; `>` → close; else appends to the name | `elementName` |
        /// | `beforeAttributeName` | before attribute name | ws → stay; `/` → `selfClosingStartTag`; `>` → close; else (including `=`) → `attributeName` | `tag` |
        /// | `attributeName` | attribute name | ws → `afterAttributeName`; `/` → `selfClosingStartTag`; `>` → close; `=` → `beforeAttributeValue`; else → stay | `tag` |
        /// | `afterAttributeName` | after attribute name | ws → stay; `/` → `selfClosingStartTag`; `=` → `beforeAttributeValue`; `>` → close; else → `attributeName` | `tag` |
        /// | `beforeAttributeValue` | before attribute value | ws → stay; `"`/`'` → `attributeValueQuoted`; `>` → close; else → `attributeValueUnquoted` | `attributeValueStart` |
        /// | `attributeValueQuoted` | attribute value (double-quoted), (single-quoted) | the quote → `afterAttributeValueQuoted` | `quotedValue` |
        /// | `attributeValueUnquoted` | attribute value (unquoted) | ws → `beforeAttributeName`; `>` → close; else → stay | `unquotedValue` |
        /// | `afterAttributeValueQuoted` | after attribute value (quoted) | ws → `beforeAttributeName`; `/` → `selfClosingStartTag`; `>` → close; else → `attributeName` (reconsumed in before attribute name) | `tag` |
        /// | `selfClosingStartTag` | self-closing start tag | `>` → close; else reconsumed in before attribute name | `tag` |
        /// | `bogusComment` | bogus comment; every DOCTYPE state | `>` → `data` | `comment` |
        /// | `markupDeclarationOpen` | markup declaration open, after `<!` | `-` → `commentOpenDash`; `[` → `cdataOpen`; `>` → `data`; else → `bogusComment` | `comment` |
        /// | `commentOpenDash` | markup declaration open, after `<!-` | `-` → `commentStart`; `>` → `data`; else → `bogusComment` | `comment` |
        /// | `cdataOpen` | markup declaration open, inside `[CDATA[` (case-sensitive) | the next scalar of `[CDATA[` → advance; its final `[` → **fork** `cdataSection` and `bogusComment`; `>` → `data`; else → `bogusComment` | `comment` |
        /// | `cdataSection` | CDATA section | `]` → `cdataSectionBracket` | `comment` |
        /// | `cdataSectionBracket` | CDATA section bracket | `]` → `cdataSectionEnd`; else → `cdataSection` | `comment` |
        /// | `cdataSectionEnd` | CDATA section end | `>` → `data`; `]` → stay (`]]]>` closes); else → `cdataSection` | `comment` |
        /// | `commentStart` | comment start | `-` → `commentStartDash`; `>` → `data` (`<!-->`); else → `comment` | `comment` |
        /// | `commentStartDash` | comment start dash | `-` → `commentEnd`; `>` → `data` (`<!--->`); else → `comment` | `comment` |
        /// | `comment` | comment; comment less-than sign, bang, bang dash, bang dash dash | `-` → `commentEndDash` | `comment` |
        /// | `commentEndDash` | comment end dash | `-` → `commentEnd`; else → `comment` | `comment` |
        /// | `commentEnd` | comment end | `>` → `data`; `!` → `commentEndBang`; `-` → stay; else → `comment` | `comment` |
        /// | `commentEndBang` | comment end bang | `-` → `commentEndDash`; `>` → `data` (`--!>`); else → `comment` | `comment` |
        /// | `rawText` | RCDATA, RAWTEXT, PLAINTEXT, and their less-than sign, end tag open and end tag name states | `</name` + ws / `/` / `>` → the end tag's `beforeAttributeName` / `selfClosingStartTag` / close; a mismatch drops `matched` to 0, or to 1 if it is `<` | `rawText` while `matched == 0`, else `elementName` |
        /// | `script` | script data, script data less-than sign, end tag open, end tag name, escape start, escape start dash | `</script` + ws / `/` / `>` → as for `rawText`; `<!--` → `scriptUnmodelled`; a mismatch drops both counters to 0, or to 1 if it is `<` | `script` |
        /// | `scriptUnmodelled` | script data escaped … script data double escape end — **not modelled** | nothing: it never exits | `script` |
        /// | `unknown` | none — the poison a non-neutral loop leaves | nothing | `ambiguous` |
        ///
        /// Collapses, each exact for this scanner's purpose: the DOCTYPE states
        /// all end at `>` and nowhere else, so they are `bogusComment`; the
        /// comment less-than-sign states reconsume into `comment`,
        /// `commentEndDash` or `commentEnd` exactly where `comment` already
        /// leads; character references return to the state that entered them;
        /// PLAINTEXT never ends in a browser, and the early exit modelled here
        /// is safe because nothing after it can be read as markup there. EOF is
        /// not modelled: the end of a sibling list is not the end of a page.
        enum Scan: Equatable {
            case data
            case tagOpen
            case endTagOpen
            case tagName
            case beforeAttributeName
            case attributeName
            case afterAttributeName
            case beforeAttributeValue
            case attributeValueQuoted(Unicode.Scalar)
            case attributeValueUnquoted
            case afterAttributeValueQuoted
            case selfClosingStartTag
            case bogusComment
            case markupDeclarationOpen
            case commentOpenDash
            /// `matched` counts the scalars of `[CDATA[` consumed so far.
            case cdataOpen(matched: Int)
            case cdataSection
            case cdataSectionBracket
            case cdataSectionEnd
            case commentStart
            case commentStartDash
            case comment
            case commentEndDash
            case commentEnd
            case commentEndBang
            /// `matched` counts the scalars of `closer` (`</title`) consumed,
            /// from the `<`.
            case rawText(closer: String, matched: Int)
            /// `closerMatched` counts the scalars of `</script` consumed,
            /// `commentMatched` those of `<!--`; both count the shared `<`.
            case script(closerMatched: Int, commentMatched: Int)
            /// Script data after `<!--`. Consumes everything and never exits.
            case scriptUnmodelled
            /// Nowhere in particular: the state after a loop whose body moved
            /// the markup. Consumes everything and changes nothing.
            case unknown
        }

        /// What a single path wants codegen to do.
        enum Emission: Equatable {
            case plain
            case escaped
            case css
            case quoted
            case refuse(State)
            case unknown

            var isRefusal: Bool {
                if case .refuse = self { return true }
                return false
            }
        }

        private var scan: Scan = .data
        /// The name of the tag being read, lowercased, so `>` knows whether it
        /// opens a text element. Empty outside a tag.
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
            case .data:
                return .text
            case .tagOpen, .endTagOpen, .tagName:
                return .elementName
            case .beforeAttributeName, .attributeName, .afterAttributeName,
                .afterAttributeValueQuoted, .selfClosingStartTag:
                return .tag
            case .beforeAttributeValue:
                return .attributeValueStart
            case .attributeValueQuoted(let quote):
                return .quotedValue(quote: Character(quote))
            case .attributeValueUnquoted:
                return .unquotedValue
            case .bogusComment, .markupDeclarationOpen, .commentOpenDash, .cdataOpen,
                .cdataSection, .cdataSectionBracket, .cdataSectionEnd, .commentStart,
                .commentStartDash, .comment, .commentEndDash, .commentEnd, .commentEndBang:
                return .comment
            case .rawText(let closer, let matched):
                return matched == 0 ? .rawText(closer: closer) : .elementName
            case .script, .scriptUnmodelled:
                return .script
            case .unknown:
                return .ambiguous
            }
        }

        /// What this path wants in an HTML template, where the content of a
        /// text element is split by element (ADR 0021): `<style>` content is
        /// css; `<title>` and `<textarea>` content is escaped, as is a quoted
        /// attribute value, because trusted markup would end the region it
        /// sits in (ADR 0038); `<noscript>` content is plain, as before; and
        /// the content of the other RAWTEXT/PLAINTEXT elements is refused,
        /// because the browser reads it undecoded and it has no use for a
        /// value.
        var emission: Emission {
            if case .quotedValue = state { return .escaped }
            guard case .rawText(let closer) = state else { return uniformEmission }
            switch closer {
            case "</style":
                return .css
            case "</title", "</textarea":
                return .escaped
            case Path.noscriptCloser:
                return .plain
            default:
                // `</xmp`, `</iframe`, `</noembed`, `</noframes`,
                // `</plaintext` — and any region added later, until it is
                // decided: refusing is the safe direction.
                return .refuse(state)
            }
        }

        /// What this path wants when every text element's content is plain —
        /// the emission before ADR 0021, kept for XML and RSS.
        var uniformEmission: Emission {
            switch state {
            case .text, .quotedValue, .rawText:
                return .plain
            case .attributeValueStart:
                return .quoted
            case .ambiguous:
                return .unknown
            case .comment, .script, .tag, .elementName, .unquotedValue:
                return .refuse(state)
            }
        }

        /// Consumes one scalar. Returns the second path when this scalar forks
        /// the tokenizer's future — the `>` of a text element's start tag, or
        /// the final `[` of `<![CDATA[`.
        mutating func consume(_ scalar: Unicode.Scalar) -> Path? {
            switch scan {
            case .data:
                if scalar == "<" { scan = .tagOpen }
            case .tagOpen:
                if scalar == "!" {
                    scan = .markupDeclarationOpen
                } else if scalar == "/" {
                    scan = .endTagOpen
                } else if Path.isASCIIAlpha(scalar) {
                    beginTag(scalar, closing: false)
                } else if scalar == "?" {
                    scan = .bogusComment
                } else if scalar != "<" {
                    scan = .data
                }
            case .endTagOpen:
                if Path.isASCIIAlpha(scalar) {
                    beginTag(scalar, closing: true)
                } else {
                    scan = scalar == ">" ? .data : .bogusComment
                }
            case .tagName:
                if Path.isWhitespace(scalar) {
                    scan = .beforeAttributeName
                } else if scalar == "/" {
                    scan = .selfClosingStartTag
                } else if scalar == ">" {
                    return closeTag()
                } else {
                    tagName.unicodeScalars.append(Path.lowercased(scalar))
                }
            case .beforeAttributeName:
                if scalar == "/" {
                    scan = .selfClosingStartTag
                } else if scalar == ">" {
                    return closeTag()
                } else if !Path.isWhitespace(scalar) {
                    // Including `=`: an attribute whose name starts with it.
                    scan = .attributeName
                }
            case .attributeName:
                if Path.isWhitespace(scalar) {
                    scan = .afterAttributeName
                } else if scalar == "/" {
                    scan = .selfClosingStartTag
                } else if scalar == ">" {
                    return closeTag()
                } else if scalar == "=" {
                    scan = .beforeAttributeValue
                }
            case .afterAttributeName:
                if scalar == "/" {
                    scan = .selfClosingStartTag
                } else if scalar == "=" {
                    scan = .beforeAttributeValue
                } else if scalar == ">" {
                    return closeTag()
                } else if !Path.isWhitespace(scalar) {
                    scan = .attributeName
                }
            case .beforeAttributeValue:
                if scalar == "\"" || scalar == "'" {
                    scan = .attributeValueQuoted(scalar)
                } else if scalar == ">" {
                    return closeTag()
                } else if !Path.isWhitespace(scalar) {
                    scan = .attributeValueUnquoted
                }
            case .attributeValueQuoted(let quote):
                if scalar == quote { scan = .afterAttributeValueQuoted }
            case .attributeValueUnquoted:
                if Path.isWhitespace(scalar) {
                    scan = .beforeAttributeName
                } else if scalar == ">" {
                    return closeTag()
                }
            case .afterAttributeValueQuoted:
                if Path.isWhitespace(scalar) {
                    scan = .beforeAttributeName
                } else if scalar == "/" {
                    scan = .selfClosingStartTag
                } else if scalar == ">" {
                    return closeTag()
                } else {
                    // Missing whitespace between attributes: reconsumed in
                    // before attribute name, where it starts a name.
                    scan = .attributeName
                }
            case .selfClosingStartTag:
                if scalar == ">" {
                    return closeTag()
                } else if Path.isWhitespace(scalar) {
                    scan = .beforeAttributeName
                } else if scalar != "/" {
                    // Reconsumed in before attribute name: `/` comes straight
                    // back here, anything else starts a name.
                    scan = .attributeName
                }
            case .bogusComment:
                if scalar == ">" { scan = .data }
            case .markupDeclarationOpen:
                if scalar == "-" {
                    scan = .commentOpenDash
                } else if scalar == "[" {
                    scan = .cdataOpen(matched: 1)
                } else {
                    // A DOCTYPE and an incorrectly opened comment both run to
                    // the next `>`.
                    scan = scalar == ">" ? .data : .bogusComment
                }
            case .commentOpenDash:
                if scalar == "-" {
                    scan = .commentStart
                } else {
                    scan = scalar == ">" ? .data : .bogusComment
                }
            case .cdataOpen(let matched):
                return consumeCDATAOpen(scalar, matched: matched)
            case .cdataSection:
                if scalar == "]" { scan = .cdataSectionBracket }
            case .cdataSectionBracket:
                scan = scalar == "]" ? .cdataSectionEnd : .cdataSection
            case .cdataSectionEnd:
                if scalar == ">" {
                    scan = .data
                } else if scalar != "]" {
                    scan = .cdataSection
                }
            case .commentStart:
                if scalar == "-" {
                    scan = .commentStartDash
                } else {
                    scan = scalar == ">" ? .data : .comment
                }
            case .commentStartDash:
                if scalar == "-" {
                    scan = .commentEnd
                } else {
                    scan = scalar == ">" ? .data : .comment
                }
            case .comment:
                if scalar == "-" { scan = .commentEndDash }
            case .commentEndDash:
                scan = scalar == "-" ? .commentEnd : .comment
            case .commentEnd:
                if scalar == ">" {
                    scan = .data
                } else if scalar == "!" {
                    scan = .commentEndBang
                } else if scalar != "-" {
                    scan = .comment
                }
            case .commentEndBang:
                if scalar == "-" {
                    scan = .commentEndDash
                } else {
                    scan = scalar == ">" ? .data : .comment
                }
            case .rawText(let closer, let matched):
                return consumeRawText(scalar, closer: closer, matched: matched)
            case .script(let closerMatched, let commentMatched):
                return consumeScript(
                    scalar,
                    closerMatched: closerMatched,
                    commentMatched: commentMatched
                )
            case .scriptUnmodelled, .unknown:
                // Nothing such a path reads can tell it where it is.
                break
            }
            return nil
        }

        private mutating func beginTag(_ first: Unicode.Scalar, closing: Bool) {
            tagName = String(Character(Path.lowercased(first)))
            isClosingTag = closing
            scan = .tagName
        }

        /// `>` ends a tag. An *opening* tag whose name is a text element's
        /// forks: this path enters the element's region, and the returned
        /// path stays in data, because whether the tokenizer switches is the
        /// tree builder's decision (HTML content: yes; inline SVG or MathML:
        /// no; `<noscript>`: only with scripting on). Everything else lands
        /// back in data.
        ///
        /// The tag fields are cleared here, not left behind: two paths back in
        /// element text after `<p>x</p>` and after `<div>y</div>` behave
        /// identically from here on and must compare equal, or every arm of
        /// every directive would look like a disagreement.
        private mutating func closeTag() -> Path? {
            let region = isClosingTag ? nil : Path.region(openedBy: tagName)
            scan = .data
            tagName = ""
            isClosingTag = false
            guard let region else { return nil }
            let data = self
            scan = region
            return data
        }

        /// The tokenizer state a start tag's element switches to in HTML
        /// content, if any (HTML §13.2.6.4).
        private static func region(openedBy name: String) -> Scan? {
            switch name {
            case "script":
                return .script(closerMatched: 0, commentMatched: 0)
            case "title", "textarea", "style", "xmp", "iframe", "noembed", "noframes", "noscript",
                "plaintext":
                return .rawText(closer: "</\(name)", matched: 0)
            default:
                return nil
            }
        }

        /// After `<![`: the rest of `[CDATA[`, case-sensitively. The final `[`
        /// forks, because a CDATA section exists only in foreign content and
        /// the same text is a bogus comment everywhere else.
        private mutating func consumeCDATAOpen(_ scalar: Unicode.Scalar, matched: Int) -> Path? {
            let opener = Array("[CDATA[".unicodeScalars)
            guard scalar == opener[matched] else {
                scan = scalar == ">" ? .data : .bogusComment
                return nil
            }
            guard matched + 1 == opener.count else {
                scan = .cdataOpen(matched: matched + 1)
                return nil
            }
            var bogus = self
            bogus.scan = .bogusComment
            scan = .cdataSection
            return bogus
        }

        /// Inside an RCDATA/RAWTEXT/PLAINTEXT element, the only thing that
        /// matters is its *appropriate end tag*: the closer, matched ASCII
        /// case-insensitively one scalar at a time — across text runs, so
        /// `</tit{ y }le>` is seen — and then whitespace, `/` or `>`.
        /// `</titles>` closes nothing.
        private mutating func consumeRawText(
            _ scalar: Unicode.Scalar,
            closer: String,
            matched: Int
        ) -> Path? {
            let scalars = Array(closer.unicodeScalars)
            if matched == scalars.count, let exit = exitRegion(on: scalar, closer: closer) {
                return exit
            }
            if matched < scalars.count, Path.matches(scalar, scalars[matched]) {
                scan = .rawText(closer: closer, matched: matched + 1)
                return nil
            }
            // A mismatch returns to the text, where the scalar that broke the
            // match may open the closer itself (`<</title`).
            scan = .rawText(closer: closer, matched: scalar == "<" ? 1 : 0)
            return nil
        }

        /// Script data, the one text element whose content holds more than an
        /// end tag: `</script` + a delimiter ends it, and `<!--` enters the
        /// escaped states, which are not modelled — the path becomes
        /// `scriptUnmodelled` and never exits. The two matchers share the `<`,
        /// as the tokenizer's script data less-than sign state does.
        private mutating func consumeScript(
            _ scalar: Unicode.Scalar,
            closerMatched: Int,
            commentMatched: Int
        ) -> Path? {
            let closer = Array(Path.scriptCloser.unicodeScalars)
            let opener = Array("<!--".unicodeScalars)
            if closerMatched == closer.count,
                let exit = exitRegion(on: scalar, closer: Path.scriptCloser)
            {
                return exit
            }
            if closerMatched >= 1, closerMatched < closer.count,
                Path.matches(scalar, closer[closerMatched])
            {
                scan = .script(closerMatched: closerMatched + 1, commentMatched: 0)
                return nil
            }
            if commentMatched >= 1, scalar == opener[commentMatched] {
                scan =
                    commentMatched + 1 == opener.count
                    ? .scriptUnmodelled
                    : .script(closerMatched: 0, commentMatched: commentMatched + 1)
                return nil
            }
            let restarted = scalar == "<" ? 1 : 0
            scan = .script(closerMatched: restarted, commentMatched: restarted)
            return nil
        }

        private static let scriptCloser = "</script"

        /// `<noscript>`'s closer: its content is allowed beside `<style>`'s
        /// (ADR 0021) — css is right on both of its readings.
        static let noscriptCloser = "</noscript"

        /// The delimiter after a fully matched closer puts the path inside that
        /// end tag, exactly where a path in data that read the same end tag
        /// would be, so the two compare equal. The outer optional is `nil` when
        /// the scalar is not a delimiter; the inner one is the fork, which a
        /// closing tag never makes.
        private mutating func exitRegion(on scalar: Unicode.Scalar, closer: String) -> Path?? {
            let next: Scan
            if Path.isWhitespace(scalar) {
                next = .beforeAttributeName
            } else if scalar == "/" {
                next = .selfClosingStartTag
            } else if scalar == ">" {
                next = .data
            } else {
                return nil
            }
            tagName = String(closer.dropFirst(2))
            isClosingTag = true
            scan = next
            return .some(scalar == ">" ? closeTag() : nil)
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

        private static func isASCIIAlpha(_ scalar: Unicode.Scalar) -> Bool {
            (scalar >= "a" && scalar <= "z") || (scalar >= "A" && scalar <= "Z")
        }

        private static func isWhitespace(_ scalar: Unicode.Scalar) -> Bool {
            scalar == " " || scalar == "\t" || scalar == "\n" || scalar == "\r"
                || scalar == "\u{0C}"
        }
    }
}
