import Foundation
import Testing

@testable import CumulusView

/// A seeded SplitMix64, so a failure names a reproducible input
/// (`tools/review/html5-oracle/Probes.swift` is the precedent). No
/// property-testing dependency.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Hostile inputs built from fragments that reach every tokenizer state and
/// every allowlist branch.
enum HostileInput {
    static let seed: UInt64 = 0x16_5A41_7153
    static let count = 20_000

    static let fragments: [String] = [
        "<", ">", "\"", "'", "`", "=", "/", "&", ";", "#", "!", "-", "]", "?", " ", "\t", "\r", "\n",
        "\r\n", "\u{0C}", "\u{0}", "\u{1}", "\u{A0}", "\u{338}", "\u{301}", "\u{2028}", "x", "é", "😀",
        // kept, dropped and unknown elements, in mixed case
        "a", "A", "p", "P", "div", "DiV", "br", "img", "IMG", "h2", "h3", "pre", "code", "figure",
        "figcaption", "blockquote", "ul", "li", "strong", "time", "del", "iframe", "IFRAME", "script",
        "ScRiPt", "style", "svg", "math", "mtext", "mglyph", "template", "noscript", "textarea", "title",
        "xmp", "plaintext", "select", "option", "object", "embed", "table", "td", "form", "u", "s",
        "turbo-frame",
        // attributes
        " href=", " src=", " cite=", " class=", " title=", " lang=", " id=", " alt=", " width=",
        " height=", " loading=", " datetime=", " allow=", " allowfullscreen", " frameborder=", " style=",
        " onclick=", " onerror=", " name=", " target=", " data-turbo-method=", " data-controller=",
        " srcset=", " xlink:href=",
        // values, schemes and references
        "\"javascript:alert(1)\"", "javascript:", "JaVaScRiPt:", "java\tscript:", "data:", "http:",
        "https://www.youtube.com/embed/", "abc_-9", "mailto:", "/path", "#frag", "//host", "lazy",
        "getting-started", "delete", "&amp;", "&lt;", "&gt;", "&quot;", "&nbsp;", "&colon;", "&Tab;",
        "&NewLine;", "&#58;", "&#x3a", "&#0;", "&#13;", "&#x110000;", "&notit;", "&copy=", "&#",
        // markup openers and closers
        "<!--", "-->", "--!>", "<!-->", "<![CDATA[", "]]>", "<!DOCTYPE html>", "<?", "</", "/>",
        "<a href=", "<img src=", "<iframe src=\"https://www.youtube.com/embed/abc\">", "</iframe>",
        "</script>", "</style>", "</svg>", "</p>", "</div>",
        // whole tags, so nesting and kept ids are reached (PR #237 review, R3)
        "<div>", "<p>", "<blockquote>", "</blockquote>", "<h2 id=\"getting-started\">",
        "<h3 id=\"step-2\">", "<h2 id=\"Getting Started\">", "<h4 id=\"a--b\">", "</h2>", "</h3>",
        // schemes with no literal colon
        "javascript&colon;", "java&#x09;script&colon;",
    ]

    /// `fragments` plus the comment preset's own (ADR 0065): `rel` and
    /// `target` with the fixed values and others, the fixed link prefix, and
    /// a heading it keeps. `fragments` is not edited, so the sequences the
    /// rich-text floors were measured on do not move.
    static let commentFragments: [String] =
        fragments + [
            " rel=", " target=", "\"nofollow noopener\"", "\"NoFollow NoOpener\"", "_blank", "\"_self\"",
            "<a rel=\"nofollow noopener\" target=\"_blank\">", "</a>", "<h1>", "</h1>", "<a href=\"/x\">",
        ]

    /// `fragments` plus ADR 0075's attachment element, its attributes and
    /// values, whole start and end tags, and table tags. `fragments` is not
    /// edited, so the sequences the other floors were measured on do not
    /// move.
    static let attachmentFragments: [String] =
        fragments + [
            "action-text-attachment", " sgid=", "\"blob:abc\"", "\"x_post:6760a1f2c3d4e5f6a7b8c9d1\"",
            "\"BAh7--x\"", " content-type=", "\"image/png\"", "\"image/*\"", " url=", " content=",
            " caption=", " presentation=", "\"gallery\"", " filesize=", " colspan=", " rowspan=", "\"2\"",
            "<action-text-attachment sgid=\"blob:abc\" content-type=\"image/png\">",
            "<action-text-attachment url=\"https://e.com/a.png\" content-type=\"image/*\">",
            "<action-text-attachment sgid=\"x_post:6760a1f2c3d4e5f6a7b8c9d1\" content-type=\"text/html\" "
                + "content=\"&lt;script&gt;x&lt;/script&gt;\">",
            "</action-text-attachment>", "<div class=\"attachment-gallery\">", "<table>", "</table>", "<tr>",
            "<td>", "</td>", "<th colspan=\"2\">",
        ]

