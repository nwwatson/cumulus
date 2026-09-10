# Issue #5: Escaping policy in codegen: SafeHTML is the only raw path

> **Amendment 1 (2026-09-09) — directive arms fork the markup context; they
> do not share one linear feed.** The plan below was approved and built as
> PR #40 (`aae62c1`). Review found one Blocking defect that is this plan's
> fault: Decision 2 said `MarkupContext` is "fed every text run in source
> order (through directive bodies and `@else` arms alike)". That makes the
> state after `@if … @else … }` "whatever the *last* arm left" and the state
> after `@for` "whatever *one* iteration left", while at runtime only one arm
> runs (or 0…N iterations). Three shapes compile clean and render an
> interpolation into an unquoted value or into tag position:
>
> ```
> <a @if x { href="https://x/ }@else{ href=/local/ }{ path }">   x == false → <a href=/local/ESC(path)">
> <a @if x {}@else{ href=}{ y }>                                x == true  → <a "ESC(y)">
> @for i in xs {<b title="}{ y }">                              2nd iteration's " closes the value; y lands in tag position
> ```
>
> Data cannot trigger it — an author has to write arms that leave the tag in
> different places — but that is the author-mistake class the two #5
> diagnostics exist to catch, and the `TemplateCodegen` header promised
> "rather than a silent rewrite". The fix, approved by the maintainer as the
> direction: **snapshot the context at directive entry, run every arm from
> the snapshot (an implicit empty arm for `@if` without a terminal `@else`,
> and for loops), join the arms' exit states, and if they disagree the
> context is *ambiguous* — an interpolation reached in an ambiguous context is
> a diagnostic. Arm disagreement is never diagnosed by itself**, so no
> existing golden moves. The amendment is threaded into Decision 2 (corrected),
> a new Decision 6 (the arm rule, concrete), Files to Touch, Order of
> Operations (steps 9–15), Test Strategy, Non-Goals and Risks. It also folds
> in the review's four Should Fix items — CRLF false positives, the
> `href=@if x {{ a }}@else{{ b }}` false positive, the two doc overclaims,
> and the untested split raw-text closer — because they are built in the same
> re-run. Steps 1–8 are done and are not redone; the implementer starts at
> step 9.

> **Amendment 2 (2026-09-09) — the loop join must be a fixpoint, and `<` is
> an element-name position.** Amendment 1 was built as `3ba9120` and review
> pass 2 confirmed the `@if`/`@else if`/`@switch` fork/join is sound (a 40k-
> template differential fuzz found no `@if`-only hole) and all four pass-1
> Should Fix items resolved. It found two new Blocking defects.
>
> **Blocking 1 is this plan's error — Amendment 1's, not the implementer's.**
> Decision 6 said the state after a loop is `entry.union(exit)` — "zero
> iterations leave `entry`, one or more leave `exit`" — and guarded the
> second-iteration hazard with `!exit.isSubset(of: entry)` applied only to
> interpolations *inside* the body. That reasons about one pass through the
> body. Two passes leave `body(body(entry))`, which can be in neither set, so
> the post-loop context under-approximates and an interpolation *after* the
> loop can be decided against a state no real path is in:
>
> ```
> @for i in xs { <!--><p x= }<!--{ y }-->            2 iterations: y is an unquoted attribute value
> @for i in xs {<a x='y" z="}'<b x={ y }>             2 iterations: the inserted " closes the open value; y lands in tag position
> ```
>
> Both compile today. The fix (Decision 7): a loop whose body is not
> state-neutral leaves an **unknown** context behind it — a scanner path that
> ignores every scalar and reports `.ambiguous` forever — so any later
> interpolation is refused with the existing
> `interpolationInAmbiguousContext`. The fixpoint alternative the reviewer
> offered is rejected there, with reasons. The in-body guard stays.
>
> **Blocking 2 predates the PR** (present in `aae62c1`; pass 1 missed it):
> `MarkupContext` maps the `<` and `</` scanner positions to `State.text`, so
> `<{ tag }>` compiles to `raw("<") text(tag) raw(">")` and
> `tag = "a onmouseover=alert(1)"` renders a whole injected element. The
> maintainer chose to fix it here. The reviewer's one-line fix (map to `.tag`)
> would fire `interpolationInsideTag`, whose remedy — "write name={ expr }" —
> is nonsense for an element name; Decision 8 adds a fourth `CodegenError`
> case with the right remedy instead, which moves no golden because it is
> new. Both reproductions become unit tests *and* diagnostic fixtures.
>
> Pass 2's nits are judged in Non-Goals and Risks (path-set growth: documented
> non-goal, no cap; loop diagnostic position: heuristic, kept; agent-memory
> files: staging hygiene, not `.gitignore`, out of scope here). Two process
> notes for whoever builds this: (1) fixture comments containing `@`-keywords
> are lexed as directives and have broken fixture generation twice — the
> Goldens README warns, nothing enforces; (2) `GoldenRunner.update` keeps
> writing `expected.tokens`/`expected.ast` for `diagnostic-*` fixtures that
> must be deleted by hand. Both are to be **filed against #8/#15**, not
> absorbed a third time (Non-Goals). Steps 1–15 are done and are not redone;
> the implementer starts at step 16.

## Understanding

This issue is the security boundary of the template compiler: ADR 0002 says
`{ expr }` is always escaped and the *only* way to emit raw markup is to hold
a value of type `SafeHTML`. Most of what the acceptance criteria describe has
already been built by the two issues this one was blocked on, and this plan
starts by saying exactly which parts, so the implementer does not rebuild
them:

