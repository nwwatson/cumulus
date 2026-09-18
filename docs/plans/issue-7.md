# Issue #7: Components: capitalized tags with typed props

## Understanding

The issue asks for the last codegen construct M0 needs: a component tag
(`<Card title="x" limit={ 3 }>…</Card>`, `<Divider />`) compiled into a
Swift initializer call on the component's generated struct followed by
`.render(into: &buffer, context: context)`, with the tag's body compiled
into a `children: Slot { buffer, context in … }` closure — never a
pre-rendered `String`. Everything the issue calls a compile error for the
*caller* (unknown component, wrong prop type, missing required prop,
children passed to a slotless component) is Swift's own diagnostic on the
emitted call, reached at the template line through `#sourceLocation`; the
template compiler itself checks no names and no types (ADR 0002, ADR 0004).

Most of the front half is already on master. Audited criterion by criterion:

| Criterion | State on master |
|---|---|
| Component tags lexed and parsed — name, `attr={ expr }`, `attr="literal"`, self-closing, children, mismatched/unclosed/unexpected close | Done — `TokenKind.componentOpen/…`, `NodeKind.component(name:attributes:children:)`, `ComponentAttribute`, `ComponentAttributeValue.expression/.literal`; pinned by `component-call/expected.{tokens,ast}` and six `diagnostic-*` fixtures |
| `children: Slot` declaration, `Slot`, `Layout`, `= .empty` default, `children` emitted last | Done in #6 — `Sources/CumulusView/Slot.swift`, `TemplateCodegen.propertyLines()` (hoists `children` last *so that a call site in another file can rely on it* — the hand-off #6 made for this issue) |
| `Name(attr: expr, other: "literal").render(into: &buffer, context: context)` | Not done — `TemplateCodegen.emit` records `CodegenError.notYetSupported(.component)` |
| `Card(title: "x", children: Slot { … })` | Not done |
| `<Card title="x" />` legal on a slot-declaring component | Falls out of the emission (no `children:` argument) plus #6's default; needs a golden, not machinery |
| Children to a slotless component → *extra argument 'children' in call* at the template line | Falls out of the emission; **verified with swiftc 6.4** (see Decision 2) — needs a test |
| Wrong type / missing prop / unknown component → Swift errors at the template line | Same — verified; needs tests |
| Components compose (nesting, directives, pass-through children) | Falls out of the walk recursing; needs a golden |
| Naming convention from file path documented in the skill | Not done — and the *rule* is not decided: `TemplateTypeName.derive("components/comment_row.html")` is `ComponentsCommentRow` today, while the issue, ADR 0004 ("`Card(title: "Recent", children: Slot { … })`" for `app/views/components/card.html`) and PRD §4.3 (`CommentRow(...)`) all spell the bare name. #4 and #6 both deferred this seam to #7 |

So the remaining work is: one rule in `TemplateTypeName.derive`, ~120 lines
of codegen (one emission shape, one legality check, one hazard case),
two `CodegenError` cases replacing `notYetSupported`, deletion of the
harness's last "stage unavailable" special case, fixtures, swiftc-driven
negative tests, and docs.

### Decisions this plan makes

**1. `components/<path>.html` names the bare type; nothing else about
naming changes.** `TemplateTypeName.derive` drops a leading `components/`
segment before applying the flat rule: `components/card.html` → `Card`,
`components/comment_row.html` → `CommentRow`,
`components/forms/field.html` → `FormsField` (invoked as `<FormsField>`).
Every other path is unchanged (`posts/show.html` → `PostsShow`,
`layouts/public.html` → `LayoutsPublic`). Only the *first* segment and only
when it is exactly `components` — `admin/components/x.html` is
`AdminComponentsX`, because the tag a developer writes is resolved by Swift
in the app module's top-level scope and there is exactly one views root.

Why bare and not `Components.Card`: acceptance criterion 1 spells the
emission `Name(attr: expr, …)`, ADR 0004's "Generated Swift" section spells
`Card(…)` for `app/views/components/card.html`, and PRD §4.3 passes
`CommentRow(...)` to a Turbo Stream builder from controller code — three
accepted documents agree, and a namespace would make every hand-written
Swift component (a struct conforming to `Template` that is not a template
file) live in a namespace the framework owns. Why strip only
`components/` and not `layouts/`: ADR 0004 spells layouts `Layouts.Public`,
which needs a `Layouts` namespace type in CumulusView plus an
`extension Layouts { struct Public … }` emission — app-facing API this
issue's criteria never touch. It stays deferred; see ADR Coverage and
Non-Goals for the follow-up. The one seam (`derive`) is where #4 put it
"so a later decision to special-case `layouts/` or `components/` is a
change to one function".

The harness derives type names from fixture names (`component-children/card`
→ `ComponentChildrenCard`), never from a `components/` path, so no golden
moves; the compiled corpus's `Models.swift` gains test-glue typealiases
(`typealias Card = ComponentChildrenCard`, …) beside the existing `Layouts`
aliases, with the same "glue, not a decision" comment. `TemplateTypeNameTests`'
`components/comment_row.html` row changes from `ComponentsCommentRow` to
`CommentRow` — a test pinning the rule this decision replaces, not a
regression.

**2. One emission shape, verified against swiftc 6.4 under `-swift-version 6
-strict-concurrency=complete -warnings-as-errors`.** A component node emits,
after flushing pending text, at the current indent:

- *No children* (self-closing, or an open/close pair with nothing at all
  between them — the parser represents both as empty `children`):
  ```swift
  #sourceLocation(file: "posts/show.html", line: 7)
          Card(title: "Empty").render(into: &buffer, context: context)
  #sourceLocation()
  ```
- *With children* (any node between the tags, whitespace text included):
  ```swift
  #sourceLocation(file: "posts/show.html", line: 2)
          Card(title: "Recent", limit: 3, children: Slot { buffer, context in
  #sourceLocation()
              buffer.raw("\n  ")
              …body walked at indent + 1…
          }).render(into: &buffer, context: context)
  ```
  The `#sourceLocation()` reset is the first line of the closure body, so
  every body statement without a pragma of its own (`buffer.raw`) maps to
  the generated file as it does everywhere else, and the `})` line inherits
  the body's last reset. The closure parameters are named `buffer` and
  `context`, shadowing `render`'s (and any enclosing closure's) — the same
  load-bearing shadowing as #6's layout closure, which is what keeps every
  emitted statement (`buffer.raw`, `buffer.text`, `children.render`, a
  nested component call) correct unchanged inside it.

Arguments: one per attribute **in source order**, `label: <swift>` verbatim
for `.expression`, `label: <Swift string literal>` for `.literal` using the
existing `TemplateCodegen.literal(_:)` encoder (quotes, backslashes, control
characters — the lexer keeps the text between the quotes verbatim, so
`title='He said "hi"'` and a literal containing `\` are both encoded
correctly). Then, only when `children` is non-empty, `children: Slot { … }`
last — which is exactly why #6 hoists `children` after every other prop in
the callee's memberwise init.

What swiftc reports for the emitted shape, each at the pragma'd `.html`
line (measured; the plan's negative tests assert these substrings):

| Template | swiftc |
|---|---|
| `<Divider limit={ 3 } title="x">x</Divider>` on a slotless `Divider` | `error: extra argument 'children' in call` |
| `<Divider limit="three" title="x" />` where `limit: Int` | `error: cannot convert value of type 'String' to expected argument type 'Int'` |
| `<Divider limit={ 3 } />` where `title` is required | `error: missing argument for parameter 'title' in call` |
| `<Nope title="x" />` | `error: cannot find 'Nope' in scope` |
| `<Divider title="x" limit={ 3 } />` where the header declares `limit` first | `error: argument 'limit' must precede argument 'title'` |
| `<Divider limit={ 3 } title="x" title="y" />` | `error: extra argument 'title' in call` |

The fifth row is a real constraint, not a bug: a Swift memberwise
initializer takes its labels in declaration order, and the caller is
compiled in a different file from the callee's header, so codegen cannot
reorder. **Attributes must be written in the order the component's
`@template` header declares them**; Swift's message names both labels and
carries a fix-it. Documented in the skill (Files to Touch), not worked
around (Non-Goals says why alphabetising is out).

A multi-line tag (`component-call`'s lines 6–9) collapses to one statement
under the open tag's pragma, so every diagnostic about its attributes is
reported on the `<` line — the statement-level `#sourceLocation` limit #4
recorded; per-attribute lines are impossible (a pragma cannot sit inside an
argument list). Attribute expressions keep the lexer's full trim (#8 A1
hand-off), so `limit={\n 3 }` also maps to the tag's line.

Also verified: a call inside a `@for` body captures the loop variable in
the `@Sendable` closure without a warning (`Post` is `Sendable`, as every
prop must be under `Template: Sendable`); a call inside `@if let` captures
the bound value; a component call nested inside another's closure
compiles; and an empty closure (`children: Slot { buffer, context in` +
`})`) is legal — reachable only from a hand-built tree, since the parser
gives an empty pair empty `children`, but it means no special case.

