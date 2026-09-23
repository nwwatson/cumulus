/// Turns one parsed template into one Swift source file: a `struct`
/// conforming to `CumulusView.Template` whose stored properties are the
/// `@template(…)` props and whose `render(into:context:)` body is the
/// template's markup (ADR 0002, ADR 0004).
///
/// Rails analogue: `ActionView::Template#compile`, which rewrites ERB into a
/// ruby method at first render. The divergences are the point of the whole
/// design: the output is a *type*, so props are type-checked and renaming
/// `Post.title` breaks the view at build time; and it is emitted ahead of
/// time by `CumulusTemplatePlugin` rather than at first request.
///
/// Codegen never interprets the Swift a developer wrote. Every payload —
/// prop types, `{ expr }`, directive clauses — is emitted verbatim, and
/// `#sourceLocation(file:line:)` pragmas put the Swift compiler's diagnostics
/// back on the template's line. The two things codegen does rewrite are text
/// it owns rather than text a developer wrote:
///
/// 1. **Literal encoding.** Static markup and the source path inside a pragma
///    are encoded as Swift string literals, so a quote or a backslash in a
///    view's path cannot break the mapping.
/// 2. **Attribute quotes.** `<a href={ url }>` is emitted as
///    `href="…"`, because `HTMLBuffer`'s five-entity escaper is correct
///    inside quotes and cannot make an *unquoted* value safe — a space in the
///    value would add an attribute. `MarkupContext` says where in the markup
///    each interpolation sits; a whole unquoted value gains quotes, and any
///    other position inside a tag is `CodegenError.interpolationInsideTag`
///    rather than a silent rewrite (ADR 0002).
///
/// "Where it sits" is a state of the WHATWG HTML tokenizer, not an informal
/// model of HTML: `MarkupContext` names every state it tracks after the spec's.
/// Where the tokenizer's next state is the tree builder's decision — a
/// `<title>`, `<textarea>`, `<style>` or similar start tag enters a text region
/// in HTML content but not inside inline SVG — the context forks and codegen
/// emits only what every fork agrees on, refusing the rest with
/// `CodegenError.interpolationInTextElement`. Three regions are recognised but
/// never judged from inside, because a runtime value could finish their closer
/// together with the literal text after it: an interpolation in a comment,
/// bogus comment, `<!DOCTYPE>` or CDATA section is
/// `CodegenError.interpolationInComment`, and one inside `<script>` (or after a
/// `<script>` containing `<!--`) is `CodegenError.interpolationInScript`.
///
/// That answer has to hold on *every* runtime path, not on the one the source
/// happens to read like, so a directive **branches** the context: each arm is
/// scanned from the state the directive was entered in, and the arms' exits —
/// plus the entry itself for the arm the template did not write — are joined.
/// Where the arms disagree the markup around an interpolation is unknowable,
/// and codegen refuses it with
/// `CodegenError.interpolationInAmbiguousContext`. Arms that disagree with no
/// interpolation between them and the point where they reconverge are not
/// diagnosed: only an interpolation that would otherwise be decided against
/// one arbitrary path is.
///
/// A loop is not a join of two arms: its body can run again from where it
/// stopped, so the states after it are the closure of the body over every
/// iteration count. When the body leaves only paths the loop was entered in it
/// is state-neutral and the context after it is exactly the entry; otherwise
/// the loop is refused if it interpolates (iteration two would place that
/// interpolation differently) and leaves `MarkupContext.unknown` behind it if
/// it does not, so the next interpolation anywhere after it is refused too.
/// The closure itself is never computed: it would need a second, output-free
/// walker that honours the same forks and quote insertions as this one, and
/// two walkers that must agree is a new bug class in the part of the compiler
/// that decides escaping. The test is therefore "not provably neutral after
/// one pass", which conservatively poisons a body that is in fact a fixpoint
/// (`@for i in xs { <!-- }`) — markup that is broken by construction anyway.
///
/// An interpolation where an element's name belongs (`<{ tag }>`) is refused
/// outright with `CodegenError.interpolationAsElementName`: no quoting helps,
/// because the escaper's five entities leave letters, spaces and `=` alone.
///
/// ### Layouts and slots
///
/// A header declaring `children: Slot` makes the struct a `Layout`, with
/// `var children: Slot = .empty` emitted after every other prop wherever the
/// header declares it, so the synthesized memberwise init always ends in a
/// defaulted `children:` (ADR 0004). `@children` emits exactly
/// `children.render(into: &buffer, context: context)` — buffer-passing, no
/// intermediate `String` — and is `CodegenError.undeclaredChildren` without
/// that declaration. A slot emits markup rather than an escaped value, so it
/// is legal only where *every* path is in element text
/// (`MarkupContext.isElementText`), not merely where an interpolation would be
/// plain: in an attribute value (quoted too), a tag, a comment, `<script>`, a
/// text element such as `<title>`, after arms or a loop that leave the markup
/// elsewhere, or inside a loop body that does not return to it (iteration two
/// would enter the body elsewhere, the same rule that refuses an interpolation
/// there) it is `CodegenError.childrenOutsideContent`. It does not
/// move the context: the slot's own markup is judged in its own file.
///
/// A layout's type name has a namespace — `layouts/public.html` derives
/// `Layouts.Public` (`TemplateTypeName`) — so its struct is emitted inside
/// `extension Layouts { … }`, extending the case-less enum CumulusView
/// declares, one level to the right with its pragmas still at column 0.
///
/// `@layout(expr)` wraps the whole body: `var layout = expr`, then
/// `layout.children = Slot { buffer, context in … }` holding the walk over
/// every top-level node, then `layout.render(into:context:)`. The closure's
/// parameters shadow `render`'s, which is what keeps every emitted statement
/// unchanged inside it. The `@layout` node itself contributes nothing and does
/// not interrupt a text run, exactly like the header, and the markup is scanned
/// from element text as a bare page's is. A declared slot with no `@children`
/// anywhere is a warning, not an error — see `warnings()`.
///
/// ### Components
///
/// A capitalized tag is a call on the component's generated struct:
/// `<Card title="Recent" limit={ 3 } />` emits
/// `Card(title: "Recent", limit: 3).render(into: &buffer, context: context)`
/// under the tag's pragma. The name is the struct's — `components/card.html`
/// derives the bare `Card` (`TemplateTypeName`) — and every attribute is an
/// argument in source order: `{ expr }` verbatim, a literal as a Swift
/// `String` with no entity decoding. A memberwise init takes its labels in
/// declaration order, so attributes must follow the callee's `@template`
/// header; Swift says so at the tag's line. Rails analogue:
/// `render "card", title: "Recent"` — the divergence is that an unknown
/// component, a wrong prop type, a missing prop and children passed to a
/// slotless component are all Swift compile errors on the emitted call.
///
/// A non-empty body becomes a trailing `children: Slot { buffer, context in … }`
/// argument, compiled into the closure rather than rendered to a `String`; an
/// empty body (`<Card />` or `<Card></Card>`) passes no `children:`, so a
/// slot-declaring component renders its `.empty` default. The body is walked
/// from a fresh markup context — it runs at the callee's `@children`, which is
/// element text — and its exit state is discarded.
///
/// A call renders markup, so it takes `@children`'s placement rule exactly —
/// every path in element text, including inside a loop body that must return
/// there — and is `CodegenError.componentOutsideContent` elsewhere, a
/// commented-out component included. `children` is a slot, not an attribute:
/// `<Card children={ x } />` is `CodegenError.slotPassedAsAttribute`.
///
/// ### Errors are collected
///
/// The walk records a refusal and keeps going rather than stopping at the
/// first, so `errors()` returns every one in the order the walk reaches them
/// and `emit()` throws the first of those. A refused interpolation or
/// `@children` emits nothing and is never scanned — exactly as it was never
/// scanned when refusal meant a throw — so the verdicts after it are the ones
/// the template gets once it is fixed; a refused loop leaves
/// `MarkupContext.unknown` behind it like any other non-neutral loop. The
/// lines of a walk that recorded an error are discarded, so collecting can
/// never emit unsafe Swift. `compile()` is that one walk, returning the errors,
/// the warnings and — only when the errors are empty — the Swift; `emit()` and
/// `errors()` are views of it, and `TemplateCompiler` calls `compile()`.
///
/// ### What `#sourceLocation` can and cannot do
///
/// The pragma is statement-level, so the **line** a Swift error reports is
/// exactly the template line, while the **column** is the column within the
/// generated statement: `{ post.title }` becomes
/// `buffer.text(post.title)`, so a bad member is reported at the column of
/// `post` inside that call, not at the column of `{` in the template.
/// Statements are never padded to fake a column.
///
/// An interpolation whose expression begins on a later line than its `{` is
/// still exact, with no position of its own: the lexer keeps the newlines
/// between the `{` and the expression, so the emitted `buffer.text(` statement
/// spans lines and the expression's line is the pragma's line plus that many
/// newlines, by the Swift compiler's own counting.
///
/// One place the line is approximate too: nothing may sit between `switch x {`
/// and its first `case`, not even a pragma, so a `@switch`'s first arm is
/// mapped by counting on from the `@switch`'s own line rather than by a pragma
/// of its own. Every later arm carries one.
public struct TemplateCodegen: Sendable {
    /// The tree to emit.
    public let ast: TemplateAST
    /// The name of the generated struct, and the namespace it is declared
    /// inside when it has one — `TemplateTypeName.derive` supplies it for a
    /// real view, and it is a parameter so the derivation rule can change (or
    /// be overridden) without touching the emitter.
    public let typeName: TemplateTypeName
    /// The path written into `#sourceLocation(file:)` and the header comment,
    /// as an app developer would see it in a diagnostic. It is escaped as a
    /// string literal in the pragma; the header comment carries it as written.
    public let sourceFile: String

