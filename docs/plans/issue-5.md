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

> **Amendment 3 (2026-09-16) — the scanner is rebuilt on the WHATWG tokenizer,
> not on intuition; html5lib is the acceptance bar.** Amendment 2 was built as
> `e905c0d` and review pass 3 confirmed the loop rule, the poison path and the
> element-name refusal are sound (a 40k-template fuzz found 0 scanner-oracle
> hits; a Prose-style page compiles with no false refusal). Pass 3 then ran the
> rendered output of every compiling fuzz template through **html5lib**, a
> spec-compliant HTML5 parser, and found four classes where a template that
> compiles puts an escaped runtime `String` into an unquoted attribute value
> as a browser reads it. **All four are in the scanner grammar `aae62c1`
> introduced — they predate both earlier amendments and both passes missed
> them.** All four need malformed template markup, the standard the maintainer
> already chose to fix for `<{ tag }>` and the loop shapes:
>
> 1. `<!{ x }` / `<!-{ x }`: `declarationOpen`/`commentStartDash` map to
>    `.text`, so the runtime string decides whether `<!--` forms. Same class
>    as `<{ tag }>`.
> 2. `<!-->`, `<!--->`, `--!>`: each ends a comment in every browser; the
>    scanner stays in `.comment`, so nothing after it is quoted. 113 of the
>    115 distinct fuzz injections.
> 3. `=` with no attribute name (`<a ={ z }>`, `<a={ z }>`, `<a/={ z }>`,
>    `<a x="y"={ z }>`): codegen inserts quotes, a browser reads the `=` as an
>    attribute *name*, the quotes become name characters, and the value's
>    first space injects.
> 4. `</` + non-letter and `<?`: a browser opens a bogus comment to the next
>    `>`; the scanner falls to text and is lured into `rawText`/`comment` by a
>    `<script>` or `<!--` inside it.
>
> **Why case-by-case patching failed three times.** `MarkupContext` was
> written as "enough HTML to tell an attribute value from element text" —
> an informal subset of the tokenizer in WHATWG HTML §13.2.5, drawn from what
> its author remembered of HTML. Each round fixed the states the reviewer's
> probe reached and left the rest of the grammar as it was; each next round
> reached a neighbouring state. The holes share one shape: **the scanner is in
> a state that ignores `<` (comment, raw text, a quoted value, or a `.text`
> that is really an unfinished prefix) while the browser is in data state or
> inside a tag**, so codegen either emits plain where a browser wants quotes
> or inserts quotes where a browser reads attribute-name characters. That
> shape cannot be closed one state at a time; it is closed by making every
> scanner state correspond to a named tokenizer state, and by never letting a
> single path stand for a position the tokenizer itself cannot decide without
> the tree builder.
>
> **Anchoring to the spec found more of the same class.** Doing the
> correspondence for this amendment (Decision 9) turned up five further
> instances that html5lib confirms inject *today* and that the pass-3 fuzz
> could not reach because its fragment set has no `<svg>`, `<textarea>`,
> `<title>` or `<![CDATA[`: `<svg><script>…` and `<svg><style>…` (in foreign
> content a browser never enters script data or RAWTEXT, so `<script><b
> href={ z }></script>` inside inline SVG renders a real `<b>`); `<textarea>`
> and `<title>` (RCDATA — the scanner does not model them, and a `"` inside
> one leaves it in `quotedValue` while the browser leaves the element at
> `</textarea>` and reads the next tag); script-data double escaping
> (`<script><!--<script></script>…</script>` — the first `</script>` does not
> end the script in a browser; it does for the scanner); `<![CDATA[ … ]]>` in
> foreign content (runs to `]]>`, not `>`); and the early raw-text closer
> (`</scripts>` closes the scanner's raw text and not the browser's). The
> reproductions are listed in Decision 9's table and become failing tests in
> step 22. The maintainer's direction was "fix all four"; this amendment
> fixes all nine, because they are one class and a fourth round on the
> remaining five is the outcome this amendment exists to prevent.
>
> **The shape of the fix** (Decisions 9–12): `MarkupContext.Path.Scan` is
> rebuilt with one case per tokenizer state it models, named after that state
> and carrying a doc table a reviewer can check against the spec; where the
> tokenizer's next state depends on the *tree builder* (does this `<script>`
> switch the tokenizer into script data, or is it inside inline SVG?), the
> path **forks** and the existing join machinery refuses an interpolation the
> two models would treat differently; ambiguity becomes a question about the
> *emission* the paths want (plain / quoted / refuse), not about the `State`
> names, so `<title>{ title }</title>` and Prose's `var mode = '{ theme }'`
> inside `<script>` keep compiling exactly as they do today. Unfinished
> `<!`/`<!-`/`<![CDATA` prefixes refuse with a new diagnostic; region
> disagreement refuses with a second new one; everything else routes to an
> existing case whose remedy is correct for it. The acceptance bar is no
> longer "the reviewer's probe found nothing": the build stage ends with the
> reviewer's html5lib harness — copied to `tools/review/html5-oracle/` and
> committed as a review-time tool, never a CI or `Package.swift` dependency
> (Decision 12) — re-run with **0 hits** on the fuzz, the pass-3
> reproductions and the five new ones.
>
> Two statements in the pass-2 fixture and README are corrected in place:
> `<!-->` does not "leave a comment open", it closes one at once, and the
> `diagnostic-ambiguous-after-loop` body is non-neutral because it ends
> inside a tag, not inside a comment. The fixture's `expected.diagnostics`
> is byte-identical after the change. The two process traps from Amendment 2
> (fixture comments with `@`-keywords or braces are lexed; update mode writes
> `expected.tokens`/`expected.ast` for `diagnostic-*` fixtures) are restated
> in Non-Goals and are still to be filed against #8/#15, not fixed here.
> Steps 1–21 are done and are not redone; the implementer starts at step 22.
> The Complexity Assessment is revised to **high**.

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

**After Amendment 3, "the context codegen consults" is the WHATWG tokenizer's
state, not the scanner author's model of it.** Every `Scan` case names the
tokenizer state it stands for (Decision 9); where the tokenizer's own next
state is decided by the tree builder — whether a `<script>`, `<style>`,
`<title>` or `<textarea>` start tag switches the tokenizer into a text
region, which it does in HTML content and never inside inline SVG or MathML —
the scanner keeps both possibilities as paths and refuses an interpolation the
two would treat differently (Decision 10). The question the join asks is
therefore no longer "do the paths report the same `State`?" but "do the paths
want the same *emission*?" (plain, quoted, or refuse) — which is what keeps
`<title>{ title }</title>` compiling. Where the tokenizer's next state depends
on a runtime string (`<!{ x }`), the interpolation is refused (Decision 11).
And "safe" is now demonstrated against a browser's parser, not against the
scanner's own opinion of itself (Decision 12).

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

*(Amendment 3 rewrites this table. `State` is what a single path reports;
after Amendment 3 codegen acts on `MarkupContext.verdict` — the emission every
path agrees on — and the `State` column here says what one path's state
contributes to that verdict. The "Entered by" column now names tokenizer
states; Decision 9 has the full correspondence.)*

