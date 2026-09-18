import CumulusView

/// Test glue, not a naming decision: ADR 0004 spells a layout reference
/// `Layouts.Public`, while `TemplateTypeName.derive`'s flat rule (until #47
/// lands) names the compiled companion for `layouts/public.html` the flat
/// `LayoutsPublic`. This alias lets `@layout(Layouts.Public(title: …))`
/// compile as ADR 0004 spells it, mirroring
/// `Tests/CumulusViewTests/CompiledGoldens/Models.swift`. Delete this file
/// when #47 makes codegen emit `Layouts.Public` itself.
enum Layouts {
    typealias Public = LayoutsPublic
}
