---
name: cumulus-codegen-contract
description: Verified constraints on the template codegen stage — #sourceLocation semantics, generated-code lint/visibility decisions, the type-name seam #6/#7 must reconcile, the markup-context refusal regions — for planning #5/#6/#7/#8/#10
metadata:
  type: project
---

Facts and decisions from planning the codegen stage (#4) that later
template-compiler plans must build on rather than re-derive:

- `#sourceLocation(file:line:)` is statement-level only. Verified with
  `swiftc -typecheck` (6.3): placing it inside a call's argument list is
  "expected expression". It remaps the *line*; the reported column is the
  generated statement's own column. Codegen plans must not promise
  column-exact diagnostics or pad statements to fake them.
- `.interpolation(swift:)` and directive clauses carry no payload position
  (only `templateHeader`/`layout` carry `RawSwift`), so a `{` on one line
  with its expression on the next maps one line short. Owned by #8
  (position accuracy), not by codegen.
- Generated files begin with `// swift-format-ignore-file` because CI runs
  `swift format lint --strict --recursive Sources Tests Plugins` — anything
  checked in under `Tests/` is linted, including copied generated code.
- The #4 plan chose `internal struct` + synthesized memberwise init (not
  ADR 0004's illustrative `public`), to avoid re-spelling prop types in an
  explicit init (double diagnostics). Changing visibility is a codegen-only
  change plus a golden refresh.
- Type names are derived flat from the view path in one seam
  (`TemplateTypeName.derive`). The #7 plan (2026-09-16) resolves half the
  seam: a leading `components/` segment is stripped (`components/card.html`
  → `Card`, invoked as `<Card>`; three accepted docs — ADR 0004's generated
  Swift, PRD §4.3, issue #7 — spell the bare name). **`layouts/` stays flat
  (`LayoutsPublic`) while ADR 0004 spells `Layouts.Public`** — a named
  follow-up (`public enum Layouts` in CumulusView + `extension Layouts`
  emission) that must land before #10/#11; the compiled corpus bridges it
  with `Models.swift` typealiases (`enum Layouts`, `typealias Card = …`).
  The harness never passes a directory path, so `derive` changes move no
  golden. Verify against `TemplateTypeName.swift` — the #7 implementer may
  have amended it.
- A Swift memberwise init takes labels in declaration order, and a
  component call site is compiled in a different file from the callee's
  header, so **component attributes must be written in header order**
  (swiftc: "argument 'limit' must precede argument 'title'"). Alphabetising
  props would change every controller's `PostsShow(post:currentUser:)` —
  app-facing, rejected in the #7 plan.
- **Proof that generated Swift does *not* compile (wrong prop type, extra
  `children:`) lives in `SourceLocationTests` (runs `swiftc -typecheck`
  against a stub CumulusView; skips without a toolchain), never in a golden
  directory** — the harness pins what the template compiler emits, which is
  valid-looking Swift either way, and a non-compiling copy would break the
  compiled corpus build. Verifying an emitted shape with `swiftc` in the
  scratchpad while planning took minutes and settled every negative-case
  message; do it rather than reasoning about swiftc's diagnostics.
- Harness convention for constructs a stage does not compile yet (used
  by #4–#6, last user is the component construct #7 deletes): codegen
  records a typed `notYetSupported` error and `GoldenRunner.compile`
  filters *only that error* out of the driver's diagnostics, so fixtures
  keep earlier-stage pins without transitional `expected.diagnostics`.
  After #7 nothing is "not yet supported"; a future unbuilt construct
  would need the same pattern re-added, not a `diagnostic-*` fixture.
- Compile proof for generated Swift before the plugin exists lives in
  `Tests/CumulusViewTests/CompiledGoldens/` (verbatim copies of
  `expected.swift` + stub models + a byte-parity test), because
  `CumulusTemplatesTests` must never link `CumulusView` (it would pull
  Vapor into the compiler's inner test loop).

- **Column-caveat wording rule (settled planning #65, 2026-09-23):** the
  canonical statement that `#sourceLocation` remaps the *line* only lives in
  `TemplateCodegen.swift` § "What `#sourceLocation` can and cannot do". A
  comment or doc that says "reported at the template *line*" is accurate and
  is left alone; only wording that implies a *point* ("positions the
  statement at the `{`", "needs the column because of `#sourceLocation`")
  gets corrected, by linking that section. Never pin swiftc's reported
  column in a test — it is codegen indentation, not the claim. Verified on
  Swift 6.2.4 and 6.4: an empty `if` condition is `missing condition in
  'if' statement` on both, so `SourceLocationTests` may pin that substring.

**Why:** These were each a judgment call or a verified language fact;
re-deciding them per issue would fork the golden corpus.

- Codegen is the one stage that sees text and interpolations together
  with no golden-format fallout, so markup-context logic (attribute
  quoting, #5) lives there as text rewriting, never in the lexer/tokens.
  No existing fixture interpolates inside a plain HTML tag, a comment or a
  `<script>` (only `codegen-coalesced-text`'s `<title>{ title }</title>`
  sits inside a text element), so context-sensitive codegen changes must
  leave every existing `expected.swift` byte-identical — a moved golden
  means a false positive.

- `MarkupContext` (#5, amended after PR #40 review) is a *set of scanner
  paths*, not one linear feed: codegen snapshots it at every directive,
  runs each arm from the snapshot (implicit empty arm for `@if` without a
  terminal `@else` and for loops; none for `@switch`), and unions the
  exits. Disagreement is `State.ambiguous` and only an *interpolation*
  there is diagnosed (`interpolationInAmbiguousContext`); disagreement
  alone is never an error. A loop body whose exit is not a subset of its
  entry and that contains an interpolation is refused (second-iteration
  hazard). Any later stage that emits a body — `@children`, component
  bodies (#6/#7) — must say which entry state that body is scanned from
  and how its exit joins back; "just feed it linearly" is the bug #40
  had to fix.

- *(#5 Amendment 4, 2026-09-16 — supersedes Amendment 3, which was never
  built)* The template language **refuses `{ expr }` inside an HTML
  comment of any spelling (incl. bogus comments, DOCTYPE, the `<!` prefix),
  inside `<script>` in HTML or inline SVG, and inside `<![CDATA[`**; a
  `<script>` whose content contains `<!--` poisons the rest of the page
  (path `scriptUnmodelled`, never rejoins). `<style>`, `<title>`,
  `<textarea>` and the other RCDATA/RAWTEXT elements stay legal with a
  fork (region path / data path) and refuse while an end-tag prefix is
  partly matched. Region-opening tags fork because only the tree builder
  knows whether the tokenizer switches; codegen acts on
  `MarkupContext.verdict`, whose combine order is load-bearing (script
  refusal > comment refusal > unknown > agreement > fork disagreement).
  Planned `CodegenError` cases: seven (`interpolationInComment`,
  `interpolationInScript`, `interpolationInTextElement` are the new ones;
  no `interpolationInMarkupDeclaration`). Values reach JavaScript through
  `data-` attributes — the Prose Stimulus pattern
  (`data-*-value="<%= … %>"`, JSON via `.to_json`); Prose's layout theme
  script is the one view the port must rewrite for this. Acceptance for
  scanner changes is the html5lib harness in `tools/review/html5-oracle/`
  (review-time only; never CI or `Package.swift`), with committed
  `pass-N-baseline/` directories the implementer must reproduce. Verify
  all of this against the source before citing — the implementer may have
  amended it.

**How to apply:** Cite this when planning #5 (emits `buffer.text`, plus attribute quotes),
#6/#7 (naming + delete the `notYetSupported` paths; `@children` inside a
refused region is refused too — say so), #8 (payload positions,
end-to-end `#sourceLocation` test), #10 (the plugin writes what
`TemplateCodegen.emit()` returns). Verify against `Sources/CumulusTemplates`
first — the implementer may have amended the plan. Related:
[[cumulus-view-runtime-contract]], [[cumulus-golden-harness-contract]],
[[spec-anchored-grammar]].

- **Probe every ADR "Generated Swift" sketch under `-warnings-as-errors`
  before planning against it (learned planning #29, 2026-09-28).** The
  compiled-golden corpus (`Tests/CumulusViewTests/CompiledGoldens`) is a
  root-package target, so a *warning* in an emitted shape is a red build.
  ADR 0009's `self.head?.render(…)` for `@slot` inside `@if let head { }`
  warns "value 'head' was defined but never used" on 6.4 and 6.2.4; the
  warning-free spelling is `(head as Slot?)?.render(into: &buffer,
  context: context)` (reads the shadowing local when there is one, the
  stored `Slot?` otherwise; a non-Slot shadow is a hard error at the
  template line). Planned as an extends-record (0014) rather than an edit
  to 0009. Verify against `TemplateCodegen.swift` — the implementer may
  have amended the spelling.
- **Named-slot diagnostic placement (decided in the #29 plan):** header
  shape (`head: Slot` → `plainSlotProp`, `@slot(a b)` → `malformedSlotName`)
  is the parser's; `@fill` block shape (`fillMissingBlock`, `unclosedFill`)
  is the lexer's; every *placement* rule that needs whole-file knowledge or
  benefits from collection (`fillWithoutLayout`, `fillOutOfPlace`,
  `duplicateFill`, `fillInComponentBody`, `undeclaredSlot`,
  `slotOutsideContent`) is codegen's. `.fill` nodes do not interrupt a
  text run, so newlines around fills coalesce into `children`'s first
  `raw` — the same rule as text around `@layout`; do not flush at fills.