    /// The input at `index` of the fixed sequence: 1 to 60 fragments.
    static func make(_ index: Int) -> String {
        make(index, from: fragments)
    }

    /// The input at `index` of the fixed sequence drawn from `fragments`.
    static func make(_ index: Int, from fragments: [String]) -> String {
        var generator = SplitMix64(state: seed ^ UInt64(index) &* 0x9E37_79B9_7F4A_7C15)
        let length = Int.random(in: 1...60, using: &generator)
        var input = ""
        for _ in 0..<length {
            input += fragments.randomElement(using: &generator)!
        }
        return input
    }
}

/// The properties of ADR 0031 decision 4, over the corpus and generated input,
/// for the rich-text sanitizers and the comment preset (ADR 0065).
@Suite("HTMLSanitizer properties")
struct SanitizerPropertyTests {
    typealias Checked = (name: String, sanitizer: HTMLSanitizer, grammar: CanonicalGrammarChecker.Grammar)

    /// Each rich-text sanitizer with the grammar (and embeds)
    /// `CanonicalGrammarChecker` is told it had.
    static let richTextSanitizers: [Checked] = [
        ("plain", HTMLSanitizer(), .richText(embeds: [])),
        (
            "youTube", HTMLSanitizer(embeds: [SanitizerFixtures.youTube]),
            .richText(embeds: [SanitizerFixtures.youTubeChecked])
        ),
        ("depth1", depthLimited(1), .richText(embeds: [SanitizerFixtures.youTubeChecked])),
        ("depth2", depthLimited(2), .richText(embeds: [SanitizerFixtures.youTubeChecked])),
    ]

    /// The comment preset (ADR 0065), unlimited and with nesting capped.
    static let commentSanitizers: [Checked] = [
        ("comment", HTMLSanitizer.comment, .comment),
        ("commentDepth1", commentDepthLimited(1), .comment),
        ("commentDepth2", commentDepthLimited(2), .comment),
    ]

    /// ADR 0075: `SanitizerFixtures.post` (the YouTube embed and four
    /// attachment kinds), unlimited and with nesting capped.
    static let attachmentSanitizers: [Checked] = [
        ("post", SanitizerFixtures.post, SanitizerFixtures.postGrammar),
        ("postDepth1", attachmentDepthLimited(1), SanitizerFixtures.postGrammar),
        ("postDepth2", attachmentDepthLimited(2), SanitizerFixtures.postGrammar),
    ]

    static let sanitizers: [Checked] = richTextSanitizers + commentSanitizers + attachmentSanitizers

    /// `SanitizerFixtures.post` with nesting capped at `depth`.
    static func attachmentDepthLimited(_ depth: Int, maximumBytes: Int = HTMLSanitizer.maximumBytes)
        -> HTMLSanitizer
    {
        HTMLSanitizer(
            embeds: [SanitizerFixtures.youTube], attachments: SanitizerFixtures.post.attachments,
            maximumDepth: depth, maximumBytes: maximumBytes)
    }

    /// The YouTube sanitizer with nesting capped at `depth`, so flattening
    /// is common in short generated inputs.
    static func depthLimited(_ depth: Int) -> HTMLSanitizer {
        HTMLSanitizer(
            embeds: [SanitizerFixtures.youTube], maximumDepth: depth, maximumBytes: HTMLSanitizer.maximumBytes
        )
    }

    /// The comment preset with nesting capped at `depth`.
    static func commentDepthLimited(_ depth: Int) -> HTMLSanitizer {
        HTMLSanitizer(
            policy: .comment, embeds: [], maximumDepth: depth, maximumBytes: HTMLSanitizer.maximumBytes)
    }

    /// Coverage floors for `generated`, so a generator that stops reaching
    /// these branches fails rather than passing vacuously. Measured on
    /// 2026-12-04 with the seed and fragments above: 8,915 flattening runs
    /// out of 40,000 (each input under `depth1` and under `depth2`), and
    /// 4,558 of 20,000 outputs of the YouTube sanitizer kept a heading `id`.
    /// Re-measured on 2026-12-16 after ADR 0075 kept tables: 8,919
    /// flattening runs (the `table`/`td` fragments now open elements) and
    /// 4,558 heading ids.
    /// The floors are about half of those, so adding a fragment does not
    /// trip them but losing a branch does.
    static let minimumDepthLimitHits = 4_000
    static let minimumKeptHeadingIDs = 2_000

