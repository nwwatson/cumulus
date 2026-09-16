# Issue #6: Layouts: @layout(...) declaration and body slot

> **Amendment 1 (2026-09-16) — `@children` is judged by "every path is in
> element content", not by `verdict`.** The implementer built step 1 (`Slot`,
> `Layout`, `SlotTests`; green under `bin/check`) and stopped at step 2 with
> a plan defect the orchestrator verified: Decision 3 said `@children` is
> legal where `context.verdict == .plain` *and* that `<a title="@children">`
> is refused. Both cannot hold. `MarkupContext.Path.emission` maps `.text`,
> `.quotedValue` and `.rawText` all to `.plain` — correct for an escaped
> `{ expr }`, and pinned by `quotedAttributeIsUntouched` — so the planned
> check would silently accept `@children` inside a quoted attribute value,
> and `<title>@children</title>` would compile to a slot whose markup renders
> as literal title text. Checking the collapsed `state` instead is not the
> answer either: after `@if x { <a title=" }` with no `@else` the state is
> `.ambiguous` while the verdict is `.plain` on every path, and `state`'s
> contract is "what one path reports", for messages — codegen acts on
> agreed emissions, never on `state`. A slot emits *markup*, so it needs a
> different question than `verdict` answers. The maintainer chose option A:
> **`MarkupContext` gains a small internal all-paths query — "is every
> candidate path in element text (`.text`)?" — and `@children` is legal only
> where it holds**: refused in quoted and unquoted attribute values, tags,
> element names, comments, `<script>`, *and* inside `<title>`, `<textarea>`,
> `<style>`, `<noscript>` and every other RCDATA/RAWTEXT element the
> scanner models, and after any directive or loop whose paths do not all
> sit in element text. No app-facing API, no ADR (ADR Coverage says why,
> and whether an extends-record is worth filing).
>
> Three further corrections from the same report: (1) step 1 is **done** and
> its `appendsIntoTheCallersBuffer` assertion is `<main><b>a &amp; b`, not
> the `<main>a &amp; b` the plan wrote — the plan asked for a `raw` *and* a
> `text` append, so the `<b>` belongs; (2) "green after every step" was
> false for the old step 2 (removing `Construct.layout`/`.children` breaks
> the build until the wrapper exists) and, less obviously, for any step that
> makes `@children` compile before `template-header/input.html` declares it;
> the Order of Operations is reordered so every step is genuinely green
> except one explicitly bundled step, and says why that one cannot be split;
> (3) the `Layouts.Public` vs `LayoutsPublic` naming is deferred to #7 and
> recorded there — the `Models.swift` typealias stays. Decision 3, ADR
> Coverage, Files to Touch, Order of Operations, Test Strategy, Risks and the
> Complexity Assessment are corrected in place below; no emitted-Swift shape
> changes, so the `swiftc` verification of Decision 1 stands as written.

> **Amendment 2 (2026-09-16) — four findings from the PR #42 review
> (`docs/reviews/issue-6-pr-42.md`), all approved for fixing on this
> branch.** The branch at 2200c13 implements steps 1–11 and is green under
> `bin/check`. The review found: **(1) Blocking** — a `@children` inside a
> loop body that is not state-neutral is judged against the first iteration
> only. `TemplateCodegen` checks `context.isElementText` at the node's
> lexical position (`TemplateCodegen.swift:298`), which holds on iteration
> one; the loop rule (`:505-522`) refuses a non-neutral body only through
> `firstInterpolation` (`:549`), whose walker explicitly `continue`s past
> `.children` (`:559`). So `@template(children: Slot)\n@for x in xs
> {\n@children<a title="\n}` compiles, and from iteration two the slot's
> markup renders inside a quoted attribute value — while the `{ x }` twin is
> refused with `interpolationInAmbiguousContext`. Decision 3's control-flow
> paragraph was wrong in one clause: "`@children` is a state-neutral node in
> every arm and every loop body, so the existing union and subset rules see
> nothing new" is true for *arms* (each is scanned from the directive's
> entry state, which is what the lexical check sees) and false for *loop
> bodies*, whose second-iteration entry state is exactly the path the
> interpolation rule already refuses. Decision 3 is corrected: in a
> non-neutral loop body a `@children` is refused with
> `childrenOutsideContent` exactly as an interpolation there is refused with
> `interpolationInAmbiguousContext`, first hazard in source order wins.
> **(2)** The generated `var layout` shadows a prop named `layout`:
> `@template(layout: String)` + `@layout(Outer(title: layout))` +
> `{ layout }` fails with a Swift type error on the page's line. `layout` is
> reserved at parse time the way `children` is — always, not only when the
> template writes `@layout` (Decision 4 says why); `buffer`/`context` stay
> out of scope and are filed as a follow-up. **(3)** `TemplateCodegen
> .warnings()` has no caller, so a corpus fixture that starts warning would
> go unnoticed; the harness now fails any fixture whose Swift stage warns,
> with a self-test fixture — the smallest design that is not #8's channel.
> **(4)** No golden is a page → inner layout → outer layout *chain* through
> real `@layout(…)` expressions; `layout-nested/` (three templates in one
> directory) adds it and complements `template-header` rather than replacing
> it (Decision 8). Decisions 3, 4 and 7, ADR Coverage, Files to Touch, Test
> Strategy, Non-Goals, Risks and the Complexity Assessment are corrected in
> place; the Order of Operations gains steps 12–16 as a delta on top of the
> branch, not a replay. Review nits: 3 is done (one line in a file already
> touched); 1 and 2 are not, for the reasons in Non-Goals. The
> `Layouts.Public` naming stays deferred to #7.

## Understanding

The issue asks for the last compiler stage a page needs before it can be
served inside a layout: the `Slot`/`Layout` runtime types in CumulusView,
codegen for the three constructs the lexer and parser already produce
(`children: Slot` in a header, `@children`, `@layout(expr)`), the two
diagnostics ADR 0004 names, and goldens that prove a page-plus-layout pair
compiles and renders the HTML the templates say.

Most of the front half is already on master. Audited criterion by criterion:

| Criterion | State on master |
|---|---|
| `@layout(…)` / `@children` lexed and parsed | Done — `TokenKind.layout/.children`, `NodeKind.layout/.children`, `TemplateAST.layout`, top-level-only and at-most-one rules (`ParseError.layoutNotAtTopLevel`, `.duplicateLayout`), pinned by `template-header/expected.{tokens,ast}` |
| `children` is a reserved prop name, clear message | Done — `TemplateProp.parse` throws `ParseError.reservedPropName` for `children` typed anything but `Slot`; `TemplatePropTests` pins it. **No golden fixture pins it** — the issue asks for one. |
| `Slot`, `Layout` in CumulusView | **Done on this branch** (Amendment 1): `Sources/CumulusView/Slot.swift` and `Tests/CumulusViewTests/SlotTests.swift`, green under `bin/check`. Not yet committed — step 1 below is "stage and commit", nothing more. |
| `children: Slot` → settable member, `Layout` conformance, `= .empty` default | Not done — codegen emits every prop as `let` and every struct as `: Template` |
| `@children` emission | Not done — `CodegenError.notYetSupported(.children)` |
| `@layout(expr)` construct-assign-render | Not done — `CodegenError.notYetSupported(.layout)` |
| `@children` without a declaration is an error | Not done |
| Declared-but-unused `children` is a warning | Not done, and **no warning channel exists anywhere in the compiler** (see below) |
| `@children` twice renders twice; nested layouts; bare templates | Fall out of the codegen shape; need tests, not machinery |
| Goldens: page + layout pair, page + nested layouts pair, Swift and HTML | Not done — and the harness compiles only `input.html`, so the agreed companion `layout-basic/layout.html` is never compiled today. *(Amendment 2: the pair landed as `layout-basic`; the nested criterion was met by `template-header` plus a hand-assigned-slot render test, but no golden chains three files through real `@layout(…)` expressions — `layout-nested` adds that.)* |

So the remaining work is: ~100 lines of codegen, one internal
`MarkupContext` query, two error cases, one warning type, one harness
capability (compiling companion templates), and fixtures. (The two runtime
types are already built — see the table.)

*(Amendment 2 — the branch at 2200c13, audited against the review:)*

| Review finding | State on the branch | This amendment |
|---|---|---|
| `@children` in a non-neutral loop body compiles (Blocking 1) | Hole: the lexical check passes on iteration one; `firstInterpolation` skips `.children` | The loop rule treats `@children` as a second-iteration hazard (Decision 3, step 12) |
| A prop named `layout` is shadowed by `var layout` (Should fix 1) | Named in Risks and deferred to #8; reachable today | Reserved at parse time, always (Decision 4, step 13) |
| `warnings()` has no caller (Should fix 2) | Pinned by `CodegenWarningTests` only; the harness ignores it | The harness fails a fixture that warns; self-test fixture (Decision 4, step 14) |
| No three-file nested golden (Should fix 3) | `template-header` pins the shape; `nestedLayoutsWrapInOrder` hand-assigns the slot | `layout-nested/` chain golden + render test (Decision 8, step 15) |

### Decisions this plan makes

**1. `@layout` wraps the whole body; nothing else about the body changes.**
`emit()` checks `ast` for a `.layout` node. If there is one it writes, in
order: a pragma at the `@layout` node's position, `var layout = <expr>`,
`#sourceLocation()`, `layout.children = Slot { buffer, context in`, the
existing sibling walk over `ast.nodes` at indent 3, `}`, and
`layout.render(into: &buffer, context: context)`. Inside the walk `.layout`
behaves exactly as `.header` does today — it contributes nothing and does
**not** interrupt a text run — so the newline between `@template(…)` and
`@layout(…)` and the newline after `@layout(…)` coalesce with the markup
below into one `raw`, the same way the newline after `@template(…)` does
today (`codegen-coalesced-text`). Verbatim text is the #4 rule; trimming
the layout line's newline would be a new rule with no Prose need (ERB keeps
it too). The `MarkupContext` walk is untouched: the body is scanned from
`MarkupContext()` exactly as a bare page is, because it *is* the same
markup — the closure is an emission wrapper, not a scanning boundary.