    public init(ast: TemplateAST, typeName: TemplateTypeName, sourceFile: String) {
        self.ast = ast
        self.typeName = typeName
        self.sourceFile = sourceFile
    }

    /// The complete generated Swift file, ending in exactly one newline.
    ///
    /// - Throws: `CodegenError.componentOutsideContent` for a component call
    ///   anywhere but element content; `.slotPassedAsAttribute` for a
    ///   `children=` attribute on one; `.undeclaredChildren` for a `@children` in a
    ///   template that declares no `children: Slot`;
    ///   `.childrenOutsideContent` for one anywhere but element content;
    ///   `.interpolationInsideTag` or `.partialUnquotedAttributeValue` for an
    ///   interpolation inside a tag that is not a whole attribute value;
    ///   `.interpolationInAmbiguousContext` for one whose surrounding markup
    ///   depends on which directive arm ran or on how many loop iterations
    ///   did; `.interpolationAsElementName` for one standing in for an
    ///   element's name or finishing a text element's end tag;
    ///   `.interpolationInComment` and `.interpolationInScript` for one inside
    ///   a comment, DOCTYPE, CDATA section or script;
    ///   `.interpolationInTextElement` for one a text element's two readings
    ///   place differently. When there are several, the first in walk order —
    ///   the first `errors()` returns.
    public func emit() throws(CodegenError) -> String {
        let output = compile()
        guard let swift = output.swift else { throw output.errors[0] }
        return swift
    }

