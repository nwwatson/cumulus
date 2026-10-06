/// Per-render state templates can read.
///
/// Rails analogue: the view context (`ActionView::Base`) an ERB template's
/// compiled method runs against — the object behind `flash`, `csrf_meta_tags`
/// and friends. It diverges deliberately: Rails' view context is an open
/// object carrying the whole controller's world, while this one carries only
/// values a template was given, so what a template can reach is visible in
/// this file rather than discovered at runtime.
///
/// **It is empty, and that is the M0 answer.** No page in the milestone needs
/// anything from it; it exists so the render signature
/// (`render(into:context:)`, ADR 0004) is stable while it fills in.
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
///   gate like any other. The known future candidates — `csrfTokenField`
///   (M2), flash (M2) — are named here as the fence, not as a promise. Asset
///   paths and the importmap (M1) are decided in ADR 0011 and land in #116.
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
    /// Creates the empty render context.
    public init() {}
}
