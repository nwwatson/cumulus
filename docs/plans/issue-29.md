# Issue #29: Gap: named slots — the M1 public layout needs `yield :head`

## Understanding

Implement ADR 0009 (accepted 2026-09-24, extends 0004): a template declares
a named slot as a prop typed exactly `Slot?`, renders it with `@slot(name)`,
and a page fills it with a top-level `@fill(name) { … }` block between its
`@layout(…)` and its body. The default slot (`children: Slot`, `@children`)
is untouched. `CumulusView` is untouched — `Slot` already carries
everything. The work is entirely in `CumulusTemplates` (lexer → parser →
codegen, three diagnostic enums, one warning), its golden corpus, the
compiled-corpus proof in `CumulusViewTests`, the `swiftc` type-checking
proof in `SourceLocationTests`, and the docs the ADR names.

**Branch state.** `automated/issue-29-9ee041` is at `origin/master`
(`git rev-list --left-right --count HEAD...origin/master` → `0 0` at
planning time); fetch again before starting, rebase if that changed.

**What is already done on master** (the ADR-side criteria):

| Acceptance criterion | Status |
|---|---|
| `docs/adr/NNNN-…md` accepted, settling declaration, fill, components, type | Done — `docs/adr/0009-named-slots.md`. |
| The ADR states whether 0004's forward-compatibility claim held | Done — its section "ADR 0004's forward-compatibility claim held" says it did, and that the record extends rather than supersedes 0004/0008. |
| The `SafeHTML?` no-new-syntax alternative is priced and adopted or rejected with a reason | Done — first bullet of "Rejected": works, extra `String` is cheap and *not* the reason; rejected because it makes the compiler-internal `context` part of the page's API, moves each head into a single-use file, and cannot move into the controller (no `RenderContext` there, `SafeHTML` not assemblable). |
| Implementation: compiler support + goldens | **This plan.** |
| The four M1 pages render their `<head>` content | **Not implementable here** — see below. |
| `.claude/skills/cumulus-conventions` documents the outcome | **This plan** (SKILL.md still says "Named slots do not exist yet; file a gap.", line 148). |

**"The four M1 pages render their `<head>` content."** There is no Prose
port in this repository: `prose-swift` is bootstrapped by #120 (open), and
the pages are #124 (`posts/index`, `posts/show`) and #125 (`authors/index`,
`authors/show`), both open and blocked on #123, which is blocked on this
issue. `Sources/CumulusFixtures` is the framework's own dummy app and its
README's growth rule forbids Prose-shaped content there. So this criterion
is closed by #124/#125, not here; what this issue can and must do is prove
the *shape* those pages will write: the golden `layout-named-slot-filled`
mirrors `posts/show.html.erb:3`'s `content_for(:head)` (a meta tag with an
interpolated attribute, a static JSON-LD `<script>`, a canonical `<link>`),
its companion layout mirrors `application.html.erb:24`'s `yield :head`
sitting after `<title>` and a `<meta>`, and the compiled corpus renders
both the filled and the `nil` case. The PR body says so explicitly and the
issue closes on that reading. Nothing Prose-specific is pasted into any
framework target.

