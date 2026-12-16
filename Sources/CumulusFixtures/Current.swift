import CumulusCore

/// What the layout reads about the site on every render.
///
/// Exists to integration-test request context (#113, ADR 0010 §4): the
/// fixture's one `RequestLocal`'s value type.
struct SiteContext: Sendable, Equatable {
    let name: String
}

/// The fixture's request-scoped values. Rails analogue: `Current`
/// (`ActiveSupport::CurrentAttributes`). `site` is set by
/// ``LoadSiteContext`` and read by `views/layouts/public.html`;
/// `apiTokenName` is set by ``RequireAPIToken`` and read by
/// ``ApiNotesController`` (#439).
enum Current {
    static let site = RequestLocal<SiteContext>()
    static let apiTokenName = RequestLocal<String>()
}
