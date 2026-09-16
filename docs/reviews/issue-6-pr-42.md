# Review — issue #6 (layouts: `@layout(…)` and the body slot), PR #42

Branch `issue-6-layouts-declaration-and-body-slot` @ 2200c13, base
`origin/master` @ 8080343. One commit.

Verified empirically: `bin/check` passes (swift format lint clean; build
cached — nothing recompiled, so the gate's "no warnings" is weak; tests: 47 +
220 + 1 + 3 = 271 tests in 35 suites, all pass, none skipped — there are no
Mongo-backed suites in the tree yet, so nothing to skip). Supplemented with:

- `xcrun swiftc -typecheck -swift-version 6 -warnings-as-errors
  -strict-concurrency=complete` over every file in
  `Tests/CumulusViewTests/CompiledGoldens/` against the freshly built
  `CumulusView` module: clean.
- `diff` of each of the four new `CompiledGoldens/*.swift` copies against its
  golden: byte-identical.
- A scratch probe suite added to `Tests/CumulusTemplatesTests/`, run through
  the real `Lexer` → `Parser` → `TemplateCodegen`, then deleted (`git status`
  clean apart from the pre-existing `.claude/agent-memory/**` edits, which are
  not part of the PR).
- A scratch `swiftc` compile in the session scratchpad for the `layout`
  prop-name collision (finding 1 under Should fix).

## Blocking

### 1. `@children` inside a loop is judged against the first iteration only

`Sources/CumulusTemplates/TemplateCodegen.swift:298` checks
`context.isElementText` at the `@children`'s lexical position. For a loop
body that is not state-neutral, that context is the *first-iteration* entry
state; the loop rule at `TemplateCodegen.swift:505-522` knows this and refuses
the body's first *interpolation* (`firstInterpolation`, line 549) because
"iteration two enters the body in the state iteration one left". But
`firstInterpolation` skips `.children` (line 559: `case .text, .header,
.layout, .children: continue`), so a `@children` in the same position is
accepted and the context after the loop is silently set to `.unknown`.

Measured (scratch probe, real pipeline):

```
@template(children: Slot)
@for x in xs {
@children<a title="
}
```

compiles to

```swift
for x in xs {
    buffer.raw("\n")
    children.render(into: &buffer, context: context)
    buffer.raw("<a title=\"\n")
}
```

On every iteration after the first the slot's markup is rendered *inside a
quoted attribute value*. The equivalent template with `{ x }` in place of
`@children` is refused with `interpolationInAmbiguousContext(3:1)`, as the
pass-2 loop rule intends.

Why this is blocking rather than a nit: the gate decision for this PR is
"`@children` legal only where every `MarkupContext` path is in element
text", and the `TemplateCodegen` header (line 82-84) and
`CodegenError.childrenOutsideContent`'s doc (`CodegenError.swift:945`) both
claim the refusal covers "after arms or a loop that leave the markup
elsewhere". The iteration-2+ path is a path the compiler already models for
interpolations and deliberately refuses; leaving the markup emitter out of
that rule is a hole the doc says is closed. The template is broken by
construction (an unclosed quote in a loop), which is the same class as the
pass-2 interpolation case that the maintainer chose to refuse.

Fix direction (not applied): in the `.for`/`.while` branch at
`TemplateCodegen.swift:511`, treat a `@children` in the body exactly as an
interpolation — extend `firstInterpolation` (or add a sibling
`firstMarkupEmitter`) to return the first `.children` position too, and throw
`childrenOutsideContent` there. One test in `CodegenChildrenTests`
(`@for … { @children <a title=" }` refused) pins it; the existing
`refusedAfterANonNeutralLoop` test only covers a `@children` *after* the
loop, which is why this slipped through.

## Should fix

### 1. A prop named `layout` is silently broken by the generated `var layout`

`TemplateCodegen.swift:159` emits `var layout = <expr>` (the shape ADR 0004
and the acceptance criteria dictate), so a template with a prop named
`layout` cannot use it inside its own body once it declares `@layout`.
Probed (real pipeline + scratch `swiftc`):

```
@template(layout: String)
@layout(Outer(title: layout))
<p>{ layout }</p>
```

Swift resolves `layout` in the initializer to `self.layout` (so the `@layout`
line itself compiles), but the body's `buffer.text(layout)` sees the local
`Outer` and fails with `page.html:3: cannot convert value of type 'Outer' to
expected argument type 'String'` — a type error on the *page's* line for a
prop whose type is right. Reachable today with no `@layout`-free workaround
other than renaming the prop. Since the emitted name is settled by the ADR,
the honest fix is at the front: reserve `layout` the way `children` is
(`TemplateProp.parse`, `ParseError.reservedPropName` or a sibling case with a
message saying why). `buffer` and `context` collide the same way and predate
this PR; worth one issue covering all three rather than three surprises.