| State | Entered by (tokenizer state, Decision 9) | One path here contributes… |
|---|---|---|
| `text` | start; `>` that closes a tag from any in-tag state except a quoted value; `>` that ends a comment (`-->`, `--!>`, `<!-->`, `<!--->`), a bogus comment or a DOCTYPE; `<` + non-letter in text (**data**) | **plain** `buffer.text(expr)` (unchanged) |
| `comment` | `<!--` (**comment start / comment / comment end dash / comment end / comment end bang**); *(Amendment 3)* `<?`, `</` + non-letter, `<!` + anything but `--`/`[CDATA[` (**bogus comment**, and every **DOCTYPE** state — all end at `>`) | **plain** — a browser is inside a comment or DOCTYPE, which only `>` ends, and the escaper removes `>` |
| `markupDeclaration` *(Amendment 3, new)* | `<!`, `<!-`, and `<![`…`<![CDATA` while the **markup declaration open** lookahead is unresolved | **refuse** with the new `interpolationInMarkupDeclaration` (Decision 11) — a runtime string must not decide whether a comment or CDATA section opens. Before Amendment 3 these reported `text` and `<!{ x }-->` was a silent injection |
| `rawText(closer)` | the `>` closing an opening `<script`, `<style`, `<xmp`, `<iframe`, `<noembed`, `<noframes`, `<noscript`, `<plaintext` (**RAWTEXT / script data**), `<title`, `<textarea` (**RCDATA**), or `<![CDATA[` (**CDATA section**) — *and the same `>` leaves a second path in `text`* (Decision 10: the switch is the tree builder's, not the tokenizer's); until the appropriate end tag `</name` followed by whitespace, `/` or `>`, or `]]>` for CDATA — matched across run boundaries. *(Amendment 3 adds the RCDATA/CDATA elements, the delimiter after the closer, and script-data escaping: inside `<script>`, `<!--` … `-->` and a nested `<script>` … `</script>` follow §13.2.5.18–31.)* | **plain** (unchanged — same as ERB; see Risks). Before Amendment 3 `</scripts>` closed the region and `<textarea>`/`<title>` were not regions at all |
| `tag` | whitespace after the tag name, `/`, or the end of an attribute value (**before attribute name / attribute name / after attribute name / after attribute value (quoted) / self-closing start tag**); until `>` | **refuse** `CodegenError.interpolationInsideTag` (Decision 3). *(Amendment 3: `=` in **before attribute name** — `<a ={ z }>` — starts an attribute *named* `=`, so it stays `tag` and refuses; before Amendment 3 it entered `attributeValueStart` and codegen's quotes became name characters)* |
| `elementName` *(Amendment 2)* | `<` or `</` in `text`, and the tag name that follows (**tag open / end tag open / tag name**) until whitespace, `/` or `>` — *(Amendment 3)* any other scalar continues the name, as §13.2.5.8 says, so `<a={ z }>` is refused here and not quoted | **refuse** `interpolationAsElementName` (Decision 8) |
| `attributeValueStart` | `=` after an attribute name (**before attribute value**); survives whitespace | **quoted** (Decision 1) |
| `unquotedValue` | a non-quote, non-whitespace character in `attributeValueStart` (**attribute value (unquoted)**); back to `tag` on whitespace, `text` on `>` | **refuse** `interpolationInsideTag` — a partial unquoted value (`href=/t/{ slug }`) cannot be quoted correctly |
| `quotedValue(quote)` | `"` or `'` in `attributeValueStart` (**attribute value (double-/single-quoted)**); to `tag` on the matching quote | **plain** (unchanged) |
| `ambiguous` *(Amendment 1)* | a join whose arms disagree; clears by itself when the candidate paths reconverge — **or** *(Amendment 2)* the `unknown` path a non-state-neutral loop leaves behind, which never clears — **or** *(Amendment 3)* the two paths a region-opening tag leaves behind, which reconverge at the region's end tag | reported by `state` when the paths' `State`s differ. What codegen does is decided by `verdict` (Decision 10): all paths plain → plain; all quoted → quoted; all refuse → that refusal; anything mixed → **refuse** with `interpolationInAmbiguousContext` (Decisions 6 and 7) or, when a region path is among the disagreeing paths and no path is `unknown`, the new `interpolationInTextElement` (Decision 11) |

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
Amendment 3 adds a **fifth** and **sixth**, `interpolationInMarkupDeclaration`
and `interpolationInTextElement`; Decision 11 argues each. Six cases is the
ceiling this plan expects: every refusing position the tokenizer has is now
named.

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
`CodegenError.interpolationAsElementName(position:)` for it. ~~`declarationOpen`,
`commentStartDash` and `declaration` keep reporting `.text` — `<!{ x }>` is
harmless, the escaper removes `>` and the bogus comment swallows text, as
`State.text`'s doc already says.~~ *(Struck by Amendment 3: that sentence was
wrong for the two prefix states. `<!{ x }-->` with `x = "foo"` renders
`<!foo-->`, a bogus comment that ends at its own `>`, and the `<a href={ z }>`
after it — which the scanner, believing itself inside `<!-- … -->`, left
unquoted — is a real tag. Only `declaration` (after `<!x`) is inert, because
a DOCTYPE or bogus comment ends at `>` and nothing else. Decision 11 refuses
the two prefix states.)*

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

**9. (Amendment 3) Every `Scan` case is a named WHATWG tokenizer state, and
the correspondence is a table in the code.** Written against
`MarkupContext.swift` at `e905c0d`. The spec is WHATWG HTML §13.2.5
("Tokenization"); section numbers below are as of the 2025 living standard
and *names* are what the doc comment must carry, because numbers drift when
the spec inserts a state. The implementer verifies every row against the
live spec while building, and `MarkupContext.Path.Scan`'s doc comment
carries this table (case → state name → what leaves it) so a reviewer checks
the code against the spec without this plan.

Transitions use the spec's vocabulary: *ws* is the five ASCII whitespace
scalars (`\t \n \f \r ` space), *alpha* is ASCII alpha, *close* means
`closeTag()` — which is where Amendment 3's fork happens (Decision 10).

