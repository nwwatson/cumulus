/// A template the code generator could not turn into Swift.
///
/// The third sibling of `LexError` and `ParseError`: those name lexical and
/// structural failures, this one names the ways an otherwise well-formed tree
/// cannot become a `Template` struct — a view path with no type name in it,
/// an interpolation sitting
/// somewhere inside a tag, or standing in for its name, or inside a comment, a
/// script, or an element whose content a browser might read as markup, that
/// escaping alone cannot make safe (ADR 0002), an interpolation inside an
/// element whose content a browser reads without decoding entities and that
/// has no use for a value (ADR 0021), and a `@children` with no
/// `children: Slot` declaration behind it or outside element content, and a
/// component call outside element content or passed `children` as an
/// attribute (ADR 0004), and a named slot rendered or filled where ADR 0009
/// does not allow it, and an HTML-only construct — or file — in an XML or
/// text template (ADR 0012).
///
/// Nothing here is a *type* error. Wrong prop types, unknown members and
/// mistyped conditions are the Swift compiler's job downstream, reached at the
/// template's own line through `#sourceLocation` (ADR 0002).
public enum CodegenError: TemplateDiagnostic, Equatable, Sendable {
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
    /// `<xmp>{ x }</xmp>` — an interpolation inside `<xmp>`, `<iframe>`,
    /// `<noembed>`, `<noframes>` or `<plaintext>`. In HTML a browser reads
    /// their content as RAWTEXT or PLAINTEXT, never entity-decoded, so an
    /// HTML-escaped value would arrive corrupted, and none of them needs a
    /// value (ADR 0021; `<style>` takes `SafeCSS` instead). The message
    /// names all five rather than one: when directive arms open different
    /// elements, a single name would be false on some arm. Position: the
    /// interpolation's `{`.
    case interpolationInRawText(position: SourcePosition)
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
    /// `<a title="<Card />">`, `<!-- <Card /> -->` — a component call anywhere
    /// but element content on every path. A component renders markup, so it
    /// takes `@children`'s placement rule exactly: refused in an attribute
    /// value (quoted too), a tag, a comment of any spelling, `<script>`, a text
    /// element such as `<title>`, after an `@if` or loop whose paths leave the
    /// markup somewhere else, and inside a loop body that does not return the
    /// markup to element content. A commented-out component would still
    /// render, so it is refused too. Rails analogue: none — ERB's
    /// `<%= render … %>` is placed wherever it is written. Position: the
    /// component tag's `<`.
    case componentOutsideContent(name: String, position: SourcePosition)
    /// `<Card children={ body } />` — a component's slot passed as an
    /// attribute. The slot is the content between the tags (ADR 0004); slots
    /// as values are not designed yet, so the label is refused rather than
    /// passed through. Rails analogue: none — a partial's block is not a
    /// local either. Position: the attribute's name.
    case slotPassedAsAttribute(component: String, position: SourcePosition)
    /// `@slot(head)` in a template whose header declares no `head: Slot?`
    /// (ADR 0009) — the named-slot counterpart of `undeclaredChildren`. Rails
    /// analogue: none — `yield :head` needs no declaration. Position: the
    /// `@slot`.
    case undeclaredSlot(name: String, position: SourcePosition)
    /// `@slot(children)` or `@fill(children) { … }` — the default slot named
    /// through a named-slot construct. One spelling per slot: `@children`
    /// renders it, and a page's markup below `@layout(…)` fills it
    /// (ADR 0009). Position: the `@`.
    case childrenNamedInSlot(construct: SlotConstruct, position: SourcePosition)
    /// `<a title="@slot(head)">` — a `@slot` anywhere but element content on
    /// every path. It takes `@children`'s placement rule exactly, refusals
    /// included (ADR 0009). Position: the `@slot`.
    case slotOutsideContent(name: String, position: SourcePosition)
    /// `@fill(head) { … }` in a template with no `@layout(…)`: there is no
    /// layout whose slot it could fill. Position: the `@fill`.
    case fillWithoutLayout(name: String, position: SourcePosition)
    /// A `@fill` anywhere but the top level between `@layout(…)` and the
    /// page's markup — above the `@layout`, after body content, or inside a
    /// directive arm, a loop body or another fill. The layout renders its
    /// `<head>` before the body runs, so every fill must be assigned before
    /// `layout.render` (ADR 0009); Rails' `content_for` can sit anywhere only
    /// because Rails renders the page to a string first. Position: the
    /// `@fill`.
    case fillOutOfPlace(name: String, position: SourcePosition)
    /// A second top-level `@fill` of a slot already filled. Rails' second
    /// `content_for` appends; here it is always a mistake (ADR 0009).
    /// Position: the second `@fill`; `firstPosition`: the first.
    case duplicateFill(name: String, firstPosition: SourcePosition, position: SourcePosition)
    /// `<Card>@fill(head) { … }</Card>` — a fill whose innermost enclosing
    /// construct is a component body. Refused until a Prose component needs
    /// one (ADR 0009); a component's named slot is passed as a value
    /// (`head={ … }`). Position: the `@fill`.
    case fillInComponentBody(name: String, component: String, position: SourcePosition)
    /// `<Card />`, `@layout(…)`, `@children`, `@slot(head)`, `@fill(head)` or a
    /// `children: Slot` / `head: Slot?` prop in an `.xml`, `.rss` or `.txt`
    /// template. Components, layouts and slots are HTML-only (ADR 0012): an
    /// XML or text body has no `Slot` to render into, so the refusal names
    /// the construct rather than leaving swiftc to report a buffer-type
    /// mismatch. Rails analogue: none — a `.xml.builder` can render any
    /// partial. Position: the construct's `<` or `@`, or the prop's label.
    case htmlOnlyConstruct(construct: HTMLOnlyConstruct, format: TemplateFormat, position: SourcePosition)
    /// `components/x.rss` or `layouts/feed.txt` — a non-HTML file where only
    /// components and layouts live, both HTML-only (ADR 0012). Position: 1:1,
    /// like `unnameablePath` — the fault is the file's place, not its text.
    case htmlOnlyDirectory(path: String, format: TemplateFormat)

