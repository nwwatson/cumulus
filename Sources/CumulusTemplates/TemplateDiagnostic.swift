/// A template the compiler rejected, in the one shape every stage reports.
///
/// `LexError`, `ParseError` and `CodegenError` all conform, so `Diagnostic` —
/// which formats `file:line:col: error: message` over a source snippet — and
/// `TemplateCompiler` have a single type to talk to rather than a downcast per
/// stage. The Rails
/// analogue is `ActionView::Template::Error`, which likewise unifies what the
/// scanner and the compiler raise.
///
/// A conforming error names the construct that failed and points at the
/// position a developer must edit, which for a nesting error is where the
/// construct *opened*, never the end of the file.
public protocol TemplateDiagnostic: Error {
    /// Where to point the caret.
    var position: SourcePosition { get }
    /// One sentence naming the construct, with no trailing period, ready to
    /// follow `file:line:col: error: `.
    var message: String { get }
}
