/// A token stream the parser could not turn into a tree.
///
/// The sibling of `LexError`: that one names lexical constructs the scanner
/// could not delimit, this one names structural constructs that do not nest.
/// Every case carries the position of the construct that *opened* — the `<`
/// of a component, the `@` of a directive — because that is the line a
/// developer must edit, and never the end of the file.
///
/// Nothing here needs type information: unknown component names, wrong prop
/// types and missing attributes are the Swift compiler's job downstream,
/// reached through `#sourceLocation` (ADR 0002).
public enum ParseError: TemplateDiagnostic, Equatable, Sendable {
    /// An `@else` that follows no `@if`, or that is separated from one by
    /// content. Position: the `@else`.
    case danglingElse(position: SourcePosition)
    /// A closing tag naming a different component than the open one.
    /// Position: the closing tag; `expectedPosition`: the opening tag, so the
    /// message can name both tags and both lines.
    case mismatchedComponentClose(
        expected: String,
        expectedPosition: SourcePosition,
        found: String,
        position: SourcePosition
    )
    /// A component tag that reaches the end of the file, or the end of an
    /// enclosing block, with no closing tag. Position: the opening `<`.
    case unclosedComponent(name: String, position: SourcePosition)
    /// A closing tag with no open component. Position: the `</`.
    case unexpectedComponentClose(name: String, position: SourcePosition)
    /// A directive block whose `}` is crossed by a component tag, so the
    /// block cannot close where it is written. Position: the directive's `@`.
    ///
    /// `Lexer` already rejects a block left open at the end of the file
    /// (`LexError.unclosedBlock`), so the parser never re-checks block
    /// balance; what it catches is nesting that is balanced token by token
    /// and only wrong as a tree.
    case unclosedDirectiveBlock(keyword: DirectiveKeyword, position: SourcePosition)
    /// A block-opening `{` with no directive in front of it. Position: the
    /// `{`. Unreachable from `Lexer`, which only emits `blockOpen` after a
    /// directive: this is the defence that a hand-built token stream gets a
    /// diagnostic instead of an index crash.
    case unexpectedBlockOpen(position: SourcePosition)
    /// A block-closing `}` with no open block. Position: the `}`. Unreachable
    /// from `Lexer`, which rejects it as `LexError.unmatchedClosingBrace`;
    /// same defence as `unexpectedBlockOpen`.
    case unexpectedBlockClose(position: SourcePosition)
    /// A component attribute or tag terminator outside a component tag.
    /// Position: the token. Unreachable from `Lexer`; same defence.
    case componentTagTokenOutsideTag(position: SourcePosition)
    /// A `@template` entry that is not `label: Type`. Position: the entry.
    case malformedProp(source: String, position: SourcePosition)
    /// A `@template` entry with a label and no type. Position: the entry.
    case propMissingType(label: String, position: SourcePosition)
    /// A `@template` entry with a default value. Props take none: ADR 0002 and
    /// ADR 0004 write `label: Type`, and ADR 0004's `children: Slot = .empty`
    /// default is synthesized by codegen, not written by a developer.
    /// Position: the entry.
    case propDefaultValueUnsupported(label: String, position: SourcePosition)
    /// A prop named `children` typed as anything but `Slot`, or a prop named
    /// `layout` of any type. `children` is reserved (ADR 0004) for the slot;
    /// `layout` because the generated `render` declares `var layout = <expr>`
    /// for `@layout(…)`, which would shadow the prop inside the body. Either
    /// must fail here with a clear message rather than downstream with a
    /// confusing Swift one. Rails analogue: none — ERB locals shadow nothing,
    /// because `yield` is not a local. Position: the entry.
    case reservedPropName(label: String, position: SourcePosition)
    /// A second `@template(…)` in one file. Position: the second one.
    case duplicateHeader(position: SourcePosition)
    /// A second `@layout(…)` in one file. Position: the second one.
    case duplicateLayout(position: SourcePosition)
    /// A `@template(…)` inside a block or a component's children. Position:
    /// the `@`.
    case headerNotAtTopLevel(position: SourcePosition)
    /// A `@layout(…)` inside a block or a component's children. Position:
    /// the `@`.
    case layoutNotAtTopLevel(position: SourcePosition)
    /// A `@case` or `@default` that is not directly inside a `@switch`.
    /// Position: the `@`.
    case caseOutsideSwitch(keyword: DirectiveKeyword, position: SourcePosition)
    /// Markup directly inside a `@switch`, outside any `@case`. Swift has
    /// nowhere to put it: generated code would write a buffer append between
    /// `switch x {` and `case …`. Position: the offending node's first token.
    case contentOutsideSwitchCase(position: SourcePosition)

