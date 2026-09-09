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

    /// Parses the whole template, throwing on the first construct that does
    /// not nest. Collecting several diagnostics is #8's job, exactly as it is
    /// for `Lexer.tokenize()`.
    public func parse() throws -> TemplateAST {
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

    mutating func parseTopLevel() throws -> [TemplateNode] {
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

        var isSwitchBody: Bool {
            if case .switchBody = self { return true }
            return false
        }
    }

    /// The constructs enclosing the cursor, so a closer that crosses them can
    /// name the construct it violated rather than the one it was written in.
    private var openBlocks: [(keyword: DirectiveKeyword, position: SourcePosition)] = []
    private var openComponents: [(name: String, position: SourcePosition)] = []

    private mutating func parseNodes(in context: Context) throws -> [TemplateNode] {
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
            case .templateHeader(let source):
                try rejectInsideSwitch(context, at: token.position)
                advance()
                nodes.append(try headerNode(source, at: token.position))
            case .layout(let swift):
                try rejectInsideSwitch(context, at: token.position)
                advance()
                nodes.append(try layoutNode(swift, at: token.position))
            case .directive(let keyword, let control):
                nodes.append(
                    try directiveNode(keyword, control, at: token.position, in: context)
                )
            case .blockClose:
                switch context {
                case .block, .switchBody:
                    return nodes  // the caller consumes its own '}'
                case .componentChildren(let name, let position):
                    if let block = openBlocks.last {
                        throw ParseError.unclosedDirectiveBlock(
                            keyword: block.keyword,
                            position: block.position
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
                if let component = openComponents.last {
                    throw ParseError.unclosedComponent(
                        name: component.name,
                        position: component.position
                    )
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
        }
    }

    private func rejectInsideSwitch(_ context: Context, at position: SourcePosition) throws {
        guard context.isSwitchBody else { return }
        throw ParseError.contentOutsideSwitchCase(position: position)
    }

    // MARK: Directives

    private mutating func directiveNode(
        _ keyword: DirectiveKeyword,
        _ control: String,
        at position: SourcePosition,
        in context: Context
    ) throws -> TemplateNode {
        switch keyword {
        case .else:
            // A chained `@else` is consumed by the arm that owns it, so one
            // reaching the node loop belongs to no `@if`.
            throw ParseError.danglingElse(position: position)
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

    /// Consumes `{ … }` and returns the body. The cursor is on the block's
    /// `{`; on return it is past the matching `}`.
    private mutating func blockBody(
        keyword: DirectiveKeyword,
        at position: SourcePosition
    ) throws -> [TemplateNode] {
        guard case .blockOpen = current?.kind else {
            throw ParseError.unclosedDirectiveBlock(keyword: keyword, position: position)
        }
        advance()  // '{'

        depth += 1
        openBlocks.append((keyword: keyword, position: position))
        let context: Context =
            keyword == .switch
            ? .switchBody(keyword: keyword, position: position)
            : .block(keyword: keyword, position: position)
        let children = try parseNodes(in: context)
        openBlocks.removeLast()
        depth -= 1

        guard case .blockClose = current?.kind else {
            throw ParseError.unclosedDirectiveBlock(keyword: keyword, position: position)
        }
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
    private mutating func elseChain() throws -> ElseBranch? {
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
        let children = try blockBody(keyword: .else, at: position)

        guard let condition = Self.elseIfCondition(control) else {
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
    private static func elseIfCondition(_ control: String) -> String? {
        guard !control.isEmpty else { return nil }
        guard control.hasPrefix("if") else { return control }

        let rest = control.dropFirst(2)
        guard let next = rest.first else { return "" }
        guard !next.isLetter, !next.isNumber, next != "_" else { return control }
        return String(rest.drop(while: \.isWhitespace))
    }

    // MARK: Components

    /// Consumes a component tag and, unless it self-closes, its children and
    /// closing tag. The cursor is on the `componentOpen`.
    private mutating func componentNode(
        _ name: String,
        at position: SourcePosition
    ) throws -> TemplateNode {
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

    /// The prop list starts just past `@template(` — the only arithmetic in
    /// the parser, and it is on a token's own position rather than on a
    /// character count of the source.
    private static let templatePrefix = "@template("

    private mutating func headerNode(
        _ source: String,
        at position: SourcePosition
    ) throws -> TemplateNode {
        guard depth == 0 else { throw ParseError.headerNotAtTopLevel(position: position) }
        guard !hasHeader else { throw ParseError.duplicateHeader(position: position) }
        hasHeader = true

        let width = Self.templatePrefix.count
        let start = SourcePosition(
            line: position.line,
            column: position.column + width,
            offset: position.offset + width
        )
        let props = try TemplateProp.parseList(source, startingAt: start)
        return TemplateNode(kind: .header(props: props), position: position)
    }

    private mutating func layoutNode(
        _ swift: String,
        at position: SourcePosition
    ) throws -> TemplateNode {
        guard depth == 0 else { throw ParseError.layoutNotAtTopLevel(position: position) }
        guard !hasLayout else { throw ParseError.duplicateLayout(position: position) }
        hasLayout = true
        return TemplateNode(kind: .layout(swift: swift), position: position)
    }
}
