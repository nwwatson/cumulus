# Issue #71: ADR: where @children is refused, and the prop names generated templates reserve (extends 0004)

## Understanding

Write one new ADR that transcribes two sets of rules the template compiler
already enforces but no accepted record states:

1. **Where `@children` is refused** — decided in #6 (PR #42, including the
   round-2 loop-body correction, `docs/reviews/issue-6-pr-42-round-2.md`).
   ADR 0005 says where `{ expr }` is refused and never mentions `@children`;
   ADR 0004 shows `@children` only in element content and asserts nothing
   about placement. A reader would infer "`@children` follows the `{ expr }`
   rules", which is wrong exactly where it matters: a quoted attribute value
   and a text element's content accept an escaped `{ expr }` and refuse
   `@children`.
2. **The reserved `@template(…)` prop names** — ADR 0004 names only
   `children`; #6 added `layout` and #43 (PR #70) added `buffer` and
   `context`, and #43 recorded `render` and `self` as deliberately *not*
   reserved.

The ADR number is **0008**, not 0007 as the issue's working title guesses:
`docs/adr/0007-type-names-from-view-paths.md` already exists (accepted
2026-09-22, itself an `extends 0004` record). The issue says "`0007-…`" as a
placeholder ("confirm the next free number"); nothing else in it depends on
the number.

Audited against the compiler and tests (every citation below was opened,
not recalled): every placement rule and every reserved name the issue
lists is enforced today and pinned by a named Swift Testing case and/or a
golden fixture. Two claims the issue asks the record to make are enforced
but **not pinned by a test**, and the issue's own Notes say such findings
become their own issues rather than silent fixes:

- **"`self` and other Swift keywords are refused by `swiftc` itself on the
  header line."** True, but the only evidence is the probe transcript in
  `docs/plans/issue-43.md:97-104` (Swift 6.4, 2026-09-22); no
  `SourceLocationTests` case pins it, although that suite is where this
  repo keeps its swiftc negatives (`aRenderPropCompilesAgainstTheGeneratedMethod`
  is the *positive* half of the same decision). The record cites the probe
  and says so; a follow-up issue asks for the pin (see Non-Goals).
- **`@switch` arms are joined the same way as `@if` arms** for `@children`
  (`TemplateCodegen.swift:706-708`, `case .switch: context = body`), but the
  skill's `@children` bullet says only "an `@if` whose arms …" and no
  `CodegenChildrenTests` case exercises `@switch`. The record states the
  rule in the pinned `@if`/`@else` terms; the `@switch` gap is a follow-up
  issue (skill wording + one test), not something to paper over here.

No skill-vs-compiler *contradiction* was found: every position the skill's
`@children` bullet names is refused, every name it reserves is reserved,
and `render` is legal. The skill's list is looser than the compiler in two
harmless ways the ADR spells out explicitly rather than filing: `<!`,
`<!DOCTYPE`, `<![CDATA[` (the skill's "a comment") and the partly-written
text-element end tag `<title>x</tit` (the skill's "a tag").

This is a docs record of existing behaviour. It adds no syntax, type,
signature or compiler change, so no `/design-api`, and it must not touch
ADR 0004 or 0005 (`docs/adr/README.md`: accepted records are never edited).

## Milestone

**M0** (PRD §5, template compiler). The Prose need is the one #6 and #43
served: every Prose layout ends in a bare `yield`
(`application.html.erb:87`, `admin.html.erb:56`, `mailer.html.erb:38`),
which is `@children`; the port's authors need the placement rule and the
header names they cannot use stated in a settled record, not reconstructed
from two plan files and a skill bullet. The #6 plan (ADR Coverage,
`docs/plans/issue-6.md:540-546`) and the #43 plan (`:158-169`) both
recommended exactly this record; the M0 checklist carries it as
`docs/issues/m0/README.md:137`.

## ADR Coverage

**No new API surface.** The record *is* the ADR work: a new
`0008-…md` with status `accepted · 2026-09-23 · extends 0004 (does not
supersede it)`, in ADR 0005's form (one prose record, each refusal named
with its error case and remedy, "Decided in issue #N (PR #M)"). It records
restrictions the compiler already enforces, the class `docs/adr/README.md`'s
amendment form covers without `/design-api`. It contradicts nothing in
0002, 0004, 0005 or 0007. Do not edit 0004 or 0005.

## Files to Touch

