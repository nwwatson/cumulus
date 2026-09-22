# Review: PR #63 — Name the real fault in template diagnostics (issue #35)

Branch `issue-35-diagnostics-name-the-real-fault` against `master`, reviewed
at `e6d3314` (one commit on `103d0e4`).

## Verdict

**Request changes.** All five acceptance criteria are met for the repros the
issue names, the four golden fixtures pin exactly what the code produces, no
stray blessed files were committed, and the `unclosedDirectiveBlock`
reachability claim holds. One blocking finding: the new
`elseSeparatedFromIf` message is wrong about the world for an `@else` that
follows a chain which already ends in a bare `@else` — it reports content
that is not there and prescribes a fix that cannot work. That is the exact
defect class this issue exists to remove, so it blocks. Two non-blocking
items.

Every message below was produced by running `TemplateCompiler` from a
scratch SwiftPM package against the worktree (not read off the diff); the
"was" column is the same harness run against a `master` build.

## Acceptance Criteria

- **`@else` separated from its `@if` by non-whitespace content reports the
  separation and names the `@if`'s line** — met.
  `@if a { x }\n<!-- c -->\n@else { y }` →
  `3:1 '@else' is separated from its '@if' by content — the '@if' at 1:1 is
  closed; only whitespace may sit between its '}' and '@else'`.
  `Parser.swift:251-266` (`strayElseError`) walks the preceding siblings
  past content nodes and stops at the first non-content node; an `@if`
  there yields `elseSeparatedFromIf(ifPosition:position:)`
  (`ParseError.swift:20-23`). Position is the `@else`, `ifPosition` is the
  `@if` token's own position, no arithmetic. Pinned in full by
  `ParserErrorTests.anElseAfterACommentNamesTheIfItIsSeparatedFrom`
  (message + `3:1`) and `Goldens/diagnostic-else-separated`. The
  `@for`-between case stays `danglingElse`
  (`anElseSeparatedByAnotherDirectiveIsStillDangling`), which is true of
  that input. See Blocking for the input where the new sentence is false.
- **A component crossing out of a directive block names the crossing and
  the innermost unclosed construct** — met.
  `@if x {\n  <Card>\n}\n</Card>` →
  `2:3 <Card> is still open where the '@if' block opened at 1:1 closes — a
  component must open and close inside one block`. `Parser.swift:129-137`
  throws `componentCrossesBlockClose` from the `componentChildren` context
  on `blockClose`, positioned at the component's `<`. Pinned by
  `aComponentCrossingOutOfABlockNamesTheComponentAndTheBlock` (full
  message + `2:3`) and `Goldens/diagnostic-component-crosses-block`
  (`3:1`, block at `2:1` — matches the harness). Also true for `@for`
  (`2:1 <Card> is still open where the '@for' block opened at 1:1 closes`)
  and for a component nested in another component
  (`<Outer>@if a {<Card>}</Card></Outer>` → `1:15`, block at `1:8`).
- **Mirror case: `<Card>@if a {</Card>}` must not say `expected '</Card>'`**
  — met. → `1:14 '</Card>' is inside the '@if' block opened at 1:7, but its
  <Card> opened at 1:1, outside it — a component must open and close inside
  one block`. `Parser.swift:154-171`. Pinned by `theMirrorCrossingOnOneLine`
  (enum equality on all five positions plus `!contains("expected")`) and
  `aClosingTagCrossingIntoABlockNamesBothEnds` (full text, `3:1`);
  `Goldens/diagnostic-closer-crosses-block` (`4:1`, block `3:1`, open
  `2:1`) matches. Holds inside a `@switch` too: `<Card>@switch v { @case 1
  {</Card>} }` names the `'@case' block opened at 1:19`, which is the
  innermost block and true.
- **`@else <clause>` with a clause not beginning with `if` is rejected** —
  met. `@if a { x } @else foo { y }` → `1:13 Malformed '@else' clause 'foo'
  — write '@else' or '@else if …'`; `ifx` and `if_` likewise.
  `Parser.swift:355-371` throws before the block is consumed, so the
  position is the `@else`. Pinned by `anElseClauseThatIsNotAnIf` (full
  message, two clauses, and the positive `if b` / empty `if` shapes via
  `elseBranch(of:)`, which reads the real AST) and
  `Goldens/diagnostic-malformed-else-clause` (`4:3` on `} @else maybe {`,
  correct). Master generated `} else if foo {` for the same input.
- **`TemplateProp.isOptional`'s doc enumerates its misses, with
  `Optional < User >` and `Swift.Optional<User>.Type` added** — met.
  `TemplateProp.swift:27-45`. The doc now states the rule exactly as
  implemented (`:196-200`: `hasSuffix("?")`, else `hasSuffix(">")` and
  `hasPrefix("Optional<")`/`"Swift.Optional<"`) and prefaces the list with
  "two tests on the whole string, and that is the whole detection", so the
  enumeration is complete by construction rather than by exhaustion — which
  is the honest way to satisfy "complete or worse than not trying". The
  old doc's "at nesting depth zero" overclaim is gone. Five new rows in
  `TemplatePropTests.optionalityIsDecidedTextually` pin the listed misses.

Tests requirement: every changed message is asserted on full text and
position where the issue asks; the two tests that pinned the old wording
(`aComponentCrossingOutOfABlockBlamesTheBlock`,
`aBlockCrossingOutOfAComponentBlamesTheComponent`) were renamed and moved to
the new enum cases rather than deleted. `unclosedDirectiveBlock` keeps its
hand-built-stream unit test at `ParserTests.swift:862`.

## Blocking

### 1. `elseSeparatedFromIf` is false for an `@else` after a chain that already has one

