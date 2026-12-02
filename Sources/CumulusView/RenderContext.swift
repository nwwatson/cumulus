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
/// stable while it fills in. M1 gave it the asset members below (ADR 0011).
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
///   gate like any other. ADR 0028 settled
///   `csrfTokenField` and `csrfMetaTags`, both `SafeHTML`, which #210 adds
///   (M2). Flash (M2) is named here as the fence, not as a promise.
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
    /// importmap is configured (`app.assets.configure(importmap:)`).
    ///
    /// Rails analogue: `javascript_importmap_tags`. Pulled by M1, ADR 0011.
    public let importmapTags: SafeHTML

    /// Creates a render context. The framework's render entry point
    /// (`Rendered.encodeResponse` in CumulusCore) fills it; tests, mailers
    /// and jobs pass what they need, or nothing for the empty context.
    /// Pulled by M1, ADR 0011.
    public init(
        assetPaths: [String: String] = [:],
        importmapTags: SafeHTML = SafeHTML(trusted: "")
    ) {
        self.assetPaths = assetPaths
        self.importmapTags = importmapTags
    }

    /// The path to serve `logicalPath` at: `/assets/<name>-<digest>.<ext>`
    /// in production, `/assets/<logicalPath>` otherwise.
    ///
    /// Rails analogue: `asset_path`. An unknown path is not an error at
    /// render: it returns `/assets/<logicalPath>`, which the asset
    /// middleware answers with a 404 that logs the missing name. Pulled by
    /// M1, ADR 0011.
    public func assetPath(_ logicalPath: String) -> String {
        assetPaths[logicalPath] ?? "/assets/" + logicalPath
    }
}
