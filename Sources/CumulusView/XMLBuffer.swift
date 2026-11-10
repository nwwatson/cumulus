/// Which XML document an `XMLTemplate` is, fixed by its file's extension
/// (ADR 0012): `.xml` is `application/xml`, `.rss` is `application/rss+xml`.
///
/// The compiler emits it as the template's `static let mediaType`, and
/// `RenderedXML` (CumulusCore) maps it to the response's `Content-Type`.
/// CumulusView names the case rather than the header because it does not
/// import Vapor.
///
/// Rails analogue: the `format.xml` / `format.rss` a `respond_to` block
/// selects — except here the format is a fact of the template's type, so a
/// route serves exactly one content type and there is no negotiation.
public enum XMLMediaType: Sendable {
    /// A generic XML document (`.xml`): `application/xml; charset=utf-8`.
    case xml
    /// An RSS feed (`.rss`): `application/rss+xml; charset=utf-8`.
    case rss
}

/// Append-only buffer compiled `.xml` and `.rss` templates render into.
///
/// Rails analogue: the output of a `*.xml.builder` template. Cumulus writes
/// the XML literally through the template compiler instead of generating it
/// from a Ruby DSL, and, as with `HTMLBuffer`, the buffer's type rather than
/// a runtime flag decides escaping (ADR 0012).
///
/// Generated code calls `raw` for static template chunks and `text` for
/// every `{ expr }`. `text` uses `HTMLBuffer`'s five-character escaper —
/// there is one escaper in CumulusView, not two. Everything it produces is
/// well-formed XML: `&amp;`, `&lt;`, `&gt;` and `&quot;` are predefined XML
/// entities and `&#39;` is a numeric character reference.
///
/// This buffer must not gain, without an ADR:
/// - **a `SafeHTML` overload of `text` or `raw`.** Trust in `SafeHTML` means
///   safe *as HTML*, not as XML: trusted HTML such as `<br>` or `&nbsp;`
///   spliced raw into a feed makes it malformed. Because `SafeHTML` is not
///   `CustomStringConvertible`, `{ post.bodyHTML }` in a `.rss` fails to
///   compile; the author writes `{ post.bodyHTML.value }`, which escapes, so
///   `content:encoded` holds the HTML as XML text — what Rails' builder does
///   to `post.content.to_s`.
/// - **a `SafeXML` type.** Nothing pulls one; a dynamic body goes through
///   escaping, and `<![CDATA[ … ]]>` stays literal-only.
/// - **a `raw(String)` overload.** `raw(StaticString)` is the only unescaped
///   append, so only text a developer typed into a source file reaches the
///   document unescaped.
public struct XMLBuffer: Sendable {
    private var storage: [UInt8]

    public init() {
        self.storage = []
        self.storage.reserveCapacity(HTMLBuffer.defaultCapacity)
    }

    /// The rendered XML.
    ///
    /// O(n): the bytes are decoded into a fresh `String` on every read, so
    /// read it once, at the end of a render.
    public var content: String {
        String(decoding: storage, as: UTF8.self)
    }

    /// Exposes the buffer's raw UTF-8 bytes without decoding them into a
    /// `String` — the byte door `RenderedXML` (CumulusCore) copies into the
    /// response body, exactly as `HTMLBuffer.withUnsafeBytes` is for
    /// `Rendered`. `package`, not `public`, for the same reason.
    ///
    /// The pointer is valid only for the duration of the call and must not
    /// escape it.
    package func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try storage.withUnsafeBytes(body)
    }

    /// Static template chunks — the prolog, elements, namespaces.
    ///
    /// The `StaticString` parameter is the fence: it accepts a Swift string
    /// literal and nothing else, so no computed value reaches the document
    /// unescaped. Rails analogue: the literal text a template compiles into
    /// its output method.
    public mutating func raw(_ xml: StaticString) {
        xml.withUTF8Buffer { storage.append(contentsOf: $0) }
    }

    /// Escaped dynamic output — the default for all interpolation.
    ///
    /// Rails analogue: builder's `xml.title(post.title)`, which escapes the
    /// text it is given.
    public mutating func text(_ value: String) {
        HTMLBuffer.appendEscaped(value, into: &storage)
    }

    /// Escaped dynamic output for anything displayable — `Int`, `Bool`,
    /// `Substring`, `Date`, `UUID`, and any app type that says how it
    /// prints. The value is described first, then escaped.
    ///
    /// Rails analogue: builder calling `to_s` on a value, then escaping it.
    public mutating func text(_ value: some CustomStringConvertible) {
        HTMLBuffer.appendEscaped(value.description, into: &storage)
    }

    /// Escaped dynamic output for an optional; `nil` renders nothing.
    ///
    /// Rails analogue: builder renders `nil` as the empty string.
    public mutating func text<Value: CustomStringConvertible>(_ value: Value?) {
        guard let value else { return }
        HTMLBuffer.appendEscaped(value.description, into: &storage)
    }
}
