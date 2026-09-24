# 0008 — Where `@children` is refused, and the header names generated templates reserve

**Status:** accepted · 2026-09-23 · extends 0004 (does not supersede it)

ADR 0004 locks `children: Slot` and `@children` and names `children` as
the one reserved prop name; ADR 0005 says where `{ expr }` is refused and
is silent on `@children`. This record states two rules the compiler has
enforced since #6 (PR #42) and #43 (PR #70), because a reader of 0005
would reasonably infer that `@children` follows the `{ expr }` rules, and
it does not.

## Where `@children` is refused

A slot emits markup, not an escaped value, so `@children` is legal only
where *every* path through the template is in element content
(`MarkupContext.isElementText`: all paths in the `text` state); anywhere
else it is `CodegenError.childrenOutsideContent`, reported at the
`@children`, with the remedy "move it out of this attribute value, tag,
comment, `<script>` or text element … and make every `@if` arm and loop
body before it leave the markup in element content". Concretely:

- **In an attribute value, quoted or not, or anywhere inside a tag** —
  `<a title="@children">`, `<a title=@children`, `<a @children>`,
  `<@children`. This is stricter than 0005: a quoted `{ expr }` is a legal
  attribute value, `<a title="{ expr }">`, because escaping makes it inert
  there; a slot's markup would not be. Pinned by
  `CodegenChildrenTests.refusedOutsideElementContent` (prefixes
  `<a title="`, `<a title=x`, `<a href=`, `<div `, `<`) and the golden
  `diagnostic-children-outside-content`.
- **In a comment, a `<!DOCTYPE>`, a `<![CDATA[` section, or after the `<!`
  that opens one** — the same positions 0005 refuses with
  `interpolationInComment`. Same test, prefixes `<!-- `, `<!`,
  `<!DOCTYPE `, `<![CDATA[`. A closed comment before it is fine
  (`<!-- x -->@children`, `acceptedInElementContent`).
- **Inside `<script>`, and anywhere after a `<script>` whose content
  contains `<!--`** — 0005's `interpolationInScript` positions. Same test,
  prefixes `<script>`, `<script><!-- x --></script><p>`; a closed script
  without `<!--` is fine (`<script>x</script>@children`,
  `acceptedInElementContent`).
- **Inside a text element** — `<title>`, `<textarea>`, `<style>`,
  `<noscript>` and the rest of the browser's raw-text set (`xmp`,
  `iframe`, `noembed`, `noframes`, `plaintext`; `MarkupContext.swift`,
  the `rawText` closer list) — and while such an element's end tag is
  partly written (`<title>x</tit@children`). This is the second place
  the rule is stricter than 0005: `<title>{ expr }</title>` in HTML is
  legal there (the verdict is *plain*; 0005 refuses only where an SVG or
  MathML reading would place the value differently), but a slot's markup
  would render as the element's text. Same test, prefixes `<title>`,
  `<textarea>`, `<style>`, `<noscript>`, `<title>x</tit`. Inside inline
  SVG, `<svg><title>x</title></svg>@children` is fine — there `<title>`
  is markup and has closed (`acceptedInElementContent`).
- **After an `@if` whose arms leave the markup in different places**, or
  an `@if` with no `@else` that leaves it somewhere else, and **inside an
  arm that was entered in a quoted value** — the same join 0005 refuses as
  `interpolationInAmbiguousContext`. Pinned by
  `refusedAfterAnIfThatOpensAQuote`, `refusedAfterDisagreeingArms`,
  `refusedInsideAnArmInAQuotedValue`; agreeing arms are fine
  (`acceptedAfterAgreeingArms`).
- **After a loop whose body is not state-neutral** —
  `refusedAfterANonNeutralLoop`; a neutral loop is fine
  (`acceptedAfterANeutralLoop`).
