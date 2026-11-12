# 0021 — `{ expr }` inside `<style>` takes `SafeCSS`, not HTML escaping

**Status:** accepted · 2026-11-10 · extends 0005 (does not supersede it)

ADR 0005 decides where `{ expr }` is refused. It refuses an interpolation
inside `<style>` only when the HTML reading and the inline SVG/MathML reading
place it differently, and otherwise leaves `<style>` content to the same
`buffer.text(_:)` call as element text. That call HTML-escapes. A browser
never entity-decodes RAWTEXT, so any value containing `"`, `'`, `&`, `<` or
`>` reaches the stylesheet as `&quot;`, `&#39;`, `&amp;`, … and the CSS is
silently invalid (#165). The `codegen-text-regions` golden and
`CompiledGoldenTests` pin that broken output today.

## Pulling need (M1)

Prose's public layout (`layouts/application.html.erb`, #123) renders
`SiteHelper#background_style_tag`, `#dark_theme_style_tag` and
`#typography_style_tag` on every page. `SiteSetting::Typography#font_family_value`
yields `"Playfair Display", Georgia, serif`. The double quotes are required
CSS for a family name containing spaces. Until this lands, the port carries
`prose-swift/app/helpers/ThemeStyles.swift`, a hand-written `Template` that
builds one `SafeHTML(trusted:)` string so as not to interpolate inside `<style>`.

The value is CSS *syntax* (a comma-separated token list), not a CSS string or
identifier. That decides the design: no escaper can insert syntax, so the
choices are to trust it by type or to refuse it.

## Decision

### The developer surface

```html
@template(site: SiteSetting)
<style>:root \{
  --font-display: { site.typography.fontFamilyValue(site.typography.headingFont) };
  --heading-font-size: { site.typography.headingFontSize }rem;
\}</style>
```

```swift
extension Typography {
    /// Rails analogue: `SiteSetting::Typography#font_family_value`.
    func fontFamilyValue(_ font: String) -> SafeCSS {
        let name = Self.googleFonts.contains(font) ? font : Self.defaultBodyFont
        // Trusted: `name` is allow-listed and the fallback stack is a constant.
        return SafeCSS(trusted: "\"\(name)\", \(fallback(for: name))")
    }
}
```

Rails analogue: `tag.style(css.html_safe)`. Rails trusts any string and the
validation lives in the model. Cumulus keeps the validation in the model too,
but makes the trust a type.

### `SafeCSS` (CumulusView)

- `public struct SafeCSS: Sendable, Hashable, CustomStringConvertible` with
  `public init(trusted: String)`. The `trusted:` label is the audit point, as
  it is for `SafeHTML(trusted:)`. The caller asserts that the value is
  well-formed CSS that cannot end a declaration, rule or block it was not
  meant to end.
- `SafeCSS` is distinct from `SafeHTML`. A value trusted as HTML is not
  trusted as CSS, and the reverse is also true.
- `CustomStringConvertible` means `style="{ css }"` keeps working through the
  ordinary attribute path, HTML-escaped. That is correct there because
  attribute values are entity-decoded. No attribute-specific overload is added.
- No validating constructors (`SafeCSS(hex:)` and similar) ship with this
  record. An app writes its own allow-list. A constructor joins the framework
  only when a second app needs the same one.

### `HTMLBuffer.css(_:)` (CumulusView)

Codegen emits `buffer.css(expr)` for an interpolation in HTML-namespace
`<style>` content. The overload set is the enforcement:

| Argument                                    | Behaviour                                            |
| ------------------------------------------- | ---------------------------------------------------- |
| `SafeCSS`                                   | written as-is, except `</` (below)                   |
| `SafeCSS?`                                  | `nil` writes nothing                                 |
| `some BinaryInteger`, `some BinaryFloatingPoint` | `description` written as-is                     |
| `String`, `Substring`, `SafeHTML`, other `CustomStringConvertible` | `@available(*, unavailable, message:)` |

The unavailable overloads exist only to carry a diagnostic. Through the
existing `#sourceLocation` mapping swiftc reports it on the template line:

```
error: 'css' is unavailable: a String inside <style> is written without HTML
decoding — validate it and wrap it in SafeCSS(trusted:), or move the value to
a style="…" attribute
```

The template compiler has no type information (it runs inside the build
plugin), so codegen only picks the call. Swift's overload resolution decides
legality.