    /// Every refusal `emit()` would throw, in the order the walk reaches them,
    /// or empty when `emit()` succeeds. The walk records a refusal and goes on
    /// rather than stopping at it, so one build reports every interpolation,
    /// `@children` and component call to fix.
    public func errors() -> [CodegenError] {
        compile().errors
    }

    /// Everything one codegen pass produces: the errors, the warnings, and the
    /// Swift when there are no errors.
    public struct Output: Equatable, Sendable {
        /// The complete generated file, or `nil` exactly when `errors` is not
        /// empty — set from the same list, so the two cannot disagree.
        public let swift: String?
        /// Every refusal, in walk order — what `errors()` returns.
        public let errors: [CodegenError]
        /// What `warnings()` returns, reported whether or not there are errors.
        public let warnings: [CodegenWarning]
    }

    /// Runs the walk once and returns its errors, its warnings and — only when
    /// it recorded no error — the generated Swift. This is the call a driver
    /// makes (`TemplateCompiler` does); `emit()` and `errors()` are views of
    /// it for callers that want one part.
    public func compile() -> Output {
        let (lines, errors) = run()
        return Output(
            swift: errors.isEmpty ? lines.joined(separator: "\n") + "\n" : nil,
            errors: errors,
            warnings: warnings()
        )
    }

    /// The walk behind `compile()`. A refused node is recorded and
    /// emits nothing, and — because an interpolation or a `@children` is never
    /// scanned either way — leaves the markup context exactly where a
    /// successful walk would have, so every later verdict is the one it would
    /// be with the refusal fixed. The lines are only meaningful when `errors`
    /// is empty.
    private func run() -> (lines: [String], errors: [CodegenError]) {
        var errors: [CodegenError] = []
        let preamble: [String] = [
            "// Generated by CumulusTemplates from \(sourceFile) — do not edit.",
            "// swift-format-ignore-file",
            "import CumulusView",
            "",
        ]
        var lines: [String] = [
            "struct \(typeName.name): \(declaresChildren ? "Layout" : "Template") {"
        ]
        lines.append(contentsOf: propertyLines())
        lines.append("    func render(into buffer: inout HTMLBuffer, context: RenderContext) {")
        var context = MarkupContext()
        if let layout = layoutNode {
            // The closure's parameters shadow `render`'s own on purpose: an
            // escaping closure cannot capture an `inout`, and the shadowing
            // keeps every statement the walk emits correct inside it. The
            // parser reserves both labels (`TemplateProp.reservedLabels`),
            // so no prop is ever behind the shadow.
            lines.append(pragma(at: layout.position))
            lines.append("\(indentation(2))var layout = \(layout.swift)")
            lines.append("#sourceLocation()")
            lines.append("\(indentation(2))layout.children = Slot { buffer, context in")
            emit(ast.nodes, indent: 3, context: &context, into: &lines, errors: &errors)
            lines.append("\(indentation(2))}")
            lines.append("\(indentation(2))layout.render(into: &buffer, context: context)")
        } else {
            emit(ast.nodes, indent: 2, context: &context, into: &lines, errors: &errors)
        }
        lines.append("    }")
        lines.append("}")
        return (preamble + wrapped(lines), errors)
    }

