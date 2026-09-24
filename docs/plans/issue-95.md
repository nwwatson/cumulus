# Issue #95: Placement diagnostics say `@if` arm only, and `CodegenComponentTests` has no `@switch` join pin (from #91)

## Understanding

A two-part chore handed off from #91 (PR #94 review). The compiler already
joins `@switch` arms the way it joins `@if` arms — `TemplateCodegen.emit(_
nodes:…)` snapshots `switchEntry` (line 408), scans each arm from it, and
unions the exits (`switchJoin = switchJoin?.union(arm) ?? arm`, line 510) —
and the `.children` (line 426) and `.component` (line 442) branches both
judge the *joined* `context.isElementText`. Two things still speak only of
`@if`:

1. Three `CodegenError.message` strings in
   `Sources/CumulusTemplates/CodegenError.swift` name `@if` arms only:
   `interpolationInAmbiguousContext` (line 133), `childrenOutsideContent`
   (line 172), `componentOutsideContent` (line 179). Reword each to name
   `@switch` beside `@if`; nothing else in the message changes. Four
   `expected.diagnostics`-only goldens quote them and are re-blessed.
2. `CodegenComponentTests` (a `@Suite` in
   `Tests/CumulusTemplatesTests/CodegenTests.swift`, line 1234) pins the
   join for `@if`/`@else` (`refusedAfterDisagreeingArms`, line 1387) but
   has no `@switch` case; `CodegenChildrenTests.refusedAfterDisagreeingSwitchArms`
   (line 681, #91) is the model. Add one test beside it.

**Verified against the code and through the real compiler.** A scratch copy
of `Sources/CumulusTemplates` (dependency-free, so it builds as a local
target in a probe package) was driven with `TemplateCompiler(source:path:)`:

| input | result today |
|---|---|
| `@switch s { @case .a { <a title=" } @default { <a> } }` then `<Card />` | `componentOutsideContent('<Card>')` at the `<Card />` |
| same pair, `<a>` arm first | `componentOutsideContent('<Card>')` — order-blind, as the union predicts |
| `@switch s { @case .a { <span class="badge">P</span> } @default { <em>D</em> } }` then `<Card />` | compiles; `Card().render(` present |
| `<a @switch s { @case .a { href="https://x/ } @default { href=/l/ } }{ path }">` | `interpolationInAmbiguousContext` at `{ path }`, and its message says "which @if arm ran" — the porter is told to fix an `@if` that is not there |

The last row is the defect the issue describes, observed rather than
inferred. The same patched scratch copy with the wording below then
re-rendered the four goldens' `input.html` files; the post-change lines are
quoted verbatim in § Test Strategy so the implementer can check what update
mode writes against a known-good answer.

**Truth conditions of the new clause** (a diagnostic that names a construct
must be true for every shape that reaches it — derived from the
`DirectiveKeyword` enum: `if`, `else`, `for`, `while`, `switch`, `case`,
`default`, so "arm" means an `@if`/`@else` arm or a `@case`/`@default` arm
and "loop" means `@for`/`@while`, nothing else exists):

| shape reaching the message | "@if or @switch arm and loop body before it" | remedy works? |
|---|---|---|
| `@children`/component/`{ expr }` directly inside an attribute value, tag, comment, `<script>`, text element (no directive before it) | vacuous, as it already was with "@if arm" alone; the "move it out of …" clause is the operative remedy | yes |
| after `@if`/`@else` arms that disagree | true | yes — make the arms agree |
| after `@if` with no `@else` whose arm opens a quote (`refusedAfterAnIfThatOpensAQuote`) | true — the one arm must leave the markup in content | yes |
| after `@switch` arms that disagree (the new row) | true, and was false-by-omission before | yes |
| after / inside a non-state-neutral loop body | "loop body before it" — unchanged clause | yes |
| `interpolationInAmbiguousContext` after a poisoned loop (`diagnostic-ambiguous-after-loop`) | "how many loop iterations came before it" — unchanged clause | yes |

No shape reaches any of the three messages via a construct the reworded
sentence does not name.

**Checklist location.** `docs/issues/m0/README.md` line 140 already holds
`- [ ] #95 — Placement diagnostics say `@if` arm only, and
`CodegenComponentTests` has no `@switch` join pin (from #91)` (added by the
#91 implementer per that plan's Amendment 1). Tick it; do not add a second
box.

## Milestone

**M0** (docs/PRD.md §5, template compiler). Listed on
`docs/issues/m0/README.md` line 140. The Prose need is the one that pulled
#5/#6/#7/#91: Prose views choose markup with `@switch` as readily as with
`@if` (post status badges, the `codegen-switch` golden), and a `/port`
that hits one of these three refusals after a `@switch` must be pointed at
the construct that is actually there. The component pin closes the last
half of the join contract (#91 pinned it for `@children`; ADR 0008 records
the rule) so a future join refactor cannot regress components silently.

## ADR Coverage

**No new API surface.** Diagnostic text is not app-developer API (the issue
says so; the repeated plan-gate ruling in this repo is that compiler
refusals of already-expressible markup and their wording need no ADR). No
syntax, type or signature changes. ADR 0008 line 19 quotes the
`childrenOutsideContent` remedy with the old wording; accepted records are
never edited (`docs/adr/README.md` line 3), so the ADR stays as is and the
PR body records that its line-19 quotation is the pre-#95 wording.

## Files to Touch

- `Sources/CumulusTemplates/CodegenError.swift` — reword three `message`
  cases (lines 133, 172, 179) to say "@if or @switch"; nothing else.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-children-outside-content/expected.diagnostics` — re-blessed (first line moves).
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-component-outside-content/expected.diagnostics` — re-blessed.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-ambiguous-attribute-arms/expected.diagnostics` — re-blessed.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-ambiguous-after-loop/expected.diagnostics` — re-blessed.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — add
  `CodegenComponentTests.refusedAfterDisagreeingSwitchArms` directly after
  `refusedAfterDisagreeingArms` (line 1387).
- `docs/issues/m0/README.md` — tick the existing #95 box on line 140.

Not touched: `TemplateCodegen.swift`, `docs/adr/0008-*.md`,
`.claude/skills/cumulus-conventions/SKILL.md` (its `@children` bullet
already says "an `@if` or `@switch`", line 153),
`Tests/CumulusTemplatesTests/GoldenHarnessFixtures/` (none of its
`expected.diagnostics` quotes these three messages — `rejected-at-codegen`
pins `interpolationInsideTag`), and the message-shape tests at
`CodegenTests.swift` lines 86–135 (`errorsAreDiagnostics`,
`attributeErrorsAreDiagnostics`, `childrenOutsideContentNamesTheRegions`
assert prefix/regions/no-trailing-period, never the word `@if`).

## Order of Operations

1. **Reword the three messages** in `CodegenError.swift`. Exact new text
   (the source wraps with `\` continuations; the line breaks below keep
   every line under the 110-column limit and pass `swift format lint`
   unchanged — verified on the patched scratch copy):

   `interpolationInAmbiguousContext` (line 131–135):
   ```swift
   return """
       The markup around this interpolation depends on which @if or @switch arm ran or on \
       how many loop iterations came before it — make every arm leave the tag in the same \
       place, or put the whole name="…" inside each arm
       """
   ```
   Rendered: `The markup around this interpolation depends on which @if or @switch arm ran or on how many loop iterations came before it — make every arm leave the tag in the same place, or put the whole name="…" inside each arm`

   `childrenOutsideContent` (line 169–174):
   ```swift
   return """
       '@children' renders markup, so it can only sit in element content — move it out of \
       this attribute value, tag, comment, <script> or text element such as <title>, \
       <textarea> or <style>, and make every @if or @switch arm and loop body before it \
       leave the markup in element content
       """
   ```
   Rendered: `'@children' renders markup, so it can only sit in element content — move it out of this attribute value, tag, comment, <script> or text element such as <title>, <textarea> or <style>, and make every @if or @switch arm and loop body before it leave the markup in element content`

   `componentOutsideContent` (line 176–182):
   ```swift
   return """
       '<\(name)>' renders markup, so it can only sit in element content — move it out of \
       this attribute value, tag, comment, <script> or text element such as <title>, \
       <textarea> or <style>, and make every @if or @switch arm and loop body before it \
       leave the markup in element content; to leave a component out, delete the tag rather \
       than commenting it out
       """
   ```
   Rendered: `'<Name>' renders markup, so it can only sit in element content — move it out of this attribute value, tag, comment, <script> or text element such as <title>, <textarea> or <style>, and make every @if or @switch arm and loop body before it leave the markup in element content; to leave a component out, delete the tag rather than commenting it out`

   The only edit in each is `@if arm` → `@if or @switch arm`; the
   continuation breaks shift by a word or two to stay under 110 columns.
   Leave the indentation exactly as the file has it (16 spaces inside the
   `case`); the snippets above are de-indented for the plan only.

2. **Re-bless the goldens** with the harness's update mode, filtered to
   the golden suite by its type name:
   ```
   CUMULUS_UPDATE_GOLDENS=1 swift test --filter CumulusTemplatesTests.GoldenTests
   ```
   (`--filter "Golden files"` matches nothing; `bin/check` refuses to run
   with the variable set, so this runs outside the gate.) Then the
   mechanical check:
   ```
   git status --porcelain
   ```
   must list exactly `Sources/CumulusTemplates/CodegenError.swift` and the
   four `expected.diagnostics` files — and nothing under
   `GoldenHarnessFixtures/`, no `expected.swift`/`.tokens`/`.ast`
   anywhere. Any other path is a defect: a stage file beside a rejected
   fixture is created only if the fixture stopped erroring, which would
   mean the wording change broke a refusal. Diff each of the four with
   `git diff -- Tests/CumulusTemplatesTests/Goldens` and confirm only the
   first line changed, by the substitution in step 1; the expected first
   lines are quoted in § Test Strategy. Paste that diff into the PR body.

3. **Add the component `@switch` pin** in `CodegenComponentTests`, placed
   directly after `refusedAfterDisagreeingArms` (line 1387) and before
   `refusedInsideAnArmInAQuotedValue`, mirroring
   `CodegenChildrenTests.refusedAfterDisagreeingSwitchArms` (line 681) in
   the component suite's idioms (`codegen(_:).errors() == [refusal]` for
   refusals, `try emit(_:).contains("Card().render(")` for acceptance; the
   suite's private `directive(_:_:_:)` at line 1534 already takes any
   `DirectiveKeyword`, and `card(_:_:)` at line 1522 builds the node):

   ```swift
   @Test("a component after @switch arms that leave the markup in different places is refused")
   func refusedAfterDisagreeingSwitchArms() throws {
       // `@case`/`@default` arms are each scanned from the state the
       // `@switch` was entered in and their exits are unioned, exactly as
       // `@if` arms are (ADR 0008); the component then asks the same
       // question `@children` does of the joined state. The same pair is
       // refused in both orders: a join that kept only the first arm's
       // exit would pass one and fail the other.
       let quotedFirst = directive(
           .switch, "s",
           [
               directive(.case, ".published", [.text("<a title=\"")]),
               directive(.default, "", [.text("<a>")]),
           ]
       )
       #expect(codegen([quotedFirst, card([])]).errors() == [refusal])

       let textFirst = directive(
           .switch, "s",
           [
               directive(.case, ".published", [.text("<a>")]),
               directive(.default, "", [.text("<a title=\"")]),
           ]
       )
       #expect(codegen([textFirst, card([])]).errors() == [refusal])

       let agreeing = directive(
           .switch, "s",
           [
               directive(.case, ".published", [.text("<span class=\"badge\">Published</span>")]),
               directive(.default, "", [.text("<em>Draft</em>")]),
           ]
       )
       #expect(try emit([agreeing, card([])]).contains("Card().render("))
   }
   ```
   Let swift-format settle the argument wrapping; the shape (two refusal
   `#expect`s, one acceptance, one test) is what matters. Run
   `swift test --filter CumulusTemplatesTests.CodegenComponentTests` — the
   new test passes against the unchanged compiler (the probe table in
   Understanding is the same three inputs through the real
   `TemplateCompiler`).

4. **Mutant probe, filtered to the component suite alone** (verification
   only — never committed). In a throwaway copy or a temporarily edited
   working tree, change `TemplateCodegen.swift` line 510 to
   `switchJoin = switchJoin ?? arm` and run
   `swift test --filter CumulusTemplatesTests.CodegenComponentTests`. The
   new test must fail on its *second* `#expect` (text-first order: the
   mutant keeps `<a>`'s exit, so the component is accepted). Restore the
   line (`git checkout -- Sources/CumulusTemplates/TemplateCodegen.swift`)
   and confirm `git status --porcelain` no longer lists it. Running the
   whole file instead would hide a weak pin: `CodegenAttributeContextTests.switchArmsAreJoined`
   (line 1817) fails the same mutant by accident of its arm order. Record
   the probe outcome in the PR body.

5. **Tick the checklist**: `docs/issues/m0/README.md` line 140, `[ ]` →
   `[x]`, in the same commit.

6. **Gate**: `swift format lint --strict --recursive Sources Tests`,
   `swift build`, `swift test`, then `bin/check`; state the result in the
   PR body. The generator did not change, so the `CUMULUS_GENERATOR_BUILD=1`
   run is not required. No Linux container re-probe: the edits are string
   literals and a Swift Testing case with no filesystem or platform
   surface.

7. **PR body** carries: (a) the four-golden diff from step 2; (b) the
   sentence "ADR 0008 line 19 quotes the `childrenOutsideContent` remedy
   in its pre-#95 wording (`… make every @if arm and loop body …`);
   accepted records are not edited"; (c) the mutant-probe outcome from
   step 4; (d) the `bin/check` result. Commit message: imperative subject,
   body names M0.

## Test Strategy

- **Goldens (the wording pin).** After step 2 the first line of each
  re-blessed `expected.diagnostics` must read exactly (rendered by the
  patched scratch copy of the compiler, so these are observed, not
  predicted; the source-excerpt and caret lines beneath are unchanged):
  - `diagnostic-children-outside-content.html:2:11: error: '@children' renders markup, so it can only sit in element content — move it out of this attribute value, tag, comment, <script> or text element such as <title>, <textarea> or <style>, and make every @if or @switch arm and loop body before it leave the markup in element content`
  - `diagnostic-component-outside-content.html:1:11: error: '<Badge>' renders markup, so it can only sit in element content — move it out of this attribute value, tag, comment, <script> or text element such as <title>, <textarea> or <style>, and make every @if or @switch arm and loop body before it leave the markup in element content; to leave a component out, delete the tag rather than commenting it out`
  - `diagnostic-ambiguous-attribute-arms.html:3:70: error: The markup around this interpolation depends on which @if or @switch arm ran or on how many loop iterations came before it — make every arm leave the tag in the same place, or put the whole name="…" inside each arm`
  - `diagnostic-ambiguous-after-loop.html:3:32: error: The markup around this interpolation depends on which @if or @switch arm ran or on how many loop iterations came before it — make every arm leave the tag in the same place, or put the whole name="…" inside each arm`

  These four move **because the message text is the thing under change**;
  positions, inputs and every other golden are untouched, so this is the
  re-bless the issue asks for, not a regression. `GoldenTests` in check
  mode (part of `swift test` and `bin/check`) then pins the new wording.
  `GoldenHarnessTests` needs no change: no harness fixture quotes these
  messages.

- **Swift Testing (the join pin).**
  `CodegenComponentTests.refusedAfterDisagreeingSwitchArms` — two refusal
  `#expect`s (`<a title="` first, then `<a>` first) each equal to
  `[.componentOutsideContent(name: "Card", position:)]`, plus one
  acceptance `#expect` on `Card().render(`. Its sibling
  `CodegenChildrenTests.refusedAfterDisagreeingSwitchArms` (#91) stays as
  is. The step-4 mutant probe is the proof the pin is order-blind.

- **Existing tests that must not change:** everything in
  `CodegenTests.swift` lines 86–135 (message-shape assertions never match
  `@if`), `CodegenChildrenTests`, `CodegenAttributeContextTests`,
  `CompiledGoldenTests` (the four fixtures have no `expected.swift`, so
  the compiled corpus in `Tests/CumulusViewTests/CompiledGoldens/` is
  unaffected).

## Non-Goals

- **Do not touch `TemplateCodegen.swift`** (outside the step-4 probe,
  which is reverted). The issue says "No `TemplateCodegen` change".
- **Do not edit ADR 0008** to update its line-19 quotation, and do not
  file a new extends-ADR for it: accepted records are never edited, and
  wording is not API. The PR body carries the note.
- **Do not reword any other message** — e.g. `interpolationAsElementName`
  already says "@if or @switch"; `undeclaredChildren`,
  `interpolationInComment`, `interpolationInScript`,
  `interpolationInTextElement` name no arm. Only the three cases listed.
- **Do not change the messages beyond the substitution** — no "or loop
  body" rephrasing, no `@case` mention, no punctuation tidy. The
  acceptance criterion is "the rest of each message is unchanged".
- **Do not add a `@Test` that pins the three message strings by
  substring** (`message.contains("@switch")`). The goldens are the pin the
  repo uses for diagnostic wording; a second pin doubles the churn on the
  next reword.
- **Do not add a golden fixture** for component-after-`@switch` or
  interpolation-after-`@switch`. No new diagnostic case exists; the
  Goldens README rule ("every error case has a `diagnostic-*` fixture") is
  already met.
- **Do not add the mirror to `CodegenAttributeContextTests`** or
  parametrise the new test with `arguments:`; `switchArmsAreJoined` (line
  1817) already covers `{ expr }`, and one test with three `#expect`s is
  the shape #91's review asked for.
- **Do not edit the old plans** (`docs/plans/issue-5/6/7/71/91.md`) that
  quote the earlier wording; plans are historical records.
- **Do not run update mode unfiltered** and commit whatever moves. If
  anything beyond the four files moves, stop and diagnose — it is a
  defect, not a bless.

## Risks

- **Update mode moving something unexpected.** Should not happen — the
  four fixtures are `error:`-only and update mode writes only
  `expected.diagnostics` for those — but the `git status --porcelain`
  check in step 2 is the tripwire. `CUMULUS_UPDATE_GOLDENS` left set in
  the shell makes `bin/check` refuse to run; unset it before the gate.
- **swift-format re-wrapping the string continuations.** swift-format does
  not reflow string literals, and the breaks given in step 1 were lint-
  checked on the patched copy; if the implementer chooses different
  breaks, the rendered message must still be the one quoted here (a
  `\`-continuation swallows the newline but not a trailing space, so a
  break placed after a word must keep exactly one space at the line end).
- **`--filter` spelling.** `swift test --filter` takes the *type* name
  (`CumulusTemplatesTests.GoldenTests`,
  `CumulusTemplatesTests.CodegenComponentTests`), not the `@Suite` display
  string; a display-string filter matches nothing and exits 0.
- **Line numbers drift.** The issue's "~line 1373" for
  `refusedAfterDisagreeingArms` is line 1387 on master today; locate by
  name, not number.

## Complexity Assessment

**low** — agrees with `complexity:low`: three one-phrase string edits
whose post-change output is already quoted, four goldens re-blessed by the
harness, and one test that transcribes an existing sibling into a
neighbouring suite's idioms; the compiler behaviour it pins was confirmed
through the real `TemplateCompiler` before planning.
