/// A template the code generator could not turn into Swift.
///
/// The third sibling of `LexError` and `ParseError`: those name lexical and
/// structural failures, this one names the ways an otherwise well-formed tree
/// cannot become a `Template` struct — a construct whose codegen has not
/// landed, a view path with no type name in it, an interpolation sitting
/// somewhere inside a tag, or standing in for its name, or inside a comment, a
/// script, or an element whose content a browser might read as markup, that
/// escaping alone cannot make safe (ADR 0002), and a `@children` with no
/// `children: Slot` declaration behind it or outside element content
/// (ADR 0004).
///
/// Nothing here is a *type* error. Wrong prop types, unknown members and
/// mistyped conditions are the Swift compiler's job downstream, reached at the
/// template's own line through `#sourceLocation` (ADR 0002).
public enum CodegenError: TemplateDiagnostic, Equatable, Sendable {
    /// A construct the emitter deliberately refuses until its issue lands.
    /// Position: the node's own position, so the message points at the
    /// template line that has to change or wait.
    case notYetSupported(construct: Construct, position: SourcePosition)
    /// A view path that yields no legal Swift identifier (`///.html`).
    /// Position: 1:1 — the fault is the file's name, not anything inside it.
    case unnameablePath(path: String)
    /// `<div { attrs }>` or `<a href=/t/{ slug }>` — an interpolation inside a
    /// tag that is not a whole attribute value. Escaping cannot make it safe:
    /// a space in the value adds an attribute rather than being escaped.
    /// Position: the interpolation's `{`.
    case interpolationInsideTag(position: SourcePosition)
    /// `<a href={ base }/posts>` — an unquoted attribute value that codegen
    /// quoted, followed by more of the same value. Position: the
    /// interpolation's `{`, the quote that would end up in the wrong place.
    case partialUnquotedAttributeValue(position: SourcePosition)
    /// `<a @if x { href="… } @else { href=/local/ }{ path }">` — an
    /// interpolation whose surrounding markup depends on which directive arm
    /// ran, or on how many loop iterations ran before it. Codegen scans every
    /// arm from the state the directive was entered in and joins the results;
    /// where the arms disagree it cannot know whether the interpolation sits
    /// in a quoted value, an unquoted one, or attribute-name position, so it
    /// refuses rather than guessing one path. Position: the interpolation's
    /// `{`.
    case interpolationInAmbiguousContext(position: SourcePosition)
    /// `<{ tag }>` or `<h{ level }>` — an interpolation standing in for an
    /// element's name. No quoting rescues the position: the escaper leaves
    /// letters, spaces, `=` and `/` alone (they are not among its five
    /// entities), so a `String` there can spell a whole opening tag with
    /// attributes of its own. Position: the interpolation's `{`.
    case interpolationAsElementName(position: SourcePosition)
    /// `<!-- { x } -->` or `<!{ x }-->` — an interpolation inside an HTML
    /// comment, a bogus comment (`<?…>`, `</ …>`, `<!x…>`), a `<!DOCTYPE>`, a
    /// `<![CDATA[ … ]]>` section, or on the `<!`, `<!-` or `<![CDATA` prefix
    /// that opens one. The escaper's five entities leave `-`, `!` and `]`
    /// alone, so a value such as `--` finishes `-->` together with the `>` the
    /// template writes after it, and on a prefix a value decides whether a
    /// comment opens at all. Codegen never judges a position inside one of
    /// these regions. Position: the interpolation's `{`.
    case interpolationInComment(position: SourcePosition)
    /// `<script>var mode = '{ theme }';</script>` — an interpolation inside
    /// `<script>`, in HTML or inline SVG, or anywhere after a `<script>` whose
    /// content contains `<!--`. The script-data escaped states that `<!--`
    /// enters are not modelled, so that second producer is a poison: the
    /// scanner never learns where such a script ends, and the refusal reaches
    /// the end of the file. Rails analogue for the remedy: the
    /// `data-*-value` attributes a Stimulus controller reads. Position: the
    /// interpolation's `{`.
    case interpolationInScript(position: SourcePosition)
    /// `<noscript><img src={ pixel }></noscript>` — an interpolation inside
    /// `<style>`, `<title>`, `<textarea>` or another element whose content a
    /// browser reads as text in HTML but as markup inside inline SVG or MathML
    /// (or, for `<noscript>`, with scripting off), where the two readings place
    /// the interpolation differently. Position: the interpolation's `{`.
    case interpolationInTextElement(position: SourcePosition)
    /// `@children` in a template whose `@template` header declares no
    /// `children: Slot` prop, or that has no header at all. Rails analogue:
    /// none — `yield` needs no declaration; ADR 0004 makes the slot a typed
    /// member. Position: the `@children`.
    case undeclaredChildren(position: SourcePosition)
    /// `<a title="@children">`, `<title>@children</title>` — a `@children`
    /// anywhere but element content on every path. A slot emits markup, not an
    /// escaped value, so a position where an escaped `{ expr }` is legal (a
    /// quoted attribute value, a text element's content) is still refused, as
    /// are tags, comments, scripts, the markup after an `@if` or loop whose
    /// paths leave it somewhere else, or inside a loop body that does not
    /// return the markup to element content. Position: the `@children`.
    case childrenOutsideContent(position: SourcePosition)

