/// One node of a parsed template, plus where its opening token sat in the
/// source.
///
/// The ERB analogue is the compiler's buffer-append sequence — but ERB has no
/// tree at all: it rewrites `<% if %>` into ruby text and lets ruby's own
/// parser find the structure. Cumulus cannot, because the target language is
/// compiled: a layout's body must become a `Slot` closure and a component's
/// children must nest inside its call, so the nesting has to exist before
/// codegen runs (ADR 0002, ADR 0004).
///
/// The position is the position of the token that *opened* the node — the `<`
/// of a component, the `@` of a directive, the `{` of an interpolation, the
/// first character of a text run — never a position computed by arithmetic.
/// #8 formats diagnostics from these numbers and codegen emits them into
/// `#sourceLocation`, so they are as much of the contract as the shape is.
public struct TemplateNode: Equatable, Sendable {
    public let kind: NodeKind
    /// Where the node's first character sits in the template.
    public let position: SourcePosition

    public init(kind: NodeKind, position: SourcePosition) {
        self.kind = kind
        self.position = position
    }
}

/// What a `TemplateNode` is.
///
/// Every Swift payload is raw template source, carried verbatim from the
/// token the lexer captured it in: the parser structures, it never interprets
/// the Swift. The Swift compiler type-checks it downstream, at the template
/// line, through `#sourceLocation`.
public indirect enum NodeKind: Equatable, Sendable {
    /// HTML passed through verbatim, with `\{` / `\}` already unescaped.
    case text(String)
    /// `{ expr }` — the Swift expression source. The ERB analogue is `<%= %>`;
    /// the divergence is that escaping is decided by the value's type, not by
    /// the tag (ADR 0002).
    case interpolation(swift: String)
    /// `@if user.isAdmin { … }` — a control-flow block. `condition` is the
    /// literal Swift between the keyword and the `{`, `children` is the block
    /// body, and `elseBranch` is the rest of an `@if` / `@else if` / `@else`
    /// chain, which the parser folds into this one node. Only `.if` ever
    /// carries an `elseBranch`; `@case` and `@default` appear only as the
    /// direct children of a `@switch`.
    case directive(
        keyword: DirectiveKeyword,
        condition: String,
        children: [TemplateNode],
        elseBranch: ElseBranch?
    )
    /// `<Card title="Recent"> … </Card>` — a call to another template. The
    /// Rails analogue is `render "card" do … end`; the divergence is that the
    /// props are typed and the children are a `Slot` (ADR 0004). A
    /// self-closing tag is this case with empty `children`.
    case component(name: String, attributes: [ComponentAttribute], children: [TemplateNode])
    /// `@template(post: Post, children: Slot)` — the template's typed
    /// contract. The Rails analogue is `locals:` magic comments.
    case header(props: [TemplateProp])
    /// `@layout(Layouts.Public(title: post.title))` — the raw Swift that
    /// constructs the layout. The Rails analogue is `layout "public"`.
    case layout(swift: String)
    /// `@children` — renders the slot this template declared (ADR 0004). The
    /// Rails analogue is `yield`.
    case children
    /// `@slot(head)` — renders the named slot a `head: Slot?` prop declares
    /// (ADR 0009); an unfilled slot renders nothing. The Rails analogue is
    /// `yield :head`; the divergence is that the name is a declared, typed
    /// member, not a symbol key.
    case slot(name: String)
    /// `@fill(head) { … }` — fills a layout's named slot from a page: the
    /// slot's name and the markup it renders (ADR 0009). Legal only at the
    /// top level, between `@layout(…)` and the body — codegen enforces the
    /// placement. The Rails analogue is `content_for :head do … end`.
    case fill(name: String, children: [TemplateNode])
}

/// The tail of an `@if` chain, modelled so illegal states cannot be built.
///
/// `.elseBlock` carries no `next`, so an `@else` followed by another arm is
/// unrepresentable rather than merely undocumented, and codegen never has to
/// re-derive which arm is terminal. The ERB analogue is `<% elsif %>` /
/// `<% else %>`, which ERB leaves flat for ruby to re-parse.
///
/// `condition` on `.elseIf` is the clause *after* the `if`: `@else if
/// isPreview` yields `"isPreview"`, so codegen writes `else if isPreview {`.
/// An `@else` whose clause does not begin with `if` never becomes an arm at
/// all: the parser refuses it (`ParseError.malformedElseClause`) rather than
/// keep it as a condition and emit an `if` the source never wrote. An
/// `@else if` with an empty condition does reach here, as `.elseIf(condition:
/// "")`, and is the Swift compiler's to reject — where an expression-level
/// fault belongs (ADR 0002). Its error lands on the template's *line* (the
/// arm's own pragma); the *column* is the generated `} else if  {`'s, as for
/// every template expression error (`TemplateCodegen`, "What
/// `#sourceLocation` can and cannot do"). `SourceLocationTests` proves the
/// line with `swiftc`.
public indirect enum ElseBranch: Equatable, Sendable {
    /// `@else if isPreview { … }`, possibly followed by another arm.
    case elseIf(
        condition: String,
        children: [TemplateNode],
        next: ElseBranch?,
        position: SourcePosition
    )
    /// `@else { … }` — the terminal arm.
    case elseBlock(children: [TemplateNode], position: SourcePosition)

    /// Where the arm's `@else` sits, which is the line a diagnostic about the
    /// arm must point at — never the `@if`'s.
    public var position: SourcePosition {
        switch self {
        case .elseIf(_, _, _, let position), .elseBlock(_, let position):
            return position
        }
    }
}

/// One typed prop passed at a component call site: `title="Recent"` or
/// `limit={ 3 }`.
///
/// The Rails analogue is a `render` locals hash entry; the divergence is that
/// there is no bare boolean attribute — props are typed, so every attribute
/// carries a value. The position is the attribute name's, so #8 can put a
/// caret on the attribute rather than on the tag.
public struct ComponentAttribute: Equatable, Sendable {
    public let name: String
    public let value: ComponentAttributeValue
    public let position: SourcePosition

    public init(name: String, value: ComponentAttributeValue, position: SourcePosition) {
        self.name = name
        self.value = value
        self.position = position
    }
}
