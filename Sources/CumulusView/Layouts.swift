/// The namespace every compiled layout lives in: `app/views/layouts/public.html`
/// compiles to `Layouts.Public`, so a page declares
/// `@layout(Layouts.Public(title: post.title))` (ADR 0004, PRD §4.2).
///
/// Rails analogue: `app/views/layouts/` and `layout "public"` in a
/// controller. The divergence is that a layout is named by a type rather than
/// a string, so a missing layout or a wrong prop is a compile error, and
/// `Layouts.` autocompletes the set.
///
/// Case-less on purpose: it is never instantiated. The template compiler
/// extends it — every template under a view path's leading `layouts/` segment
/// is emitted as `extension Layouts { struct <Name>: Layout { … } }` — and an
/// app never adds members to it by hand. The naming rule is ADR 0007,
/// enforced by `TemplateTypeName`.
public enum Layouts {}