    /// Coverage floor for `generatedComment`: outputs of `.comment` holding
    /// the fixed link pair, over both sequences (40,000 inputs). Measured on
    /// 2026-12-15 with the seed, `fragments` and `commentFragments` above:
    /// 7,953 of 40,000. The floor is about half of that.
    static let minimumCommentLinks = 4_000

    /// Coverage floor for `generatedAttachments`: outputs of
    /// `SanitizerFixtures.post` holding a kept attachment element, over both
    /// sequences (40,000 inputs). Measured on 2026-12-16 with the seed,
    /// `fragments` and `attachmentFragments` above: 5,740 of 40,000. The
    /// floor is about half of that.
    static let minimumKeptAttachments = 2_800

    /// The number of `.element` removals: flattening at the depth limit is
    /// the only thing that makes a depth-limited sanitizer report more of
    /// them than the unlimited one.
    static func elementRemovals(_ sanitizer: HTMLSanitizer, _ input: String) -> Int {
        sanitizer.removals(in: input).filter {
            if case .element = $0.kind { return true }
            return false
        }.count
    }

    /// Whether `output` has an `id` attribute. Values escape `"`, so ` id="`
    /// can only be an attribute, and only `h2`–`h4` keep `id`.
    static func keepsHeadingID(_ output: String) -> Bool {
        let bytes = Array(output.utf8)
        let needle = Array(" id=\"".utf8)
        return bytes.indices.contains { bytes[$0...].starts(with: needle) }
    }

    /// Every property for one input. Returns a description of each failure.
    static func failures(
        _ input: String, sanitizer: HTMLSanitizer, grammar: CanonicalGrammarChecker.Grammar
    ) -> [String] {
        var failures: [String] = []
        let output = sanitizer.sanitize(input).value
        let again = sanitizer.sanitize(output).value
        if Array(again.utf8) != Array(output.utf8) {
            failures.append("not a fixed point: \(output.debugDescription) -> \(again.debugDescription)")
        }
        let violations = CanonicalGrammarChecker.violations(in: output, grammar: grammar)
        if !violations.isEmpty {
            failures.append("grammar: \(violations) in \(output.debugDescription)")
        }
        if let name = firstNameOutsideAllowlist(
            output, policy: sanitizer.policy, hasAttachments: !sanitizer.attachments.isEmpty)
        {
            failures.append("tokenizer found \(name) in \(output.debugDescription)")
        }
        let removals = sanitizer.removals(in: output)
        if !removals.isEmpty {
            failures.append("removals in output: \(removals)")
        }
        if output.utf8.count > HTMLSanitizer.maximumBytes {
            failures.append("output of \(output.utf8.count) bytes")
        }
        return failures
    }

    /// Runs the sanitizer's own tokenizer over `output` (ADR 0031: "the
    /// tokenizer, run over any output, finds only allowlisted names"). The
    /// attachment element counts as allowlisted only for a sanitizer with
    /// attachment kinds (ADR 0075).
    static func firstNameOutsideAllowlist(
        _ output: String, policy: SanitizerPolicy, hasAttachments: Bool = false
    )
        -> String?
    {
        var tokenizer = HTMLTokenizer(preprocessed: Array(output.utf8))
        while let token = tokenizer.next() {
            switch token {
            case .startTag(let name, let attributes, _):
                let rule = SanitizerAllowlist.rule(forElement: name, policy: policy)
                let isKept: Bool
                switch rule {
                case .keep, .iframe: isKept = true
                case .attachment: isKept = hasAttachments
                default: isKept = false
                }
                guard isKept else { return "element " + String(decoding: name, as: UTF8.self) }
                for attribute in attributes
                where SanitizerAllowlist.rule(forAttribute: attribute.name, on: name, policy: policy) == nil {
                    return "attribute " + String(decoding: attribute.name, as: UTF8.self)
                }
            case .endTag(let name):
                switch SanitizerAllowlist.rule(forElement: name, policy: policy) {
                case .keep(isVoid: false), .iframe: continue
                case .attachment where hasAttachments: continue
                default: return "end tag " + String(decoding: name, as: UTF8.self)
                }
            case .comment:
                return "a comment"
            case .unterminatedTag(let name):
                return "unterminated tag " + String(decoding: name, as: UTF8.self)
            case .text:
                continue
            }
        }
        return nil
    }

