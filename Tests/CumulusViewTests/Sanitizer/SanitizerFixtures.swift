import CumulusView
import Foundation
import Testing

/// Paths to the sanitizer's fixtures, read from the source tree through
/// `#filePath` (the directory is excluded from the target in `Package.swift`,
/// like `CumulusTemplatesTests`' goldens).
enum SanitizerFixtures {
    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()  // Sanitizer
        .appendingPathComponent("Fixtures")

    static func url(_ relativePath: String) -> URL {
        root.appendingPathComponent(relativePath)
    }

    static func data(_ relativePath: String) throws -> Data {
        try Data(contentsOf: url(relativePath))
    }

    static func text(_ relativePath: String) throws -> String {
        String(decoding: try data(relativePath), as: UTF8.self)
    }
}

extension SanitizerFixtures {
    static let youTubeHost = "www.youtube.com"
    static let youTubePathPrefix = "/embed/"

    /// The tests' own equivalent of prose-swift's `Embed.youTube` (app code,
    /// #218), matching `youtube_videos/_youtube_video.html.erb`.
    static let youTube = HTMLSanitizer.Embed(host: youTubeHost, pathPrefix: youTubePathPrefix)

    /// The same embed, as `CanonicalGrammarChecker` reads it: the two strings
    /// are shared, the matching code is not.
    static let youTubeChecked = CanonicalGrammarChecker.Embed(
        host: youTubeHost, pathPrefix: youTubePathPrefix)

    /// The tests' own equivalents of prose-swift's attachment kinds (app
    /// code, ADR 0075's sample).
    static let blob = HTMLSanitizer.AttachmentKind("blob")
    static let xPost = HTMLSanitizer.AttachmentKind("x_post")
    static let youTubeVideo = HTMLSanitizer.AttachmentKind("youtube_video")

    /// prose-swift's `HTMLSanitizer.post` as ADR 0075 writes it: the YouTube
    /// embed and four attachment kinds.
    static let post = HTMLSanitizer(
        embeds: [youTube], attachments: [blob, .remoteImage, xPost, youTubeVideo])

    /// The same kinds, as `CanonicalGrammarChecker` reads them: the names are
    /// shared, the grammar code is not.
    static let attachmentKindNames = ["blob", "remote_image", "x_post", "youtube_video"]

    /// The grammar `post`'s output is checked against.
    static let postGrammar = CanonicalGrammarChecker.Grammar.richText(
        embeds: [youTubeChecked], attachments: attachmentKindNames)
}

/// Expects `sanitize(input)` to be `expected`, compared as UTF-8 bytes
/// (`String ==` treats canonically equivalent strings as equal).
func expectSanitized(
    _ input: String, _ expected: String, embeds: Set<HTMLSanitizer.Embed> = [],
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let output = HTMLSanitizer(embeds: embeds).sanitize(input).value
    #expect(
        Array(output.utf8) == Array(expected.utf8),
        "input: \(input)\noutput:   \(output)\nexpected: \(expected)", sourceLocation: sourceLocation)
}

/// Expects `sanitizer.sanitize(input)` to be `expected`, compared as UTF-8
/// bytes. For a sanitizer other than the rich-text one, such as
/// `HTMLSanitizer.comment`.
func expectSanitized(
    _ input: String, _ expected: String, with sanitizer: HTMLSanitizer,
    sourceLocation: SourceLocation = #_sourceLocation
) {
    let output = sanitizer.sanitize(input).value
    #expect(
        Array(output.utf8) == Array(expected.utf8),
        "input: \(input)\noutput:   \(output)\nexpected: \(expected)", sourceLocation: sourceLocation)
}