- `docs/adr/0008-where-children-is-refused-and-reserved-prop-names.md` — **new.** The record; body drafted below, implementer transcribes and re-verifies citations.
- `.claude/skills/cumulus-conventions/SKILL.md` — the reserved-names bullet (`:138-148`) and the `@children` bullet (`:149-157`) each gain the sentence `The full rule is ADR 0008.` in the form line 114 uses for ADR 0007. No rule text changes.
- `docs/issues/m0/README.md` — tick `#71` (`:137`); add one unticked box per follow-up issue filed (see Non-Goals), in the same list, same form (`- [ ] #N — …(from #71)`).
- **Not touched:** `docs/adr/README.md` (it is prose, not an index — there is no ADR list to add to; the issue's "index (if any)" resolves to none), `docs/adr/0004-…`, `docs/adr/0005-…`, every `Sources/`, `Tests/` and `Goldens/` file.

## Order of Operations

1. **Confirm the number.** `ls docs/adr/` — 0001–0007 exist; the new file is `0008-where-children-is-refused-and-reserved-prop-names.md`. If 0008 has appeared since this plan, take the next free number and use it everywhere below.
2. **Verify every citation exists before writing a word.** Run and keep the output (paste it in the PR body):
   ```
   grep -n "childrenOutsideContent\|undeclaredChildren" Sources/CumulusTemplates/CodegenError.swift Sources/CumulusTemplates/TemplateCodegen.swift
   grep -n "isElementText" Sources/CumulusTemplates/MarkupContext.swift
   grep -n "reservedLabels\|label != \"children\"" Sources/CumulusTemplates/TemplateProp.swift
   grep -n "reservedPropName" Sources/CumulusTemplates/ParseError.swift
   grep -n "func refusedOutsideElementContent\|func refusedAfterAnIfThatOpensAQuote\|func refusedAfterDisagreeingArms\|func refusedAfterANonNeutralLoop\|func refusedInsideAnArmInAQuotedValue\|func refusedInsideANonNeutralLoopBody\|func firstHazardInSourceOrderWins\|func acceptedInElementContent\|func acceptedAfterAgreeingArms\|func acceptedAfterANeutralLoop\|func acceptedInsideANeutralLoopBody\|func contextCarriesAcrossChildren\|func undeclaredWithoutAHeader\|func undeclaredWithAHeader\|func childrenInsideAComponentBodyRendersTheEnclosingSlot" Tests/CumulusTemplatesTests/CodegenTests.swift
   grep -n "func childrenIsReservedForTheSlot\|func layoutIsReservedForTheLayoutValue\|func bufferAndContextAreReservedForRendersParameters\|func aLabelContainingAReservedWordStillParses\|func everyReservedLabelGetsItsOwnReason\|func splitsTheIssueExample" Tests/CumulusTemplatesTests/TemplatePropTests.swift
   grep -n "func aLayoutPropIsReserved\|func aRendersParameterNameIsReserved" Tests/CumulusTemplatesTests/ParserTests.swift
   grep -n "func aRenderPropCompilesAgainstTheGeneratedMethod" Tests/CumulusTemplatesTests/SourceLocationTests.swift
   ls Tests/CumulusTemplatesTests/Goldens | grep -E "diagnostic-(children-outside-content|undeclared-children|reserved-(children|layout|buffer|context)-name)|^layout-(basic|children-twice|nested)$|^component-children$"
   ```
   Every name must hit exactly once (the `ls` must list 10 fixtures). If any does not, the record must not cite it — stop and re-check the source rather than guessing a rename.
3. **Re-probe the one unpinned swiftc claim on the local toolchain** so the record's quoted wording is current, not copied from a plan (house rule: never write "Swift rejects X" unprobed). In the scratchpad:
   ```
   printf 'public struct P { public let self: String }\n' > probe.swift && swiftc -typecheck probe.swift; swift --version
   ```
   Expected: `error: keyword 'self' cannot be used as an identifier here`. Record the toolchain version in the ADR sentence. If the wording differs, quote what you saw and say which version. (No container run: the record is docs, the sentence names its toolchain, and the follow-up issue is where a cross-platform pin belongs.)
4. **Write the ADR** from the draft in Test Strategy → "The record", checking each sentence against step 2's output. Keep ADR 0005's register: one record, prose, error cases in backticks with remedies, decided-in line at the end of each part.
5. **Skill pointers.** Append `The full rule is ADR 0008.` as the last sentence of the reserved-names bullet (after "Named slots do not exist yet; file a gap.") and of the `@children` bullet (after "…as ERB's `yield` does."). Wrap at the file's existing width.
6. **File the two follow-up issues** (bodies in Non-Goals), then **tick #71** in `docs/issues/m0/README.md` and add their boxes in the same commit.
7. `bin/check` (no Swift changed, but it is the merge gate), then `swift test --filter "CumulusTemplatesTests"` once to confirm the cited suites are green on this branch — state both results in the PR body along with step 2's output.

## Test Strategy

No source, test or golden changes, so **no test is added, moved or
regenerated** and `bin/check`'s result must be unchanged. The record's
correctness *is* the test: every rule it states cites the case or golden
that pins it, and step 2 proves each citation resolves. The implementer's
proof of work is (a) step 2's grep output and (b) a green
`swift test --filter CumulusTemplatesTests` — both pasted in the PR body.
No golden may be touched; a golden diff on this PR is a regression by
definition.

### The record (draft — transcribe, re-check every citation against step 2)

```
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
  Swift <version from step 3>, via the prop's `#sourceLocation` pragma),
  in every shape, including a template that never reads the prop. A
  backticked `` `self` `` cannot be declared either — `TemplateProp`
  admits no backtick in a label (`ParseError.malformedProp`). Owning the
  keyword class in the template compiler is a separate decision, not
  taken; this refusal is pinned by the #43 probe
  (`docs/plans/issue-43.md`), not yet by a test.
- `Slot`, `HTMLBuffer`, `RenderContext`, `Template`, `Layout`,
  `renderedHTML` — type references or unrelated names; no collision (#43
  probe).

Decided in issue #43 (PR #70), gathering #6's `layout`.
```

Wording notes for the transcriber: the *refusal* messages quoted above are
excerpts from `CodegenError.message` / `ParseError.message` — quote them as
they read on the branch, not from this plan. Keep every backticked test
name exactly as step 2 printed it. Where the draft says "Same test", the
record may name it once per bullet or once at the top of the list — the
form is the implementer's; the citations are not.

## Non-Goals

- **Do not edit ADR 0004 or 0005** to cross-reference 0008, fix the
  `children`-only reserved list, or anything else. Accepted records are
  never edited (`docs/adr/README.md`); the extends line is the link.
- **Do not add an index to `docs/adr/README.md`.** None exists; the
  acceptance box says "(if any)". Filing one is a separate chore if wanted.
- **Do not change any compiler source, message, test or golden**, even
  where the record would read better with a different wording (e.g. the
  `childrenOutsideContent` remedy's "before it" for a body that *contains*
  the node — known message polish, left for #8/#35's lineage).
- **Do not add the missing `self` swiftc pin or the `@switch` test.** File
  them (step 6) and tick them into the checklist as boxes:
  - *Follow-up A — `SourceLocationTests`: pin that swiftc refuses a
    keyword-named prop (`self`) on the template's header line.* Body:
    ADR 0008 states the rule with the #43 probe as its only evidence;
    add the negative beside `aRenderPropCompilesAgainstTheGeneratedMethod`
    (`.enabled(if: swiftcRuns)`), asserting the diagnostic's file:line is
    the header line and its text contains `keyword 'self' cannot be used
    as an identifier`; probe wording on both the local toolchain and
    `swift:6.2-noble` before pinning it (from #71; area:templates, kind:chore,
    complexity:low).
  - *Follow-up B — `@children` after disagreeing `@switch` arms: name it
    in the skill and pin it.* Body: `TemplateCodegen` joins `@switch` arms
    as it joins `@if` arms (`case .switch: context = body`), so a
    `@children` after a `@switch` whose `@case`s leave the markup in
    different places is `childrenOutsideContent`, but the conventions
    skill's bullet says "an `@if` whose arms" and no `CodegenChildrenTests`
    case uses `@switch`. Add the word to the skill bullet and one test
    beside `refusedAfterDisagreeingArms` (from #71; area:templates,
    kind:chore, complexity:low).
- **Do not restate the placement rule for component tags** beyond the one
  cross-reference sentence; `componentOutsideContent` and
  `slotPassedAsAttribute` are #7's decisions and would need their own
  record if one is ever wanted.
- **Do not record the unused-`children` warning** (`warning-unused-children`,
  `unusedChildrenWarns`) — ADR 0004 already states it.
- **Do not rewrite the skill bullets** to match the ADR's fuller list
  (DOCTYPE/CDATA, partial end tag). They are correct as written; the ADR
  is the full rule and the pointer says so.

## Risks

- **Citation drift.** The record names ~30 test functions and 10 fixtures.
  A rename between this plan and the implementation makes a sentence
  false; step 2 is mandatory and its output goes in the PR body so the
  reviewer can check without re-deriving.
- **Over-claiming from the skill.** The skill's `@children` bullet says
  "and not after an `@if` whose arms…" — the compiler also joins `@switch`
  arms. The record must state only what a test pins (`@if`/`@else`) and
  leave `@switch` to follow-up B, or it repeats the issue's own complaint
  about unrecorded rules in a new form.
- **Quoted swiftc wording.** Toolchain-specific; the record names the
  version it was probed on (step 3) so a later change is a dated fact,
  not a contradiction.
- **The number.** Another `extends` record could land first; step 1
  re-checks and the filename/pointers follow the number, not the plan.

## Complexity Assessment

**low** — one new Markdown record with a drafted body, two one-sentence
skill pointers, a checklist tick and two follow-up issues; no code, no
tests, no goldens change, and every claim is verified by grep and an
existing green test run.

## Amendment 1 (from the #92 review)

Three findings against the ADR as implemented
(`docs/adr/0008-where-children-is-refused-and-reserved-prop-names.md`,
commit `e2457b5`). Each was re-probed for this amendment on 2026-09-24
with the real compiler and the real `CumulusView` module — not a stub —
on **Swift 6.4** (`swiftlang-6.4.0.34.1 clang-2100.3.34.1`, macOS) and on
**Swift 6.2.4** (`swift:6.2-noble`, Docker 28.4.0); the two toolchains
gave byte-identical diagnostics for every probe below. The existing
sections of this plan stand; only the three ADR passages named here
change. No source, test, golden or skill file changes. The ADR's `##`
headings stay.

### Finding 1 (blocking) — the `Slot` "no collision" claim is false

**Verified.** A prop labelled `Slot` collides with the type reference
`Slot { buffer, context in … }` that `render` emits for `@layout(…)`
(`layout-basic/expected.swift:14`) and for a component body
(`component-children/expected.swift:13`). The #43 probe table already
said so (`docs/plans/issue-43.md:109-111,122`: "out (noted) — collides
only when a `Slot { … }` closure is emitted"); the ADR's bullet flattened
it into "no collision". Probe (real generated shape, both toolchains):

```
--- Slot (layout)          out/layout-Slot.swift:14:27: error: use of 'Slot' refers to instance method rather than struct 'Slot' in module 'CumulusView'
--- Slot (layout-unused)   out/layout-unused-Slot.swift:14:27: same message   (@layout present, prop never read)
--- Slot (component)       probe.component-Slot.html:2:37: same message
--- Slot (bare)            typecheck: OK
--- Slot (unused)          typecheck: OK
```

Two facts the replacement text must carry, both confirmed on the
transcript, not inferred:

- **swiftc really says "instance method"** for a *stored* `let Slot:
  String` — that is the compiler's wording, quote it verbatim; do not
  "correct" it to "property".
- **Where it is reported differs by shape.** In a component body the
  closure is inside the tag's `#sourceLocation` pragma, so the error
  lands on the template's line. In the `@layout` shape the
  `layout.children = Slot {` statement sits after `#sourceLocation()`
  (golden `layout-basic/expected.swift:13-14`), so the error lands in
  the **generated `.swift` file**, not the template. Say "line", never a
  column (this repo never pins swiftc columns).

The other five names in the bullet — `HTMLBuffer`, `RenderContext`,
`Template`, `Layout`, `renderedHTML` — were re-probed in all five
shapes (bare, layout, layout-unused, component, unused) on both
toolchains: `typecheck: OK` every time. That part of the claim survives.

**Decision: state the collision accurately, keep `Slot` unreserved.**
#43 left it out on purpose (it is a type *reference*, not a declaration,
so it is outside the reserved class; an upper-camel label is not a name
anyone writes; swift-format would flag the same in hand-written Swift),
and a record that says "not reserved" must record the known collision
and that reasoning, or the next reader re-probes it. Nothing pins it: no
test declares a `Slot`-labelled prop (grep of `Tests/` for `Slot: String`
and `refers to instance method` is empty). It is "probe, not yet pinned
by a test" — see Follow-up C below.

**Replace ADR lines 144–146** — the whole bullet

```
- `Slot`, `HTMLBuffer`, `RenderContext`, `Template`, `Layout`,
  `renderedHTML` — type references or unrelated names; no collision (#43
  probe).
```

**with these two bullets:**

```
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
```

### Finding 2 (should fix) — `Type` is refused with a different diagnostic

**Verified.** `Type` is not a Swift keyword; swiftc refuses it as a
member name with its own message. The ADR's bullet lists it under the
`keyword 'self' …` wording. Probe (`@template(X: String)\n<p>hi</p>`,
real generated shape, both toolchains; every line is the template's
header line via the prop's `#sourceLocation` pragma):

```
--- self   probe.kw-lower-self.html:1: error: keyword 'self' cannot be used as an identifier here
--- Self   probe.kw-upper-self.html:1: error: keyword 'Self' cannot be used as an identifier here
--- init   probe.kw-init.html:1:       error: keyword 'init' cannot be used as an identifier here
--- in     probe.kw-in.html:1:         error: keyword 'in' cannot be used as an identifier here
--- Type   probe.kw-type.html:1:       error: type member must not be named 'Type', since it would conflict with the 'foo.Type' expression
```

(The four keyword cases also carry a secondary `property declaration
does not bind any variables` on the same line; `Type` does not. The
record need not quote the secondary line.) The #43 transcript already
had `Type`'s wording right (`docs/plans/issue-43.md:102-105`); the ADR
grouped it wrongly. Do not write "every other Swift keyword behaves
identically" as a probed fact — four keywords were probed; say other
keywords take the same diagnostic *by construction of that message*, or
say nothing beyond the four.

**Replace ADR lines 133–143** — the whole bullet beginning
`` - `self`, `Self`, `init`, `in`, `Type` and every other Swift keyword `` —
**with:**

```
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
```

(The ADR's second paragraph of that bullet — "Owning the keyword class …
not yet by a test" — is folded into the text above; do not leave a
duplicate of it behind.)

### Finding 3 (nit) — cite the test that pins "`<title>{ expr }</title>` is legal under 0005"

**Verified.** `CodegenAttributeContextTests` (`@Suite("Codegen attribute
context")`, `Tests/CumulusTemplatesTests/CodegenTests.swift:1522`) has
`textElementContentWithoutMarkupIsPlain(before:after:)` (`:2152`),
parameterised over `("<title>", "</title>")`, `("<textarea>",
"</textarea>")`, `("<style>…", "…</style>")`, `("<noscript><img
src=\"", "\"></noscript>")`, asserting the interpolation is emitted as
`buffer.text(x)` with the surrounding runs untouched — i.e. the *plain*
verdict, exactly the claim at ADR lines 45–47.

**Replace ADR lines 45–47**

```
  the rule is stricter than 0005: `<title>{ expr }</title>` in HTML is
  legal there (the verdict is *plain*; 0005 refuses only where an SVG or
  MathML reading would place the value differently), but a slot's markup
```

**with:**

```
  the rule is stricter than 0005: `<title>{ expr }</title>` in HTML is
  legal there (the verdict is *plain*, pinned by
  `CodegenAttributeContextTests.textElementContentWithoutMarkupIsPlain`;
  0005 refuses only where an SVG or MathML reading would place the value
  differently), but a slot's markup
```

Re-wrap the bullet at the file's width after the edit; the sentence's
words are load-bearing, its line breaks are not.

### Files to touch (amendment)

- `docs/adr/0008-where-children-is-refused-and-reserved-prop-names.md` — the three replacements above; nothing else in the file.
- `docs/issues/m0/README.md` — only if the orchestrator files Follow-up C as a new issue (add its box in the `from #71` form beside #90/#91). If Follow-up C is folded into #90 instead, no change.
- **Not touched:** `.claude/skills/cumulus-conventions/SKILL.md` (its bullet never mentions `Slot` or `Type`; still correct), every `Sources/`, `Tests/`, `Goldens/` file, ADRs 0004/0005.

### Verification (run, paste the output into the PR body / report)

Run from the worktree root. The script generates the probe templates
with the **built** compiler and typechecks the generated Swift against
the **real** `CumulusView` module — the same method as the #43
transcript. Probe names are case-safe on purpose (`kw-lower-self` /
`kw-upper-self`): the macOS scratch filesystem is case-insensitive and
`self.html` / `Self.html` would overwrite each other.

```sh
swift build --product cumulus-template-compiler && swift build --target CumulusView
S=$(mktemp -d)/probe71; mkdir -p "$S/out"; C=.build/debug/cumulus-template-compiler
cat > "$S/models.swift" <<'EOF2'
import CumulusView
struct Outer: Layout { let title: String; var children: Slot = .empty
  func render(into buffer: inout HTMLBuffer, context: RenderContext) { buffer.text(title); children.render(into: &buffer, context: context) } }
struct Card: Layout { let title: String; var children: Slot = .empty
  func render(into buffer: inout HTMLBuffer, context: RenderContext) { buffer.text(title); children.render(into: &buffer, context: context) } }
EOF2
gen() { printf '%b' "$2" > "$S/$1.html"; $C "$S/$1.html" "$S/out/$1.swift" "probe/$1.html"; }
for X in Slot HTMLBuffer RenderContext Template Layout renderedHTML; do
  gen "bare-$X"          "@template($X: String)\n<p>{ $X }</p>"
  gen "layout-$X"        "@template($X: String)\n@layout(Outer(title: $X))\n<p>{ $X }</p>"
  gen "layout-unused-$X" "@template($X: String)\n@layout(Outer(title: \"t\"))\n<p>hi</p>"
  gen "component-$X"     "@template($X: String)\n<Card title={ $X }>{ $X }</Card>"
  gen "unused-$X"        "@template($X: String)\n<p>hi</p>"
done
gen kw-lower-self "@template(self: String)\n<p>hi</p>"; gen kw-upper-self "@template(Self: String)\n<p>hi</p>"
gen kw-init "@template(init: String)\n<p>hi</p>"; gen kw-in "@template(in: String)\n<p>hi</p>"; gen kw-type "@template(Type: String)\n<p>hi</p>"
swift --version | head -1
for f in "$S"/out/*.swift; do n=$(basename "$f" .swift)
  if swiftc -typecheck -I .build/debug "$f" "$S/models.swift" >"$S/$n.txt" 2>&1; then echo "--- $n  typecheck: OK"
  else echo "--- $n"; grep -E '^[^ |].*error:' "$S/$n.txt" | sed "s|$S/||"; fi; done
echo "probe dir: $S"
```

Expected on Swift 6.4 (`swiftlang-6.4.0.34.1`), 35 probes:

- `layout-Slot`, `layout-unused-Slot`: one line, `out/layout[-unused]-Slot.swift:14:<col>: error: use of 'Slot' refers to instance method rather than struct 'Slot' in module 'CumulusView'` — reported in the **generated file**.
- `component-Slot`: `probe.component-Slot.html:2:<col>: error: use of 'Slot' refers to instance method rather than struct 'Slot' in module 'CumulusView'` — reported on the **template's** line 2.
- `bare-Slot`, `unused-Slot`: `typecheck: OK`.
- All 25 `HTMLBuffer` / `RenderContext` / `Template` / `Layout` / `renderedHTML` probes: `typecheck: OK`.
- `kw-lower-self`, `kw-upper-self`, `kw-init`, `kw-in`: first line `probe.kw-….html:1:<col>: error: keyword '<name>' cannot be used as an identifier here`, second line `… error: property declaration does not bind any variables`.
- `kw-type`: exactly one line, `probe.kw-type.html:1:<col>: error: type member must not be named 'Type', since it would conflict with the 'foo.Type' expression`.

Then the Linux half (Docker; `CumulusView` uses `package` access, so the
module build needs `-package-name`):

```sh
mkdir -p "$S/cv" && cp Sources/CumulusView/*.swift "$S/cv/"
cat > "$S/linux.sh" <<'EOF2'
cd /p; swift --version | head -1
swiftc -emit-module -module-name CumulusView -package-name cumulus -parse-as-library -emit-module-path /tmp/m/CumulusView.swiftmodule cv/*.swift
for f in out/*.swift; do n=$(basename "$f" .swift)
  if swiftc -typecheck -I /tmp/m "$f" models.swift >/tmp/$n.txt 2>&1; then echo "--- $n  typecheck: OK"
  else echo "--- $n"; grep -E '^[^ |].*error:' /tmp/$n.txt; fi; done
EOF2
docker run --rm -v "$S:/p" -w /p swift:6.2-noble bash -c 'mkdir -p /tmp/m && bash linux.sh'
```

Expected: first line `Swift version 6.2.4 (swift-6.2.4-RELEASE)`, then
the same 35 verdicts and the same error strings as the macOS run,
byte-for-byte apart from the column numbers. If either toolchain's
wording differs from the strings quoted in the replacement text, quote
what you saw, name the version, and put both in the ADR sentence rather
than picking one.

Finally, the unchanged gates, stated in the PR body: `bin/check` (must
still pass; no Swift changed) and `git diff --stat master -- Sources
Tests` (must be empty — a golden or test diff on this PR is a regression
by definition).

### Follow-up C (drafted, not filed — orchestrator's call)

Preferred form: **a comment on #90 widening its scope**, since it is the
same suite, the same `.enabled(if: swiftcRuns)` gate and the same
probe-then-pin method. Draft:

> Widen from #71's #92 review: ADR 0008 now records two more
> swiftc-only refusals with a probe as their only evidence, both to pin
> beside `aRenderPropCompilesAgainstTheGeneratedMethod`:
> (a) `@template(Type: String)` on the header line, text contains
> `type member must not be named 'Type'` (a different message from the
> keyword case — assert it separately);
> (b) `@template(Slot: String, children: Slot)` with an `@layout(…)`
> line or a component body — text contains `use of 'Slot' refers to
> instance method rather than struct 'Slot'`; note the `@layout` shape
> reports in the generated file (the `layout.children = Slot {` line is
> outside any pragma), the component shape on the template's line, so
> `expectTypeError`'s `reportedAt:` prefix differs per shape. Probe
> both toolchains first, as the issue already says; 6.4 and 6.2.4 agreed
> on 2026-09-24.

If the orchestrator prefers a separate issue instead: title
"`SourceLocationTests`: pin the `Slot`-label collision and the `Type`
member refusal on the header line (from #71)", body = the quoted text,
labels area:templates, kind:chore, complexity:low; add its box to
`docs/issues/m0/README.md` beside #90 in the same commit.

## Amendment 2 (from the #92 round-2 review)

One finding against the ADR as it stands after Amendment 1
(`docs/adr/0008-where-children-is-refused-and-reserved-prop-names.md`,
commit `37332ae`). Everything earlier in this plan stands except where
this section says otherwise; only the one ADR bullet named here changes.
No source, test, golden or skill file changes. The ADR's `##` headings
stay.

### Finding — the join rule names `@if` and omits `@switch`

**Verified.** The ADR's fifth placement bullet (lines 54–60) records that
`@children` is refused after an `@if` whose arms leave the markup in
different places. `TemplateCodegen.emit` joins `@switch` arms the same
way: every `@case`/`@default` arm is scanned from the state the `@switch`
was entered in (`var arm = insideSwitch ? switchEntry : context`, line
494), the arms are unioned (`switchJoin = switchJoin?.union(arm) ?? arm`,
line 510), and the directive takes the union as its exit state (`case
.switch: context = body`, lines 706–708). So `@children` after a
`@switch` whose `@case`s disagree is `CodegenError.childrenOutsideContent`
today, and the record does not say so.

The original plan (Understanding, bullet 4; Non-Goals, Follow-up B; Risks,
"Over-claiming from the skill") deferred `@switch` to #91 on the grounds
that "the record must state only what a test pins". That reasoning is
withdrawn: ADRs are never edited after acceptance (`docs/adr/README.md`),
and this ADR already has an established form for an enforced-but-unpinned
rule — "probe only … not yet pinned by a test; #N asks for the pin" (the
`Slot`, keyword and `Type` bullets). The `@switch` rule goes in now, in
that form, pointing at #91. The **test** and the **skill wording** stay
with #91 (Non-Goals unchanged on that point).

**Probe (2026-09-24, Swift 6.4 `swiftlang-6.4.0.34.1`, macOS, the built
`.build/debug/cumulus-template-compiler`; `find Sources/CumulusTemplates
-newer` the binary returned nothing, so it is the current compiler).**
Syntax follows the `codegen-switch` golden
(`Tests/CumulusTemplatesTests/Goldens/codegen-switch/input.html`):
`@switch expr {` / `@case pattern { … }` / `@default { … }` / `}`.

`disagree.html` — one arm opens a quoted attribute value, the other
closes its tag:

```
@template(status: Status, children: Slot)
@switch status {
@case .published {
  <a title="
}
@default {
  <a>
}
}
@children
```

`agree.html` — both arms return to element content:

```
@template(status: Status, children: Slot)
@switch status {
@case .published {
  <span class="badge">Published</span>
}
@default {
  <em>Draft</em>
}
}
@children
```

```
$ for t in disagree agree; do echo "=== $t"; \
    .build/debug/cumulus-template-compiler $S/$t.html $S/$t.swift layouts/$t.html; \
    echo "exit: $?"; done
=== disagree
…/probe/disagree.html:10:1: error: '@children' renders markup, so it can only sit in element content — move it out of this attribute value, tag, comment, <script> or text element such as <title>, <textarea> or <style>, and make every @if arm and loop body before it leave the markup in element content
   10 | @children
      | ^
exit: 1
=== agree
exit: 0
```

The refusal text is `CodegenError.childrenOutsideContent`'s
(`CodegenError.swift:168-174`), reported at the `@children` (10:1); no
`disagree.swift` was written. `agree.swift` was written and its `render`
emits `switch status { case .published: … default: … }` followed by
`children.render(into: &buffer, context: context)` under a `line: 10`
pragma. Not re-run on `swift:6.2-noble`: the compiler is pure Swift with
no toolchain-dependent diagnostic here (the message is a string literal),
unlike Amendment 1's swiftc-wording probes.

Two neighbouring facts the replacement must keep straight, both from the
source, not inferred:

- **There is no implicit empty arm.** Swift's `switch` is exhaustive and
  the parser admits nothing but arms inside one, so unlike an `@if` with
  no `@else` there is no "no arm ran" path joined in
  (`TemplateCodegen.swift:517-521`). Pinned on the interpolation side by
  `CodegenAttributeContextTests.switchArmsAreJoined` ("switch arms are
  joined, and no empty arm is invented", `CodegenTests.swift:1765-1797`),
  which refuses `{ y }` after a `@switch` whose cases leave ` href="` vs
  ` href=` and accepts it when both leave ` href="`. That test is the
  interpolation analogue; **no test does the same with `@children`** —
  `grep -n '\.switch' Tests/CumulusTemplatesTests/CodegenTests.swift`
  finds cases only in the warnings, directives, attribute-context suites.
- **The message names `@if` only.** The remedy sentence "make every `@if`
  arm and loop body before it…" is the compiler's literal wording; the ADR
  quotes it in its intro (lines 17–20), and a quote is not edited to say
  what the compiler does not. Message polish is not this issue's work
  (Non-Goals, "known message polish, left for #8/#35's lineage") — the #91
  comment below notes it so the maintainer can fold it in or not.

### Replacement text

**Replace ADR lines 54–60** — the whole bullet

```
- **After an `@if` whose arms leave the markup in different places**, or
  an `@if` with no `@else` that leaves it somewhere else, and **inside an
  arm that was entered in a quoted value** — the same join 0005 refuses as
  `interpolationInAmbiguousContext`. Pinned by
  `refusedAfterAnIfThatOpensAQuote`, `refusedAfterDisagreeingArms`,
  `refusedInsideAnArmInAQuotedValue`; agreeing arms are fine
  (`acceptedAfterAgreeingArms`).
```

**with these two bullets** (the first is the existing bullet verbatim;
the second is new):

```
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
```

Width: every line above is ≤ 76 columns, matching the file.

**Other occurrences checked — no change.**

- ADR line 19–20, "make every `@if` arm and loop body before it leave the
  markup in element content" — a verbatim quote of the compiler's remedy
  (see above). Keep.
- ADR lines 64–76 (the loop-body bullet) mention `@if`/`@else` only as
  nesting shapes of pinned tests (`…NestedInAnIf`, `…NestedInAnElse`).
  Not a join claim. Keep.
- The ADR's opening paragraph (lines 5–10) and the `## Where` intro list
  no refusal by construct, so there is no summary sentence to extend.
- `docs/plans/issue-71.md` line 179–185 (this plan's own draft of the
  bullet) and the Risks bullet "Over-claiming from the skill" are
  superseded by this amendment and left as written, per the amendment
  convention.
- `.claude/skills/cumulus-conventions/SKILL.md:153` ("not after an `@if`
  whose arms…") — stays with #91, as the original plan filed it.
- `docs/issues/m0/README.md:139` — #91's box already exists; its title
  still describes the remaining work (skill + test). No change.

### #91 — comment for the orchestrator to post (not posted)

Decision: **yes, comment.** #91's body says the rule is unrecorded
("no `CodegenChildrenTests` case uses `@switch`" and the skill bullet);
after this amendment the ADR records it, and the issue's remaining scope
should be legible without reading PR #92. Draft:

> Scope note from the #92 round-2 review: ADR 0008 now records the
> `@switch` join for `@children` (the bullet after "After an `@if` whose
> arms…"), in its "probe only, not yet pinned by a test" form, pointing
> here. The probe is in `docs/plans/issue-71.md`, Amendment 2 (a `@case`
> that opens `<a title="` beside a `@default` that writes `<a>` → 
> `childrenOutsideContent` at the `@children`; agreeing arms compile).
>
> What stays open here, unchanged: the skill bullet
> (`.claude/skills/cumulus-conventions/SKILL.md:153`, "not after an `@if`
> whose arms…") and one `CodegenChildrenTests` case beside
> `refusedAfterDisagreeingArms` — the two-part shape of
> `CodegenAttributeContextTests.switchArmsAreJoined` (refuse disagreeing
> ` href="` / ` href=` arms, accept agreeing ones) with `.children` in
> place of the interpolation is the natural pin. When the test lands, the
> ADR's "not yet pinned" clause is left as is (accepted records are not
> edited); the closing PR body says which test pins it.
>
> Observed, not in scope unless you want it: the
> `childrenOutsideContent` remedy reads "make every `@if` arm and loop
> body before it…" and does not say `@switch`; ADR 0008 quotes that
> wording verbatim. If the message is ever polished (#8/#35 lineage),
> the `diagnostic-children-outside-content` golden and the ADR's quote
> diverge by design — the ADR is a dated quote.

### Order of Operations (amendment)

1. Apply the ADR replacement above (lines 54–60 → the two bullets).
   Nothing else in the ADR moves; the `##` headings and every other
   bullet are byte-identical.
2. Verify each `@switch` mention landed, and nothing else changed:
   ```
   grep -n '@switch' docs/adr/0008-where-children-is-refused-and-reserved-prop-names.md
   ```
   Expected: exactly **three** lines, all inside the new bullet, at ADR
   lines 61, 63 and 73 — the bold lead-in (`- **After a `@switch` whose
   `@case`s …`), "`@switch` was entered in and joined exactly as `@if`
   arms are", and the closing "bullet to name `@switch`." (Proven by a
   scratch dry run of the replacement: `diff` against the current ADR is
   a single `60a61,73` insertion, nothing removed.) Any other hit, or
   fewer, means the edit went somewhere else. Then `git diff --stat`
   shows only the ADR and this plan.
3. `swift format lint` is not affected (no Swift changed); run
   `bin/check` anyway and state the result in the PR body — it gates
   the merge, and the rule is "run it before pushing to any PR".
4. Post the #91 comment (orchestrator), citing the ADR line the bullet
   lands on after the edit.

### Test Strategy (amendment)

No new or changed tests, goldens or fixtures — the pin is #91's, and
adding it here would take work the issue filed as a follow-up on purpose
(Non-Goals). Evidence for the record is the probe transcript above.

### Non-Goals (amendment)

- Do not add the `@switch` `@children` test or touch the skill bullet
  (#91).
- Do not edit the `childrenOutsideContent` message to say `@switch`
  (message polish; would also move the `diagnostic-children-outside-
  content` golden and the ADR's quote).
- Do not restate this rule for component tags (`componentOutsideContent`
  takes the same join, #7's record).
- Do not renumber or restructure ADR bullets; the new bullet slots after
  the `@if` bullet so the file's order (attribute → comment → script →
  text element → `@if` → `@switch` → loops) reads in construct order.
