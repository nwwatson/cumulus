/// The name of the Swift type the compiler emits for a view: `posts/show.html`
/// → `PostsShow`, so a controller writes `render(PostsShow(post: post))`
/// (PRD §4.3); `layouts/public.html` → `Layouts.Public`, so a page writes
/// `@layout(Layouts.Public(title: post.title))` (ADR 0004).
///
/// Rails analogue: `ActionView::Template`'s `#{virtual_path}`-derived compiled
/// method name (`_app_views_posts_show_html_erb__…`). The divergence is that
/// this name is public API — an app developer types it — so it is
/// UpperCamelCase rather than a mangled internal symbol.
///
/// The rule is deliberately flat and mechanical, and lives here alone so that
/// a directory's special case is a change to one function (ADR 0007):
///
/// - **Views root.** The views root is the first `views` directory beneath the
///   target's directory, and a view path is everything after it
///   (`app/views/posts/show.html` → `posts/show.html`);
///   `CumulusTemplatePlugin` restates this one sentence *and this derivation*,
///   because it names the generated file `<qualified>.swift` (ADR 0020) and
///   plugins cannot import this module.
/// - **Extension.** The name is the view path minus its template extension
///   (ADR 0012 extends 0007): `feeds/index.rss` → `FeedsIndex`,
///   `robots/index.txt` → `RobotsIndex`. Two views with one stem
///   (`feeds/index.html`, `feeds/index.rss`) therefore name one type.
/// - **Flat.** The view path names one flat type (`admin/posts/index.html` →
///   `AdminPostsIndex`); see `derive(fromViewPath:)` for the characters.
/// - **`components/`.** A leading `components/` segment is dropped, so
///   `components/card.html` is the bare `Card` and a template invokes it as
///   `<Card …>` — the spelling ADR 0004 and PRD §4.3 use (#7).
/// - **`layouts/`.** A leading `layouts/` segment names the rest of the path,
///   flat, inside the `Layouts` namespace CumulusView declares:
///   `layouts/public.html` → `Layouts.Public`, `layouts/admin/base.html` →
///   `Layouts.AdminBase`. Codegen emits the struct inside
///   `extension Layouts { … }` (#47).
/// - **First segment, exact spelling.** Only a path's first segment is ever
///   special, and only when it is exactly `components` or `layouts`:
///   `admin/layouts/x.html` → `AdminLayoutsX`, `Layouts/public.html` →
///   `LayoutsPublic`, `layouts/components/x.html` → `Layouts.ComponentsX`.
public struct TemplateTypeName: Equatable, Sendable {
    /// The enum the type is declared inside (`Layouts`), or `nil` for a type
    /// declared at the top level of the module.
    public let namespace: String?
    /// The struct's own name — `Public` for `Layouts.Public`.
    public let name: String

    public init(namespace: String? = nil, name: String) {
        self.namespace = namespace
        self.name = name
    }

    /// The name as Swift code outside the type spells it: `Layouts.Public`,
    /// or `PostsShow` when there is no namespace.
    public var qualified: String {
        namespace.map { "\($0).\(name)" } ?? name
    }

    /// Derives the type name for a view path *relative to the views root*.
    ///
    /// The type is the view path minus its template extension (ADR 0012
    /// extends 0007): one trailing `.html`, `.xml`, `.rss` or `.txt`
    /// (`TemplateFormat.extensions`) is dropped — only the last, so
    /// `feed.rss.html` is `FeedRss` — and so is a leading `components/` or
    /// `layouts/` segment — only the first segment, and only when it is
    /// exactly `components` or `layouts` (`admin/components/x.html` →
    /// `AdminComponentsX`); `layouts/` puts the result in the `Layouts`
    /// namespace. The rest is split on `/`, `-`, `_`, `.` and whitespace;
    /// characters outside `[A-Za-z0-9_]` are dropped; each remaining piece has
    /// its first character uppercased and the pieces are concatenated
    /// (`components/comment_row.html` → `CommentRow`,
    /// `components/forms/field.html` → `FormsField`, `posts/RSS.html` →
    /// `PostsRSS`). A name that would begin with a digit gains a leading `_`.
    ///
    /// - Throws: `CodegenError.unnameablePath` when nothing nameable remains.
    public static func derive(fromViewPath path: String) throws(CodegenError) -> TemplateTypeName {
        var body = Substring(path)
        var namespace: String?
        let suffixes = TemplateFormat.extensions.filter { body.hasSuffix($0) }
        if let suffix = suffixes.max(by: { $0.count < $1.count }) {
            body = body.dropLast(suffix.count)
        }
        if body.hasPrefix(componentsPrefix) {
            body = body.dropFirst(componentsPrefix.count)
        } else if body.hasPrefix(layoutsPrefix) {
            body = body.dropFirst(layoutsPrefix.count)
            namespace = layoutsNamespace
        }

        var name = ""
        for piece in body.split(whereSeparator: isSeparator) {
            let cleaned = piece.filter(isIdentifierCharacter)
            guard let first = cleaned.first else { continue }
            name += first.uppercased() + String(cleaned.dropFirst())
        }

        guard let first = name.first else {
            throw CodegenError.unnameablePath(path: path)
        }
        return TemplateTypeName(namespace: namespace, name: first.isNumber ? "_" + name : name)
    }

    /// The directory whose templates are components, invoked by bare name.
    private static let componentsPrefix = "components/"

    /// The directory whose templates are layouts, named inside `Layouts`.
    private static let layoutsPrefix = "layouts/"

    /// CumulusView's `public enum Layouts {}`, which codegen extends.
    private static let layoutsNamespace = "Layouts"

    private static func isSeparator(_ character: Character) -> Bool {
        character == "/" || character == "-" || character == "_" || character == "."
            || character.isWhitespace
    }

    private static func isIdentifierCharacter(_ character: Character) -> Bool {
        character.isASCII && (character.isLetter || character.isNumber || character == "_")
    }
}
