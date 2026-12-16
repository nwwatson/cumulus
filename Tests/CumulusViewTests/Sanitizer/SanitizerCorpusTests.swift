import CumulusView
import Foundation
import Testing

/// One adversarial payload from `Fixtures/corpus/*.jsonl`.
struct CorpusEntry: Decodable, Sendable, CustomTestStringConvertible {
    let id: String
    let source: String
    let reference: String
    let input: String
    let expected: String

    var testDescription: String { id }

    /// The corpus files and how many entries each must hold. Pinned, so a
    /// path that resolves nothing fails instead of running zero cases. Bump a
    /// count when you append a payload.
    static let expectedCounts: [(file: String, count: Int)] = [
        ("owasp", 248), ("portswigger", 189), ("mxss", 98), ("entities", 33), ("hotwire", 19),
        ("regressions", 37),
    ]

    static func load(_ file: String) throws -> [CorpusEntry] {
        let text = try SanitizerFixtures.text("corpus/\(file).jsonl")
        return try text.split(separator: "\n").map { line in
            try JSONDecoder().decode(CorpusEntry.self, from: Data(line.utf8))
        }
    }

    /// Every entry of every file whose `expected` is the post preset's;
    /// empty if a file fails to load (the count test then fails).
    static let all: [CorpusEntry] = expectedCounts.flatMap { (try? load($0.file)) ?? [] }

    /// The comment preset's file (ADR 0065), whose `expected` is
    /// `HTMLSanitizer.comment`'s output. Never part of `all`.
    static let commentFile = "comment"

    /// Pinned like `expectedCounts`. Bump it when you append a payload.
    static let commentCount = 42

    /// Every entry of `comment.jsonl`; empty if it fails to load.
    static let comment: [CorpusEntry] = (try? load(commentFile)) ?? []

    /// ADR 0075's attachment file, whose `expected` is
    /// `SanitizerFixtures.post`'s output (the YouTube embed and four
    /// attachment kinds). Never part of `all`.
    static let attachmentsFile = "attachments"

    /// Pinned like `expectedCounts`. Bump it when you append a payload.
    static let attachmentsCount = 87

    /// Every entry of `attachments.jsonl`; empty if it fails to load.
    static let attachments: [CorpusEntry] = (try? load(attachmentsFile)) ?? []
}

/// ADR 0031's adversarial corpus. Each payload is shown to produce inert
/// output: output the independent `CanonicalGrammarChecker` accepts, equal
/// byte for byte to the hand-checked `expected`, a fixed point, and with no
/// removals. There is no update mode: an `expected` is changed by hand, after
/// reading it, so blessing a hole is never one command.
@Suite("HTMLSanitizer adversarial corpus")
struct SanitizerCorpusTests {
    static let plain = HTMLSanitizer()
    static let post = HTMLSanitizer(embeds: [SanitizerFixtures.youTube])

    /// The existing entries whose output under `SanitizerFixtures.post`
    /// differs from their `expected` (which is written for no attachment
    /// kinds). `regression-action-text-attachment` holds
    /// `<action-text-attachment sgid="x" …>caption</action-text-attachment>`:
    /// with no kinds the tag is stripped and `caption` kept; with kinds,
    /// `sgid="x"` is not a reference, so the element is dropped with its
    /// content (ADR 0075 decision 2; plan I3).
    static let expectedUnderPost: [String: String] = ["regression-action-text-attachment": ""]

    @Test("each corpus file loads with its pinned count")
    func counts() throws {
        for (file, count) in CorpusEntry.expectedCounts {
            #expect(try CorpusEntry.load(file).count == count, "\(file).jsonl")
        }
        #expect(CorpusEntry.all.count == CorpusEntry.expectedCounts.reduce(0) { $0 + $1.count })
        #expect(try CorpusEntry.load(CorpusEntry.commentFile).count == CorpusEntry.commentCount)
        #expect(CorpusEntry.comment.count == CorpusEntry.commentCount)
        #expect(try CorpusEntry.load(CorpusEntry.attachmentsFile).count == CorpusEntry.attachmentsCount)
        #expect(CorpusEntry.attachments.count == CorpusEntry.attachmentsCount)
    }