    /// The struct's lines, inside `extension <namespace> { … }` when the type
    /// name has a namespace (`Layouts.Public`), and untouched otherwise.
    ///
    /// A post-pass rather than a base indent threaded through every emitter,
    /// so the flat path stays byte-identical. Each emitted statement moves one
    /// level right; a `#sourceLocation` pragma stays at column 0, where the
    /// others sit, and an empty line stays empty. Only a statement's first
    /// line moves: the continuation lines of a multi-line `{ expr }` are the
    /// developer's Swift, emitted verbatim, and a multi-line string literal
    /// inside one depends on their indentation.
    private func wrapped(_ lines: [String]) -> [String] {
        guard let namespace = typeName.namespace else { return lines }
        let body = lines.map { line in
            line.isEmpty || line.hasPrefix("#sourceLocation") ? line : indentation(1) + line
        }
        return ["extension \(namespace) {"] + body + ["}"]
    }

    /// What `emit()` compiles without complaint but is probably a mistake.
    /// Pure and non-throwing; `compile()` returns these beside the errors and
    /// the Swift.
    ///
    /// Today the one warning is ADR 0004's: a header declaring
    /// `children: Slot` with no `@children` anywhere in the template —
    /// counting every lexical occurrence, inside directive arms and component
    /// bodies included — reported at the `children` prop.
    public func warnings() -> [CodegenWarning] {
        guard let slot = ast.header?.first(where: { $0.label == Self.childrenLabel }) else {
            return []
        }
        return Self.containsChildren(in: ast.nodes) ? [] : [.unusedChildren(position: slot.position)]
    }

    /// Whether a subtree holds a `@children`, recursing through directives,
    /// their arms and component bodies.
    private static func containsChildren(in nodes: [TemplateNode]) -> Bool {
        nodes.contains { node in
            switch node.kind {
            case .children:
                return true
            case .directive(_, _, let children, let elseBranch):
                return containsChildren(in: children) || containsChildren(in: elseBranch)
            case .component(_, _, let children):
                return containsChildren(in: children)
            case .text, .interpolation, .header, .layout:
                return false
            }
        }
    }

    private static func containsChildren(in branch: ElseBranch?) -> Bool {
        switch branch {
        case nil:
            return false
        case .elseIf(_, let children, let next, _):
            return containsChildren(in: children) || containsChildren(in: next)
        case .elseBlock(let children, _):
            return containsChildren(in: children)
        }
    }

    /// The template's `@layout(…)`: its pass-through Swift, and the position
    /// its pragma carries. The parser allows at most one, at top level.
    private var layoutNode: (swift: String, position: SourcePosition)? {
        for node in ast.nodes {
            if case .layout(let swift) = node.kind { return (swift, node.position) }
        }
        return nil
    }

    /// Whether the header declares the `children` slot. The parser already
    /// refuses a `children` prop of any type but `Slot`
    /// (`ParseError.reservedPropName`), so the label alone decides.
    private var declaresChildren: Bool {
        ast.header?.contains { $0.label == Self.childrenLabel } ?? false
    }

    private static let childrenLabel = "children"

    /// One `let` per prop, each under a pragma carrying that prop's own line,
    /// then a single reset so the `render` below maps to the generated file.
    /// A headerless template — most of the corpus — emits nothing here.
    ///
    /// `children` is the exception: a `var` defaulted to `.empty`, which the
    /// synthesized memberwise init turns into a defaulted parameter, emitted
    /// after every other prop wherever the header declares it — so the init
    /// always ends in `children: Slot = .empty`, which a component call site
    /// compiled in another file can rely on without seeing the header.
    private func propertyLines() -> [String] {
        guard let props = ast.header, !props.isEmpty else { return [] }

        var lines: [String] = []
        for prop in props where prop.label != Self.childrenLabel {
            lines.append(pragma(at: prop.position))
            lines.append("    let \(prop.label): \(prop.type)")
        }
        for prop in props where prop.label == Self.childrenLabel {
            lines.append(pragma(at: prop.position))
            lines.append("    var \(prop.label): \(prop.type) = .empty")
        }
        lines.append("#sourceLocation()")
        lines.append("")
        return lines
    }

    // MARK: Body

