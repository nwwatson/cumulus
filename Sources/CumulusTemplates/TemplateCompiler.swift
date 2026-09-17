/// Compiles one template file: lexer, parser, type name, codegen, and every
/// diagnostic the run can see.
///
/// Rails analogue: `ActionView::Template#compile!`, except that this runs at
/// build time and reports every problem it can see at once rather than
/// raising the first.
///
/// "Every problem" has a deliberate limit. The lexer and the parser stop at
/// their first error: theirs are structural — an unterminated `{`, a block
/// that never closes, a mismatched tag — and any recovery a scanner could
/// invent would report cascades ("expected '}'" three times after one missing
/// `{`), each a wrong message about a line that is fine. Codegen's refusals
/// are local to one interpolation or one `@children`, so it reports all of
/// them, and warnings are reported whenever a tree exists, errors or not. A
/// run therefore reports at most one lexer or parser error, or every codegen
/// error; and it never yields Swift when it reports any error.
public struct TemplateCompiler: Sendable {
    public let source: String
    /// The view path relative to the views root (`posts/show.html`): it
    /// names the generated type (`TemplateTypeName.derive`), the
    /// `#sourceLocation(file:)` and every diagnostic's `file`.
    public let path: String

    public init(source: String, path: String) {
        self.source = source
        self.path = path
    }

    /// Runs every stage it can and returns what they produced.
    public func compile() -> Result {
        let ast: TemplateAST
        do {
            ast = try Parser(tokens: try Lexer(source: source).tokenize()).parse()
        } catch let error as any TemplateDiagnostic {
            return result(swift: nil, errors: [error], warnings: [])
        } catch {
            // `Lexer` and `Parser` throw only their own `TemplateDiagnostic`
            // enums; nothing else can reach here.
            preconditionFailure("unexpected compiler error: \(error)")
        }

        let typeName: String
        do {
            typeName = try TemplateTypeName.derive(fromViewPath: path)
        } catch let error as any TemplateDiagnostic {
            // No name, no struct: codegen is skipped, and the path is the one
            // thing to fix.
            return result(swift: nil, errors: [error], warnings: [])
        } catch {
            preconditionFailure("unexpected compiler error: \(error)")
        }

        let codegen = TemplateCodegen(ast: ast, typeName: typeName, sourceFile: path)
        let errors = codegen.errors()
        let warnings = codegen.warnings()
        let swift = errors.isEmpty ? try? codegen.emit() : nil
        return result(swift: swift, errors: errors, warnings: warnings)
    }

    private func result(
        swift: String?,
        errors: [any TemplateDiagnostic],
        warnings: [CodegenWarning]
    ) -> Result {
        Result(
            swift: swift,
            errors: errors,
            warnings: warnings,
            diagnostics: Diagnostic.collect(errors: errors, warnings: warnings, file: path, source: source)
        )
    }

    /// What one compilation produced.
    public struct Result: Sendable {
        /// The generated Swift, or `nil` when any error was reported — a
        /// broken template never yields a file.
        public let swift: String?
        /// Typed, in the order found, for callers that switch on a case.
        public let errors: [any TemplateDiagnostic]
        public let warnings: [CodegenWarning]
        /// `Diagnostic.collect` over the two above — rendered-ready, sorted.
        public let diagnostics: [Diagnostic]

        /// Whether any error was reported, which is exactly when `swift` is
        /// `nil`.
        public var hasErrors: Bool { !errors.isEmpty }
    }
}
