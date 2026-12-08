/// Append-only buffer compiled templates render into.
///
/// Rails analogue: `ActionView::OutputBuffer` — the object an ERB template's
/// compiled method appends to. It diverges in one way that matters: Rails
/// decides raw-vs-escaped from a *flag* carried on the string
/// (`ActiveSupport::SafeBuffer#html_safe?`), while Cumulus decides it from the
/// *type* of the value and from which method the generated code calls. There
/// is no flag to launder.
///
/// Generated code calls `raw` for static template chunks (source literals,
/// already trusted) and `text` for `{ expr }` interpolations (always escaped,
/// except for `SafeHTML`, which is raw by type). That is ADR 0002's XSS
/// policy expressed as an API: the only markup that can reach the page
/// unescaped is text a developer typed into a source file, or a value someone
/// explicitly wrapped in `SafeHTML`. Inside `<style>`, which a browser never
/// entity-decodes, generated code calls `css` instead, which takes only
/// `SafeCSS` and numbers (ADR 0021). In `<title>` and `<textarea>` content and
/// in attribute values, where trusted markup would end the region it sits in,
/// generated code calls `escaped`, which escapes everything and refuses
/// `SafeHTML` (ADR 0038).
///
/// Storage is UTF-8 bytes, not a `String`, so every append is a memcpy: a
/// `StaticString` chunk copies its bytes directly, and escaping writes into
/// the buffer rather than building a throwaway escaped `String` per
/// interpolation.
public struct HTMLBuffer: Sendable {
    /// Bytes reserved when a buffer is created.
    ///
    /// One number, deliberately: a typical rendered page is a few KiB, so a
    /// single reservation covers most renders without a growth step, and the
    /// pages that exceed it pay amortised `Array` growth. There is no
    /// `init(capacity:)` — add the parameter when a caller has a better
    /// number than this one.
    static let defaultCapacity = 4096

    private var storage: [UInt8]

    public init() {
        self.storage = []
        self.storage.reserveCapacity(Self.defaultCapacity)
    }

    /// The rendered HTML.
    ///
    /// O(n): the bytes are decoded into a fresh `String` on every read, so
    /// read it once, at the end of a render — never inside a loop. This is
    /// the one allocation for `String` callers; `withUnsafeBytes` below is
    /// the byte-level door for the response path, which needs no `String`
    /// at all.
    public var content: String {
        String(decoding: storage, as: UTF8.self)
    }