    /// Walks a sibling list, coalescing runs of text into single literal
    /// appends and emitting one statement per other node.
    ///
    /// A `@template(…)` header contributes nothing here — its props are the
    /// struct's stored properties — and it deliberately does not interrupt a
    /// text run, so the newline before it and the markup after it become one
    /// `raw`. A `@layout(…)` is the same: `emit()` has already wrapped the
    /// whole walk in the layout's slot.
    private func emit(
        _ nodes: [TemplateNode],
        indent: Int,
        insideSwitch: Bool = false,
        context: inout MarkupContext,
        into lines: inout [String],
        errors: inout [CodegenError]
    ) {
        var pending = ""
        // A `@switch`'s arms are its children, so their fork and join happen
        // here rather than in `emit(keyword:…)`: emitting them one list at a
        // time would lose the "nothing before the first case" rule.
        let switchEntry = context
        var switchJoin: MarkupContext?

        for (index, node) in nodes.enumerated() {
            switch node.kind {
            case .text(let value):
                pending += value
                context.scan(value)
            case .header, .layout:
                continue
            case .children:
                guard declaresChildren else {
                    errors.append(.undeclaredChildren(position: node.position))
                    continue
                }
                // A slot emits markup, not an escaped value, so `verdict`'s
                // `.plain` — which a quoted value and a `<title>` also get — is
                // not enough: every path has to be in element text.
                guard context.isElementText else {
                    errors.append(.childrenOutsideContent(position: node.position))
                    continue
                }
                // No scan: the slot's own markup is judged when its template
                // is compiled, from element text, and — like every template —
                // is assumed to end there, which is the only state `@children`
                // is accepted in.
                flush(&pending, indent: indent, into: &lines)
                lines.append(pragma(at: node.position))
                lines.append("\(indentation(indent))children.render(into: &buffer, context: context)")
                lines.append("#sourceLocation()")
            case .component(let name, let attributes, let children):
                // A component renders markup, so it asks `@children`'s question
                // — every path in element text — and, like `@children`, is not
                // scanned: its markup is judged in its own file, and the only
                // exit consistent with accepting it is element text.
                guard context.isElementText else {
                    errors.append(.componentOutsideContent(name: name, position: node.position))
                    continue
                }
                if let slot = attributes.first(where: { $0.name == Self.childrenLabel }) {
                    errors.append(.slotPassedAsAttribute(component: name, position: slot.position))
                    continue
                }
                flush(&pending, indent: indent, into: &lines)
                emitCall(
                    name: name,
                    attributes: attributes,
                    children: children,
                    at: node.position,
                    indent: indent,
                    into: &lines,
                    errors: &errors
                )
            case .interpolation(let swift):
                let (quoted, refusal) = needsQuotes(context.verdict, at: node.position)
                if let refusal {
                    // Recorded, never scanned: the context stays where an
                    // accepted interpolation's would, so what follows is
                    // judged as it will be once this one is fixed.
                    errors.append(refusal)
                    continue
                }
                if quoted {
                    // The run ends in `name=` plus any whitespace; the opening
                    // quote belongs to that literal, not to a second append.
                    pending += "\""
                    context.scan("\"")
                }
                flush(&pending, indent: indent, into: &lines)
                lines.append(pragma(at: node.position))
                lines.append("\(indentation(indent))buffer.text(\(swift))")
                lines.append("#sourceLocation()")
                if quoted {
                    // Seeded, not flushed: the closing quote coalesces with
                    // whatever markup follows, and is flushed alone at the end
                    // of the block when an `@if` opened the attribute.
                    pending += "\""
                    context.scan("\"")
                    if let refusal = requireValueEnds(after: node, in: nodes, at: index) {
                        errors.append(refusal)
                    }
                }
            case .directive(let keyword, let condition, let children, let elseBranch):
                flush(&pending, indent: indent, into: &lines)
                // Each `@case` / `@default` arm runs from the state the
                // `@switch` was entered in; only one of them runs at runtime.
                var arm = insideSwitch ? switchEntry : context
                emit(
                    keyword: keyword,
                    condition: condition,
                    children: children,
                    elseBranch: elseBranch,
                    at: node.position,
                    indent: indent,
                    // Nothing at all — not even a pragma — may sit between
                    // `switch x {` and its first `case`.
                    positioned: !(insideSwitch && index == 0),
                    context: &arm,
                    into: &lines,
                    errors: &errors
                )
                if insideSwitch {
                    switchJoin = switchJoin?.union(arm) ?? arm
                } else {
                    context = arm
                }
            }
        }
        flush(&pending, indent: indent, into: &lines)
        // Swift's `switch` is exhaustive and the parser lets nothing but arms
        // inside one, so there is no implicit "no arm ran" path to join — and
        // an arm-less `@switch`, which would leave `switchJoin` nil, is not a
        // tree the parser can produce.
        if let switchJoin { context = switchJoin }
    }

