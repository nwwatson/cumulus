# Review round 2 — issue #6 (layouts: `@layout(…)` and the body slot), PR #42

Branch `issue-6-layouts-declaration-and-body-slot` @ 495d565, base
`origin/master` @ 8080343. Two commits; this round reviews the fix commit
495d565 against the round-1 findings (`docs/reviews/issue-6-pr-42.md`) and
re-checks every acceptance criterion on the full diff.

Verified empirically:

- `bin/check` passes: swift format lint clean; build; tests 48 + 3 + 230 + 1
  = 282 tests in 35 suites, all pass, none skipped. There are still no
  Mongo-backed suites in the tree, so nothing was skipped for a missing
  `CUMULUS_TEST_MONGO_URL`.
- `xcrun swiftc -typecheck -swift-version 6 -warnings-as-errors
  -strict-concurrency=complete -I .build/out/Products/Debug` over all
  nineteen `CompiledGoldens/*.swift` plus `Models.swift`: clean.
- `diff` of the three new `CompiledGoldens/layout-nested*.swift` against
  their goldens: byte-identical.
- A scratch suite (28 templates through the real `Lexer` → `Parser` →
  `TemplateCodegen`, listed under "Loop fix" below) added to
  `Tests/CumulusTemplatesTests/`, run, then deleted; `git status` is clean
  apart from the pre-existing `.claude/agent-memory/**` edits, which are
  not part of the PR.
- `git show 495d565 --name-status | grep expected`: every `expected.*` file
  in the fix commit is `A` (added); no existing expectation moved. The two
  `M` expectations on the whole PR (`template-header/expected.{ast,tokens}`)
  are the round-1-justified `children: Slot` header addition.

## Blocking

None. The contract is met on every criterion and no repo rule is violated.
Recommend merge.

## Should fix

### 1. The `buffer`/`context` shadowing follow-up is not filed