| `Scan` case (new name) | Tokenizer state(s) | Leaves on | `State` |
|---|---|---|---|
| `data` | data (§13.2.5.1) | `<` → `tagOpen`. (`&` is ignored: the character-reference states §13.2.5.72–80 always return to the state that entered them and never change tag structure.) | `text` |
| `tagOpen` | tag open (.6) | `!` → `markupDeclarationOpen`; `/` → `endTagOpen`; alpha → `tagName` (opening); `?` → `bogusComment`; `<` → `tagOpen` (spec: emit `<`, reconsume in data — where `<` opens again); anything else → `data` | `elementName` |
| `endTagOpen` | end tag open (.7) | alpha → `tagName` (closing); `>` → `data` (missing-end-tag-name); **anything else — including `<` — → `bogusComment`** (the reviewer's suggested fix exempted `<`; the spec does not, and the reviewer's own `closing-lt-script` reproduction is the proof) | `elementName` |
| `tagName` | tag name (.8) | ws → `beforeAttributeName`; `/` → `selfClosingStartTag`; `>` → close; **anything else appends to the name** (Amendment 2's `isTagNameScalar` was narrower than the spec, which is why `<a={ z }>` reached `attributeValueStart`). The name is lowercased ASCII-only; closing tags carry `isClosingTag` | `elementName` |
| `beforeAttributeName` | before attribute name (.32) | ws → stay; `/` → `selfClosingStartTag`; `>` → close; **`=` → `attributeName`** (spec: unexpected-equals-sign-before-attribute-name — an attribute whose name starts with `=`); anything else → `attributeName` | `tag` |
| `attributeName` | attribute name (.33) | ws → `afterAttributeName`; `/` → `selfClosingStartTag`; `>` → close; `=` → `beforeAttributeValue`; anything else (including `"`, `'`, `<`) → stay | `tag` |
| `afterAttributeName` | after attribute name (.34) | ws → stay; `/` → `selfClosingStartTag`; `=` → `beforeAttributeValue`; `>` → close; anything else → `attributeName` | `tag` |
| `beforeAttributeValue` | before attribute value (.35) | ws → stay; `"` / `'` → `attributeValueQuoted(q)`; `>` → close (missing-attribute-value); anything else → `attributeValueUnquoted` | `attributeValueStart` |
| `attributeValueQuoted(q)` | attribute value (double-quoted) (.36), (single-quoted) (.37) | `q` → `afterAttributeValueQuoted`; nothing else leaves | `quotedValue(q)` |
| `attributeValueUnquoted` | attribute value (unquoted) (.38) | ws → `beforeAttributeName`; `>` → close; anything else (including `"`, `'`, `<`, `=`, backtick) → stay | `unquotedValue` |
| `afterAttributeValueQuoted` | after attribute value (quoted) (.39) | ws → `beforeAttributeName`; `/` → `selfClosingStartTag`; `>` → close; anything else → `beforeAttributeName` *and reconsume* (missing-whitespace-between-attributes — so `<a x="y"={ z }>` reaches `attributeName`, not a value) | `tag` |
| `selfClosingStartTag` | self-closing start tag (.40) | `>` → close; anything else → `beforeAttributeName` and reconsume (so `<a/={ z }>` reaches `attributeName`) | `tag` |
| `bogusComment` | bogus comment (.41); **also every DOCTYPE state (.53–.68)** | `>` → `data`; nothing else leaves | `comment` |
| `markupDeclarationOpen` | markup declaration open (.42), lookahead unresolved after `<!` | `-` → `commentOpenDash`; `[` → `cdataOpen(1)`; `>` → `data` (a bogus comment that ends at once); anything else → `bogusComment` (DOCTYPE and incorrectly-opened-comment both run to `>`) | `markupDeclaration` |
| `commentOpenDash` | (.42), after `<!-` | `-` → `commentStart`; `>` → `data`; anything else → `bogusComment` | `markupDeclaration` |
| `cdataOpen(matched)` | (.42), after `<![`, `<![C`, … `<![CDATA` — matching `[CDATA[` case-sensitively | next expected scalar → advance; the final `[` → **fork**: one path `rawText(closer: "]]>")`, one path `bogusComment` (Decision 10: CDATA sections exist only in foreign content, otherwise it is a bogus comment); `>` → `data`; any other mismatch → `bogusComment` | `markupDeclaration` |
| `commentStart` | comment start (.43) | `-` → `commentStartDash`; `>` → `data` (abrupt-closing-of-empty-comment — **`<!-->`**); anything else → `comment` | `comment` |
| `commentStartDash` | comment start dash (.44) | `-` → `commentEnd`; `>` → `data` (**`<!--->`**); anything else → `comment` | `comment` |
| `comment` | comment (.45); **comment less-than sign / bang / bang dash / bang dash dash (.46–.49) collapsed** | `-` → `commentEndDash`; anything else → stay | `comment` |
| `commentEndDash` | comment end dash (.50) | `-` → `commentEnd`; anything else → `comment` | `comment` |
| `commentEnd` | comment end (.51) | `>` → `data`; `!` → `commentEndBang`; `-` → stay; anything else → `comment` | `comment` |
| `commentEndBang` | comment end bang (.52) | `-` → `commentEndDash`; `>` → `data` (incorrectly-closed-comment — **`--!>`**); anything else → `comment` | `comment` |
| `rawText(region, …)` | RCDATA (.2, .9–.11), RAWTEXT (.3, .12–.14), script data (.4, .15–.31), CDATA section (.69–.71), PLAINTEXT (.5) | RCDATA/RAWTEXT/script: `</name` (ASCII case-insensitive, matched across runs as today) **followed by ws, `/` or `>`** — an *appropriate end tag* — → the closing tag's `beforeAttributeName` / `selfClosingStartTag` / close respectively (`</scripts>` no longer closes anything); script data additionally keeps `mode ∈ {plain, escaped, doubleEscaped}`: in `plain`, `<!--` → `escaped`; in `escaped`, `-->` → `plain` and `<script` + delimiter → `doubleEscaped`; in `doubleEscaped`, `-->` → `escaped` and `</script` + delimiter → `escaped` (not out); `</script` + delimiter leaves only from `plain` or `escaped`. CDATA: `]]>` → `data`. PLAINTEXT: never leaves in a browser; modelled with closer `</plaintext` — an early exit is safe because the browser never leaves the region, so nothing the scanner does after it can be read as a tag | `rawText(closer)` |
| `unknown` | *(no tokenizer state — Amendment 2's poison)* | nothing | `ambiguous` |

*Collapses, each justified:*

- **DOCTYPE (.53–.68) into `bogusComment`.** Every DOCTYPE state switches to
  data on `>` — including the quoted public/system identifier states, whose
  `>` is the abrupt-doctype-*-identifier error — and none goes anywhere
  else. html5lib confirms `<!DOCTYPE html PUBLIC "a>"> <b href=zz onxx=1>`
  puts `onxx` on `<b>`, i.e. the `>` inside the quotes ended the DOCTYPE.
  The two states are therefore the same region with the same terminator,
  and the scanner's only question is "where does it end".
- **Comment less-than-sign states (.46–.49) into `comment`.** They exist to
  raise nested-comment parse errors; on every scalar they reconsume in
  `comment`, `commentEndDash` or `commentEnd` exactly where the collapsed
  model already is (`<!--` inside a comment reaches `commentEnd` through
  `--`, and `>` then closes it in both models). html5lib: `<!-- <!--> <b
  …>` — the comment ends at `<!-->`, and the collapsed scanner agrees.
- **Script-data sub-states (.15–.31) into a mode plus matchers.** The
  seventeen states track four fixed strings; the collapsed model keeps the
  mode and a progress counter per string, reset on mismatch with the
  "restart if the mismatching scalar begins the string" rule the current
  closer matcher already uses. Path equality stays canonical (a counter is
  0 between matches), so a loop whose body is inside a `<script>` is still
  neutral. **This is modelled, not poisoned:** the alternative — poison the
  path on `<!--` inside script — would refuse every interpolation after an
  old-style `<script><!-- … //--></script>` block, and its diagnostic would
  say "which @if arm ran", which is untrue. Forty lines against the oracle
  is the cheaper debt.
- **Character references (.72–.80): ignored.** They return to their return
  state and change no structure. An `&` inside an unquoted value is a
  parse-error class the scanner refuses anyway.
- **EOF: not modelled.** The end of a sibling list is not EOF; the template
  as a whole is rendered into a page by #6's layout machinery, whose entry
  state for `@children` is that plan's decision (see Non-Goals).

*Reproductions this decision closes — each becomes a failing test in step
22, and each line is verified with html5lib (`onxx` as an attribute name, or
`zz…` as an element name, is the injection):*

| # | Template (`z = "zz onxx=alert(1)"`) | Today | After |
|---|---|---|---|
| 1 | `<!{ x }--> <a href={ z }>` (x = `foo`), `<!-{ x }-> …`, `<!{ x } > <a title="--> <b href={ z }>"` (x = `--`) | plain / injects | `interpolationInMarkupDeclaration` at `{ x }` |
| 2 | `<!--> <a href={ z }>`, `<!---> …`, `<!-- x --!> …` | plain (stuck in `comment`) / injects | quoted |
| 3 | `<a ={ z }>`, `<a/={ z }>`, `<a x="y"={ z }>` | quoted, quotes become name chars / injects | `interpolationInsideTag` |
| 3b | `<a={ z }>` | same | `interpolationAsElementName` (a browser's tag name is `a="zz`) |
| 4 | `</ <script><a href={ z }></script>`, `</<script>…`, `</1<!-- > <a href={ z }>`, `<? <script>…`, `<?<!-- > …` | plain / injects | quoted (bogus comment ends at the `>` of `<script>` / `<!-- >`) |
| 5 | `<svg><script><b href={ z }></script></svg>`, same with `<style>` | plain (`rawText`) / injects | `interpolationInTextElement` (fork: script-data path plain, data path quoted) |
| 6 | `<textarea><a x=" </textarea><b href={ z }> ">`, same with `<title>` | plain (`quotedValue`) / injects | `interpolationInTextElement` (RCDATA path plain, data path quoted… the paths disagree) |
| 7 | `<script><!--<script></script><a x="</script><b href={ z }>` | plain (`quotedValue`) / injects | `interpolationInTextElement` (script path: double-escaped, exits at the second `</script>`, then quoted; data path: comment, plain) |
| 8 | `<svg><![CDATA[ > <!-- ]]> <b href={ z }>` | plain (`comment`) / injects | `interpolationInTextElement` (CDATA path quoted, bogus path plain) |
| 9 | `<script>x</scripts><!-- </script><b href={ z }>-->`, `<script>x</scripts><a href="</script><b href={ z }>">` | plain / injects | `interpolationInTextElement` (script path stays raw past `</scripts>`, data path comment/quoted) |

Rows 5–9 are the five found while anchoring; their html5lib lines were run
during planning against the vendored html5lib in the reviewer's scratchpad
and must be re-run by the implementer in step 22 (the oracle, not this
table, is the authority).

**10. (Amendment 3) A region-opening tag forks the path, and ambiguity is
about emission, not `State`.** The tokenizer does not switch itself into
RCDATA, RAWTEXT, script data or PLAINTEXT; the *tree builder* does, when it
inserts `title`/`textarea`, `style`/`xmp`/`iframe`/`noembed`/`noframes`,
`script`, `noscript` (only with scripting enabled — html5lib's default is
off, browsers' is on) or `plaintext` in HTML content (§13.2.6.4). Inside
inline SVG or MathML (§13.2.6.5, "in foreign content") the same start tags
insert foreign elements and the tokenizer stays in data, except at HTML
integration points (`foreignObject`, `desc`, `title` in SVG;
`annotation-xml` in MathML) where HTML rules resume. `<![CDATA[` is a CDATA
section in foreign content and a bogus comment elsewhere. A scanner with no
element stack cannot know which case it is in, and tracking the stack —
foreign-content depth, breakout tags, integration points — is a tree builder
by another name and the next round's bug farm.

*The rule.* `closeTag()` on an *opening* tag whose lowercased name is one of
the ten region elements, and `cdataOpen` on its final `[`, return a second
`Path`: one in the region, one in `data`. `Path.consume(_:) -> Path?` gains
that return; `MarkupContext.scan` iterates scalars in the outer loop (so a
fork made mid-run keeps consuming the rest of the run), appends forks, and
dedupes per scalar. `Path.scan(_ text:)` goes away. Both paths reconverge at
the region's end tag — the region path leaves at `</title>` and the data
path reads `</title>` as an ordinary end tag — and `dedupe` collapses them,
so a loop whose body holds a whole `<script>…</script>` is still neutral and
nothing after such an element is ambiguous.

*Verdict, not state.* With the fork, `<title>{ title }</title>` has two
paths whose `State`s differ (`rawText` vs `text`) and whose *emissions* do
not (both plain). `codegen-coalesced-text` pins exactly that template, and
Prose's `layouts/application.html.erb` interpolates `theme_mode` inside a
`<script>` string literal — both must keep compiling byte-for-byte. So
`MarkupContext` gains:

```swift
/// What codegen may do with an interpolation here, agreed by every path.
enum Verdict: Equatable {
    case plain              // every path: text, comment, rawText, quotedValue
    case quoted             // every path: attributeValueStart
    case refuse(State)      // every path refuses; the first path's state
    case ambiguous(Reason)  // the paths disagree, or one is unknown
    enum Reason: Equatable { case arms, textElement }
}
var verdict: Verdict
```

Per-path emission: `text`/`comment`/`rawText`/`quotedValue` → plain;
`attributeValueStart` → quoted; `tag`/`unquotedValue`/`elementName`/
`markupDeclaration` → refuse(state); `unknown` → ambiguous. Combine: if any
path is `unknown` → `.ambiguous(.arms)`; else if all paths' emissions are
equal → that emission (for refusals, the first path's `State`); else if the
context's `hasRegionFork` flag is set → `.ambiguous(.textElement)`; else →
`.ambiguous(.arms)`. `hasRegionFork` is a **context-level** `Bool`, not a
path field — a path field would break `Path` equality and the paths would
never reconverge: set when `scan` receives a forked path, OR-ed by `union`,
cleared by `dedupe` whenever the set collapses to one path. (A per-path
"is in `rawText` now" test is not enough: in reproduction row 8 the CDATA
path has already left its region and is in `beforeAttributeValue` when it
disagrees with the bogus-comment path.) `state` keeps its current meaning
(the paths' common `State`, else `.ambiguous`) for tests and docs;
`needsQuotes` switches on `verdict` instead. Soundness of "all plain → plain": whichever path is the
browser's, plain emission of an escaped string is inert in data (no `<`),
in a quoted value (no quote), in a comment/DOCTYPE/bogus comment (no `>`),
and in any text region (no `<`, no `]]>`). Soundness of "all quoted →
quoted": only `beforeAttributeValue` says quoted, so every path is there
and the browser is too — provided the path that models the browser is in the
set, which is the fork's guarantee. The `Reason` only chooses the message;
both reasons refuse.

*What this costs.* An interpolation inside `<script>`/`<style>`/`<title>`/
`<textarea>`/`<noscript>`/… compiles when the content before it contains no
markup the data path would read as a tag or comment — every Prose case, and
the reviewer's `<script>@for i in xs { console.log({ i }); }</script>`. It
is refused when a `<` + letter, `<!--`, `</`, `<?` or an unbalanced quote
precedes it inside the element: `<script>if (a<b) f({ n });</script>`
(the `scriptContentIsNotATag` unit expectation inverts — Test Strategy),
`<noscript><img src={ x }></noscript>` (quoted `src="{ x }"` still compiles).
The remedy in the message is "keep `<` out of the content or pass the value
through a `data-` attribute", which is also the JS-context advice this plan's
Non-Goals already give.

**11. (Amendment 3) Where the spec and a simple scanner diverge, this is the
refuse-versus-model ledger, and two new `CodegenError` cases carry the
refusals no existing remedy fits.** Refusing is always safe (a compile error
is not an injection); modelling is chosen where the construct is plausible in
a real template and the spec's behaviour is a pure tokenizer fact.

| Divergence | Choice | Cost in false refusals |
|---|---|---|
| `<!{ x }`, `<!-{ x }`, `<![CDA{ x }` — a runtime string would finish the opener | **refuse** (`interpolationInMarkupDeclaration`) | none: no real template interpolates into `<!` |
| `<!-->`, `<!--->`, `--!>` end a comment | **model** (three comment states) | none; before this, a comment closed this way silently unquoted everything after it |
| `=` with no attribute name | **model** the spec's attribute states; the position is then `.tag` and the existing `interpolationInsideTag` remedy ("write name={ expr }") is exactly right | none: `<a ={ z }>` is a typo |
| `<a={ z }>` — `=` continues the tag name | **model** (tag name takes any scalar); refused as `interpolationAsElementName`, whose message is literally what a browser does | none |
| `<?…>`, `</x…>`, `<!x…>` bogus comments | **model** as `.comment` (plain) rather than refuse: the region is inert, ends only at `>`, and a diagnostic here would be lint, not safety. The maintainer's "strong candidate for refusal" is noted; refusal is one `needsQuotes` arm away if wanted later, and needs no new case (map `bogusComment` to `markupDeclaration`) | none |
| DOCTYPE internals | **collapse** to bogus comment (Decision 9) | none |
| RCDATA/RAWTEXT/script/PLAINTEXT regions and CDATA | **model** the region *and* **fork** (Decision 10) — the only sound answer without a tree builder | interpolations after markup-like content inside those elements (Decision 10) |
| script-data escaping | **model** exactly (Decision 9) | none |
| foreign content, integration points, insertion modes that ignore a start tag, the scripting flag | **never tracked** — the fork covers every case by keeping both tokenizer futures | as above |
| `</scripts>` and other non-appropriate end tags | **model** (delimiter after the closer) | none; before this the scanner left the region early |

*The two new cases* (sibling `CodegenError` cases; position the
interpolation's `{`; one sentence, no trailing period, `LexError` house
style; **no existing message changes**, so no existing golden moves):

- `case interpolationInMarkupDeclaration(position: SourcePosition)` —
  fires for `State.markupDeclaration`. Message:
  `An interpolation cannot finish a <!, <!-- or <![CDATA[ opener — write the comment or declaration out in full and interpolate inside it`.
  Why not reuse: `interpolationAsElementName` says "write each tag out and
  choose with @if or @switch" — there is no tag; `interpolationInsideTag`
  says "write name={ expr }" — there is no attribute. Doc comment names
  `<!{ x }-->` and states that the escaper's five entities cannot stop
  `--` from completing `<!--`.
- `case interpolationInTextElement(position: SourcePosition)` — fires for
  `Verdict.ambiguous(.textElement)`. Message:
  `A browser may read the content of this <script>, <style>, <title>, <textarea> or similar element either as text or as markup (inside inline SVG or MathML, or with scripting off for <noscript>), and markup before this interpolation makes the two readings differ — keep < and <!-- out of the element's content, or pass the value through a data- attribute`.
  Why not reuse `interpolationInAmbiguousContext`: its remedy is "make every
  arm leave the tag in the same place", and the author wrote no arm; that is
  the wrong-remedy class Amendment 2 already refused to ship. Rewording the
  existing message would move `diagnostic-ambiguous-attribute-arms` and
  `diagnostic-ambiguous-after-loop`; a new case moves nothing.

`interpolationInAmbiguousContext` keeps both of its producers (arms, loops)
and is also what a poisoned set reports — its message covers those. The
`CodegenError` type doc gains "or inside an element whose content a browser
might read as markup, or finishing a comment opener".

**12. (Amendment 3) html5lib is the acceptance bar; it lives in
`tools/review/html5-oracle/` as a committed review-time tool and nowhere
near `Package.swift` or CI.** The reviewer's harness — a differential fuzz
that compiles random templates through the real `Lexer → Parser →
TemplateCodegen`, interprets the emitted Swift with random arm choices and
0–3 loop iterations, substitutes `zz onxx=1` for every interpolation, and
hands the rendered HTML to html5lib — is what found every hole the scanner's
own tests did not. The scratchpad it lived in is session-scoped, so the
planner copied it verbatim to the worktree:

- `tools/review/html5-oracle/oracle.py` — the html5lib half (unchanged).
- `tools/review/html5-oracle/Probes.swift` — the Swift half, verbatim from
  `ZZReview3Probes.swift`, including its hard-coded scratchpad `outDir`,
  which step 22 replaces with an environment variable.
- `tools/review/html5-oracle/pass-3-baseline/{repro-report.txt,
  repro-b.txt, fuzz-report.txt, realistic-report.txt}` — pass 3's outputs,
  so "0 hits" is measurable against "115 distinct templates".

**Committed, deliberately.** It sits outside `Sources`, `Tests` and
`Plugins`, so `swift format lint`, `swift build` and CI never see it; it is
run by hand by copying `Probes.swift` into `Tests/CumulusTemplatesTests/`
for the duration of one `swift test --filter`, then deleting the copy
(`git status` must be clean afterwards — the reviewer's memory records that
a scratch file left in the target contaminates `bin/check`). html5lib is
installed into `.build/oracle-venv/` (`.build/` is gitignored) with
`python3 -m venv .build/oracle-venv && .build/oracle-venv/bin/pip install
html5lib==1.1`; `oracle.py`'s `sys.path.insert(0, "./pylib")` is harmless
when that directory is absent. This adds no dependency in the CLAUDE.md
sense: nothing in the package graph, nothing CI runs, nothing an app
developer installs. **Open question for the maintainer, not planned in:**
whether a CI job should run the oracle. Arguments for: it is the only test
that has ever found these holes, and the fuzz takes seconds. Against: it
needs Python on the runner, is non-deterministic by seed unless pinned, and
CLAUDE.md's dependency rule was written to keep the build graph small, not
to forbid tooling. A README in the tool directory (step 27) says what it is,
how to run it, and that it is review-time only.

**Harness changes step 22 makes** (the reviewer's harness was written
against Amendment 2's scanner):

- `isSafe(_:)` switches from `MarkupContext.State` to
  `MarkupContext.verdict` — with the fork, a fresh scan of concrete output
  inside `<title>` reports `.ambiguous` and would count as a scanner-oracle
  hit; `.plain`/`.quoted` are the safe verdicts.
- The fuzz fragment list gains `<svg>`, `</svg>`, `<title>`, `</title>`,
  `<textarea>`, `</textarea>`, `<noscript>`, `</noscript>`, `<![CDATA[`,
  `]]>`, `<?`, `</scripts>`, `--!>` is already there. Depth and count stay.
- The reproduction list gains the six `repro-b` cases (which the pass-3
  harness in the scratchpad does *not* contain — the reviewer ran them
  separately) and Decision 9's rows 5–9, each with the payload on `z`.
- The realistic list gains `<title>{ title }</title>`,
  `<script>var mode = '{ theme }';</script>`, `<textarea name="body">{ body }</textarea>`,
  `<noscript><img src="{ pixel }"></noscript>`, `<svg><title>Icon</title><path d="M0"/></svg><a href={ z }>`,
  and `@for s in scripts { <script src={ s }></script> }<p>{ y }</p>` — all
  must compile, the last one neutral.

Acceptance in step 29: `oracle.py` over `fuzz.jsonl` and over the
reproduction JSON lines reports `rendered-html-with-injection=0
distinct-templates=0`; the scanner-oracle hit count is 0; the realistic
report shows no `REFUSED` line for a template listed as must-compile.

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
- The two diagnostics — three after Amendment 1, four after Amendment 2, six
  after Amendment 3 — are compiler-library
  errors, like every `LexError`, `ParseError` and `CodegenError` case before
  them; no ADR names stage-level compiler types. The arm rule adds no syntax:
  it changes which already-expressible templates are *refused*, never what a
  compiling template renders. *(Amendment 3)* The same holds for the region
  fork: no compiling template renders differently; some malformed ones stop
  compiling. `tools/review/html5-oracle/` is a developer tool outside the
  package graph — not a dependency under CLAUDE.md's rule, and not an ADR
  matter unless the maintainer decides to run it in CI (Decision 12's open
  question).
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

**Amendment 3 — files the third re-run touches (steps 22–30):**

- `Sources/CumulusTemplates/MarkupContext.swift` — *(amend, substantially)*:
  `Path.Scan` rebuilt per Decision 9 — cases renamed to their tokenizer
  states, the in-tag states split (`beforeAttributeName`, `attributeName`,
  `afterAttributeName`, `beforeAttributeValue`, `attributeValueQuoted`,
  `attributeValueUnquoted`, `afterAttributeValueQuoted`,
  `selfClosingStartTag`), the comment states completed (`commentStart`,
  `commentStartDash`, `commentEndDash`, `commentEnd`, `commentEndBang`),
  `bogusComment`, `markupDeclarationOpen`/`commentOpenDash`/`cdataOpen`, and
  `rawText` generalised to RCDATA/RAWTEXT/script data (with escape mode)/
  CDATA/PLAINTEXT with the appropriate-end-tag delimiter; `tagName` takes any
  scalar; `State.markupDeclaration`; `Verdict` and `verdict`; the
  context-level `hasRegionFork` flag (set on fork, OR-ed by `union`, cleared
  by `dedupe` at one path); `consume`
  returns an optional forked `Path` and `scan` drives scalars from the outer
  loop; `closeTag()` forks on the ten region elements. The `Scan` doc comment
  carries Decision 9's table; `State.text`'s doc loses the "a `<!DOCTYPE …>`
  reports this too" sentence (that position is `.comment` now, and the prefix
  is `.markupDeclaration`); the header's "deliberately dumb" paragraph says
  the scanner is a named subset of WHATWG §13.2.5 and that region tags fork.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — *(amend)*: `needsQuotes`
  takes the context (or its `verdict`) and switches on `Verdict`; two new
  throw sites; the header's item 2 names the tokenizer and the fork in one
  sentence each; the "closure is never computed" paragraph is unchanged.
- `Sources/CumulusTemplates/CodegenError.swift` — *(amend)*: the two cases of
  Decision 11, their `position` and `message`; the type doc sentence.
- `Tests/CumulusTemplatesTests/MarkupContextTests.swift` — *(amend)*: the
  spec-taken `scans` rows, the region rows that now report `.ambiguous`, a
  new `verdicts` table, the fork/reconverge tests, the script-escape rows
  (Test Strategy).
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — *(amend)*: the nine
  reproduction classes as refusals, the positives that must keep compiling,
  the inverted `scriptContentIsNotATag`, the two new cases in
  `attributeErrorsAreDiagnostics`.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-markup-declaration/{input.html,expected.diagnostics}`
  — *(new)*: `<!{ x }--> <a href={ z }>` through the real lexer.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-text-element/{input.html,expected.diagnostics}`
  — *(new)*: `<script>if (a<b) f({ n });</script>` — the shortest
  reproduction of the fork's refusal and the one an author is most likely to
  meet.
- `Tests/CumulusTemplatesTests/Goldens/codegen-comment-closers/{input.html,expected.tokens,expected.ast,expected.swift}`
  — *(new)*: `<!--> <a href={ z }>` plus `<!-- x --!> <b title={ y }>` compile
  and both values are quoted — Blocking 2 pinned as a positive.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-ambiguous-after-loop/input.html`
  — *(amend, line 1 only)*: the comment's "leaves a comment open, so a second
  pass moves the markup" becomes "ends its comment at once and leaves a tag
  open, so a second pass moves the markup". **`expected.diagnostics` must be
  byte-identical** (same line, same column; the error is on line 3).
- `Tests/CumulusTemplatesTests/Goldens/README.md` — *(amend)*: "eleven
  `diagnostic-*`" → thirteen; a row for `codegen-comment-closers`; the
  "Attribute quoting" loop paragraph's "a body that leaves a comment open"
  sentence corrected; a new paragraph "Text elements fork the scanner" naming
  the ten elements, CDATA, and the two new fixtures.
- `Tests/CumulusViewTests/CompiledGoldens/codegen-comment-closers.swift` —
  *(new)*: verbatim copy; `expectedMirroredCount` 11 → 12 in
  `Tests/CumulusViewTests/CompiledGoldenTests.swift` *(amend)* with one render
  test proving both values come out quoted.
- `.claude/skills/cumulus-conventions/SKILL.md` — *(amend)*: one bullet: the
  content of `<script>`, `<style>`, `<title>`, `<textarea>` (and the rarer
  raw-text elements) may hold `{ expr }` only where nothing before it in the
  element looks like a tag or comment; a `<!` is never completed by an
  interpolation.
- `tools/review/html5-oracle/{oracle.py,Probes.swift,README.md,pass-3-baseline/*}`
  — *(new; `oracle.py`, `Probes.swift` and the baseline were copied by the
  planner, `README.md` is step 27's)*: the review-time acceptance tool
  (Decision 12). `Probes.swift` is edited in step 22 for the env-var output
  dir, the verdict-based scanner oracle, the new fragments and the new cases.

**Amendment 3 does not touch:** any existing `expected.*` (the
`diagnostic-ambiguous-after-loop` edit is to `input.html`'s comment line and
leaves its expectation byte-identical — step 23 proves it), the four existing
diagnostic messages, the golden harness, `Package.swift`, `.gitignore`,
`Sources/CumulusView/**`, the lexer/parser/token/AST files, `docs/adr/`, CI
configuration (`.github/workflows/ci.yml`, `bin/check`).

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

    *(Amendment 3: the comment on line 1 above is what was blessed and it is
    wrong — `<!-->` closes a comment at once (§13.2.5.43), so the body ends
    inside `<p x= `, in before-attribute-value state, which is why it is
    non-neutral. Step 25 rewrites that line to "ends its comment at once and
    leaves a tag open, so a second pass moves the markup"; the diagnostic on
    line 3 and its column do not move.)*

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

**Amendment 3 — the third re-run starts here.** Every step ends with
`bin/check` green except 22, which ends with the listed tests *failing*.

22. **Pin every reproduction as a failing test, and measure the baseline
    with the oracle, before touching the scanner.**
    (a) Add the two `CodegenError` cases of Decision 11 (position, message,
    conformance rows in `attributeErrorsAreDiagnostics`) so the tests
    compile. (b) In `CodegenAttributeContextTests`, add one refusal test per
    row of Decision 9's reproduction table (Test Strategy names them) and
    the positives that must keep compiling. (c) In `MarkupContextTests`, add
    the spec-taken `scans` rows and the `verdicts` table; `verdict` does not
    exist yet, so add it as a stub that maps `state` naively (plain for
    text/comment/rawText/quotedValue, quoted for attributeValueStart, refuse
    otherwise, ambiguous for `.ambiguous`) — the fork rows will fail, which
    is the point. (d) Oracle baseline: create `.build/oracle-venv`, install
    html5lib 1.1; edit `tools/review/html5-oracle/Probes.swift` so `outDir`
    reads `ProcessInfo.processInfo.environment["CUMULUS_ORACLE_OUT"]`
    (fatalError if unset), `isSafe` uses `verdict`, and the fragment,
    reproduction and realistic lists gain Decision 12's additions; copy it
    to `Tests/CumulusTemplatesTests/ZZOracleProbes.swift`, run
    `CUMULUS_ORACLE_OUT=$PWD/.build/oracle swift test --filter ZZOracleProbes`,
    then `.build/oracle-venv/bin/python3 tools/review/html5-oracle/oracle.py .build/oracle/fuzz.jsonl`
    and the same over `repro.jsonl`; **delete the copy**. Record the hit
    counts in the PR body as the "before" (pass 3's were 115 distinct
    templates on the fuzz; the new reproduction rows must each show a HIT).
    `swift test` now shows the new refusal tests and the fork `scans` rows
    failing, and every positive passing.
23. **Rebuild `Path.Scan` per Decision 9, without the fork.** Rename and
    split the cases, add the comment states, the bogus-comment/markup-
    declaration/CDATA-open states, the delimiter after the raw-text closer,
    script-data escape mode, `tagName` taking any scalar, and
    `State.markupDeclaration`. Put Decision 9's table in the `Scan` doc
    comment. Add `Verdict` for real (still single-path). Run the whole suite
    and then the mechanical check that has caught every regression so far:
    `git status --porcelain -- Tests/CumulusTemplatesTests/Goldens Tests/CumulusViewTests/CompiledGoldens`
    prints **nothing** — the fixture edits come later, so *any* line here is
    a false positive in an existing input (`html-passthrough`'s
    `if (a < b && c > d)` and `codegen-literal-escapes`'s `<script>` are the
    likely ones; a `<` + space must return to data). Rows 1–4 and 9 of the
    reproduction table now pass; rows 5–8 still fail.
24. **The fork and the verdict.** `consume` returns the forked path;
    `scan` drives scalars from the outer loop with per-scalar dedupe;
    `closeTag()` forks on the ten region elements and `cdataOpen` on its
    final `[`; `verdict` combines per Decision 10; `needsQuotes` switches on
    it and throws the two new cases. Every step-22 test passes. Repeat the
    step-23 `git status` check — **this is the step that moves
    `codegen-coalesced-text` if ambiguity is still decided by `State`**
    (its `<title>{ title }</title>` would be refused) and moves
    `html-passthrough`/`codegen-literal-escapes` if the region path and the
    data path fail to reconverge at `</script>` (a leftover `tagName` or
    escape-mode field on one of them: reset every field the moment it stops
    mattering, as Amendment 1's `closeTag()` rule says).
25. **The three fixtures and the corrected comment.** Regenerate with
    `CUMULUS_UPDATE_GOLDENS=1 swift test`; delete the `expected.tokens` /
    `expected.ast` update mode writes for the two `diagnostic-*` fixtures
    (process trap 2); read every new expectation by hand: the
    markup-declaration diagnostic at line 3, the column of the `{` after
    `<!`; the text-element diagnostic at the `{` before `n`; the
    `codegen-comment-closers` `.swift` with `href=\"` and `title=\"` in the
    raw runs. Neither new comment contains a brace or an `@`-keyword (trap
    1). Edit line 1 of `diagnostic-ambiguous-after-loop/input.html` as Files
    to Touch says, run check mode, and prove
    `git diff --stat -- Tests/CumulusTemplatesTests/Goldens/diagnostic-ambiguous-after-loop`
    shows `input.html` only. Then
    `git status --porcelain -- Tests/CumulusTemplatesTests/Goldens` shows
    exactly three `??` directories, that one ` M input.html`, and ` M README.md`
    once step 27 is done — nothing else.
26. **The compiled copy.** Copy `codegen-comment-closers/expected.swift`
    into `CompiledGoldens/`, `expectedMirroredCount` → 12, one render test
    with the hostile `Tag`: both attribute values appear quoted, `onxx`/
    `onmouseover` never follows a space outside quotes, and the comment
    closers themselves are rendered verbatim.
27. **Docs.** `MarkupContext` header and `Scan` table (if not already
    complete from step 23); `TemplateCodegen` header; `CodegenError` type
    doc; Goldens README (count, row, corrected loop sentence, new
    paragraph); conventions skill bullet;
    `tools/review/html5-oracle/README.md` (what it is, the exact commands
    from step 22, "review-time only — not CI, not a dependency", and that
    `Probes.swift` must never be left in `Tests/`). Nothing in `docs/adr/`.
28. **Prose-shaped sanity, by hand.** Compile these through the pipeline
    in a scratch test and delete it: Prose's `application.html.erb` head
    (`<script>` with `var mode = '{ theme }'`, then `<title>{ title }</title>`,
    then `<meta content="{ siteName }">`), a `<form>` with
    `<textarea name="body">{ post.body }</textarea>` and
    `<select>@for t in tags { <option value={ t.slug } @if t.selected { selected }>{ t.name }</option> }</select>`,
    and an inline SVG icon with `<svg><title>x</title><path d="…"/></svg>`
    followed by `<a href={ path }>`. All compile, none quoted where the
    source was quoted.
29. **Oracle acceptance.** Repeat step 22(d) exactly. Required:
    `rendered-html-with-injection=0 distinct-templates=0` for both
    `fuzz.jsonl` and `repro.jsonl`; `scanner-oracle hits: 0`; no `REFUSED`
    line in `realistic-report.txt` for a must-compile template; every
    template in the reproduction list marked "refused" in Decision 9 shows
    `REFUSED:` with the named error. Paste the four report files' summary
    lines into the PR body next to the step-22 baseline. Delete the copied
    probe file; `git status` clean apart from the files in Files to Touch.
30. **`/preflight`**, then commit **staging explicit paths** — never
    `git add -A` / `commit -a` — including `tools/review/html5-oracle/**`
    and this plan. The PR body names M0, quotes the step 23/24/25 "no
    existing golden moved" checks, the final
    `git diff master...HEAD --name-only --diff-filter=M -- Tests/CumulusTemplatesTests/Goldens Tests/CumulusViewTests/CompiledGoldens`
    (must list only `Goldens/README.md`,
    `Goldens/diagnostic-ambiguous-after-loop/input.html`,
    `CompiledGoldens/Models.swift` and `CompiledGoldenTests.swift`), the
    oracle before/after, links all three review comments, and lists the two
    process notes as follow-ups to file against #8/#15 plus Decision 12's
    CI question for the maintainer.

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

**Amendment 3 — `MarkupContextTests`** (same suite; every expected value in
a new row is taken from the spec state named in Decision 9, not from what
the scanner happens to do):

- `scans` rows, spec-taken: `("<a =", .tag)`, `("<a x =", .attributeValueStart)`,
  `("<a/=", .tag)`, `("<a x/=", .tag)`, `("<a x=\"y\"=", .tag)`,
  `("<a x=\"y\"z=", .attributeValueStart)`, `("<a=", .elementName)`,
  `("<a\"x=", .elementName)`, `("<!", .markupDeclaration)`,
  `("<!-", .markupDeclaration)`, `("<![CDATA", .markupDeclaration)`,
  `("<!x", .comment)`, `("<!>", .text)`, `("<!->", .text)`,
  `("<!DOCTYPE html PUBLIC \"a>", .text)`, `("<!-->", .text)`,
  `("<!--->", .text)`, `("<!-- x --!>", .text)`, `("<!-- x --!", .comment)`,
  `("<!-- x --", .comment)`, `("<!-- x ---", .comment)`, `("<!-- <!-->", .text)`,
  `("<?x", .comment)`, `("<?x>", .text)`, `("</ x", .comment)`,
  `("</<script>", .text)`, `("</1<!-- >", .text)`, `("</>", .text)`,
  `("<<a", .elementName)`, `("<1", .text)`.
- `scans` rows that **move** because a region now forks (Decision 10):
  `("<script>if (a<b) x=", .rawText(closer: "</script"))` →
  `.ambiguous`, `("<textarea>a < b", .text)` → `.ambiguous`. Rows that
  reconverge stay: `("<script>x</SCRIPT>", .text)`,
  `("<script>x</script><a href=", .attributeValueStart)`,
  `("<style>.a{color:red}</style>", .text)`, and the incremental
  `("<script></scr", "ipt>", .text)`.
- New `verdicts` table, `@Test(arguments:)` over `(text, MarkupContext.Verdict)`:
  `("<title>", .plain)`, `("<textarea><a x=\"", .plain)`,
  `("<script>var m = '", .plain)`, `("<script>if (a<b) x=", .ambiguous(.textElement))`,
  `("<script>x</scripts><a href=", .ambiguous(.textElement))`,
  `("<script>x</script ><a href=", .quoted)`,
  `("<script>x</script/><a href=", .quoted)`,
  `("<script><!--<script></script><a x=\"</script><b href=", .ambiguous(.textElement))`,
  `("<script><!-- x --></script><a href=", .quoted)`,
  `("<svg><![CDATA[ > <!-- ]]> <b href=", .ambiguous(.textElement))`,
  `("<![CDATA[ x ]]><b href=", .quoted)`,
  `("<noscript><img src=", .ambiguous(.textElement))`,
  `("<noscript><img src=\"", .plain)`, `("<plaintext><a href=", .ambiguous(.textElement))`,
  `("<a href=", .quoted)`, `("<a ", .refuse(.tag))`, `("<", .refuse(.elementName))`,
  `("<!", .refuse(.markupDeclaration))`, `("<!-->", .plain)`.
- `regionPathsReconvergeAtTheEndTag`: after `"<script>if (a<b) x=\"y\"</script>"`
  the context `== MarkupContext()`; the same for `<title>`, `<textarea>` and
  `<![CDATA[ a > b ]]>`. `unknownUnionStaysAmbiguous` is unchanged and the
  poison verdict is `.ambiguous(.arms)`.
- `scriptEscapeModeFollowsTheSpec` (the data path reads every `<!--` as a
  comment, so each probe closes that comment with `-->` before asking, which
  isolates the script path's answer): `"<script><!--</script>--><a href="` →
  `.quoted` (escaped: the appropriate end tag leaves);
  `"<script><!--<script></script>--><a href="` → `.ambiguous(.textElement)`
  (double-escaped: `</script>` only drops back to escaped, `-->` returns to
  plain script data, so the script path is still inside `<script>` and says
  plain while the data path says quoted — an implementer who leaves at the
  first `</script>` gets `.quoted` and fails this row); then scanning
  `"</script><a href="` on the same context → `.quoted`.

**Amendment 3 — `CodegenAttributeContextTests`** (hand-built AST,
`Self.position`; one test per reproduction row of Decision 9):

- Refused with `interpolationInMarkupDeclaration`:
  `markupDeclarationPrefixIsRefused` over `"<!"`, `"<!-"`, `"<![CDA"`
  (parameterised).
- Refused with `interpolationInsideTag`: `equalsWithoutAnAttributeNameIsRefused`
  over `"<a ="`, `"<a/="`, `"<a x=\"y\"="`; with `interpolationAsElementName`:
  `"<a="` (add to `elementNameInterpolationIsRefused`'s arguments).
- Refused with `interpolationInTextElement`:
  `scriptInsideForeignContentIsNotAssumed` (`<svg><script><b href={ z }></script></svg>`),
  `rcdataThatOpensAQuoteIsNotAssumed` (`<textarea><a x=" </textarea><b href={ z }> ">`),
  `doubleEscapedScriptIsNotClosedEarly` (row 7),
  `cdataInForeignContentIsNotAssumed` (row 8),
  `nonAppropriateEndTagDoesNotCloseRawText` (row 9, both shapes),
  and the inverted `scriptContentIsNotATag` — renamed
  `markupBeforeAnInterpolationInsideScriptIsRefused`, same node list,
  now `#expect(throws:)`.
- Positives (compile, and the assertion says what the emitted Swift
  contains): `commentClosersEndTheComment` (`<!-->`, `<!--->`, `--!>` each
  followed by `<a href={ z }>` → `href=\"` in the raw run);
  `bogusCommentEndsAtTheNextGreaterThan` (rows 4 → quoted);
  `textElementContentWithoutMarkupIsPlain` (`<script>var m = '{ x }';</script>`,
  `<title>{ x }</title>`, `<textarea>{ x }</textarea>`,
  `<noscript><img src="{ x }"></noscript>` → plain `buffer.text(x)`, no `\"`);
  `loopOverWholeScriptElementsIsNeutral`
  (`@for s in xs { <script src={ s }></script> }` then `{ y }` → plain);
  `svgTitleRejoinsBeforeTheNextTag` (`<svg><title>x</title></svg><a href={ z }>` → quoted).
- `attributeErrorsAreDiagnostics` gains both new cases.

**Amendment 3 — golden fixtures:** `diagnostic-interpolation-in-markup-declaration`
and `diagnostic-interpolation-in-text-element` (diagnostics only — same
convention and same reasons as Amendment 2's two), `codegen-comment-closers`
(tokens, ast, swift, plus the compiled copy and render test). The
`diagnostic-ambiguous-after-loop` fixture's expectation is untouched; only
its input comment changes.

**What changes in existing tests, and why it is not a regression:**
`scriptContentIsNotATag` inverts because its premise — a `<` inside
`<script>` never opens a tag — is false inside inline SVG, which html5lib
demonstrates (Decision 9, row 5); the test kept a hole open. The two `scans`
rows that move to `.ambiguous` do so because the region now has two
tokenizer futures and `state` reports honestly that they differ; the
`verdicts` table pins what codegen actually does there. The `("</a", …)`
row and every other Amendment 2 expectation are unchanged. **No existing
`expected.*`, compiled copy, or diagnostic message changes** — the step
23/24/25 checks are the proof, and step 25 proves the one edited input's
expectation is byte-identical.

**Acceptance beyond the suite:** Decision 12's oracle run in step 29. It
is not a Swift test and never will be under this plan; it is the reviewer's
tool, made reproducible.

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
- *(Amendment 1, corrected by Amendment 3)* ~~**No `.declaration` /
  `<!DOCTYPE { x }>` refusal** and no CDATA state.~~ An interpolation *after*
  `<!x` (inside a DOCTYPE or bogus comment) is still not refused — the region
  ends only at `>` and the escaper removes `>` — but the two prefix positions
  `<!` and `<!-` are refused (Decision 11), and CDATA is a modelled region
  with a fork (Decision 10). Amendment 1's claim that the prefixes were safe
  was wrong; the `x = "foo"` reproduction shows why.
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
- *(Amendment 3)* **No element stack, no foreign-content tracking, no
  integration-point rules.** The fork (Decision 10) is the whole answer to
  "is this `<script>` inside inline SVG"; an implementer who starts counting
  `<svg>`/`</svg>` has re-opened the tree-builder problem. If a Prose view
  is ever refused by the fork, the fix is in the template (`data-`
  attribute), or a gap issue — not a stack.
- *(Amendment 3)* **No exact DOCTYPE, no nested-comment states, no
  character references.** The collapses in Decision 9 are justified there;
  adding those states back buys no safety.
- *(Amendment 3)* **No refusal inside bogus comments** (`<?{ x }>`,
  `</ { x }>`). Decision 11 chose to model them as inert comments. A lint
  for the typo is a #8 nicety.
- *(Amendment 3)* **No JS/CSS-context escaping inside text elements** — the
  original Non-Goal stands. The fork only decides *whether the browser is in
  a text element at all*; what escaper is right inside one is still "the HTML
  one, as ERB", and the new message points authors at `data-` attributes.
- *(Amendment 3)* **No CI job for the oracle, no Python in `bin/check`, no
  vendored `pylib`, no html5lib port to Swift.** Decision 12: review-time
  tool, committed, run by hand. The CI question is raised for the
  maintainer and answered by nobody in this PR.
- *(Amendment 3)* **No rewording of the four existing messages.** The two
  new cases carry the new remedies; `interpolationInAmbiguousContext` keeps
  its two producers.
- *(Amendment 3)* **No fuzz test in the Swift suite.** The reviewer offered
  the scanner-oracle half of the harness as a regression test. Without the
  html5lib half it found nothing in pass 3 (the reviewer's own words), and a
  seeded 40k-template loop in `swift test` is a cost on every `bin/check`
  for a net it has already been shown to miss. The harness stays in
  `tools/`; whether any of it belongs in CI is Decision 12's open question.
- *(Amendment 3)* **No fix for the two process traps, a fourth time.** Same
  two, same destination (#8/#15), same PR-body mention.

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
- *(Amendment 3)* **The correspondence table can be wrong where the plan
  was written from memory.** Decision 9 cites section numbers from the 2025
  living standard and was checked against html5lib for every transition that
  matters to safety, but the implementer must read each named state in the
  live spec while building it — the plan is the map, the spec is the
  territory, and the oracle is the judge. If the spec and this plan disagree,
  the spec wins and the plan gets a note.
- *(Amendment 3)* **The fork changes what `state` means for tests and for
  anyone who reads `MarkupContext` later.** Inside a text element `state` is
  `.ambiguous` even though codegen happily emits there; `verdict` is the
  truth. `State.ambiguous`'s doc and the header must say so plainly, or #6/#7
  will read `.ambiguous` as "refuse" and refuse `@children` inside `<title>`.
- *(Amendment 3)* **Path-set growth under the fork.** Each region tag adds a
  path that lives until the region's end tag; a data path inside a long
  `<script>` runs the full in-tag grammar over JavaScript and can fork again
  at a nested `<script>` string. Paths reconverge at every end tag and are
  deduped per scalar, so the set is small in practice; Amendment 2's
  "no cap" non-goal still stands, and the `2^k` shape needs chained `@if`s,
  not regions.
- *(Amendment 3)* **Reconvergence depends on field hygiene, again.** A
  region path leaving at `</script>` must have `mode`, every matcher counter,
  `tagName` and `isClosingTag` back at their defaults, or it will not equal
  the data path that read `</script>` as an end tag, every loop with a script
  inside becomes non-neutral, and `html-passthrough` moves. Step 24's `git
  status` check and `regionPathsReconvergeAtTheEndTag` are the guards.
- *(Amendment 3)* **The `scriptContentIsNotATag` inversion is a behaviour
  change an author can hit.** `<script>if (a<b) f({ n });</script>` compiled
  under every earlier commit and is refused now, with a message that names
  the reason. Prose has no such template (its one in-script interpolation is
  a string literal after no `<`), and the maintainer's standing rule is that
  a refusal is never a security regression. It is recorded here so the
  reviewer does not read it as an accident.
- *(Amendment 3)* **Message length.** `interpolationInTextElement`'s message
  is two clauses longer than the house style has needed so far. #8 owns
  formatting; keep it one sentence with no trailing period and let #8 wrap
  it. Do not shorten it by dropping the SVG/MathML clause — that clause is
  the only thing that tells the author why a `<` in a script matters.
- *(Amendment 3)* **The oracle is only as good as its fragments and its
  payload.** Pass 3's fuzz missed rows 5–9 because its fragment list had no
  `<svg>`, `<textarea>`, `<title>` or `<![CDATA[`. Decision 12 adds them;
  a future reviewer adding a scanner state must add the fragments that reach
  it, and the README says so.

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

**After Amendment 3: high.** The plan-gate relabel to `medium` rested on
"what remains is a ~100-line state machine with a fully enumerable set of
states". Three review rounds have shown the enumeration was the hard part,
not the lines: the scanner is now a named subset of a 70-state tokenizer
(some 25 cases, a fork operation, a three-mode script sub-model, a
verdict rule with a soundness argument), its correctness is judged by an
external parser rather than by its own tests, and every earlier round's
"small remap" opened the next round's hole. The work in this amendment is
larger than Amendments 1 and 2 together, its blast radius is the
XSS boundary of the compiler, and the acceptance step needs a tool outside
the Swift toolchain. That is `high` under any reading of the rubric; the
label should be restored to `complexity:high`, build should route
accordingly, and review stays at the rigor it has had. The decision
*inside* the amendment — anchor to the spec and fork where the tokenizer
cannot decide — is what makes a fourth round unlikely; it does not make
this round small.