    /// Exposes the buffer's raw UTF-8 bytes without decoding them into a
    /// `String`.
    ///
    /// The only caller is `Rendered` (CumulusCore), which copies these bytes
    /// straight into the response's `ByteBuffer` — one copy instead of the
    /// validate-then-copy-then-copy a `String` round trip costs. The bytes
    /// are valid UTF-8 by construction: every append to `storage` is a
    /// `StaticString`'s UTF-8, a `String`'s UTF-8, or an escaped run built
    /// from one of those, so there is nothing left to validate here.
    ///
    /// This is `package`, not `public`: it is the first `package`-level
    /// declaration in `Sources/`, chosen deliberately to keep the byte
    /// accessor off the app-facing surface (ADR 0006 covers only the
    /// `String`-shaped response contract). Do not widen it to `public`
    /// without an ADR amendment — see the design note on issue #52.
    ///
    /// The closure form is the safe shape: the pointer is valid only for the
    /// duration of the call and must not escape it.
    package func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try storage.withUnsafeBytes(body)
    }

    /// Static template chunks and framework-generated markup.
    ///
    /// The `StaticString` parameter is the fence, not a micro-optimisation:
    /// it accepts a Swift string *literal* and nothing else — a runtime
    /// `String`, a `Substring`, and even an interpolated literal
    /// (`"<p>\(name)</p>"`) all fail to compile. So no computed value can
    /// reach the page unescaped through this door; dynamic markup must go
    /// through `SafeHTML`. Rails analogue: the literal text ERB compiles into
    /// its output method.
    public mutating func raw(_ html: StaticString) {
        html.withUTF8Buffer { storage.append(contentsOf: $0) }
    }

    /// Explicitly trusted dynamic markup (sanitized rich text, etc.).
    ///
    /// Rails analogue: appending an `html_safe` string — except the trust
    /// lives in the type, so it survives being passed around.
    public mutating func raw(_ html: SafeHTML) {
        storage.append(contentsOf: html.value.utf8)
    }

    /// Escaped dynamic output — the default for all interpolation.
    ///
    /// Rails analogue: `<%= value %>`, which escapes via `ERB::Util.html_escape`.
    public mutating func text(_ value: String) {
        appendEscaped(value)
    }

    /// Trusted markup interpolated by type.
    ///
    /// Generated code emits `buffer.text(expr)` for a `{ expr }` in element
    /// text and `<noscript>` content, and Swift's overload resolution, not the
    /// template compiler, decides escaping there. This overload is why a
    /// `SafeHTML` value in element text renders raw; `raw(_: SafeHTML)` is the
    /// same behaviour under the name hand-written Swift uses. `<style>`
    /// content emits `css(_:)` (ADR 0021), and `<title>`/`<textarea>` content
    /// and attribute values emit `escaped(_:)`, which refuses `SafeHTML`
    /// (ADR 0038).
    public mutating func text(_ value: SafeHTML) {
        raw(value)
    }

    /// Escaped dynamic output for anything displayable — `Int`, `Double`,
    /// `Bool`, `Substring`, `Character`, `Date`, `UUID`, and any app type
    /// that says how it prints.
    ///
    /// The value is described first, then escaped, so a `description`
    /// containing markup is still safe. `CustomStringConvertible` is the
    /// contract deliberately: a type with no `description` — a model struct,
    /// or a raw-value enum — fails to compile rather than dumping itself into
    /// a page, and the template author spells out the field they meant.
    ///
    /// Rails analogue: `<%= 3 %>`, which calls `to_s` then escapes.
    public mutating func text(_ value: some CustomStringConvertible) {
        appendEscaped(value.description)
    }

    /// Escaped dynamic output for an optional; `nil` renders nothing.
    ///
    /// Rails analogue: `<%= nil %>` renders the empty string. `Optional` is
    /// not `CustomStringConvertible` in the stdlib, which is why this
    /// overload exists — and why `Optional(x)` can never leak into a page.
    public mutating func text<Value: CustomStringConvertible>(_ value: Value?) {
        guard let value else { return }
        appendEscaped(value.description)
    }

    /// Trusted markup for an optional; `nil` renders nothing.
    ///
    /// Rails analogue: `<%= nil %>` renders the empty string, as for the
    /// escaped optional above.
    public mutating func text(_ value: SafeHTML?) {
        guard let value else { return }
        raw(value)
    }

    /// Escaped output in a text-only position: `<title>` or `<textarea>`
    /// content, or an attribute value, quoted in the template or by the
    /// compiler (ADR 0038). Escapes exactly as `text(_: String)` does.
    ///
    /// `public` only because generated code in the app module calls it; write
    /// `text` in hand-written Swift. Unlike `text`, `escaped` has no raw
    /// overload: a `SafeHTML` here is a compile error at the template line,
    /// because trusted markup could end the `<textarea>`, `<title>` or
    /// attribute value it sits in.
    ///
    /// Rails analogue: tag helpers escape an `html_safe` attribute value, but
    /// `text_area` writes an `html_safe` value through unescaped — the
    /// breakout this refusal closes.
    public mutating func escaped(_ value: String) {
        appendEscaped(value)
    }

    /// Escaped output for anything displayable in a text-only position, as
    /// `text(_: some CustomStringConvertible)` writes it (ADR 0038).
    ///
    /// Rails analogue: `<%= 3 %>` inside an attribute value or a `<textarea>`.
    public mutating func escaped(_ value: some CustomStringConvertible) {
        appendEscaped(value.description)
    }

    /// Escaped output for an optional in a text-only position; `nil` writes
    /// nothing (ADR 0038).
    ///
    /// Rails analogue: `<%= nil %>` renders the empty string.
    public mutating func escaped<Value: CustomStringConvertible>(_ value: Value?) {
        guard let value else { return }
        appendEscaped(value.description)
    }

    /// Refused: `SafeHTML` in a text-only position. Exists only to carry the
    /// diagnostic, which swiftc reports on the template's line (ADR 0038).
    @available(
        *,
        unavailable,
        message:
            "SafeHTML is written raw, which could end this <textarea>, <title> or attribute value — write `.value` to show the markup as text"
    )
    public mutating func escaped(_ value: SafeHTML) {}

    /// Refused: an optional `SafeHTML` in a text-only position, for the same
    /// reason (ADR 0038).
    @available(
        *,
        unavailable,
        message:
            "SafeHTML is written raw, which could end this <textarea>, <title> or attribute value — write `?.value` to show the markup as text"
    )
    public mutating func escaped(_ value: SafeHTML?) {}

    /// Trusted CSS inside `<style>`: written without HTML escaping, except that
    /// every `</` is written `<\/` (ADR 0021).
    ///
    /// Generated code calls `css` for every `{ expr }` in `<style>` content,
    /// where a browser never entity-decodes, so escaping would corrupt the
    /// stylesheet. In a CSS string `\/` is `/`, and `</` is not valid CSS
    /// outside one, so the rewrite changes no well-formed stylesheet — and no
    /// value, even a wrongly trusted one, can end the `<style>` element. A
    /// value whose first byte is `/` written straight after a `<` already in
    /// the buffer gets the same treatment, so `{ a }{ b }` cannot spell the
    /// closer across two calls either. One residual is documented, not fixed:
    /// a value ending in `<` followed by *template* text that begins
    /// `/style>`, a closer the developer typed without its `<`.
    ///
    /// Rails analogue: `tag.style(css.html_safe)` — with the trust carried by
    /// the type rather than a flag.
    public mutating func css(_ value: SafeCSS) {
        appendCSS(value.value)
    }

    /// Trusted CSS for an optional; `nil` writes nothing.
    ///
    /// Rails analogue: `<%= nil %>` renders the empty string.
    public mutating func css(_ value: SafeCSS?) {
        guard let value else { return }
        appendCSS(value.value)
    }

    /// An integer inside `<style>` (`font-weight: { weight };`), written as
    /// its `description`. Digits and a sign need neither escaping nor trust.
    ///
    /// Rails analogue: `<%= 700 %>` inside a `<style>` block.
    public mutating func css(_ value: some BinaryInteger) {
        storage.append(contentsOf: value.description.utf8)
    }

    /// A floating-point number inside `<style>` (`font-size: { size }rem;`),
    /// written as `String(describing:)` gives it — `BinaryFloatingPoint` does
    /// not promise a `description`, and converting to `Double` first would
    /// print `Float(0.1)` as `0.10000000149011612`.
    ///
    /// Rails analogue: `<%= 2.5 %>` inside a `<style>` block.
    public mutating func css(_ value: some BinaryFloatingPoint) {
        storage.append(contentsOf: String(describing: value).utf8)
    }

    /// Refused: a `String` inside `<style>`. Exists only to carry the
    /// diagnostic, which swiftc reports on the template's line.
    @available(
        *,
        unavailable,
        message:
            "a String inside <style> is written without HTML decoding — validate it and wrap it in SafeCSS(trusted:), or move the value to a style=\"…\" attribute"
    )
    public mutating func css(_ value: String) {}

    /// Refused: a `Substring` inside `<style>`, for the same reason as a
    /// `String`.
    @available(
        *,
        unavailable,
        message:
            "a Substring inside <style> is written without HTML decoding — validate it and wrap it in SafeCSS(trusted:), or move the value to a style=\"…\" attribute"
    )
    public mutating func css(_ value: Substring) {}

    /// Refused: `SafeHTML` inside `<style>`. Sanitized markup is not safe
    /// CSS; the two trust domains do not mix.
    @available(
        *,
        unavailable,
        message:
            "SafeHTML is trusted as HTML, not as CSS — wrap validated CSS in SafeCSS(trusted:), or move the value to a style=\"…\" attribute"
    )
    public mutating func css(_ value: SafeHTML) {}

    /// Refused: any other describable value (`Bool`, `Date`, an app enum)
    /// inside `<style>`.
    @available(
        *,
        unavailable,
        message:
            "only SafeCSS and numbers are written inside <style> — validate the value and wrap it in SafeCSS(trusted:), or move it to a style=\"…\" attribute"
    )
    public mutating func css(_ value: some CustomStringConvertible) {}

    /// HTML-escape a string: `&`, `<`, `>`, `"`, and `'` become entities.
    ///
    /// Correct for element text and for single- or double-quoted attribute
    /// values. It does **not** make an *unquoted* attribute value safe —
    /// spaces, `=`, and backticks break out of one — so generated markup
    /// quotes its attributes.
    ///
    /// Rails analogue: `ERB::Util.html_escape` / `CGI.escapeHTML`.
    ///
    /// Allocates only what `string` needs, not a full buffer reservation —
    /// the right call for one-off escapes (e.g. attribute helpers); a render
    /// should still go through `text(_:)` into a shared buffer.
    public static func escape(_ string: String) -> String {
        var escaped: [UInt8] = []
        escaped.reserveCapacity(string.utf8.count)
        appendEscaped(string, into: &escaped, replacingXMLForbidden: false)
        return String(decoding: escaped, as: UTF8.self)
    }

    /// Escapes directly into `storage`, appending clean runs of the input
    /// between escape bytes rather than materialising an escaped `String`.
    ///
    /// Scanning UTF-8 bytes is safe by construction: every byte this looks
    /// for is < 0x80, and every byte of a multi-byte scalar is >= 0x80, so a
    /// scalar is never split.
    private mutating func appendEscaped(_ string: String) {
        Self.appendEscaped(string, into: &storage, replacingXMLForbidden: false)
    }

    /// Finds contiguous UTF-8 storage for `string` and escapes into
    /// `storage`, falling back to a one-time copy when none is available.
    ///
    /// The one escaper in CumulusView: `XMLBuffer` is its second caller
    /// (ADR 0012), so an XML document escapes exactly as an HTML page does
    /// and the escaper is never duplicated. Internal, not `package` — both
    /// callers live in this module.
    ///
    /// `replacingXMLForbidden` is the XML caller's request (ADR 0022): in the
    /// same pass, also replace each code point XML 1.0 forbids with U+FFFD.
    /// HTML callers pass `false` and their output is unchanged. It is passed
    /// explicitly at every call site so a new caller has to choose.
    static func appendEscaped(
        _ string: String, into storage: inout [UInt8], replacingXMLForbidden: Bool
    ) {
        let appended = string.utf8.withContiguousStorageIfAvailable { bytes in
            Self.appendEscaped(bytes, into: &storage, replacingXMLForbidden: replacingXMLForbidden)
            return true
        }
        if appended == nil {
            // Some strings expose no contiguous UTF-8 storage — on Darwin, a
            // bridged `NSString` holding non-ASCII is the common case. Copy
            // the bytes once, then take the same path.
            Array(string.utf8).withUnsafeBufferPointer { bytes in
                Self.appendEscaped(bytes, into: &storage, replacingXMLForbidden: replacingXMLForbidden)
            }
        }
    }

    /// Writes trusted CSS into `storage`, `</` as `<\/` — including a `/` at
    /// the start of `string` when the buffer already ends in `<`. Same
    /// contiguous-storage fallback as `appendEscaped`, and the same reason it
    /// never splits a scalar: `<` and `/` are ASCII.
    private mutating func appendCSS(_ string: String) {
        let appended = string.utf8.withContiguousStorageIfAvailable { bytes in
            Self.appendCSS(bytes, into: &storage)
            return true
        }
        if appended == nil {
            Array(string.utf8).withUnsafeBufferPointer { bytes in
                Self.appendCSS(bytes, into: &storage)
            }
        }
    }

    private static func appendCSS(_ bytes: UnsafeBufferPointer<UInt8>, into storage: inout [UInt8]) {
        var previous = storage.last
        var runStart = 0
        for index in bytes.indices {
            let byte = bytes[index]
            defer { previous = byte }
            guard byte == UInt8(ascii: "/"), previous == UInt8(ascii: "<") else { continue }
            if index > runStart {
                storage.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[runStart..<index]))
            }
            storage.append(UInt8(ascii: "\\"))
            runStart = index
        }
        if runStart < bytes.count {
            storage.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[runStart...]))
        }
    }

    private static func appendEscaped(
        _ bytes: UnsafeBufferPointer<UInt8>, into storage: inout [UInt8], replacingXMLForbidden: Bool
    ) {
        var runStart = 0
        for index in bytes.indices {
            let entity: StaticString
            switch bytes[index] {
            case UInt8(ascii: "&"): entity = "&amp;"
            case UInt8(ascii: "<"): entity = "&lt;"
            case UInt8(ascii: ">"): entity = "&gt;"
            case UInt8(ascii: "\""): entity = "&quot;"
            case UInt8(ascii: "'"): entity = "&#39;"
            case 0x00...0x08, 0x0B, 0x0C, 0x0E...0x1F:
                // A forbidden C0 control: a single UTF-8 byte.
                guard replacingXMLForbidden else { continue }
                entity = "\u{FFFD}"
            case 0xEF:
                // U+FFFE is EF BF BE and U+FFFF is EF BF BF. EF is only ever a
                // lead byte (continuations are 80...BF), so this cannot match
                // inside another scalar (U+1FFFE is F0 9F BF BE).
                guard replacingXMLForbidden,
                    index + 2 < bytes.count,
                    bytes[index + 1] == 0xBF,
                    bytes[index + 2] == 0xBE || bytes[index + 2] == 0xBF
                else { continue }
                if index > runStart {
                    storage.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[runStart..<index]))
                }
                storage.append(contentsOf: [0xEF, 0xBF, 0xBD])
                runStart = index + 3
                continue
            default: continue
            }
            if index > runStart {
                storage.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[runStart..<index]))
            }
            entity.withUTF8Buffer { storage.append(contentsOf: $0) }
            runStart = index + 1
        }
        if runStart < bytes.count {
            storage.append(contentsOf: UnsafeBufferPointer(rebasing: bytes[runStart...]))
        }
    }
}