    /// Emits one component call: an initializer on the component's generated
    /// struct, one argument per attribute in source order, then
    /// `.render(into:context:)`. A non-empty body becomes a trailing
    /// `children: Slot { buffer, context in … }` — the last parameter of every
    /// slot-declaring struct's memberwise init — whose parameters shadow the
    /// caller's exactly as `@layout`'s closure does.
    ///
    /// The body is walked from a fresh `MarkupContext`: the closure runs at the
    /// callee's `@children`, which the callee's own compilation has proved is
    /// element text. Its exit state is discarded, and its refusals are
    /// recorded beside the caller's.
    private func emitCall(
        name: String,
        attributes: [ComponentAttribute],
        children: [TemplateNode],
        at position: SourcePosition,
        indent: Int,
        into lines: inout [String],
        errors: inout [CodegenError]
    ) {
        var arguments = attributes.map { attribute in
            switch attribute.value {
            case .expression(let swift): return "\(attribute.name): \(swift)"
            case .literal(let text): return "\(attribute.name): \(Self.literal(text))"
            }
        }
        lines.append(pragma(at: position))
        guard !children.isEmpty else {
            let call = "\(name)(\(arguments.joined(separator: ", ")))"
            lines.append("\(indentation(indent))\(call).render(into: &buffer, context: context)")
            lines.append("#sourceLocation()")
            return
        }
        arguments.append("\(Self.childrenLabel): Slot { buffer, context in")
        lines.append("\(indentation(indent))\(name)(\(arguments.joined(separator: ", "))")
        lines.append("#sourceLocation()")
        var body = MarkupContext()
        emit(children, indent: indent + 1, context: &body, into: &lines, errors: &errors)
        lines.append("\(indentation(indent))}).render(into: &buffer, context: context)")
    }

    /// Whether an interpolation in this markup position needs quotes around
    /// it — and the fence that refuses the positions no quoting can rescue.
    ///
    /// - Returns: `quoted` is `true` when the interpolation is a whole unquoted attribute
    ///   value on every path, which codegen quotes; `false` for element text,
    ///   already-quoted values and the content of `<title>`, `<textarea>`,
    ///   `<style>` and similar elements with no end tag in progress, all of
    ///   which are emitted exactly as they were before this rule existed.
    ///   `refusal` is the error for a position no quoting can rescue, in which
    ///   case `quoted` is meaningless.
    private func needsQuotes(
        _ verdict: MarkupContext.Verdict,
        at position: SourcePosition
    ) -> (quoted: Bool, refusal: CodegenError?) {
        switch verdict {
        case .plain:
            return (false, nil)
        case .quoted:
            return (true, nil)
        case .refuse(.script):
            // `<script>var mode = '{ theme }'`: nothing is judged inside a
            // script, and after one containing `<!--` nothing is judged at all.
            return (false, .interpolationInScript(position: position))
        case .refuse(.comment):
            // `<!-- { x } -->` with `x = "--"`: the value finishes the closer
            // together with the `>` after it.
            return (false, .interpolationInComment(position: position))
        case .refuse(.tag), .refuse(.unquotedValue):
            // `<div { attrs }>` and `<a href=/t/{ slug }>`: a space in the
            // value adds an attribute, and no escaper stops that.
            return (false, .interpolationInsideTag(position: position))
        case .refuse(.elementName):
            // `<{ tag }>`, `<h{ level }>` and `</tit{ x }`: the escaper leaves
            // letters, spaces, `=` and `/` alone, so a value here can spell or
            // finish a whole tag.
            return (false, .interpolationAsElementName(position: position))
        case .refuse:
            // No path refuses in a plain, quoted or ambiguous state; if one
            // ever did, refusing is the safe direction.
            return (false, .interpolationInAmbiguousContext(position: position))
        case .ambiguous(.textElement):
            // A text element's content read as text and as markup (inline
            // SVG) places the interpolation differently.
            return (false, .interpolationInTextElement(position: position))
        case .ambiguous(.arms):
            // The arms of a directive left the markup in different places, so
            // there is no one answer: quoting would be wrong on some paths and
            // plain emission on others.
            return (false, .interpolationInAmbiguousContext(position: position))
        }
    }

    /// An auto-quoted value must be the whole value: the closing quote codegen
    /// inserts has to land where the value really ends. Anything but the end
    /// of the block, or text beginning with whitespace, `>` or `/>`, means it
    /// would not. Returns the refusal, or `nil` when the value ends there.
    private func requireValueEnds(
        after node: TemplateNode,
        in nodes: [TemplateNode],
        at index: Int
    ) -> CodegenError? {
        let next = nodes.indices.contains(index + 1) ? nodes[index + 1] : nil
        guard let next else { return nil }
        // Scalars, not characters: `\r\n` is one grapheme cluster equal to
        // neither `"\r"` nor `"\n"`, and a value ended by a Windows line break
        // is ordinary markup.
        guard case .text(let value) = next.kind, let first = value.unicodeScalars.first else {
            return .partialUnquotedAttributeValue(position: node.position)
        }

        let ends =
            first == " " || first == "\t" || first == "\n" || first == "\r" || first == "\u{0C}"
            || first == ">" || value.hasPrefix("/>")
        guard ends else {
            return .partialUnquotedAttributeValue(position: node.position)
        }
        return nil
    }