- **Inside a loop body that does not return the markup to element
  content** (the #6 round-2 correction). The body is judged once, from
  the loop's entry state; iteration two enters it in the state iteration
  one left, so a `@children` that sits in element text on the first pass
  is refused when the body's exit is elsewhere — exactly as an
  interpolation there is `interpolationInAmbiguousContext`. The loop rule
  reports the first hazard in source order, an interpolation or a
  `@children`, whichever comes first (`TemplateCodegen.firstHazard`).
  Pinned by `refusedInsideANonNeutralLoopBody` (`@for` and `@while`),
  `refusedInsideANonNeutralLoopBodyNestedInAnIf`,
  `…NestedInAnElse`, `…ThatLeavesACommentOpen` and
  `firstHazardInSourceOrderWins`; a neutral body is fine
  (`acceptedInsideANeutralLoopBody`, `nestedNeutralLoopInsideANeutralLoop`).

`@children` does not move the context — the markup after it is judged
from the state before it (`contextCarriesAcrossChildren`); its own markup
is judged in the slot's own file. A `@children` inside a component body
renders the enclosing template's slot and is judged from element text
like the rest of the body (`CodegenComponentTests
.childrenInsideAComponentBodyRendersTheEnclosingSlot`). A component tag
takes the same placement rule (`componentOutsideContent`), recorded with
#7, not here. Separately from placement, `@children` in a template whose
header declares no `children: Slot`, or that has no header, is
`CodegenError.undeclaredChildren` (`undeclaredWithoutAHeader`,
`undeclaredWithAHeader`, golden `diagnostic-undeclared-children`). The
positive shapes are the goldens `layout-basic`, `layout-children-twice`,
`layout-nested` and `component-children`. Decided in issue #6 (PR #42,
review rounds 1–2).

## The header names generated templates reserve

`TemplateProp.parse` refuses these labels in a `@template(…)` header with
`ParseError.reservedPropName(label:position:)`, at the entry, whatever the
prop's type, because the generated Swift declares the same name where a
prop would be shadowed inside the body:

- `children` — must be typed `Slot` (ADR 0004); any other type is refused
  with "it is the slot a wrapping template renders with '@children', so it
  must be typed 'Slot'". `TemplatePropTests.childrenIsReservedForTheSlot`;
  golden `diagnostic-reserved-children-name`.
- `layout` — `render` emits `var layout = <expr>` for `@layout(…)`
  (0004's construct-assign-render shape; `layout-basic/expected.swift`).
  Reserved always, not only when the file writes `@layout`, so a legal
  name cannot become a trap when the line is added later; `layout: Slot`
  is refused too. `TemplatePropTests.layoutIsReservedForTheLayoutValue`;
  `ParserTests` ("Parser errors") `aLayoutPropIsReserved`; golden
  `diagnostic-reserved-layout-name`.
- `buffer` and `context` — the parameters of
  `render(into buffer: inout HTMLBuffer, context: RenderContext)`,
  declared in every generated template, and re-declared by every
  `Slot { buffer, context in … }` closure, which shadows them on purpose.
  Refused whatever the type, including `buffer: HTMLBuffer` and
  `context: RenderContext`, where a same-typed prop would otherwise
  silently pass the render buffer or context in its place.
  `TemplatePropTests.bufferAndContextAreReservedForRendersParameters`;
  `ParserTests.aRendersParameterNameIsReserved`; goldens
  `diagnostic-reserved-buffer-name`, `diagnostic-reserved-context-name`.

The reservation is on the whole label (`bufferSize`, `contextName` parse;
`aLabelContainingAReservedWordStillParses`), and every reserved label has
its own message naming it (`everyReservedLabelGetsItsOwnReason`).

**Deliberately not reserved.**

- `render` — a stored property `render` and the method
  `render(into:context:)` have different full names, so they coexist and
  the `Layout` witness still resolves, including a `render` prop read in
  an interpolation. Pinned by
  `SourceLocationTests.aRenderPropCompilesAgainstTheGeneratedMethod`
  (typechecks `@template(render: String, children: Slot)`) and used as an
  ordinary example label by `TemplatePropTests.splitsTheIssueExample`.
- `self`, `Self`, `init`, `in`, `Type` and every other Swift keyword — not
  names generated code declares. `swiftc` refuses them on the template's
  header line ("keyword 'self' cannot be used as an identifier here",
  Swift 6.4 (`swiftlang-6.4.0.34.1 clang-2100.3.34.1`), via the prop's
  `#sourceLocation` pragma), in every shape, including a template that
  never reads the prop. A backticked `` `self` `` cannot be declared
  either — `TemplateProp` admits no backtick in a label
  (`ParseError.malformedProp`). Owning the keyword class in the template
  compiler is a separate decision, not taken; this refusal is pinned by
  the #43 probe (`docs/plans/issue-43.md`) and re-probed for this record,
  not yet by a test.
- `Slot`, `HTMLBuffer`, `RenderContext`, `Template`, `Layout`,
  `renderedHTML` — type references or unrelated names; no collision (#43
  probe).

Decided in issue #43 (PR #70), gathering #6's `layout`.
