/// Turns a token stream into a tree.
///
/// The ERB analogue is `ERB::Compiler`'s pass over its scanner events — the
/// divergence is that ERB emits ruby text and lets ruby find the structure,
/// while Cumulus must know the structure *before* it emits Swift: a layout's
/// body becomes a closure, a component's children become a `Slot` (ADR 0004).
///
/// The parser is pure structure. It never looks inside a captured Swift
/// payload — the lexer already delimited those verbatim — it resolves no
/// component names and checks no types; unknown components and wrong prop
/// types are the Swift compiler's job downstream, at the template line,
/// through `#sourceLocation` (ADR 0002).
public struct Parser: Sendable {
    public let tokens: [Token]

    public init(tokens: [Token]) {
        self.tokens = tokens
    }

    /// Parses the whole template and stops at the first construct that does
    /// not nest, for the reason `Lexer.tokenize()` gives — see
    /// `TemplateCompiler`, which owns the collect-or-stop decision per stage.
    public func parse() throws(ParseError) -> TemplateAST {
        var reader = TokenReader(tokens: tokens)
        return TemplateAST(nodes: try reader.parseTopLevel())
    }
}

/// The mutable walk behind `Parser`, kept separate so the public type stays an
/// immutable value — the same split `Lexer` makes with `TemplateScanner`.
private struct TokenReader {
    let tokens: [Token]
    private var index = 0
    /// How many blocks and component tags enclose the cursor. `@template` and
    /// `@layout` are legal only at zero.
    private var depth = 0
    private var hasHeader = false
    private var hasLayout = false

    init(tokens: [Token]) {
        self.tokens = tokens
    }

    // MARK: Reading

    private var current: Token? { index < tokens.count ? tokens[index] : nil }

    private mutating func advance() { index += 1 }

    // MARK: Nodes

    mutating func parseTopLevel() throws(ParseError) -> [TemplateNode] {
        try parseNodes(in: .topLevel)
    }

    /// What the node list being parsed sits inside, which decides what ends
    /// it, and what a closer that does not belong to it means.
    private enum Context {
        case topLevel
        case block(keyword: DirectiveKeyword, position: SourcePosition)
        /// Directly inside a `@switch`, where only `@case` and `@default` may
        /// appear — the one rule Swift itself forces.
        case switchBody(keyword: DirectiveKeyword, position: SourcePosition)
        case componentChildren(name: String, position: SourcePosition)
        /// The body of a `@fill(name) { … }` (ADR 0009).
        case fill(name: String, position: SourcePosition)

        var isSwitchBody: Bool {
            if case .switchBody = self { return true }
            return false
        }
    }

    /// The constructs enclosing the cursor, so a closer that crosses them can
    /// name the construct it violated rather than the one it was written in.
    private var openBlocks: [(keyword: DirectiveKeyword, position: SourcePosition)] = []
    private var openComponents: [(name: String, position: SourcePosition)] = []

