/// What a template compiles to, read from its view path's extension
/// (ADR 0012): `.html` is a `Template` over an `HTMLBuffer`, `.xml` and `.rss`
/// are an `XMLTemplate` over an `XMLBuffer`, and `.txt` is a `TextTemplate`
/// over a `TextBuffer`. The extension fixes the content type, so there is no
/// per-request format and no `as:` at the call site.
///
/// Rails analogue: the format segment of a template's file name
/// (`index.xml.builder`, `index.text.erb`) that `respond_to` selects at
/// request time. The divergence is that here the format belongs to the
/// generated *type*, fixed when the template compiles.
///
/// The format decides three things beyond the conformance codegen emits:
///
/// - **Markup scanning.** `.xml` and `.rss` lex and scan as HTML does — the
///   markup scanner already accepts the `<?xml …?>` prolog, namespaced names
///   and self-closing elements, and refuses `{ }` inside `<?…?>`. `.txt` has
///   the scanner off: `<` and a capitalised word after it are text.
/// - **Directive lines.** Every non-HTML format drops a line holding only
///   directive syntax, the `@template(…)` line included (`LineTrimmer`). HTML
///   keeps today's whitespace.
/// - **HTML-only constructs.** Components, `@layout`, `@children` and slots
///   exist only in `.html`; codegen refuses them elsewhere.
public enum TemplateFormat: String, Sendable, CaseIterable {
    case html
    case xml
    case rss
    case txt

    /// The format of the template at `viewPath`, from its last extension. A
    /// path with any other extension, or none, is `.html` — the build plugin
    /// only ever passes the four, and HTML is what every other caller means.
    public init(viewPath: String) {
        let name = viewPath.split(separator: "/", omittingEmptySubsequences: false).last ?? ""
        guard let dot = name.lastIndex(of: ".") else {
            self = .html
            return
        }
        self = TemplateFormat(rawValue: String(name[name.index(after: dot)...])) ?? .html
    }

    /// Every template extension, dot included, in case order — the one list
    /// `TemplateTypeName.derive` strips and the compiler tool's usage names.
    public static let extensions: [String] = allCases.map { ".\($0.rawValue)" }

    /// Whether this is HTML, the format every HTML-only construct requires.
    public var isHTML: Bool { self == .html }

    /// Whether the lexer drops lines that hold only directive syntax
    /// (ADR 0012's two whitespace rules) — every format but HTML.
    public var trimsDirectiveLines: Bool { !isHTML }

    /// Whether the markup scanner runs: capitalised tags lex as components and
    /// codegen judges each interpolation's markup context. Off for `.txt`,
    /// whose bytes are never parsed as markup.
    public var scansMarkup: Bool { self != .txt }

    /// The `XMLMediaType` case codegen writes into an XML template's
    /// `static let mediaType` (`rss` or `xml`), or `nil` for a format that is
    /// not XML. Spelled rather than typed: `XMLMediaType` is CumulusView's, and
    /// this module imports nothing.
    public var mediaType: String? {
        switch self {
        case .xml, .rss: return rawValue
        case .html, .txt: return nil
        }
    }
}
