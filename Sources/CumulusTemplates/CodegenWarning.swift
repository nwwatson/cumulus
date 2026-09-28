/// A template the code generator compiled, but with something in it that is
/// probably a mistake.
///
/// Deliberately not a `TemplateDiagnostic`, and not an `Error`: a warning
/// never stops compilation, so nothing should be able to `throw` one. It
/// mirrors `TemplateDiagnostic`'s `position` and `message` so `Diagnostic`
/// can render it with the `warning` severity, and `TemplateCompiler` reports
/// it beside any errors. `TemplateCodegen.warnings()` produces these.
///
/// Rails analogue: none for ERB, which has no compile step to warn from; the
/// nearest is a RuboCop offense — reported, never fatal.
public enum CodegenWarning: Equatable, Sendable {
    /// `@template(…, children: Slot)` with no `@children` anywhere in the
    /// template, so the body a caller passes is silently discarded (ADR 0004).
    /// A warning rather than an error so a template mid-edit still compiles.
    /// Position: the `children` prop's declaration.
    case unusedChildren(position: SourcePosition)
    /// `@template(…, head: Slot?)` with no `@slot(head)` anywhere and no use
    /// of `head` in any Swift payload — so a fill a caller writes is silently
    /// discarded (ADR 0009). Passing the slot on as a value
    /// (`Layouts.Public(title: t, head: head)`, `<Card header={ head } />`)
    /// or testing it (`@if let head`) counts as a use. Position: the prop's
    /// declaration.
    case unusedSlot(name: String, position: SourcePosition)

    /// Where to point the caret.
    public var position: SourcePosition {
        switch self {
        case .unusedChildren(let position), .unusedSlot(_, let position):
            return position
        }
    }

    /// One sentence naming the problem, with no trailing period, ready to
    /// follow `file:line:col: warning: `.
    public var message: String {
        switch self {
        case .unusedChildren:
            return """
                This template declares children: Slot but never renders '@children', so the body \
                its caller passes is discarded — add @children where the body belongs, or remove \
                the declaration
                """
        case .unusedSlot(let name, _):
            return """
                This template declares \(name): Slot? but never renders '@slot(\(name))' or passes \
                it on, so a fill its caller writes is discarded — add @slot(\(name)) where the \
                content belongs, or remove the declaration
                """
        }
    }
}
