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
  legal there (the verdict is *plain*, pinned by
  `CodegenAttributeContextTests.textElementContentWithoutMarkupIsPlain`;
  0005 refuses only where an SVG or MathML reading would place the
  value differently), but a slot's markup would render as the
  element's text. Same test, prefixes `<title>`,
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
- **After a `@switch` whose `@case`s leave the markup in different
  places** — `@case` and `@default` arms are scanned from the state the
  `@switch` was entered in and joined exactly as `@if` arms are
  (`TemplateCodegen`, `case .switch: context = body`); there is no
  implicit empty arm to join, because Swift's `switch` is exhaustive and
  the parser admits nothing but arms inside one. The join itself is
  pinned for `{ expr }` by
  `CodegenAttributeContextTests.switchArmsAreJoined`; for `@children` it
  is probe only (`docs/plans/issue-71.md`, Amendment 2: a `@case` that
  opens `<a title="` beside a `@default` that writes `<a>` is refused at
  the `@children`, and arms that both return to element content compile),
  not yet pinned by a test — #91 asks for the pin and for the skill
  bullet to name `@switch`.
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
- `self`, `Self`, `init`, `in` — Swift keywords, not names generated
  code declares. `swiftc` refuses each on the template's header line,
  via the prop's `#sourceLocation` pragma, as `keyword '<name>' cannot
  be used as an identifier here` (Swift 6.4 and 6.2.4), in every shape,
  including a template that never reads the prop; any other keyword
  written as a label meets the same message with its own name. A
  backticked `` `self` `` cannot be declared either — `TemplateProp`
  admits no backtick in a label (`ParseError.malformedProp`). Owning the
  keyword class in the template compiler is a separate decision, not
  taken.
- `Type` — not a keyword, but a member name Swift reserves for the
  metatype expression; `swiftc` refuses it on the header line with a
  different message, `type member must not be named 'Type', since it
  would conflict with the 'foo.Type' expression` (Swift 6.4 and 6.2.4).
  Same class as the keywords for this record's purpose: refused by
  Swift, not by the template compiler.

  Both refusals are pinned by the #43 probe (`docs/plans/issue-43.md`),
  re-run for this record on both toolchains, and not yet by a test;
  #90 asks for the pin.
- `HTMLBuffer`, `RenderContext`, `Template`, `Layout`, `renderedHTML` —
  no collision in any shape (bare, `@layout`, component, unused): the
  first four appear in generated code only in type positions, which
  ignore members, and `renderedHTML` is an extension method whose call
  resolves beside a stored property of that name. Probed with the #43
  transcript (`docs/plans/issue-43.md`) and again for this record on
  Swift 6.4 and 6.2.4; not pinned by a test.
- `Slot` — **not reserved, with a known collision.** A prop labelled
  `Slot` compiles in a bare or headerless template, but the moment the
  file writes `@layout(…)` or gives a component a body, `render` emits
  `Slot { buffer, context in … }` and swiftc refuses it as `use of 'Slot'
  refers to instance method rather than struct 'Slot' in module
  'CumulusView'` (that is swiftc's wording for the stored property;
  Swift 6.4 and 6.2.4), whether or not the template reads the prop. In
  a component body the error lands on the template's line via the tag's
  `#sourceLocation`; in the `@layout` shape the `layout.children = Slot {`
  statement is emitted outside a pragma, so it lands on the generated
  `.swift` file's line. #43 left `Slot` out on purpose: it is a type
  *reference*, not a name generated code declares, so it is outside the
  class this list reserves, and an upper-camel label is not a name
  anyone writes (swift-format's `AlwaysUseLowerCamelCase` flags the
  same in hand-written Swift). Recorded so nobody re-probes it; a
  maintainer may reserve it if a real template ever hits it. Probe only
  (#43, re-run for this record), not yet pinned by a test.

Decided in issue #43 (PR #70), gathering #6's `layout`.