    @Test("the generator is deterministic")
    func deterministic() {
        #expect(Array(HostileInput.make(7).utf8) == Array(HostileInput.make(7).utf8))
        #expect(HostileInput.make(7) != HostileInput.make(8))
    }

    @Test("properties hold over 20,000 generated inputs, reaching the depth limit and kept ids")
    func generated() {
        var failed = 0
        var depthLimitHits = 0
        var keptHeadingIDs = 0
        let unlimited = HTMLSanitizer(embeds: [SanitizerFixtures.youTube])
        for index in 0..<HostileInput.count {
            let input = HostileInput.make(index)
            let unlimitedElementRemovals = Self.elementRemovals(unlimited, input)
            for depth in [1, 2]
            where Self.elementRemovals(Self.depthLimited(depth), input) > unlimitedElementRemovals {
                depthLimitHits += 1
            }
            if Self.keepsHeadingID(unlimited.sanitize(input).value) { keptHeadingIDs += 1 }
            for (name, sanitizer, grammar) in Self.richTextSanitizers {
                let failures = Self.failures(input, sanitizer: sanitizer, grammar: grammar)
                guard !failures.isEmpty else { continue }
                failed += 1
                Issue.record(
                    """
                    seed \(HostileInput.seed) index \(index) sanitizer \(name)
                    input: \(input.debugDescription)
                    \(failures.joined(separator: "\n"))
                    """)
            }
            if failed >= 10 { break }
        }
        #expect(
            depthLimitHits >= Self.minimumDepthLimitHits,
            "the depth limit was reached \(depthLimitHits) times")
        #expect(
            keptHeadingIDs >= Self.minimumKeptHeadingIDs, "a heading id was kept \(keptHeadingIDs) times")
    }

    @Test("the comment preset's properties hold over 40,000 generated inputs, reaching its link pair")
    func generatedComment() {
        var failed = 0
        var commentLinks = 0
        let pair = Array(" rel=\"nofollow noopener\" target=\"_blank\"".utf8)
        outer: for fragments in [HostileInput.fragments, HostileInput.commentFragments] {
            for index in 0..<HostileInput.count {
                let input = HostileInput.make(index, from: fragments)
                let output = Array(HTMLSanitizer.comment.sanitize(input).value.utf8)
                if output.indices.contains(where: { output[$0...].starts(with: pair) }) { commentLinks += 1 }
                for (name, sanitizer, grammar) in Self.commentSanitizers {
                    let failures = Self.failures(input, sanitizer: sanitizer, grammar: grammar)
                    guard !failures.isEmpty else { continue }
                    failed += 1
                    Issue.record(
                        """
                        seed \(HostileInput.seed) index \(index) sanitizer \(name)
                        input: \(input.debugDescription)
                        \(failures.joined(separator: "\n"))
                        """)
                }
                if failed >= 10 { break outer }
            }
        }
        #expect(
            commentLinks >= Self.minimumCommentLinks,
            "the comment link pair was written \(commentLinks) times")
    }

    @Test("properties hold over 40,000 generated inputs under the attachment sanitizers, keeping attachments")
    func generatedAttachments() {
        var failed = 0
        var keptAttachments = 0
        let element = Array("<action-text-attachment".utf8)
        outer: for fragments in [HostileInput.fragments, HostileInput.attachmentFragments] {
            for index in 0..<HostileInput.count {
                let input = HostileInput.make(index, from: fragments)
                let output = Array(SanitizerFixtures.post.sanitize(input).value.utf8)
                if output.indices.contains(where: { output[$0...].starts(with: element) }) {
                    keptAttachments += 1
                }
                for (name, sanitizer, grammar) in Self.attachmentSanitizers {
                    let failures = Self.failures(input, sanitizer: sanitizer, grammar: grammar)
                    guard !failures.isEmpty else { continue }
                    failed += 1
                    Issue.record(
                        """
                        seed \(HostileInput.seed) index \(index) sanitizer \(name)
                        input: \(input.debugDescription)
                        \(failures.joined(separator: "\n"))
                        """)
                }
                if failed >= 10 { break outer }
            }
        }
        #expect(
            keptAttachments >= Self.minimumKeptAttachments,
            "an attachment element was kept \(keptAttachments) times")
    }

    @Test("properties hold over the corpus")
    func corpus() {
        #expect(!CorpusEntry.all.isEmpty)
        #expect(!CorpusEntry.comment.isEmpty)
        #expect(!CorpusEntry.attachments.isEmpty)
        for entry in CorpusEntry.all + CorpusEntry.comment + CorpusEntry.attachments {
            for (name, sanitizer, grammar) in Self.sanitizers {
                let failures = Self.failures(entry.input, sanitizer: sanitizer, grammar: grammar)
                if !failures.isEmpty {
                    Issue.record("\(entry.id) (\(name)): \(failures.joined(separator: "\n"))")
                }
            }
        }
    }

    @Test("properties hold at a small byte limit, where truncation is common")
    func smallLimit() {
        // Each sanitizer with its grammar and the fragments it is fed.
        let small: [(Checked, fragments: [String])] = [
            (
                (
                    "youTube",
                    HTMLSanitizer(embeds: [SanitizerFixtures.youTube], maximumDepth: 8, maximumBytes: 64),
                    .richText(embeds: [SanitizerFixtures.youTubeChecked])
                ),
                HostileInput.fragments
            ),
            (
                (
                    "comment", HTMLSanitizer(policy: .comment, embeds: [], maximumDepth: 8, maximumBytes: 64),
                    .comment
                ),
                HostileInput.commentFragments
            ),
            (
                ("post", Self.attachmentDepthLimited(8, maximumBytes: 64), SanitizerFixtures.postGrammar),
                HostileInput.attachmentFragments
            ),
        ]
        for ((name, sanitizer, grammar), fragments) in small {
            var failed = 0
            for index in 0..<2_000 {
                let input = HostileInput.make(index, from: fragments)
                let output = sanitizer.sanitize(input).value
                var failures: [String] = []
                if output.utf8.count > 64 { failures.append("output of \(output.utf8.count) bytes") }
                if Array(sanitizer.sanitize(output).value.utf8) != Array(output.utf8) {
                    failures.append("not a fixed point")
                }
                if !sanitizer.removals(in: output).isEmpty { failures.append("removals in output") }
                if !CanonicalGrammarChecker.violations(in: output, grammar: grammar).isEmpty {
                    failures.append("grammar")
                }
                guard !failures.isEmpty else { continue }
                failed += 1
                Issue.record(
                    """
                    \(name) index \(index) input \(input.debugDescription)
                    output \(output.debugDescription): \(failures)
                    """)
                if failed >= 10 { break }
            }
        }
    }

    /// Review-time only: with `CUMULUS_SANITIZER_ORACLE_OUT` set, writes three
    /// files of JSON lines for `tools/review/sanitizer-oracle/oracle.py`:
    /// `sanitizer.jsonl` (the rich-text preset over every corpus and generated
    /// input), `sanitizer-comment.jsonl` (`HTMLSanitizer.comment` over the
    /// comment corpus, the main corpus and both generated sequences) and
    /// `sanitizer-attachments.jsonl` (`SanitizerFixtures.post` over the
    /// attachment corpus, the main corpus and the plain and attachment
    /// generated sequences). Does nothing otherwise.
    @Test("writes the oracle's input when asked")
    func oracleDump() throws {
        guard let directory = ProcessInfo.processInfo.environment["CUMULUS_SANITIZER_ORACLE_OUT"] else {
            return
        }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let post = HTMLSanitizer(embeds: [SanitizerFixtures.youTube])
        try Self.writeOracleLines(
            CorpusEntry.all.map(\.input) + (0..<HostileInput.count).map(HostileInput.make),
            sanitizer: post, to: directory + "/sanitizer.jsonl")
        try Self.writeOracleLines(
            CorpusEntry.comment.map(\.input) + CorpusEntry.all.map(\.input)
                + (0..<HostileInput.count).map(HostileInput.make)
                + (0..<HostileInput.count).map { HostileInput.make($0, from: HostileInput.commentFragments) },
            sanitizer: HTMLSanitizer.comment, to: directory + "/sanitizer-comment.jsonl")
        try Self.writeOracleLines(
            CorpusEntry.attachments.map(\.input) + CorpusEntry.all.map(\.input)
                + (0..<HostileInput.count).map(HostileInput.make)
                + (0..<HostileInput.count).map {
                    HostileInput.make($0, from: HostileInput.attachmentFragments)
                },
            sanitizer: SanitizerFixtures.post, to: directory + "/sanitizer-attachments.jsonl")
    }

    private static func writeOracleLines(_ inputs: [String], sanitizer: HTMLSanitizer, to path: String) throws
    {
        var lines: [String] = []
        for input in inputs {
            let line: [String: String] = ["input": input, "output": sanitizer.sanitize(input).value]
            let data = try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])
            lines.append(String(decoding: data, as: UTF8.self))
        }
        try (lines.joined(separator: "\n") + "\n").write(toFile: path, atomically: true, encoding: .utf8)
    }
}