**3. A component tag is legal only where every scanner path is in element
text, is state-neutral, and its body is scanned from a fresh context.**
A component renders markup, so it asks the question `@children` asks —
`context.isElementText` — not `verdict`. Anywhere else the walk records
`CodegenError.componentOutsideContent(name:position:)` at the node (the
`<`) and emits nothing: inside a quoted or unquoted attribute value, a tag,
an element name, a comment of any spelling (`<!-- <Card /> -->` **is
refused** — a commented-out component would still render, and its output
could close the comment; delete the line instead), `<script>`, a text
element such as `<title>`, and after any directive or loop whose paths do
not all sit in element text. Same closure ledger as `@children` (#6
Decision 3): the emission is accepted only where every path is `.text`, so
the only exit consistent with acceptance is "still in element text", and
the node does not scan — the caller's context is unchanged on every path.
A test pins that markup after a component is still judged from the state
before it (`<p><Card /><a href={ x }>` → `x` is quoted).

*The body.* The nodes between the tags are walked with a **fresh
`MarkupContext()`** held in a local variable — not the caller's context —
because the closure runs at the callee's `@children`, a position the
callee's own compilation has already proved is element text, exactly as a
bare page or a layout body is scanned from element text. The body's exit
state is discarded (a body that ends mid-tag is broken markup by
construction, undiagnosed like every template's own end). Refusals inside
the body — an unquoted partial value, an interpolation in a comment, a
nested component in an attribute — are recorded into the same `errors`
list, so `compile()` reports them beside the caller's.

*Control flow — fork/join.* Directive arms: every arm is scanned from the
directive's entry state, so the lexical `isElementText` check at a
component inside an arm sees the state that arm runs in on every runtime
path — `<a title="@if x { <Card /> }">` is refused inside the arm, and
`@if x { <Card /> }` after `<a title="` (no `@else`) is refused because the
arm's entry is quoted. Nothing new joins: the node is neutral in every arm.
`@switch` arms are the same through `switchEntry`.

*Control flow — loops (closure over every iteration count).* A component
inside a loop body is a **hazard** in the #6 Amendment 2 sense: its
legality was decided against the first-pass entry state, and iteration two
enters the body in the state iteration one left. `Hazard` gains
`.component(SourcePosition)`; `firstHazard(in:)` returns it when it meets a
component node and **does not recurse into that component's children** —
they are scanned from a fresh context on every iteration and are not part
of the outer loop's closure. (The component node precedes its children in
source order, so "first hazard" reaches the node first regardless; the
non-recursion matters for correctness of *what* is reported, not order.)
In the non-neutral `.for`/`.while` branch a `.component` hazard is
recorded as `componentOutsideContent` and the context becomes `.unknown`,
exactly as `.children` is handled. Positive: a state-neutral body
(`@for p in ps { <li><Card title={ p.title } /></li> }`) is accepted —
`body ⊆ entry` and the lexical check both hold — so "render a component
per row" keeps compiling. Neutrality of one pass proves every iteration
count (#5 Amendment 1's argument, unchanged: the component contributes no
paths).

`containsChildren(in:)` (the unused-slot warning walker) keeps recursing
into component bodies: a layout writing `<Card>@children</Card>` renders
its slot inside the card's, and `@children` there is legal — the body's
fresh context is element text, and inside the closure `children` resolves
to the enclosing struct's slot (the shape `layout-nested/inner.expected.swift`
already pins for `@layout`).