| Criterion | Status on `master` today | Where |
|---|---|---|
| Escaping chosen by an overload set on `HTMLBuffer`, not by codegen inspecting expressions | **Done.** Codegen emits exactly `buffer.text(expr)` for every interpolation; `HTMLBuffer.text` has five overloads | `Sources/CumulusTemplates/TemplateCodegen.swift`, `Sources/CumulusView/HTMLBuffer.swift` (#4, #14) |
| `SafeHTML` raw, everything else escaped via a displayable conformance | **Done.** `text(String)`, `text(SafeHTML)`, `text(some CustomStringConvertible)` | `HTMLBuffer.swift` (#14), pinned by `HTMLBufferInterpolationTests` |
| Escaping covers `& < > " '`, correct in text and **attribute-value** contexts | **Half done.** The escaper is correct for element text and for *quoted* attribute values. An *unquoted* attribute interpolation — `<a href={ tagPath(tag) }>`, the issue's own DX sample and the conventions skill's example — is emitted unquoted today, and the five-entity escaper does not stop a value like `x onmouseover=alert(1)` from adding an attribute | `HTMLBuffer.escape` docs and `docs/plans/issue-14.md` Risks both hand this to #5 |
| Optionals render nothing for `nil` | **Done.** `text<Value: CustomStringConvertible>(Value?)` and `text(SafeHTML?)` | `HTMLBuffer.swift` (#14), pinned by `optionalsNeverRenderTheOptionalWrapper` |
| Golden proving `<script>` in a `String` is escaped and the same content in `SafeHTML` is not | **Half done.** `CompiledGoldenRenderTests.interpolationEscapes` proves the `String` half on `codegen-props`; no fixture has a `SafeHTML` prop | `Tests/CumulusViewTests/CompiledGoldenTests.swift` |
| M0-expansion note: `HTMLBuffer.raw(_ html: String)` must not be public | **Done, more strictly than asked.** #14 replaced it with `raw(_: StaticString)` — a runtime `String` cannot be appended raw at all, in any module. There is no `String` overload left to make internal | `HTMLBuffer.swift`; verified while planning: `grep 'raw(_' Sources/CumulusView` shows only `StaticString` and `SafeHTML` |

So the real work of #5 is two things:

1. **Make the attribute-value context safe in codegen**, for the unquoted
   shape the issue's DX block promises.
2. **Land the golden proof** for the by-type policy, and pin the attribute
   behaviour beside it.

**After Amendment 1, "safe" has a third leg:** the context codegen consults
at each `{ expr }` must be right for *every* runtime path through the
template's directives, not for one arbitrary path. Where the paths disagree,
codegen refuses the interpolation instead of guessing.

**After Amendment 2, "every runtime path" includes the second loop
iteration and the position right after `<`.** The set of paths a loop leaves
behind is the closure of the body over *all* iteration counts, not one; where
codegen cannot compute that closure cheaply it says so (Decision 7). And a
`<` with nothing but an interpolation after it is the element-name position,
which no escaper can make safe, so it is refused like attribute-name position
is (Decision 8).

### Decisions this plan makes

**1. Unquoted attribute interpolations are quoted by codegen; the escaper is
not changed.** `<a href={ tagPath(tag) }>` compiles to

```swift
buffer.raw("<a href=\"")
buffer.text(tagPath(tag))
buffer.raw("\">")
```

Inside double quotes the existing five-entity escaper is already correct
(`"` → `&quot;`, and neither space nor `=` nor backtick can end a quoted
value), so the *policy* stays "one escaper, chosen by overload" and codegen
supplies the only thing missing: the quotes. `href="{ x }"` and `href='{ x }'`
— the ERB spelling, and the only spelling any Prose view uses
(`prose-rails/app/views/**/*.erb`: every attribute interpolation is
`href="<%= … %>"`, `class="… <%= … %>"`, `value="<%= … %>"`) — already work
and are left exactly as they are.

Rejected: **an attribute-context escaper** (`text(attribute:)` that also
escapes space, `=`, backtick, etc.). It would need codegen to emit a second
spelling and would still leave `href={ a }{ b }` and `href={ base }/x`
unsafe (two unquoted parts). Rejected: **rejecting the unquoted shape with a
diagnostic and requiring quotes** (the issue-14 plan's other option). Cheaper
by one branch, but it turns the issue's own API sample and the conventions
skill's example into compile errors; if the reviewer prefers it anyway,
Decision 3's diagnostic *is* that path — drop the auto-quote branch and
throw for `attributeValueStart` too. That fallback needs no ADR.

**2. Codegen learns where in the markup an interpolation sits, from the text
it has already emitted — no lexer, token, or AST change.** A small internal
state machine, `MarkupContext`, is fed every text run *within a sibling
list* in source order and reports the state at the point of each `{ expr }`.
**(Amendment 1 corrects the original wording here.)** The feed is linear only
between directives. At a directive the context *forks*: each arm is scanned
from the state the directive was entered in, and the arms' exit states are
*joined* afterwards (Decision 6). A tag may still straddle an `@if` — that is
the `codegen-attribute-interpolation` fixture's `<input value={…} @if … { … } />`
shape and it keeps working — but only because every arm of that `@if`,
including the implicit empty one, leaves the tag in the same place.

| State | Entered by | An interpolation here is… |
|---|---|---|
| `text` | start; `>` that closes a tag; `-->` | plain `buffer.text(expr)` (unchanged) |
| `comment` | `<!--` | plain (unchanged) |
| `rawText(closer)` | the `>` closing `<script` or `<style` (ASCII case-insensitive), until `</script`/`</style` — matched across run boundaries | plain (unchanged — same as ERB; see Risks) |
| `tag` | the first whitespace after the tag name (`<a `), or the end of an attribute value; until `>` | **error** `CodegenError.interpolationInsideTag` (Decision 3) |
| `elementName` *(Amendment 2)* | `<` or `</` in `text`, and the ASCII tag name that follows, until whitespace, `/` or `>` (scanner cases `tagOpen`, `closingTagOpen`, `tagName`) | **error** `interpolationAsElementName` (Decision 8). Before Amendment 2 the first two cases reported `text` and `<{ tag }>` was a silent tag injection |
| `attributeValueStart` | `=` in `tag`; survives whitespace | **auto-quoted** (Decision 1) |
| `unquotedValue` | a non-quote, non-whitespace character in `attributeValueStart`; back to `tag` on whitespace or `>` | **error** `interpolationInsideTag` — a partial unquoted value (`href=/t/{ slug }`) cannot be quoted correctly |
| `quotedValue(quote)` | `"` or `'` in `attributeValueStart`; back to `tag` on the matching quote | plain (unchanged) |
| `ambiguous` *(Amendment 1)* | a join whose arms disagree; clears by itself when the candidate paths reconverge — **or** *(Amendment 2)* the `unknown` path a non-state-neutral loop leaves behind, which never clears | **error** `interpolationInAmbiguousContext` (Decisions 6 and 7) |

The scanner is deliberately dumb: it does not know element names beyond
`script`/`style`, does not validate HTML, and carries its progress across
text runs so a run boundary is never a token boundary (`"<a hr"` + `"ef="`
is `"<a href="`, and `"</scr"` + `"ipt>"` closes a `<script>`). A literal
`<` in element text followed by a letter (`x<y`) will put it in `tag` state
until the next `>`; HTML itself requires `&lt;` there, so that is documented,
not fixed. Component tags never reach this scanner: the lexer turns
`<Card …>` into tokens, not text, and #7 emits them as Swift calls. **It
iterates Unicode scalars, not `Character`s** (Amendment 1): `\r\n` is one
grapheme cluster equal to neither `"\r"` nor `"\n"`, so a `Character`-based
whitespace test wrongly raised `partialUnquotedAttributeValue` on
`<input value={ x }\r\n  class="y">` — a very ordinary shape in a Windows
checkout, and one the lexer explicitly supports (`LexerTests`' CRLF case).

Why codegen and not the lexer: the lexer's contract (`docs/plans/issue-2.md`)
is that ordinary HTML is never scanned, and adding a context flag to
`TokenKind.interpolation` would change the token and AST golden formats for
every fixture. Codegen already owns text it did not write (the literal
encoding, the `break` in an empty case) and already coalesces text runs, so
it is the one place that sees text and interpolations together with no format
fallout. `TemplateCodegen`'s doc comment, which today says the *one* thing
codegen rewrites is literal encoding, is amended to name the second.

**3. Two new codegen diagnostics**, sibling cases of `CodegenError`, with
positions at the interpolation's `{` (the character the developer edits):

- `interpolationInsideTag(position:)` — message:
  `An interpolation inside a tag must be a whole attribute value — write name={ expr } or name="…{ expr }…"; for a conditional attribute use @if`.
  Fires in `tag` and `unquotedValue` states. `<div { attrs }>` is unsafe for
  any `String` (a space adds an attribute, and the escaper cannot stop that),
  and Prose's one use of the shape — `<option … <%= "selected" if … %>>` —
  ports to `@if selected { selected }`, which is literal Swift and needs no
  interpolation.
- `partialUnquotedAttributeValue(position:)` — message:
  `An unquoted attribute value must be exactly one { expr } — quote the whole value: name="…{ expr }…"`.
  Fires after an auto-quoted interpolation when the next sibling is not
  either absent, or a text node whose first character is whitespace, `>`, or
  `/` followed by `>`. This is what stops `href={ base }/posts` from
  compiling to `href="…"/posts`.

Amendment 1 adds a **third** case; Decision 6 argues why neither of these two
can carry it. Amendment 2 adds a **fourth**, `interpolationAsElementName`;
Decision 8 argues why `interpolationInsideTag` cannot carry that one either.

**4. The auto-quote emission, precisely**, so the golden is predictable:

- The pending text run ends with `=` plus optional whitespace. Append `"` to
  it, then flush: `buffer.raw("<a href=\"")`.
- Emit the pragma pair and `buffer.text(expr)` exactly as today.
- Seed the next pending run with `"`. It coalesces with whatever text follows
  (`buffer.raw("\" class=\"tag ")`); at the end of a block or the file it is
  flushed alone (`buffer.raw("\"")`), which is what makes
  `<a @if x { href={ y } }>` correct — the quote closes inside the `if`.
- Feed both inserted quotes to the scanner so its state is `tag` afterwards.
- Check the next sibling per Decision 3.

**5. The golden proof lives in `expected.swift` plus the compiled corpus,
because the `.html` golden stage still awaits #10.** `GoldenStage.html`
returns `nil` until the build plugin can compile and run a fixture. The
repo's existing answer (README "The compiled corpus") is a verbatim copy of
`expected.swift` in `Tests/CumulusViewTests/CompiledGoldens/`, compiled
against `Models.swift` and rendered by `CompiledGoldenRenderTests`. The new
fixtures follow that pattern. When #10 lands `expected.html`, these fixtures
gain one for free.

**6. (Amendment 1) Directive arms fork the context; the join is a set of
candidate paths, and an interpolation in a disagreeing join is refused.**
Written against the code on this branch (`MarkupContext.swift`,
`TemplateCodegen.swift`, `CodegenError.swift` at `aae62c1`), not against the
original plan's sketch.

*What is snapshotted.* The whole `MarkupContext` value — today that is the
private `Scan` case plus `tagName` and `isClosingTag`. Nothing else in the
emitter is part of the markup state: `pending` text is always flushed before
a directive is emitted, and the lines array is append-only.

*Representation: a set of scanner paths, not a sticky flag.* `MarkupContext`
becomes a small **set of candidate scanners**:

- Move the existing scanning state and `consume` into a
  `private struct Path: Equatable` (`scan`, `tagName`, `isClosingTag`,
  `consume(_:)`, `beginTag`, `closeTag`, `consumeRawText`). **`closeTag()`
  must reset `tagName = ""` and `isClosingTag = false`** — today it does not,
  and if it does not, a path that scanned `<p>x</p>` is `!=` a path that
  scanned `<div>y</div>` even though both are in `.text`, which would make
  every arm of every existing directive fixture "disagree" and would trip the
  loop rule below on `directive-for`. Path equality is the dedup key; it has
  to mean "would behave identically from here on".
- `MarkupContext` holds `private var paths: [Path]`, initialised to one
  fresh path. `scan(_ text:)` feeds every path and dedups afterwards.
  `state` is unchanged in meaning when the paths agree: map each path to its
  `State`; if all are equal return it, else return the new `State.ambiguous`.
  Two paths that differ only in `tagName` while both in `.tag` agree *now*
  and may disagree after the next `>` (one is `<script`, one is `<div`);
  keeping them as separate paths rather than collapsing to a `State` is what
  makes that correct.
- New operations, all pure and small:
  `func union(_ other: MarkupContext) -> MarkupContext` (path-set union,
  deduped), `func isSubset(of other: MarkupContext) -> Bool` (every path of
  `self` is a path of `other`), and `MarkupContext: Equatable` (for tests).
  No "empty" context exists — a union always starts from a real arm — so
  `state` never has to answer for zero paths.
- Each path is bounded: `Scan` has fourteen shapes (fifteen after
  Amendment 2), the closer is one of two strings, the quote one of two
  scalars, and `tagName` is only live inside a tag. In practice the set holds
  one or two paths. *(Amendment 2 corrects the original "the candidate set is
  bounded": the number of paths is not — `k` chained `@if`s that each append
  to an open tag name (`<x@if a {a}@else{b}@if c {c}@else{d}…>`) yield `2^k`
  distinct `tagName`s. That is compile time on the author's own build, on a
  template nobody writes; see Non-Goals for why there is no cap.)*

Why not `State.ambiguous` as a sticky flag (the reviewer's first sketch): a
flag has no principled moment to clear. `@if x {<a href="}@else{<a href=}y">`
is *harmless* — both arms are back in element text after `y">` — and the
maintainer's rule is that disagreement alone is not an error. With a path set
the ambiguity resolves itself the moment the paths reconverge, and every
`{ expr }` on the rest of the page compiles as before. A flag would either
poison the whole file or need an ad-hoc reset. `State.ambiguous` still
exists — it is what `state` *reports* when the paths disagree — so
`needsQuotes` stays an exhaustive switch. *(Amendment 2 reintroduces a sticky
path for exactly one producer — a non-neutral loop, Decision 7 — because
there the set of runtime paths is not finitely enumerated and there is no
reconvergence to wait for. `@if` joins keep the path-set behaviour above.)*

*How arms run — the join rule, per directive keyword:*

- **`@if` chain** (`emit(keyword: .if / .else, …)` and `emit(_ branch:…)`):
  `let entry = context`. Run the `@if` body from a copy of `entry`; that copy
  is the initial join. For each `.elseIf` arm and the `.elseBlock`, run the
  arm from a fresh copy of `entry` and `join = join.union(arm)`. If the chain
  has **no terminal `.elseBlock`** (walk `.elseIf(next:)` to the end — add a
  tiny pure helper, e.g. `private static func hasTerminalElse(_: ElseBranch?) -> Bool`),
  the implicit "no arm ran" arm is `entry` itself: `join = join.union(entry)`.
  Finally `context = join`. `emit(_ branch:)` therefore takes `entry` and
  `inout join` instead of the single `inout context` it takes today; its
  emitted lines and pragmas do not change.
- **`@switch`**: the parser guarantees the children are only `@case` /
  `@default` directives (`ParseError.contentOutsideSwitchCase`), and Swift
  makes the switch exhaustive, so there is **no implicit empty arm**. Do the
  join inside `emit(_ nodes:…)` when `insideSwitch` is true — not by calling
  `emit([child])` per arm, which would reset `index` to 0 and lose the
  `positioned: !(insideSwitch && index == 0)` first-arm rule and move
  `codegen-switch`. Concretely: at the top of the walk, if `insideSwitch`,
  `let entry = context` and `var join: MarkupContext? = nil`; for each
  `.directive` child run it from a fresh copy of `entry`, then
  `join = join?.union(arm) ?? arm`; after the loop `context = join ?? entry`.
  A `@default {}` arm is an explicit arm whose exit is `entry`.
- **`@for` / `@while`** *(rewritten by Amendment 2 — the Amendment 1 rule
  here was `context = entry.union(exit)` plus an in-body guard, and it was
  wrong; Decision 7 has the corrected rule and the reasoning)*:
  `let entry = context`; run the body from a copy of `entry`, giving `exit`.
  If `exit.isSubset(of: entry)` the body is **state-neutral** — every path a
  pass leaves is a path the loop was entered in, so by induction every
  iteration count leaves a subset of `entry`, zero iterations leave `entry`
  itself, and the post-loop context is exactly `entry`. Otherwise the loop is
  **non-neutral**: if the body's subtree contains an interpolation, throw
  `interpolationInAmbiguousContext` at the first one (pre-order, the
  `firstInterpolation(in:)` helper — iteration two enters the body in a
  state it was not scanned in); if it contains none, the post-loop context is
  `MarkupContext.unknown`, and the next interpolation anywhere after the loop
  is refused with the same error. A non-neutral loop followed by no
  interpolation compiles, however ugly — disagreement alone is still never
  diagnosed. Every ordinary loop (`<li>{ x }</li>`, `<a href={ … }>…</a>`,
  attributes inside a tag from `.tag` back to `.tag`) is state-neutral and
  unaffected.
- **`@case` / `@default` reached outside the switch join** cannot happen
  (parser), and the hand-built `.else` keyword is treated exactly like `.if`.

*What "ambiguous" means as a state.* `state == .ambiguous` iff the candidate
paths map to more than one `State` — or *(Amendment 2)* any path is the
`unknown` one, which maps to `.ambiguous` by itself. It is not an error to *be* ambiguous; it
is an error to *interpolate* there. `needsQuotes` gains
`case .ambiguous: throw CodegenError.interpolationInAmbiguousContext(position:)`.
Inserted quotes are only ever scanned when the state is
`.attributeValueStart`, i.e. when all paths agree, so `scan("\"")` feeding
every path is correct as-is.

*A third `CodegenError` case is warranted.* Neither existing case can carry
this: `interpolationInsideTag`'s remedy is "for a conditional attribute use
@if" — the author *did* use `@if`, which is the review's Should Fix 2
complaint in the false-positive form; `partialUnquotedAttributeValue`'s
remedy is "quote the whole value", which is also not the fix. The fix is
"make every arm leave the tag in the same place". So:

- `case interpolationInAmbiguousContext(position: SourcePosition)` —
  position: the interpolation's `{`. Message, one sentence, no trailing
  period, `LexError` house style:
  `The markup around this interpolation depends on which @if arm ran or on how many loop iterations came before it — make every arm leave the tag in the same place, or put the whole name="…" inside each arm`.
  One case and one message for both `@if` and loops; #8 owns message
  formatting and can specialise later if it wants a payload.
- **The two existing messages do not change.** Changing
  `interpolationInsideTag`'s wording would move
  `diagnostic-interpolation-inside-tag/expected.diagnostics`, and once the
  arm fix lands its "use @if" remedy is correct again for every case that
  still reaches it. The conventions skill, not the message, gets the sentence
  about arms.

*Existing goldens under the join rule — why none moves.* Every directive in
the corpus has arms that start and end in element text
(`directive-if-else`, `directive-for`, `codegen-switch`,
`codegen-multiline-clause`, `layout-basic`, `component-children`), and the
one tag-straddling `@if` (`codegen-attribute-interpolation`, line 4) enters
in `.tag` after the inserted `" ` and leaves in `.tag` after `data-new="…" `
— the implicit empty arm agrees, the join is one path, nothing is ambiguous.
The implementer verifies this mechanically in step 10.

*The false positive the arm rule also fixes.*
`<a href=@if x {{ a }}@else{{ b }}>`: entry `.attributeValueStart`; each arm
auto-quotes its interpolation and leaves `.tag`; join `.tag`; `>` → `.text`.
Today the else-arm sees `.tag` (the if-arm's inserted quotes were scanned
linearly) and raises `interpolationInsideTag` whose remedy says "use @if".
With the fork it compiles, and the rendered value is quoted on both paths.
**7. (Amendment 2) A loop whose body is not state-neutral leaves an
`unknown` context; the fixpoint is not computed.** Written against
`MarkupContext.swift` and `TemplateCodegen.swift` at `3ba9120`.

*The defect, precisely.* The runtime paths after a loop are
`⋃_{k≥0} body^k(entry)`. Amendment 1 took `entry ∪ body(entry)` — `k ≤ 1` —
and used `!body(entry).isSubset(of: entry)` only to refuse interpolations
*inside* the body. Both reviewer reproductions have a body that opens
something (`<!--`, a quoted value) that the second pass closes differently,
so `body²(entry)` is a state the join never saw. The "`k ≤ 1`" union is only
a fixpoint when `body(entry) ⊆ entry`, in which case it equals `entry`.

*The rule.* `body ⊆ entry` → post-loop context is `entry` (exact, not
conservative). Otherwise → interpolation in the body: throw there;
no interpolation in the body: `context = MarkupContext.unknown`.

*Representation.* `Path.Scan` gains `case unknown`; `Path.state` maps it to
`.ambiguous`; `consume(_:)` returns without change for it; `closeTag()` is
unreachable from it. `MarkupContext` gains `static let unknown` (one path in
`.unknown`; add a private `init(paths:)`). Nothing else changes: `union`
with an unknown path keeps it (it is just a path), `dedupe` collapses two
unknowns because `Path` is `Equatable`, `isSubset(of:)` of an unknown set is
`true` only against a set that also holds it, and `state` returns
`.ambiguous` whenever any path is unknown — the existing "first path's state
versus the rest" loop already does that, since `.ambiguous != .text`. An
`@if` whose one arm contains a non-neutral loop therefore joins to a set
containing `unknown` and stays ambiguous to the end of the file; a nested
loop whose inner loop is non-neutral makes the outer body non-neutral too and
takes the same branch. Both are correct: the markup after such a construct is
genuinely unknowable to this scanner.

*Poison, not fixpoint — why.* The reviewer offered both. Fixpoint means
re-scanning the body's *text* from the growing set until it stops growing:
`S₀ = entry; Sᵢ₊₁ = Sᵢ ∪ body(Sᵢ)`. Three things decide against it:

1. **It needs a second walker.** "Scan the body's text" is not a string
   scan: the body holds nested `@if`/`@switch`/loops whose fork/join must be
   honoured, and interpolations in `.attributeValueStart` insert two quotes
   that the scanner must see. That is the emitter's control flow again,
   either duplicated as a scan-only walk or added to `emit` as a
   no-output mode. Two walks that must agree are a new bug class in the
   security-sensitive part of the compiler, for no Prose benefit.
2. **It needs a cap and a fallback that is this rule anyway.** `tagName`
   grows without bound when the body appends to an open element name
   (`<x@for i in xs { a }>` → `x`, `xa`, `xaa`, …), so the iteration must be
   capped and the cap's fallback is exactly the unknown path. Any cap is
   arbitrary; with poison there is nothing to pick.
3. **What it would buy is nothing a template should contain.** The only
   loops fixpoint accepts and poison refuses are bodies that leave markup
   open in a way that *converges* after two or three passes — a body that
   opens a comment and never closes it, say. A loop body that leaves a tag,
   quote or comment open renders mismatched markup by construction; refusing
   the interpolation after it is the right answer, not a false positive.

Diagnostics: poison reports at the first interpolation after the loop, which
may be far from the loop; the message already names "how many loop
iterations came before it", so the author looks at the nearest loop above.
A body interpolation is reported at the body, closer still. Fixpoint's
diagnostics would be no better — at the cap it poisons too. **The in-body
guard stays alongside the poison**: poison protects what follows the loop,
the guard protects the body itself (`<b @for i in xs { title="{ y } }`), and
a fixpoint would subsume the guard only if the body were *emitted* from the
fixpoint set, which is walker duplication again.

Is `!body.isSubset(of: entry)` exactly "not a fixpoint"? No — the reviewer's
sentence overstates it. It is "not provably a fixpoint after one pass".
`@for i in xs { <!-- }` is a fixpoint at `{text, comment}` and still gets
poisoned. That is the conservative direction, on a template nobody writes,
and computing the precise condition (`body(S) ⊆ S`) needs the second walker.
Documented in `TemplateCodegen`, not fixed.

No new `CodegenError` case. The message of `interpolationInAmbiguousContext`
already covers loops, and the same error for both producers is what the
conventions skill teaches.

**8. (Amendment 2) `<` and `</` followed by an interpolation is the
element-name position; it is refused with its own message.** `Path.state`
maps `tagOpen`, `closingTagOpen` **and `tagName`** to a new
`State.elementName`; `needsQuotes` throws
`CodegenError.interpolationAsElementName(position:)` for it. `declarationOpen`,
`commentStartDash` and `declaration` keep reporting `.text` — `<!{ x }>` is
harmless, the escaper removes `>` and the bogus comment swallows text, as
`State.text`'s doc already says.

*Why not the reviewer's one-liner (map to `.tag`).* It is safe — the
interpolation is refused — but the message it fires is
`An interpolation inside a tag must be a whole attribute value — write
name={ expr } or name="…{ expr }…"; for a conditional attribute use @if`.
For `<{ tag }>` or `<h{ level }>` every remedy in that sentence is wrong:
there is no attribute, and `@if` on an attribute does not select an element.
That is the same wrong-remedy class pass 1's Should Fix 2 flagged for the
`href=@if` false positive, and rewording `interpolationInsideTag` would move
`diagnostic-interpolation-inside-tag/expected.diagnostics`. A new case moves
nothing and gives the author the actual fix.

*Why `tagName` too.* `<h{ level }>` — heading levels — is the *most*
plausible dynamic-element spelling, and today it reaches `.tag` and gets the
same wrong advice. Remapping it changes one unit expectation
(`MarkupContextTests.scans` row `("</a", .tag)` → `.elementName`) and no
golden: no fixture input contains `<{`, `</{` or `<name{` (verified by
`grep -rn '<{\|</{\|<[a-zA-Z]*{' Tests/CumulusTemplatesTests/Goldens/*/input.html`
— empty), and `diagnostic-interpolation-inside-tag` is `<div { attrs }>`,
which enters `.tag` at the space.

*The case.* `case interpolationAsElementName(position: SourcePosition)` —
position: the interpolation's `{`. Message, one sentence, no trailing
period, `LexError` house style:
`An element name cannot be an interpolation — write each tag out and choose between them with @if or @switch`.
Doc comment names `<{ tag }>` and `<h{ level }>`, states that the escaper
leaves letters, spaces, `=` and `/` alone so a `String` can spell a whole
opening tag, and that no quoting rescues the position.

*What is not affected.* `a < { b }` and `a <{ b }`: the first returns to
`.text` at the space and compiles as before (the reviewer's check); the
second is refused — HTML requires `&lt;` there, the same class as the
documented `x<y` window, and now the message says what the scanner thinks it
saw. Component tags never reach the scanner (`Lexer.isComponentTag` peeks
past `<` and `</` for an uppercase ASCII letter; `{` is not one).


### Interpretations flagged

- "A golden test proves a `String` containing `<script>` is escaped, and the
  same content wrapped in `SafeHTML` is not" is read as: the `expected.swift`
  golden pins that codegen emits *the same* `buffer.text(…)` for both props
  (it cannot tell them apart and does not try), and the compiled copy's
  render test pins the two different outputs. There is no `expected.html`
  until #10.
- "Correct in both text and attribute-value contexts" is read as covering the
  unquoted shape the issue's DX block shows, not only the quoted ERB shape
  that already works. Decision 1. After Amendment 1 it is also read as
  "correct on every runtime path", Decision 6.
- The M0-expansion note about `raw(String)` is satisfied by #14's
  `StaticString` fence; this plan adds no visibility change and no test for
  it (Swift Testing cannot assert a compile failure; #14's PR body quotes the
  diagnostic).
- The issue's out-of-scope note — the HTML sanitizer that *produces*
  `SafeHTML` — stays out. `SafeHTML(trusted:)` is the only constructor.

## Milestone

**M0 — Compiler + skeleton** (PRD §5, epic #17). `docs/issues/m0/README.md`
orders the work #9 → #2 → #3 → #14 → #4 → **#5** → #8 → #6 → #7 → #10, and
the issue body says why it lands with codegen rather than after: it is the
XSS policy, and every `expected.swift` blessed after this point is a
transcript of it.

**The Prose need that pulls it.** Every Prose page interpolates into
attributes: `posts/show.html.erb` links tags and headings
(`<a href="#<%= heading.id %>"` in `_table_of_contents.html.erb`),
`comments/_comment.html.erb` builds `id="comment_<%= comment.id %>"`, and
`authors/show.html.erb:30` renders `sanitize @identity.bio_html` — the
`SafeHTML`-by-type case — next to escaped fields. The M0 acceptance pair
(`Goldens/layout-basic/`) is `posts/show.html.erb`'s escaped `@post.title`.
Rails analogue: `ERB::Util.html_escape` plus `html_safe`/`SafeBuffer`. The
divergence the issue names — a static type instead of a launderable flag — is
already in `HTMLBuffer.swift`; this plan adds the attribute half, whose Rails
analogue is `tag.a(href: x)` quoting for you, while `href=<%= x %>` in ERB is
as unsafe as it looks. Amendment 1 serves the same need: Prose's
`_comment.html.erb` and `_form.html.erb` put `<% if %>` around whole
attributes, and the port must refuse the mis-nested spelling rather than
render it.

## ADR Coverage

**No `/design-api` run required. The one open caveat below was settled by
the maintainer at the plan gate (2026-09-09): auto-quote, no new ADR.**

- The policy itself — always escaped, raw only through the `SafeHTML` type,
  templates have no `raw()` — is **ADR 0002** verbatim, and the runtime that
  implements it landed under #14's coverage argument (`docs/plans/issue-14.md`).
  Nothing here changes an overload, a type, or a signature in `CumulusView`.
- **Auto-quoting an unquoted attribute value is written in no ADR.** ADR 0002
  locks `{ expr }` "with HTML escaping always on" and is silent on attribute
  position; the unquoted shape appears in the issue's DX block and in
  `.claude/skills/cumulus-conventions/SKILL.md`, not in `docs/adr/`. This
  plan's verdict is that quoting is an *implementation* of "escaping always
  on" in the attribute context — it adds no syntax, no type an app developer
  names, no dependency, and no behaviour for the already-correct quoted
  shape — so it is recorded in the codegen docs, the conventions skill, and
  the goldens rather than a new ADR. If the maintainer regards "codegen may
  rewrite markup" as ADR-level, the fallback that needs no ADR is Decision
  1's rejected alternative: diagnose the unquoted shape instead of quoting it.
  **Resolved: auto-quote.** The maintainer accepted this plan's verdict, so
  the implementer builds Decision 1 as written and does not open an ADR.
- The two diagnostics — three after Amendment 1, four after Amendment 2 — are compiler-library
  errors, like every `LexError`, `ParseError` and `CodegenError` case before
  them; no ADR names stage-level compiler types. The arm rule adds no syntax:
  it changes which already-expressible templates are *refused*, never what a
  compiling template renders.
- `MarkupContext` is `internal` to `CumulusTemplates`. No new public API.

## Files to Touch

Steps 1–8 (landed in `aae62c1`) touched the files marked *(done)*; Amendment 1
re-touches the ones marked *(amend)* and adds the ones marked *(new)* — all
landed in `3ba9120`. **Amendment 2** re-touches and adds the files in the
second list below; everything in the first list is *(done)* now.

- `Sources/CumulusTemplates/MarkupContext.swift` — *(done, amend)*: extract
  the scanner into `private struct Path: Equatable` with `closeTag()`
  resetting `tagName`/`isClosingTag`; make `MarkupContext` a deduped path
  set with `scan`, `state` (reports `.ambiguous` on disagreement), `union`,
  `isSubset(of:)`, `Equatable`; add `State.ambiguous`; iterate
  `unicodeScalars` (whitespace test, quote match, ASCII-only case fold for
  the closer and tag name — `CumulusTemplates` imports nothing, so fold
  `A…Z` by hand); rewrite the header: linear within a sibling list, forked
  and joined at directives, and the honest "a run boundary is never a token
  boundary" now that the split closer is tested.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — *(done, amend)*: the
  join rule of Decision 6 in `emit(_ nodes:…)` (switch arms),
  `emit(keyword:…)` (if/loops) and `emit(_ branch:…)` (`entry` +
  `inout join`); `needsQuotes` handles `.ambiguous`; `requireValueEnds`
  tests `value.unicodeScalars.first`; two pure helpers
  (`hasTerminalElse`, `firstInterpolation(in:)`); header states the branch
  rule instead of "rather than a silent rewrite" unqualified.
- `Sources/CumulusTemplates/CodegenError.swift` — *(done, amend)*: add
  `interpolationInAmbiguousContext(position:)`, its `position` and `message`.
- `Tests/CumulusTemplatesTests/MarkupContextTests.swift` — *(done, amend)*:
  CRLF rows, the split-closer row in a parameterised `scanIsIncremental`,
  union / subset / reconvergence tests, `<script>x</SCRIPT>` in place of the
  unreachable `<SCRIPT>` row.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — *(done, amend)*: the
  three review reproductions plus the loop-body and no-interpolation
  counterparts in `CodegenAttributeContextTests`; CRLF cases; the new error
  in `attributeErrorsAreDiagnostics`.
- `Tests/CumulusTemplatesTests/Goldens/codegen-escaping-by-type/…` — *(done)*.
- `Tests/CumulusTemplatesTests/Goldens/codegen-attribute-interpolation/…` —
  *(done; must not move)*.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-inside-tag/…`,
  `…/diagnostic-partial-unquoted-attribute/…` — *(done; must not move)*.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-ambiguous-attribute-arms/{input.html,expected.diagnostics}`
  — *(new)*: the review's first reproduction through the real lexer and
  parser.
- `Tests/CumulusTemplatesTests/Goldens/codegen-conditional-attribute-value/{input.html,expected.tokens,expected.ast,expected.swift}`
  — *(new)*: `<a href=@if … { { a } } @else { { b } }>` compiles, each arm
  quoting its own value — the false positive, pinned as a positive.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — *(done, amend)*: one row
  each for the two new fixtures; "eight `diagnostic-*`" → nine; a paragraph
  under "Attribute quoting" stating the arm rule.
- `Tests/CumulusViewTests/CompiledGoldens/codegen-escaping-by-type.swift`,
  `…/codegen-attribute-interpolation.swift` — *(done; parity, must not move)*.
- `Tests/CumulusViewTests/CompiledGoldens/codegen-conditional-attribute-value.swift`
  — *(new)*: verbatim copy.
- `Tests/CumulusViewTests/CompiledGoldens/Models.swift` — *(done)*; `Tag`
  already has `path`, `slug`, `name`, `isNew` — nothing to add.
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` — *(done, amend)*:
  `expectedMirroredCount` 10 → 11; one render test for the new copy, both
  arms.
- `.claude/skills/cumulus-conventions/SKILL.md` — *(done, amend)*: the
  conditional-attribute sentence becomes: put the *whole* `name={ expr }`
  inside the `@if` (or the `@if` inside the quotes); an `@if` whose arms
  leave a tag in different places makes any following interpolation a
  compile error.

**Amendment 2 — files the re-run touches (steps 16–21):**

- `Sources/CumulusTemplates/MarkupContext.swift` — *(amend)*: `Scan.unknown`
  (ignored by `consume`, `.ambiguous` in `state`); `State.elementName` and
  the `tagOpen`/`closingTagOpen`/`tagName` → `.elementName` mapping;
  `static let unknown` plus a private `init(paths:)`; header: the "branches"
  paragraph gains the loop sentence (neutral → entry, otherwise unknown) and
  the `x<y` bullet becomes "`<` followed by an interpolation or a letter is an
  element name — refused, never fixed"; `State.ambiguous` doc names both
  producers; `state`'s doc says "or holds the unknown path".
- `Sources/CumulusTemplates/TemplateCodegen.swift` — *(amend)*: the
  `.for, .while` branch per Decision 7 (drop `entry.union(body)` and the
  "Zero iterations leave `entry`; one or more leave `body`" comment);
  `needsQuotes` gains `case .elementName`; the header's branch paragraph
  ("for a loop that runs zero times") is corrected to the neutral/unknown
  rule; a one-line comment at `if let switchJoin` saying an arm-less
  `@switch` cannot come from the parser (pass-2 nit).
- `Sources/CumulusTemplates/CodegenError.swift` — *(amend)*:
  `interpolationAsElementName(position:)`, its `position` and `message`;
  the type doc's "an interpolation sitting somewhere inside a tag" sentence
  gains "or standing in for its name".
- `Tests/CumulusTemplatesTests/MarkupContextTests.swift` — *(amend)*: rows
  `("<", .elementName)`, `("</", .elementName)`, `("<h", .elementName)`,
  `("a < ", .text)`; the existing `("</a", .tag)` row → `.elementName`;
  `unknownIgnoresEveryScalarAndStaysAmbiguous`; `unionWithUnknownIsAmbiguous`.
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — *(amend)*: both pass-2
  reproductions, the neutral-loop positive, the `@while` twin, the
  element-name refusals and the `a < { b }` positive in
  `CodegenAttributeContextTests`; the new error in
  `attributeErrorsAreDiagnostics`.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-ambiguous-after-loop/{input.html,expected.diagnostics}`
  — *(new)*: the reviewer's first loop reproduction through the real lexer
  and parser.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-as-element-name/{input.html,expected.diagnostics}`
  — *(new)*: `<{ tag }>hello</{ tag }>`.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — *(amend)*: "nine
  `diagnostic-*`" → eleven; the "Attribute quoting" paragraph on branching
  gains the loop sentence and the element-name sentence, naming both new
  fixtures.
- `.claude/skills/cumulus-conventions/SKILL.md` — *(amend)*: the arms bullet
  gains "…or a loop whose body leaves the markup somewhere other than where
  it entered — everything after such a loop is unknowable"; a new bullet: an
  element name is never an interpolation (`<{ tag }>`, `<h{ level }>`) —
  write the tags out under `@if`/`@switch`.

**Amendment 2 does not touch:** `Tests/CumulusViewTests/**` (both new
fixtures are diagnostics-only, so `expectedMirroredCount` stays 11 and no
compiled copy is added), the golden harness, the three existing diagnostic
messages, any existing `expected.*`, `.gitignore`.

**Not touched:** `Sources/CumulusView/**`, `Sources/CumulusTemplates/{Lexer,Token,Parser,TemplateNode,TemplateAST,DirectiveKeyword}.swift`
(no token or AST change; no `expected.tokens`/`expected.ast` may move), every
existing `expected.*` and every existing `CompiledGoldens/*.swift`,
`Package.swift`, `docs/adr/`, the golden harness (`GoldenHarness/**`), the
two existing diagnostic messages.

## Order of Operations

Each step ends with `bin/check` (or `swift format lint --strict --recursive
Sources Tests Plugins && swift build --build-tests && swift test`) green.

1. **The by-type golden first, before any codegen change.** *(done)* Add
   `Goldens/codegen-escaping-by-type/input.html`:

   ```html
   <!-- props: post: Post — one escaper, chosen by the value's type, not by codegen -->
   @template(post: Post)
   <h1>{ post.title }</h1>
   <div class="body">{ post.body }</div>
   <p>{ post.subtitle }</p>
   ```

   `CUMULUS_UPDATE_GOLDENS=1 swift test`, read the three expectation files:
   the `.swift` must contain three identical `buffer.text(post.…)` shapes and
   nothing that distinguishes them. Extend `Models.swift`, copy the file into
   `CompiledGoldens/`, bump `expectedMirroredCount` to 9, add the render test
   (`<script>alert('x')</script>` as `title` → escaped; the same string as
   `SafeHTML(trusted:)` in `body` → verbatim; `subtitle: nil` → `<p></p>`).
   This step proves the existing pipeline already satisfies criteria 1, 2, 4
   and 5, and it is independently mergeable.
2. **`MarkupContext`.** *(done)* Land the state machine and
   `MarkupContextTests`. Pure function of text; no codegen change yet,
   nothing else moves.
3. **`CodegenError` cases.** *(done)* Add the two cases, their messages, and
   a row each in `CodegenTests`' diagnostics-conformance test. Nothing throws
   them yet.
4. **Wire the scanner into codegen.** *(done)* Thread the context through the
   walk, feed text runs, branch at `.interpolation`. Run the full golden
   suite *before* adding any new fixture: `git status` must show **no**
   modified file under `Goldens/` — if any `expected.swift` changed, the
   scanner has a false positive in an existing input (most likely
   `html-passthrough`'s `<script>` or `codegen-literal-escapes`) and the
   change is wrong. Land the hand-built-AST unit tests for the auto-quote
   emission and both errors.
5. **The attribute golden.** *(done)* Add
   `Goldens/codegen-attribute-interpolation/input.html`:

   ```html
   <!-- props: tag: Tag — an unquoted attribute value is quoted by codegen; quoted ones pass through -->
   @template(tag: Tag)
   <a href={ tag.path } class="tag { tag.slug }" title='{ tag.name }'>{ tag.name }</a>
   <input value={ tag.name } @if tag.isNew { data-new={ tag.slug } } />
   ```

   Regenerate, read the `.swift` by hand: the first `raw` ends `href=\"`, the
   `raw` after `tag.path` begins `\" class=\"tag `, the `if` body flushes a
   lone `buffer.raw("\"")` before its `}`. Copy into `CompiledGoldens/`,
   bump the count to 10, add render tests with a hostile `Tag`
   (`path: "/t/x y"`, `name: "a\"b' onmouseover=alert(1)"`, `slug: "<s>"`):
   assert the exact rendered `<a …>` line, that `onmouseover=` appears only
   inside a quoted value, and that no bare `<s>` survives.
6. **The two diagnostic fixtures.** *(done)* Regenerate. Update mode will
   also write `expected.tokens` and `expected.ast` for them (the lexer and
   parser succeed before codegen throws); **delete those two files** so the
   fixtures match the corpus rule "a fixture either compiles cleanly or has
   `expected.diagnostics`". Check mode is unaffected either way. Read both
   messages and both positions (the `{` on line 3 in each).
7. **Docs.** *(done)* Goldens README, `TemplateCodegen` doc comment,
   conventions skill.
8. **`/preflight`**, then the PR names M0 and quotes the "no existing golden
   moved" check from step 4. *(done — PR #40)*

**Amendment 1 — the re-run starts here.**

9. **Pin the defect before fixing it.** Add to `CodegenAttributeContextTests`
   the three reproduction tests from Test Strategy (mismatched arms, empty
   arm against `href=`, loop opening a quote) plus the second-iteration
   loop-body test, each expecting `CodegenError.interpolationInAmbiguousContext`,
   and add `alternativeWholeValuesInsideArmsAreQuoted` for the false
   positive. Add the CRLF tests and the split-closer `scanIsIncremental` row.
   Add the `CodegenError` case (step 3's idiom; conformance row). Build:
   the new tests must **fail** (the reproductions compile today, the CRLF
   cases throw today, the closer row passes — leave it in, it is the pin the
   review asked for). This is the proof the rest of the steps are needed.
10. **`MarkupContext` becomes a path set, scalar-based.** Decision 6's
    representation: `Path`, `closeTag()` reset, `paths`, `scan` over
    `unicodeScalars`, `state` with `.ambiguous`, `union`, `isSubset(of:)`,
    `Equatable`. Land the `MarkupContextTests` additions (union, subset,
    reconvergence, CRLF rows, `</SCRIPT>` row). Then run the *whole* suite and
    `git status`: nothing under `Tests/CumulusTemplatesTests/Goldens/` or
    `Tests/CumulusViewTests/CompiledGoldens/` may be modified. If
    `directive-for` or `codegen-switch` moved, the `closeTag()` reset is
    missing.
11. **The join in codegen.** `emit(keyword:)` for `.if`/`.else` and loops,
    `emit(_ branch:)` with `entry` + `inout join`, the switch join inside
    `emit(_ nodes:…)`, `needsQuotes` on `.ambiguous`, `requireValueEnds` on
    scalars, the two helpers. Step 9's tests now pass. Repeat the `git
    status` check — this is the step most likely to move a golden if the
    implicit-empty-arm rule is applied to `@switch` by mistake or the
    first-case `positioned` rule is lost.
12. **The two new fixtures.**
    `Goldens/diagnostic-ambiguous-attribute-arms/input.html`:

    ```html
    <!-- props: external: Bool, path: String — deliberately broken: the @if arms leave the tag in different places -->
    @template(external: Bool, path: String)
    <a @if external { href="https://example.com/ } @else { href=/local/ }{ path }">link</a>
    ```

    Regenerate; delete the `expected.tokens`/`expected.ast` update mode
    writes (step 6's rule); read the diagnostic: the new message, at line 3
    and the column of the `{` before `path`.
    `Goldens/codegen-conditional-attribute-value/input.html`:

    ```html
    <!-- props: tag: Tag — an @if that supplies one of two whole values for an attribute; each arm quotes its own -->
    @template(tag: Tag)
    <a href=@if tag.isNew { { tag.path } } @else { { tag.slug } }>{ tag.name }</a>
    ```

    Regenerate and read the `.swift` by hand: after `buffer.raw("…<a href=")`
    each arm is `buffer.raw(" \"")`, its `buffer.text(…)` under a pragma
    pair, then `buffer.raw("\" ")`; after the `}` comes `buffer.raw(">")`.
    Copy into `CompiledGoldens/`, count 10 → 11, render test for both
    `isNew` values with the hostile `Tag` (Test Strategy).
13. **Docs.** `TemplateCodegen` header and `MarkupContext` header state the
    branch rule; Goldens README rows and paragraph; conventions skill
    sentence. Nothing in `docs/adr/`.
14. **The plan's own stale paragraph** is already corrected in this
    amendment (Risks, raw-text closer); no further doc edit.
15. **`/preflight`**, then the PR body names M0, quotes the step 10/11
    "no existing golden moved" checks, and links the review comment.

**Amendment 2 — the second re-run starts here.**

16. **Pin both defects before fixing either.** In `CodegenAttributeContextTests`
    add, each expecting `CodegenError.interpolationInAmbiguousContext(position: Self.position)`:
    `loopThatLeavesACommentOpenRefusesTheInterpolationAfterIt`
    (`[for i in xs { .text(" <!--><p x= ") }, .text("<!--"), .interpolation("y"), .text("-->")]`)
    and `loopThatLeavesAQuoteOpenRefusesTheAutoQuoteAfterIt`
    (`[for i in xs { .text("<a x='y\" z=\"") }, .text("'<b x="), .interpolation("y"), .text(">")]`),
    plus `whileTakesTheLoopRule` (the first shape with `.while`). Add
    `elementNameInterpolationIsRefused` (`[.text("<"), .interpolation("tag"), .text(">")]`,
    `[.text("</"), .interpolation("tag"), .text(">")]`,
    `[.text("<h"), .interpolation("level"), .text(">")]`) expecting
    `CodegenError.interpolationAsElementName(position: Self.position)` — add
    that case to `CodegenError` now (position, message, conformance row), so
    the tests compile. Add the positives:
    `neutralLoopLeavesTheContextWhereItEntered`
    (`[for i in xs { .text("<li>"), .interpolation("i"), .text("</li>") }, .interpolation("z")]`
    emits `buffer.text(z)` and no `\"` anywhere — note the `<li>` is
    balanced, and use `.text("<b ")` *with the trailing space* in any
    in-tag variant, because `<b` alone leaves the scanner in `tagName` and
    the body's first whitespace moves it to `tag`, which is non-neutral) and
    `lessThanFollowedBySpaceIsText` (`[.text("a < "), .interpolation("b")]`
    emits plain `buffer.text(b)`). Add the `MarkupContextTests` rows and
    tests listed in Files to Touch. `swift build --build-tests` passes;
    `swift test` must show the three loop tests and the element-name test
    **failing** (the reproductions compile today) and the positives passing.
17. **`MarkupContext`.** `Scan.unknown`, `State.elementName`, the mapping,
    `static let unknown`. `bin/check`, then the mechanical check: `git status
    --porcelain -- Tests/CumulusTemplatesTests/Goldens Tests/CumulusViewTests/CompiledGoldens`
    prints **nothing** (check mode, no `CUMULUS_UPDATE_GOLDENS`). If any
    `expected.*` shows ` M`, the `.elementName` mapping caught a fixture
    input this plan's grep said does not exist — stop and report which.
18. **The loop rule and `needsQuotes`.** Decision 7's branch in
    `emit(keyword:)`; `case .elementName` in `needsQuotes`; the `switchJoin`
    comment. Step 16's failing tests now pass;
    `loopBodyThatMovesTheMarkupWithoutInterpolatingCompiles` still passes
    (its body is non-neutral and it is followed by no interpolation — that is
    now the *poison-without-consumer* positive; add one line to its doc
    comment saying so). Repeat the step 17 `git status` check — this is the
    step that moves `directive-for` if `isSubset` is inverted.
19. **The two fixtures.** `Goldens/diagnostic-ambiguous-after-loop/input.html`:

    ```html
    <!-- props: xs: [String], y: String — deliberately broken: the loop body leaves a comment open, so a second pass moves the markup -->
    @template(xs: [String], y: String)
    @for i in xs { <!--><p x= }<!--{ y }-->
    ```

    `Goldens/diagnostic-interpolation-as-element-name/input.html`:

    ```html
    <!-- props: tag: String — deliberately broken: the element name is an interpolation -->
    @template(tag: String)
    <{ tag }>hello</{ tag }>
    ```

    Neither comment contains a brace or an `@`-keyword (process note 1).
    `CUMULUS_UPDATE_GOLDENS=1 swift test`; **delete the `expected.tokens` and
    `expected.ast`** update mode writes for both (process note 2, step 6's
    rule); read both `expected.diagnostics`: the loop one is the Amendment 1
    message at line 3, the `{` before `y` (column 32 by count — trust the
    file); the element-name one is the new message at `3:2`. Then `git
    status --porcelain -- Tests/CumulusTemplatesTests/Goldens` must show
    exactly two `??` directories and nothing else — no ` M` on any existing
    fixture.
20. **Docs.** `MarkupContext` header, `TemplateCodegen` header,
    `CodegenError` type doc, Goldens README (rows, count, paragraph),
    conventions skill (two bullets). Nothing in `docs/adr/`.
21. **`/preflight`**, then commit **staging explicit paths** — the files in
    Files to Touch and this plan — never `git add -A` / `commit -a`, so no
    `.claude/agent-memory/issue-reviewer/**` file rides along (pass-2 nit 4).
    The PR body names M0, quotes the step 17/18/19 "no existing golden moved"
    checks and the final
    `git diff master...HEAD --name-only --diff-filter=M -- Tests/CumulusTemplatesTests/Goldens Tests/CumulusViewTests/CompiledGoldens`
    (must list only `Goldens/README.md` and `CompiledGoldens/Models.swift`,
    as pass 2 verified), links both review comments, and lists the two
    process notes as follow-ups to file against #8/#15.

## Test Strategy

Swift Testing only. `CumulusTemplatesTests` keeps `@testable import
CumulusTemplates` and must not link `CumulusView`; `CumulusViewTests` gets
the render half. No Mongo, no goldens for `.html` (stage awaits #10).

**`Tests/CumulusTemplatesTests/MarkupContextTests.swift` —
`@Suite("Markup context")`**, table-driven `@Test(arguments:)` over
`(text, expectedState)`:

- `"<p>hello"` → `text`; `"<a href="` → `attributeValueStart`;
  `"<a href= "` → `attributeValueStart` (whitespace survives);
  `"<a href=\""` → `quotedValue("\"")`; `"<a title='"` → `quotedValue("'")`;
  `"<a href=\"x\""` → `tag`; `"<a href=foo"` → `unquotedValue`;
  `"<a href=foo "` → `tag`; `"<a>"` → `text`; `"<br/>"` → `text`;
  `"</a"` → `tag`; `"<!DOCTYPE html>"` → `text`; `"<!-- <a href="` →
  `comment`; `"<!-- x --> "` → `text`; `"<script>if (a<b) x="` →
  `rawText`; `"<script>x</SCRIPT>"` → `text` *(Amendment 1: replaces the
  `"<SCRIPT>"` row, which the lexer can never produce — a capitalised tag is a
  component)*; `"<script>x</script><a href="` → `attributeValueStart`;
  `"<style>.a\\{color:red\\}</style>"` → `text`; `"<p data-x='<a href='"`
  → `tag` (a `<` inside a quoted value is not a tag); `"<textarea>a < b"` →
  `text`.
- *(Amendment 1, CRLF)* `"<a href=foo\r\n"` → `tag`; `"<a href=\r\n"` →
  `attributeValueStart`; `"<a href=\"x\"\r\nclass="` → `attributeValueStart`.
- `scanIsIncremental` becomes parameterised over `(first, second, expected)`:
  `("<a hr", "ef=", .attributeValueStart)`,
  `("<script></scr", "ipt>", .text)` *(Amendment 1 — the split raw-text
  closer, deliberately detected)*, `("<!-", "- x -->", .text)`; each asserts
  the split scan equals the whole scan and equals `expected`.
- *(Amendment 1, the join)* `unionOfEqualContextsHasOneState`: `<p>x</p>`
  and `<div>y</div>` union to a context whose `state == .text` and which
  `== MarkupContext()` after scanning nothing more — this is the
  `closeTag()` reset pin. `unionOfDisagreeingContextsIsAmbiguous`:
  `<a href="` ∪ `<a href=` → `.ambiguous`. `ambiguityResolvesOnReconvergence`:
  the previous union, then `scan("y\">")` → `.text`.
  `subsetIsByPath`: `<p>x</p>`-context `isSubset(of:)` a fresh context is
  `true`; `<a href=`-context is `false`.

**`Tests/CumulusTemplatesTests/CodegenTests.swift` —
`@Suite("Codegen attribute context")`**, hand-built `TemplateNode` arrays
(the `CodegenDirectiveTests` idiom; every node shares `Self.position`, so
assertions pin the *case*, and position equality is trivially true):

- `unquotedAttributeIsQuoted`, `whitespaceAfterEqualsIsKept`,
  `closingQuoteFlushesAloneAtBlockEnd`, `quotedAttributeIsUntouched`,
  `textInterpolationIsUntouched`,
  `interpolationInAttributeNamePositionIsRejected`,
  `interpolationInPartialUnquotedValueIsRejected`,
  `unquotedValueFollowedByTextIsRejected`,
  `unquotedValueFollowedByInterpolationIsRejected`,
  `unquotedValueMayEndTheBlock`, `selfClosingTailIsAccepted`,
  `scriptContentIsNotATag` — *(done, unchanged)*.
  `closingQuoteFlushesAloneAtBlockEnd` doubles as the pin that a
  tag-straddling `@if` whose arm is `.tag → .tag` still compiles.
- *(Amendment 1 — the review's reproductions, pinned so they cannot return)*
  - `mismatchedArmsBeforeAnInterpolationAreRefused`:
    `[.text("<a"), if x { .text(" href=\"https://x/ ") } else { .text(" href=/local/ ") }, .interpolation("path"), .text("\">")]`
    throws `interpolationInAmbiguousContext`.
  - `emptyArmAgainstAnAttributeStartIsRefused`:
    `[.text("<a "), if x { } else { .text("href=") }, .interpolation("y"), .text(">")]`
    throws `interpolationInAmbiguousContext` — the auto-quote misfire.
  - `loopThatOpensAQuoteRefusesTheInterpolationAfterIt`:
    `[for i in xs { .text("<b title=\"") }, .interpolation("y"), .text("\">")]`
    throws `interpolationInAmbiguousContext`.
  - `loopBodyThatMovesTheMarkupAndInterpolatesIsRefused`:
    `[.text("<b"), for i in xs { .text(" title=\""), .interpolation("y") }]`
    throws `interpolationInAmbiguousContext` — the second-iteration hazard.
  - `ifWithoutElseJoinsTheEmptyArm`:
    `[.text("<a"), if x { .text(" href=\"") }, .interpolation("y")]` throws;
    the same with `else { .text(" href=\"") }` compiles (both arms agree).
  - `elseIfChainWithoutTerminalElseJoinsTheEmptyArm`:
    `[.text("<a"), if x { .text(" href=\"") } else if y { .text(" href=\"") }, .interpolation("z")]`
    throws.
  - `switchArmsAreJoined`: a `@switch` whose `@case` arms are
    `.text(" href=\"")` and `.text(" href=")` followed by an interpolation
    throws; with both arms `.text(" href=\"")` it compiles and no implicit
    empty arm is added.
  - `alternativeWholeValuesInsideArmsAreQuoted`:
    `[.text("<a href="), if x { .interpolation("a") } else { .interpolation("b") }, .text(">")]`
    compiles; `appendCount == 6` (`<a href=`, then `"` / `"` per arm, then
    `>`), and both `buffer.text(a)` and `buffer.text(b)` are each preceded
    and followed by `buffer.raw("\"")`.
  - `mismatchedArmsWithoutAnInterpolationCompile`: the first reproduction
    minus the interpolation compiles — disagreement alone is not diagnosed.
  - `reconvergedArmsAreNotAmbiguous`:
    `[.text("<a"), if x { .text(" href=\"") } else { .text(" href=") }, .text("y\">"), .interpolation("z")]`
    compiles and emits plain `buffer.text(z)`.
- *(Amendment 1 — CRLF)* `unquotedValueEndsAtCRLF`:
  `[.text("<input value="), .interpolation("x"), .text("\r\n  class=\"y\">")]`
  compiles and the run after `x` is `buffer.raw("\"\r\n  class=\"y\">")`.
  `crlfInsideATagIsWhitespace`:
  `[.text("<a href=foo\r\nclass="), .interpolation("y"), .text(">")]`
  compiles and quotes `y`. `selfClosingTailIsAccepted` gains the argument
  `"\r\n/>"`.
- `attributeErrorsAreDiagnostics` gains
  `CodegenError.interpolationInAmbiguousContext(position:)`.

**Golden fixtures (`GoldenTests`)** — the four directories from steps 1–6
(unchanged) plus the two from step 12, run by the existing parameterised
test. `codegen-conditional-attribute-value` pins `tokens`, `ast`, `swift`;
`diagnostic-ambiguous-attribute-arms` pins `diagnostics` only.

**`Tests/CumulusViewTests/CompiledGoldenTests.swift`**

- Parity: discovery picks up the new copy; `expectedMirroredCount == 11`.
- `@Suite("Compiled goldens render")` — *(done)* `stringAndSafeHTMLDiverge`,
  `nilOptionalRendersNothing`, `unquotedAttributeIsQuotedAndEscaped`,
  `conditionalAttributeClosesItsQuoteInsideTheBlock`; *(Amendment 1)*
  `eachArmQuotesItsOwnAttributeValue`: `hostileTag` with `isNew: true`
  renders `<a href= "/t/x y" >…</a>`; `isNew: false` renders
  `<a href= "&lt;s&gt;" >…</a>`; neither contains ` onmouseover` after a
  space outside quotes (assert the exact `<a …>` prefix, as the existing
  tests do).

**Amendment 2 — `MarkupContextTests`** (same suite, same idioms):

- `scans` rows: `("<", .elementName)`, `("</", .elementName)`,
  `("<h", .elementName)`, `("a < ", .text)`; **the existing `("</a", .tag)`
  row becomes `("</a", .elementName)`** — a unit expectation, not a golden,
  and the plan's deliberate remap (Decision 8).
- `unknownIgnoresEveryScalarAndStaysAmbiguous`: `MarkupContext.unknown`
  reports `.ambiguous`; after `scan("</p><a href=\"")` still `.ambiguous`;
  `!unknown.isSubset(of: MarkupContext())` and
  `unknown.isSubset(of: .unknown)`.
- `unionWithUnknownIsAmbiguous`: `MarkupContext().union(.unknown).state == .ambiguous`,
  and it stays so after `scan("<p>x</p>")` — the `@if`-around-a-bad-loop case.

**Amendment 2 — `CodegenAttributeContextTests`** (hand-built AST, `Self.position`):

- Refused with `interpolationInAmbiguousContext`:
  `loopThatLeavesACommentOpenRefusesTheInterpolationAfterIt` (reviewer's
  first reproduction — the clearer one, and the fixture's twin),
  `loopThatLeavesAQuoteOpenRefusesTheAutoQuoteAfterIt` (the second — pins
  that the *auto-quote* path is poisoned too, not only plain emission),
  `whileTakesTheLoopRule`.
- Refused with `interpolationAsElementName`: `elementNameInterpolationIsRefused`
  over `<`, `</` and `<h` prefixes (parameterise or three `#expect(throws:)`).
- Positives: `neutralLoopLeavesTheContextWhereItEntered` (plain
  `buffer.text(z)` after `@for i in xs { <li>{ i }</li> }` — the reviewer's
  requested positive; assert `!swift.contains("\\\"")`),
  `lessThanFollowedBySpaceIsText`,
  and the existing `loopBodyThatMovesTheMarkupWithoutInterpolatingCompiles`
  now doubles as "poison with no consumer compiles".
- `attributeErrorsAreDiagnostics` gains
  `CodegenError.interpolationAsElementName(position:)`.

**Amendment 2 — golden fixtures (`GoldenTests`)**: `diagnostic-ambiguous-after-loop`
and `diagnostic-interpolation-as-element-name`, both `expected.diagnostics`
only. Both reproductions are pinned as goldens *and* unit tests on purpose:
the unit tests pin the case with a hand-built tree; the fixtures pin the
message and the position through the real lexer (`<!--` and `<{` are shapes
the lexer, not the emitter, decides how to tokenise) and give #8 a formatted
transcript of every `CodegenError` case, which is the corpus convention the
three existing `diagnostic-*` codegen fixtures set. The element-name fixture
does not conflict with the no-golden-moves rule: it is a new directory and
its message is a new case, so nothing existing is rewritten.

**No compiled-corpus change**: neither fixture compiles, so
`Tests/CumulusViewTests/**` is untouched and `expectedMirroredCount` stays 11.

**What changes in existing tests, and why it is not a regression:** the
`"<SCRIPT>"` row is replaced by a reachable spelling; `scanIsIncremental`
becomes parameterised with its original case as the first row;
`expectedMirroredCount` moves only because a copy is added; *(Amendment 2)*
the `("</a", .tag)` row moves to `.elementName` because the plan now names
that position, and `loopBodyThatMovesTheMarkupWithoutInterpolatingCompiles`
keeps passing under the poison rule because nothing consumes the poison.
**No existing golden, compiled copy, or diagnostic message changes.** The
step 10/11 and 17/18/19 `git status` checks are the proof; if any
`expected.*` or `CompiledGoldens/*.swift` shows as modified, stop — either
the `closeTag()` reset is missing, the implicit empty arm was applied to
`@switch`, the first-case `positioned` rule was lost, or *(Amendment 2)*
`isSubset` is inverted in the loop branch or a fixture input has `<` directly
before an interpolation.

**Not tested in-repo:** the compile-time negatives that #14 already verified
by hand (`raw(String)`, `text(Post())`). Nothing in this issue adds a new one.

## Non-Goals

- **No change to `Sources/CumulusView`.** Not a new overload, not an
  attribute-context escaper, not a `text(attribute:)` spelling, not a
  visibility change — `raw(String)` no longer exists. The issue-14 plan chose
  the split so #5 never reopens the runtime file; honour it.
- **No lexer, token, or AST change.** No `interpolation(context:)` payload,
  no attribute token for ordinary tags, no HTML tag scanning in the lexer.
  If the scanner seems to need a token it does not have, stop and say so.
- **No auto-quoting of anything but a whole single-expression value.**
  `href={ a }{ b }` and `href={ base }/x` are errors with a message that says
  to quote, not clever multi-part quoting.
- **No attribute-name-position support** (`<div { attrs }>`), not even for
  `SafeHTML`. Nothing in M0–M1 needs it; if the M2 form builder does, that is
  a gap issue and probably a component, not an interpolation.
- **No JavaScript/CSS-context escaping** inside `<script>`/`<style>`. The
  scanner's `rawText` state exists only to avoid false `tag` detection; an
  interpolation there is HTML-escaped exactly as ERB would. Document, do not
  extend.
- **No URL-scheme filtering** (`javascript:` in `href`). Rails does not do it
  in `<%= %>` either; that is a helper-layer concern for the milestone that
  ports link helpers.
- **No HTML sanitizer** producing `SafeHTML` from user rich text — the issue
  says so; PRD §6 tracks it for M5.
- **No `expected.html` stage, no harness change.** #10.
- **No ADR edit.** If the reviewer wants the quoting rule in an ADR, that is
  a separate short record, not an amendment made in this PR.
- **No fixing the harness quirk** that update mode writes `expected.tokens`
  / `expected.ast` for a fixture rejected at codegen. Delete the files by
  hand (steps 6 and 12) and mention the quirk in the PR body as a #8/#15
  nicety.
- **No edits to existing fixture inputs** and no refresh of any existing
  `expected.swift`. Add fixtures; never bend the corpus to a new rule.
- *(Amendment 1)* **No diagnosing arm disagreement by itself.** An `@if`
  whose arms leave the tag in different places but is followed by no
  interpolation before the paths reconverge compiles, however ugly. Refusing
  it would be a new rule with no Prose need and would invite golden churn.
- *(Amendment 1, corrected by Amendment 2)* **No fixpoint over the path set
  for loops** — no dry-run re-scan of the body from its exit state, no
  scan-only second walker, no iteration cap. Amendment 1's claim that the
  in-body guard was "complete for safety" was wrong (it left the post-loop
  context under-approximated); Decision 7's poison rule is complete, and its
  only false positives are non-neutral loop bodies, which render mismatched
  markup by construction. If a real Prose view trips it, file a gap issue.
- *(Amendment 1)* **No change to the two existing messages**, even though
  "for a conditional attribute use @if" could be sharper. Sharper wording
  moves a golden; the new case carries the arm-specific remedy.
- *(Amendment 1)* **No `.declaration` / `<!DOCTYPE { x }>` refusal** and no
  CDATA state. A declaration reports `.text`; the escaper removes `>`, so it
  is safe; note it in `State.text`'s doc and move on.
- *(Amendment 2)* **No cap on the number of candidate paths.** Growth is
  `2^k` only for `k` chained `@if`s that each append to an *open element
  name*, it is compile time on the author's own build, and no Prose view
  comes within orders of magnitude. If one is ever wanted, the shape is two
  lines in `dedupe()` — past N paths replace the set with `.unknown` — and the
  poison path from Decision 7 makes that sound; do not add it now.
- *(Amendment 2)* **No smarter position for the in-body loop diagnostic.**
  `firstInterpolation(in:)` reports the first interpolation in source order,
  which may not be the one a second pass would misplace (`@for … { { a }<b title=" }`
  reports `a`). The message says why and the remedy is the same; a precise
  position needs the second walker. Keep the heuristic.
- *(Amendment 2)* **No reword of `interpolationInsideTag`** to cover element
  names; the fourth case carries that remedy.
- *(Amendment 2)* **No `.gitignore` entry for `.claude/agent-memory/`.** The
  agent memories are project-scoped and versioned *on purpose* — the plan
  commits on this very branch carry the planner's memory files, and the
  reviewer updated its own file for pass 2. The pass-2 nit is a staging
  problem (`3ba9120` swept the reviewer's file in), fixed by step 21's
  "stage explicit paths" rule; a repo-wide rule belongs in CLAUDE.md's
  workflow section and is out of scope for #5's implementer.
- *(Amendment 2)* **No fix for the two process traps, a third time.** (1) An
  `@`-keyword or a brace inside a fixture's leading HTML comment is lexed as
  a directive or interpolation — the README warns, nothing enforces; a
  harness self-test or a lexer-level "comment text is inert" rule is #8/#15
  territory. (2) `GoldenRunner.update` writes `expected.tokens`/`expected.ast`
  for `diagnostic-*` fixtures rejected at codegen. Both are named in the PR
  body as follow-ups to file; neither is touched here.

## Risks

- **A false positive in the context scanner silently re-shapes a page.**
  `x<y` in element text, or a `<` followed by a letter inside a `<pre>`,
  puts the scanner in `tag` state until the next `>`, and an interpolation
  in that window becomes an error (never a silent quote — quotes are only
  inserted after `=`, and only when the next sibling is a delimiter, so the
  worst false positive is a diagnostic, not wrong output). Step 4's
  no-golden-moved check and the `html-passthrough` / `codegen-literal-escapes`
  inputs are the guard; the `scriptContentIsNotATag` test pins the
  `<script>` case specifically.
- **Two accepted documents show the unquoted shape and none shows the rule.**
  The issue body and the conventions skill write `href={ tagPath(tag) }`;
  ADR 0002 is silent. If the reviewer rules that codegen must not rewrite
  markup, Decision 1's fallback (diagnose instead of quote) is a one-branch
  change — but it must be decided before `codegen-attribute-interpolation`
  is blessed, or the golden pins the wrong policy. *(Settled: auto-quote.)*
- **`#sourceLocation` bookkeeping around the inserted quote.** The seeded
  `"` merges into the next `raw`, which sits under no pragma; the
  interpolation keeps its own pair. No line moves, but the implementer should
  eyeball the `if`-body case in the golden where the lone `buffer.raw("\"")`
  precedes the block's closing brace.
- **Message text is #8's product.** All three messages will be re-read when
  #8 formats diagnostics with snippets; keep them one sentence, no trailing
  period, in the `LexError` house style, so #8 changes formatting and not
  wording.
- **`Models.swift` now imports `CumulusView`.** It already lives in a test
  target that depends on it; the only risk is a name clash with a future
  stub, and `SafeHTML` is the only framework type it names.
- **The `rawText` closer is matched across text runs, deliberately.**
  *(Amendment 1 corrects the original paragraph, which said the match was
  per run and a split `</scr{ y }ipt>` was not detected. It is detected: the
  scanner carries `matched` in its state, so `<script>x</scr{ y }ipt><a href={ z }>`
  leaves raw text after `ipt>` and auto-quotes `href` — verified by the
  reviewer. Do not "fix" the scanner backwards.)* The `scanIsIncremental`
  row `("<script></scr", "ipt>", .text)` pins it.
- *(Amendment 1)* **`Path` equality is the join's correctness.** If any
  scanner field is left stale after leaving a tag, equal-behaving paths
  compare unequal, the loop rule fires on every ordinary `@for`, and the
  first symptom is `directive-for`'s golden moving. The `closeTag()` reset
  and `unionOfEqualContextsHasOneState` are the guards; if a future scanner
  field is added, it must be reset on the same boundary.
- *(Amendment 1, corrected by Amendment 2)* **Amendment 1's own loop rule was
  also underspecified.** It closed the second-iteration hole *inside* the body
  but kept `entry.union(body)` as the state *after* the loop, which is only
  right when the body is neutral. Decision 7 replaces it. The lesson for #6/#7
  and later: a rule for state carried through a loop must be stated as a
  closure over all iteration counts, and "one pass" reasoning must be called
  out as such.
- *(Amendment 1)* **`href=@if … {{ a }}@else{{ b }}/posts>` still compiles.**
  Each arm quotes its own value and `/posts` lands in tag position as junk
  attribute names — the same silent-but-safe class as the already-accepted
  `<a @if x { href={ y } }/posts>`; the data is quoted, no injection. Not
  new, not addressed.
- *(Amendment 1)* **`{{` lexing in the new fixture.** `@if tag.isNew { { tag.path } }`
  relies on the lexer reading the first `{` as the block opener and the
  second as an interpolation; the reviewer ran that shape through the
  pipeline, and `directive-if-else` proves `} @else` attaches. If the
  regenerated `expected.ast` shows anything but one interpolation per arm,
  the fixture spelling — not the join rule — is wrong.
- *(Amendment 1)* **Scalar iteration changes one payload type.** If
  `State.quotedValue(quote:)` is switched to `Unicode.Scalar`, the existing
  `MarkupContextTests` rows still compile (`"\""` literals convert), but keep
  `Character` unless there is a reason not to — it is the smaller diff.
- *(Amendment 2)* **Poison propagates to the end of the file, and the
  diagnostic lands at the first later interpolation, not at the loop.** A
  non-neutral loop inside an `@if` arm, or inside another loop, poisons
  everything after the enclosing directive too. That is correct — the markup
  really is unknowable — but the author sees an error possibly many lines
  below the cause, with a message that names loop iterations. Acceptable for
  a template that is broken by construction; #8's snippet formatting will
  help. If it ever bites a real view, the fix is a payload carrying the
  loop's position, which is #8's format change, not a new rule.
- *(Amendment 2)* **A loop entered in `tagName` state is non-neutral.**
  `<b@for i in xs { a }>`-style templates (no whitespace between the name and
  the directive) grow the element name per iteration and are poisoned. Real
  templates always have the whitespace (`<b @for`), which puts the scanner in
  `.tag` before the body, so ordinary attribute loops are neutral. Unit tests
  must spell the prefix `"<b "` with the space, or they test the wrong thing.
- *(Amendment 2)* **`Scan` gains a case, and `state`'s switch is exhaustive.**
  Adding `.unknown` and remapping three cases to `.elementName` is a
  compile-time-checked change; the risk is a missed `consume` branch (`.unknown`
  must return, never fall to `.text`). `unknownIgnoresEveryScalarAndStaysAmbiguous`
  pins it.
- *(Amendment 2)* **`elementName` must not leak into `@if` joins as a new
  disagreement.** Two arms that both end inside a tag name with different
  names (`@if x {<a}@else{<b}`) were unequal paths already (`tagName`
  differs) and still are; nothing about their `State` mapping changes the
  dedup key. The pass-2 probe `@if x {<a}@else{<b} href={ z }>` must still
  compile — add it as `differentTagNamesRejoinAtTheFirstAttribute` if it is
  not already in the suite.

## Complexity Assessment

**medium** — the security-sensitive half (the overload set, the
`StaticString` fence, byte-level escaping) shipped and was tested under #14,
and codegen already emits the one spelling that policy needs; what remains is
a ~100-line internal state machine with a fully enumerable set of states, two
diagnostics, four fixtures and two compiled copies, none of which touches a
public type or a golden format. The `complexity:high` label reflects the
rubric routing security-adjacent work to `high`, and the *review* should
still be at that level — the decision to insert quotes is a policy choice
with an ADR-coverage caveat — but the implementation is not.

**Resolved at the plan gate (2026-09-09):** the issue was relabelled
`complexity:high` -> `complexity:medium`. Build still routes to opus
(`complexity:medium` + `area:templates`); review stays at high rigor.

**After Amendment 1:** still medium. The join is ~60 lines across two files
(a path-set wrapper and three arm sites in the emitter), the scalar switch is
mechanical, and the state space is small enough to enumerate in tests; the
part that needs care is the invariant that no existing golden moves, and the
plan gives the implementer a mechanical check for it at two steps.

**After Amendment 2:** still medium, and smaller than Amendment 1. The loop
rule is a five-line rewrite of one branch plus a new enum case that ignores
input; the element-name fix is a three-case remap, one `State`, one
`CodegenError` case and one `needsQuotes` arm. What needs care is the same
invariant as before — no existing golden moves — and the plan gives the
implementer the mechanical check at steps 17, 18 and 19. The reason this
amendment exists at all is that Amendment 1 reasoned about one loop pass;
the path-sensitive rule it added was right for `@if` and wrong for loops.