`docs/plans/issue-6.md:69` (Amendment 2) says `buffer`/`context` "stay out
of scope and are filed as a follow-up", and round 1 asked for one issue
covering all three names. `gh issue list --state all` shows no issue whose
title or body mentions the `buffer`/`context` collision, and #8's body does
not name `CodegenWarning` as an input either (round 1, Should fix 2, last
sentence). Neither is a code defect on this branch — `layout` is now refused
at parse time (`TemplateProp.swift:137,162`) and the harness fails a warning
fixture — but the plan records both as done-elsewhere and they are not.
File the issue (one for the two remaining generated-local names; a line on
#8 for `CodegenWarning`) before or at merge so the plan's claim is true.

### 2. `GoldenCompiler.warnings` is skipped for the `notYetSupported` class

`GoldenRunner.compile` (`GoldenRunner.swift:44`) computes warnings only when
`output.stages[.swift] != nil`. `GoldenCompiler.produce` returns `nil` for
the `.swift` stage on a `CodegenError.notYetSupported` (component tags,
`GoldenStage.swift:60`), so a component fixture that also declared
`children: Slot` without `@children` would warn unnoticed. Today
`component-call/input.html` has no header, so no live hole; when #7 removes
that catch the gap closes on its own. Worth a one-line comment on the
`if` so #7 does not rediscover it, nothing more.

## Nits

1. `CodegenChildrenTests` builds every node at `Self.position`
   (`CodegenTests.swift:516-586`), so the position half of each
   `#expect(throws:)` cannot tell "reported at the `@children`" from
   "reported at the loop". The error *kind* discriminates in
   `firstHazardInSourceOrderWins`, and the scratch run below confirms the
   real positions (3:1, 4:1, 5:1, 6:1, 4:5 — always the hazard node), so
   this is consistent with the suite's existing style rather than a gap.
2. Round-1 nits 1 (`illustrative` in ADR 0004) and 2 (shorter lead on
   `childrenOutsideContent`'s message) are recorded as deliberately not done
   in `docs/plans/issue-6.md:80-81` with a reason (moving
   `diagnostic-children-outside-content` for no behavioural gain; #8/#35
   own message polish). Accepted.

## Round-1 findings

| Round-1 finding | State | Evidence |
|---|---|---|
| **Blocking 1** — `@children` in a non-neutral loop body judged on iteration one only | **Resolved** | `TemplateCodegen.swift:513-522`: the `.for`/`.while` branch now calls `firstHazard`, which returns `.children(position)` (`:572-573`) and throws `childrenOutsideContent` there. Scratch run: `@for x in xs {\n@children<a title="\n}` → `childrenOutsideContent(3:1)`; `@while` twin → `3:1`. Seven new unit tests in `CodegenChildrenTests` (`CodegenTests.swift:516-586`). Doc claims updated to match at `TemplateCodegen.swift:83-86`, `CodegenError.swift:81-83`, `SKILL.md:110-113`, `Goldens/README.md:77-79`. |
| **Should fix 1** — prop named `layout` shadowed by generated `var layout` | **Resolved** | `TemplateProp.swift:137` (`reservedLabels = ["layout"]`) and `:162` throw `ParseError.reservedPropName` for any type; message at `ParseError.swift:140-148` names `@layout(…)`, the shadowing, and the remedy ("rename the prop"). Scratch: `@template(layout: String)` and `@template(layout: Slot)` both refused at `1:11`. The `children` message is byte-identical to master (`git diff origin/master HEAD -- ParseError.swift` shows it as unchanged context; `diagnostic-reserved-children-name/expected.diagnostics` untouched; scratch output matches). Pinned by `TemplatePropTests.layoutIsReservedForTheLayoutValue`, `ParserErrorTests.aLayoutPropIsReserved`, and golden `diagnostic-reserved-layout-name`. Corpus: no fixture other than the new diagnostic declares a `layout` prop; `bin/check` green. `buffer`/`context` deferred — see Should fix 1 above. |
| **Should fix 2** — `warnings()` had no caller; corpus could drift into warning | **Resolved** | `GoldenRunner.swift:44-46` computes `GoldenCompiler.warnings` (`GoldenStage.swift:209-218`) whenever the Swift stage produced output; `check` fails one message per warning (`:101-108`). Self-test `GoldenHarnessTests.unexpectedWarning` (`:147-157`) runs a fixture that compiles and warns (`GoldenHarnessFixtures/unexpected-warning`) and requires exactly one failure containing "warned", "#8" and "children: Slot" — so the invariant demonstrably fails on a warning, and `passingFixture` covers the no-false-positive side. PENDING fixtures short-circuit at `check:54` before compiling (they pin nothing and cannot warn); diagnostic fixtures have no `.swift` stage so `warnings` stays empty — neither is a silent skip of a fixture that could warn. The one class that is skipped is in Should fix 2. |
| **Should fix 3** — no page → inner → outer three-file golden | **Resolved** | `Goldens/layout-nested/`: `input.html` names `Layouts.Inner`, `inner.html` is a `Layout` naming `Layouts.Outer`, `outer.html` renders `@children` bare. All three pin tokens/ast/swift; the generated Swift is the AC shape (`var layout = …; layout.children = Slot { … }; layout.render(…)` in `expected.swift:12-21` and `inner.expected.swift:14-23`; `outer` is a bare `Layout`). Positions checked by hand: `2:42` = `@layout(` 8 + 32-char expression + `)`; `3:10`/`3:24` bracket `{ post.title }`. Compiled copies byte-identical (`diff`); `Models.swift:45-46` adds the `Inner`/`Outer` aliases beside the existing `Public` one with the same #7 deferral note. Rendered HTML pinned by `CompiledGoldenRenderTests.threeFileNestedLayoutsWrapInOrder` (`CompiledGoldenTests.swift:348-359`): outer → inner → page order, escaping through both layers (`Nick &amp; &lt;co&gt;` in `<title>` and `<article>`), whole-document equality. |
| **Nit 1** — ADR 0004 pragma example vs. implementation | **Accepted-as-not-done** | `docs/plans/issue-6.md:80-81`; ADR untouched. |
| **Nit 2** — `childrenOutsideContent` message length | **Accepted-as-not-done** | Same; the plan's Decision 3 notes "before it" is also slightly off for a body that *contains* the node and hands it to #8/#35. Message text unchanged, so `diagnostic-children-outside-content` did not move. |
| **Nit 3** — "seventeen `diagnostic-*` fixtures" count in README | **Resolved** | `Goldens/README.md:64`: count removed. |

## Loop fix — independent probe

All through the real pipeline (`@template(children: Slot)` header on every
template; positions are the `@children` unless noted):

| Template | Result |
|---|---|
| `@for x in xs { @children<a title=" }` | `childrenOutsideContent 3:1` |
| `@while more { @children<a title=" }` | `childrenOutsideContent 3:1` |
| `@for … { <a title="@children }` (after the drift) | `childrenOutsideContent 3:11` — the lexical check, as before |
| `@for … { <p>@children</p><!-- }` (exit in a comment) | `childrenOutsideContent 3:4` — rule is about the body's exit |
| `@for … { @if c { @children<a title=" } }` | `childrenOutsideContent 4:1` |
| `@for … { @if c { <p> } @else { @children<a title=" } }` | `childrenOutsideContent 6:1` |
| `@for … { @if c { <p> } @else if d { @children<a title=" } }` | `childrenOutsideContent 6:1` |
| `@for … { @switch x { @case 1 { @children<a title=" } @default { <p> } } }` | `childrenOutsideContent 5:1` |
| `@for … { <Card> @children<a title=" </Card> }` | `notYetSupported(Card) 3:1` — the component throws first, so the walker's `.component` recursion is unobservable until #7; it is present (`:577-578`) |
| outer non-neutral, inner neutral loop holding `@children` | `childrenOutsideContent 4:5` — the outer rule reaches into the inner body |
| outer neutral, inner non-neutral loop holding `@children` | `childrenOutsideContent 5:1` — refused at the inner loop |
| `@for … { @if c { <a title=" } @children }` (no `@else`) | `childrenOutsideContent 6:1` — the fork survives the join |
| `@for … { <textarea>@children</textarea> }` | `childrenOutsideContent 3:11` |
| `@for … { <li>@children</li><script> }` | `childrenOutsideContent 3:5` |
| `@for … { { x }@children<a title=" }` | `interpolationInAmbiguousContext 3:1` — interpolation first in source order |
| `@for … { @children<a title="{ x } }` | `childrenOutsideContent 3:1` — `@children` first; the `{ x }` in a quoted value is lexically legal |
| **Plan's Decision 3 example** `@for … { { x }<a title="@children }` | `childrenOutsideContent 3:16` — the *lexical* check on the `@children` fires during body emission, before the loop rule runs |
| `@for … { <li>@children</li> }` | compiles |
| `@while more { <li>@children</li> }` | compiles |
| `@for … { @if c { <b>@children</b> } }` | compiles |
| `@for … { @for y in ys { <li>@children</li> } }` | compiles |
| `@for … { <li>@children</li><li>@children</li> }` | compiles (two `children.render`) |
| `@for … { <a title="{ x }">@children</a> }` | compiles — quoted value closed, body neutral |

**Implementer-reported deviation confirmed.** The plan
(`docs/plans/issue-6.md:1073-1076` and the Decision 3 paragraph at `:280`)
specified the first source-order case as `[.interpolation, .text("<a
title=\""), .children]` → `interpolationInAmbiguousContext`. That cannot
hold: `emit(_:indent:…)` walks the body (`TemplateCodegen.swift:487-493`)
and the `.children` case's `isElementText` guard (`:300`) throws before the
`.for`/`.while` rule at `:513` is reached, so the `@children` inside the
quoted value is reported first, at its own position (`3:16` in the probe).
The plan's example is the wrong one. The replacement test
(`CodegenTests.swift:557-575`) puts both hazards in element text on the
first pass — `[.interpolation, .children, .text("<a title=\"")]` and
`[.children, .text("<a title=\""), .interpolation]` — so only the loop rule
decides, and the reported *kind* flips with the order. That does prove
source-order precedence; the probe rows above reproduce both through the
real pipeline.

**Other constructs the walker could miss.** `NodeKind` has six cases.
`.text` is scanned, never decided; `.header`/`.layout` are skipped by
`emit` at every depth (`:290`) and the parser only accepts them at top
level; `.component` throws `notYetSupported` before any context decision
and is recursed into by the walker (`:577-578`) for when #7 lands; `.directive` recurses
through children and every `ElseBranch` shape (`:574-576`, `:586-595`), which covers
`@switch`/`@case`/`@default` since those are directives. There is no
markup-emitting or context-sensitive node the walker does not visit.

## Acceptance criteria

**1. `Slot` + `Layout` in CumulusView — MET.** Unchanged from round 1
(`Sources/CumulusView/Slot.swift`); `SlotTests` green.

**2. `children: Slot` → settable member, `Layout` conformance, memberwise
init defaulting `.empty` — MET.** `layout-nested/inner.expected.swift:5-9`
and `outer.expected.swift:5-9`: `struct …: Layout`, `var children: Slot =
.empty` emitted last. `threeFileNestedLayoutsWrapInOrder` constructs
`LayoutNested(post:)` and the inner/outer structs are constructed by the
generated `@layout` expressions with `children` omitted.

**3. `@children` emits exactly `children.render(into: &buffer, context:
context)` — MET.** `TemplateCodegen.swift:309` (guards at `:294`, `:300`); `inner.expected.swift:19`,
`outer.expected.swift:19`; no `String` intermediate in `Slot`.

**4. `@layout(expr)` → `var layout = expr; layout.children = Slot { … };
layout.render(…)` — MET.** `TemplateCodegen.swift:156-166`;
`layout-nested/expected.swift:12-21` is the exact shape for a page, and
`inner.expected.swift:14-23` for a layout that itself declares `@layout`.

**5. `children` is a reserved prop name with a clear message — MET.**
`TemplateProp.swift:157`; message unchanged from round 1 (verified
byte-identical); `diagnostic-reserved-children-name` unchanged. This round
adds `layout` alongside it, which does not change the criterion.

**6. `@children` without a declaration is an error naming the declaration —
MET.** `TemplateCodegen.swift:294-296`, `undeclaredChildren`; unchanged.

**7. Declared `children` with zero `@children` is a warning, not an error —
MET.** `TemplateCodegen.warnings()`; `CodegenWarning` is neither `Error` nor
`TemplateDiagnostic`. Now also *observed* by the harness: the
`unexpected-warning` self-test proves `emit()` succeeds on such a template
(the Swift stage produced output) and that `warnings()` reports it.

**8. `@children` more than once renders once per occurrence — MET.**
`layout-children-twice` golden and `childrenRenderOncePerOccurrence`;
scratch `<li>@children</li><li>@children</li>` in a loop compiles with two
`children.render` statements.

**9. Nested layouts — MET, now by a three-file golden.** `layout-nested`
chains page → `Layouts.Inner` → `Layouts.Outer` through real `@layout(…)`
expressions; rendered order and escaping pinned by
`threeFileNestedLayoutsWrapInOrder`. `template-header` +
`nestedLayoutsWrapInOrder` still cover assigning an outer `children` from
Swift on a struct that has its own `@layout`.

**10. A template without `@layout` renders bare — MET.**
`TemplateCodegen.swift:167-169`; `layout-nested/outer.expected.swift` is a
`Layout` with no `@layout` and renders bare in the chain.

## Other checks

- **No stray or modified expectations.** The fix commit adds twelve
  `expected.*`/input files, all under `layout-nested/`,
  `diagnostic-reserved-layout-name/`, or the harness fixture; none modified.
- **`expectedMirroredCount` 16 → 19** matches the three new compiled copies
  (`ls CompiledGoldens/*.swift | grep -v Models | wc -l` = 19).
- **Harness `warnings` re-lexes and re-parses** the source
  (`GoldenStage.swift:210`) rather than reusing `produce`'s AST — a few
  microseconds per fixture; not worth restructuring `produce` for.
- **`Hazard` is a private two-case enum** exactly as the plan allowed; the
  `firstInterpolation` name is gone, so there is no second walker to drift.
- **Concurrency / dependencies.** No `@unchecked Sendable`, no new
  dependency, CumulusTemplates still imports nothing.
- **Working tree left clean** after the scratch suite was removed.
