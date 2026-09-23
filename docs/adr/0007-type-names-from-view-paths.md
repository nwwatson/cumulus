# 0007 — Type names from view paths

**Status:** accepted · 2026-09-22 · extends 0004 (does not supersede it)

ADR 0004 spells a layout reference `@layout(Layouts.Public(title: …))` and a
component call `Card(title: …)`, and PRD §4.3 spells a page
`render(PostsShow(…))`; none of them says how a template's path becomes the
Swift type those spellings name. This record states the rule
`TemplateTypeName.derive` enforces. Decided in issue #47, gathering what
#7 (components) and #10 (the views root) settled along the way.

**Views root.** A template's view path is everything after the first `views`
directory beneath the target directory (`app/views/posts/show.html` →
`posts/show.html`). `CumulusTemplatePlugin` errors on an `.html` with no
`views` ancestor.

**Flat rule.** The view path minus `.html` is split on `/`, `-`, `_`, `.` and
whitespace; characters outside `[A-Za-z0-9_]` are dropped; each piece is
capitalised and the pieces are concatenated. A digit-leading name gains a
leading `_`. So `posts/show.html` → `PostsShow` and `admin/posts/index.html`
→ `AdminPostsIndex`. A path with nothing nameable in it is a compiler error
(`CodegenError.unnameablePath`).

**`components/`.** A leading `components/` segment is dropped, and the rest of
the path is flat: `components/card.html` → `Card`, invoked as `<Card …>`, and
`components/forms/field.html` → `FormsField`. (Decided by #7; recorded here.)

**`layouts/`.** A leading `layouts/` segment names the rest of the path, flat,
*inside the `Layouts` namespace*: `layouts/public.html` → `Layouts.Public`,
`layouts/admin/base.html` → `Layouts.AdminBase`. `Layouts` is a case-less
`public enum Layouts {}` in CumulusView, and codegen emits
`extension Layouts { struct Public: Layout { … } }`. The two directories get
different treatment because their types are named in different places. A
component is invoked by a bare capitalised tag (ADR 0002), so its type must be
bare. A layout is named in Swift (`@layout(…)`), where `Layouts.` reads the way
Rails's `layout "public"` does and autocompletes the set.

**Only the first segment, and only that spelling.** `admin/layouts/x.html` →
`AdminLayoutsX`; `components/layouts/x.html` → `LayoutsX`;
`layouts/components/x.html` → `Layouts.ComponentsX`. `layouts.html` → the flat
type `Layouts` in the app module. The app's own `Layouts` then shadows
CumulusView's, and the emitted extensions attach to it. That compiles and does
no harm, but it is pointless, so don't do it. The match is on the exact string
`layouts/`. A `Layouts/` directory therefore names the flat `LayoutsPublic`,
even on a case-insensitive macOS filesystem. The rule is the same on both
platforms; only the filesystem's tolerance differs. The compiler refuses
neither case.

**Access.** Generated structs are `internal` (the #4 decision), whether nested
or not. A test target reaches `Layouts.Public` through `@testable import`, the
same way it reaches `PostsShow`. Two modules that each extend `Layouts` with
the same nested name do not collide, because each module sees its own internal
member. (A single module that imports both — for instance a test target that
`@testable import`s two such modules — would find `Layouts.<Name>` ambiguous
at the use site; no target in this repo does that, and an app has one views
root, so the case does not arise in practice.)

**Rejected.** The app-side `enum Layouts { typealias Public = LayoutsPublic }`
glue this issue deletes: it hid a naming decision in three copies (the
compiled corpus's `Models.swift`, `CumulusFixtures`, and the `cumulus new` app
template). `@layout("public")` string lookup: stringly typed, against
CLAUDE.md. A namespace per directory (`Layouts.Admin.Base`): it needs an enum
per directory, and nothing pulls it. A `Pages`/`Views` namespace for all other
views: PRD §4.3 spells `render(PostsShow(…))` bare.

**Consequences.** CumulusView gains `Layouts`. `TemplateTypeName` is now a value
carrying an optional namespace, and codegen wraps a namespaced struct in the
extension (pragmas stay at column 0). The golden harness compiles a companion
that sits in a subdirectory of its fixture by its fixture-relative view path,
so `layout-basic/layouts/public.html` derives `Layouts.Public` just as an
app's layout does. The three glue files are gone. The pins are
`TemplateTypeNameTests`,
`Tests/CumulusTemplatesTests/Goldens/layout-basic/layouts/public.expected.swift`,
`CompiledGoldenTests` and `FixtureTemplateTests`. The `@children` placement and
reserved-prop-name record (#71) is a sibling extension of 0004, kept in its own
file.
