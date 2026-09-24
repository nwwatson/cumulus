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