    private mutating func parseNodes(in context: Context) throws(ParseError) -> [TemplateNode] {
        var nodes: [TemplateNode] = []

        while let token = current {
            switch token.kind {
            case .text(let value):
                advance()
                // Text directly inside a `@switch` would become a buffer
                // append between `switch x {` and `case …`, which is a Swift
                // syntax error; whitespace there is dropped, anything else is
                // rejected.
                if context.isSwitchBody {
                    guard value.allSatisfy(\.isWhitespace) else {
                        throw ParseError.contentOutsideSwitchCase(position: token.position)
                    }
                    continue
                }
                nodes.append(TemplateNode(kind: .text(value), position: token.position))
            case .interpolation(let swift):
                try rejectInsideSwitch(context, at: token.position)
                advance()
                nodes.append(
                    TemplateNode(kind: .interpolation(swift: swift), position: token.position)
                )
            case .children:
                try rejectInsideSwitch(context, at: token.position)
                advance()
                nodes.append(TemplateNode(kind: .children, position: token.position))
            case .slot(let raw):
                try rejectInsideSwitch(context, at: token.position)
                advance()
                let name = try Self.slotName(raw, construct: .slot)
                nodes.append(TemplateNode(kind: .slot(name: name), position: token.position))
            case .fill(let raw):
                try rejectInsideSwitch(context, at: token.position)
                let name = try Self.slotName(raw, construct: .fill)
                advance()  // '@fill(name)'
                let children = try blockBody(
                    opening: .fill(name: name, position: token.position),
                    unclosed: .unclosedFill(name: name, position: token.position)
                )
                nodes.append(
                    TemplateNode(kind: .fill(name: name, children: children), position: token.position)
                )
            case .templateHeader(let raw):
                try rejectInsideSwitch(context, at: token.position)
                advance()
                nodes.append(try headerNode(raw, at: token.position))
            case .layout(let raw):
                try rejectInsideSwitch(context, at: token.position)
                advance()
                nodes.append(try layoutNode(raw.source, at: token.position))
            case .directive(let keyword, let control):
                nodes.append(
                    try directiveNode(
                        keyword,
                        control,
                        at: token.position,
                        in: context,
                        after: nodes
                    )
                )
            case .blockClose:
                switch context {
                case .block, .switchBody, .fill:
                    return nodes  // the caller consumes its own '}'
                case .componentChildren(let name, let position):
                    // The component opened inside the block and is still open
                    // where the block's `}` is written: the `}` is right
                    // there, so the fault is the crossing, not a missing
                    // brace. With no directive block open, the `}` closes a
                    // `@fill` the component opened inside
                    // (`@fill(head) { <Card> }`), and the component is simply
                    // unclosed.
                    if let block = openBlocks.last {
                        throw ParseError.componentCrossesBlockClose(
                            name: name,
                            keyword: block.keyword,
                            blockPosition: block.position,
                            position: position
                        )
                    }
                    throw ParseError.unclosedComponent(name: name, position: position)
                case .topLevel:
                    throw ParseError.unexpectedBlockClose(position: token.position)
                }
            case .componentClose(let name):
                if case .componentChildren(let open, let position) = context {
                    guard open != name else { return nodes }
                    throw ParseError.mismatchedComponentClose(
                        expected: open,
                        expectedPosition: position,
                        found: name,
                        position: token.position
                    )
                }
                // A closer naming any open component — innermost or an
                // ancestor — crosses the innermost block: every open
                // component is an ancestor of `openBlocks.last`, so whichever
                // one matches opened outside it. A closer naming no open
                // component closes nothing, whatever follows — including a
                // still-open `<Card>`, which is the next compile's fault
                // under first-error-wins. The `unclosedComponent` fall-through
                // is reached from a `.fill` context, which pushes no
                // `openBlocks` entry (`<Card>@fill(head) { </Card> }`): the
                // component is still open where the fill's body ends. A
                // `.block`/`.switchBody` context always finds a block, since
                // `blockBody` pushes `openBlocks` before creating one.
                if let component = openComponents.last(where: { $0.name == name }) {
                    if let block = openBlocks.last {
                        throw ParseError.componentCloseCrossesBlockOpen(
                            name: component.name,
                            openPosition: component.position,
                            keyword: block.keyword,
                            blockPosition: block.position,
                            position: token.position
                        )
                    }
                    throw ParseError.unclosedComponent(name: component.name, position: component.position)
                }
                throw ParseError.unexpectedComponentClose(name: name, position: token.position)
            case .componentOpen(let name):
                try rejectInsideSwitch(context, at: token.position)
                nodes.append(try componentNode(name, at: token.position))
            case .blockOpen:
                throw ParseError.unexpectedBlockOpen(position: token.position)
            case .componentAttribute, .componentTagEnd:
                throw ParseError.componentTagTokenOutsideTag(position: token.position)
            }
        }

        switch context {
        case .topLevel:
            return nodes
        case .block(let keyword, let position), .switchBody(let keyword, let position):
            throw ParseError.unclosedDirectiveBlock(keyword: keyword, position: position)
        case .componentChildren(let name, let position):
            throw ParseError.unclosedComponent(name: name, position: position)
        case .fill(let name, let position):
            throw ParseError.unclosedFill(name: name, position: position)
        }
    }

    /// The name inside `@slot(…)` / `@fill(…)`, which must be one identifier
    /// (ADR 0009): anything else would reach codegen as Swift built around a
    /// name that is not one.
    private static func slotName(_ raw: RawSwift, construct: SlotConstruct) throws(ParseError) -> String {
        guard TemplateProp.isIdentifier(raw.source) else {
            throw ParseError.malformedSlotName(
                construct: construct,
                source: raw.source,
                position: raw.position
            )
        }
        return raw.source
    }

    private func rejectInsideSwitch(_ context: Context, at position: SourcePosition) throws(ParseError) {
        guard context.isSwitchBody else { return }
        throw ParseError.contentOutsideSwitchCase(position: position)
    }

    // MARK: Directives

    private mutating func directiveNode(
        _ keyword: DirectiveKeyword,
        _ control: String,
        at position: SourcePosition,
        in context: Context,
        after precedingSiblings: [TemplateNode]
    ) throws(ParseError) -> TemplateNode {
        switch keyword {
        case .else:
            // A chained `@else` is consumed by the arm that owns it, so one
            // reaching the node loop is either separated from its `@if` or
            // attached to nothing at all.
            throw strayElseError(at: position, after: precedingSiblings)
        case .case, .default:
            guard context.isSwitchBody else {
                throw ParseError.caseOutsideSwitch(keyword: keyword, position: position)
            }
        default:
            try rejectInsideSwitch(context, at: position)
        }

        advance()  // the directive
        let children = try blockBody(keyword: keyword, at: position)
        let elseBranch = keyword == .if ? try elseChain() : nil
        return TemplateNode(
            kind: .directive(
                keyword: keyword,
                condition: control,
                children: children,
                elseBranch: elseBranch
            ),
            position: position
        )
    }