The closure's parameters are named `buffer` and `context`, shadowing the
`render` parameters. That is load-bearing: an escaping closure cannot
capture an `inout`, and the shadowing is what makes every existing emitted
statement (`buffer.raw`, `buffer.text`, `children.render(into: &buffer,
context: context)`) correct unchanged inside the closure. Verified under
`-swift-version 6 -strict-concurrency=complete -warnings-as-errors`:
implicit `self` capture of a `Sendable` struct inside an escaping
`@Sendable` closure compiles without a warning, and an empty closure
(`Slot { buffer, context in }`, a page with `@layout` and no markup) is
legal, so there is no special case for an empty body.

**2. `children` is emitted as `var children: Slot = .empty`, last.** A
`let` with an initial value is excluded from the synthesized memberwise
init; a `var` with one becomes a defaulted parameter — that is ADR 0004's
"memberwise init defaulting `children: Slot = .empty`" for free, with the
#4 decision (`internal` struct, synthesized init, no explicit `init`)
intact. The struct conforms to `Layout` instead of `Template` when the
header declares `children`. The `children` property is emitted **after
every other prop regardless of where it sits in the header**, each prop
still under its own pragma, so the memberwise init always ends in
`children: Slot = .empty`. #7 needs that: a component call site is
compiled in a *different file* from the component's header and cannot see
the declared order, so `Card(title: "x", children: Slot { … })` is only
correct if `children:` is always last. Costs nothing here and removes a
whole failure class there.

**3. `@children` emits one statement and is legal only where every scanner
path is in element text.** *(Corrected by Amendment 1.)* The emission is
exactly `children.render(into: &buffer, context: context)` under a pragma
pair, after flushing pending text, at the current indent — the same shape
as an interpolation. The *legality* question is different from an
interpolation's, because a slot emits markup, not an escaped value: an
escaped string is inert inside a quoted attribute value or a `<title>`,
but a page body written there renders as literal attribute text or literal
title text, and a `<` in it is not escaped by anything. So `verdict` — which
answers "is the escaper enough here?" and says `.plain` for text, quoted
values and text-element content alike — is the wrong question, and the
collapsed `state` (documented as "what one path reports", for messages) is
not the surface codegen may act on.

`MarkupContext` gains one internal computed property in the all-paths
spirit of `verdict`:

```swift
/// Whether every candidate path is in element text (`State.text`): the
/// only position a construct that emits *markup* rather than an escaped
/// value — `@children` — may take. Never derived from the collapsed `state`;
/// a text-element fork, a disagreeing directive arm, or the `unknown` path
/// each make it false on their own.
var isElementText: Bool { paths.allSatisfy { $0.state == .text } }
```

(Name it `isElementText`; the implementer may pick another if the doc
reads better, but it must be a predicate over `paths`, not over `state`,
even though `state == .text` happens to be equivalent today — the point
is that the equivalence is not load-bearing and the doc says so.)
`@children` is legal only where `context.isElementText` is `true`; anywhere
else the walk throws `CodegenError.childrenOutsideContent(position:)` at
the `@children` node. That refuses, with one case and one message:

- `<a title="@children">` and `<a title=@children>` (attribute values,
  quoted and unquoted), `<a href=@children` (value start), `<div @children>`
  (tag), `<@children>` (element name);
- `<!-- @children -->`, `<!DOCTYPE @children>`, `<![CDATA[@children` and
  the `<!` prefix (comment paths);
- `<script>@children</script>`, and anything after a `<script>` containing
  `<!--` (the `scriptUnmodelled` poison);
- **`<title>@children</title>`, `<textarea>@children</textarea>`,
  `<style>@children</style>`, `<noscript>@children</noscript>` and the
  other RAWTEXT/PLAINTEXT elements `Path.region(openedBy:)` lists** — the
  region start tag forks into a region path and a data path, and the region
  path's state is `.rawText`, so the predicate is false even though the
  verdict there is `.plain`. This reverses the original plan's `<title>` and
  `<noscript>` positives: a slot rendered inside `<title>` in HTML content
  is title text, not markup, and the browser-dependent reading is exactly
  the thing #5 refuses for interpolations in `interpolationInTextElement`;
