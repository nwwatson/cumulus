/// CSS that is explicitly trusted for output inside a `<style>` element.
///
/// A browser never entity-decodes `<style>` content (it is RAWTEXT), so the
/// HTML escaping every other `{ expr }` gets would corrupt it: a font stack
/// such as `"Playfair Display", Georgia, serif` would reach the stylesheet as
/// `&quot;Playfair Display&quot;, …`. No escaper can insert CSS *syntax*, so
/// inside `<style>` a value is trusted by type or refused: generated code
/// calls `HTMLBuffer.css(_:)`, which takes this type and numbers and nothing
/// else (ADR 0021).
///
/// Rails analogue: `tag.style(css.html_safe)`. Rails trusts any string and
/// leaves the validation to the model; Cumulus keeps the validation in the
/// model too, but makes the trust a type, so a value must be wrapped once, on
/// purpose, where it is validated.
///
/// `SafeCSS` is distinct from `SafeHTML`: a value trusted as HTML is not
/// trusted as CSS, and the reverse is also true. It is
/// `CustomStringConvertible` on purpose, so `style="{ css }"` keeps working
/// through `HTMLBuffer.text(_:)`, HTML-escaped — correct in an attribute
/// value, which the browser does decode.
///
/// The type stays deliberately awkward to construct. It must **not** gain:
///
/// - `ExpressibleByStringLiteral` — a literal that silently becomes trusted
///   CSS skips the audit point `init(trusted:)` exists to be.
/// - `+`, interpolation builders, or any other convenient way to assemble one
///   from untrusted pieces.
/// - Validating constructors (`SafeCSS(hex:)`, font-stack builders) until a
///   second app needs the same one (ADR 0021); an app writes its own
///   allow-list.
public struct SafeCSS: Sendable, Hashable, CustomStringConvertible {
    /// The trusted CSS, verbatim. Not public: the value is read through
    /// `description`, and written into a page only by `HTMLBuffer`.
    let value: String

    /// The caller asserts this is well-formed CSS that cannot end a
    /// declaration, rule or block it was not meant to end — typically a value
    /// built from an allow-list and constants. Name is deliberately loud: the
    /// `trusted:` label is the audit point, as it is for `SafeHTML(trusted:)`.
    ///
    /// Rails analogue: `String#html_safe` on a string passed to `tag.style`.
    public init(trusted value: String) {
        self.value = value
    }

    /// The trusted CSS, unchanged — what `style="{ css }"` escapes and
    /// writes.
    public var description: String { value }
}
