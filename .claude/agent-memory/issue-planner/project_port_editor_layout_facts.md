---
name: cumulus-port-editor-layout-facts
description: Facts probed or read while planning #451 (editor layout, drawer, preview, mobile sidebar) - a plain `Slot` named prop is refused (issue sketches get this wrong), in-tag `@if let` with interpolated attributes compiles, RenderedForm reads `form=` controls, the port's newsletter editor has no autosave, the Save button is a port-only keep, morph refresh clashes with it, where a template compiler binary can be found
metadata:
  type: project
---

Planned 2026-12-16 (cumulus 22c495e, prose-swift f3a9753). Re-check before citing.

- **Issue sketches write `name: Slot` for a named slot; the compiler refuses it** (ADR 0009: only
  `Slot?`; message "a named slot is optional, write drawer: Slot?"). Treat as a spelling
  correction in the plan, not a gap.
- **Probed with the template compiler (no swift build):** a layout with two `Slot?` props; a page
  with two `@fill` blocks holding a component call with children and controls with `form="x"`;
  an in-tag `@if let v { data-a={ v.x } data-b={ v.y } }` between other attributes.
- **A compiler binary without building:** `<checkout>/.build/out/Products/Debug/cumulus-template-compiler`
  in the shared cumulus checkout or any `prose-swift-*` worktree that has built. Check its date
  against `git log -- Sources/CumulusTemplates`.
- **The worktree the plan is written into can be far behind**; the coordinator fast-forwards the
  shared checkout `/Users/nwwatson/Projects/full-stack-vapor/cumulus` and prose-swift builds
  against that. Read framework facts there.
- `RenderedForm` (ADR 0028) reads controls anywhere on the page whose `form` attribute names the
  form, so settings moved out of a `<form>` still round-trip in tests. A CSS-`hidden` control
  still submits.
- **The port's newsletter editor has no autosave and no JSON twin** (cumulus#310 decision 3), and
  its send/schedule forms carry the audience the page showed. No M5 issue owns newsletter
  autosave. Posts and pages autosave.
- **The port keeps a Save button Prose's editor lacks**; `pagesWireAutosave` pins that
  `preventSubmit` is not wired. Prose's `turbo_refreshes_with method: :morph` assumes no form
  submit, so porting it alongside the Save button resets JS-toggled classes without a reconnect.
- `Post.Draft` has no tags, visibility or featured image until #444, #453, #450: an issue
  criterion listing them for a form test is flagged, not planned.
- Prose paths issues misstate: the editor partials are `app/views/layouts/editor/_*.html.erb`.
  `post_preview_controller.js` builds its URL as autosave's `urlValue` + `/preview`.
- Heavy runs go through `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh`; each
  session has a private Mongo port. `tailwindcss` on PATH is still v3.

**Why:** the issue's layout header would not have compiled, and "newsletters use the layout"
hid the missing autosave; both only showed by probing and reading the controller.

**How to apply:** any later editor-chrome port (#444 tag picker, #453 visibility, #450 featured
image, #466 AI tab, #255 Lexxy) and any issue whose sketch declares a named slot. Related:
[[cumulus-port-admin-twin-facts]], [[cumulus-port-admin-layout-facts]], [[cumulus-port-view-facts]].
