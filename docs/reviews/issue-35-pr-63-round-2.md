# Review round 2 — issue #35 (template diagnostics name the real fault), PR #63

Branch `issue-35-diagnostics-name-the-real-fault` @ `a90f770`, base `master`
@ `103d0e4`. Two commits; this round reviews the fix commit `a90f770`
against the round-1 blocking finding (`docs/reviews/issue-35-pr-63.md`) and
re-checks the `@else` acceptance criterion on the full diff. The other four
criteria are untouched by `a90f770` (`git diff e6d3314..a90f770 --
Sources/` is confined to the `@else` path in `Parser.swift` and
`ParseError.swift`) and stand as verified in round 1.

Verified empirically:

- `bin/check` result taken from the coordinator (428 tests, two expected
  skips); not re-run — nothing in the diff touches the gate or the fixture
  discovery.
- The scratch SwiftPM harness from round 1 (`TemplateCompiler` against the
  worktree, `.build` removed and rebuilt at `a90f770`) run over the four
  round-1 inputs, both golden inputs, and ten further shapes listed below.
- `git show --stat a90f770`: the only files under `Goldens/` are
  `diagnostic-else-after-else/{expected.diagnostics,input.html}` (added)
  and `diagnostic-else-separated/expected.diagnostics` (one line changed).
  No `expected.tokens`/`expected.ast` in any `diagnostic-*` fixture; the
  #36 trap did not fire. `git status` is clean apart from this file.

## Round-1 blocking finding: closed

`strayElseError` (`Parser.swift:260-280`) now forks on the found `@if`'s
chain: `terminalElsePosition(_:)` (`:287-293`) returns the position of a
bare `@else` tail or `nil`, and a non-`nil` result yields the new
`elseAfterTerminalElse` (`ParseError.swift:35-42`, message at `:184-187`).
All four inputs from the round-1 table, re-run at `a90f770`:

| Input | Now says | True? |
|---|---|---|
| `@if a {x} @else {y} @else {z}` | `1:21 '@else' has nothing to attach to — the '@if' at 1:1 already ends with the '@else' at 1:11` | yes: `@if` at 1:1, `@else` at 1:11, stray at 1:21 |
| `@if a {x}@else {y}@else {z}` | same, `1:19`, terminal `1:10` | yes — nothing between the arms and the sentence claims nothing |
| `@if a {x} @else if b {y} @else {z} @else {w}` | same, `1:36`, terminal `1:26` | yes — the *tail* arm is named, not the first |
| `@if a {x} @else {y} <p>q</p> @else {z}` | same, `1:30`, terminal `1:11` | yes — no remedy is named, so none is false |

Every clause names a construct that exists at the position given. Pinned by
`anElseAfterATerminalElseSaysTheChainIsFull` (full message on the first,
enum equality with all three positions on all three),
`contentAfterATerminalElseIsStillAFullChain`,
`anElseIfAfterATerminalElseIsTheSameFault` (full message), and
`Goldens/diagnostic-else-after-else` (`6:3`, `@if` at `2:1`, terminal at
`4:3` — matches the harness byte for byte).

## Acceptance criterion re-checked

- **`@else` separated from its `@if` by non-whitespace content reports the
  separation and names the `@if`'s line** — still met. Issue repro →
  `3:1 '@else' is separated from its '@if' by content — the '@if' at 1:1 is
  closed; only whitespace may sit between the '}' that closes its last arm
  and '@else'`. `Goldens/diagnostic-else-separated` re-blessed to the
  narrowed clause only; same input, same position (`6:1`), same case.

## Scrutiny items

1. **Round-1 table** — all four true, positions included (table above).
2. **Narrowed §1 string** — true for every input that still reaches
   `elseSeparatedFromIf`: chain ending in `@else if` with content after
   (`@if a {x} @else if b {y} <p>q</p> @else {z}` → `1:35`; "the '}' that
   closes its last arm" is the `@else if` arm's brace, which is the one the
   content follows — this is the input the round-1 wording got one arm
   wrong). For a bare `@if` with no arms (`@if a {x} <p/> @else {y}` →
   `1:16`) the phrase resolves to the `@if` body's `}`, which is the right
   brace. Whether an `@if` body is an "arm" is a vocabulary question, not a
   truth one — see Non-blocking 1.
