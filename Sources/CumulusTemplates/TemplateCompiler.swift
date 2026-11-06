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
///
/// The view path's extension is the template's format (ADR 0012): `.html`,
/// `.xml`, `.rss` or `.txt` (`TemplateFormat`), which picks the lexer's mode
/// and what codegen emits. A non-HTML file whose path starts with
/// `components/` or `layouts/` is refused before codegen as
/// `CodegenError.htmlOnlyDirectory` — components and layouts are HTML-only —
/// and, like an unnameable path, yields that one error and no Swift.
public struct TemplateCompiler: Sendable {
    /// The template's full text, exactly as read from the file; diagnostics
    /// take their source snippets from it.
    public let source: String
    /// The view path relative to the views root (`posts/show.html`): its
    /// extension is the format, it names the generated type
    /// (`TemplateTypeName.derive` — `PostsShow`, or `Layouts.Public` for
    /// `layouts/public.html`), and by default it is also the
    /// `#sourceLocation(file:)` and every diagnostic's `file`.
    public let path: String
    /// What the generated `#sourceLocation(file:)` pragmas and the header
    /// comment carry. Defaults to `path`; the build tool passes
    /// `PragmaFileName.derive(fromViewPath: path)`, a unique virtual name,
    /// because a real path's repeated basename makes swiftc warn about a
    /// conflicting `#fileID` (see `PragmaFileName`).
    public let pragmaFile: String
    /// What every diagnostic's `file` carries. Defaults to `path`; the build
    /// tool passes the template's real absolute path so the build log's
    /// `file:line:col:` lines stay editor-clickable.
    public let diagnosticsFile: String

    /// - Parameters:
    ///   - source: The template's full text.
    ///   - path: The view path relative to the views root; names the type.
    ///   - pragmaFile: The `#sourceLocation(file:)` name; `nil` means `path`.
    ///   - diagnosticsFile: The diagnostics' `file`; `nil` means `path`.
    public init(
        source: String,
        path: String,
        pragmaFile: String? = nil,
        diagnosticsFile: String? = nil
    ) {
        self.source = source
        self.path = path
        self.pragmaFile = pragmaFile ?? path
        self.diagnosticsFile = diagnosticsFile ?? path
    }

    /// The template's format, read from `path`'s extension (ADR 0012): it
    /// picks the lexer's mode and the conformance codegen emits.
    public var format: TemplateFormat { TemplateFormat(viewPath: path) }

    /// Runs every stage it can and returns what they produced.
    public func compile() -> Result {
        let tokens: [Token]
        do {
            tokens = try Lexer(source: source, format: format).tokenize()
        } catch {
            return result(swift: nil, errors: [error], warnings: [])
        }

        let ast: TemplateAST
        do {
            ast = try Parser(tokens: tokens).parse()
        } catch {
            return result(swift: nil, errors: [error], warnings: [])
        }

        let typeName: TemplateTypeName
        do {
            typeName = try TemplateTypeName.derive(fromViewPath: path)
        } catch {
            // No name, no struct: codegen is skipped, and the path is the one
            // thing to fix.
            return result(swift: nil, errors: [error], warnings: [])
        }

        // Components and layouts are HTML-only (ADR 0012): a non-HTML file in
        // their directories is refused by its place, and codegen is skipped
        // as for an unnameable path. First segment, exact spelling — the rule
        // `TemplateTypeName` applies to the same two directories.
        if !format.isHTML, Self.htmlOnlyDirectories.contains(where: { path.hasPrefix($0) }) {
            return result(
                swift: nil, errors: [CodegenError.htmlOnlyDirectory(path: path, format: format)], warnings: []
            )
        }

        let output = TemplateCodegen(
            ast: ast, typeName: typeName, sourceFile: pragmaFile, format: format
        ).compile()
        return result(swift: output.swift, errors: output.errors, warnings: output.warnings)
    }

    /// The directories whose templates are HTML by definition.
    private static let htmlOnlyDirectories = ["components/", "layouts/"]

    private func result(
        swift: String?,
        errors: [any TemplateDiagnostic],
        warnings: [CodegenWarning]
    ) -> Result {
        Result(
            swift: swift,
            errors: errors,
            warnings: warnings,
            diagnostics: Diagnostic.collect(
                errors: errors, warnings: warnings, file: diagnosticsFile, source: source)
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

        /// Whether any error was reported. `swift` is `nil` exactly when this
        /// is true: both come from one codegen pass, which returns output only
        /// when its error list is empty.
        public var hasErrors: Bool { !errors.isEmpty }
    }
}
