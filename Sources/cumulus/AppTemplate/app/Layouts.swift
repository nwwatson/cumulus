import CumulusView

/// Test glue, not a naming decision: ADR 0004 spells a layout reference
/// `Layouts.Application`, while `TemplateTypeName.derive`'s flat rule
/// (until #47 lands) names the compiled companion for
/// `layouts/application.html` the flat `LayoutsApplication`. This alias
/// lets `@layout(Layouts.Application(title: …))` compile as ADR 0004 spells
/// it. Delete this file when #47 makes codegen emit `Layouts.Application`
/// itself.
enum Layouts {
    typealias Application = LayoutsApplication
}