    /// Emits one control-flow directive: the Swift keyword, the developer's
    /// clause verbatim, and the block. `@case` and `@default` are the
    /// exception to "one node, one block" — Swift's `switch` labels have no
    /// braces, and they only ever appear as a `@switch`'s direct children
    /// (`ParseError.caseOutsideSwitch`).
    private func emit(
        keyword: DirectiveKeyword,
        condition: String,
        children: [TemplateNode],
        elseBranch: ElseBranch?,
        at position: SourcePosition,
        indent: Int,
        positioned: Bool = true,
        context: inout MarkupContext,
        into lines: inout [String],
        errors: inout [CodegenError]
    ) {
        switch keyword {
        case .case, .default:
            let label = keyword == .case ? "case \(condition):" : "default:"
            // A later arm's pragma is legal because it lands in the previous
            // arm's statement list; the *first* arm has no such home, so it
            // inherits the line counted on from the `switch` above it.
            if positioned { lines.append(pragma(at: position)) }
            lines.append(indentation(indent) + label)
            lines.append("#sourceLocation()")

            let before = lines.count
            emit(children, indent: indent + 1, context: &context, into: &lines, errors: &errors)
            // Swift rejects an empty case label; this is the one statement
            // codegen writes that the template did not.
            if lines.count == before { lines.append(indentation(indent + 1) + "break") }
        case .if, .for, .while, .switch, .else:
            // `.else` is unreachable from `Parser`, which folds every arm into
            // its `@if` and rejects the rest as `ParseError.danglingElse` or
            // `ParseError.elseSeparatedFromIf`. A
            // hand-built tree that holds one emits `else … {` verbatim like
            // every other clause, so the Swift compiler rejects it at the
            // template's own line rather than crashing the emitter.
            lines.append(pragma(at: position))
            lines.append(indentation(indent) + "\(keyword.rawValue) \(condition) {")
            // A `switch` body may hold nothing but case labels — even a
            // `#sourceLocation` there is "a statement not covered by a case" —
            // so the reset waits for the first `@case`, which emits its own
            // pragma pair. Nothing is emitted in between, so no line moves.
            if keyword != .switch { lines.append("#sourceLocation()") }

            // Every arm is scanned from the state the directive was entered
            // in, because at runtime exactly one of them runs — a loop body
            // runs zero or more times — and the states they leave are joined.
            let entry = context
            var body = entry
            emit(
                children,
                indent: indent + 1,
                insideSwitch: keyword == .switch,
                context: &body,
                into: &lines,
                errors: &errors
            )

            switch keyword {
            case .switch:
                // The arms were already joined by the walk over the children.
                context = body
            case .for, .while:
                if body.isSubset(of: entry) {
                    // State-neutral: one pass leaves only paths the loop was
                    // entered in, so by induction every iteration count does,
                    // and zero iterations leave `entry` itself.
                    context = entry
                } else if let hazard = Self.firstHazard(in: children) {
                    // Iteration two enters the body in the state iteration one
                    // left, so an interpolation or a `@children` inside it was
                    // decided against a state that only holds on the first pass.
                    switch hazard {
                    case .interpolation(let position):
                        errors.append(.interpolationInAmbiguousContext(position: position))
                    case .children(let position):
                        errors.append(.childrenOutsideContent(position: position))
                    case .component(let name, let position):
                        errors.append(.componentOutsideContent(name: name, position: position))
                    }
                    // Exactly what the branch below leaves: the states after a
                    // refused loop are no better known than after any other
                    // non-neutral one, so everything after it stays refused.
                    context = .unknown
                } else {
                    // The states after the loop are the closure of the body
                    // over every iteration count, which this scanner does not
                    // compute; anything interpolated later is refused rather
                    // than decided against a state no path is in.
                    context = .unknown
                }
            default:
                var join = body
                emit(elseBranch, indent: indent, entry: entry, join: &join, into: &lines, errors: &errors)
                // The arm the template did not write: with no terminal
                // `@else`, "no arm ran" leaves the directive's entry state.
                if !Self.hasTerminalElse(elseBranch) { join = join.union(entry) }
                context = join
            }
            lines.append(indentation(indent) + "}")
        }
    }

    /// Whether an `@if` chain ends in an `@else` — if it does not, one runtime
    /// path skips the whole chain.
    private static func hasTerminalElse(_ branch: ElseBranch?) -> Bool {
        switch branch {
        case nil: return false
        case .elseBlock: return true
        case .elseIf(_, _, let next, _): return hasTerminalElse(next)
        }
    }