3. **`terminalElsePosition` vs `hasTerminalElse`** — agree on every shape:
   `nil → nil/false`, `.elseBlock → position/true`, `.elseIf(_,_,next,_) →
   recurse on next` (`Parser.swift:288-292` vs `TemplateCodegen.swift:724-729`).
   `ElseBranch` is an `indirect enum` built by `elseChain()`'s own
   structural recursion, so the tree is finite and the recursion terminates
   on anything the parser can build; a hand-built cyclic value is not
   expressible in a value-type enum.
4. **Clause after a terminal `@else`** — `@if a {x} @else {y} @else foo {z}`
   → `1:21 '@else' has nothing to attach to — the '@if' at 1:1 already ends
   with the '@else' at 1:11`. The clause is never read (`strayElseError`
   receives only the position and the siblings), so `malformedElseClause`
   is not reached; the sentence does not mention `foo` and every clause it
   does make is true. Once the developer deletes the stray arm, nothing is
   left to be malformed; once they merge it into the chain,
   `elseIfCondition` refuses `foo` at the merged arm. Not misleading.
   The `@else if c` variant (`P2`) gets the same sentence, which is true of
   an `@else if` too — it begins with `@else` and has no slot.
5. **New subtler falsehood** — looked for and not found. Additional shapes
   run: nested inner chain full and outer chain full (`@if a { @if b {x}
   @else {y} } @else {z}\n<p/>\n@else {w}` → names the *outer* `@if` at
   `1:1` and its `@else` at `1:31`, correct — the walk is over siblings, so
   the inner chain is invisible); outer bare with inner full (→
   `elseSeparatedFromIf` on the outer, correct); stray inside a block after
   an inner full chain (→ inner `@if` at `1:9`, terminal `1:19`, correct);
   multi-line (`7:1`, `@if` `1:1`, terminal `4:1` — positions are token
   positions, no arithmetic); `@else` after a `@for` that follows a full
   chain → `danglingElse` (the `@for` decides, as documented and unchanged).
6. **Goldens** — `diagnostic-else-after-else/expected.diagnostics` and the
   re-blessed `diagnostic-else-separated` line both match the harness output
   for their `input.html` exactly. Only the two expected file kinds exist in
   the new fixture.

## Blocking

None. The round-1 blocking finding is closed; the fix introduces no message
that is false of any input I could construct. Recommend merge.

## Non-blocking

### 1. "its last arm" vs the code's own vocabulary for a bare `@if`

`ParseError.swift:181-183` says "the '}' that closes its last arm"; the
adjacent doc (`ParseError.swift:28-29`, `Parser.swift:249-250`) describes a
bare `@if` as having "no arm". For `@if a {x} <p/> @else {y}` the message
therefore refers to an arm the doc says does not exist. A developer will
read the `@if` body as an arm and land on the right brace, so the sentence
is not wrong about the source — but the two texts sit twenty lines apart
and disagree on the word. Either the doc says "no *else* arm" or the
message says "the '}' that closes its body or last arm". Wording only.

## Still open from round 1 (deliberately out of scope this round)

Carried forward so they are not lost; none blocks.

- **Should Fix 1** — `Parser.swift` `component.name == name` guard comment
  claims the `unclosedComponent` fall-through "is true of the open
  component either way"; `<Card>@if a {</Row>}</Card>` still prints
  `Unclosed <Card> — expected '</Card>'` with `</Card>` on the same line.
  Pre-existing on master; the comment overclaims.
- **Should Fix 2** — `@else if { y }` compiles to `} else if  {` under a
  `#sourceLocation` carrying the template line; the column is the generated
  line's. `TemplateNode.swift` doc could say so; a `SourceLocationTests`
  negative would prove the claim.
- **Nit** — `(User?)` / `(Optional<User>)` could join the `isOptional` miss
  list; the rule statement already covers them.