**`</` is always written as `<\/`.** In a CSS string `\/` is `/`, and `</` is
not valid CSS outside a string. So the rewrite changes no well-formed
stylesheet, and no value, even a wrongly trusted one, can end the `<style>`
element. This is deliberately stricter than `SafeHTML(trusted:)`, which is
written byte-for-byte: the cost is one scan of the value, and the closer it
prevents is the only way a CSS mistake becomes an HTML injection.
A rewrite inside each value alone would let `{ a }{ b }` spell `</style>`
across two calls (`a` ending in `<`, `b` starting with `/`), so `css(_:)`
also checks the last byte already in the buffer. That adds no API. One
residual case is documented and not fixed: a value ending in `<` followed by
template text that begins `/style>`, which is a closer the developer wrote
without its `<`.

### Where the rule applies (CumulusTemplates)

`MarkupContext` currently returns one *plain* verdict for the content of
RCDATA and RAWTEXT elements alike. It splits:

- **RCDATA** (`<title>`, `<textarea>`): unchanged. `buffer.text(_:)` is
  correct because the browser entity-decodes it.
- **HTML `<style>`**: emits `buffer.css(_:)`.
- **`<style>` inside inline SVG or MathML**: also emits `buffer.css(_:)`.
  `MarkupContext` has no tree builder. At every `<style>` it keeps a RAWTEXT
  reading and a markup reading, and `<svg><style>.a \{ fill: { c } \}` yields
  the same pair of readings as HTML `<style>`, so the compiler cannot tell the
  two apart (on `master` both compiled to `buffer.text`). One verdict serves
  both. In foreign content the browser does entity-decode and parse markup,
  so there a `SafeCSS` carrying `&` or `<` is read as markup, and the `</`
  guarantee below fully holds only for HTML `<style>`. This is an accepted
  limit, not a goal: `SafeCSS` is trusted, and Prose has no interpolated SVG
  `<style>`. Teaching the scanner foreign content would need its own record.
  ADR 0005's refusals where the readings *disagree* (`<svg><style><b
  href={ z }>`) are unchanged.
- **A `<style>` reading alongside a reading that is neither element text nor
  `<noscript>` content** (`<style>a<b x="{ c }">`, `<title><style>{ c }`):
  refused with the existing `interpolationInTextElement`, because `css` is
  wrong on the other reading and `text` is the defect this record fixes. Both
  shapes compiled before; neither is realistic. **`<noscript><style>{ c }`**
  is allowed as `css`, which is correct on both readings: scripting off, it is
  a real `<style>`; scripting on, it is discarded RAWTEXT whose only hazard,
  `</noscript`, the `</` rewrite removes.
- **The other RAWTEXT/PLAINTEXT elements** (`<xmp>`, `<iframe>`, `<noembed>`,
  `<noframes>`, `<plaintext>`): `{ expr }` is refused with a new
  `CodegenError.interpolationInRawText`, whose remedy is "move the value out
  of the element or onto an attribute". They have the same silent defect and
  no Prose need. Refusing turns a miscompile into an error without adding a
  feature.
- **`<noscript>`**: unchanged. ADR 0005 already handles its scripting-on and
  scripting-off readings.

XML and text templates (ADR 0012) have no RAWTEXT elements and are unaffected.

## Consequences

- The `codegen-text-regions` golden and the `<style>` line of
  `CompiledGoldenTests` currently assert the broken `&quot;` output. They change
  deliberately: the prop becomes `SafeCSS`, and the expected render carries its
  bytes with `</` rewritten.
- Any existing template that interpolates a `String` inside `<style>` stops
  compiling, and the error tells the developer what to do. That is the
  intent: those templates were emitting invalid CSS.
- `prose-swift` can replace `ThemeStyles.swift` with an `.html` component once
  this ships. That port change is Prose's, not the framework's.
- `cumulus-conventions` gains two lines once this is implemented: `SafeCSS`
  inside `<style>`, and CSS braces written `\{ \}`.

## Rejected

- **Refuse every `{ }` inside `<style>`.** Safe, but Prose's `:root.dark { … }`
  needs selector-scoped custom properties that a `style=` attribute cannot
  express without an extra indirection layer. The other path, a hand-written
  `Template`, is the current workaround made permanent.
- **CSS-escape the value.** This does not meet the need. Escaping turns
  `"Playfair Display", Georgia, serif` into a single identifier. Escaping only
  fits values meant as CSS strings or identifiers, and Prose inserts syntax.
- **Framework CSS value types** (`CSSColor`, `CSSFontStack`, `CSSLength`, a
  value grammar). More magic than it's worth for three custom properties in
  one app.
- **Reusing `SafeHTML` inside `<style>`** (today `{ safeHTML }` there is
  written raw). It conflates two trust domains: sanitized post HTML is not
  safe CSS. `css(SafeHTML)` is unavailable.