    /// A node whose emission is decided against the markup context it is
    /// reached in, and so is placed differently by a loop iteration that
    /// enters its body in another state.
    private enum Hazard {
        /// `{ expr }` — refused as `interpolationInAmbiguousContext`.
        case interpolation(SourcePosition)
        /// `@children` — refused as `childrenOutsideContent`.
        case children(SourcePosition)
        /// `<Card …>` — refused as `componentOutsideContent`.
        case component(name: String, position: SourcePosition)
    }

    /// The first interpolation, `@children` or component call in a subtree, in
    /// source order, recursing through nested directives and their arms. The
    /// loop rule reports there, because that is the node a second iteration
    /// would place differently. One walker for every kind, so the escaped-value
    /// rule and the markup-emitter rule cannot drift apart. A component's body
    /// is not searched: it is scanned from a fresh context on every iteration,
    /// so it is no part of the loop's closure.
    private static func firstHazard(in nodes: [TemplateNode]) -> Hazard? {
        for node in nodes {
            switch node.kind {
            case .interpolation:
                return .interpolation(node.position)
            case .children:
                return .children(node.position)
            case .directive(_, _, let children, let elseBranch):
                if let found = firstHazard(in: children) { return found }
                if let found = firstHazard(in: elseBranch) { return found }
            case .component(let name, _, _):
                return .component(name: name, position: node.position)
            case .text, .header, .layout:
                continue
            }
        }
        return nil
    }

    private static func firstHazard(in branch: ElseBranch?) -> Hazard? {
        switch branch {
        case nil:
            return nil
        case .elseIf(_, let children, let next, _):
            return firstHazard(in: children) ?? firstHazard(in: next)
        case .elseBlock(let children, _):
            return firstHazard(in: children)
        }
    }

    /// Emits the tail of an `@if` chain. Each arm closes the previous block on
    /// its own line — `} else if b {` — under a pragma carrying the arm's own
    /// position, never the `@if`'s.
    ///
    /// Every arm is scanned from `entry`, the state the `@if` was entered in,
    /// and adds the state it leaves to `join`: the markup after the chain has
    /// to be safe whichever arm ran.
    private func emit(
        _ branch: ElseBranch?,
        indent: Int,
        entry: MarkupContext,
        join: inout MarkupContext,
        into lines: inout [String],
        errors: inout [CodegenError]
    ) {
        switch branch {
        case nil:
            return
        case .elseIf(let condition, let children, let next, let position):
            lines.append(pragma(at: position))
            lines.append(indentation(indent) + "} else if \(condition) {")
            lines.append("#sourceLocation()")
            var arm = entry
            emit(children, indent: indent + 1, context: &arm, into: &lines, errors: &errors)
            join = join.union(arm)
            emit(next, indent: indent, entry: entry, join: &join, into: &lines, errors: &errors)
        case .elseBlock(let children, let position):
            lines.append(pragma(at: position))
            lines.append(indentation(indent) + "} else {")
            lines.append("#sourceLocation()")
            var arm = entry
            emit(children, indent: indent + 1, context: &arm, into: &lines, errors: &errors)
            join = join.union(arm)
        }
    }

    /// Writes the accumulated text run as one `buffer.raw` literal. Static
    /// chunks are `StaticString` literals — the XSS fence — so a run is never
    /// hoisted into a variable, however long it gets (ADR 0002).
    private func flush(_ pending: inout String, indent: Int, into lines: inout [String]) {
        defer { pending = "" }
        guard !pending.isEmpty else { return }
        lines.append("\(indentation(indent))buffer.raw(\(Self.literal(pending)))")
    }

    /// Encodes `text` as a single-line Swift string literal. Not a raw
    /// literal (`#"…"#`): HTML can contain `"#`. Not a multi-line literal:
    /// one statement per line keeps the `#sourceLocation` bookkeeping exact.
    private static func literal(_ text: String) -> String {
        var result = "\""

        for scalar in text.unicodeScalars {
            switch scalar {
            case "\\": result += "\\\\"
            case "\"": result += "\\\""
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case "\0": result += "\\0"
            case let control where control.value < 0x20 || control.value == 0x7F:
                result += "\\u{\(hex(control.value))}"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }

    /// Two-digit uppercase hex, spelled out because `CumulusTemplates`
    /// imports nothing — not even Foundation.
    private static func hex(_ value: UInt32) -> String {
        let digits = Array("0123456789ABCDEF")
        return String([digits[Int(value >> 4) & 0xF], digits[Int(value) & 0xF]])
    }

    private func indentation(_ indent: Int) -> String {
        String(repeating: "    ", count: indent)
    }

    private func pragma(at position: SourcePosition) -> String {
        "#sourceLocation(file: \(Self.literal(sourceFile)), line: \(position.line))"
    }
}
