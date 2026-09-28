/// Lexical tokens for the Cumulus template language — the locked syntax of
/// docs/adr/0002 and docs/adr/0004.
///
/// Every Swift payload is raw template source, captured verbatim: the lexer
/// delimits, it never interprets. The ERB analogue is the `<% %>` / `<%= %>`
/// scanner event pair, split here into one case per construct because Cumulus
/// has no second expression language to disambiguate at parse time.
public enum TokenKind: Equatable, Sendable {
    /// HTML passed through verbatim, with `\{` / `\}` already unescaped.
    case text(String)
    /// `{ expr }` — the Swift expression source, whitespace-trimmed except that
    /// leading newlines are kept, so the expression's line survives codegen:
    /// `{` then `post.title` on the next line is `"\npost.title"`.
    case interpolation(String)
    /// `@template(post: Post, children: Slot)` — the raw prop list, exactly as
    /// written, plus where that list starts. The ERB analogue is `locals:`
    /// magic comments; here it is the template's complete typed contract
    /// (ADR 0002).
    case templateHeader(RawSwift)
    /// `@layout(Layouts.Public(title: post.title))` — the raw Swift that
    /// constructs the layout, plus where that Swift starts. The Rails
    /// analogue is `layout "public"`.
    case layout(RawSwift)
    /// `@children` — renders the slot this template declared (ADR 0004). The
    /// Rails analogue is `yield`.
    case children
    /// `@slot(head)` — renders the named slot a `head: Slot?` prop declares
    /// (ADR 0009): the raw name, plus where it starts. The Rails analogue is
    /// `yield :head`.
    case slot(RawSwift)
    /// `@fill(head)` — the opening of a block that fills a layout's named
    /// slot (ADR 0009): the raw name, plus where it starts. The lexer emits
    /// `blockOpen` after it, and the block's `}` is a `blockClose`. The Rails
    /// analogue is `content_for :head do`.
    case fill(RawSwift)
    /// `@if let user = currentUser` — the keyword and the literal Swift
    /// between it and the block's `{`, whitespace-trimmed. `@else` alone
    /// carries an empty control clause, `@else if x` carries `if x`.
    /// The ERB analogue is `<% if … %>`; Swift itself type-checks the clause.
    case directive(keyword: DirectiveKeyword, control: String)
    /// The `{` that opens a directive's block, or a `@fill`'s.
    case blockOpen
    /// The `}` that closes a directive's block. The ERB analogue is `<% end %>`.
    case blockClose
    /// `<Card` — a capitalized tag naming another template. The Rails
    /// analogue is `render "card"`; the divergence is that props are typed.
    case componentOpen(name: String)
    /// `title={ post.title }` or `title="Recent"` on a component tag.
    case componentAttribute(name: String, value: ComponentAttributeValue)
    /// The `>` or `/>` that ends a component's opening tag. Self-closing
    /// means the component gets no children (an empty `Slot`, ADR 0004).
    case componentTagEnd(selfClosing: Bool)
    /// `</Card>`.
    case componentClose(name: String)
}

/// One token plus where it started in the template.
///
/// The ERB analogue is a scanner event; the divergence is that Cumulus keeps
/// the position on every token because generated Swift is mapped back to
/// template lines with `#sourceLocation`.
public struct Token: Equatable, Sendable {
    public let kind: TokenKind
    /// Where the token's first character sits in the template.
    public let position: SourcePosition

    public init(kind: TokenKind, position: SourcePosition) {
        self.kind = kind
        self.position = position
    }
}

/// A Swift payload captured from an `@…(…)` argument list, with the position
/// of its first character.
///
/// `Token.position` is where the *construct* starts — the `@` of
/// `@template(` — which is the line a diagnostic about the header names. The
/// payload can start somewhere else entirely: the argument list is trimmed, so
/// a header written across several lines has its first prop on a later line
/// than its `@`. Only the lexer's `Cursor` knows where that is, so it records
/// it here rather than leaving the parser to recompute it from a character
/// count, which is only right for a single-line header.
///
/// There is no Rails analogue: ERB positions a tag, not the source inside it.
public struct RawSwift: Equatable, Sendable {
    /// The captured Swift, whitespace-trimmed.
    public let source: String
    /// Where `source`'s first character sits in the template.
    public let position: SourcePosition

    public init(source: String, position: SourcePosition) {
        self.source = source
        self.position = position
    }
}

/// What a component attribute was given.
///
/// There is no bare boolean attribute: props are typed, so every attribute
/// carries a value — Swift source in braces, or a quoted HTML literal that
/// codegen passes as a `String`.
public enum ComponentAttributeValue: Equatable, Sendable {
    /// `comment={ c }` — raw Swift, whitespace-trimmed.
    case expression(String)
    /// `title="Recent"` — the literal text between the quotes, verbatim.
    case literal(String)
}
