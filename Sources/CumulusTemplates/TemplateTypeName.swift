/// Turns a view's path into the name of the Swift type the compiler emits for
/// it: `posts/show.html` → `PostsShow`, so a controller writes
/// `render(PostsShow(post: post))` (PRD §4.3).
///
/// Rails analogue: `ActionView::Template`'s `#{virtual_path}`-derived compiled
/// method name (`_app_views_posts_show_html_erb__…`). The divergence is that
/// this name is public API — an app developer types it — so it is
/// UpperCamelCase rather than a mangled internal symbol.
///
/// The rule is deliberately flat and mechanical, and lives here alone so that
/// a directory's special case is a change to one function. There is one:
/// a leading `components/` segment names the bare type, so
/// `components/card.html` is `Card` and a template invokes it as `<Card …>` —
/// the spelling ADR 0004 (`Card(title: "Recent", children: Slot { … })`) and
/// PRD §4.3 (`CommentRow(...)`) use (#7). `layouts/` keeps the flat rule
/// (`layouts/public.html` → `LayoutsPublic`) until the follow-up that settles
/// ADR 0004's `Layouts.Public` spelling.
///
/// The views root is the first `views` directory beneath the target's
/// directory, and a view path is everything after it
/// (`app/views/posts/show.html` → `posts/show.html`); `CumulusTemplatePlugin`
/// restates this one sentence because plugins cannot import this module.
public enum TemplateTypeName {
    /// Derives the type name for a view path *relative to the views root*.
    ///
    /// A trailing `.html` is dropped, and so is a leading `components/`
    /// segment — only the first segment, and only when it is exactly
    /// `components` (`admin/components/x.html` → `AdminComponentsX`). The rest
    /// is split on `/`, `-`, `_`, `.` and whitespace; characters outside
    /// `[A-Za-z0-9_]` are dropped; each remaining piece has its first character
    /// uppercased and the pieces are concatenated
    /// (`components/comment_row.html` → `CommentRow`,
    /// `components/forms/field.html` → `FormsField`, `posts/RSS.html` →
    /// `PostsRSS`). A name that would begin with a digit gains a leading `_`.
    ///
    /// - Throws: `CodegenError.unnameablePath` when nothing nameable remains.
    public static func derive(fromViewPath path: String) throws(CodegenError) -> String {
        var body = Substring(path)
        if body.hasSuffix(".html") { body = body.dropLast(".html".count) }
        if body.hasPrefix(componentsPrefix) { body = body.dropFirst(componentsPrefix.count) }

        var name = ""
        for piece in body.split(whereSeparator: isSeparator) {
            let cleaned = piece.filter(isIdentifierCharacter)
            guard let first = cleaned.first else { continue }
            name += first.uppercased() + String(cleaned.dropFirst())
        }

        guard let first = name.first else {
            throw CodegenError.unnameablePath(path: path)
        }
        return first.isNumber ? "_" + name : name
    }

    /// The directory whose templates are components, invoked by bare name.
    private static let componentsPrefix = "components/"

    private static func isSeparator(_ character: Character) -> Bool {
        character == "/" || character == "-" || character == "_" || character == "."
            || character.isWhitespace
    }

    private static func isIdentifierCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "_")
    }
}