    /// A construct `TemplateCodegen` does not emit yet, named as a value
    /// rather than a string so the harness can match on exactly one case.
    public enum Construct: Equatable, Sendable {
        /// `<Card …>` — awaits #7.
        case component(name: String)
    }

    /// Where to point the caret.
    public var position: SourcePosition {
        switch self {
        case .notYetSupported(_, let position):
            return position
        case .unnameablePath:
            return SourcePosition(line: 1, column: 1, offset: 0)
        case .interpolationInsideTag(let position), .partialUnquotedAttributeValue(let position),
            .interpolationInAmbiguousContext(let position),
            .interpolationAsElementName(let position), .interpolationInComment(let position),
            .interpolationInScript(let position), .interpolationInTextElement(let position),
            .undeclaredChildren(let position), .childrenOutsideContent(let position):
            return position
        }
    }

    /// One sentence naming the construct, with no trailing period, ready to
    /// follow `file:line:col: error: `.
    public var message: String {
        switch self {
        case .notYetSupported(let construct, _):
            switch construct {
            case .component(let name):
                return "'<\(name)>' is not compiled yet — #7 lands components"
            }
        case .unnameablePath(let path):
            return "'\(path)' yields no type name — a view path needs at least one letter or digit"
        case .interpolationInsideTag:
            return """
                An interpolation inside a tag must be a whole attribute value — write \
                name={ expr } or name="…{ expr }…"; for a conditional attribute use @if
                """
        case .partialUnquotedAttributeValue:
            return """
                An unquoted attribute value must be exactly one { expr } — quote the whole \
                value: name="…{ expr }…"
                """
        case .interpolationInAmbiguousContext:
            return """
                The markup around this interpolation depends on which @if arm ran or on how \
                many loop iterations came before it — make every arm leave the tag in the same \
                place, or put the whole name="…" inside each arm
                """
        case .interpolationAsElementName:
            return """
                An element name cannot be an interpolation — write each tag out and choose \
                between them with @if or @switch
                """
        case .interpolationInComment:
            return """
                An interpolation cannot sit inside a comment, a <!DOCTYPE>, a <![CDATA[ section or \
                the <! that opens one — a runtime value could complete the closer together with the \
                text after it, so move the interpolation outside or delete it
                """
        case .interpolationInScript:
            return """
                An interpolation cannot sit inside <script> (in HTML or inline SVG) or anywhere after \
                a <script> whose content contains <!-- — keep the script static (literal braces are \
                written \\{ \\}), pass the value through a data- attribute the script reads such as \
                data-theme-mode={ mode } or a Stimulus data-*-value, and keep <!-- out of scripts
                """
        case .interpolationInTextElement:
            return """
                A browser may read the content of this <style>, <title>, <textarea> or similar \
                element either as text or as markup (inside inline SVG or MathML, or with scripting \
                off for <noscript>), and the two readings place this interpolation differently — \
                quote the value (name="{ expr }"); if it is not an attribute value, or the content \
                before it opens a tag or a quote that is never closed, move the value outside the element
                """
        case .undeclaredChildren:
            return """
                '@children' renders a slot this template does not declare — add children: Slot \
                to its @template header
                """
        case .childrenOutsideContent:
            return """
                '@children' renders markup, so it can only sit in element content — move it out of \
                this attribute value, tag, comment, <script> or text element such as <title>, \
                <textarea> or <style>, and make every @if arm and loop body before it leave the \
                markup in element content
                """
        }
    }
}
