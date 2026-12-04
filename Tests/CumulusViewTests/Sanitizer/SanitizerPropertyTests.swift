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

    /// The input at `index` of the fixed sequence: 1 to 60 fragments.
    static func make(_ index: Int) -> String {
        var generator = SplitMix64(state: seed ^ UInt64(index) &* 0x9E37_79B9_7F4A_7C15)
        let length = Int.random(in: 1...60, using: &generator)
        var input = ""
        for _ in 0..<length {
            input += fragments.randomElement(using: &generator)!
        }
        return input
    }
}

/// The properties of ADR 0031 decision 4, over the corpus and generated input.
@Suite("HTMLSanitizer properties")
struct SanitizerPropertyTests {
    /// Each sanitizer with the embeds `CanonicalGrammarChecker` is told it had.
    static let sanitizers:
        [(name: String, sanitizer: HTMLSanitizer, checked: [CanonicalGrammarChecker.Embed])] = [
            ("plain", HTMLSanitizer(), []),
            (
                "youTube", HTMLSanitizer(embeds: [SanitizerFixtures.youTube]),
                [SanitizerFixtures.youTubeChecked]
            ),
            ("depth1", depthLimited(1), [SanitizerFixtures.youTubeChecked]),
            ("depth2", depthLimited(2), [SanitizerFixtures.youTubeChecked]),
        ]

    /// The YouTube sanitizer with nesting capped at `depth`, so flattening
    /// is common in short generated inputs.
    static func depthLimited(_ depth: Int) -> HTMLSanitizer {
        HTMLSanitizer(
            embeds: [SanitizerFixtures.youTube], maximumDepth: depth, maximumBytes: HTMLSanitizer.maximumBytes
        )
    }

    /// Coverage floors for `generated`, so a generator that stops reaching
    /// these branches fails rather than passing vacuously. Measured on
    /// 2026-12-04 with the seed and fragments above: 8,915 flattening runs
    /// out of 40,000 (each input under `depth1` and under `depth2`), and
    /// 4,558 of 20,000 outputs of the YouTube sanitizer kept a heading `id`.
    /// The floors are about half of those, so adding a fragment does not
    /// trip them but losing a branch does.
    static let minimumDepthLimitHits = 4_000
    static let minimumKeptHeadingIDs = 2_000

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
        _ input: String, sanitizer: HTMLSanitizer, checked: [CanonicalGrammarChecker.Embed]
    ) -> [String] {
        var failures: [String] = []
        let output = sanitizer.sanitize(input).value
        let again = sanitizer.sanitize(output).value
        if Array(again.utf8) != Array(output.utf8) {
            failures.append("not a fixed point: \(output.debugDescription) -> \(again.debugDescription)")
        }
        let violations = CanonicalGrammarChecker.violations(in: output, embeds: checked)
        if !violations.isEmpty {
            failures.append("grammar: \(violations) in \(output.debugDescription)")
        }
        if let name = firstNameOutsideAllowlist(output) {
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
    /// tokenizer, run over any output, finds only allowlisted names").
    static func firstNameOutsideAllowlist(_ output: String) -> String? {
        var tokenizer = HTMLTokenizer(preprocessed: Array(output.utf8))
        while let token = tokenizer.next() {
            switch token {
            case .startTag(let name, let attributes, _):
                let rule = SanitizerAllowlist.rule(forElement: name)
                let isKept: Bool
                switch rule {
                case .keep, .iframe: isKept = true
                default: isKept = false
                }
                guard isKept else { return "element " + String(decoding: name, as: UTF8.self) }
                for attribute in attributes
                where SanitizerAllowlist.rule(forAttribute: attribute.name, on: name) == nil {
                    return "attribute " + String(decoding: attribute.name, as: UTF8.self)
                }
            case .endTag(let name):
                switch SanitizerAllowlist.rule(forElement: name) {
                case .keep(isVoid: false), .iframe: continue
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
            for (name, sanitizer, checked) in Self.sanitizers {
                let failures = Self.failures(input, sanitizer: sanitizer, checked: checked)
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

    @Test("properties hold over the corpus")
    func corpus() {
        #expect(!CorpusEntry.all.isEmpty)
        for entry in CorpusEntry.all {
            for (name, sanitizer, checked) in Self.sanitizers {
                let failures = Self.failures(entry.input, sanitizer: sanitizer, checked: checked)
                if !failures.isEmpty {
                    Issue.record("\(entry.id) (\(name)): \(failures.joined(separator: "\n"))")
                }
            }
        }
    }

    @Test("properties hold at a small byte limit, where truncation is common")
    func smallLimit() {
        let small = HTMLSanitizer(embeds: [SanitizerFixtures.youTube], maximumDepth: 8, maximumBytes: 64)
        var failed = 0
        for index in 0..<2_000 {
            let input = HostileInput.make(index)
            let output = small.sanitize(input).value
            var failures: [String] = []
            if output.utf8.count > 64 { failures.append("output of \(output.utf8.count) bytes") }
            if Array(small.sanitize(output).value.utf8) != Array(output.utf8) {
                failures.append("not a fixed point")
            }
            if !small.removals(in: output).isEmpty { failures.append("removals in output") }
            if !CanonicalGrammarChecker.violations(in: output, embeds: [SanitizerFixtures.youTubeChecked])
                .isEmpty
            {
                failures.append("grammar")
            }
            guard !failures.isEmpty else { continue }
            failed += 1
            Issue.record(
                "index \(index) input \(input.debugDescription) output \(output.debugDescription): \(failures)"
            )
            if failed >= 10 { break }
        }
    }

    /// Review-time only: with `CUMULUS_SANITIZER_ORACLE_OUT` set, writes every
    /// corpus and generated input with its output as JSON lines for
    /// `tools/review/sanitizer-oracle/oracle.py`. Does nothing otherwise.
    @Test("writes the oracle's input when asked")
    func oracleDump() throws {
        guard let directory = ProcessInfo.processInfo.environment["CUMULUS_SANITIZER_ORACLE_OUT"] else {
            return
        }
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let post = HTMLSanitizer(embeds: [SanitizerFixtures.youTube])
        var lines: [String] = []
        let inputs = CorpusEntry.all.map(\.input) + (0..<HostileInput.count).map(HostileInput.make)
        for input in inputs {
            let line: [String: String] = ["input": input, "output": post.sanitize(input).value]
            let data = try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys])
            lines.append(String(decoding: data, as: UTF8.self))
        }
        try (lines.joined(separator: "\n") + "\n").write(
            toFile: directory + "/sanitizer.jsonl", atomically: true, encoding: .utf8)
    }
}
