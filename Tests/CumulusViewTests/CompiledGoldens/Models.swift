import CumulusView

/// The types the copied golden templates reference.
///
/// The compiled corpus proves that what codegen emits is *buildable* Swift —
/// under Swift 6 strict concurrency, where `Template: Sendable` makes a
/// non-`Sendable` prop a build error — so these stand in for the app models a
/// real view would be given, and nothing more. They are the smallest set the
/// copied fixtures name.
struct Post: Sendable {
    var title: String
    var isVisible: Bool = true
    /// Trusted markup — the `SafeHTML` half of the by-type escaping proof.
    var body: SafeHTML = SafeHTML(trusted: "")
    /// An optional, so a fixture can pin that `nil` renders nothing.
    var subtitle: String? = nil
}

struct User: Sendable {
    var name: String
}

/// A link target, so a fixture can interpolate into attribute values.
struct Tag: Sendable {
    var name: String
    var path: String
    var slug: String
    var isNew: Bool = false
}

enum Status: Sendable {
    case published
    case draft
    case archived
}

/// Test glue, not a naming decision: ADR 0004 spells the layout
/// `Layouts.Public`, while `TemplateTypeName.derive`'s flat rule names the
/// compiled companion `LayoutBasicLayout`. Which spelling generated code uses
/// for `layouts/` (and `components/`) is deferred to #7; until then this alias
/// lets the `@layout(Layouts.Public(…))`, `Layouts.Inner(…)` and
/// `Layouts.Outer(…)` goldens compile as written.
enum Layouts {
    typealias Public = LayoutBasicLayout
    typealias Inner = LayoutNestedInner
    typealias Outer = LayoutNestedOuter
}