- `@children` after `@if x { <a title=" }` with no `@else` (paths `{quoted,
  text}`: state `.ambiguous`, verdict `.plain`, predicate `false` — the
  case that shows `state` and `verdict` are both the wrong surface), after
  any directive whose arms disagree, and after a non-neutral loop
  (`MarkupContext.unknown`'s single path reports `.ambiguous`).

And it accepts, because every path is back in data: `<p>@children</p>`,
`<!-- x -->@children` and `<!-->@children` (comment closed),
`<script>x</script>@children` (region closed and reconverged),
`<svg><title>x</title></svg>@children`, `@if x { <p>a</p> }@children`
(arms agree), and `@for i in xs { <li>x</li> }@children` (neutral loop).

The message is one sentence in the #5 form — what is wrong, then the
remedy — and says where `@children` *is* legal, e.g.: `'@children' renders
markup, so it can only sit in element content — move it out of this
attribute value, tag, comment, <script> or text element such as <title>,
<textarea> or <style>, and make every @if arm and loop body before it
leave the markup in element content`. One `CodegenError` case suffices: the
position is the `@children`, which is where the developer looks, and the
region is visible on that line; per-region messages would add four cases
to say what the line already shows. (#8/#35 own message refinement.)

`@children` **does not change the context** on any path: the slot's content
is scanned by its own file's codegen from the data state and is assumed to
leave the data state, which is the same assumption every template makes
about its own end today (a page ending mid-tag is broken markup by
construction and is not diagnosed either). Because it is only ever accepted
where every path is in data, "leaves data" is also the only exit that is
consistent with where it is allowed. A test pins that markup *after*
`@children` is still judged from the state before it
(`<p>@children<a href={ x }>` → quoted).

**Control flow — corrected by Amendment 2.** The original paragraph said
that because `@children` is state-neutral, "the existing union and subset
rules see nothing new". That holds for **arms**: every `@if`/`@else`/
`@case` arm is scanned from the directive's entry state, so the state the
lexical `isElementText` check sees at a `@children` inside an arm *is* the
state that arm runs in, on every runtime path. It does **not** hold for
**loop bodies**. The scanner runs a loop body once, from the loop's entry
state; iteration two enters the body in the state iteration one *left*.
The `.for`/`.while` rule already knows this — when `body ⊄ entry` it
refuses the body's first interpolation, because that interpolation was
decided against a first-pass state — but its walker (`firstInterpolation`)
skips `.children`, so a `@children` in the same body was accepted against
the same first-pass state and the loop merely poisoned the context
afterwards. The fix is to make the loop rule see a markup emitter and an
escaped value as the same hazard:

- In the `.for`/`.while` branch, when `body.isSubset(of: entry)` is false,
  find the first **hazard** in the body in source order — an
  `.interpolation` *or* a `.children` node, recursing into nested
  directives, their arms and component bodies exactly as
  `firstInterpolation` does today — and throw
  `interpolationInAmbiguousContext(position:)` for an interpolation or
  `childrenOutsideContent(position:)` for a `@children`, at that node.
  Only when the body holds neither does the context become `.unknown`.
  Implement it by generalising `firstInterpolation(in:)` into one walker
  that returns the first of either kind (a two-case private enum or a
  `(isChildren: Bool, position:)` pair — the implementer's choice) rather
  than a second parallel walker, so the two rules cannot drift apart again.
- `childrenOutsideContent` is the right error, not a new case: the
  template's fault is the same one the lexical check refuses — on a
  runtime path the slot sits outside element content — and the message's
  second clause ("make every @if arm and loop body before it leave the
  markup in element content") is the remedy. "Before it" is slightly off
  for a body that *contains* the node; that is message polish (#8/#35),
  and rewording now would move `diagnostic-children-outside-content` and
  the message unit test for no behavioural gain.
- "First hazard in source order" means a body `{ { x }<a title="@children }`
  reports the interpolation and `{ @children<a title="{ x } }` reports the
  `@children` — the position the developer looks at first in either case.
  Nested loops need no extra rule: an inner non-neutral loop refuses at its
  own body, and an inner neutral loop leaves its entry state, so the outer
  body's neutrality is judged as it is today.
- Positive: a **state-neutral** loop body (`@for x in xs {
  <li>@children</li> }`) is accepted exactly as before — `body ⊆ entry`
  and the lexical check both hold — so ordinary "render the slot per row"
  layouts keep compiling. The closure argument from Amendment 1 of #5 is
  unchanged: neutrality of one pass proves every iteration count.

Three documents claim the refusal already covered this and must be true
after the fix: `TemplateCodegen`'s header ("or after arms or a loop that
leave the markup elsewhere", lines 82–84 at 2200c13) gains "or inside a
loop body that does not return to it"; `CodegenError.childrenOutsideContent`'s
`///` (`CodegenError.swift` ~77–83 — the review's "~945" is the line in the
combined diff, not the file) gains the same clause; the `Goldens/README.md`
"Slots" paragraph and the SKILL bullet say "and not inside, or after, a
loop whose body leaves the markup somewhere else".

**4. Two codegen diagnostics, one warning type, no warning channel.**
`CodegenError` gains `undeclaredChildren(position:)` (thrown at the
`@children` node when the header is `nil` or has no prop labelled
`children`; the parser already guarantees a `children` prop is typed
`Slot`) and `childrenOutsideContent(position:)`. `Construct` loses
`.layout` and `.children`; `.component` stays until #7, and the
`GoldenCompiler.produce` catch stays with it (the README sentence changes
from "#6 and #7" to "#7").

Warnings: nothing on master represents one. Every stage throws a single
`TemplateDiagnostic` (position + message, `Error`); the harness prints it
as `error: line:col: message`; #8 owns severity, collection and
formatting. The minimal thing this issue needs is a *value* #8 can fold
into its `Diagnostic` later: `public enum CodegenWarning: Equatable,
Sendable { case unusedChildren(position: SourcePosition) }` with
`position` and `message` mirroring `TemplateDiagnostic`'s two members
**but not conforming to it** (a warning is not an `Error`, and making it
one would let a caller `throw` it). It is exposed by
`TemplateCodegen.warnings() -> [CodegenWarning]`, a pure, non-throwing
function of the AST that `emit()` does not call: `emit()`'s signature and
every caller stay as they are, and #10's plugin calls both. The position
is the `children` prop's own (from `TemplateProp.position`), which puts
the caret on the declaration being ignored. The harness does not pin
warnings in this issue — `expected.diagnostics` means "rejected", and a
fixture that compiles *and* warns needs the channel #8 designs — so the
warning is pinned by a unit suite, and the golden README says where its
fixture will come from.

**4a. *(Amendment 2)* The harness enforces "no fixture warns".** Nothing
called `warnings()`, so a corpus fixture that began warning would pass
silently. Two designs were weighed against the harness README's contract
("a fixture either compiles cleanly or has `expected.diagnostics`, never
both"): pinning warnings per fixture (`expected.warnings`) would add a
fourth expectation kind, a `warning:` line format and update-mode
semantics — that *is* #8's channel, designed in a test harness. The
smaller design is a corpus invariant: `GoldenRunner.Output` gains
`warnings: [String]`, filled — only when the `.swift` stage produced
output — by a new `GoldenCompiler.warnings(fixture:source:)` that runs
lexer → parser → `TemplateCodegen.warnings()` and formats each as
`warning: line:col: message` (the `describe(_ error:)` shape with the
severity word changed); `GoldenRunner.check` appends one failure per
warning: *"`<fixture>`: compiled, but warned — the harness has no warning
channel to pin this in until #8 lands, so a golden fixture must not warn.
`<warning>`"*. Update mode is untouched (it blesses what compiles; the
next check run catches the warning, which is the same order as today's
"update then read what it wrote"). A PENDING fixture never reaches
`compile`, a `diagnostic-*` fixture never produces Swift, and
`component-call`'s Swift stage is `nil`, so none of those can trip it;
every current slot fixture renders `@children`, so the corpus is green
under the invariant today. Hand-off to #8, named in the PR body: the
inputs are `CodegenWarning`, `TemplateCodegen.warnings()` and
`GoldenRunner.Output.warnings`; when #8's channel lets a fixture pin a
warning, the check-failure becomes "warned with nothing pinned", the
mirror of `unpinnedDiagnostics`.

**4b. *(Amendment 2)* `layout` is a reserved prop name — always.** ADR
0004 spells the emission as `var layout = <expr>` inside `render`, so a
prop named `layout` is shadowed everywhere in the body: `{ layout }`
becomes `buffer.text(layout)` where `layout` is the *layout value*, and the
developer gets a Swift type error on the page's line for a prop whose type
is right. The name cannot be changed (the ADR fixes it and every golden
pins it), so the check goes where `children`'s is: `TemplateProp.parse`
throws `ParseError.reservedPropName(label: "layout", position:)`. Two
choices, with the reasoning:

- *Always, not only when the template writes `@layout`.* `TemplateProp
  .parse` sees one header entry and nothing else; conditional reservation
  would move the check into `Parser` (which sees both nodes) or codegen,
  splitting the reserved-name rule across two stages for the benefit of
  letting a `layout` prop exist in a template that will break the moment
  someone adds a `@layout(…)` line — a name that is legal until you use a
  feature is a trap, not a convenience. `children` is reserved
  unconditionally for the same reason (a `children: String` is refused
  even in a page that never renders a slot). One rule, one place, one
  message.
- *`buffer` and `context` (and `render`, `self`) stay out of scope.* They
  are the same class — the #4 plan named them and filed them under #8 —
  but they predate this PR and deciding the *full* list (Swift keywords?
  `Self`? `renderedHTML`?) is a small design in its own right. Reserve
  only the name this PR's emission introduced; implement the check as a
  `static let reservedLabels: Set<String> = ["layout"]` beside the
  `children` guard, so the follow-up is a one-line set change; file the
  follow-up as one issue ("reserve the names generated code uses:
  `buffer`, `context`, `render`, `self`") rather than three surprises, as
  the review suggests.
- *Message.* `ParseError.reservedPropName`'s message is today the
  `children` sentence verbatim. Keep the case and its associated values —
  `TemplatePropTests`, `ParserTests:705` and
  `diagnostic-reserved-children-name` all pin the `children` shape and
  must not move — and switch the message on `label`: `children` keeps its
  sentence; any other label gets *"'`<label>`' is a reserved prop name —
  the generated template uses it for the value of its `@layout(…)`, so a
  prop of that name would be shadowed inside the body; rename the prop"*.
  Rails analogue in the `///`: none — ERB locals shadow nothing because
  `yield` is not a local.

**5. The harness compiles companion templates.** `Goldens/README.md` and
`/golden` both say "`input.html` — plus any companion templates it needs —
is the compiler's input", and ADR 0004 pinned `layout-basic/layout.html`
as an agreed input; but `GoldenFixture` only ever reads `input.html`, so
the layout half of "a page + layout pair" would never be compiled. The
smallest change that makes the pair real: `GoldenFixture.discover` yields
one fixture per `.html` file in a directory — `layout-basic` for
`input.html` and `layout-basic/layout` for `layout.html` — and a
companion's expectations are `<stem>.expected.<stage>` beside it
(`layout.expected.tokens`, `layout.expected.swift`, `layout.expected.diagnostics`).
The companion shares the directory's `PENDING` marker and runs as its own
parameterised test case. Type name and `sourceFile` derive from the
fixture name as today (`LayoutBasicLayout`, `layout-basic/layout.html`).
No existing fixture has a companion except the two PENDING ones, so no
existing expectation moves. `#7` gets `component-children/card.html`
compiled by the same rule. Rejected: duplicating the layout's content into
a second fixture's `input.html` (the agreed companion would sit inert, and
the harness would still be lying about what a companion is).

**6. The layout's type name is not decided here — and the fixtures do not
pretend it is.** `@layout(expr)` is pass-through Swift, so #6's codegen
never spells the layout's type. ADR 0004 writes `Layouts.Public` and the
flat `TemplateTypeName.derive` rule (#4, decision 2) yields
`LayoutsPublic`; the #4 plan handed that seam to "#6 and #7". Resolving it
means either a `Layouts` namespace the generated code extends (a new
public enum in CumulusView, i.e. app-facing API) or amending every
document that spells `Layouts.Public`. Neither is required to satisfy one
criterion of this issue, and #7's own criterion "naming convention from
file path is documented in the conventions skill" is where the rule gets
written down. So: `TemplateTypeName` is untouched; the harness derives
`LayoutBasicLayout` for the companion; and the compiled corpus's
`Models.swift` — test support, already the home of stub `Post`/`User` —
supplies `enum Layouts { typealias Public = LayoutBasicLayout }` with a
comment naming the follow-up. See ADR Coverage and Risks. *(Amendment 1:
confirmed at the gate — the `Layouts.Public` vs `LayoutsPublic` question is
deferred to #7 and recorded there; the typealias approach stands.)*

**7. `template-header` becomes the nested-layout golden** *(Amendment 2:
the nested-layout **shape** golden — the three-file chain is Decision 8's
`layout-nested`)*. Its input uses
`@layout(…)` and `@children` without declaring `children: Slot`, which
under ADR 0004 is now an error (`undeclaredChildren`), so the fixture
cannot keep its current input and gain the `expected.swift` the README
promised it. Adding `, children: Slot` to its header makes it exactly the
"layout that itself declares `@layout`" case the issue asks for and moves
two goldens (`expected.tokens`, `expected.ast`) by an input change the
diff explains line for line (a longer header payload; one more `prop`
line; the line-1 trailing text's column). The #4 non-goal "no edits to
existing fixture inputs to make them compile" was about adding headers to
headerless fixtures; this input is *invalid* under an accepted ADR, which
is different. The undeclared case gets its own `diagnostic-*` fixture.

**8. *(Amendment 2)* `layout-nested` is the three-file chain golden;
`template-header` stays.** The issue's Tests line asks for "a page + nested
layouts pair, asserting generated Swift and final HTML". Decision 7 read
that as "a layout that itself declares `@layout`" and proved it with
`template-header`'s Swift plus `nestedLayoutsWrapInOrder`, which
hand-assigns `TemplateHeader.children` — the mechanism, but not a page
whose `@layout(…)` *names* the nested layout. `layout-nested/` adds that
chain, with all three templates in one fixture directory (the harness
compiles companions now):

- `input.html` — `@template(post: Post)` /
  `@layout(Layouts.Inner(title: post.title))` / `<article>{ post.title
  }</article>`;
- `inner.html` — `@template(title: String, children: Slot)` /
  `@layout(Layouts.Outer(title: title))` / `<section
  class="inner">@children</section>`;
- `outer.html` — `@template(title: String, children: Slot)` / `<!DOCTYPE
  html>` / `<html><head><title>{ title }</title></head>` / `<body><main
  class="outer">@children</main></body></html>`.

The layout expressions are spelled `Layouts.Inner`/`Layouts.Outer`, not
`LayoutNestedInner`/`LayoutNestedOuter`, for the same reason `layout-basic`
writes `Layouts.Public`: the fixture inputs keep the ADR's spelling and
the compiled corpus's `Models.swift` glue (`enum Layouts`) gains two
typealiases, so the naming seam stays exactly as deferred to #7 and no
input pins the flat rule. The companions are named `inner`/`outer`, never
`layout`, because `layout-basic.layout` already puts a `layout.html`
`#fileID` in `CumulusViewTests` (Risks). **Complement, not replace:**
`template-header` is the #2/#3 header golden as well as the "layout that
declares `@layout`" Swift-shape pin (children hoisted last *and* the
wrapper in one struct); deleting it would move three goldens and lose the
only fixture whose props precede `children` in the header. Its README row
is reworded to "pins the shape of a layout that declares its own
`@layout`; `layout-nested` pins the chain", and `nestedLayoutsWrapInOrder`
keeps its hand-assigned slot (it is the only test that proves an *outer*
`children` assignment from the Swift side still works when the struct also
has a `@layout`).

### Interpretations flagged

- "`@children` appearing more than once … renders the body once per
  occurrence" is read as lexical occurrences anywhere in the tree,
  including inside directive arms; the zero-occurrence warning counts the
  same way (ADR 0004: "`@children` inside an `@if` is one lexical
  occurrence").
- "Nested layouts work" is proven with a layout that declares
  `children: Slot`, uses `@layout(Layouts.Public(…))`, and renders
  `@children` inside its own body — no new codegen path, one golden plus
  one compiled render test.
- The `.html` golden stage stays `nil` (it awaits #10), so "asserting …
  final HTML" is done where #4 and #5 did it: `CompiledGoldenRenderTests`,
  with the rendered string asserted inline.

## Milestone

**M0 — Compiler + skeleton.** PRD §5's acceptance is "`cumulus new hello`
builds and serves a compiled-template page with a layout and one
component"; the `docs/issues/m0/README.md` ledger orders #6 after #5 and
before #7 (blocked on #6 for `Slot`, `Layout` and the `children`
declaration) and #10. The Prose need, per ADR 0004: every Prose layout
ends in a bare `yield` (`application.html.erb:87`, `admin.html.erb:56`,
`mailer.html.erb:38`), and no M1 page renders without one.

## ADR Coverage

**Covered, no new record needed:**

- **ADR 0004** covers every app-facing surface this issue adds: `Slot`
  (its exact signature — `Sendable` struct, `init(_:)` taking
  `@escaping @Sendable (inout HTMLBuffer, RenderContext) -> Void`,
  `static let empty`, `render(into:context:)`), `protocol Layout: Template
  { var children: Slot { get set } }`, the `children: Slot` declaration,
  `@children` and its exact emission, the `@layout` construct-assign-render
  shape, the `.empty` default in the memberwise init, `children` as a
  reserved name, "twice is allowed", "zero is a warning", nesting.
- **ADR 0002** covers the `@layout(…)` call syntax and the pass-through
  Swift inside it.
- **ADR 0005** covers where `{ expr }` is refused, and *only* `{ expr }`:
  its text never mentions `@children`, and ADR 0004's examples show
  `@children` only in element content (`<main …>@children</main>`,
  `<div class="card__body">@children</div>`) without asserting anything
  about placement. So Decision 3's rule — stricter than 0005's, because it
  also refuses quoted attribute values and text-element content where an
  escaped `{ expr }` is legal — **contradicts neither record**. *(Amendment
  1.)* It is a compiler refusal of already-expressible markup with no new
  syntax, type or signature (the `MarkupContext` query is `internal`), the
  class of change repeatedly ruled "no ADR" at the #5 plan gates; the
  pipeline does not stop. **Recommendation, not a blocker:** a one-sentence
  `000N — Where @children is refused · extends 0004` record in the ADR 0005
  form *is* worth filing, because the one thing a reader of 0005 would
  reasonably infer — "`@children` follows the `{ expr }` rules" — is wrong
  in the two places that matter (`<a title="@children">`, `<title>@children`).
  The implementer does not write it; the PR body names it and the SKILL
  bullet (Files to Touch) carries the rule until it lands.
- `CodegenWarning` and `TemplateCodegen.warnings()` are compiler-internal
  API, not app-developer API (#8's own "App-developer API" section is
  "what the developer sees"); no ADR.
- Emitting `children` last (decision 2) is a generated-code detail inside
  ADR 0004's "memberwise init defaulting `children: Slot = .empty`".
- *(Amendment 2)* **The loop-body refusal (Decision 3, corrected)** is the
  same class as Amendment 1's rule: a compiler refusal of already-
  expressible markup, no new syntax or type. Covered by the same reasoning
  and by the same recommended extends-record.
- *(Amendment 2)* **Reserving `layout` (Decision 4b) is app-facing** — it
  restricts what a developer may write in a `@template` header, and the
  `children` reservation was made in an accepted record (ADR 0004,
  "`children` is a reserved prop name"). It does **not** stop the
  pipeline: ADR 0004 itself spells the generated `var layout = …`, so a
  `layout` prop could never have worked under the accepted record — the
  reservation is the compiler saying so early rather than Swift saying so
  late, which is the class of change (a refusal, no new surface) ruled "no
  ADR" at the #5 gates. **Recommendation:** fold it into the extends-record
  Amendment 1 already recommends, retitled along the lines of *"000N —
  Where `@children` is refused, and the header names ADR 0004's emission
  reserves · extends 0004"*: one sentence for the `@children` placement
  rule, one for "`layout` is reserved because the emission names it,
  `children` because the slot does", and a pointer to the follow-up issue
  for `buffer`/`context`. The implementer does not write it; the PR body
  names it and the SKILL bullet carries the rule meanwhile.
- *(Amendment 2)* The harness warning invariant (Decision 4a) and the
  `layout-nested` fixture (Decision 8) are test infrastructure; no ADR.

**Not covered — a real gap, but not one this issue must close:** ADR 0004
assumes `Layouts.Public` resolves and says nothing about how. Nothing in
this issue's criteria depends on the answer (decision 6). It must be
settled before #10/#11 wire real paths: either in #7 (whose criteria
include documenting the naming rule) or by a short extends-record. The
plan does **not** stop the pipeline for it; it names it in the PR body and
recommends filing "Type-name rule for `layouts/` and `components/`
(ADR 0004 spells `Layouts.Public`; the skill spells flat)" as a follow-up
if #7's planner does not absorb it.

## Files to Touch

- `Sources/CumulusView/Slot.swift` — **done, uncommitted** (Amendment 1);
  `Slot` and `Layout` exactly as ADR 0004 spells them, `///` with Rails
  analogues. Commit as-is in step 1.
- `Sources/CumulusTemplates/MarkupContext.swift` — *(Amendment 1)* add the
  internal `isElementText` predicate over `paths` (Decision 3) with its
  `///`; one sentence in the type's header doc under "Straight lines and
  branches" saying that a markup-emitting construct asks this instead of
  `verdict`. No scanner, `State`, `Verdict`, `union` or `isSubset` change.
- `Sources/CumulusTemplates/CodegenError.swift` — remove
  `Construct.layout`/`.children` and their messages; add
  `undeclaredChildren(position:)` and `childrenOutsideContent(position:)`
  with `position`/`message` (the Decision 3 message: names the refused
  regions *including text elements* and where `@children` is legal);
  header doc lists them.
- `Sources/CumulusTemplates/CodegenWarning.swift` — **new**;
  `CodegenWarning` per decision 4.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — `emit()` gains the
  `@layout` wrapper; `propertyLines()` emits `children` as
  `var … = .empty`, last, and picks `Layout` vs `Template`; the sibling
  walk emits `@children` (`context.isElementText` check, undeclared check)
  and skips `.layout` like `.header`; `warnings()`; a private
  `Self.containsChildren(in:)` walker in the `firstInterpolation` style;
  header doc gains a "Layouts and slots" paragraph stating decisions 1–3
  and the `emit()` `- Throws:` list drops `@layout`/`@children` from the
  `notYetSupported` sentence and gains the two new cases.
- `Tests/CumulusTemplatesTests/MarkupContextTests.swift` — *(Amendment 1)*
  a parameterised test for `isElementText` plus the non-scan cases
  (forked arms, `unknown`, reconvergence); Test Strategy.
- `Sources/CumulusTemplates/TemplateAST.swift` — only if the implementer
  wants `layoutNode: TemplateNode?` for the pragma position; a private
  helper in codegen is equally fine. Prefer not touching it.
- `Tests/CumulusViewTests/SlotTests.swift` — **done, uncommitted**
  (Amendment 1); Test Strategy records what it asserts.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — shrink
  `CodegenUnsupportedTests` to the component case; retarget
  `errorsAreDiagnostics` to `.component`; add the layout, children, props,
  warning suites in Test Strategy.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenFixture.swift` —
  companion support: stored `input` file name and expectation prefix,
  `discover` yields companions, `url(for:)`/`diagnosticsURL` use the
  prefix, `checkPending` candidates use it.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift` —
  `checkPending` uses the fixture's candidate names (small).
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift` — the
  catch keeps only `.component`; comment names #7.
- `Tests/CumulusTemplatesTests/GoldenHarnessTests.swift` — one test for
  companions; `fixture(_:)` helper unchanged for primaries.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/companion/` — **new**
  self-test fixture: `input.html`, `expected.tokens`, `part.html`,
  `part.expected.tokens`; README row.
- `Tests/CumulusTemplatesTests/Goldens/layout-basic/` — delete `PENDING`;
  gain `expected.{tokens,ast,swift}` and `layout.expected.{tokens,ast,swift}`.
- `Tests/CumulusTemplatesTests/Goldens/template-header/` — `input.html`
  header gains `, children: Slot`; `expected.tokens`/`expected.ast`
  regenerate; gains `expected.swift`.
- `Tests/CumulusTemplatesTests/Goldens/layout-children-twice/` — **new**;
  a layout rendering `@children` in two places, one inside an `@if`.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-reserved-children-name/`,
  `diagnostic-undeclared-children/`, `diagnostic-children-outside-content/`
  — **new**; `input.html` + `expected.diagnostics` only.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — landed-by column for
  `expected.swift` on slot fixtures; the `notYetSupported` paragraph now
  names only components; companion file naming; the PENDING table loses
  `layout-basic`; fixture table rows; diagnostic count; where the warning
  fixture will come from (#8).
- `Tests/CumulusViewTests/CompiledGoldens/Models.swift` — `enum Layouts {
  typealias Public = LayoutBasicLayout }` with the decision-6 comment.
- `Tests/CumulusViewTests/CompiledGoldens/layout-basic.swift`,
  `layout-basic.layout.swift`, `template-header.swift`,
  `layout-children-twice.swift` — **new** verbatim copies.
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` — `goldenURL(for:)`
  maps a copy name containing `.` to `Goldens/<dir>/<stem>.expected.swift`;
  `expectedMirroredCount` bumps; render tests in Test Strategy.
- `.claude/skills/cumulus-conventions/SKILL.md` — one bullet: `@children`
  sits in element content only — not in an attribute value (even quoted),
  a tag, a comment, `<script>`, or a text element such as `<title>`,
  `<textarea>`, `<style>`, `<noscript>`, and not after an `@if`/loop whose
  arms leave the markup in different places; a `children: Slot` template
  conforms to `Layout` and its init's last parameter is
  `children: Slot = .empty`.

**Not touched:** `Sources/CumulusTemplates/{Lexer,Parser,TemplateProp,
TemplateTypeName,Token,TemplateNode}.swift` (`MarkupContext.swift` left
this list in Amendment 1; `TemplateProp.swift` and `ParseError.swift` leave
it in Amendment 2), `Package.swift`,
`Plugins/**`, `docs/adr/**`, `Sources/CumulusView/{HTMLBuffer,RenderContext,
SafeHTML,Template}.swift`, every `expected.*` outside the fixtures listed
above, the `component-children` PENDING marker, `component-call`.

**Amendment 2 — files the delta touches (everything above is already on
the branch at 2200c13):**

- `Sources/CumulusTemplates/TemplateCodegen.swift` — the `.for`/`.while`
  branch consults one "first hazard" walker (generalised from
  `firstInterpolation`, both overloads) that returns the first
  `.interpolation` *or* `.children` in source order, and throws
  `childrenOutsideContent` for the latter; header doc lines 82–84 gain the
  loop-body clause.
- `Sources/CumulusTemplates/CodegenError.swift` — `childrenOutsideContent`'s
  `///` gains "or inside a loop body that does not return the markup to
  element content". Message text unchanged (Decision 3, Non-Goals).
- `Sources/CumulusTemplates/TemplateProp.swift` — `parse` refuses labels in
  a `static let reservedLabels: Set<String> = ["layout"]` with
  `ParseError.reservedPropName`, beside the existing `children` guard; the
  type's header doc names both reservations.
- `Sources/CumulusTemplates/ParseError.swift` — `reservedPropName`'s `///`
  and `message` cover `layout`: the message switches on `label`, the
  `children` sentence byte-identical.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — `CodegenChildrenTests`
  gains the loop-body cases in Test Strategy.
- `Tests/CumulusTemplatesTests/TemplatePropTests.swift` —
  `layoutIsReservedForTheLayoutValue`.
- `Tests/CumulusTemplatesTests/ParserTests.swift` — one message assertion
  (`layout` message names `@layout` and "rename"), beside the existing
  `reservedPropName` case at :705, since that suite is where messages are
  asserted through the real parser.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-reserved-layout-name/` —
  **new**; `input.html` + `expected.diagnostics`.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenStage.swift` —
  `GoldenCompiler.warnings(fixture:source:) -> [String]` and a
  `describe(_ warning: CodegenWarning)` in the `describe(_ error:)` shape.
- `Tests/CumulusTemplatesTests/GoldenHarness/GoldenRunner.swift` —
  `Output.warnings`, filled in `compile` when `.swift` produced; `check`
  appends the "compiled, but warned" failure.
- `Tests/CumulusTemplatesTests/GoldenHarnessFixtures/unexpected-warning/` —
  **new** self-test fixture: `input.html` (`@template(children: Slot)` +
  `<main></main>`) and `expected.tokens`; README row.
- `Tests/CumulusTemplatesTests/GoldenHarnessTests.swift` —
  `unexpectedWarning` (check fails, message names the warning and #8) and
  `passingFixture` still green (no false positive on a warning-free
  fixture).
- `Tests/CumulusTemplatesTests/Goldens/layout-nested/` — **new**;
  `input.html`, `inner.html`, `outer.html` and their nine
  `[<stem>.]expected.{tokens,ast,swift}`.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — "Slots" paragraph
  (loop-body clause; the harness now fails a fixture that warns);
  `layout-nested` row; `template-header` row reworded (Decision 8);
  `diagnostic-reserved-layout-name` named beside
  `diagnostic-reserved-children-name`; nit 3: "the seventeen `diagnostic-*`
  fixtures" → "the `diagnostic-*` fixtures" (the count would be wrong
  after this amendment anyway).
- `Tests/CumulusViewTests/CompiledGoldens/Models.swift` — `enum Layouts`
  gains `typealias Inner = LayoutNestedInner` and `typealias Outer =
  LayoutNestedOuter`, same comment.
- `Tests/CumulusViewTests/CompiledGoldens/layout-nested.swift`,
  `layout-nested.inner.swift`, `layout-nested.outer.swift` — **new**
  verbatim copies.
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` —
  `expectedMirroredCount` 16 → 19; `threeFileNestedLayoutsWrapInOrder`
  render test; `nestedLayoutsWrapInOrder`'s doc comment says what it still
  uniquely proves.
- `.claude/skills/cumulus-conventions/SKILL.md` — the `@children` bullet
  gains the loop-body clause; the reserved-name sentence becomes "`children`
  and `layout` are reserved prop names".
- `docs/plans/issue-6.md` — this amendment.

**Amendment 2 does not touch:** `Sources/CumulusTemplates/MarkupContext.swift`
(the predicate is right; the hole was in who asked it), `Parser.swift`,
`Lexer.swift`, `CodegenWarning.swift`, `Sources/CumulusView/**`,
`docs/adr/**`, `template-header/*`, `layout-basic/*`,
`diagnostic-children-outside-content/*` (message unchanged), every other
`expected.*`.

## Order of Operations

*(Reordered by Amendment 1.)* Every step ends with `bin/check` green
(`swift format lint --strict`, `swift build --build-tests`, `swift test`)
**except step 7, which is one bundled unit** — the reason is given there.
The original order was not green at its step 2 (deleting
`Construct.layout`/`.children` before the wrapper exists is a build break),
nor at any step that makes `@children` compile while
`template-header/input.html` still omits `children: Slot` (the fixture
then throws `undeclaredChildren` with no `expected.diagnostics` and the
golden test fails). The order below is chosen so additive work lands first,
the construct removal lands last, and the one fixture that cannot stay
unchanged moves in the same step as the codegen that invalidates it.

1. **`Slot` + `Layout` — done.** `Sources/CumulusView/Slot.swift` and
   `Tests/CumulusViewTests/SlotTests.swift` exist on the branch and pass.
   Stage exactly those two paths and commit (with `docs/plans/issue-6.md`);
   nothing else in this step.
2. **Harness companions.** `GoldenFixture`/`GoldenRunner` changes; the
   `companion` self-test fixture and its test; README row. Independent of
   every codegen change, so it goes first: run `swift test` **without**
   update mode — the corpus must still pass byte for byte and
   `GoldenHarnessTests` must pass. The harness change alone moves nothing.
   Green alone.
3. **`MarkupContext.isElementText`.** The predicate and its doc; the
   `MarkupContextTests` cases in Test Strategy, including the forked-arm,
   `unknown` and text-element cases. Purely additive. Green alone.
4. **Additive diagnostics.** Add `undeclaredChildren(position:)` and
   `childrenOutsideContent(position:)` to `CodegenError` and the new
   `CodegenWarning` file; **do not remove `Construct.layout`/`.children`
   yet**. Extend `errorsAreDiagnostics`-style coverage for the two new
   cases (position + message). Green alone.
5. **Props and conformance.** `propertyLines()`: `children` → `var
   children: Slot = .empty`, hoisted last; struct line picks `Layout`.
   Unit tests with hand-built headers (`children` first in the header
   still emits last; a header without it emits all `let`s and `Template`).
   `template-header` still returns a nil codegen stage because its
   `@layout` node throws `notYetSupported`, so no golden moves. Green alone.
6. **`@layout` wrapper.** The wrapper in `emit()`; `.layout` skipped in
   the walk; delete the `.layout` throw and `Construct.layout` + its
   message; drop the `.layout` row from `CodegenUnsupportedTests`. Unit
   tests: text before and after `@layout` is one `raw` inside the closure;
   empty body; `warnings()` (step 8) is not needed for these. `template-
   header` still returns nil because its `@children` node throws. Green
   alone.
7. **`@children` + `template-header` — one bundled unit.** Emission, the
   `context.isElementText` check, `undeclaredChildren`, no context
   mutation; delete the `.children` throw and `Construct.children` + its
   message; shrink `CodegenUnsupportedTests` to the component row and
   retarget `errorsAreDiagnostics` to `.component`; narrow the
   `GoldenStage` catch comment to #7. **In the same step**: add
   `, children: Slot` to `template-header/input.html` and run
   `CUMULUS_UPDATE_GOLDENS=1 swift test` for that fixture only, reading the
   regenerated `expected.tokens`/`expected.ast` and the new `expected.swift`
   by hand. Why it cannot be split: the moment `@children` compiles,
   `template-header` (which pins tokens and ast, and today gets a nil
   codegen stage from `notYetSupported`) throws `undeclaredChildren` with no
   `expected.diagnostics` — a red golden test — and once its input is fixed
   it produces Swift with no `expected.swift`, which is also red. Codegen
   and fixture must land together; intermediate WIP commits inside the
   step are fine, `bin/check` is required green only at its end. Unit tests
   per Test Strategy, including the "still judged from the same state
   afterwards" case and the text-element refusals.
8. **`warnings()`.** Pure walk; unit suite. Green alone.
9. **Remaining fixtures.** Delete `layout-basic/PENDING`; add
   `layout-children-twice` and the three `diagnostic-*` inputs.
   `CUMULUS_UPDATE_GOLDENS=1 swift test`, then read every new `expected.*`
   by hand against the shapes in Test Strategy. Delete the stray
   `expected.tokens`/`expected.ast` update mode writes beside each new
   `expected.diagnostics` (README trap). Then the mechanical check:
   `git status --porcelain Tests/CumulusTemplatesTests/Goldens` must list
   only `layout-basic/*`, `template-header/*` (from step 7), the four new
   directories and `README.md`. Any other path is a regression — stop and
   find out why before continuing.
10. **Compiled corpus.** Copy the four `expected.swift` files, add the
    `Layouts` glue to `Models.swift`, bump `expectedMirroredCount`, extend
    `goldenURL(for:)`, add the render tests. Read the build log: the copies
    must build warning-free (the `#fileID` note in Risks).
11. **Docs and PR.** README, SKILL bullet, `///` on every new public
    symbol with its Rails analogue, `TemplateCodegen`'s header paragraph.
    `/preflight`. Stage the files in Files to Touch explicitly — never
    `git add -A` or `commit -a`. PR body names M0, quotes the decision-6
    naming gap (deferred to #7) and the `#7` hand-off (children last),
    recommends the ADR 0004 extends-record from ADR Coverage, and lists the
    two goldens that moved and why.

### Amendment 2 — delta on top of 2200c13

Steps 1–11 are done and are not replayed. Each step below is green under
`bin/check` on its own; none is bundled, because nothing in the existing
corpus uses a `layout` prop, a `@children` inside a loop, or a warning
fixture (verified by grep at 2200c13), so each change lands additively.
After **every** step run `git status --porcelain
Tests/CumulusTemplatesTests/Goldens` and confirm it lists only the paths
that step names — a moved `expected.*` anywhere else is a regression, not
a refresh.

12. **Loop-body hazard (Blocking 1).** Generalise `firstInterpolation`
    (both overloads) into one walker returning the first `.interpolation`
    or `.children` in source order; in the non-neutral `.for`/`.while`
    branch throw `interpolationInAmbiguousContext` or
    `childrenOutsideContent` accordingly, else `.unknown`. Fix the three
    doc claims (TemplateCodegen header, `CodegenError` `///`,
    `Goldens/README.md` Slots paragraph) and the SKILL bullet. Add the
    `CodegenChildrenTests` cases in Test Strategy. No golden moves
    (`git status` on `Goldens/` shows only `README.md`). Green alone.
13. **Reserve `layout` (Should fix 1).** `TemplateProp.reservedLabels`
    guard; `ParseError.reservedPropName` message switched on `label`;
    `TemplatePropTests.layoutIsReservedForTheLayoutValue`; the
    `ParserTests` message assertion; new
    `diagnostic-reserved-layout-name` fixture — write `input.html`, run
    `CUMULUS_UPDATE_GOLDENS=1 swift test`, read `expected.diagnostics`
    (expect `error: 1:11: 'layout' is a reserved prop name — …`), and
    delete the stray `expected.tokens` update mode also writes (README
    trap; this fixture is rejected by the *parser*, so the lexer's tokens
    are the only stray — `diagnostic-*` fixtures hold
    `expected.diagnostics` alone). Confirm
    `diagnostic-reserved-children-name/expected.diagnostics` is
    byte-identical. Green alone.
14. **Harness warning invariant (Should fix 2).** `GoldenCompiler
    .warnings`, `Output.warnings`, the `check` failure, the
    `unexpected-warning` self-test fixture (produce its `expected.tokens`
    the way `updateModeBlessesOutput` does — a scratch
    `GoldenRunner.update` on a copy, or by hand from the `passing` fixture's
    format — keep only `expected.tokens`, matching `passing`), the
    `GoldenHarnessTests.unexpectedWarning` case, the harness README row,
    and the Goldens README sentence. Run the full suite **without** update
    mode: every corpus fixture must stay green under the invariant. Green
    alone.
15. **`layout-nested` + compiled corpus (Should fix 3).** Write the three
    inputs from Decision 8; `CUMULUS_UPDATE_GOLDENS=1 swift test`; read all
    nine `expected.*` by hand (shapes in Test Strategy); `git status` on
    `Goldens/` shows only `layout-nested/*` and `README.md`. Then, in the
    same step because the parity count pins them together: copy the three
    `expected.swift` files, add the two `Layouts` typealiases,
    `expectedMirroredCount = 19`, the render test, the README rows. Read
    the build log for the copies (warning-free; `inner.html`/`outer.html`
    are unique `#fileID`s). Green alone.
16. **Docs and PR.** README nit 3; SKILL bullet (done in 12/13, re-read);
    `///` on the changed `ParseError` case; `/preflight`. Stage the paths
    in "Amendment 2 — files the delta touches" explicitly — never `git add
    -A` (the `.claude/agent-memory/**` and `docs/reviews/**` working-tree
    changes are not this PR's). PR body: add a "Review round 1" section
    listing the four fixes, the nits not taken and why, the follow-up
    issue to file (`buffer`/`context`/`render`/`self` reservation), the
    #8 hand-off (`CodegenWarning`, `TemplateCodegen.warnings()`,
    `GoldenRunner.Output.warnings`), and the extends-record recommendation
    as retitled in ADR Coverage.

## Test Strategy

**`Tests/CumulusViewTests/SlotTests.swift` — `@Suite("Slot")` (done on the
branch; Amendment 1 records what it asserts):**
- `emptyRendersNothing`: a seeded buffer is unchanged after
  `Slot.empty.render(into:context:)`.
- `appendsIntoTheCallersBuffer`: seed `<main>`, render a slot that writes
  `raw("<b>")` + `text("a & b")`, assert `<main><b>a &amp; b` — the slot
  wrote into the same buffer (no intermediate string, no reset). (The
  original plan wrote `<main>a &amp; b`, dropping the `raw` it asked for;
  the built assertion is the correct one.)
- `layoutConformanceDefaultsChildren`: a hand-written
  `struct Page: Layout { let title: String; var children: Slot = .empty; … }`
  built as `Page(title: "t")` renders with an empty slot; assigning
  `children` afterwards and re-rendering shows the body.
- `valuesCrossAConcurrencyBoundary`: mirror `TemplateTests`' Task test
  with a `Slot` captured in the task.

**`Tests/CumulusTemplatesTests/CodegenTests.swift`:**
- `@Suite("Codegen layouts")`: `var layout = <expr>` under a pragma at the
  `@layout` node's line, then `layout.children = Slot { buffer, context in`,
  body at indent 3, `}`, `layout.render(into: &buffer, context: context)`;
  text on both sides of `@layout` (and of a header before it) is one
  `raw` inside the closure; no body → `Slot { buffer, context in` + `}`
  with nothing between; a template without `@layout` emits exactly what it
  emits today (assert equality with a pre-change string for
  `codegen-props`'s AST, or simply rely on the untouched corpus).
- `@Suite("Codegen children")` *(corrected by Amendment 1)*: emits exactly
  `children.render(into: &buffer, context: context)` under a pragma pair
  (assert the literal line); twice → two statements; inside `@if` → at
  indent 3; undeclared with `nil` header and with a header lacking
  `children` → `undeclaredChildren` at the node's position. Refusals, each
  `childrenOutsideContent` at the `@children` node's position, as one
  parameterised case over the text that precedes the node: `<a title="`
  (quoted value — the case the original rule got wrong), `<a title=x`
  (unquoted value), `<a href=` (value start), `<div ` (tag), `<`
  (element name), `<!-- ` (comment), `<!DOCTYPE ` (bogus comment),
  `<script>` (script), `<script><!-- x --></script><p>` (poisoned script),
  **`<title>`, `<textarea>`, `<style>`, `<noscript>`** (text-element fork —
  these replace the original plan's `<title>`/`<noscript>` positives),
  `<title>x</tit` (closer in progress). Then the path-set refusals built
  from AST nodes, not text: after `@if x { <a title=" }` with no `@else`
  (paths disagree; verdict would have been `.plain`), after
  `@if x { <a> }@else{ <a title=" }`, and after a non-neutral loop
  (`@for i in xs { <b title=" }` then `@children`). Acceptances: `<p>`,
  `<!-- x -->`, `<!-->`, `<script>x</script>`,
  `<svg><title>x</title></svg>`, after `@if x { <p>a</p> }` (arms agree),
  and after `@for i in xs { <li>x</li> }` (neutral loop). Finally
  `<p>@children<a href={ x }>` still quotes `x` (state carried across the
  node), and `<a title="@if x { @children }">` is refused inside the arm
  (the arm is scanned from the quoted state).
- `@Suite("Codegen slot props")`: `var children: Slot = .empty` and
  `: Layout`; hoisted last when declared first; each prop keeps its own
  pragma line.
- `@Suite("Codegen warnings")`: declared + unused → one
  `.unusedChildren` at the prop's position; used at top level, inside an
  `@else` arm, or inside a `@switch` case → none; used twice → none; not
  declared → none (even with `@children` present, which is the error's
  job).
- `CodegenUnsupportedTests`: the parameterised case keeps only the
  component row; `refusesNestedComponent` stays.

**`Tests/CumulusTemplatesTests/MarkupContextTests.swift` — in the existing
`@Suite("Markup context")` *(Amendment 1)*:**
- `isElementText(text:expected:)`, parameterised in the `scans`/`verdicts`
  style over `(String, Bool)`: `true` for `""`, `<p>hello`, `<a>`,
  `<br/>`, `<!-- x -->`, `<!-->`, `<!DOCTYPE html>`,
  `<script>x</script>`, `<style>.a{}</style>`,
  `<svg><title>x</title></svg>`, `<svg><![CDATA[ x ]]>`; `false` for
  `<a href="`, `<a href=`, `<a href=x`, `<a `, `<`, `</`, `<!-- `, `<!`,
  `<script>`, `<script><!-- x --></script><p>`, **`<title>`, `<textarea>`,
  `<style>`, `<noscript>`, `<plaintext>`, `<title>x</tit`**. The
  text-element rows are the ones that separate this predicate from
  `verdict == .plain`; say so in a comment.
- `isElementTextIsFalseWhenAnyPathDisagrees`: `MarkupContext().union(quoted)`
  where `quoted` scanned `<a title="` — the `@if`-without-`@else` shape:
  assert `state == .ambiguous`, `verdict == .plain`, `isElementText ==
  false`, in that order, so the test documents why neither existing
  surface was usable.
- `isElementTextIsFalseOnTheUnknownPath`: `MarkupContext.unknown` and
  `MarkupContext.unknown.union(MarkupContext())` are both `false`.
- `isElementTextReturnsOnReconvergence`: `Self.disagreeing` is `false`;
  after `scan("y\">")` it is `true`.

**Goldens (`Tests/CumulusTemplatesTests/Goldens/`):**
- `layout-basic` (inputs unchanged, `PENDING` deleted): `expected.swift`
  is `struct LayoutBasic: Template` with `let post: Post` and the
  decision-1 wrapper; `layout.expected.swift` is `struct
  LayoutBasicLayout: Layout` with `let title: String`, `var children:
  Slot = .empty`, `buffer.text(title)` inside `<title>` (the #5 fork
  agrees on plain — `codegen-coalesced-text` already pins this) and the
  `children.render` line inside `<main class="site-main">`.
- `template-header` (input amended): `struct TemplateHeader: Layout`,
  three props with `children` last, the wrapper, and `children.render`
  inside the closure. The `expected.tokens`/`expected.ast` diff is
  exactly: line 1's header payload grows by `, children: Slot`; one new
  `prop children: Slot` AST line; the column of line 1's trailing text
  token moves. Justify each hunk in the PR (the `/golden` rule).
- `layout-children-twice` — **new** input:
  ```html
  <!-- props: title, children — the slot renders once per occurrence -->
  @template(title: String, children: Slot)
  <header>@children</header>
  @if title.isEmpty {
    <footer>@children</footer>
  }
  ```
  pins two `children.render` statements at two indents.
- `diagnostic-reserved-children-name` — `@template(children: String)` +
  a line of markup; `expected.diagnostics` is the existing
  `ParseError.reservedPropName` text at the prop's position.
- `diagnostic-undeclared-children` — `@template(title: String)` then
  `<main>@children</main>`; pins `undeclaredChildren` at 2:7.
- `diagnostic-children-outside-content` — `@template(children: Slot)` then
  `<a title="@children">x</a>`; pins `childrenOutsideContent` at the `@`.
  One fixture pins the message text; the text-element and forked-arm
  refusals are unit-tested only (Amendment 1) — a second fixture would pin
  the same message at a different column and nothing else.
- `GoldenHarnessFixtures/companion` — `input.html` + `expected.tokens`
  and `part.html` + `part.expected.tokens`; `GoldenHarnessTests` asserts
  `GoldenFixture.discover` yields `companion` and `companion/part`, that
  `companion/part` checks clean, and that its `url(for: .tokens)` ends in
  `part.expected.tokens`.

**Compiled corpus (`Tests/CumulusViewTests/`):**
- Parity: the four new copies match their goldens byte for byte;
  `expectedMirroredCount` is the new total (12 + 4).
- `CompiledGoldenRenderTests`:
  - `pageRendersInsideItsLayout`: `LayoutBasic(post: Post(title:
    "Nick & <co>", subtitle: "Sub")).renderedHTML()` equals the full
    document — `<!DOCTYPE html>`, `<title>Nick &amp; &lt;co&gt;</title>`,
    `<main class="site-main">` wrapping the article with the escaped title
    and the subtitle paragraph — asserted as one string, not `contains`.
  - `layoutRendersBareWithAnEmptySlot`: `LayoutBasicLayout(title: "t")`
    (no `children:`) renders `<main class="site-main"></main>`.
  - `nestedLayoutsWrapInOrder`: `var mid = TemplateHeader(post:
    currentUser:)`; `mid.children = Slot { b, _ in b.raw("<p>x</p>") }`;
    the output has `<main class="site-main"><main class="site-main"><p>x</p></main></main>`
    inside the outer document — proves the inner layout's own `@children`
    ran inside the outer's slot.
  - `childrenRenderOncePerOccurrence`: `LayoutChildrenTwice(title: "")`
    with a counting slot renders the body in both `<header>` and
    `<footer>`; `title: "t"` renders it once.
  - `pageWithoutLayoutRendersBare`: reuse `CodegenProps` — already covered
    by `propsRender`; note it in the test doc rather than duplicating.

**Existing tests and goldens that change, and why it is not a regression:**
`template-header`'s two goldens move because its *input* changed to be
valid under ADR 0004 (decision 7). `CodegenUnsupportedTests` and
`errorsAreDiagnostics` lose the layout/children rows because those
constructs are now compiled. `expectedMirroredCount` changes because
copies were added. The `Goldens/README.md` diagnostic-fixture count
changes. `MarkupContextTests` only gains cases; no existing `scans` or
`verdicts` row changes, because the predicate is new and the scanner is
untouched. Nothing else may move; step 9's `git status` check enforces it.

### Amendment 2 additions

**`CodegenChildrenTests` (step 12)** — build bodies from `NodeKind`s with
the suite's existing `directive(_:_:_:)` helper; every refusal asserts
`childrenOutsideContent` at `Self.position`, every interpolation refusal
`interpolationInAmbiguousContext` at the same position (the suite's nodes
share one position, which is fine — what is asserted is *which* error):
- `refusedInsideANonNeutralLoopBody(keyword:)`, parameterised over `.for`
  ("x in xs") and `.while` ("more"): body `[.children, .text("<a
  title=\"")]` — the review's repro.
- `refusedInsideANonNeutralLoopBodyNestedInAnIf`: `.for` body
  `[directive(.if, "c", [.children, .text("<a title=\"")])]` — the `@if`
  without `@else` joins its entry, the union is not a subset of the loop's
  entry, and the walker recurses into the arm.
- `refusedInsideANonNeutralLoopBodyThatLeavesACommentOpen`: `.for` body
  `[.text("<p>"), .children, .text("</p><!--")]` — proves the rule is
  about the body's *exit*, not the text around the node (the node's
  lexical context is element text).
- `firstHazardInSourceOrderWins`: body `[.interpolation(swift: "x"),
  .text("<a title=\""), .children]` → `interpolationInAmbiguousContext`;
  body `[.children, .text("<a title=\""), .interpolation(swift: "x")]` →
  `childrenOutsideContent`.
- `acceptedInsideANeutralLoopBody`: `.for` body `[.text("<li>"),
  .children, .text("</li>")]` compiles and contains `children.render(`
  at the loop's indent (`\n            children.render`).
- `nestedNeutralLoopInsideANeutralLoop`: `.for` body
  `[directive(.for, "y in ys", [.text("<li>"), .children,
  .text("</li>")])]` compiles — an inner neutral loop leaves the outer
  body neutral.
Existing `refusedAfterANonNeutralLoop` and `acceptedAfterANeutralLoop`
stay as they are; the new cases are *inside* the body, which is what was
missing.

**`TemplatePropTests` (step 13)** — `layoutIsReservedForTheLayoutValue`:
`error("layout: String") == .reservedPropName(label: "layout", position:
Self.origin)`; and `layout: Slot` is refused too (the type does not
rescue it, unlike `children`). **`ParserTests`** — through the real
parser, `@template(layout: String)`'s message contains `'layout'`,
`@layout` and `rename`; the `children` message assertion at :705 is
unchanged.

**Goldens (step 13, 15):**
- `diagnostic-reserved-layout-name` — `input.html`:
  ```html
  @template(layout: String)
  <p>{ layout }</p>
  ```
  `expected.diagnostics`: `error: 1:11: 'layout' is a reserved prop name —
  the generated template uses it for the value of its @layout(…), so a
  prop of that name would be shadowed inside the body; rename the prop`
  (column 11 = the entry after `@template(`, as the `children` fixture).
- `layout-nested` — `expected.swift`: `struct LayoutNested: Template`,
  `let post: Post`, the Decision 1 wrapper around `var layout =
  Layouts.Inner(title: post.title)`, `buffer.raw("\n\n<article>")`,
  `buffer.text(post.title)`, `buffer.raw("</article>\n")`.
  `inner.expected.swift`: `struct LayoutNestedInner: Layout`, `let title`,
  `var children: Slot = .empty`, the wrapper around `Layouts.Outer(title:
  title)` with `children.render(…)` inside the closure between
  `"\n\n<section class=\"inner\">"` and `"</section>\n"`.
  `outer.expected.swift`: `struct LayoutNestedOuter: Layout`, no wrapper,
  `buffer.text(title)` inside `<title>` and `children.render(…)` inside
  `<main class="outer">`. Pragma files are `layout-nested.html`,
  `layout-nested/inner.html`, `layout-nested/outer.html`.

**Harness self-test (step 14)** — `GoldenHarnessTests.unexpectedWarning`:
`GoldenRunner.check(fixture("unexpected-warning"))` returns exactly one
failure containing `warned`, `#8` and `children: Slot`; and
`GoldenRunner.check(fixture("passing")).isEmpty` still (no warning on a
warning-free fixture — the existing `passingFixture` case covers it, note
it in the new test's doc). The corpus run itself is the integration test:
every non-pending fixture passes under the invariant.

**Compiled corpus (step 15)** — parity: 19 copies;
`CompiledGoldenRenderTests.threeFileNestedLayoutsWrapInOrder`:
`LayoutNested(post: Post(title: "Nick & <co>")).renderedHTML()` equals,
as one string, `"\n<!DOCTYPE html>\n<html><head><title>Nick &amp;
&lt;co&gt;</title></head>\n<body><main class=\"outer\">\n\n<section
class=\"inner\">\n\n<article>Nick &amp; &lt;co&gt;</article>\n</section>\n
</main></body></html>\n"` — derive the exact newlines from the three
`expected.swift` files rather than from this sketch, and assert equality,
not `contains`, so the nesting *order* (outer → inner → page) is the
thing pinned. Escaping is proved through all three layers by the `&`/`<`
in the title.

**Existing tests and goldens that change under Amendment 2, and why it is
not a regression:** `expectedMirroredCount` (copies added); the harness
README and Goldens README rows (fixtures added; nit 3 count removed); the
`template-header` README row wording. **No existing `expected.*` moves** —
`diagnostic-reserved-children-name` and
`diagnostic-children-outside-content` in particular must stay
byte-identical, which is why the messages are switched on label and left
unchanged respectively.

## Non-Goals

- **No `Layouts` namespace, no change to `TemplateTypeName.derive`, no
  `layouts/` special-casing** (decision 6). The `Models.swift` typealias is
  test glue, commented as such.
- **No named slots, no `@slot`, no `Slot?` handling, no slot-as-attribute**
  — #29 and its ADR.
- **No component codegen** and no removal of the `.component` construct or
  the harness catch — #7. Do not un-PEND `component-children`, even though
  the harness could now compile `card.html`.
- **No warning channel in the harness or a `warning:` line format**, no
  diagnostic collection, no severity type — #8. Do not make
  `CodegenWarning` conform to `TemplateDiagnostic`/`Error`.
- **No `.html` golden stage** — #10; HTML is asserted in the compiled
  corpus.
- **No whitespace trimming** of the newline after `@layout(…)` or
  `@template(…)`; verbatim stays verbatim.
- **No `public` structs or explicit inits** in generated code (#4,
  decision 3).
- **No reserved-name check for props named `buffer`, `context`, `render`
  or `self`** — *(corrected by Amendment 2: `layout` **is** reserved now,
  Decision 4b)*. The others predate this PR; the #4 plan filed them under
  #8, and this amendment files them as one follow-up issue named in the
  PR body. Do not add them to `reservedLabels` here.
- *(Amendment 2)* **No conditional reservation** — do not make `layout`
  legal in a template without `@layout`; Decision 4b says why.
- *(Amendment 2)* **No `expected.warnings` stage, no `warning:` golden
  format, no update-mode handling of warnings** — the harness invariant is
  "a golden fixture must not warn", nothing more; #8 designs the channel.
- *(Amendment 2)* **No change to `childrenOutsideContent`'s message**
  (review nit 2, not taken): shortening it moves
  `diagnostic-children-outside-content/expected.diagnostics` and
  `childrenOutsideContentNamesTheRegions`, which is not a one-line change
  in a file this amendment otherwise touches; #8/#35 own message polish.
- *(Amendment 2)* **No edit to ADR 0004** (review nit 1, not taken):
  accepted records are never edited; the "illustrative `#sourceLocation`
  block" note belongs in the extends-record ADR Coverage recommends.
- *(Amendment 2)* **Do not delete or rewrite `template-header`** to make
  `layout-nested` the only nested fixture (Decision 8).
- *(Amendment 2)* **No new `CodegenError` case for the loop-body
  refusal** — `childrenOutsideContent` is the right one (Decision 3).
- *(Amendment 2)* **No second scan-only walker or loop fixpoint** — the
  loop rule stays "not provably neutral after one pass ⇒ refuse the first
  hazard or poison"; the amendment only widens what counts as a hazard.
- **No parser or lexer changes.** The reserved-name error already lives in
  `TemplateProp.parse`; do not move it to codegen for symmetry.
- **No `TemplateAST` API growth** beyond, at most, a `layoutNode` accessor.
- **No edits to `docs/adr/0004`**; accepted records are never edited.
- **No conversion of `@children` to an interpolation-like `buffer.text`
  overload** — ADR 0004 rejected `{ children }` explicitly.

## Risks

- **The naming seam (decision 6).** The compiled corpus compiles
  `@layout(Layouts.Public(title: post.title))` only because `Models.swift`
  defines `Layouts.Public`. A reviewer may read that as the plan dodging
  the ADR. It is deliberate and stated; if the maintainer wants the
  namespace decided *in* #6, it is: `public enum Layouts {}` in CumulusView,
  `derive("layouts/x.html")` → `Layouts.X`, and the emitter writing
  `extension Layouts { struct X: Layout { … } }` — plus a golden that can
  only be pinned by a unit test, because the harness never passes a `/`.
  That is a day, not an hour, and it is app-facing API.
- **#7 depends on `children` being last** (decision 2). If #7's planner
  instead parses the callee's header, the hoist is harmless; if it does
  not know about the hoist it will emit `children:` last anyway and be
  right by accident. Say it in the PR body so it is not an accident.
- **`var layout` shadows a prop named `layout`.** *(Closed by Amendment 2,
  Decision 4b — `layout` is reserved at parse time.)* The review measured
  the actual failure: the `@layout` line itself compiles (Swift resolves
  `layout` in the initializer to `self.layout`), and the *body's*
  `buffer.text(layout)` fails with "cannot convert value of type 'Outer'"
  on the page's line. The variable is not renamed — the ADR spells
  `layout`. `buffer`/`context` remain open (#4 Risks; follow-up issue).
- *(Amendment 2)* **The loop-hazard walker must recurse exactly as
  `firstInterpolation` did.** If the generalised walker forgets the
  `ElseBranch` overload or component bodies, a `@children` in an `@else`
  arm inside a non-neutral loop slips through again. The
  `…NestedInAnIf` test covers the `@if` arm; add an `@else` arm variant if
  the implementer restructures the walker rather than generalising it.
- *(Amendment 2)* **The harness invariant runs the lexer and parser a
  fourth time per fixture.** The harness already lexes once per stage, so
  this is in kind, not a new cost; if `GoldenCompiler.produce` is ever
  refactored to compile once, fold `warnings` into that.
- *(Amendment 2)* **`Layouts.Inner`/`Layouts.Outer` widen the test glue.**
  Three aliases in `Models.swift` is still glue, but a reviewer may read
  it as the namespace decision being made by accretion. It is not: the
  comment names #7, and no `Sources/` file spells `Layouts`.
- **Companion harness change touches discovery for every directory.**
  `GoldenHarnessFixtures/*` hold only `input.html`, so nothing changes
  there; step 2 runs the whole suite before any fixture is added to prove
  it. `GoldenHarnessTests.fixture(_:)` constructs fixtures by hand and
  must keep working for primaries with the new stored properties defaulted.
- **`#fileID` uniqueness in the compiled corpus.** The companion's pragma
  file is `layout-basic/layout.html`; its last path component
  (`layout.html`) is unique in `CumulusViewTests` today. A second mirrored
  companion named `layout.html` would trip the warning the README
  describes; name future companions distinctly or accept the warning is
  #10's problem (the #4 plan deferred `#fileID` policy to #10).
- **One `childrenOutsideContent` message for every region** (Amendment 1).
  After a poisoned loop or disagreeing arms the message's "move it out of
  this attribute value, tag, …" half does not apply and only its "make
  every @if arm and loop body before it leave the markup in element
  content" half does; inside `<title>` a developer may not think of a
  title as a "text element". Acceptable for now: the position is the
  `@children`, which is where the developer looks, and #35/#8 own message
  refinement. Do not split the case to fix this.
- **`isElementText` and `state == .text` are equivalent today** — a
  reviewer may ask why the predicate exists. The answer is in Decision 3:
  `state` is documented as a reporting surface and codegen never acts on
  it; the predicate's doc and tests make "every path in `.text`" the
  contract rather than an accident of how `state` collapses. If a future
  scanner change made `state` report `.text` for a set that is not all
  `.text` (say, a summarising collapse), the predicate would still be
  right.
- **Update mode writes `expected.*` for the companion too** — including
  `layout.expected.tokens`/`.ast` — which is wanted here; but for a
  companion rejected at codegen it would also leave stray tokens/ast beside
  `layout.expected.diagnostics`. Same trap as primaries; README already
  documents it.
- **Text before `@layout` lands in the slot.** A page written
  `<!-- comment -->\n@template(…)\n@layout(…)` renders the comment inside
  the layout's `<main>`, not before `<!DOCTYPE>`. That is correct (ERB does
  the same: everything in the view is `yield`ed) but worth one sentence in
  the SKILL bullet so nobody files it as a bug.

## Complexity Assessment

**medium** — and I **disagree with `complexity:high`** for the work that
remains. The label was set on 2026-09-08 when the slot syntax was
undecided and `needs-adr`; ADR 0004 settled it and #2/#3/#4 already
shipped the tokens, nodes, top-level rules and reserved-name check. What
is left is two small runtime types, a codegen wrapper whose shape compiled
first try under strict concurrency, two error cases, a warning value, and
fixtures. The only genuinely design-bearing parts — the `@children`
markup-context rule (decision 3: one all-paths predicate over the existing
path set, deliberately state-neutral so no fork/join or loop reasoning
changes) and the harness learning to compile companions — are each under
fifty lines. Amendment 1 adds one computed property and its tests to a
file the plan had not touched; it does not change the assessment. The
naming seam is the one place a reviewer could turn this into a high, and
the plan keeps it out on purpose (deferred to #7).

*(Amendment 2)* Still **medium**. The blocking fix is a widening of an
existing walker plus one branch in a rule the codebase already has —
under thirty lines — and the other three are a `Set` guard with a
message, a harness invariant with one self-test, and a fixture with copies.
None changes an emitted-Swift shape, so every existing `expected.*` stays
byte-identical; the amendment's real cost is the six loop-body tests, which
are the tests that would have caught the hole.