**4. `children` is not an attribute.** `<Card children={ body } />` would
emit `Card(children: body)` — slots passed as attributes, which the issue
puts out of scope and a later design should decide deliberately, not
inherit from an accident of emission. Codegen records
`CodegenError.slotPassedAsAttribute(component:position:)` at the
*attribute's* position (`ComponentAttribute.position` is the attribute
name's) and emits nothing. One case, one sentence: *"'children' is a
component's slot, not an attribute — write the content between `<Card>`
and `</Card>`"*. No other attribute name is reserved: an attribute named
`layout` or `buffer` hits the callee's init, which has no such parameter
(`layout` cannot be declared, #6; `buffer`/`context` are #43's), and Swift
says "extra argument" at the template line.

**5. `notYetSupported` and `Construct` are deleted, and with them the last
harness special case.** `CodegenError.notYetSupported` and
`CodegenError.Construct` go; `TemplateCodegen.emit()`'s `- Throws:` and
header doc, `CodegenError`'s header doc, `GoldenRunner.compile`'s
"delete this block with #7's throw" filter, and the Goldens README
paragraph "A fixture holding a component tag pins **no** `expected.swift`"
all change. `CodegenUnsupportedTests` is deleted whole (both cases test
the construct that no longer exists); `TemplateTypeNameTests
.errorsAreDiagnostics` is retargeted to `componentOutsideContent` and
`attributeErrorsAreDiagnostics` gains the two new cases. No diagnostic
fixture ever pinned `notYetSupported` (the harness dropped it), so no
`expected.diagnostics` moves.

**6. Negative "fixtures" are swiftc cases in `SourceLocationTests`, not
golden directories.** The issue asks for "generated Swift *expected not to
compile*" for a wrong prop type and for children to a slotless component.
A golden directory cannot express that: the harness pins what the
*template* compiler produces, and for both cases it produces valid-looking
Swift; the failure only exists when swiftc sees the callee. The compiled
corpus cannot hold them either (a copy that does not compile breaks the
build). `SourceLocationTests` already runs `swiftc -typecheck` on generated
code against a stub `CumulusView` and asserts the `.html:line:` prefix —
the exact property the criteria name — so the negatives live there
(Test Strategy), with the stub runtime gaining `Slot` and `Layout` and the
stub models gaining a `Card: Layout` and a `Divider: Template`. Flagged as
an interpretation: "fixture" is read as "test case", and the positive
goldens (`component-call`, `component-children`, `component-nested`) are
the golden side.

### Interpretations flagged

- "`<Card title="x" />` … renders an empty slot" is proved by rendering the
  compiled `component-children` corpus copy: the second card's body is
  exactly `<div class="card__body"></div>`.
- "Components compose: … use directives, and pass children through" is
  proved by one three-file fixture (`component-nested`, Decision 2 of Test
  Strategy) rather than three, because the walk has one recursion and
  three fixtures would pin the same shape three times.
- `<Card></Card>` (empty pair) is the self-closing form: the parser cannot
  distinguish them, and emitting a `children:` for an empty pair would
  require a `selfClosing` flag on the AST — an `expected.ast` format
  change across the corpus for no Prose need. Documented in the skill.
- The `.html` golden stage stays `nil` (#10), so "renders" is asserted in
  `CompiledGoldenRenderTests` with exact strings, as #4/#5/#6 did.

## Milestone

**M0 — Compiler + skeleton.** PRD §5's acceptance is "`cumulus new hello`
builds and serves a compiled-template page with a layout and one
component"; `docs/issues/m0/README.md` orders #7 after #6 and before #10,
and #10/#11 list it under Blocked By. The Prose need: components are the
reuse unit the conventions skill tells every session to prefer over
repeated markup, and every Prose partial with locals
(`render "comment", comment: c` — `_comment.html.erb`, `_post_card.html.erb`
and the rest of `app/views/**/_*.html.erb`) ports to a component call with
typed props; `<Form model={ post }>…</Form>` (ADR 0002, M2) is the first
children-bearing one. Blockers: #4 and #6 are both **closed and merged on
master** (PR #40 for #5 on top of #4, PR #42 for #6, PR #45 for #8);
`Slot`, `Layout`, the `children` hoist and `isElementText` are all present
in `Sources/` as this plan assumes. #43 (reserve `buffer`/`context`/…) is
open and marked "before #7" in the ledger, but this issue introduces no new
shadowed name (the closure parameters are the ones #6 already introduced),
so it is not a prerequisite — Risks says what happens if it lands first.

## ADR Coverage

**Covered, no new record needed:**

- **ADR 0002** locks the call syntax: capitalized tags, typed attributes,
  `attr={ expr }` and `attr="literal"`, self-closing, children between
  tags. Nothing here adds a spelling.
- **ADR 0004** covers the app-facing shape of everything this issue emits:
  the generated call `Card(title: "Recent", children: Slot { buffer,
  context in … })` ("A children-bearing component call is generated at both
  ends, so it passes the slot directly"), the empty-slot default that makes
  `<Card title="Empty" />` legal, and *"Children passed to a component that
  declares no slot is a Swift compile error — its init has no `children:`
  label, so Swift reports extra argument 'children' in call at the
  `#sourceLocation` template line"*. Decision 2 is that paragraph made
  byte-exact.
- **The bare type name for `components/*.html` (Decision 1)** is spelled by
  ADR 0004 (`Card(…)` for `app/views/components/card.html`), PRD §4.3
  (`CommentRow(...)`) and this issue's own API section; the *rule* is what
  the criterion "naming convention … documented in the conventions skill"
  asks this issue to write down. Covered in substance; the sentence that
  states the rule lands in the skill and, per the recommendation below, in
  the extends-record #6 already asked for.
- **`componentOutsideContent`, `slotPassedAsAttribute`, the loop-hazard
  case, and "attributes in header order"** are compiler refusals of
  already-expressible markup or Swift's own diagnostics — no new syntax,
  type or signature — the class ruled "no ADR" at the #5 and #6 gates
  (ADR 0005 covers only `{ expr }`; its text never mentions components, and
  ADR 0004's examples show component tags only in element content without
  asserting placement). The pipeline does not stop.
- A literal attribute value is a Swift `String` passed verbatim (no entity
  decoding: `title="A &amp; B"` is the six-character `&amp;`): this is what
  `ComponentAttributeValue.literal`'s doc ("the literal text between the
  quotes, verbatim … that codegen passes as a `String`") has said since #2,
  and modelling entities would need a table CumulusTemplates cannot import.
  Not a new decision; documented in the skill.

**Not covered — a real gap, but not one this issue must close, restated
from #6's ADR Coverage:** ADR 0004 assumes `@layout(Layouts.Public(…))`
resolves and says nothing about how. Nothing in this issue's criteria
depends on the answer; the compiled corpus keeps its `Models.swift`
typealiases. It **must** be settled before #10/#11 wire real paths (a
generated app's `@layout(Layouts.Public(…))` will not compile against a
struct named `LayoutsPublic`). **Recommendation:** file it now as its own
issue — *"Type-name rule for `layouts/`: emit `Layouts.<Name>` per ADR 0004
(`public enum Layouts {}` in CumulusView + `extension Layouts { struct … }`
emission), blocked-by #7, blocks #10"* — and fold the naming rules for both
directories into the extends-record #6 recommended (retitled to cover
`@children` placement, reserved header names, and *"components/ names the
bare type; layouts/ names `Layouts.<Name>`"*). The implementer writes
neither; the PR body names both.

**Needs `/design-api`: nothing.** Every app-facing surface here is spelled
in an accepted record; the one gap above is a follow-up, not a stop.

## Files to Touch

- `Sources/CumulusTemplates/TemplateTypeName.swift` — `derive` drops a
  leading `components/` segment (Decision 1); the type's `///` states the
  rule with the ADR 0004/PRD spelling as its reason and names the `layouts/`
  follow-up.
- `Sources/CumulusTemplates/CodegenError.swift` — delete `notYetSupported`
  and `Construct`; add `componentOutsideContent(name:position:)` and
  `slotPassedAsAttribute(component:position:)` with `position`/`message`;
  header doc drops "a construct whose codegen has not landed" and names the
  two new cases.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — the `.component` case
  in the sibling walk (Decision 2 emission, Decision 3 legality, Decision 4
  attribute check, fresh-context body walk); `Hazard.component` and the
  `firstHazard` change; a private `arguments(for:)` helper building the
  label list; header doc gains a "Components" paragraph (Decisions 1–4 in
  prose) and `emit()`'s `- Throws:` drops `notYetSupported` and lists the
  two new cases.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — `TemplateTypeNameTests`
  row change + a `componentDirectoryIsStripped` case; `errorsAreDiagnostics`
  retargeted; `attributeErrorsAreDiagnostics` gains the two cases; delete
  `CodegenUnsupportedTests`; add `@Suite("Codegen components")` (Test
  Strategy).
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift` — delete
  the `notYetSupported` filter block in `compile` (and the now-unused
  `rest`/recompute), so the driver's diagnostics are used unfiltered.
- `Tests/CumulusTemplatesTests/SourceLocationTests.swift` — stub runtime
  gains `Slot` and `Layout`; stub models gain `Card: Layout` and
  `Divider: Template`; `expectTypeError` generalised to take the expected
  error substring (existing three cases pass `"titel"`); the negative
  component cases (Test Strategy).
- `Tests/CumulusTemplatesTests/Goldens/component-call/` — gains
  `expected.swift` (not mirrored: headerless, free `comment`).
- `Tests/CumulusTemplatesTests/Goldens/component-children/` — delete
  `PENDING`; gains `expected.{tokens,ast,swift}` and
  `card.expected.{tokens,ast,swift}`. Inputs untouched.
- `Tests/CumulusTemplatesTests/Goldens/component-nested/` — **new**;
  `input.html`, `panel.html`, `badge.html` and their nine expectations.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-component-outside-content/`,
  `diagnostic-slot-passed-as-attribute/` — **new**; `input.html` +
  `expected.diagnostics` only.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — landed-by column
  (`expected.swift` "… components by #7"); delete the "A fixture holding a
  component tag pins no `expected.swift`" paragraph; fixture-table rows for
  the three component fixtures; a "Components" subsection (placement rule,
  `children` not an attribute, header-order attributes, literal = verbatim
  `String`); the PENDING table loses `component-children` (leave the
  section, it documents the mechanism); the two new `diagnostic-*` names.
- `Tests/CumulusViewTests/CompiledGoldens/Models.swift` — test-glue
  `typealias Card = ComponentChildrenCard`, `typealias Panel =
  ComponentNestedPanel`, `typealias Badge = ComponentNestedBadge` beside
  `enum Layouts`, sharing its "glue, not a naming decision" comment,
  reworded: components *are* decided (bare name from `components/`; the
  harness just never passes that path), layouts are the follow-up.
- `Tests/CumulusViewTests/CompiledGoldens/component-children.swift`,
  `component-children.card.swift`, `component-nested.swift`,
  `component-nested.panel.swift`, `component-nested.badge.swift` — **new**
  verbatim copies.
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` —
  `expectedMirroredCount` 20 → 25; render tests (Test Strategy).
- `.claude/skills/cumulus-conventions/SKILL.md` — the naming bullet gains
  the `components/` rule; a components bullet (Test Strategy lists the
  sentences).
- `docs/issues/m0/README.md` — tick #7; add a box for the `layouts/`
  naming follow-up once filed.

**Not touched:** `Sources/CumulusTemplates/{Lexer,Parser,Token,TemplateNode,
TemplateAST,TemplateProp,ParseError,MarkupContext,Diagnostic,
TemplateCompiler,CodegenWarning}.swift`, `Sources/CumulusView/**`,
`Package.swift`, `Plugins/**`, `docs/adr/**`,
`GoldenHarness/{GoldenFixture,GoldenStage,GoldenDiff}.swift`,
`GoldenHarnessFixtures/**`, every `expected.*` outside the fixtures listed
above, `component-call/input.html`, `component-children/{input,card}.html`.

## Order of Operations

Every step ends with `bin/check` green (`swift format lint --strict`,
`swift build --build-tests`, `swift test`) **except step 4, which is one
bundled unit** for the reason given there. After every step from 4 on, run
`git status --porcelain Tests/CumulusTemplatesTests/Goldens` and confirm it
lists only the paths that step names — a moved `expected.*` anywhere else is
a regression, not a refresh.

1. **Naming.** `TemplateTypeName.derive` strips `components/`; `///`
   updated; `TemplateTypeNameTests` row changed and the stripping cases
   added (`components/card.html` → `Card`, `components/forms/field.html` →
   `FormsField`, `admin/components/x.html` → `AdminComponentsX`,
   `components.html` → `Components` — no segment, nothing stripped). The
   harness never passes a `components/` path, so no golden moves. Green
   alone.
2. **Additive diagnostics.** Add `componentOutsideContent` and
   `slotPassedAsAttribute` to `CodegenError` (keep `notYetSupported` for
   now); extend `attributeErrorsAreDiagnostics`. Green alone.
3. **swiftc negatives scaffold.** Extend `SourceLocationTests`' stub runtime
   (`Slot`, `Layout`) and models (`Card: Layout`, `Divider: Template`),
   generalise `expectTypeError(in:reportedAt:naming:)`; the three existing
   cases still pass with `naming: "titel"`. No component test yet (codegen
   would refuse the template). Green alone.
4. **Component codegen + `component-call` — one bundled unit.** The
   `.component` case (emission, `isElementText` check, `children`-attribute
   check, fresh-context body walk), `Hazard.component`, the `firstHazard`
   change, header doc. Delete `notYetSupported`/`Construct`, retarget
   `errorsAreDiagnostics`, delete `CodegenUnsupportedTests`, delete the
   `GoldenRunner.compile` filter block. **In the same step:** run
   `CUMULUS_UPDATE_GOLDENS=1 swift test` and read the new
   `component-call/expected.swift` by hand against Decision 2 (three calls:
   `Card(title: "Recent", limit: 3, children: Slot { … })` holding the
   `CommentRow(comment: comment, depth: 0)` call at indent 3, `Divider()`,
   and `Card(title: "Spaced", limit: 4)` under a line-6 pragma). Why it
   cannot be split: the moment components compile, `component-call`
   (tokens + ast pinned, Swift stage previously "unavailable") produces
   Swift — harmless on its own — but deleting the harness filter first
   would make its `notYetSupported` a pinned-nothing diagnostic (red), and
   deleting the error first breaks the build. `git status` must show only
   `component-call/expected.swift` and `README.md`. Add the
   `Codegen components` unit suite here. Green at the end.
5. **swiftc negatives.** The four `SourceLocationTests` component cases
   (Test Strategy). Green alone.
6. **Remaining fixtures.** Delete `component-children/PENDING`; write
   `component-nested/{input,panel,badge}.html` and the two `diagnostic-*`
   inputs; `CUMULUS_UPDATE_GOLDENS=1 swift test`; read every new
   `expected.*` by hand against Test Strategy; delete the stray
   `expected.tokens`/`expected.ast` update mode writes beside each new
   `expected.diagnostics` (README trap). `git status` shows only
   `component-children/*`, `component-nested/*`, the two diagnostic
   directories and `README.md`. Green alone.
7. **Compiled corpus.** Copy the five `expected.swift` files, add the three
   typealiases, `expectedMirroredCount = 25`, the render tests. Read the
   build log: copies must build warning-free (`card.html`, `panel.html`,
   `badge.html` are unique `#fileID` last components in `CumulusViewTests`).
   Green alone.
8. **Docs and PR.** Goldens README, SKILL bullets, `///` on every changed
   public symbol with its Rails analogue, `TemplateCodegen` header
   paragraph, tick #7 in `docs/issues/m0/README.md`. `/preflight`. Stage
   the files in Files to Touch explicitly — never `git add -A` or
   `commit -a`. PR body names M0, the `layouts/` follow-up issue to file
   (ADR Coverage) and the extends-record recommendation, the
   attribute-order constraint, and the one golden that gained a stage
   (`component-call`) and why nothing else moved.

## Test Strategy

**`Tests/CumulusTemplatesTests/CodegenTests.swift` — `@Suite("Codegen
components")`, hand-built trees with the suite's `node`/`directive`
helpers; assert literal emitted lines:**
- `childlessCallIsOneStatement`: `[.component("Card", [title literal
  "x", limit expression "3"], [])]` → the three lines
  `#sourceLocation(file: "fixture.html", line: 5)`,
  `        Card(title: "x", limit: 3).render(into: &buffer, context: context)`,
  `#sourceLocation()`.
- `noAttributesEmitsEmptyParens`: `Divider()`.
- `literalIsEncoded`: literal `He said "hi" \ done` → `title: "He said
  \"hi\" \\ done"`; a literal with a newline → `\n`; a literal `&amp;`
  passes through as `&amp;` (no entity decoding).
- `childrenBecomeATrailingSlotArgument`: body `[.text("<p>x</p>")]` →
  `Card(title: "x", children: Slot { buffer, context in`, then
  `#sourceLocation()`, then `buffer.raw("<p>x</p>")` at indent 3, then
  `}).render(into: &buffer, context: context)` at indent 2; and
  `children:` is last even when the attribute list is empty
  (`Card(children: Slot {`).
- `whitespaceOnlyBodyIsStillChildren`: body `[.text("\n")]` emits the
  closure form (the ADR's "extra argument" error must fire for
  `<Divider>\n</Divider>`).
- `bodyIsWalkedAtOneMoreIndent`: body with an interpolation and a nested
  component → the nested call and its pragma at indent 3, its own body at
  indent 4.
- `textAroundACallIsTwoRuns`: `[.text("<a>"), .component(…), .text("</a>")]`
  → two `buffer.raw`s, the call between them.
- `childrenAttributeIsRefused`: attribute named `children` →
  `slotPassedAsAttribute(component: "Card", position: <attribute position>)`
  — use a distinct position for the attribute so the test proves it is the
  attribute's, not the node's; with a body too → still the attribute error
  (first in source order), never two.
- `refusedOutsideElementContent(preceding:)`, parameterised over the same
  text list `CodegenChildrenTests` uses (`<a title="`, `<a title=x`,
  `<a href=`, `<div `, `<`, `<!-- `, `<!DOCTYPE `, `<script>`,
  `<script><!-- x --></script><p>`, `<title>`, `<textarea>`, `<style>`,
  `<noscript>`, `<title>x</tit`) → `componentOutsideContent(name: "Card",
  position:)` at the node.
- Path-set refusals from nodes: after `@if x { <a title=" }` with no
  `@else`; after `@if x { <a> }@else{ <a title=" }`; inside
  `<a title="@if x { <Card /> }">`'s arm.
- `acceptedWhereEveryPathIsText`: after `<p>`, `<!-- x -->`,
  `<script>x</script>`, `<svg><title>x</title></svg>`, after
  `@if x { <p>a</p> }`, after a neutral loop.
- `contextIsCarriedAcrossTheNode`: `[.text("<p>"), .component(…),
  .text("<a href="), .interpolation("x"), .text(">")]` → `x` is quoted.
- `bodyIsScannedFromElementText`: body `[.text("<a href="),
  .interpolation("x"), .text(">")]` inside a call that itself sits after
  `<p>` → `x` quoted inside the closure; body `[.text("<!-- "),
  .interpolation("x")]` → `interpolationInComment` recorded (body errors
  reach `errors()`).
- `bodyExitDoesNotLeakToTheCaller`: body `[.text("<a title=\"")]` (ends
  quoted) followed at the caller by `.text("<b href=")`,
  `.interpolation("y")`, `.text(">")` → `y` is quoted (caller judged from
  `<p>`, not from the body's exit).
- `childrenInsideAComponentBodyRendersTheEnclosingSlot`: header declares
  `children: Slot`; body `[.children]` → `children.render(into: &buffer,
  context: context)` at indent 3 inside the closure; `warnings()` is empty.
- Loop rule: `refusedInsideANonNeutralLoopBody(keyword:)` (`.for`/`.while`):
  body `[.component(…), .text("<a title=\"")]` → `componentOutsideContent`
  at the component; `hazardInsideTheComponentBodyIsNotTheLoopsHazard`:
  `.for` body `[.component("Card", [], [.interpolation("x")]),
  .text("<a title=\"")]` → the recorded error is `componentOutsideContent`
  at the component and **no** `interpolationInAmbiguousContext` (the body
  is not in the loop's closure); `firstHazardInSourceOrderWins`:
  `[.interpolation("x"), .text("<a title=\""), .component(…)]` →
  `interpolationInAmbiguousContext`; `acceptedInsideANeutralLoopBody`:
  `[.text("<li>"), .component(…), .text("</li>")]` compiles with the call
  at the loop's indent.

**`TemplateTypeNameTests`:** the row change plus the four stripping cases
in step 1.

**`Tests/CumulusTemplatesTests/SourceLocationTests.swift`**, each
`.enabled(if: swiftcRuns)`, template path `posts/show.html`, expected
prefix `posts/show.html:2:` unless noted:
- `childrenToASlotlessComponentIsAnExtraArgument`: `@template(post:
  Post)\n<Divider limit={ 3 } title="x">\n  x\n</Divider>` → error naming
  `extra argument 'children'`.
- `wrongPropTypeIsReportedAtTheTemplateLine`: `<Divider limit="three"
  title="x" />` → `cannot convert value of type 'String'`.
- `missingRequiredPropIsReportedAtTheTemplateLine`: `<Divider limit={ 3 }
  />` → `missing argument for parameter 'title'`.
- `unknownComponentIsReportedAtTheTemplateLine`: `<Nope title="x" />` →
  `cannot find 'Nope' in scope`.
- `attributesOutOfHeaderOrderAreReportedAtTheTemplateLine`: `<Divider
  title="x" limit={ 3 } />` → `must precede` — pins the constraint the
  skill documents, so a future change to the emission that silently fixes
  or breaks it is noticed.
- `multiLineTagReportsTheOpenTagLine`: `<Divider\n  limit="three"\n
  title="x"\n/>` on lines 2–5 → reported at `:2:`.
The stub `Card` is `struct Card: Layout { let title: String; var children:
Slot = .empty; … }` and `Divider` is `struct Divider: Template { let limit:
Int; let title: String; … }`, both with empty `render` bodies.

**Goldens (`Tests/CumulusTemplatesTests/Goldens/`):**
- `component-call` — gains `expected.swift`: `struct ComponentCall:
  Template`, no props, `buffer.raw` of the line-1 comment plus `\n`, the
  line-2 `Card(title: "Recent", limit: 3, children: Slot { buffer, context
  in` with `#sourceLocation()`, `buffer.raw("\n  ")`, the line-3
  `CommentRow(comment: comment, depth: 0).render(…)` under its pragma at
  indent 3, `buffer.raw("\n")`, `}).render(…)`, `buffer.raw("\n")`, line-5
  `Divider().render(…)`, `buffer.raw("\n")`, line-6 `Card(title: "Spaced",
  limit: 4).render(…)`, `buffer.raw("\n")`. Not mirrored (headerless; the
  README row says so).
- `component-children` (inputs unchanged, `PENDING` deleted):
  `expected.swift` is `struct ComponentChildren: Template` with `let
  posts: [Post]`, a `buffer.raw("\n")`, the line-2 `Card(title: "Recent",
  children: Slot { … })` whose closure holds `buffer.raw("\n  ")`, the
  line-3 `for post in posts {` block with `buffer.raw("\n    <p
  class=\"card__row\">")`, line-4 `buffer.text(post.title)`,
  `buffer.raw("</p>\n  ")`, `}`, `buffer.raw("\n")`; then `buffer.raw("\n")`,
  the line-7 `Card(title: "Empty").render(…)`, `buffer.raw("\n")`.
  `card.expected.swift` is `struct ComponentChildrenCard: Layout`, `let
  title: String`, `var children: Slot = .empty`, `buffer.text(title)`
  inside `<h2 class="card__title">`, `children.render(…)` inside `<div
  class="card__body">`. Derive exact newlines from update mode, not from
  this sketch.
- `component-nested` — **new**, three inputs:
  ```html
  <!-- input.html -->
  @template(post: Post)
  <Panel heading={ post.title }>
    <Badge label="new" />
    <p class="panel__lede">{ post.subtitle }</p>
  </Panel>
  ```
  ```html
  <!-- panel.html -->
  @template(heading: String, children: Slot)
  <section class="panel">
    <h1>{ heading }</h1>
    @if heading.isEmpty {
      <Badge label="untitled" />
    } @else {
      <Badge label={ heading } />
    }
    <div class="panel__body">@children</div>
  </section>
  ```
  ```html
  <!-- badge.html -->
  @template(label: String)
  <span class="badge">{ label }</span>
  ```
  (Write the `<!-- … -->` file-name comments **only** in this plan, not in
  the inputs — the README trap: comments are lexed as text.) Pins: a
  component invoking another component, a component call inside each arm
  of a directive, a self-closing call on a slotless component, and children
  passed through a component's `@children`. `expected.swift` has the
  `Panel(heading: post.title, children: Slot { … })` closure holding the
  `Badge(label: "new").render(…)` call at indent 3; `panel.expected.swift`
  is `struct ComponentNestedPanel: Layout` with two `Badge(…)` calls at
  indent 3 inside the `if`/`else` blocks and `children.render(…)`;
  `badge.expected.swift` is `struct ComponentNestedBadge: Template`.
- `diagnostic-component-outside-content` — `input.html`:
  `<p title="<Badge label="x" />">x</p>`; `expected.diagnostics` pins
  `componentOutsideContent` at 1:11 (the `<` of `<Badge`) with the message
  in the `childrenOutsideContent` form: *"'<Badge>' renders markup, so it
  can only sit in element content — move it out of this attribute value,
  tag, comment, <script> or text element such as <title>, <textarea> or
  <style>, and make every @if arm and loop body before it leave the markup
  in element content; to leave a component out, delete the tag rather than
  commenting it out"*. One fixture pins the message; the region and
  path-set variants are unit-tested (as #6 did).
- `diagnostic-slot-passed-as-attribute` — `input.html`: `@template(body:
  Slot)\n<Card title="x" children={ body } />`; pins `slotPassedAsAttribute`
  at 2:17 (the attribute name). (`body: Slot` is a legal prop: only the
  `children` label is reserved to `Slot`, not the type.)

**Compiled corpus (`Tests/CumulusViewTests/`):**
- Parity: five new copies; `expectedMirroredCount = 25`.
- `CompiledGoldenRenderTests`:
  - `componentChildrenRenderInsideTheCard`: `ComponentChildren(posts:
    [Post(title: "A & <b>"), Post(title: "B")]).renderedHTML()` equals, as
    one string, the two `<section class="card">` blocks — the first with
    `<h2 class="card__title">Recent</h2>` and two `<p class="card__row">`
    rows (`A &amp; &lt;b&gt;`, `B`) inside `<div class="card__body">`, the
    second with `Empty` and `<div class="card__body"></div>` — derive
    newlines from the two `expected.swift` files and assert equality, not
    `contains`, so the nesting order (caller text → card head → body →
    card tail) is what is pinned.
  - `selfClosingOnASlotDeclaringComponentRendersAnEmptySlot`: the second
    card's body is exactly `<div class="card__body"></div>` (a focused
    `contains` beside the equality test, so the criterion has a test named
    for it).
  - `nestedComponentsComposeInOrder`: `ComponentNested(post: Post(title:
    "T & <x>", subtitle: "S")).renderedHTML()` equals the `<section
    class="panel">` document with `<h1>T &amp; &lt;x&gt;</h1>`, the
    `@else` badge `<span class="badge">T &amp; &lt;x&gt;</span>`, then
    inside `panel__body` the `new` badge and the lede; and with
    `Post(title: "")` the `untitled` badge renders instead.
  - `componentPropsAreTypedAtTheCallSite`: `ComponentNestedBadge(label:
    "x")` is constructible from Swift with the same init the template uses
    — one line, documents that a component is an ordinary `Template`.

**Existing tests and goldens that change, and why it is not a regression:**
`TemplateTypeNameTests`' `components/comment_row.html` row (the rule it
pinned is the one Decision 1 replaces); `errorsAreDiagnostics` and
`CodegenUnsupportedTests` (the construct is compiled now); the three
existing `SourceLocationTests` cases gain a `naming:` argument with the
same value; `expectedMirroredCount` (copies added); the Goldens README
rows. `component-call` gains a stage, its `expected.tokens`/`expected.ast`
are byte-identical. **No other `expected.*` moves** — no non-diagnostic
fixture but `component-call` and `component-children` contains a
capitalized tag (verified by grep), and the harness never passes a
`components/` path — and step 4's `git status` check enforces it.

## Non-Goals

- **No `Layouts` namespace, no `layouts/` stripping, no change to how
  `@layout(…)` expressions are emitted** — the follow-up issue named in
  ADR Coverage. Do not extend Decision 1 to `layouts/` "for symmetry".
- **No `Components` namespace** (`Components.Card`) — the criterion spells
  `Name(…)`.
- **No alphabetical (or any) reordering of props or attributes** to escape
  the header-order constraint: it would change the memberwise init every
  controller calls (`PostsShow(post:currentUser:)`) — app-facing API with
  no ADR — and move `codegen-props`. Document the constraint; Swift's
  message carries a fix-it.
- **No explicit `init` on the generated struct** to accept labels in any
  order (#4 Decision 3: synthesized init, no re-spelled prop types).
- **No `selfClosing` flag on `NodeKind.component`** to distinguish
  `<Card></Card>` from `<Card />` — an `expected.ast` format change across
  the corpus for a distinction with no Prose need.
- **No entity decoding in literal attribute values**, no `{ }` inside a
  literal attribute (`title="Hi { name }"` is the literal text `Hi { name }`
  — the lexer's #2 rule; a dynamic value is `title={ "Hi \(name)" }`).
- **No named slots, no `Slot?`, no slot-as-attribute** (#29): Decision 4
  refuses `children=`, it does not implement it.
- **No dynamic dispatch** (`<{ someType } />`) — the lexer never produces
  it; nothing to refuse.
- **No component-name validation in the template compiler** (existence,
  prop names, prop types): Swift owns all of it, per ADR 0002/0004 and the
  issue's "Rails analogue / deliberate divergence".
- **No reserved attribute names beyond `children`** and no reserved
  *prop* names beyond #6's — #43 owns `buffer`/`context`/`render`/`self`.
- **No `.html` golden stage** (#10). **No warning** for a component whose
  body is whitespace only, or for a slotless component called with
  `<X></X>` — Swift and the empty-pair rule cover them.
- **No edits to `docs/adr/0004`**; accepted records are never edited.
- **No change to `childrenOutsideContent`'s message** to share text with
  `componentOutsideContent`: it would move
  `diagnostic-children-outside-content/expected.diagnostics` (#6
  Non-Goals; #8/#35 own message polish).
- **No harness change beyond deleting the filter block.** Companion
  discovery already compiles `card.html`; do not add a component-specific
  stage or fixture kind.
- **No `swiftc` runs in the golden harness** — the negatives stay in
  `SourceLocationTests`, which skips cleanly without a toolchain on `PATH`.

## Risks

- **The `components/` rule is a real user-facing decision made here.** A
  reviewer may want it in an ADR before code. The plan's position: three
  accepted documents already spell the bare name, the criterion assigns the
  documentation to the skill, and the recommended extends-record captures
  it durably; if the maintainer wants the record first, it is one
  paragraph and does not change the code.
- **Name collisions.** `components/card.html` → `Card` collides with a
  root-level `card.html` → `Card` or with a hand-written `struct Card` in
  the app; Swift reports "invalid redeclaration" in the *generated* file
  (no pragma covers the struct line). Real apps keep pages under
  `<controller>/`, so this is rare; #10's plugin could pre-check duplicate
  derived names across the views root — note it in the PR for #10, do not
  add it here.
- **Attribute order.** The header-order constraint will surprise a
  developer used to HTML's order-free attributes, and the Swift message
  ("argument 'limit' must precede argument 'title'") is clear but on the
  tag's line only. Documented in the skill and pinned by a swiftc test; if
  the port finds it painful, the fix is an explicit generated `init` with
  a fixed label order (#4 Decision 3 revisited) — a follow-up, not here.
- **`#43` may land first** and reserve `buffer`/`context` as prop names.
  Nothing in this plan conflicts: a component call emits no new local
  names, and the closure parameters are #6's. If #43 also chooses to
  *rename* the closure parameters (it should not — every golden pins them),
  the emission here follows whatever `@layout` emits.
- **The commented-out component.** `<!-- <Card /> -->` is refused
  (Decision 3), which is correct but will be the first refusal a developer
  hits while debugging a page. The message says "delete the tag rather
  than commenting it out"; a template comment syntax (`@* … *@`) would be
  a gap issue if the port wants one.
- **`#fileID` uniqueness in the compiled corpus.** New companions are
  `card.html`, `panel.html`, `badge.html` — unique today. A future fixture
  must not reuse them (README already warns).
- **Multi-line tags map every attribute to the open-tag line** (Decision
  2). Same limit as multi-line directive clauses; documented, with the
  `multiLineTagReportsTheOpenTagLine` test making the behaviour explicit
  so nobody reads it as a bug in #8's positions.
- **The fresh-context body walk hides body-exit breakage.** A body that
  ends mid-tag renders broken markup silently — the same accepted gap as a
  template ending mid-tag. Pinned by `bodyExitDoesNotLeakToTheCaller` so
  the choice is visible.
- **Update mode writes `card.expected.tokens`/`.ast` for companions** —
  wanted for `component-children`/`component-nested`; for the two
  `diagnostic-*` primaries it writes stray `expected.tokens`/`.ast` that
  must be deleted by hand (README trap; #36).

## Complexity Assessment

**medium** — and I **disagree with `complexity:high`** for the work that
remains. The label was set on 2026-09-08 when the children syntax was
undecided (`needs-adr`); ADR 0004 settled it, #2/#3 shipped the tags, and
#6 shipped `Slot`, the `children` hoist and the `isElementText` predicate
specifically so this issue would be an emission, not a design. What is left
is one path rule in `derive`, one `switch` case in the sibling walk whose
emitted shape compiled first try under strict concurrency with
warnings-as-errors and reports all six negative cases on the template line,
a one-case widening of the existing hazard walker, and fixtures. The parts
that could have been high — the markup-context rule for a markup-emitting
node and the loop closure — are the same questions #6 already answered for
`@children`, reused verbatim. The naming decision is the one place a
reviewer could push this to high, and the plan keeps it to the minimum the
criterion needs (components only), with layouts as the named follow-up.

## Amendment 1 — review follow-ups (PR #46)

Added after the review of PR #46 (commit `e6f97cc`), which approved the
implementation with non-blocking findings. The maintainer chose to fix
three of them in this PR; this amendment plans exactly those three and
nothing else. The `Layouts.<Name>` follow-up is filed separately (#47,
already on the m0 checklist) and is **not** part of this amendment. The
original plan above is unchanged and still describes what shipped.

### Item 1 — digit-leading component attribute names

**What happens today.** `Lexer.scanComponentAttribute` calls
`takeIdentifier()`, which accepts any run of `isLetter || isNumber || "_"`
characters (`Lexer.swift:130-131`, `:304-310`). Nothing checks the *first*
character, so `<Card 1x="y" />` lexes as
`componentAttribute(name: "1x", value: .literal("y"))`, parses, and codegen
emits `Card(1x: "y").render(…)`. Swift then fails to *parse* the generated
file. Because `#sourceLocation` is statement-level, that parse error does
land on the template line, but its text is about Swift syntax in a file the
developer never wrote, not about the attribute.

**The layer: the lexer, in `scanComponentAttribute`.** Justification:

- The lexer is the stage that *defines* the attribute-name grammar
  (`isIdentifier`) and is the only stage holding the attribute's own
  position (`start`) — the exact place the criterion asks the caret to
  land. The token stream carries that position too, so the parser *could*
  check, but every other malformed-attribute refusal (`missingValue`,
  `unterminatedAttributeExpression`) already lives in
  `scanComponentAttribute` and throws `LexError` at `start`; this one is
  the same class of fault (the attribute's own spelling) and belongs beside
  them.
- Codegen is the wrong layer. #8's collected `CodegenError`s are about the
  *placement* of well-formed nodes (markup context, loop hazards) on a
  tree the lexer and parser already blessed; if the lexer accepted `1x`,
  update mode would happily bless an `expected.tokens`/`.ast` pinning an
  ill-formed name as valid, and the README's "delete the stray files by
  hand" trap (#36) would apply. Refusing in the lexer means the fixture
  pins only `expected.diagnostics`, with no stray files.
- Precedent on the header side: `@template(1x: Int)` is refused by
  `TemplateProp.isIdentifier` (`TemplateProp.swift:217-220`,
  `first.isLetter || first == "_"`) as `ParseError.malformedProp` — in the
  parser only because the lexer captures the header payload raw. Attributes
  are lexed into named tokens by the lexer itself, so the equivalent check
  sits where the name is taken. The *rule* is the same rule: a label's
  first character must be a letter or `_`.
- Trade-off accepted: lexer errors are single-shot (first error only, per
  the Goldens README: "The lexer and the parser report at most one error
  per file"), whereas codegen collects. Every other attribute-shape error
  already accepts that; this one does not merit an exception.

**Scope — what is refused, and what is deliberately not.**

- **Refused:** a *component* attribute whose first character satisfies
  `Character.isNumber` (the same predicate `takeIdentifier` uses, so
  non-ASCII digits are treated consistently with how they were accepted).
  Because `takeIdentifier` already restricts the remaining characters, the
  first-character rule is the *only* gap between "what the lexer accepts"
  and "what Swift accepts as a label" for names made of identifier
  characters.
- **Component attributes only.** HTML element attributes (`<div
  1x="y">`) never become Swift argument labels: the lexer treats
  non-component tags as text and `HTMLBuffer` emits them verbatim (ADR
  0002; `html-passthrough`). A rule there would be invented HTML
  validation with no Swift consequence — excluded.
- **Hyphenated names (`data-x="y"`) — excluded, already refused.**
  `takeIdentifier` stops at `-`, so `attribute == "data"`, the `=` guard
  fails on `-`, and `componentAttributeMissingValue(attribute: "data")` is
  thrown today. The message is imprecise (it says `data` has no value)
  but it *is* a template diagnostic at the attribute, and improving it is
  wording — #8/#35's territory, not this amendment's.
- **Swift keywords as attribute names (`in="x"`, `default="y"`) —
  excluded.** Swift permits any keyword as an argument label except
  `inout`, `var` and `let` (SE-0001), so almost all keywords compile as
  written, and the three that do not give a clear Swift error at the
  template line. Modelling a keyword table in CumulusTemplates for three
  words is speculative (CLAUDE.md directive 2).
- **A bare `_` or `_`-leading names — excluded.** `_x` is a valid Swift
  label; a bare `_` attribute (`<Card _="y" />`) is contrived and is left
  to Swift.
- **Component *names*** are unaffected: `isComponentTag` already requires
  an uppercase ASCII first character.

**Diagnostic shape.** New case on `LexError`:

```swift
/// A component attribute whose name cannot be a Swift argument label
/// because it starts with a digit. Position: the attribute name.
case componentAttributeInvalidName(
    attribute: String,
    component: String,
    position: SourcePosition
)
```

Message, in the house style (one sentence, no trailing period, names the
construct and what to write instead):
`Attribute '1x' on <Card> cannot start with a digit — it becomes a Swift
argument label, which must start with a letter or '_'`. The case is named
for the *class* (invalid name) rather than the digit rule so a later
tightening (if the port ever needs one) extends the message, not the enum.
The check goes immediately after `takeIdentifier()` and the
`!attribute.isEmpty` guard in `scanComponentAttribute`, before the `=`
guard — so `<Card 1x />` reports the name, not the missing value (the name
is the earlier fault in reading order, and fixing it first is what the
developer must do anyway).

#### Files to Touch (item 1)

- `Sources/CumulusTemplates/LexError.swift` — add
  `componentAttributeInvalidName(attribute:component:position:)`, its
  `position` arm (joins the `componentAttributeMissingValue` /
  `unterminatedAttributeExpression` pattern group) and its `message`.
- `Sources/CumulusTemplates/Lexer.swift` — in `scanComponentAttribute`,
  after the empty guard: `if let first = attribute.first, first.isNumber {
  throw .componentAttributeInvalidName(attribute:, component:, position:
  start) }`. `takeIdentifier` and `isIdentifier` are **not** changed (they
  are shared with component names and `@`-word detection).
- `Tests/CumulusTemplatesTests/LexerTests.swift` — one case in
  `LexerErrorTests` (below).
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-attribute-invalid-name/input.html`
  and `expected.diagnostics` — new fixture, two files only.

### Item 2 — skill: multi-line tags report at the opening `<` line

The behaviour is Decision 2 / the `multiLineTagReportsTheOpenTagLine`
swiftc test (`SourceLocationTests.swift:136`): a tag spanning lines is one
Swift statement under a single `#sourceLocation`, so Swift's diagnostics
for *any* attribute of that tag carry the line of the opening `<`. The
skill documents header order and literal semantics but not this, and a
developer reading `posts/show.html:2:` for an attribute on line 4 will
think #8's positions are wrong.

- `.claude/skills/cumulus-conventions/SKILL.md` — one sentence appended to
  the "Write a component's attributes in the order …" bullet (Template
  language section, after line ~119), to the effect of: *"A tag that spans
  several lines is one Swift statement under its opening `<`, so Swift's
  errors about any of its attributes (wrong type, unknown prop, out of
  order) are reported at that line, not the attribute's own line; the
  template compiler's own diagnostics (a missing value, a digit-leading
  name) still point at the attribute itself."* The second clause matters:
  it is the distinction item 1 relies on, and stating both halves keeps
  the skill from over-claiming. No new bullet, no new section.

### Item 3 — stale PENDING doc comments

`layout-basic` and `component-children` are full goldens (README:
"No fixture is pending today; `component-children` was, until #7 landed
it"), so three doc comments are now false:

- `Tests/CumulusTemplatesTests/LexerTests.swift:604-606` — the
  `LexerFullSyntaxTests` suite comment.
- `Tests/CumulusTemplatesTests/ParserTests.swift:759-761` — the
  `ParserFullSyntaxTests` suite comment.
- `Tests/CumulusTemplatesTests/ParserTests.swift:10-11` — the
  `TemplateASTTests.layoutBasic` comment says "It stays a PENDING golden
  (it waits on #6's codegen)". The task names only the two suites, but
  this is the same defect in the same file and the same sentence class;
  leaving it would be a third stale claim a reviewer finds next round.
  Flagged as in-scope by adjacency.

Rewrite each to say what is now true and *why the tests still exist*:
both fixtures are pinned end-to-end by the golden harness, and these
suites additionally assert the ADR 0004 token kinds / trees by hand so
the shapes are checked independently of the golden files (a golden
refresh cannot silently move them). Comment-only change; no test body,
name or expectation moves. `TemplateCompilerTests.swift:108` mentions
PENDING as a *category* the corpus test covers, which is still accurate —
leave it.

### Files to Touch (amendment, consolidated)

- `Sources/CumulusTemplates/LexError.swift` — new case + position + message.
- `Sources/CumulusTemplates/Lexer.swift` — first-character check in
  `scanComponentAttribute`.
- `Tests/CumulusTemplatesTests/LexerTests.swift` — new
  `LexerErrorTests` case; fix `LexerFullSyntaxTests` doc comment.
- `Tests/CumulusTemplatesTests/ParserTests.swift` — fix
  `ParserFullSyntaxTests` and `TemplateASTTests.layoutBasic` doc comments.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-attribute-invalid-name/{input.html,expected.diagnostics}`
  — new fixture.
- `.claude/skills/cumulus-conventions/SKILL.md` — one sentence on
  multi-line tag reporting.

Not touched: `Parser.swift`, `TemplateCodegen.swift`, `CodegenError.swift`,
`Token.swift`, `TemplateProp.swift`, the Goldens README (its "every error
case a template can reach has a `diagnostic-*` fixture" claim is satisfied
by the new fixture, not contradicted), `docs/adr/*`, `docs/issues/m0/README.md`.

### Order of Operations (amendment)

Each step ends with `bin/check` green.

1. **Item 3 first** (comment-only, zero risk): rewrite the three doc
   comments. `bin/check` — proves the lint step is happy with the new
   comment wrapping before any code moves.
2. **Item 2**: append the sentence to the skill bullet. `bin/check` (the
   skill is not linted or compiled; the run is the "every step ends green"
   rule, not a real gate).
3. **Item 1a — the error case**: add `componentAttributeInvalidName` to
   `LexError` with its `position` and `message` arms. `bin/check` — the
   switches are exhaustive, so a missed arm fails the build here rather
   than in step 4.
4. **Item 1b — the check**: add the first-character guard in
   `scanComponentAttribute` and the `LexerErrorTests` case
   `componentAttributeNameStartingWithADigit` (below). `bin/check`.
5. **Item 1c — the fixture**: write
   `diagnostic-attribute-invalid-name/input.html` (a leading HTML comment
   in the fixture's usual style — no braces, no `@`-words — then
   `<Card 1x="y" />`), run `CUMULUS_UPDATE_GOLDENS=1 swift test
   --filter GoldenTests` to bless `expected.diagnostics`, read it, confirm
   the caret sits under the `1` and that **no** `expected.tokens` /
   `expected.ast` were written (the lexer refused, so the #36 trap does not
   apply — if they *were* written, the check is in the wrong place; stop).
   `bin/check`.
6. Commit as one amendment commit (or three, one per item — the
   maintainer's call); the PR body lists the three findings addressed and
   names #47 as the one deferred.

### Test Strategy (amendment)

- **`LexerErrorTests` (Swift Testing, `Tests/CumulusTemplatesTests/LexerTests.swift`)** —
  new case `componentAttributeNameStartingWithADigit`, in the exact shape
  of `componentAttributeWithoutAValue`: `error("<Card 1x=\"y\" />")` equals
  `.componentAttributeInvalidName(attribute: "1x", component: "Card",
  position: SourcePosition(line: 1, column: 7, offset: 6))`, and
  `thrown.message.contains("1x")`. Column 7 is the attribute's own
  position — the same column the missing-value test pins for the same
  input shape, which is the point: the caret is where the developer edits.
  Optionally a second `#expect` that `<Card 1x />` reports the *name*
  rather than the missing value, pinning the check order.
- **Golden `diagnostic-attribute-invalid-name`** — `input.html` +
  `expected.diagnostics` only. Pins the rendered
  `diagnostic-attribute-invalid-name.html:2:7: error: …` line, snippet and
  caret through `GoldenTests` (automatic discovery — no harness change).
  The corpus-wide compile-path test in `TemplateCompilerTests` picks the
  new fixture up automatically as another rejected input.
- **No `swiftc` test** — the whole point is that Swift is never reached.
- **No existing golden or test changes.** Nothing moves any position,
  token or AST: the only accepted inputs affected are ones that previously
  produced un-parseable Swift, and no fixture contains one. The three doc
  comments are prose only.
- **Item 2 has no test**; it documents behaviour already pinned by
  `SourceLocationTests.multiLineTagReportsTheOpenTagLine`.

### Non-Goals (amendment)

- **No validation of HTML element attribute names**, hyphenated names,
  Swift keywords, or a bare `_` (each excluded above with its reason).
- **No shared "is a Swift label" predicate** extracted from
  `TemplateProp.isIdentifier` for the lexer to reuse. The lexer needs one
  first-character test on a string `takeIdentifier` already restricted; a
  shared helper would be a refactor of the header parser for one call
  site. If a third label-validity site appears, extract then.
- **No change to `takeIdentifier` / `isIdentifier`** — they serve
  component names and `@`-word detection; narrowing them would change
  which `@` runs are directives.
- **No rewording of `componentAttributeMissingValue`** for the hyphen
  case, and no message changes to any existing diagnostic (moves goldens;
  #8/#35 territory).
- **No `Layouts.<Name>` work** — #47.
- **No Goldens README edit, no ADR edit, no new ADR** (see ADR concern
  below).
- **No collected (multi-error) lexing.** The lexer stays single-shot.
- **No new `SourceLocationTests` case** and no change to the skill beyond
  the one sentence — in particular do not restructure the component
  bullets.

### ADR concern

Item 1 is a **compiler refusal of already-expressible markup with no new
syntax, type or signature** — the class ruled "no ADR" at the #5 and #6
gates and applied above in this plan's ADR Coverage for
`componentOutsideContent` / `slotPassedAsAttribute`. ADR 0002 grants
`attr={ expr }` / `attr="literal"` without defining an attribute-name
grammar; the accepted rule (a Swift argument label) is what ADR 0004's
generated call already implies. **Confirmed: no ADR, pipeline does not
stop.** Items 2 and 3 are documentation.

### Complexity Assessment (amendment)

**low** — one enum case, one guard, one unit test, one two-file fixture and
three prose edits; the only judgement call (which layer) is settled above
by the existing placement of every other attribute-shape refusal, and no
existing expectation moves.

## Amendment 2 — isNumber over-reach (PR #46 round-2 review)

Added after the round-2 review of PR #46 (commit `49f1155`, which built
Amendment 1). Amendment 1's text above is left exactly as written; the
correction to it is recorded here.

### The finding, verified

Amendment 1 item 1 chose `first.isNumber` as the first-character guard in
`Lexer.scanComponentAttribute` (`Sources/CumulusTemplates/Lexer.swift:270`)
and justified it as "the same predicate `takeIdentifier` uses, so non-ASCII
digits are treated consistently with how they were accepted". That
justification assumed Swift refuses a non-ASCII digit as the head of an
argument label. **That assumption was wrong.** Swift's `identifier-head`
admits essentially every non-ASCII character that `identifier-character`
does; the *only* identifier characters it excludes as a head are U+0030–
U+0039 (`0`–`9`) and the combining-mark ranges. Verified while planning
this amendment with the Swift 6.4 toolchain (`swiftc -typecheck`, exit 0,
no diagnostics):

```swift
struct Card {
    init(²x: Int, Ⅻy: Int, ٣z: Int, ½w: Int, １v: Int, 𝟙u: Int,
         ①t: Int, ❶s: Int, 〇r: Int, ㊈q: Int, ⑩p: Int) {}
}
let _ = Card(²x: 1, Ⅻy: 2, ٣z: 3, ½w: 4, １v: 5, 𝟙u: 6,
             ①t: 7, ❶s: 8, 〇r: 9, ㊈q: 10, ⑩p: 11)
```

Every one of those heads has `Character.isNumber == true` (checked in the
same session by printing the predicates), so since `49f1155`
`<Card ²x="y" />` — which lexed, parsed, and compiled before Amendment 1 —
is refused with a message asserting that Swift rejects it. Two of them
(`Ⅻ`, `〇`) are additionally `isLetter == true`; the guard was refusing
*letters*, which is a strictly worse claim than the message makes. This is
a regression of previously-legal templates introduced by a diagnostic; it
must be corrected in this PR rather than left for a follow-up.

### The predicate: `first.isASCII && first.isNumber`

The reviewer's proposal is the right one, for three reasons checked
against the code and the toolchain:

1. **It matches Swift exactly for every single-scalar head.** `isASCII &&
   isNumber` on a `Character` is true for precisely `0`–`9` (verified:
   `1` → true; `²`, `Ⅻ`, `٣`, `½`, `１`, `𝟙`, `①`, `❶`, `〇` → false), and
   `0`–`9` are exactly the identifier characters Swift's grammar excludes
   from `identifier-head`. No false positive among Swift-legal heads; no
   false negative among ASCII digits.
2. **It is already the repo's idiom.** `TemplateTypeName.swift:59` spells
   the ASCII-only identifier test as `character.isASCII && (…)`; the lexer
   is `Character`-based throughout (`Cursor.characters: [Character]`), so a
   `Character` predicate keeps the guard in the file's own vocabulary.
3. **The one residue is Swift-owned and stays a template-line error.**
   `Character.isASCII` is false for a multi-scalar grapheme, so an ASCII
   digit followed by a combining scalar — `1️⃣x` (keycap) or `1́x` (U+0301)
   — passes the new guard and reaches swiftc, which refuses it as
   `'…' is not a valid digit in integer literal` under the template's
   `#sourceLocation` (verified: both fail to parse; `٣́x`, whose head is a
   non-ASCII digit, compiles). That is the pre-Amendment-1 behaviour for a
   contrived input nobody writes; a scalar-exact predicate
   (`attribute.unicodeScalars.first` in `"0"..."9"`) would close it at
   the cost of introducing scalar-level reasoning into a grapheme-level
   lexer whose `takeIdentifier` would still admit the keycap cluster.
   Not worth it; stated here so the implementer does not reopen it.

**Other character classes at the guard, considered and settled:**

- *Non-ASCII letters that are also numbers* (`Ⅻ`, `〇`, Roman numerals,
  ideographic zero): wrongly refused today, accepted after the fix.
  Correct — Swift accepts them.
- *Non-ASCII letters that Swift's `identifier-head` does not include*: I
  looked for `isLetter` characters outside the head ranges and found none
  (the excluded ranges are combining marks, spaces, arrows/box drawing,
  private use and noncharacters — none is `isLetter`). Combining marks
  are neither `isLetter` nor `isNumber`, so `takeIdentifier` already stops
  before them and the tag falls into `componentAttributeMissingValue`.
  Nothing to change.
  - **Correction (PR #46 round-3 review):** the claim above is false.
    Swift's `Character.isLetter` is Unicode *Alphabetic*, not "letter", so
    some `isLetter` characters are outside `identifier-head` and swiftc
    refuses them: 48 `Other_Alphabetic` combining marks, U+2E2F, and Apple
    private-use U+F882–F8D6 (found by exhaustive `swiftc -typecheck` over
    every head `takeIdentifier` admits). The conclusion still holds and
    nothing changes. The combining marks fuse into the preceding
    whitespace grapheme and never reach the guard. The rest pass the guard
    and swiftc reports them at the template line, the same class as the
    `1️⃣x` residue in Non-Goals, and they predate this amendment.
- *`_`*: unchanged, accepted, correct.
- *ASCII digits*: unchanged, refused, correct.

**Message wording: unchanged.** "cannot start with a digit … must start
with a letter or `_`" is now true of every input that triggers it (only
`0`–`9` do). Tightening it to "an ASCII digit" would be more precise about
what Swift *allows* but would move `expected.diagnostics` in
`diagnostic-attribute-invalid-name` and the `message.contains` assertion
for no developer benefit; the developer who wrote `1x` needs to know to
write `x1`, not that `²x` would have worked. The `LexError` case's doc
comment ("because it starts with a digit") is likewise still true.

**Comment that is now false and must change:** `Lexer.swift:268-269`
("The name becomes a Swift argument label, which cannot start with a
digit; `takeIdentifier` already restricts every other character") should
say the label cannot start with an *ASCII* digit and that Swift's
identifier-head admits other numerics (superscripts, Roman numerals,
non-Latin digits), so the test is deliberately narrower than
`takeIdentifier`'s `isNumber`. A reader who sees `isNumber` on line 131
and `isASCII && isNumber` on line 270 must be told why in place.

### Files to Touch (amendment 2)

- `Sources/CumulusTemplates/Lexer.swift` — `scanComponentAttribute`: the
  guard becomes `if let first = attribute.first, first.isASCII &&
  first.isNumber`; rewrite the two-line comment above it as described.
  Nothing else in the file moves (`isIdentifier`/`takeIdentifier` stay).
- `Tests/CumulusTemplatesTests/LexerTests.swift` — one new `LexCase` row
  in `LexerTests.cases` pinning that non-ASCII numeric heads are lexed as
  ordinary attribute names (below). The existing
  `LexerErrorTests.componentAttributeNameStartingWithADigit` is kept
  verbatim.

Not touched: `LexError.swift` (case, position, message all stand),
`Tests/CumulusTemplatesTests/Goldens/diagnostic-attribute-invalid-name/*`
(input still `1x`; diagnostic text unchanged), `SourceLocationTests.swift`
(see Test Strategy), `TemplateProp.swift` (`isIdentifier` uses
`first.isLetter || first == "_"` — that *also* refuses `²x`/`٣x` in a
`@template(…)` header, and the same swiftc fact makes it over-strict; but
it predates #7, is a parser-side rule for a different construct, refuses
rather than regresses anything the review found, and correcting it would
touch `ParseError.malformedProp` goldens. Out of scope; the maintainer may
file it), `TemplateTypeName.swift:47` (the `first.isNumber ? "_" + name`
prefix for *type names* is a harmless over-prefix, not a refusal — leave
it), the skill, the ADRs, the Goldens README, `docs/issues/m0/README.md`.

### Order of Operations (amendment 2)

Each step ends with `bin/check` green.

1. **Pin the regression first.** Add the `LexCase` row from Test Strategy
   to `LexerTests.cases`. Run `swift test --filter LexerTests` and confirm
   it **fails** with `componentAttributeInvalidName(attribute: "²x", …)`
   thrown — that is the proof the test observes the defect. (Do not run
   `bin/check` on this red state; it is a probe, not a step boundary.)
2. **Correct the guard and its comment** in `Lexer.swift`. `bin/check`.
   Expected: the new row passes; `componentAttributeNameStartingWithADigit`
   still passes; `GoldenTests` reports `diagnostic-attribute-invalid-name`
   byte-identical (no golden moves — verify with `git status` showing only
   the two files above modified).
3. Commit as one amendment commit: subject in the imperative (e.g.
   "Narrow the attribute-name guard to ASCII digits"), body naming M0 and
   stating that Amendment 1's claim about non-ASCII digits was wrong and
   is corrected by this commit and by Amendment 2 of the plan. Update the
   PR #46 body's finding list to include this round-2 item.

### Test Strategy (amendment 2)

- **`LexerTests.cases` (Swift Testing, parameterised `LexCase` table,
  `Tests/CumulusTemplatesTests/LexerTests.swift`)** — one new row, in the
  shape of "component, self-closing with typed attributes":

  ```swift
  LexCase(
      name: "non-ASCII numeric heads are legal Swift labels, so they are legal attribute names",
      source: "<Card ²x=\"y\" Ⅻy={ 1 } ٣z='z' />",
      expected: [
          .componentOpen(name: "Card"),
          .componentAttribute(name: "²x", value: .literal("y")),
          .componentAttribute(name: "Ⅻy", value: .expression("1")),
          .componentAttribute(name: "٣z", value: .literal("z")),
          .componentTagEnd(selfClosing: true),
      ]
  ),
  ```

  Three heads on purpose: a superscript (`isNumber` only), a letter-number
  (`isNumber` *and* `isLetter` — the case the old guard got most wrong),
  and a non-Latin decimal digit (the class a reader is likeliest to assume
  Swift rejects). A positive token-stream row, not an error-suite case: the
  behaviour being pinned is "not refused, and named exactly as written",
  and the table is where every other accepted attribute shape lives.
  Column positions are not pinned here (the table suite pins the stream;
  `Lexer positions` pins positions) — and this amendment changes no
  position.
- **`LexerErrorTests.componentAttributeNameStartingWithADigit`** — kept
  verbatim; it is the ASCII case and still the only refusal.
- **Golden `diagnostic-attribute-invalid-name`** — unchanged and must
  remain byte-identical; a diff there means the message was edited, which
  this amendment forbids.
- **No `SourceLocationTests` positive compile proof — decided against.**
  The fact under test would be "swiftc accepts `Card(²x:)`", which is a
  property of the Swift grammar this plan has already verified with the
  toolchain and recorded above, not a property of Cumulus: between "the
  lexer emits `componentAttribute(name: "²x")`" and "swiftc sees the label
  `²x:`" there is no Cumulus logic that inspects the name (codegen emits it
  verbatim, as the goldens for ordinary names already pin). Moreover the
  suite's only helper, `expectTypeError`, asserts `typecheck.status != 0`;
  a positive case would need a second helper and a `Card` stub with a `²x`
  prop — a new harness shape for a compile fact no Prose template exercises
  (CLAUDE.md directive 2). The memory rule for this repo is that
  *negative* compile proofs live in `SourceLocationTests`; positive compile
  proof of generated shapes lives in `CumulusViewTests/CompiledGoldens`,
  and adding a non-ASCII-prop fixture there just to prove a swiftc fact
  would be speculative. The lexer row is the test that pins the behaviour
  Cumulus owns.
- **No existing test or golden changes.**

### Non-Goals (amendment 2)

- **Do not change the diagnostic message, the `LexError` case name or its
  doc comment**, and do not touch the golden fixture (all argued above).
- **Do not switch to a scalar-level predicate** (`unicodeScalars.first`)
  or otherwise start reasoning about grapheme clusters in the lexer; the
  keycap/combining residue is Swift-owned and reported at the template
  line already.
- **Do not "fix" `TemplateProp.isIdentifier`** (`first.isLetter || first
  == "_"`) to admit non-ASCII numeric heads in `@template(…)` labels,
  and do not extract a shared "Swift label head" predicate for the lexer
  and the parser to share. Amendment 1 already declined the shared helper;
  the header rule is a separate, pre-existing, refuse-only strictness with
  its own goldens. If the maintainer wants it aligned, file it.
- **Do not narrow `Lexer.isIdentifier` / `takeIdentifier`** to ASCII.
  They serve component names and `@`-word detection; narrowing them would
  change which `@` runs are directives and could move token boundaries in
  existing goldens.
- **Do not add an `isASCII` requirement to component *names*.**
  `isComponentTag` already requires an uppercase ASCII first character and
  the rest is not in question.
- **Do not add a positive `SourceLocationTests` case or a
  `CompiledGoldens` fixture** (Test Strategy).
- **Do not rewrite Amendment 1's text.** Its wrong sentence stays in the
  record; this amendment is the correction.

### ADR concern (amendment 2)

None. This narrows an existing compiler refusal back to the set of inputs
Swift actually rejects — the "compiler refusal of already-expressible
markup, no new syntax/type/signature" class that Amendment 1 and the #5/#6
gates already ruled needs no ADR. It adds no case, no token, no API.
**Confirmed: no ADR, pipeline does not stop.**

### Complexity Assessment (amendment 2)

**low** — a two-token predicate change, a rewritten two-line comment and one
table row; the only judgement calls (which predicate, whether the message
or a swiftc proof changes) are settled above with toolchain-verified
evidence, and no golden or existing test moves.
