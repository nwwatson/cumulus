/// A Turbo Stream response body read back into its streams, so a request
/// test can check what a `FormOutcome.stream` answered (ADR 0063
/// decision 7).
///
/// Rails analogue: turbo-rails' `assert_turbo_stream action: "append",
/// target: "comments"`. Here the test reads the streams as values and
/// checks them with `#expect`:
///
/// ```swift
/// try await app.testing().test(.POST, "posts/hello/comments", headers: browser.turboStreamHeaders) { res in
///     #expect(res.headers.contentType == .turboStream)
///     let streams = try RenderedTurboStreams(res.body.string)
///     #expect(streams.map(\.action) == ["append"])
///     #expect(streams[0].target == "comments")
///     #expect(streams[0].html.contains("Nice post"))
/// }
/// ```
///
/// Each element is `(action, target, html)`: the action as written, the
/// target with the five character references CumulusView writes decoded,
/// and the markup inside `<template>` exactly as written, which
/// ``RenderedForm`` can read in turn (`RenderedForm(streams[0].html, id: …)`).
/// A `remove` has no `<template>` and reads back with an empty `html`; tell
/// it from an empty `append` by `action`.
///
/// It reads the markup `TurboStream` writes and nothing else; it is not an
/// HTML parser. The body is zero or more
/// `<turbo-stream action="…" target="…"><template>…</template></turbo-stream>`
/// elements back to back, or, for `remove`,
/// `<turbo-stream action="remove" target="…"></turbo-stream>`. A `remove` with
/// a `<template>` and any other action without one both throw. Anything else throws: text before, between or
/// after the streams (whitespace included), an HTML page, or a stream cut
/// short. An empty body is an empty collection.
///
/// The `<template>` content ends at the `</template>` that balances the
/// opening one, so a streamed component may hold `<template>` elements of
/// its own. What it does not model: a `<template` written inside a comment,
/// a `<script>` or an attribute value in that content is counted as an
/// element anyway. Nor is a `</template>` inside an attribute value
/// (`<input value="</template>">`): it closes the content early, and the
/// body then throws as if it were malformed.
///
/// It sends no request, so it needs neither `VaporTesting` nor `Testing`.
public struct RenderedTurboStreams: RandomAccessCollection, Sendable {
    private let streams: [(action: String, target: String, html: String)]

    /// Reads `body`, a whole Turbo Stream response body. Throws when it is
    /// anything but streams back to back, as listed on the type.
    public init(_ body: String) throws {
        var scanner = TurboStreamScanner(bytes: Array(body.utf8))
        streams = try scanner.scan()
    }

    /// The position of the first stream: always 0.
    public var startIndex: Int { streams.startIndex }

    /// One past the last stream; equal to ``startIndex`` for an empty body.
    public var endIndex: Int { streams.endIndex }

    /// The stream at `position`, in the order the body wrote them: its
    /// action, its decoded target, and the markup inside its `<template>`.
    public subscript(position: Int) -> (action: String, target: String, html: String) {
        streams[position]
    }
}

/// Why ``RenderedTurboStreams`` refused a body. `package`, as
/// `RenderedFormError` is: a test reads the message, not the cases.
package enum RenderedTurboStreamsError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The bytes at `offset` are not the next part of a stream.
    case unexpected(expected: String, offset: Int)
    /// The body ends inside a stream.
    case unterminated

    package var description: String {
        switch self {
        case .unexpected(let expected, let offset):
            "Expected \(expected) at byte \(offset) of the Turbo Stream body."
        case .unterminated: "The Turbo Stream body ends inside a <turbo-stream>."
        }
    }
}

/// Scans UTF-8 bytes, not `Character`s, for the reason given on
/// `TestBrowser.decodeReferences`: every byte looked for is ASCII.
private struct TurboStreamScanner {
    let bytes: [UInt8]
    var position = 0

    private static let actionOpening = Array(#"<turbo-stream action=""#.utf8)
    private static let targetOpening = Array(#"" target=""#.utf8)
    private static let templateOpening = Array(#""><template>"#.utf8)
    private static let removeClosing = Array(#""></turbo-stream>"#.utf8)
    private static let templateStart = Array("<template".utf8)
    private static let templateClose = Array("</template>".utf8)
    private static let streamClose = Array("</turbo-stream>".utf8)

    typealias Stream = (action: String, target: String, html: String)

    mutating func scan() throws(RenderedTurboStreamsError) -> [Stream] {
        var streams: [Stream] = []
        while position < bytes.count {
            try expect(Self.actionOpening, named: #"<turbo-stream action=""#)
            let action = try readAttributeValue()
            try expect(Self.targetOpening, named: #"" target=""#)
            let target = TestBrowser.decodeReferences(Substring(try readAttributeValue()))
            if action == "remove" {
                try expect(Self.removeClosing, named: #""></turbo-stream>"#)
                streams.append((action, target, ""))
                continue
            }
            try expect(Self.templateOpening, named: #""><template>"#)
            let html = try readTemplateContent()
            try expect(Self.templateClose, named: "</template>")
            try expect(Self.streamClose, named: "</turbo-stream>")
            streams.append((action, target, html))
        }
        return streams
    }

    private func starts(with literal: [UInt8], at offset: Int) -> Bool {
        bytes[offset...].starts(with: literal)
    }

    private mutating func expect(_ literal: [UInt8], named name: String) throws(RenderedTurboStreamsError) {
        guard starts(with: literal, at: position) else {
            if bytes.count - position < literal.count, literal.starts(with: bytes[position...]) {
                throw .unterminated
            }
            throw .unexpected(expected: name, offset: position)
        }
        position += literal.count
    }

    /// The bytes up to the next `"`, which is left in place.
    private mutating func readAttributeValue() throws(RenderedTurboStreamsError) -> String {
        guard let end = bytes[position...].firstIndex(of: UInt8(ascii: "\"")) else { throw .unterminated }
        defer { position = end }
        return String(decoding: bytes[position..<end], as: UTF8.self)
    }

    /// The bytes up to the `</template>` that balances the opening one,
    /// which is left in place.
    private mutating func readTemplateContent() throws(RenderedTurboStreamsError) -> String {
        let start = position
        var depth = 0
        var index = position
        while index < bytes.count {
            if starts(with: Self.templateClose, at: index) {
                if depth == 0 {
                    position = index
                    return String(decoding: bytes[start..<index], as: UTF8.self)
                }
                depth -= 1
                index += Self.templateClose.count
            } else if starts(with: Self.templateStart, at: index), opensTemplate(after: index) {
                depth += 1
                index += Self.templateStart.count
            } else {
                index += 1
            }
        }
        throw .unterminated
    }

    /// Whether the `<template` at `index` is followed by `>`, whitespace or
    /// `/`, so it is the element and not `<templates`.
    private func opensTemplate(after index: Int) -> Bool {
        let next = index + Self.templateStart.count
        guard next < bytes.count else { return false }
        switch bytes[next] {
        case UInt8(ascii: ">"), UInt8(ascii: "/"), UInt8(ascii: " "), UInt8(ascii: "\t"),
            UInt8(ascii: "\n"), UInt8(ascii: "\r"), 0x0C:
            return true
        default:
            return false
        }
    }
}