    /// Which refusal a stray `@else` earns, decided by what precedes it.
    ///
    /// `elseChain()` consumes a chained `@else` across whitespace only, so an
    /// `@else` that reaches the node loop attaches to nothing as written.
    /// Content nodes — text, interpolations, component calls, `@children` —
    /// are skipped, because they are exactly what a separation is made of;
    /// the first node that is not content decides.
    ///
    /// An `@if` there forks on its chain. A chain with a free slot — no arm,
    /// or a tail of `@else if` — means the arms were pulled apart, and the
    /// message names the `@if`'s line however far above it sits
    /// (`elseSeparatedFromIf`). A chain already ending in a bare `@else`
    /// means this `@else` has no slot whatever lies between, so the content,
    /// if any, is not the fault (`elseAfterTerminalElse`).
    ///
    /// Anything else — no node at all, a `@for`, a `@switch`, a header —
    /// means there is no `@if` to attach to whatever lies between, which is
    /// the dangling `@else` the message has always described.
    private func strayElseError(
        at position: SourcePosition,
        after nodes: [TemplateNode]
    ) -> ParseError {
        for node in nodes.reversed() {
            switch node.kind {
            case .text, .interpolation, .component, .children, .slot:
                continue
            case .directive(.if, _, _, let elseBranch):
                guard let terminal = Self.terminalElsePosition(elseBranch) else {
                    return .elseSeparatedFromIf(ifPosition: node.position, position: position)
                }
                return .elseAfterTerminalElse(
                    ifPosition: node.position,
                    terminalElsePosition: terminal,
                    position: position
                )
            default:
                return .danglingElse(position: position)
            }
        }
        return .danglingElse(position: position)
    }

    /// Where a chain's terminal `@else` sits, or `nil` when the chain has a
    /// free slot — no arm at all, or a tail of `@else if`. The shape mirrors
    /// codegen's own `hasTerminalElse`, which asks the same question of the
    /// same chain for its own reason; each stage keeps its own copy of three
    /// lines rather than sharing one across the layering.
    private static func terminalElsePosition(_ branch: ElseBranch?) -> SourcePosition? {
        switch branch {
        case nil: return nil
        case .elseBlock(_, let position): return position
        case .elseIf(_, _, let next, _): return terminalElsePosition(next)
        }
    }

    /// Consumes a directive's `{ … }` and returns the body. The cursor is on
    /// the block's `{`; on return it is past the matching `}`.
    private mutating func blockBody(
        keyword: DirectiveKeyword,
        at position: SourcePosition
    ) throws(ParseError) -> [TemplateNode] {
        let context: Context =
            keyword == .switch
            ? .switchBody(keyword: keyword, position: position)
            : .block(keyword: keyword, position: position)
        return try blockBody(
            opening: context,
            unclosed: .unclosedDirectiveBlock(keyword: keyword, position: position)
        )
    }

    /// Consumes `{ … }` as the body of `context` — a directive's block, a
    /// `@switch`'s, or a `@fill`'s — and returns it; `unclosed` is the error
    /// when the stream holds no `{` or no matching `}`. A directive's block
    /// is pushed onto `openBlocks` so a crossing closer can name it; a
    /// fill's is not, because `openBlocks` names directives.
    private mutating func blockBody(
        opening context: Context,
        unclosed: ParseError
    ) throws(ParseError) -> [TemplateNode] {
        guard case .blockOpen = current?.kind else { throw unclosed }
        advance()  // '{'

        depth += 1
        let directive: (keyword: DirectiveKeyword, position: SourcePosition)?
        switch context {
        case .block(let keyword, let position), .switchBody(let keyword, let position):
            directive = (keyword: keyword, position: position)
        case .topLevel, .componentChildren, .fill:
            directive = nil
        }
        if let directive { openBlocks.append(directive) }
        let children = try parseNodes(in: context)
        if directive != nil { openBlocks.removeLast() }
        depth -= 1

        guard case .blockClose = current?.kind else { throw unclosed }
        advance()  // '}'
        return children
    }

