/// Append-only buffer compiled `.txt` templates render into.
///
/// Rails analogue: the output of a `*.text.erb` template, or `render plain:`.
///
/// It has the same members as `XMLBuffer`, but `text(_:)` appends verbatim:
/// a `text/plain` body is not parsed as markup, so escaping would only
/// corrupt it — an `&` in a URL would become `&amp;` (ADR 0012).
///
/// Like `XMLBuffer`, it has no `SafeHTML` overload and no `raw(String)`:
/// `raw(StaticString)` is the only door that takes a literal, and HTML has
/// no meaning in a plain-text body, so `{ post.bodyHTML }` does not compile
/// in a `.txt` template.
public struct TextBuffer: Sendable {
    private var storage: [UInt8]

    public init() {
        self.storage = []
        self.storage.reserveCapacity(HTMLBuffer.defaultCapacity)
    }

    /// The rendered text.
    ///
    /// O(n): the bytes are decoded into a fresh `String` on every read, so
    /// read it once, at the end of a render.
    public var content: String {
        String(decoding: storage, as: UTF8.self)
    }

    /// Exposes the buffer's raw UTF-8 bytes without decoding them into a
    /// `String` — the byte door `RenderedText` (CumulusCore) copies into the
    /// response body, exactly as `HTMLBuffer.withUnsafeBytes` is for
    /// `Rendered`. `package`, not `public`, for the same reason.
    ///
    /// The pointer is valid only for the duration of the call and must not
    /// escape it.
    package func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try storage.withUnsafeBytes(body)
    }

    /// Static template chunks.
    ///
    /// Rails analogue: the literal text ERB compiles into its output method.
    public mutating func raw(_ text: StaticString) {
        text.withUTF8Buffer { storage.append(contentsOf: $0) }
    }

    /// Dynamic output, appended verbatim.
    ///
    /// Rails analogue: `<%= value %>` in a `.text.erb` template — which
    /// Rails does escape, because ERB's escaping is HTML's; Cumulus does not,
    /// because a plain-text body has no markup to protect.
    public mutating func text(_ value: String) {
        storage.append(contentsOf: value.utf8)
    }

    /// Dynamic output for anything displayable, appended verbatim as its
    /// `description`.
    ///
    /// Rails analogue: `to_s` on an interpolated value.
    public mutating func text(_ value: some CustomStringConvertible) {
        storage.append(contentsOf: value.description.utf8)
    }

    /// Dynamic output for an optional; `nil` renders nothing.
    ///
    /// Rails analogue: `<%= nil %>` renders the empty string.
    public mutating func text<Value: CustomStringConvertible>(_ value: Value?) {
        guard let value else { return }
        storage.append(contentsOf: value.description.utf8)
    }
}
