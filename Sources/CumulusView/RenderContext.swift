/// Per-render state templates can read.
///
/// Rails analogue: the view context (`ActionView::Base`) an ERB template's
/// compiled method runs against — the object behind `flash`, `csrf_meta_tags`
/// and friends. It diverges deliberately: Rails' view context is an open
/// object carrying the whole controller's world, while this one carries only
/// values a template was given, so what a template can reach is visible in
/// this file rather than discovered at runtime.
///
/// It exists so the render signature (`render(into:context:)`, ADR 0004) is
/// stable while it fills in. M1 gave it the asset members below (ADR 0011);
/// M2 gave it `flash` (ADR 0029) and the CSRF members (ADR 0028, ADR 0032).
/// M3's mail renders with the empty context, `RenderContext()`: no flash, no
/// form token, no importmap, and a relative ``assetPath(_:)`` (ADR 0042
/// decision 3). No member was added for it.
///
/// ## Growth policy
///
/// This type is a fence, not a bag. A member is added only when all of these
/// hold:
///
/// - A page in the *current* milestone cannot render without it. The member's
///   doc comment names the milestone that pulled it. No member is added
///   because a later milestone will probably want it.
/// - It lands as a `let`, set once by the framework's render entry point and
///   read by templates. Anything that must change during a render is a buffer
///   concern, not a context one.
/// - It went through `/design-api` and an ADR first. Anything a template can
///   name (`{ context.x }`) is app-developer-facing API, so it takes the ADR
///   gate like any other. ADR 0028 settled `csrfTokenField` and
///   `csrfMetaTags`, both `SafeHTML`, added by #210 (M2; the field's exact
///   output is ADR 0032 decision 4). ADR 0029 settled `flash`, added by
///   #209 (M2).
/// - It is a plain value. Never a `Vapor.Request`, never anything
///   request-typed: `CumulusView` renders with no request in hand (tests,
///   mailers, jobs), which is also why this target depends on nothing.
///
/// Per-request values a template reads (site settings, navigation) are not
/// members: they are `RequestLocal`s set by a before filter (CumulusCore,
/// ADR 0010 §4).
///
/// And there is one of it: no protocol, no generic parameter, no `any`. If a
/// second kind of context ever seems necessary, that is a gap to file, not a
/// change to make quietly.
public struct RenderContext: Sendable {
    /// Logical asset path → the path it is served at. Filled from the
    /// production manifest; empty in development and testing, where every
    /// asset is served under its logical name. Internal so templates have one
    /// spelling, ``assetPath(_:)``. Pulled by M1, ADR 0011.
    let assetPaths: [String: String]

    /// The importmap `<script type="importmap" data-turbo-track="reload">`,
    /// one `<link rel="modulepreload">` per preloaded pin, and
    /// `<script type="module">import "application"</script>`. Empty when no
    /// importmap is configured (`app.cumulus.assets.configure(importmap:)`).
    ///
    /// Rails analogue: `javascript_importmap_tags`. Pulled by M1, ADR 0011.
    public let importmapTags: SafeHTML

    /// The `notice` and `alert` this page shows: the message the previous
    /// request left with `req.flash` or `.redirect(to:notice:alert:)`, and
    /// any given to `render(page, notice:, alert:)` for this page only.
    /// Empty when there is none.
    ///
    /// Rails analogue: `flash` in a view. Pulled by M2, ADR 0029.
    public let flash: FlashMessages

    /// The hidden form field carrying the form token:
    /// `<input type="hidden" name="authenticity_token" value="…" autocomplete="off">`.
    /// Put it first in every form that is not a GET. `autocomplete="off"`
    /// stops a browser restoring a token from before `resetFormToken()` on
    /// reload. Empty when the page has no token (its route is outside
    /// `StartFormToken`).
    ///
    /// Rails analogue: the hidden field `form_with` writes
    /// (`token_tag`). Pulled by M2, ADR 0028 decision 4 and ADR 0032
    /// decision 4.
    public let csrfTokenField: SafeHTML

    /// `<meta name="csrf-param" content="authenticity_token">` and
    /// `<meta name="csrf-token" content="…">`, on two lines: the names Turbo
    /// reads to send `X-CSRF-Token`. Put it in the layout's `<head>`. Empty
    /// when the page has no token.
    ///
    /// Rails analogue: `csrf_meta_tags`. Pulled by M2, ADR 0028 decision 4.
    public let csrfMetaTags: SafeHTML

    /// Creates a render context. The framework's render entry point
    /// (`Rendered.encodeResponse` in CumulusCore) fills it; tests, mailers
    /// and jobs pass what they need, or nothing for the empty context.
    /// `assetPaths` and `importmapTags` were pulled by M1 (ADR 0011);
    /// `flash`, empty by default, by M2 (ADR 0029); `csrfToken`, which fills
    /// ``csrfTokenField`` and ``csrfMetaTags`` HTML-escaped and leaves both
    /// empty when `nil` or empty, by M2 (ADR 0028).
    public init(
        assetPaths: [String: String] = [:],
        importmapTags: SafeHTML = SafeHTML(trusted: ""),
        flash: FlashMessages = FlashMessages(),
        csrfToken: String? = nil
    ) {
        self.assetPaths = assetPaths
        self.importmapTags = importmapTags
        self.flash = flash
        if let csrfToken, !csrfToken.isEmpty {
            let token = HTMLBuffer.escape(csrfToken)
            self.csrfTokenField = SafeHTML(
                trusted: #"<input type="hidden" name="authenticity_token" value=""# + token
                    + #"" autocomplete="off">"#)
            self.csrfMetaTags = SafeHTML(
                trusted: #"<meta name="csrf-param" content="authenticity_token">"# + "\n"
                    + #"<meta name="csrf-token" content=""# + token + #"">"#)
        } else {
            self.csrfTokenField = SafeHTML(trusted: "")
            self.csrfMetaTags = SafeHTML(trusted: "")
        }
    }

    /// The path to serve `logicalPath` at: `/assets/<name>-<digest>.<ext>`
    /// in production, `/assets/<logicalPath>` otherwise.
    ///
    /// Rails analogue: `asset_path`. An unknown path is not an error at
    /// render: it returns `/assets/<logicalPath>`, which the asset
    /// middleware answers with a 404 that logs the missing name. Pulled by
    /// M1, ADR 0011.
    ///
    /// The path is relative, so it is useless in a mail, which renders with
    /// the empty context: a mail template must not call this (ADR 0042
    /// decision 3). Nothing enforces that.
    public func assetPath(_ logicalPath: String) -> String {
        assetPaths[logicalPath] ?? "/assets/" + logicalPath
    }
}
