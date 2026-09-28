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
    /// An `@else` that follows no `@if` at all — nothing precedes it, or the
    /// nearest preceding construct is another directive an `@else` cannot
    /// attach to (`@for`, `@switch`). Position: the `@else`.
    ///
    /// This case is only for an `@else` no `@if` precedes at all. An `@else`
    /// that *does* follow one, with content between them, is
    /// `elseSeparatedFromIf`, and one whose `@if` is already full is
    /// `elseAfterTerminalElse`: in both there is a matching `@if`, so saying
    /// there is none would be wrong about the source.
    case danglingElse(position: SourcePosition)
    /// An `@else` whose `@if` is closed and separated from it by something
    /// other than whitespace. Position: the `@else`; `ifPosition`: the `@if`,
    /// so the message names the line the arms must be brought together on.
    ///
    /// The precondition is that the `@if`'s chain still has a free slot —
    /// no arm, or a tail of `@else if`. A chain already ending in a bare
    /// `@else` is `elseAfterTerminalElse`, because there the content between
    /// is not the fault and removing it would not help.
    case elseSeparatedFromIf(ifPosition: SourcePosition, position: SourcePosition)
    /// A second terminal `@else` on a chain that already ends in one (or an
    /// `@else if` after that terminal arm). Position: the offending `@else`;
    /// `ifPosition`: the `@if` that owns the chain; `terminalElsePosition`:
    /// the `@else` already holding the slot.
    case elseAfterTerminalElse(
        ifPosition: SourcePosition,
        terminalElsePosition: SourcePosition,
        position: SourcePosition
    )
    /// An `@else` followed by a clause that is not an `if`, which would
    /// otherwise become the condition of an `else if` the source never wrote.
    /// Position: the `@else`; `clause`: the clause as written.
    case malformedElseClause(clause: String, position: SourcePosition)
    /// A closing tag naming a different component than the open one.
    /// Position: the closing tag; `expectedPosition`: the opening tag, so the
    /// message can name both tags and both lines.
    case mismatchedComponentClose(
        expected: String,
        expectedPosition: SourcePosition,
        found: String,
        position: SourcePosition
    )
    /// A component tag that reaches the end of the file with no closing tag.
    /// Position: the opening `<`.
    case unclosedComponent(name: String, position: SourcePosition)
    /// A closing tag with no open component of that name — at the top level,
    /// or inside a block whose open components are all named otherwise.
    /// Position: the `</`.
    case unexpectedComponentClose(name: String, position: SourcePosition)
    /// A component opened inside a directive block and still open where that
    /// block's `}` is written: the two interleave instead of nesting.
    /// Position: the component's `<` — the innermost unclosed construct, and
    /// the line the developer edits; `blockPosition`: the directive's `@`.
    case componentCrossesBlockClose(
        name: String,
        keyword: DirectiveKeyword,
        blockPosition: SourcePosition,
        position: SourcePosition
    )
    /// The mirror of `componentCrossesBlockClose`: a closing tag written
    /// inside a directive block whose component opened outside it. Position:
    /// the closing tag (as `mismatchedComponentClose` does); `openPosition`:
    /// the opening tag; `blockPosition`: the directive's `@`.
    case componentCloseCrossesBlockOpen(
        name: String,
        openPosition: SourcePosition,
        keyword: DirectiveKeyword,
        blockPosition: SourcePosition,
        position: SourcePosition
    )
    /// A directive whose block never opens or never closes in the token
    /// stream. Position: the directive's `@`.
    ///
    /// Unreachable from `Lexer`, which rejects a block left open at the end
    /// of the file (`LexError.unclosedBlock`) and a directive with no `{`
    /// itself, and whose block tokens are balanced by construction; a
    /// component interleaved with a block is `componentCrossesBlockClose`.
    /// What is left is the defence that a hand-built token stream gets a
    /// diagnostic instead of an index crash.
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
    /// `layout`, `buffer` or `context`, of any type. `children` is reserved
    /// (ADR 0004) for the slot; `layout` because the generated `render`
    /// declares `var layout = <expr>` for `@layout(…)`; `buffer` and
    /// `context` because they are `render(into:context:)`'s own parameters.
    /// Any of these would shadow the prop inside the body. Every case must
    /// fail here with a clear message rather than downstream with a
    /// confusing Swift one. Rails analogue: none — ERB locals shadow nothing,
    /// because `yield` is not a local. Position: the entry.
    case reservedPropName(label: String, position: SourcePosition)
    /// A prop other than `children` typed plain `Slot`. A named slot is
    /// declared `name: Slot?` (ADR 0009): the layout value is built before
    /// any fill is assigned, so a required named slot would claim a
    /// requirement nothing can enforce. Rails analogue: none — `yield :head`
    /// needs no declaration. Position: the entry.
    case plainSlotProp(label: String, position: SourcePosition)
    /// `@slot(head.x)`, `@slot()` or `@fill(a b)` — a slot construct whose
    /// argument is not one identifier naming a `Slot?` prop (ADR 0009).
    /// Refused here so codegen never emits Swift built around a name that
    /// is not one. Position: the argument's first character.
    case malformedSlotName(construct: SlotConstruct, source: String, position: SourcePosition)
    /// A `@fill(name)` whose block never opens or never closes in the token
    /// stream. Position: the `@fill`'s `@`.
    ///
    /// Unreachable from `Lexer`, which rejects a fill with no `{`
    /// (`LexError.fillMissingBlock`) and one left open at the end of the
    /// file (`LexError.unclosedFill`) itself; the defence, like
    /// `unclosedDirectiveBlock`, that a hand-built token stream gets a
    /// diagnostic instead of an index crash.
    case unclosedFill(name: String, position: SourcePosition)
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
        case .elseSeparatedFromIf(_, let position):
            return position
        case .elseAfterTerminalElse(_, _, let position):
            return position
        case .componentCrossesBlockClose(_, _, _, let position):
            return position
        case .componentCloseCrossesBlockOpen(_, _, _, _, let position):
            return position
        case .malformedElseClause(_, let position),
            .unclosedComponent(_, let position),
            .unexpectedComponentClose(_, let position),
            .unclosedDirectiveBlock(_, let position),
            .malformedProp(_, let position),
            .propMissingType(_, let position),
            .propDefaultValueUnsupported(_, let position),
            .reservedPropName(_, let position),
            .plainSlotProp(_, let position),
            .unclosedFill(_, let position),
            .caseOutsideSwitch(_, let position):
            return position
        case .malformedSlotName(_, _, let position):
            return position
        }
    }

    /// One sentence naming the construct, with no trailing period, ready to
    /// follow `file:line:col: error: `.
    public var message: String {
        switch self {
        case .danglingElse:
            return "'@else' has no matching '@if'"
        case .elseSeparatedFromIf(let ifPosition, _):
            return
                "'@else' is separated from its '@if' by content — the '@if' at \(ifPosition) is "
                + "closed; only whitespace may sit between the '}' that closes its last arm and "
                + "'@else'"
        case .elseAfterTerminalElse(let ifPosition, let terminalElsePosition, _):
            return
                "'@else' has nothing to attach to — the '@if' at \(ifPosition) already ends with "
                + "the '@else' at \(terminalElsePosition)"
        case .malformedElseClause(let clause, _):
            return "Malformed '@else' clause '\(clause)' — write '@else' or '@else if …'"
        case .mismatchedComponentClose(let expected, let expectedPosition, let found, _):
            return
                "Mismatched closing tag '</\(found)>' — expected '</\(expected)>' to close the "
                + "<\(expected)> opened at \(expectedPosition)"
        case .unclosedComponent(let name, _):
            return "Unclosed <\(name)> — expected '</\(name)>'"
        case .unexpectedComponentClose(let name, _):
            return "'</\(name)>' closes nothing — no <\(name)> is open"
        case .componentCrossesBlockClose(let name, let keyword, let blockPosition, _):
            return
                "<\(name)> is still open where the '@\(keyword.rawValue)' block opened at "
                + "\(blockPosition) closes — a component must open and close inside one block"
        case .componentCloseCrossesBlockOpen(
            let name,
            let openPosition,
            let keyword,
            let blockPosition,
            _
        ):
            return
                "'</\(name)>' is inside the '@\(keyword.rawValue)' block opened at "
                + "\(blockPosition), but its <\(name)> opened at \(openPosition), outside it — "
                + "a component must open and close inside one block"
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
            // `reason` and `TemplateProp.reservedLabels` must agree: every
            // label reserved there needs an arm here, or it silently falls
            // through to the `layout` wording.
            let reason: String
            switch label {
            case "buffer":
                reason = "the HTML buffer its render(into:context:) writes to"
            case "context":
                reason = "the RenderContext its render(into:context:) receives"
            default:
                reason = "the value of its @layout(…)"
            }
            return
                "'\(label)' is a reserved prop name — the generated template uses it for \(reason), "
                + "so a prop of that name would be shadowed inside the body; rename the prop"
        case .plainSlotProp(let label, _):
            return
                "Prop '\(label)' is typed 'Slot' — a named slot is optional, write \(label): Slot?; "
                + "only 'children' is a plain Slot (ADR 0009)"
        case .malformedSlotName(let construct, let source, _):
            return
                "Malformed '@\(construct.rawValue)(\(source))' — write '@\(construct.rawValue)(name)' "
                + "with one identifier naming a Slot? prop"
        case .unclosedFill(let name, _):
            return "Unclosed '@fill(\(name))' block — expected '}'"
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