    /// The rest of an `@if` chain, if the next thing in the stream is one.
    ///
    /// The whitespace between a block's `}` and its `@else` is consumed and
    /// dropped: it lies between arms of one construct, and emitting it would
    /// put a buffer append between `}` and `else` in the generated Swift.
    /// Anything else between them means the `@else` chains onto nothing, and
    /// it is left in the stream to be reported as a dangling `@else`.
    private mutating func elseChain() throws(ParseError) -> ElseBranch? {
        var probe = index
        while probe < tokens.count, case .text(let value) = tokens[probe].kind,
            value.allSatisfy(\.isWhitespace)
        {
            probe += 1
        }
        guard probe < tokens.count,
            case .directive(keyword: .else, control: let control) = tokens[probe].kind
        else {
            return nil
        }

        let position = tokens[probe].position
        index = probe + 1
        // The clause is judged before the block is consumed, so a nonsense
        // clause is reported at the `@else` rather than behind whatever its
        // block happens to contain.
        let condition = try Self.elseIfCondition(control, at: position)
        let children = try blockBody(keyword: .else, at: position)

        guard let condition else {
            return .elseBlock(children: children, position: position)
        }
        return .elseIf(
            condition: condition,
            children: children,
            next: try elseChain(),
            position: position
        )
    }

    /// The condition of an `@else if`, or `nil` for a bare `@else`.
    ///
    /// The lexer gives `@else if isPreview` the control clause `"if
    /// isPreview"`; the arm stores what follows the `if`, so codegen writes
    /// `else if isPreview {`.
    ///
    /// A clause that is not an `if` — `@else foo`, `@else ifx` — is refused
    /// here rather than kept as the condition: generating `else if foo {` for
    /// source that wrote no `if` describes a template that does not exist. A
    /// clause that *is* an `if` is Swift's to judge, empty condition included
    /// (ADR 0002), and is reported at the template line by swiftc.
    private static func elseIfCondition(
        _ control: String,
        at position: SourcePosition
    ) throws(ParseError) -> String? {
        guard !control.isEmpty else { return nil }
        guard control.hasPrefix("if") else {
            throw ParseError.malformedElseClause(clause: control, position: position)
        }

        let rest = control.dropFirst(2)
        guard let next = rest.first else { return "" }
        guard !next.isLetter, !next.isNumber, next != "_" else {
            throw ParseError.malformedElseClause(clause: control, position: position)
        }
        return String(rest.drop(while: \.isWhitespace))
    }

    // MARK: Components

    /// Consumes a component tag and, unless it self-closes, its children and
    /// closing tag. The cursor is on the `componentOpen`.
    private mutating func componentNode(
        _ name: String,
        at position: SourcePosition
    ) throws(ParseError) -> TemplateNode {
        advance()  // '<Name'
        var attributes: [ComponentAttribute] = []
        var selfClosing = false

        loop: while let token = current {
            switch token.kind {
            case .componentAttribute(let attribute, let value):
                advance()
                attributes.append(
                    ComponentAttribute(
                        name: attribute,
                        value: value,
                        position: token.position
                    )
                )
            case .componentTagEnd(let closing):
                advance()
                selfClosing = closing
                break loop
            default:
                // `Lexer` always terminates a tag it opened; a hand-built
                // stream gets a diagnostic rather than a wrong tree.
                throw ParseError.unclosedComponent(name: name, position: position)
            }
        }

        // ADR 0004: a self-closing tag renders an empty slot, which is the
        // same node with no children.
        guard !selfClosing else {
            return TemplateNode(
                kind: .component(name: name, attributes: attributes, children: []),
                position: position
            )
        }

        depth += 1
        openComponents.append((name: name, position: position))
        let children = try parseNodes(in: .componentChildren(name: name, position: position))
        openComponents.removeLast()
        depth -= 1

        guard case .componentClose = current?.kind else {
            throw ParseError.unclosedComponent(name: name, position: position)
        }
        advance()  // '</Name>'
        return TemplateNode(
            kind: .component(name: name, attributes: attributes, children: children),
            position: position
        )
    }

    // MARK: Header and layout

    /// The header node's own position is the `@`; its props are positioned
    /// from `raw.position`, which the lexer's cursor recorded. The parser does
    /// no arithmetic on a `SourcePosition`.
    private mutating func headerNode(
        _ raw: RawSwift,
        at position: SourcePosition
    ) throws(ParseError) -> TemplateNode {
        guard depth == 0 else { throw ParseError.headerNotAtTopLevel(position: position) }
        guard !hasHeader else { throw ParseError.duplicateHeader(position: position) }
        hasHeader = true

        let props = try TemplateProp.parseList(raw.source, startingAt: raw.position)
        return TemplateNode(kind: .header(props: props), position: position)
    }

    private mutating func layoutNode(
        _ swift: String,
        at position: SourcePosition
    ) throws(ParseError) -> TemplateNode {
        guard depth == 0 else { throw ParseError.layoutNotAtTopLevel(position: position) }
        guard !hasLayout else { throw ParseError.duplicateLayout(position: position) }
        hasLayout = true
        return TemplateNode(kind: .layout(swift: swift), position: position)
    }
}