`Parser.swift:251-266`, `strayElseError`. The walk stops at the first
`.directive(.if, …)` node and reports separation-by-content without
checking whether that `@if`'s chain already ends in a bare `@else`. Probed
at `e6d3314`:

| Input | Now says | What is true |
|---|---|---|
| `@if a {x} @else {y} @else {z}` | `1:21 '@else' is separated from its '@if' by content — the '@if' at 1:1 is closed; only whitespace may sit between its '}' and '@else'` | Only whitespace *is* between them; the chain already has its `@else` |
| `@if a {x}@else {y}@else {z}` | same, at `1:19` | Nothing at all is between them |
| `@if a {x} @else if b {y} @else {z} @else {w}` | same, at `1:36` | same |
| `@if a {x} @else {y} <p>q</p> @else {z}` | same, at `1:30` | Content is there, but removing it lands the developer on row 1 — the remedy the message names cannot fix the template |

On `master` all four said `'@else' has no matching '@if'`, which is at
least defensible (no arm is open for it). The PR replaces a vague-but-true
sentence with a specific-and-false one — "wrong about the world" is the
issue's own phrase for the fault being fixed, and the parent's scrutiny
item 5 makes a subtler wrong message a blocking finding. The doc comment on
`strayElseError` ("An `@if` there means the arms were pulled apart") and
`ParseError.swift:18-23` make the same false claim.

Fix: when the `@if` found has an else branch whose tail is `.elseBlock`
(codegen's private `hasTerminalElse` is the shape to mirror, or check the
`ElseBranch` chain inline), return `danglingElse` — or better, a case that
says what is true: `the '@if' at 1:1 already has an '@else'`. Add a
`ParserErrorTests` case for `@if a {x} @else {y} @else {z}` asserting the
full message and position; the existing `elseBranch(of:)` helper is not
enough because this input throws.

## Should Fix

### 1. The `component.name == name` fall-through comment is not true "either way"

`Parser.swift:155-171`. For the input the parent named, `<Card>@if a
{</Row>}`, the fall-through to `unclosedComponent` is true: `Card` is never
closed. But the comment asserts the sentence "is true of the open component
either way", and it is not: `<Card>@if a {</Row>}</Card>` →
`1:1 Unclosed <Card> — expected '</Card>'` with `</Card>` at `1:20` on the
same line. That is the AC3 shape on a neighbouring input. It is
pre-existing on `master` (same message), the issue's repro is fixed, and the
issue scopes acceptance changes out, so this is non-blocking — but the
parent may reasonably treat it as the same defect. The true sentence for
that input is `unexpectedComponentClose(name: "Row")` ("'</Row>' closes
nothing — no <Row> is open"), which is what the same `</Row>` gets outside
a block via `mismatchedComponentClose` (`<Card></Row></Card>` → `1:7
Mismatched closing tag '</Row>' — expected '</Card>' …`). At minimum the
comment should stop claiming truth it does not have; at best the block-side
branch should throw `unexpectedComponentClose` when `name` matches nothing
in `openComponents`, and `unclosedComponent` only when nothing follows.

### 2. `@else if { y }` — the ADR 0002 argument holds, with one thing worth saying in the doc

Checked against `docs/adr/0002` ("control flow is literal Swift passed
through … so Swift itself type-checks it; generated code carries
#sourceLocation so errors point at template lines") and against the actual
output: the arm emits `#sourceLocation(file: "t.html", line: 1)` then
`        } else if  {`, so swiftc reports `expected expression in
conditional` (or the current wording) at `t.html:1:<generated column>`. Line
is right; column is the generated line's, which is the same limitation
every template expression error has and is not new here. The argument is
sound. Non-blocking: `TemplateNode.swift:77-82` says the empty condition is
"the Swift compiler's to reject at the template line" — accurate, but the
column caveat is the kind of gap CLAUDE.md wants stated; `SourceLocationTests`
is the natural place to add an `@else if { }` negative so the claim is
proved rather than asserted.

## Verified, no finding

- **`unclosedDirectiveBlock` reachability** (scrutiny item 3): three throw
  sites remain — `Parser.swift:190` (tokens exhausted inside a block;
  `Lexer.swift:61-63` throws `LexError.unclosedBlock` first),
  `Parser.swift:274` (directive with no `{`; `Lexer.swift:188-194` emits
  `blockOpen` after every directive or throws `directiveMissingBlock`), and
  `Parser.swift:288` (`parseNodes` in a `.block`/`.switchBody` context only
  returns on `blockClose` or throws, so the guard cannot fail). The README
  sentence at `Goldens/README.md:56-59` is accurate.
- **Golden fixtures** (item 4): `git diff --name-status` shows the rename as
  `R100` on `input.html` (content unchanged), `D`/`A` on
  `expected.diagnostics`, and only `expected.diagnostics` + `input.html` in
  each of the four `diagnostic-*` directories; `git ls-files --others` under
  `Goldens/` is empty. Every `expected.diagnostics` line matches the harness
  output for its `input.html`, positions included.
- **Positions**: every new position is a token position (`token.position`,
  `block.position`, `component.position`, `node.position`); no `SourcePosition`
  is composed by arithmetic in this diff.
- **Process**: `docs/issues/m0/README.md` ticks #35; the PR body names no
  follow-ups, so none are owed; the planner memory change is accurate
  (it describes pre-PR reachability and a probe recipe, both confirmed).
- `bin/check` result taken from the parent (424 tests, 2 expected skips);
  not re-run.

## Nits

- `elseSeparatedFromIf`'s "its '}'" refers to the last arm's `}` when the
  `@if` has `@else if` arms, not the `@if` block's own. Reads fine; noting
  only because the message is the product.
- The `isOptional` doc could add `(User?)` / `(Optional<User>)` to the
  parenthesised-miss family; the rule statement already covers it.