### 2. The zero-occurrence warning exists but nothing in the pipeline emits it

`TemplateCodegen.warnings()` (`TemplateCodegen.swift:181`) is public, pure,
and pinned by `CodegenWarningTests` (six cases, including arms and switch
cases), so the criterion is met at the compiler-API level. But no caller
exists: `GoldenCompiler.produce` (`GoldenHarness/GoldenStage.swift`) never
calls it, so no golden can pin it and a corpus fixture that starts warning
would go unnoticed. `Goldens/README.md` says this honestly ("needs the warning
channel #8 designs"). Minimum I would add now: a harness assertion that every
non-`diagnostic-*` fixture (primary and companion) has empty `warnings()`,
so the corpus cannot drift into warning silently before #8 lands. Make sure
#8's issue text names `CodegenWarning` as an input so it is not rediscovered.

### 3. No golden is a page + nested-layouts *pair*

The issue's test line asks for "a page + layout pair, and a page + nested
layouts pair, asserting generated Swift and final HTML". `layout-basic`
(page + `layout.html` companion) is the first pair, in full. For nesting,
`template-header` is a *layout* that declares its own `@layout` — the
generated Swift is pinned and `nestedLayoutsWrapInOrder`
(`CompiledGoldenTests.swift:329`) proves the HTML by hand-assigning
`children` on `TemplateHeader`. That does exercise the mechanism (inner
layout's body including its own `@children` renders inside the outer), so
the criterion is met; what is missing is a page whose `@layout(…)` names the
nested layout, i.e. the three-file chain the issue literally describes. A
`layout-nested/` fixture with `input.html` → `inner.html` → `Layouts.Public`
would pin it and cost nothing but the `Models.swift` alias it already has.

## Nits

1. **`#sourceLocation` placement differs from ADR 0004's example** (pragma
   inside the closure before the first `raw` there; per-statement pragma pairs
   here). The implementation follows #4's convention, which is the right
   authority; the ADR's block is illustrative. Not a defect — but the ADR
   could say "illustrative" so the next reader does not diff them.
2. `childrenOutsideContent`'s message is one 40-word sentence naming six
   regions. It is accurate; a shorter lead ("'@children' must sit in element
   content") followed by the list would scan faster in a build log.
3. `Goldens/README.md` now says "seventeen `diagnostic-*` fixtures" — a count
   that will rot; the other paragraphs in that file avoid counts.

## Acceptance criteria

**1. `CumulusView` gains `Slot` and `Layout` — MET.**
`Sources/CumulusView/Slot.swift:15-39`: `public struct Slot: Sendable`
wrapping `@Sendable (inout HTMLBuffer, RenderContext) -> Void`, `init(_:)`,
`static let empty`, `render(into:context:)`; `:49` `public protocol Layout:
Template { var children: Slot { get set } }`. No `@unchecked Sendable`.
Pinned by `SlotTests` (four tests; `valuesCrossAConcurrencyBoundary` makes
`Sendable` a build failure, not an assertion).

**2. `children: Slot` → settable member, `Layout` conformance, defaulted
memberwise init — MET.** `TemplateCodegen.swift:149` picks `Layout` vs
`Template`; `:251-254` emits `var children: Slot = .empty` after every other
prop so the synthesized init ends in `children:`. Pinned by
`CodegenSlotPropsTests` (three tests, including hoisting-last with its own
pragma) and `layout-basic/layout.expected.swift:5-9`;
`layoutRendersBareWithAnEmptySlot` constructs `LayoutBasicLayout(title:)`
with no `children:` and renders.

**3. `@children` emits exactly `children.render(into: &buffer, context:
context)` — MET.** `TemplateCodegen.swift:307`, under a pragma pair, after a
flush; no `String` intermediate anywhere in `Slot`. Pinned by
`CodegenChildrenTests.emitsOneStatement` (exact text) and three goldens.

**4. `@layout(expr)` → `var layout = expr; layout.children = Slot { … };
layout.render(…)` — MET.** `TemplateCodegen.swift:154-164`. Pinned exactly by
`CodegenLayoutTests.layoutWrapsTheBody` and `layout-basic/expected.swift`;
rendered by `pageRendersInsideItsLayout` (full-document equality, with
escaping through both layers).

**5. `children` is a reserved prop name — MET.** Enforced on master already
(`TemplateProp.swift:146`, `ParseError.reservedPropName`); this PR adds the
golden the issue asked for, `diagnostic-reserved-children-name`, whose
`expected.diagnostics` names the reason and the fix.

**6. `@children` with no declaration is an error naming the declaration —
MET.** `TemplateCodegen.swift:292-294`, `CodegenError.undeclaredChildren`,
message "add children: Slot to its @template header". Pinned by
`diagnostic-undeclared-children` and two unit tests (no header / header
without `children`).

**7. Declared `children` with zero `@children` is a warning, not an error —
MET, with the caveat in Should fix 2.** `TemplateCodegen.warnings()` returns
`CodegenWarning.unusedChildren(position:)` at the prop; `CodegenWarning` is
deliberately neither `Error` nor `TemplateDiagnostic`
(`CodegenWarning.swift:1-11`), so it cannot be thrown; `emit()` succeeds on
such a template. Pinned by `CodegenWarningTests` (six cases). Nothing in the
harness or a future plugin surfaces it yet.

**8. `@children` more than once renders once per occurrence — MET.**
`layout-children-twice` (one top-level, one inside `@if`) pins two
`children.render` statements; `childrenRenderOncePerOccurrence` renders both
and one-arm variants and counts occurrences in the HTML.

**9. Nested layouts — MET** (see Should fix 3 for the missing three-file
golden). `template-header` is a `Layout` that declares `@layout`; inside the
`Slot` closure `children.render` refers to `self.children` (the inner slot),
which `nestedLayoutsWrapInOrder` proves by content order.

**10. A template without `@layout` renders bare — MET.**
`TemplateCodegen.swift:165-167`; `CodegenLayoutTests.noLayoutRendersBare`
asserts neither `layout` nor `Slot` appears in the output;
`CompiledGoldenRenderTests.propsRender` is the runtime case.

## Other checks

- **Gate decision (`isElementText`) is implemented soundly at every lexical
  position** except the loop case in Blocking 1. `MarkupContext.swift:225`
  asks every path, not the collapsed `state`. Probed by hand and by scratch:
  quoted value, unquoted value, tag, `<`, comment prefixes, DOCTYPE, CDATA,
  `<script>`, `<script><!-- --></script><p>` (poisoned), `<title>`,
  `<textarea>`, `<style>`, `<noscript>`, `<plaintext>`, partial closer
  `</tit` — all refused; `<svg><title>x</title></svg>`, `<!-->`,
  `<script>x</script>` — accepted after reconvergence. `@if a { <title> }`
  with no `@else` then `@children` → refused (fork survives the join);
  `<a title="@switch … @case { @children }…">` → refused; `.unknown` → false.
  `@children` does not scan (the slot's markup is assumed to end in data),
  which is consistent with every template being judged from data.
- **Golden hunks are all justified.** `template-header/input.html` gains
  `, children: Slot` (16 characters), and the only token/AST changes are the
  new `prop` line and the `1:42 → 1:58` shift of the following text token —
  no payload moved. `layout-basic` loses `PENDING` and gains six expectations,
  all matching the AC shapes above. Three `diagnostic-*` fixtures are new and
  each exercises what its name says. No stray `expected.*` files were
  committed; the working tree is clean.
- **Harness companion support** (`GoldenFixture.swift`, `GoldenRunner.swift`,
  `GoldenStage.swift`) discovers `<dir>/<stem>.html` as `<dir>/<stem>` with
  stem-prefixed expectations; `checkPending` now uses the fixture's own
  `expectationFileNames`, so a PENDING companion still cannot pin anything.
  Pinned by `GoldenHarnessTests.companionTemplates` and the `companion`
  harness fixture. The self-reported wrong expected path in
  `CompiledGoldenParityTests` failure messages is fixed by
  `goldenPath(for:)` and pinned by `companionGoldenPath`.
- **Tests are real, not mocks.** Every codegen test asserts on the emitted
  Swift text or a thrown `CodegenError` value with position; every render test
  runs the compiled struct through `HTMLBuffer`. The four `expectedMirroredCount`
  copies are byte-identical to their goldens.
- **Concurrency.** No `@unchecked Sendable`. The `Slot` closure captures
  `self` (a `Sendable` struct) implicitly; strict-concurrency typecheck with
  warnings-as-errors is clean on all seventeen compiled goldens.
- **`Layouts.Public` typealias in `Models.swift`** is test glue, deferred to
  #7 as agreed; the comment says so.