**Read from the Prose source** (not the issue's summary):
`app/views/layouts/application.html.erb:24` is `<%= yield :head %>` between
`<%= csp_meta_tag %>` and the Organization `json_ld_tag`, i.e. in `<head>`
element content after a closed `<title>`. The four fills are
`posts/index.html.erb:3–9`, `posts/show.html.erb:3–7`,
`authors/index.html.erb:3–9`, `authors/show.html.erb:3–10`; each is a
`content_for(:head) do … end` at the very top of the page, before any
markup, with an ERB comment (`<%# … %>`) or blank line after it — which is
exactly the placement ADR 0009 makes mandatory (top level, after `@layout`,
before the body; whitespace and comments between fills allowed). Two of them
compute a local (`<% description = … %>`) inside the block: that ports to a
Swift expression inside the fill body, no new construct. `top_bar_actions`
(M2, `admin/posts/edit.html.erb:4` inside `if @post.persisted?`) is the
"conditional content goes inside the fill" edge the ADR already decided.

**Verified through the real compiler and swiftc before planning** (the
scratch probe recipe is in § Risks):

- `@children` placed inside `<head>` after `<title>{ title }</title>` and a
  `<meta …>` is accepted by `cumulus-template-compiler` today (both
  `<title>` fork paths rejoin element text after the closer), so
  `@slot(head)` in the same position is accepted under the same rule.
- A head fragment `<meta name="description" content={ post.title }>`,
  `<script type="application/ld+json">\{"@type":"Article"\}</script>`,
  `<link rel="canonical" href={ post.title }>` compiles today (unquoted
  values gain quotes; the static script is legal).
- The generated shape `var head: Slot? = nil` before `var children: Slot =
  .empty` gives a memberwise init `Page(title:head:children:)` with both
  defaulted: `Page(title: t)`, `Page(title: t, head: head)` (forwarding) and
  `Page(title: t, head: nil, children: .empty)` all type-check on Swift 6.4
  and 6.2.4.
- `layout.sidebar = Slot { … }` against a layout with no `sidebar` is
  `error: value of type 'Card' has no member 'sidebar'` at the `@fill`
  line's pragma on 6.4 and 6.2.4. Filling a `let title: String` is
  `cannot assign to property: 'title' is a 'let' constant` (plus `cannot
  assign value of type 'Slot' to type 'String'`); filling a `var
  title: String` is the type-mismatch line alone.
- **ADR 0009's `@slot` spelling has a defect.** `self.head?.render(…)`
  inside `@if let head { … }` type-checks but emits `warning: value 'head'
  was defined but never used; consider replacing with boolean test` on both
  toolchains, and without `self.` it is `error: cannot use optional
  chaining on non-optional value of type 'Slot'`. Under the root
  package's `treatAllWarnings(as: .error)` the compiled-corpus copy of a
  layout written the way the ADR and #123 write it would fail the build,
  and every app layout wrapping a slot would warn. The spelling
  `(head as Slot?)?.render(into: &buffer, context: context)` compiles
  warning-free with `-warnings-as-errors` in all three shapes — bare,
  inside `@if let head`, inside a `Slot { … }` closure — on 6.4 and
  6.2.4, reading the unwrapped local when one shadows the property (and so
  *using* it) and the stored `Slot?` otherwise; a non-`Slot` shadow
  (`@for head in heads`) is a hard error at the template line (`'Int' is
  not convertible to 'Slot?'`, both toolchains). The plan emits that
  spelling; § ADR Coverage records the deviation and the record that
  transcribes it.

## Milestone

**M1** (docs/PRD.md §5 — "layouts/components for public pages"). The
Prose need is the one ADR 0004 named and ADR 0009 restates:
`layouts/application.html.erb:24` `<%= yield :head %>` and its four fills
in `posts/index`, `posts/show`, `authors/index`, `authors/show`. #123
(`Layouts.Public`) is blocked on this issue; #124 and #125 depend on #123.
Ledger: `docs/issues/m1/README.md` line 92 — `- [ ] #29 — Gap: named slots
(`yield :head`) — via `/design-api`` — is the box to tick.

## ADR Coverage

**Covered by ADR 0009** (accepted, extends 0004; also consistent with 0008,
whose `@children` placement rule and reserved names it reuses). The new
app-developer surface — `name: Slot?`, `@slot(name)`, `@fill(name) { … }`,
the placement rule, the component decision, the type choice — is all in
0009. No `/design-api` is needed.

Both criteria the caller asked about are met by the record as written: it
has a section headed "ADR 0004's forward-compatibility claim held" stating
the claim held and that it extends, not supersedes, 0004; and its
"Rejected" section prices `head: SafeHTML?` honestly (works; the string is
cheap; rejected for three stated reasons).

**Where the ADR is incomplete or wrong for implementation** — reported, not
redesigned:

1. **`@slot` emission spelling (wrong).** The record says `@slot(name)`
   emits `self.name?.render(into:context:)` and that `@if let head { …
   @slot(head) … }` compiles because `self.` reads the stored property.
   It compiles with an unused-binding warning (probed on Swift 6.4 and
   6.2.4, § Understanding), which is a build failure in this package and
   noise in every app. The plan emits `(name as Slot?)?.render(into:
   &buffer, context: context)` instead; semantics are identical (the
   local is the unwrapped stored value). No syntax, type or signature
   changes, so this is the "extends record, no `/design-api`" form the
   repo uses for corrections to accepted records: step 10 transcribes
   `docs/adr/0014-slot-emission-reads-the-shadowing-local.md` with the
   paragraph given there. If the orchestrator would rather not add a
   record, the emission must still change; the PR body then carries the
   paragraph and a follow-up chore files the record.
2. **The error list omits the refusals a real compiler needs (incomplete,
   not a design change).** 0009 lists `plainSlotProp`, `undeclaredSlot`,
   `childrenNamedInSlot`, `fillWithoutLayout`, `fillOutOfPlace`,
   `duplicateFill`, `fillInComponentBody` and one warning. Implementing
   "`@slot` follows `@children`'s placement rule exactly … same refusals"
   with a *truthful* message (a message saying `'@children' renders
   markup` under a `@slot(head)` is specific-but-false) needs its own
   case, `slotOutsideContent(name:)`. A `@slot(head.x)` / `@fill(a b)` /
   `@slot()` needs a spelling refusal, `malformedSlotName`, so the
   template compiler does not emit `(head.x as Slot?)?.render` for Swift
   to garble. `@fill(head)` with no `{`, and `@fill(head) {` never
   closed, are lexer block-shape faults mirroring `directiveMissingBlock`
   and `unclosedBlock`, which carry a `DirectiveKeyword` and cannot name a
   fill: `fillMissingBlock(name:)` and `unclosedFill(name:)`. All four are
   compiler refusals of ill-formed spelling — the class repeatedly ruled
   "no ADR" at plan gates — and each gets its `diagnostic-*` fixture per
   the Goldens README rule.
3. **The pragma sketch is illustrative.** 0009's generated-Swift example
   puts `#sourceLocation` *inside* the fill closure. For swiftc's `has no
   member 'sidebar'` to land on the `@fill` line (the ADR's stated
   intent, "reported at the `@fill` line through its `#sourceLocation`"),
   the pragma must precede the `layout.name = Slot { buffer, context in`
   statement — the shape a component call with a body already uses. The
   golden pins that; the ADR's prose intent is met.
4. **The four-pages criterion** is not implementable in this repo
   (§ Understanding); it belongs to #124/#125.

## Files to Touch

Compiler (`Sources/CumulusTemplates/`):

- `TemplateProp.swift` — `parse`: after the `children` and reserved-label
  guards, refuse a plain `Slot` type on any other label
  (`ParseError.plainSlotProp`); make `isIdentifier` `static` (internal) so
  the parser reuses it for slot names; update the doc comment.
- `ParseError.swift` — add `plainSlotProp(label:position:)`,
  `malformedSlotName(construct:source:position:)`,
  `unclosedFill(name:position:)` (hand-built-stream defence, unreachable
  from `Lexer`); positions and messages.
- `Token.swift` — add `TokenKind.slot(RawSwift)` and `.fill(RawSwift)`
  (the raw name plus where it starts, like `templateHeader`/`layout`).
- `LexError.swift` — add `HeaderConstruct.slot` / `.fill` (so
  `unterminatedArgumentList` covers `@slot(` and `@fill(`), and the cases
  `fillMissingBlock(name:position:)`, `unclosedFill(name:position:)`.
- `Lexer.swift` — `knownWords` gains `slot`, `fill`; `scanAtConstruct`
  gains both arms (a `(` makes it a construct, as for `@template`);
  `openBlocks` element becomes a private `BlockOpener` enum (`directive`
  or `fill(name)`) so `}` closes a fill and EOF reports `unclosedFill`.
- `TemplateNode.swift` — add `NodeKind.slot(name:)` and
  `.fill(name:children:)` with doc comments naming the Rails analogue
  (`yield :head` / `content_for :head do … end`).
- `Parser.swift` — `.slot`/`.fill` token arms (validate the name, build the
  node, parse a fill body with a new `Context.fill(name:position:)`,
  `depth += 1` so a header/layout inside a fill is refused as
  not-top-level); `rejectInsideSwitch` for both; `.slot` is content for
  `strayElseError`; update the `unclosedComponent` "unreachable" comment
  (a component still open at a fill's `}` now reaches it).
- `CodegenError.swift` — add `undeclaredSlot(name:position:)`,
  `childrenNamedInSlot(construct:position:)`, `slotOutsideContent(name:position:)`,
  `fillWithoutLayout(name:position:)`, `fillOutOfPlace(name:position:)`,
  `duplicateFill(name:firstPosition:position:)`,
  `fillInComponentBody(name:component:position:)`; a small public
  `SlotConstruct` enum (`slot`, `fill`) shared with `ParseError`.
- `CodegenWarning.swift` — add `unusedSlot(name:position:)`.
- `TemplateCodegen.swift` — `Slot?` props emitted as `var … = nil` in
  declaration order (children still hoisted last); `@slot` emission and
  its three refusals; fill emission in the `@layout` preamble; a
  `fillDiagnostics()` validator (placement truth table below);
  `containsChildren`/`firstHazard`/`warnings()` extended; doc comment
  section "Layouts and slots" extended.

Tests (`Tests/CumulusTemplatesTests/`):

- `TemplatePropTests.swift` — `plainSlotProp`, `Slot?` parses optional,
  `layout: Slot` still `reservedPropName`.
- `LexerTests.swift` — `unpinningPayloadPosition` gains `.slot`/`.fill`;
  table rows and error cases for the new tokens; `LexerFullSyntaxTests`
  pins for `layout-named-slot-filled/{input,layouts/page}.html`.
- `ParserTests.swift` — `NodeKind.structure` gains `.slot`/`.fill`; tree
  cases; error cases; `ParserFullSyntaxTests` pins for the same two files.
- `CodegenTests.swift` — new `@Suite("Codegen named slots")
  struct CodegenNamedSlotTests` (codegen suites share this file).
- `SourceLocationTests.swift` — `models` gains a `Page` layout with
  `var head: Slot? = nil`; four swiftc-gated tests (two negative, two
  positive, one asserting no `warning:`).
- `GoldenHarness/GoldenStage.swift` — `describe` for the two token kinds
  and two node kinds.
- `Goldens/` — 14 new fixtures (listed in § Order of Operations step 6);
  `diagnostic-slot-passed-as-attribute/input.html` header `body: Slot` →
  `body: Slot?`; `README.md` table rows, Slots section, unreachable list.
- `Tests/CumulusViewTests/CompiledGoldens/` — three verbatim copies
  (`layout-named-slot-filled.swift`,
  `layout-named-slot-filled.layouts.page.swift`,
  `layout-named-slot-nil.swift`); `CompiledGoldenTests.swift`
  `expectedMirroredCount` 25 → 28 and two render tests.

Docs:

- `docs/adr/0014-slot-emission-reads-the-shadowing-local.md` — new
  extends-record (step 10, verbatim paragraph).
- `.claude/skills/cumulus-conventions/SKILL.md` — named-slot example,
  rules bullet replacing line 148's "Named slots do not exist yet".
- `docs/issues/m1/README.md` — tick line 92.

Not touched: `Sources/CumulusView/*` (ADR 0009: unchanged),
`Sources/cumulus-template-compiler`, `Plugins/`, `Sources/CumulusFixtures`,
`Sources/cumulus/AppTemplate`, `MarkupContext.swift`, `Diagnostic.swift`,
`DirectiveKeyword.swift`, every accepted ADR, `GoldenHarnessFixtures/`
(none holds `@slot`/`@fill` or a `Slot`-typed non-`children` prop —
grep-verified).

## Order of Operations

Each step builds and its tests pass before the next. Run
`swift test --filter CumulusTemplatesTests` after steps 1–5 (the golden
suite will fail on the un-blessed new fixtures only after step 6 creates
them; create them in step 6, not earlier).

**0. Sync.** `git fetch origin`; rebase onto `origin/master` if behind.

**1. Header rule — `TemplateProp` + `ParseError.plainSlotProp`.**
In `TemplateProp.parse`, after the existing `children` guard and the
`reservedLabels` guard (order matters: `layout: Slot` must stay
`reservedPropName`, pinned by `TemplatePropTests.layoutIsReservedForTheLayoutValue`),
add `guard type != "Slot" else { throw .plainSlotProp(label:position:) }`.
Text-exact, like the `children` rule: `CumulusView.Slot` or `Optional<Slot>`
are not recognised either way and fall through as ordinary props (decided
edge; a template writing them gets no named-slot behaviour and `@slot(x)`
on them is `undeclaredSlot`). Message:
`Prop 'head' is typed 'Slot' — a named slot is optional, write head: Slot?; only 'children' is a plain Slot (ADR 0009)`.
Make `isIdentifier(_:)` `static func` (drop `private`).

**2. Lexer.** `knownWords` adds `"slot"`, `"fill"`. In `scanAtConstruct`:

- `"slot"`, `"fill"`: as `template`/`layout` — only a following `(` makes
  it a construct, else advance one character (prose). Flush text, skip
  `@word(`, skip whitespace, record the payload position, `scanBalanced(until:
  ")")` or throw `unterminatedArgumentList(construct: .slot/.fill, position:
  at)`, advance past `)`, `RawSwift(source: trim(arguments), position:
  payload)`. For `slot`: `emit(.slot(raw), at: at)`. For `fill`:
  `emit(.fill(raw), at: at)`, `skipWhitespace()`, then require `{` —
  else `throw LexError.fillMissingBlock(name: raw.source, position: at)`
  — record the brace position, advance, `emit(.blockOpen, at: brace)`,
  push `.fill(name)` onto `openBlocks`.
- `openBlocks: [(opener: BlockOpener, position:)]` with
  `private enum BlockOpener { case directive(DirectiveKeyword); case fill(name: String) }`;
  the EOF check throws `unclosedBlock(keyword:)` or `unclosedFill(name:)`
  by case. `closeBlock` is unchanged (pops whichever is open).
- `HeaderConstruct` gains `case slot`, `case fill` (`syntax` already
  renders `@slot(…)`). Rename is a non-goal.
- Messages: `fillMissingBlock`: `'@fill(head)' is missing its '{' block`;
  `unclosedFill`: `Unclosed '@fill(head)' block — expected '}'`.

Tests: `LexerTests.cases` rows — `<head>@slot(head)</head>`;
`@fill(head) {\n<meta>\n}` (fill, blockOpen, text, blockClose);
`@fill(head)\n{` (whitespace before the brace tolerated); `@slot head` and
`email @fill` stay text; a `}` inside a fill body closes the fill, not an
enclosing `@if`. Error cases: `@slot(head` → `unterminatedArgumentList(.slot)`,
`@fill(head)<p>` → `fillMissingBlock`, `@fill(head) {` at EOF →
`unclosedFill`. Extend `unpinningPayloadPosition` for both kinds.

**3. Parser.** `NodeKind.slot(name: String)` and
`NodeKind.fill(name: String, children: [TemplateNode])`. Token arms in
`parseNodes`:

- `.slot(raw)`: `rejectInsideSwitch`; advance; `guard
  TemplateProp.isIdentifier(raw.source) else throw
  .malformedSlotName(construct: .slot, source: raw.source, position:
  raw.position)`; append `.slot(name:)` at the token's position.
- `.fill(raw)`: `rejectInsideSwitch`; same name check with `.fill`;
  advance; parse the body with a `Context.fill(name:position:)` — generalise
  `blockBody` to take the `Context` it opens (the `.block`/`.switchBody`
  callers pass what they pass today; a fill pushes nothing onto
  `openBlocks`, whose element is a `DirectiveKeyword`) and throws
  `ParseError.unclosedFill(name:position:)` where the directive path throws
  `unclosedDirectiveBlock`; `depth += 1` around the body. `.blockClose` in
  `.fill` context returns the nodes like `.block`. The `Context`'s
  end-of-stream arm throws `unclosedFill`.
- `strayElseError`: add `.slot` to the content arm (`case .text,
  .interpolation, .component, .children, .slot`); `.fill` falls to
  `default` → `danglingElse`, which is true (a fill is not an `@if`).
- The `unclosedComponent` fall-through in the `.componentChildren` /
  `.blockClose` arm is now reachable (`@fill(head) { <Card> }`); update
  its comment — the message "Unclosed <Card> — expected '</Card>'" is true
  there.
- `malformedSlotName` message: `Malformed '@slot(head.x)' — write
  '@slot(name)' with one identifier naming a Slot? prop` (and `@fill(…)`
  for the fill construct — the `SlotConstruct` payload picks the word).
  `ParseError.unclosedFill`: `Unclosed '@fill(head)' block — expected
  '}'`; unreachable from `Lexer`, unit-tested only, added to the Goldens
  README's unreachable list beside `unclosedDirectiveBlock`.

Tests (`ParserTests`): `NodeKind.structure` gains `.slot` (returns self)
and `.fill(name, children.map(\.structure))`; tree rows: a slot inside an
element, a fill with a directive inside it, two fills; error rows:
`@slot(head.x)`, `@slot()`, `@fill(a b) {}`, `@template(…)` inside a fill
→ `headerNotAtTopLevel`, `@layout(…)` inside a fill → `layoutNotAtTopLevel`,
a fill directly inside `@switch` → `contentOutsideSwitchCase`, `@fill(x) {}
@else {}` → `danglingElse`; hand-built stream with `.fill` and no
`blockOpen` → `unclosedFill`.

**4. Harness `describe`.** `GoldenStage.describe(_ kind: TokenKind)`:
`slot          \(raw.position) \(String(reflecting: raw.source))` and
`fill          …` (same shape as `template`/`layout`). AST: `slot` with the
name as payload; `fill` with the name, children at `depth + 1`. Run
`swift test --filter CumulusTemplatesTests.GoldenTests` — every existing
fixture must still pass byte-for-byte (nothing in the corpus lexes
differently: grep-verified no `@slot`/`@fill` text).

**5. Codegen.** In `TemplateCodegen`:

- *Recognition.* `private static func isNamedSlot(_ prop: TemplateProp) ->
  Bool { prop.type == "Slot?" }` (children can never be `Slot?`; the parser
  refuses it). `namedSlotLabels: Set<String>` from the header.
- *Properties* (`propertyLines`): in declaration order, `children` skipped
  (hoisted last as today), a named slot emits `    var \(label): Slot? =
  nil`, everything else `let`. Struct conformance unchanged (`Layout` iff
  children declared).
- *`@slot(name)`* in `emit(_ nodes:)`, a new `.slot(name)` arm modelled on
  `.children`: `name == "children"` → `childrenNamedInSlot(construct:
  .slot)`, `continue`; `!namedSlotLabels.contains(name)` → `undeclaredSlot`,
  `continue`; `!context.isElementText` → `slotOutsideContent`, `continue`;
  else flush, pragma, `\(indent)(\(name) as Slot?)?.render(into: &buffer,
  context: context)`, `#sourceLocation()`. No scan (as `@children`).
- *Fills.* `run()`'s layout branch, between `#sourceLocation()` after `var
  layout = …` and `layout.children = Slot {`: for each **top-level**
  `.fill(name, children)` in `ast.nodes`, in source order, skipping any
  whose name is `children` or that duplicates an earlier fill (they were
  refused; output is discarded anyway):
  ```
  #sourceLocation(file: "<file>", line: <fill line>)
          layout.<name> = Slot { buffer, context in
  #sourceLocation()
              <body walked at indent 3 from a fresh MarkupContext(); exit discarded>
          }
  ```
  In `emit(_ nodes:)`, `.fill` is `continue` everywhere (like `.header`,
  `.layout`: it does not interrupt a text run, so the newlines around
  fills coalesce into the children closure's first `raw` — the same rule
  text around `@layout` has today; the golden pins it).
- *Validator* `fillDiagnostics() -> [CodegenError]`, called once in `run()`
  and appended to `errors` before the walk (order within `errors` is by
  source position after `Diagnostic.collect`; `errors()` order is
  walk-then-validator — pin only membership in unit tests, not order).
  Truth table, one row per shape; `innermost` is the nearest enclosing
  construct:

  | shape | error |
  |---|---|
  | `@fill` anywhere, `name == "children"` | `childrenNamedInSlot(.fill)` |
  | top-level `@fill`, file has no `@layout` | `fillWithoutLayout` |
  | top-level `@fill` before the `@layout` node | `fillOutOfPlace` |
  | top-level `@fill` after body content — any top-level `.text` that is not *interstitial*, `.interpolation`, `.component`, `.directive`, `.children` or `.slot` between the `@layout` and this fill | `fillOutOfPlace` |
  | `@fill` whose innermost enclosing construct is a directive arm or loop body (any depth, including inside a component body inside that arm) | `fillOutOfPlace` |
  | `@fill` whose innermost enclosing construct is a component's children | `fillInComponentBody(name:component:)` |
  | second top-level `@fill` of a name already filled (after the rows above) | `duplicateFill(name:firstPosition:)` |

  *Interstitial* text: after removing every `<!--` … `-->` span, only
  whitespace remains (an unterminated `<!--` is not interstitial). This is
  the ADR's "whitespace and template comments may sit between fills".
  `.header` nodes between fills are ignored.
- *Hazards.* `firstHazard`: `.slot(name)` → new `Hazard.slot(name:position:)`
  → `slotOutsideContent`; `.fill` → `continue` (never emitted inline).
  `containsChildren` recurses into `.fill` children. The `emit(keyword:)`
  loop-hazard switch gains the `.slot` arm.
- *Warnings.* `warnings()` iterates header props: `children` → existing
  rule; each named slot `x` → `unusedSlot(name: x, position: prop.position)`
  unless `containsSlot(named: x)` anywhere (fills and component bodies
  included) **or** `x` occurs as a whole identifier in any Swift payload
  of the template — `@layout` expression, any `{ expr }`, any directive
  or `@else if` condition, any component attribute `.expression`. The
  scan splits a payload on non-identifier characters and compares tokens;
  it errs toward silence (a string literal containing the word suppresses
  the warning), never toward a false warning. This is the "implementing
  plan decides" the ADR delegated; it makes `Layouts.Public(title: t,
  head: head)`, `<Card header={ head } />` and `@if let head { … }` all
  count as uses. Message: `This template declares head: Slot? but never
  renders '@slot(head)' or passes it on, so a fill its caller writes is
  discarded — add @slot(head) where the content belongs, or remove the
  declaration`.
- *Messages* (one sentence, no trailing period; each names only the
  construct actually present — `name` is interpolated):
  - `undeclaredSlot`: `'@slot(head)' renders a slot this template does not declare — add head: Slot? to its @template header`
  - `childrenNamedInSlot(.slot)`: `'@slot(children)' is not how the default slot is rendered — write '@children'`
  - `childrenNamedInSlot(.fill)`: `'@fill(children)' is not how the default slot is filled — the markup below '@layout(…)' is the children`
  - `slotOutsideContent`: `childrenOutsideContent`'s text with `'@slot(head)'` in place of `'@children'`
  - `fillWithoutLayout`: `'@fill(head)' fills a slot of a layout, but this template declares no '@layout(…)' — add one above it, or remove the fill`
  - `fillOutOfPlace`: `'@fill(head)' must sit at the top level of the file, after '@layout(…)' and before the page's markup — move it up; content that depends on a condition or a loop goes inside the fill`
  - `duplicateFill`: `'@fill(head)' fills a slot already filled at 3:1 — a slot is filled once; merge the two blocks`
  - `fillInComponentBody`: `'@fill(head)' inside <Card> is not supported — pass a component's named slot as a value (head={ … }) until a Prose component needs a fill block (ADR 0009)`
- Extend the type doc comment's "Layouts and slots" section with three
  sentences: `Slot?` props, `@slot` spelling and why it reads the local,
  fills in the preamble.

Tests: `CodegenNamedSlotTests` — see § Test Strategy.

**6. Goldens.** Create the inputs, then bless with
`CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusTemplatesTests.GoldenTests`
(type-name filter; `bin/check` refuses to run with the variable set). Then
`git status --porcelain` must list exactly: the new fixture directories,
`Goldens/diagnostic-slot-passed-as-attribute/input.html` (and nothing else
in that directory — its `expected.diagnostics` must be byte-identical, since
the error is on line 2 and `children={ body }` names `body`, which counts
as a use, so no warning appears), plus source/test files. Any other moved
golden is a defect — stop and diagnose. Update mode writes only
`expected.diagnostics` for rejected fixtures and every stage for the
positive and warning ones; check no stage file appeared beside a
`diagnostic-*` fixture.

Positive fixtures (type names from the fixture path):

- `layout-named-slot-filled/input.html` (`LayoutNamedSlotFilled`) — the
  `posts/show` shape:
  ```
  @template(post: Post)
  @layout(Layouts.Page(title: post.title))
  @fill(head) {
    <meta name="description" content={ post.title }>
    <script type="application/ld+json">\{"@type":"Article","headline":"static"\}</script>
    <link rel="canonical" href={ post.title }>
  }
  <!-- a comment may sit between fills -->
  @fill(sidebar) {
    <p class="sidebar__title">{ post.title }</p>
  }
  <article>
    <h1 class="post-detail__title">{ post.title }</h1>
  </article>
  ```
- `layout-named-slot-filled/layouts/page.html` (`Layouts.Page`; a fresh
  name — two fixtures may not both hold `layouts/public.html`, and
  `layout-basic` owns that one):
  ```
  @template(title: String, head: Slot?, sidebar: Slot?, children: Slot)
  <!DOCTYPE html>
  <html>
    <head>
      <title>{ title }</title>
      <meta name="viewport" content="width=device-width,initial-scale=1">
      @slot(head)
    </head>
    <body>
      @if let sidebar {
        <aside class="layout__sidebar">@slot(sidebar)</aside>
      }
      <main class="site-main">@children</main>
    </body>
  </html>
  ```
  Pins both slot shapes the ADR names — bare in `<head>` after a closed
  `<title>`, and wrapped in `@if let` — and `var head: Slot? = nil` /
  `var sidebar: Slot? = nil` in declaration order before `children`.
- `layout-named-slot-nil/input.html` (`LayoutNamedSlotNil`) — no companion;
  names `Layouts.Page` from the fixture above, as `template-header` names
  `layout-basic`'s layout:
  ```
  @template(post: Post)
  @layout(Layouts.Page(title: post.title))
  <article>
    <h1 class="post-detail__title">{ post.title }</h1>
  </article>
  ```
  Its `expected.swift` has no `layout.head`/`layout.sidebar` line — the
  defaults carry the `nil`.

Diagnostic fixtures (each `input.html` + blessed `expected.diagnostics`):

| fixture | input | pins |
|---|---|---|
| `diagnostic-plain-slot-prop` | `@template(head: Slot)` + `<p>x</p>` | `plainSlotProp` at 1:11 |
| `diagnostic-malformed-slot-name` | `@template(head: Slot?)` + `<main>@slot(head.x)</main>` | `malformedSlotName` at the payload |
| `diagnostic-fill-missing-block` | `@layout(Layouts.Page(title: "x"))` + `@fill(head)` + `<p>x</p>` | `fillMissingBlock` at 2:1 |
| `diagnostic-unclosed-fill` | `@layout(…)` + `@fill(head) {` + `<p>x</p>` (EOF) | `LexError.unclosedFill` at 2:1 |
| `diagnostic-undeclared-slot` | `@template(title: String)` + `<main>@slot(head)</main>` | `undeclaredSlot` at 2:7 |
| `diagnostic-children-named-in-slot` | `@template(children: Slot)`, `@layout(…)`, `@fill(children) { <p>x</p> }`, `<main>@slot(children)</main>` | both `childrenNamedInSlot` shapes, collected |
| `diagnostic-slot-outside-content` | `@template(head: Slot?)` + `<a title="@slot(head)">x</a>` | `slotOutsideContent` |
| `diagnostic-fill-without-layout` | `@template(title: String)` + `@fill(head) { <p>x</p> }` + `<p>y</p>` | `fillWithoutLayout` |
| `diagnostic-fill-out-of-place` | `@template(post: Post)`, `@layout(…)`, `<article>{ post.title }</article>`, `@fill(head) { <meta name="a" content="b"> }`, `@if post.isVisible { @fill(sidebar) { <p>x</p> } }` | two `fillOutOfPlace`, collected (after body; inside an arm) |
| `diagnostic-duplicate-fill` | `@layout(…)`, `@fill(head) { <p>a</p> }`, `@fill(head) { <p>b</p> }`, `<p>x</p>` | `duplicateFill` at the second, naming the first's position |
| `diagnostic-fill-in-component-body` | `@layout(…)` + `<Card>@fill(head) { <p>x</p> }</Card>` | `fillInComponentBody(name: head, component: Card)` |
| `warning-unused-slot` | `@template(title: String, head: Slot?)` + `<h1>{ title }</h1>` | compiles; every stage + one `warning:` block at 1:26; `expected.swift` shows `var head: Slot? = nil` on a `Template` |

Header edit: `diagnostic-slot-passed-as-attribute/input.html` line 1 →
`@template(body: Slot?)` (ADR 0009, decided edge).

**7. Compiled corpus.** Copy the three positive `expected.swift` files
verbatim to `Tests/CumulusViewTests/CompiledGoldens/` as
`layout-named-slot-filled.swift`,
`layout-named-slot-filled.layouts.page.swift`, `layout-named-slot-nil.swift`
(dotted name = path; `goldenPath(for:)` maps the dots). Bump
`expectedMirroredCount` to 28. `Models.swift` needs no change (`Post.title`
is all the fills read). `swift build --target CumulusViewTests` under the
root package's warnings-as-errors is the proof that the `@if let sidebar {
@slot(sidebar) }` shape compiles clean. Add to `CompiledGoldenRenderTests`:

- `namedSlotsFilledRenderInTheirPositions`: render
  `LayoutNamedSlotFilled(post: Post(title: "A & B"))`; `#expect` the HTML
  contains `<meta name="description" content="A &amp; B">` inside
  `<head>` (before `</head>`), `<aside class="layout__sidebar"><p
  class="sidebar__title">A &amp; B</p></aside>`, and `<h1
  class="post-detail__title">A &amp; B</h1>` inside `<main>`; pin the
  full string too once observed (the corpus's other layout tests pin
  substrings — either style is fine, but the escaping assertion is
  mandatory: a fill body goes through `buffer.text`, not raw).
- `namedSlotsLeftNilRenderNothing`: render `LayoutNamedSlotNil(post: …)`;
  `!contains("<meta name=\"description\"")`, `!contains("<aside")`,
  contains the `<title>` and the article.

**8. `SourceLocationTests`** (all `.enabled(if: swiftcRuns, …)`). Add to
`models`: `struct Page: Layout { let title: String; var head: Slot? = nil;
var children: Slot = .empty; func render(…) {} }`. Tests:

- `fillingAnUndeclaredSlotIsASwiftErrorAtTheFillLine` —
  `expectTypeError(in: "@template(post: Post)\n@layout(Card(title: post.title))\n@fill(sidebar) {\n<p>x</p>\n}\n<p>y</p>", reportedAt: "posts/show.html:3:", naming: "has no member 'sidebar'")`
  (wording verified on 6.4 and 6.2.4).
- `fillingANonSlotPropIsASwiftErrorAtTheFillLine` — `@fill(title) { … }`
  against `Card` → `naming: "is a 'let' constant"` at line 3.
- `aDeclaredFillTypechecks` — `@layout(Page(title: post.title))` +
  `@fill(head) { <meta name="a" content={ post.title }> }` + body →
  `typecheck(...).status == 0`.
- `aNamedSlotRendersBareAndInsideIfLetWithoutAWarning` — a template
  declaring `head: Slot?, sidebar: Slot?` with `@slot(head)` bare and
  `@if let sidebar { <aside>@slot(sidebar)</aside> }` → `status == 0` and
  `!stderr.contains("warning:")`. This is the pin for the emission
  spelling (ADR 0014); do **not** pin the warning's label text, which is
  `[#NoUsage]` on 6.4 and `[#no-usage]` on 6.2.4.

**9. Full-syntax pins.** `LexerFullSyntaxTests` and `ParserFullSyntaxTests`
each gain two tests hand-pinning `layout-named-slot-filled/input.html` and
`layout-named-slot-filled/layouts/page.html` (token kinds via
`unpinningPayloadPosition`; trees via `structure`), titled "pinned by ADR
0009", mirroring the ADR 0004 pins beside them.

**10. Docs.**

- **ADR 0014** — `docs/adr/0014-slot-emission-reads-the-shadowing-local.md`
  (0013 is the last record; confirm with `ls docs/adr`), status line
  `accepted · <date> · extends 0009 (does not supersede it)`, body
  transcribed verbatim:

  > # 0014 — `@slot(name)` reads the name in scope, not `self.name`
  >
  > **Status:** accepted · <date> · extends 0009 (does not supersede it)
  >
  > ADR 0009 says `@slot(name)` emits `self.name?.render(into:context:)` so that `@if let head { … @slot(head) … }` compiles when the unwrapped local shadows the stored property. It compiles, but Swift 6.4 and 6.2.4 both report `value 'head' was defined but never used; consider replacing with boolean test` on the `if let`, because nothing reads the local; under this package's `treatAllWarnings(as: .error)` that fails the compiled-golden corpus, and in an app it warns on every layout that wraps a slot. Without `self.` the same shape is `cannot use optional chaining on non-optional value of type 'Slot'`.
  >
  > `@slot(name)` therefore emits `(name as Slot?)?.render(into: &buffer, context: context)`. Outside an `if let` the expression reads the stored `Slot?` unchanged; inside one it reads the unwrapped local, promoted back to `Slot?`, which is the same value and uses the binding. The `as` is an implicit optional promotion, never a cast that can fail, and no warning is reported in either position or inside a `Slot { … }` closure (probed with `-warnings-as-errors` on both toolchains, #29). A template that shadows a slot's name with a value of another type — `@for head in heads { @slot(head) }` — is a Swift error at the template line (`'Int' is not convertible to 'Slot?'`), which is the right answer for a template that has confused two things called `head`.
  >
  > Nothing else in 0009 changes: the declaration, the placement rule, the fill sequence and the memberwise defaults are as written. Pinned by `SourceLocationTests.aNamedSlotRendersBareAndInsideIfLetWithoutAWarning` and the golden `layout-named-slot-filled/layouts/page.expected.swift`.

- **Goldens README** — table rows for the three positive fixtures and
  `warning-unused-slot`; a "Named slots" paragraph in the Slots section
  listing the eleven `diagnostic-*` fixtures and what each pins; add
  `unclosedFill` (parser) to the unreachable, unit-tested-only list at
  line 68; the `expected.swift` stage description already says "a `Layout`
  when it declares `children: Slot`" — leave it.
- **SKILL.md** — after the `card.html` example (line 47) add the named-slot
  example (a layout with `head: Slot?` rendering `@slot(head)` and `@if let
  head { … }`, a page with `@layout` + `@fill(head) { … }`); replace line
  148's "Named slots do not exist yet; file a gap." with: a named slot is
  a prop typed exactly `Slot?`; render it with `@slot(name)` where
  `@children` may sit; fill it with `@fill(name) { … }` at the top level,
  after `@layout(…)` and before any markup (whitespace and `<!-- -->`
  between fills are fine); conditional content goes *inside* the fill;
  filling twice, filling `children`, `@slot(children)`, a fill with no
  `@layout`, and a fill inside a component body are compiler errors; a
  fill the layout does not declare is a Swift error at the `@fill` line;
  pass a slot on as a value (`Layouts.Public(title: t, head: head)`,
  `<Card header={ header } />`); a nested layout adds to a slot with
  `@fill(head) { @slot(head) <meta …> }`; a declared slot never rendered
  or passed on warns. Point at ADR 0009 (and 0014 for the emission).
- **M1 ledger** — tick line 92.

**11. Gate.** `swift format lint --strict --recursive Sources Tests`,
`swift build`, `swift test`, then `bin/check` (unset
`CUMULUS_UPDATE_GOLDENS` first). Generator unchanged — no
`CUMULUS_GENERATOR_BUILD=1` run. Linux: the compiled corpus and the swiftc
tests are the platform-sensitive parts; run `swift test --filter
"CumulusViewTests|SourceLocationTests"` in a `swift:6.2-noble` container
with the repo cloned onto the container filesystem (`git archive
"$(git write-tree)"` piped in from the worktree; `git config --global
--add safe.directory`), and record it in the PR body.

**12. PR body** carries: the `git status --porcelain` tripwire result from
step 6 (exactly the new fixtures and the one header edit; unchanged
`expected.diagnostics` for `diagnostic-slot-passed-as-attribute`); the
statement that "the four M1 pages render their `<head>` content" is
#124/#125's criterion and what this PR proves instead; the ADR 0014
rationale in one sentence; the Linux run; the `bin/check` result. Commit
subject imperative, body names M1.

## Test Strategy

- **Goldens (`GoldenTests`, check mode, in `swift test` and `bin/check`).**
  Fourteen new fixtures as tabled in step 6; every existing fixture
  byte-identical except `diagnostic-slot-passed-as-attribute/input.html`
  (header `body: Slot` → `body: Slot?`, its `expected.diagnostics`
  unchanged). That edit is not a regression: ADR 0009 makes a plain-`Slot`
  non-`children` prop an error, and the fixture's purpose (the
  `children=` attribute refusal) is unchanged. `GoldenHarnessTests` needs
  no change (no harness fixture is affected). `TemplateCompilerTests`'
  `arguments: GoldenFixture.all` cases pick the new fixtures up
  automatically.
- **Swift Testing, `CumulusTemplatesTests`:**
  - `TemplatePropTests`: `aPlainSlotPropIsRefused` (`head: Slot` →
    `plainSlotProp`, message names `head: Slot?`),
    `anOptionalSlotPropParses` (`head: Slot?`, `isOptional == true`),
    `layoutIsReservedForTheLayoutValue` unchanged and still passing (order
    of guards).
  - `LexerTests` rows and error cases from step 2;
    `LexerFullSyntaxTests.layoutNamedSlotFilledPage` / `…Layout`.
  - `ParserTests` rows and error cases from step 3;
    `ParserFullSyntaxTests.layoutNamedSlotFilledPage` / `…Layout`.
  - `CodegenNamedSlotTests` (new suite in `CodegenTests.swift`, helpers
    modelled on `CodegenChildrenTests`/`CodegenComponentTests`):
    `namedSlotPropsAreDefaultedVarsInDeclarationOrder` (`var head: Slot? =
    nil` between `let title` and the hoisted `children`),
    `slotEmitsTheOptionalPromotedRender` (exact
    `(head as Slot?)?.render(into: &buffer, context: context)` under the
    `@slot`'s pragma), `slotOfAnUndeclaredNameIsRefused`,
    `slotOfAnOptionalGenericSpellingIsNotANamedSlot` (`head:
    Optional<Slot>` → `undeclaredSlot`), `slotNamedChildrenIsRefused`,
    `fillNamedChildrenIsRefused`, `slotIsRefusedOutsideElementContent`
    (prefixes `<a title="`, `<!-- `, `<title>`, and after disagreeing `@if`
    arms in both orders), `slotInsideANonNeutralLoopBodyIsRefused` (the
    hazard arm), `fillsAreAssignedInSourceOrderBeforeChildren` (exact
    preamble shape, two fills), `fillBodyIsWalkedFromAFreshContext` (a
    fill body that opens a quote does not poison the page body's
    interpolation), `slotInsideAFillBodyRendersThisTemplatesSlot`
    (nested-layout forwarding), `fillWithoutLayoutIsRefused`,
    `fillBeforeLayoutIsOutOfPlace`, `fillAfterBodyContentIsOutOfPlace`,
    `fillAfterWhitespaceAndACommentIsInPlace`,
    `fillInsideADirectiveIsOutOfPlace` (`@if`, `@else`, `@for`, `@switch`
    case), `fillInsideAComponentBodyIsRefusedAsSuch`,
    `fillInsideADirectiveInsideAComponentBodyIsOutOfPlace` (innermost
    rule), `duplicateFillNamesTheFirst`, `fillsAreNotEmittedInline`
    (misplaced fills leave no `layout.` line — the output is discarded on
    error anyway, so assert via `errors()`), warnings:
    `anUnrenderedSlotWarnsAtItsDeclaration`,
    `aSlotRenderedInsideAFillDoesNotWarn`,
    `aSlotPassedOnInTheLayoutExpressionDoesNotWarn`,
    `aSlotPassedAsAnAttributeDoesNotWarn`,
    `aSlotTestedWithIfLetDoesNotWarn`.
  - `SourceLocationTests`: the four swiftc-gated tests from step 8 (skip
    cleanly without a toolchain, as the suite already does).
- **Swift Testing, `CumulusViewTests`:** `CompiledGoldenParityTests`
  (count 28; byte parity for the three copies) and the two render tests
  from step 7. The corpus building under warnings-as-errors is itself the
  proof that the `@if let` shape emits no warning.
- **No Mongo, no plugin change, no generator change** — nothing in this
  issue needs `CumulusFixturesTests` or `CumulusCLITests` to move.

## Non-Goals

- **Do not touch `Sources/CumulusView`.** No `Slot.init(_ template:)`, no
  `Slot.render(_ slot: Slot?, …)` helper, no change to `Layout`. ADR 0009:
  "`Slot` already carries everything."
- **Do not implement `@fill` inside a component body.** It is refused as
  `fillInComponentBody` with a message naming the record; the future
  `do { }` construct-assign-render codegen is not built.
- **Do not add markup-valued component attributes**
  (`<Card header={ <h2>…</h2> }>`), a `@head { }` keyword, a `SafeHTML?`
  path, or Rails-style fills anywhere in the body — all rejected in 0009.
- **Do not recognise `Optional<Slot>` or `CumulusView.Slot`** as a named
  slot; only the exact text `Slot?`, as `children` is only the exact text
  `Slot`.
- **Do not make named slots required** (`head: Slot`) — refused with
  `plainSlotProp`; no `.empty` default for named slots.
- **Do not append on duplicate fills** — `duplicateFill` is an error.
- **Do not reserve `slot` or `fill` as header labels.** They are directive
  words; `@template(slot: String)` stays legal and collides with nothing
  (the emitted `(x as Slot?)` names the type, not a prop).
- **Do not add `fill` to `DirectiveKeyword`** or generalise
  `LexError.unclosedBlock(keyword:)` / `directiveMissingBlock(keyword:)` /
  `ParseError.unclosedDirectiveBlock(keyword:)` payloads — the new
  `unclosedFill` / `fillMissingBlock` cases keep every existing pin
  intact. Do not rename `LexError.HeaderConstruct`.
- **Do not grow `Sources/CumulusFixtures`** with a named slot, and do not
  change `Sources/cumulus/AppTemplate/app/views/layouts/application.html`
  — the compiled corpus is the render proof; the growth rule forbids
  additions with a unit-level home.
- **Do not port any Prose page**, create a `prose-swift` directory, or add
  SEO components — #123/#124/#125.
- **Do not edit ADR 0004, 0008 or 0009.** The `@slot` spelling correction
  is a new extends-record (0014); if the orchestrator declines the record,
  the PR body carries the paragraph and a chore is filed — the spelling
  still changes.
- **Do not add a `TemplateAST.fills` accessor or public helpers** the
  codegen alone needs.
- **Do not add an `expected.html` stage** — the `.html` stage stays `nil`
  permanently; render proof is the compiled corpus.
- **Do not pin the swiftc unused-variable warning text** (`[#NoUsage]` vs
  `[#no-usage]` differ across toolchains); pin the absence of `warning:`.
- **Do not run update mode unfiltered** and commit whatever moves.

## Risks

- **Exhaustive switches.** Adding `TokenKind` and `NodeKind` cases breaks
  every exhaustive switch until updated: `Parser.parseNodes`,
  `Parser.strayElseError`, `TemplateCodegen.emit(_ nodes:)`,
  `containsChildren`, `firstHazard`, `GoldenStage.describe` (both),
  `ParserTests.NodeKind.structure`, `LexerTests.unpinningPayloadPosition`
  (default arm — extend deliberately or the new payload positions leak
  into hand-pins). The compiler lists them; the plan lists them so none is
  "fixed" by a `default:`.
- **The `@if let` warning.** Solved by the emission spelling; the risk is
  an implementer following the ADR's `self.` text literally and hitting a
  red corpus build. Step 5 and ADR 0014 are explicit; the
  `SourceLocationTests` pin catches a regression.
- **Whitespace around fills lands in `children`.** `.fill` does not
  interrupt a text run, so the body's first `raw` starts with the newlines
  between `@layout`, the fills and the markup (`"\n\n\n…"`). This is the
  existing rule for text around `@layout`, and ERB's `content_for` leaves
  the same blank lines; the golden pins it. Do not "fix" it by flushing at
  fills — that would change every `@layout` golden.
- **Interstitial-text rule.** The `<!-- … -->` stripping is a small scanner
  of its own; keep it to "remove balanced comment spans, then
  `allSatisfy(\.isWhitespace)`", conservative on an unterminated `<!--`.
- **Warning false negatives.** The identifier scan can be fooled into
  silence by a string literal containing the slot's name; it can never
  warn falsely. Acceptable and documented in the doc comment.
- **Two fixtures cannot both hold `layouts/page.html`** (one module). The
  `nil` fixture deliberately has no companion and names `Layouts.Page`
  from the filled fixture; if fixtures are ever reordered or renamed, both
  must move together.
- **`fillInComponentBody` vs `fillOutOfPlace` precedence** for nested
  shapes: the innermost enclosing construct decides. Pin both orders
  (`<Card>@if { @fill }</Card>` → out of place; `@if { <Card>@fill</Card> }`
  → component body) so a later refactor cannot flip them silently.
- **Update-mode discipline.** `CUMULUS_UPDATE_GOLDENS` left set makes
  `bin/check` refuse to run; `--filter` must be the type name
  `CumulusTemplatesTests.GoldenTests` (a display-name filter matches
  nothing and exits 0). A stage file appearing beside a `diagnostic-*`
  fixture means the fixture stopped erroring — a defect, not a bless.
- **Probe recipe** (for re-verification): a scratch dir with a stub
  `CumulusView.swift` (the `stubRuntime` string from
  `SourceLocationTests`) built with `swiftc -emit-module -module-name
  CumulusView -parse-as-library -emit-module-path CumulusView.swiftmodule`,
  then `swiftc -typecheck -warnings-as-errors -I . <probe>.swift`; in the
  container, `docker run --rm -v "$PWD":/p -w /p swift:6.2-noble` with the
  module built into `/tmp` (the bind mount is fine for a single-file
  typecheck; only the repo test runs need a native-filesystem clone). The
  real-compiler placement probe was `swift build --product
  cumulus-template-compiler` then `$(swift build --show-bin-path)/cumulus-template-compiler
  <in.html> <out.swift> <view-path>`.

## Complexity Assessment

**high** — `complexity:high` is correct, on breadth rather than depth:
the change touches every compiler stage (lexer, parser, codegen), three
diagnostic enums and the warning enum, the harness's describers, fourteen
new golden fixtures plus one header edit, three compiled-corpus copies with
render tests, four swiftc-gated type-checking tests, hand-pins in two
full-syntax suites, a new extends-ADR correcting the emission spelling,
and three documents. Each piece follows an existing pattern exactly
(`@children` for `@slot`, the component-call closure for fills, the
`@template`/`@layout` scan for `@slot(`/`@fill(`, `unusedChildren` for
`unusedSlot`), and every swiftc-facing claim was verified on both
toolchains before planning, so the work is long and mechanical, not
uncertain.

## Amendment 1 — review round 1 (PR #140)

The review found no Blocking issues. One Should-Fix is code; the other
was housekeeping the orchestrator has already done and this round only
commits. Original plan text above is not rewritten; where it quotes the
old `fillOutOfPlace` sentence (§ Diagnostic messages line ~429, the
fixture table line ~519) this amendment supersedes it.

### Understanding

`CodegenError.fillOutOfPlace`'s message
(`Sources/CumulusTemplates/CodegenError.swift:252-257`) ends its rule
clause with the remedy "move it up". The enum's own doc comment
(`:117-124`) enumerates three shapes that reach the case — above the
`@layout`, after body content, nested in an arm/loop/fill — and the
remedy is false for the first: a fill written *above* `@layout(…)` must
move **down**. Verified by reading `fillDiagnostics()`
(`TemplateCodegen.swift:503-546`): `!belowLayout || bodyStarted` folds
both top-level directions into one case, and the nested path
(`nestedFillDiagnostics`, `:559-583`) is a `static` walk with no layout
index at all — so a direction split would need either a new associated
value on the case (touching every `case .fillOutOfPlace` pattern in
`CodegenError.swift:149,252`, `CodegenTests.swift` ×7 sites, and the
plan's truth table) or a new enum case (which the Goldens README rule
"every error case has a `diagnostic-*` fixture" would turn into a new
fixture). The direction-neutral reword is one literal, is true for all
three shapes ("just below `@layout(…)`" is where every misplaced fill
belongs), and keeps the enum shape. Chosen: reword.

The review also claims `fillBeforeLayoutIsOutOfPlace` "asserts the enum
case only"; in fact (`CodegenTests.swift:2772-2781`) it *does* pin the
sentence — with the wrong remedy. So the sentence is pinned today for
the above-layout direction only, and the golden
`diagnostic-fill-out-of-place` pins it for after-body and in-arm. After
this round one fixture pins all three shapes.

Post-change sentence (lint-checked at the `CodegenError.swift` indent
with `swift format lint --strict --configuration .swift-format`, longest
line 105 cols):

```
'@fill(head)' must sit at the top level of the file, after '@layout(…)' and before the page's markup — move it to just below '@layout(…)'; content that depends on a condition or a loop goes inside the fill
```

Source literal (three `\`-continued lines, 16-space indent):

```swift
        case .fillOutOfPlace(let name, _):
            return """
                '@fill(\(name))' must sit at the top level of the file, after '@layout(…)' and before \
                the page's markup — move it to just below '@layout(…)'; content that depends on a \
                condition or a loop goes inside the fill
                """
```

`grep -rn "move it up" Sources Tests docs .claude/skills` finds the
phrase in exactly three places — the literal, the unit-test pin, and the
golden's two lines — plus this plan's original text. ADR 0009, ADR 0014
and `SKILL.md` do not quote the sentence; nothing else moves.

### Housekeeping already done by the orchestrator (record, do not plan)

- Follow-up **#141** filed for the `@if a { @fill(h) { <Card> } }`
  parser-message edge (`componentCrossesBlockClose` blames the `@if`;
  seam `Parser.swift:529-533`, a `.fill` context pushes nothing onto
  `openBlocks`). Its box is already added to `docs/issues/m1/README.md`
  (uncommitted in the working tree — the build round commits it).
- **#124** and **#125** issue bodies re-spelled from the rejected
  `@head { … }` sketch to `@fill(head) { … }` — GitHub-side, nothing in
  the tree.

### Files to Touch

- `Sources/CumulusTemplates/CodegenError.swift:252-257` — replace the
  `fillOutOfPlace` literal with the three-line form above. No enum
  change; no doc-comment change (`:117-124` already enumerates the three
  shapes correctly).
- `Tests/CumulusTemplatesTests/CodegenTests.swift:2772-2781`
  (`fillBeforeLayoutIsOutOfPlace`) — update the pinned string to the
  new sentence. Keep the test; it remains the unit-level pin for the
  above-layout direction.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-fill-out-of-place/input.html`
  — insert `@fill(footer) { <p>x</p> }` as line 2, between
  `@template(post: Post)` and `@layout(…)`, so the one fixture covers all
  three shapes the doc comment names (above; after body; in an arm).
  The parser accepts a fill above `@layout` (the unit test already
  reaches codegen with that shape); `fillDiagnostics` reports it at 2:1
  via `!belowLayout`, and the fill does not set `bodyStarted`, so the
  two existing refusals keep their meaning and shift to lines 5 and 6.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-fill-out-of-place/expected.diagnostics`
  — regenerated by update mode: three `error:` blocks, in node order —
  `2:1` `'@fill(footer)'`, `5:1` `'@fill(head)'`, `6:22`
  `'@fill(sidebar)'` — each carrying the new sentence. Still a rejected
  fixture, so no stage files may appear beside it.
- `docs/issues/m1/README.md` — already edited (the #141 box); commit it.
- `.claude/agent-memory/issue-reviewer/MEMORY.md` and
  `.claude/agent-memory/issue-reviewer/cumulus-named-slot-probes.md` —
  reviewer's notes, uncommitted; commit them **separately** as
  "Record reviewer notes from #29's review round" (repo convention;
  stage the two explicit paths, never `git add -A`).
- PR #140 body / closing comment — (a) one line stating that the issue's
  "fills an undeclared slot" negative is pinned by
  `SourceLocationTests.fillingAnUndeclaredSlotIsASwiftErrorAtTheFillLine`
  (a `swiftc` type-check pin, `has no member 'sidebar'` at the fill
  line) rather than a `diagnostic-*` golden, which is the substitution
  ADR 0009 itself specifies ("pinned by a type-checking test, not a
  template-compiler golden"); (b) the review-round summary and the fresh
  `bin/check` result. Prose, not code.

### Order of Operations

1. Confirm the branch is at the reviewed head (`5c8fdf3` or later) and
   the working tree holds only the three uncommitted housekeeping files
   named above.
2. Commit the reviewer memory files alone: "Record reviewer notes from
   #29's review round".
3. Edit the `CodegenError.swift` literal; edit the
   `fillBeforeLayoutIsOutOfPlace` pin; insert line 2 of the fixture
   `input.html`.
4. `CUMULUS_UPDATE_GOLDENS=1 swift test --filter
   CumulusTemplatesTests.GoldenTests` (type-name filter — a display-name
   filter matches nothing and exits 0). Read the rewritten
   `expected.diagnostics`: exactly three blocks, positions `2:1`, `5:1`,
   `6:22`, new sentence in each; `ls` the fixture dir and confirm no
   stage file appeared. `git status` must show only that one golden
   changed under `Goldens/`.
5. `swift format lint --strict` on the two Swift files; `swift build`.
6. Run Test Strategy below without the env var set.
7. Commit the reword + pins + the README box (one review-response commit
   on `issue-29-named-slots`, body naming M1). Run `bin/check`; push;
   amend the PR body per Files to Touch.

### Test Strategy

- `swift test --filter 'CumulusTemplatesTests|CompiledGolden'` — the
  385-test baseline from the review plus zero new cases; the golden
  suite passes only if `expected.diagnostics` matches byte-for-byte, so
  the three post-change lines are the pin for after-body, in-arm and
  above-layout in one fixture. `fillBeforeLayoutIsOutOfPlace` stays the
  unit-level sentence pin.
- Negative check that the pins bite: with the literal reverted (or the
  golden's old line restored) `CodegenTests.fillBeforeLayoutIsOutOfPlace`
  and `GoldenTests` for `diagnostic-fill-out-of-place` must fail. Run
  once, then restore.
- `swift test --filter SourceLocationTests` — unchanged, 22 tests, none
  skipped; nothing here touches emission.
- **Existing goldens that change and why it is not a regression:** only
  `diagnostic-fill-out-of-place/expected.diagnostics` (wording + one
  added shape). No stage file gains or loses; no other fixture quotes
  the sentence; `GoldenHarnessFixtures/` does not quote a codegen
  placement message.
- `bin/check` green, stated in the PR body.

### Non-Goals

- **No `belowLayout` split, no new enum case, no associated value** on
  `fillOutOfPlace`; the neutral remedy is the whole fix.
- **No new `diagnostic-*` fixture** for the above-layout shape; it
  joins the existing fixture (the README rule is per enum case, and
  the case already has one).
- **Do not fix #141** (`componentCrossesBlockClose` blaming the
  enclosing `@if` for an open component inside a nested fill); it is
  filed and boxed, and touches `Parser.swift`'s `openBlocks`, not this
  message.
- **Do not touch the `@fill (head) {` space nit**: `@fill` followed by
  whitespace is prose and `{ … }` an interpolation — the lexer's
  pre-existing text-brace behaviour shared with `@if (x) {`, not a
  regression; no issue is filed and none is asked for.
- **Do not edit ADR 0009 or 0014** (neither quotes the sentence; ADR
  nits are declined by policy anyway) or `SKILL.md`.
- **Do not rewrite the original plan's quoted sentence** at lines ~429
  and ~519; this amendment supersedes it.
- **Do not re-run the update mode with a broad filter** or commit any
  other golden diff it may produce; if `git status` shows more than the
  one file under `Goldens/`, stop and investigate.

### Risks

- Update mode is all-or-nothing per run: read the rewritten file before
  committing (Goldens README "Working on these"); `bin/check` refuses to
  run with `CUMULUS_UPDATE_GOLDENS` set, so unset it before the gate.
- Line numbers cited above were read at `5c8fdf3`; re-grep for
  `fillOutOfPlace` if the branch moved.

### Complexity Assessment

**low** — one string literal, one test-string update, one fixture line
and its regenerated golden, plus commits of files already edited.