    /// Where to point the caret.
    public var position: SourcePosition {
        switch self {
        case .danglingElse(let position),
            .unexpectedBlockOpen(let position),
            .unexpectedBlockClose(let position),
            .componentTagTokenOutsideTag(let position),
            .duplicateHeader(let position),
            .duplicateLayout(let position),
            .headerNotAtTopLevel(let position),
            .layoutNotAtTopLevel(let position),
            .contentOutsideSwitchCase(let position):
            return position
        case .mismatchedComponentClose(_, _, _, let position):
            return position
        case .unclosedComponent(_, let position),
            .unexpectedComponentClose(_, let position),
            .unclosedDirectiveBlock(_, let position),
            .malformedProp(_, let position),
            .propMissingType(_, let position),
            .propDefaultValueUnsupported(_, let position),
            .reservedPropName(_, let position),
            .caseOutsideSwitch(_, let position):
            return position
        }
    }

    /// One sentence naming the construct, with no trailing period, ready to
    /// follow `file:line:col: error: `.
    public var message: String {
        switch self {
        case .danglingElse:
            return "'@else' has no matching '@if'"
        case .mismatchedComponentClose(let expected, let expectedPosition, let found, _):
            return
                "Mismatched closing tag '</\(found)>' — expected '</\(expected)>' to close the "
                + "<\(expected)> opened at \(expectedPosition)"
        case .unclosedComponent(let name, _):
            return "Unclosed <\(name)> — expected '</\(name)>'"
        case .unexpectedComponentClose(let name, _):
            return "'</\(name)>' closes nothing — no <\(name)> is open"
        case .unclosedDirectiveBlock(let keyword, _):
            return "Unclosed '@\(keyword.rawValue)' block — expected '}'"
        case .unexpectedBlockOpen:
            return "Unexpected '{' — no directive opens a block here"
        case .unexpectedBlockClose:
            return "Unexpected '}' — no block is open here"
        case .componentTagTokenOutsideTag:
            return "Unexpected component tag content outside a component tag"
        case .malformedProp(let source, _):
            return "Malformed '@template' prop '\(source)' — write 'label: Type'"
        case .propMissingType(let label, _):
            return "Prop '\(label)' has no type — write '\(label): Type'"
        case .propDefaultValueUnsupported(let label, _):
            return "Prop '\(label)' has a default value — '@template' props take none"
        case .reservedPropName(let label, _) where label == "children":
            return
                "'\(label)' is a reserved prop name — it is the slot a wrapping template renders "
                + "with '@children', so it must be typed 'Slot'"
        case .reservedPropName(let label, _):
            return
                "'\(label)' is a reserved prop name — the generated template uses it for the value "
                + "of its @layout(…), so a prop of that name would be shadowed inside the body; "
                + "rename the prop"
        case .duplicateHeader:
            return "A template declares at most one '@template(…)' header"
        case .duplicateLayout:
            return "A template declares at most one '@layout(…)'"
        case .headerNotAtTopLevel:
            return "'@template(…)' must be at the top level of the file"
        case .layoutNotAtTopLevel:
            return "'@layout(…)' must be at the top level of the file"
        case .caseOutsideSwitch(let keyword, _):
            return "'@\(keyword.rawValue)' must be directly inside a '@switch' block"
        case .contentOutsideSwitchCase:
            return
                "Content directly inside '@switch' — only '@case' and '@default' may appear "
                + "between 'switch' and its cases"
        }
    }
}