    @Test("every .jsonl file in the corpus directory is listed, so none is silently skipped")
    func everyCorpusFileIsListed() throws {
        let files = try FileManager.default.contentsOfDirectory(
            at: SanitizerFixtures.url("corpus"), includingPropertiesForKeys: nil
        )
        .filter { $0.pathExtension == "jsonl" }
        .map { $0.deletingPathExtension().lastPathComponent }
        #expect(
            Set(files)
                == Set(CorpusEntry.expectedCounts.map(\.file)).union([
                    CorpusEntry.commentFile, CorpusEntry.attachmentsFile,
                ]))
    }

    @Test("every entry cites a source and a reference, and ids are unique")
    func citations() {
        var seen: Set<String> = []
        for entry in CorpusEntry.all + CorpusEntry.comment + CorpusEntry.attachments {
            #expect(!entry.source.isEmpty, "\(entry.id) has no source")
            #expect(!entry.reference.isEmpty, "\(entry.id) has no reference")
            #expect(seen.insert(entry.id).inserted, "duplicate id \(entry.id)")
        }
    }

    @Test(
        "each payload is inert, as expected, a fixed point, with nothing left to remove",
        arguments: CorpusEntry.all)
    func payload(entry: CorpusEntry) {
        let plainOutput = Self.plain.sanitize(entry.input).value
        let output = Self.post.sanitize(entry.input).value
        #expect(CanonicalGrammarChecker.violations(in: plainOutput, embeds: []) == [], "without embeds")
        #expect(
            CanonicalGrammarChecker.violations(in: output, embeds: [SanitizerFixtures.youTubeChecked]) == [],
            "with the YouTube embed")
        #expect(
            Array(output.utf8) == Array(entry.expected.utf8),
            "output:   \(output)\nexpected: \(entry.expected)")
        #expect(Array(Self.post.sanitize(output).value.utf8) == Array(output.utf8), "not a fixed point")
        #expect(Self.post.removals(in: output) == [], "removals in the output")
        // ADR 0075: the attachment kinds change nothing for the existing
        // corpus, except where an entry holds the attachment element itself.
        let withAttachments = SanitizerFixtures.post.sanitize(entry.input).value
        let expectedWithAttachments = Self.expectedUnderPost[entry.id] ?? entry.expected
        #expect(
            Array(withAttachments.utf8) == Array(expectedWithAttachments.utf8),
            "with attachments: \(withAttachments)\nexpected: \(expectedWithAttachments)")
    }

    @Test(
        "each attachment payload is inert under post, as expected, a fixed point, with nothing to remove",
        arguments: CorpusEntry.attachments)
    func attachmentPayload(entry: CorpusEntry) {
        let post = SanitizerFixtures.post
        let output = post.sanitize(entry.input).value
        #expect(
            CanonicalGrammarChecker.violations(in: output, grammar: SanitizerFixtures.postGrammar) == [],
            "output: \(output)")
        #expect(
            Array(output.utf8) == Array(entry.expected.utf8),
            "output:   \(output)\nexpected: \(entry.expected)")
        #expect(Array(post.sanitize(output).value.utf8) == Array(output.utf8), "not a fixed point")
        #expect(post.removals(in: output) == [], "removals in the output")
    }

    /// ADR 0075 T14: with no attachment kinds, no attachment survives.
    @Test(
        "each attachment payload leaves no attachment without kinds, and is inert, a fixed point, with nothing to remove",
        arguments: CorpusEntry.attachments)
    func attachmentPayloadKindsOff(entry: CorpusEntry) {
        let checked: [(HTMLSanitizer, CanonicalGrammarChecker.Grammar)] = [
            (Self.plain, .richText(embeds: [])),
            (Self.post, .richText(embeds: [SanitizerFixtures.youTubeChecked])),
            (HTMLSanitizer.comment, .comment),
        ]
        for (sanitizer, grammar) in checked {
            let output = sanitizer.sanitize(entry.input).value
            #expect(!output.lowercased().contains("<action-text-attachment"), "output: \(output)")
            #expect(
                CanonicalGrammarChecker.violations(in: output, grammar: grammar) == [], "output: \(output)")
            #expect(Array(sanitizer.sanitize(output).value.utf8) == Array(output.utf8), "not a fixed point")
            #expect(sanitizer.removals(in: output) == [], "removals in the output")
        }
    }

    @Test(
        "each comment payload is inert, as expected, a fixed point, with nothing left to remove",
        arguments: CorpusEntry.comment)
    func commentPayload(entry: CorpusEntry) {
        let comment = HTMLSanitizer.comment
        let output = comment.sanitize(entry.input).value
        #expect(CanonicalGrammarChecker.violations(in: output, grammar: .comment) == [])
        #expect(
            Array(output.utf8) == Array(entry.expected.utf8),
            "output:   \(output)\nexpected: \(entry.expected)")
        #expect(Array(comment.sanitize(output).value.utf8) == Array(output.utf8), "not a fixed point")
        #expect(comment.removals(in: output) == [], "removals in the output")
    }

    /// ADR 0065's Tests section: the whole rich-text corpus also runs against
    /// the comment preset. There is no per-entry `expected` for it.
    @Test(
        "each rich-text payload is inert under the comment preset, a fixed point, with nothing to remove",
        arguments: CorpusEntry.all)
    func existingCorpusUnderComment(entry: CorpusEntry) {
        let comment = HTMLSanitizer.comment
        let output = comment.sanitize(entry.input).value
        #expect(
            CanonicalGrammarChecker.violations(in: output, grammar: .comment) == [], "output: \(output)")
        #expect(Array(comment.sanitize(output).value.utf8) == Array(output.utf8), "not a fixed point")
        #expect(comment.removals(in: output) == [], "removals in the output")
    }
}