    /// Where to point the caret.
    public var position: SourcePosition {
        switch self {
        case .unnameablePath, .htmlOnlyDirectory:
            return SourcePosition(line: 1, column: 1, offset: 0)
        case .interpolationInsideTag(let position), .partialUnquotedAttributeValue(let position),
            .interpolationInAmbiguousContext(let position),
            .interpolationAsElementName(let position), .interpolationInComment(let position),
            .interpolationInScript(let position), .interpolationInTextElement(let position),
            .interpolationInRawText(let position), .undeclaredChildren(let position),
            .childrenOutsideContent(let position),
            .componentOutsideContent(_, let position), .slotPassedAsAttribute(_, let position):
            return position
        case .undeclaredSlot(_, let position), .childrenNamedInSlot(_, let position),
            .slotOutsideContent(_, let position), .fillWithoutLayout(_, let position),
            .fillOutOfPlace(_, let position), .duplicateFill(_, _, let position),
            .fillInComponentBody(_, _, let position), .htmlOnlyConstruct(_, _, let position):
            return position
        }
    }

    /// One sentence naming the construct, with no trailing period, ready to
    /// follow `file:line:col: error: `.
    public var message: String {
        switch self {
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
                The markup around this interpolation depends on which @if or @switch arm ran or on \
                how many loop iterations came before it — make every arm leave the tag in the same \
                place, or put the whole name="…" inside each arm
                """
        case .interpolationAsElementName:
            return """
                An element name cannot be an interpolation — write each tag out and choose \
                between them with @if or @switch
                """
        case .interpolationInComment:
            return """
                An interpolation cannot sit inside a comment, a <!DOCTYPE>, a <![CDATA[ section, \
                the <! that opens one, or a <?…?> instruction such as <?xml …?> — a runtime value \
                could complete the closer together with the text after it, so move the \
                interpolation outside or delete it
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
        case .interpolationInRawText:
            return """
                An interpolation cannot sit inside <xmp>, <iframe>, <noembed>, <noframes> or \
                <plaintext> — in HTML a browser reads their content without decoding entities, so \
                an escaped value would arrive corrupted; move the value out of the element or onto \
                an attribute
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
                <textarea> or <style>, and make every @if or @switch arm and loop body before it \
                leave the markup in element content
                """
        case .componentOutsideContent(let name, _):
            return """
                '<\(name)>' renders markup, so it can only sit in element content — move it out of \
                this attribute value, tag, comment, <script> or text element such as <title>, \
                <textarea> or <style>, and make every @if or @switch arm and loop body before it \
                leave the markup in element content; to leave a component out, delete the tag rather \
                than commenting it out
                """
        case .slotPassedAsAttribute(let component, _):
            return """
                'children' is a component's slot, not an attribute — write the content between \
                <\(component)> and </\(component)>
                """
        case .undeclaredSlot(let name, _):
            return """
                '@slot(\(name))' renders a slot this template does not declare — add \(name): Slot? \
                to its @template header
                """
        case .childrenNamedInSlot(.slot, _):
            return "'@slot(children)' is not how the default slot is rendered — write '@children'"
        case .childrenNamedInSlot(.fill, _):
            return """
                '@fill(children)' is not how the default slot is filled — the markup below \
                '@layout(…)' is the children
                """
        case .slotOutsideContent(let name, _):
            return """
                '@slot(\(name))' renders markup, so it can only sit in element content — move it out \
                of this attribute value, tag, comment, <script> or text element such as <title>, \
                <textarea> or <style>, and make every @if or @switch arm and loop body before it \
                leave the markup in element content
                """
        case .fillWithoutLayout(let name, _):
            return """
                '@fill(\(name))' fills a slot of a layout, but this template declares no \
                '@layout(…)' — add one above it, or remove the fill
                """
        case .fillOutOfPlace(let name, _):
            return """
                '@fill(\(name))' must sit at the top level of the file, after '@layout(…)' and before \
                the page's markup — move it to just below '@layout(…)'; content that depends on a \
                condition or a loop goes inside the fill
                """
        case .duplicateFill(let name, let firstPosition, _):
            return """
                '@fill(\(name))' fills a slot already filled at \(firstPosition) — a slot is filled \
                once; merge the two blocks
                """
        case .fillInComponentBody(let name, let component, _):
            return """
                '@fill(\(name))' inside <\(component)> is not supported — pass a component's named \
                slot as a value (\(name)={ … }) until a Prose component needs a fill block (ADR 0009)
                """
        case .htmlOnlyConstruct(let construct, let format, _):
            let template = "a .\(format.rawValue) template"
            switch construct {
            case .component(let name):
                return
                    "'<\(name)>' is HTML-only — \(template) cannot call a component; write the markup inline"
            case .layout:
                return "'@layout(…)' is HTML-only — \(template) has no layout; write the whole document here"
            case .children, .slot, .fill, .slotProp:
                return "'\(construct.spelling)' is HTML-only — \(template) declares no slots"
            }
        case .htmlOnlyDirectory(let path, _):
            let directory = path.split(separator: "/", maxSplits: 1).first.map { "\($0)/" } ?? path
            return """
                '\(path)' is HTML-only territory — components and layouts are .html; move the file \
                out of \(directory)
                """
        }
    }
}

/// A construct only an HTML template may use (ADR 0012), named as
/// `CodegenError.htmlOnlyConstruct` quotes it.
public enum HTMLOnlyConstruct: Equatable, Sendable {
    /// `<Card …>` — a component call.
    case component(name: String)
    /// `@layout(…)`.
    case layout
    /// `@children`.
    case children
    /// `@slot(head)`.
    case slot(name: String)
    /// `@fill(head) { … }`.
    case fill(name: String)
    /// A slot prop in the `@template` header: `children: Slot`, or a named
    /// slot such as `head: Slot?` — the only two shapes the parser lets a
    /// `Slot` prop take.
    case slotProp(label: String)

    /// The construct as the template spells it.
    var spelling: String {
        switch self {
        case .component(let name): return "<\(name)>"
        case .layout: return "@layout(…)"
        case .children: return "@children"
        case .slot(let name): return "@slot(\(name))"
        case .fill(let name): return "@fill(\(name))"
        case .slotProp(let label): return label == "children" ? "children: Slot" : "\(label): Slot?"
        }
    }
}

/// Which named-slot construct a diagnostic is about — `@slot(name)`, which
/// renders a slot, or `@fill(name) { … }`, which fills one (ADR 0009). The
/// raw value is the keyword as written after `@`.
public enum SlotConstruct: String, Equatable, Sendable {
    case slot
    case fill
}
