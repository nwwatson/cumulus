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

> **Amendment 4 (2026-09-16) — no interpolation inside a comment, a
> `<script>` or a CDATA section; the scanner recognises those regions and
> finds their exits on literal text, and never judges an interpolation inside
> one.** Amendment 3 was **never built**. The implementer stopped at step 22
> — the "pin the reproductions and measure the baseline" step — because the
> soundness argument in Decision 10 has a hole: "all plain → plain is sound
> because escaped output cannot close a comment (no `>`) or a text region (no
> `<`, no `]]>`)" only shows that a runtime string cannot close the region
> *by itself*. The escaper passes `-`, `!`, `]`, `/` and letters through, so
> a string can complete a closer **together with the literal text that
> follows it**, while the scanner reads the interpolation as if it were
> empty. With `z = "zz onxx=1"`, html5lib confirmed against `e905c0d`:
>
> | # | Template (hostile `x`) | Codegen today | html5lib |
> |---|---|---|---|
> | 1 | `<!-- { x }> <a href={ z }>`, x=`--` | x plain, z plain | **HIT**, `onxx` on `<a>` |
> | 2 | `<!-- a -{ x }> <a href={ z }>`, x=`-` | plain, plain | **HIT** |
> | 3 | `<!-- a --{ x }-> <a title="--> <b href={ z }>">`, x=`!` | plain, plain | **HIT**, `onxx` on `<b>` |
> | 4 | `<script><!-- { x }> <script></script><a href={ z }>`, x=`--` | z **quoted** (safe) | safe today |
> | 4b | the same, emitted per Amendment 3's Decisions 9 and 10 | z **plain** | **HIT** — a regression the plan would have introduced |
> | 5 | `<svg><![CDATA[ ]{ x }> <a href={ z }>`, x=`]`, emitted plain per Amendment 3 | — | **HIT** |
>
> The pass-3 oracle could not have caught this: its one payload, `zz onxx=1`,
> contains no `-`, `!` or `]`, so Amendment 3's step 29 would have reported 0
> hits with rows 1–4 still open. The implementer also found that Amendment
> 3's collapsed script-data model leaves `<script><!-->` in escaped mode where
> the spec (§13.2.5.19, script data escape start dash: anything but `-` →
> reconsume in script data) returns it to plain — html5lib confirms
> `<script><!--><script></script><a href=zz onxx=1>` puts `onxx` on `<a>`.
> While extending the harness for this amendment the planner found the same
> class in the *raw-text* closer: `<style>x</sty{ x }><a href={ z }>` with
> `x = "le"` and `<style>x<{ x }style>…` with `x = "/"` both inject today
> (the scanner is mid-closer when the interpolation arrives, and the string
> finishes `</style` with the literal `>` after it); and a *lure* through an
> inexact exit — `<!--> <a x="--> <b href={ z }>">` — injects today because
> the scanner, still believing itself inside the comment, quotes `z` inside
> what the browser reads as a quoted value, and the inserted `"` closes it.
>
> **The maintainer's decision: Option B.** Refuse any interpolation inside
> an HTML comment (of any spelling), inside `<script>` (every script-data
> sub-state, including inline SVG `<script>`), and inside `<![CDATA[ … ]]>`.
> Do not model the recovery behaviour of the comment sub-states, the script
> escaped/double-escaped states, or CDATA's `]` counting against a payload.
> A refusal can never be an injection, and this is the "more magic than it's
> worth" verdict CLAUDE.md anticipates. The scanner still recognises *entry*
> into each region and finds its *exit* wherever that is needed to keep
> scanning the rest of the page — on literal text only, which the refusal
> guarantees — and never decides the safety of an interpolation inside one.
> **Option A** — a closure rule adding every sub-state reachable over the
> escaper's output alphabet — is rejected in Decision 13. `<style>`,
> `<title>`, `<textarea>` and the other RCDATA/RAWTEXT elements stay legal
> under a per-state argument written out in Decision 13 (the only new rule
> there: an interpolation while the region's closer is partly matched —
> `</tit{ x }`, `<{ x }` — is refused as an element name).
>
> This amendment **replaces** Amendment 3's Decisions 9–12 where they
> conflict (each is rewritten in place below, with the struck text marked),
> adds Decision 13 (the scope, the per-state closure ledger, the exit
> policy), and rewrites step 22 onward. Steps 1–21 are done and are not
> redone. **The harness comes first and gates everything else:** the planner
> already extended `tools/review/html5-oracle/Probes.swift` (payload
> alphabet, rows 1–5 and the planner's rows as `p4-*`, region-wrapping fuzz
> shapes, the Prose-shaped realistic list), ran it against `e905c0d`, and
> committed the outputs as `pass-4-baseline/`: fuzz `parsed=26888
> rendered-html-with-injection=97 distinct-templates=66`, reproductions
> `parsed=715 rendered-html-with-injection=331 distinct-templates=31` with
> `p4-1`, `p4-2`, `p4-3` among the hits, `scanner-oracle hits: 6`, and five
> `UNEXPECTEDLY COMPILED` lines in the realistic report. Step 22 makes the
> implementer reproduce those numbers before touching the scanner; only then
> does the "0 hits" bar apply (step 34).
>
> One finding this direction produces, not papered over: Prose's
> `layouts/application.html.erb:6` writes `var mode = '<%= theme_mode %>';`
> inside `<script>`, and the pass-3 realistic list had
> `<script>@for i in xs { console.log({ i }); }</script>`. **Both are refused
> under B.** The port writes the value on an attribute and reads it from the
> script — `<html data-theme-mode={ themeMode }>` and
> `document.documentElement.dataset.themeMode` — which is exactly how every
> Prose Stimulus controller already receives its data
> (`data-comment-edit-comment-id-value="<%= comment.id %>"` in
> `comments/_comment.html.erb:19`; JSON via
> `data-traffic-chart-data-value="<%= @views_by_day.to_json %>"` in
> `admin/traffic/show.html.erb:35` and
> `data-background-preview-colors-value="<%= colors_json %>"` in
> `admin/settings/edit.html.erb:62`). The realistic list now carries the
> rewritten layout head as a must-compile and the two script shapes as
> must-refuse. The `<!--> … leaves a comment open` corrections to the
> `diagnostic-ambiguous-after-loop` comment and the Goldens README are still
> accurate and are carried forward (step 30). The three standing traps —
> `@`-keywords and braces in fixture comments are lexed; `GoldenRunner.update`
> writes `expected.tokens`/`expected.ast` into `diagnostic-*` fixtures;
> hand-built in-tag loop tests need the `"<b "` prefix — are restated in
> Non-Goals and Risks and are to be **filed against #8/#15**, not fixed here.
> The Complexity Assessment stays **high**, with the reason revised.

> **Amendment 5 (2026-09-16) — the refusal rule gets its ADR record, and
> the text-element diagnostic tells the author to quote.** Amendment 4 was
> built as `f078d89`. Review pass 4 found **no Blocking items**, verified
> the per-state ledger by hand and with an extended harness under both
> html5lib scripting modes (0 injections), and recommends taking the PR out
> of draft. The maintainer wants its two Should Fix items built first, and
> no pass 5 unless something unexpected comes up. Both are documentation
> and wording; nothing that compiles or renders changes. Steps 1–36 stand;
> this amendment adds steps 37–40.
>
> **Should Fix 1 — the ADR record.** "No `{ expr }` inside a comment, a
> `<script>` or CDATA, and not inside `<style>`/`<title>`/`<textarea>`
> where the two readings disagree or while their end tag is partly
> written" is the first refusal that reshapes a *correct* Prose view
> (`layouts/application.html.erb:6`, `var mode = '<%= theme_mode %>'`,
> which ports to `<html data-theme-mode={ themeMode }>` and
> `dataset.themeMode`). The reviewer asked for a one-paragraph addendum to
> ADR 0002 in this PR, no `/design-api`. **Where it goes:** the reviewer's
> "append to 0002" is the one point this amendment departs from.
> `docs/adr/README.md` is not silent — "never edited after acceptance —
> superseding decisions get new records" — and it defines no dated-addendum
> form, so the record is a **new file,
> `docs/adr/0005-where-interpolation-is-refused.md`**, whose status line says
> it extends 0002 and does not supersede it. Same one paragraph, same
> content, one more file; 0002 stays byte-identical. The implementer
> transcribes the text below; it was checked against the three
> `CodegenError` cases and their messages as they stand after step 38.
>
> **The record, verbatim** (the whole file):
>
> ```markdown
> # 0005 — Where `{ expr }` is refused
>
> **Status:** accepted · 2026-09-16 · extends 0002 (does not supersede it)
>
> ADR 0002 locks `{ expr }` as "HTML escaping always on" and is silent on
> where it may appear. The template compiler refuses it wherever escaping
> alone cannot make the output safe, because an escaped value can still
> combine with the literal text written after it to complete a closer the
> escaper never sees. The refused positions: inside an HTML comment, a
> `<!DOCTYPE>`, a `<![CDATA[ … ]]>` section or the `<!` that opens one
> (`CodegenError.interpolationInComment` — move the interpolation outside or
> delete it); inside `<script>`, in HTML or inline SVG, and anywhere after a
> `<script>` whose content contains `<!--` (`interpolationInScript` — keep
> the script static and put the value on a `data-` attribute the script
> reads, `<html data-theme-mode={ mode }>` or a Stimulus `data-*-value`,
> which is how Prose's `var mode = '<%= theme_mode %>'` ports); inside
> `<style>`, `<title>`, `<textarea>` and the other elements a browser reads
> as text in HTML but as markup inside inline SVG or MathML, wherever the two
> readings place the interpolation differently (`interpolationInTextElement`
> — quote the value, `name="{ expr }"`, or move it outside the element), and
> while such an element's end tag is partly written, `</tit{ x }le>`
> (`interpolationAsElementName`); and, as before, as an element name or
> inside a tag anywhere but as a whole attribute value. Decided in issue #5
> (PR #40), review passes 3–4.
> ```
>
> **Should Fix 2 — the `interpolationInTextElement` remedy.** The case
> fires on `Verdict.ambiguous(.textElement)`: the set holds a region fork
> and the paths neither all agree nor all refuse (`MarkupContext.swift:212`).
> Three shapes reach it, and the fixture is the first:
>
> | Shape | Text reading / markup reading | Fix that makes both agree |
> |---|---|---|
> | `<noscript><img src={ pixel }>` (the fixture), `<svg><style><b href={ z }>` | plain / quoted | **quote it** — `src="{ pixel }"`: plain on both readings; the README already says so |
> | `<style>a<b { y }</style>` | plain / refuse (inside a tag) | not an attribute value, so quoting does not apply — move the value outside the element (a `data-` attribute on a nearby tag) |
> | `<textarea><a x=" </textarea><b href={ z }> ">` | quoted (region closed) / plain (inside the unclosed `"`) | quoting yields plain / refuse (the inserted `"` closes the markup reading's value) — still refused; the stray quote before it is the problem |
>
> The shipped remedy — "keep `<` and quotes out of the element's content
> before it, or move the value to an attribute" — is wrong for row 1 twice
> over: the value already *is* in an attribute, and the `<` before it is
> `<img`, which the author cannot remove. It is also vaguer than it needs
> to be for rows 2–3 ("to an attribute" of what?). One message can serve
> all three honestly if it leads with quoting, says when quoting is not the
> answer, and names the real condition (something before the interpolation
> that the markup reading never closes). The reviewer's "the current two
> remain right for the `<style>a<b x={ y }` shape" is not quite so — that
> shape is row 1 and quoting fixes it — which is why the old clauses are
> replaced rather than kept behind the new one.
>
> **The message, verbatim** (replaces the string in
> `CodegenError.swift`'s `.interpolationInTextElement` arm; one string, no
> trailing period; wrap with `\` continuations under 110 columns as the
> neighbouring arms do):
>
> ```
> A browser may read the content of this <style>, <title>, <textarea> or similar \
> element either as text or as markup (inside inline SVG or MathML, or with scripting \
> off for <noscript>), and the two readings place this interpolation differently — \
> quote the value (name="{ expr }"); if it is not an attribute value, or the content \
> before it opens a tag or a quote that is never closed, move the value outside the element
> ```
>
> The message and its fixture are new in this PR (`git show
> master:Sources/CumulusTemplates/CodegenError.swift | grep -c
> interpolationInTextElement` → `0`), so the reword moves exactly one
> line, `diagnostic-interpolation-in-text-element/expected.diagnostics`,
> and nothing on `master`. The Goldens README and the conventions skill do
> not repeat the old wording (the README's sentence is already the quoting
> advice) and are not touched. Steps 38–39 give the byte-identity checks
> for everything else.
>
> **Nits — decided, not built:**
> - *The dead `.component` branch in `firstInterpolation(in:)`
>   (`TemplateCodegen.swift:431`).* **Leave.** `emit` throws
>   `notYetSupported(.component)` before the loop rule can reach it, so the
>   branch is unreachable today, but #7 lands components and will make it
>   live; deleting it now means #7 puts it back. Harmless and correct as
>   written.
> - *`verdict` rule 5 reports the first path's refusal when paths refuse
>   for different reasons.* **Leave.** Any refusal is safe (Decision 13:
>   a refusal can never be an injection), the choice affects only which
>   of two true messages the author reads, and a "most specific state
>   wins" order would need its own ledger row and test for a shape no
>   probe or Prose view produced. If it ever misleads someone, file it
>   against #8 with the shape.
>
> Files to Touch, Order of Operations (steps 37–40), Test Strategy and
> ADR Coverage carry the threaded detail. `bin/check` is the gate; the
> html5lib oracle is not re-run (Test Strategy says why).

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

**After Amendment 4, "the emission every path wants" is judged by one test
per state, not by intuition about the escaper: can the escaped output of a
runtime `String`, together with the literal text before and after it,
complete a closer or opener that the scanner — which reads the
interpolation as empty — does not see?** Where the answer is yes and the
answer depends on the string (comments: `--` + `>`; script data: `<!--`'s
sub-states; CDATA: `]` + `]>`), the position is refused outright, and the
region is scanned as literal text to find its exit (Decision 13). Where the
answer is no (element text, quoted values, RCDATA/RAWTEXT content with no
closer in progress), plain emission stays. Where the answer is "yes, but
only while a closer is partly matched" (`</tit{ x }`), that one position
is refused as an element name. Nothing in the scanner reasons about what a
payload might contain; that reasoning is what Amendment 3 got wrong.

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
| `comment` *(rewritten by Amendment 4)* | `<!--` (**comment start / comment / comment end dash / comment end / comment end bang**); `<?`, `</` + non-letter, `<!` + anything but `--`/`[CDATA[` (**bogus comment**, and every **DOCTYPE** state — all end at `>`); *(Amendment 4)* also `<!`, `<!-` and `<![`…`<![CDATA` while the **markup declaration open** lookahead is unresolved, and the inside of a `<![CDATA[ … ]]>` section (Amendment 3's separate `markupDeclaration` state is folded in here) | **refuse** with the new `interpolationInComment` (Decision 13). ~~plain — the escaper removes `>`~~ *(struck by Amendment 4: `-`, `!` and `]` pass the escaper, so a string completes `-->`, `--!>` or `]]>` with the literal `>` after it — preamble rows 1–3 and 5)* |
| `script` *(Amendment 4, new)* | the `>` closing an opening `<script` (**script data**, §13.2.5.4, and its end-tag states .15–.16) — *and the same `>` leaves a second path in `text`* (Decision 10's fork, kept); until the appropriate end tag `</script` + whitespace, `/` or `>`. A `<!--` inside the region (**script data escape start**, .17–.19, the only entry to the escaped states) turns the path into one that **never exits** — Amendment 2's poison, with the script message (Decision 13) | **refuse** with the new `interpolationInScript` (Decision 13), both inside the element and anywhere after a `<script>` whose content contained `<!--` |
| `rawText(closer)` *(narrowed by Amendment 4)* | the `>` closing an opening `<style`, `<xmp`, `<iframe`, `<noembed`, `<noframes`, `<noscript`, `<plaintext` (**RAWTEXT**), `<title`, `<textarea` (**RCDATA**) — *and the same `>` leaves a second path in `text`* (Decision 10); until the appropriate end tag `</name` followed by whitespace, `/` or `>`, matched across run boundaries. *(Script data and CDATA are no longer here — see the `script` and `comment` rows.)* | **plain** while no closer is in progress (`matched == 0` — same as ERB; the per-state argument is in Decision 13); **refuse** `interpolationAsElementName` while one is (`<{ x }`, `</tit{ x }`, `</title{ x }` — the string can finish the end tag with the literal after it: preamble, the `p4-7`/`p4-9` rows) |
| `tag` | whitespace after the tag name, `/`, or the end of an attribute value (**before attribute name / attribute name / after attribute name / after attribute value (quoted) / self-closing start tag**); until `>` | **refuse** `CodegenError.interpolationInsideTag` (Decision 3). *(Amendment 3: `=` in **before attribute name** — `<a ={ z }>` — starts an attribute *named* `=`, so it stays `tag` and refuses; before Amendment 3 it entered `attributeValueStart` and codegen's quotes became name characters)* |
| `elementName` *(Amendment 2)* | `<` or `</` in `text`, and the tag name that follows (**tag open / end tag open / tag name**) until whitespace, `/` or `>` — *(Amendment 3)* any other scalar continues the name, as §13.2.5.8 says, so `<a={ z }>` is refused here and not quoted | **refuse** `interpolationAsElementName` (Decision 8) |
| `attributeValueStart` | `=` after an attribute name (**before attribute value**); survives whitespace | **quoted** (Decision 1) |
| `unquotedValue` | a non-quote, non-whitespace character in `attributeValueStart` (**attribute value (unquoted)**); back to `tag` on whitespace, `text` on `>` | **refuse** `interpolationInsideTag` — a partial unquoted value (`href=/t/{ slug }`) cannot be quoted correctly |
| `quotedValue(quote)` | `"` or `'` in `attributeValueStart` (**attribute value (double-/single-quoted)**); to `tag` on the matching quote | **plain** (unchanged) |
| `ambiguous` *(Amendment 1)* | a join whose arms disagree; clears by itself when the candidate paths reconverge — **or** *(Amendment 2)* the `unknown` path a non-state-neutral loop leaves behind, which never clears — **or** *(Amendment 3)* the two paths a region-opening tag leaves behind, which reconverge at the region's end tag | reported by `state` when the paths' `State`s differ. What codegen does is decided by `verdict` (Decision 10, combine rule rewritten by Amendment 4): any path in `script` → `interpolationInScript`; else any path in `comment` → `interpolationInComment`; else any `unknown` path → `interpolationInAmbiguousContext`; else all paths agree → that emission (plain / quoted / the first path's refusal); else, when the set holds a region fork → `interpolationInTextElement`; else `interpolationInAmbiguousContext` (Decisions 6 and 7) |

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
~~Amendment 3 adds a **fifth** and **sixth**, `interpolationInMarkupDeclaration`
and `interpolationInTextElement`; Decision 11 argues each. Six cases is the
ceiling this plan expects.~~ *(Rewritten by Amendment 4.)* Amendment 4 adds
a **fifth**, **sixth** and **seventh**: `interpolationInComment` (comment,
bogus comment, DOCTYPE, CDATA section, and the `<!`/`<!-`/`<![CDATA` prefix
that opens one — Amendment 3's `interpolationInMarkupDeclaration` is folded
into it), `interpolationInScript`, and `interpolationInTextElement` (the
fork's disagreement inside `<style>`/`<title>`/`<textarea>`/…). Decision 13
argues each and gives the messages. Seven is the ceiling: every refusing
position the tokenizer has is now named, and every region the scanner does
not judge has a message that says so.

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
| `markupDeclarationOpen` | markup declaration open (.42), lookahead unresolved after `<!` | `-` → `commentOpenDash`; `[` → `cdataOpen(1)`; `>` → `data` (a bogus comment that ends at once); anything else → `bogusComment` (DOCTYPE and incorrectly-opened-comment both run to `>`) | `comment` *(Amendment 4: was `markupDeclaration`)* |
| `commentOpenDash` | (.42), after `<!-` | `-` → `commentStart`; `>` → `data`; anything else → `bogusComment` | `comment` *(Amendment 4)* |
| `cdataOpen(matched)` | (.42), after `<![`, `<![C`, … `<![CDATA` — matching `[CDATA[` case-sensitively | next expected scalar → advance; the final `[` → **fork**: one path `cdataSection`, one path `bogusComment` (Decision 10: CDATA sections exist only in foreign content, otherwise it is a bogus comment); `>` → `data`; any other mismatch → `bogusComment` | `comment` *(Amendment 4)* |
| `cdataSection` / `cdataSectionBracket` / `cdataSectionEnd` *(Amendment 4, new — replaces the `rawText(closer: "]]>")` spelling)* | CDATA section (.69), CDATA section bracket (.70), CDATA section end (.71) | `]` → bracket; in bracket `]` → end, else → section; in end `>` → `data`, `]` → **stay** (so `]]]>` closes — html5lib confirms; the generic restart matcher would say it does not), else → section. All three are refuse states; no interpolation is ever judged inside | `comment` |
| `commentStart` | comment start (.43) | `-` → `commentStartDash`; `>` → `data` (abrupt-closing-of-empty-comment — **`<!-->`**); anything else → `comment` | `comment` |
| `commentStartDash` | comment start dash (.44) | `-` → `commentEnd`; `>` → `data` (**`<!--->`**); anything else → `comment` | `comment` |
| `comment` | comment (.45); **comment less-than sign / bang / bang dash / bang dash dash (.46–.49) collapsed** | `-` → `commentEndDash`; anything else → stay | `comment` |
| `commentEndDash` | comment end dash (.50) | `-` → `commentEnd`; anything else → `comment` | `comment` |
| `commentEnd` | comment end (.51) | `>` → `data`; `!` → `commentEndBang`; `-` → stay; anything else → `comment` | `comment` |
| `commentEndBang` | comment end bang (.52) | `-` → `commentEndDash`; `>` → `data` (incorrectly-closed-comment — **`--!>`**); anything else → `comment` | `comment` |
| `rawText(closer, matched)` *(rewritten by Amendment 4)* | RCDATA (.2, .9–.11), RAWTEXT (.3, .12–.14), PLAINTEXT (.5) | `</name` (ASCII case-insensitive, matched across runs as today; `matched` counts from the `<`) **followed by ws, `/` or `>`** — an *appropriate end tag* — → the closing tag's `beforeAttributeName` / `selfClosingStartTag` / close respectively (`</titles>` closes nothing: after the full name, a non-delimiter scalar drops `matched` to 0 — or to 1 if it is `<`). PLAINTEXT: never leaves in a browser; modelled with closer `</plaintext` — an early exit is safe because the browser never leaves the region, so nothing the scanner does after it can be read as a tag | `rawText(closer)` while `matched == 0`; **`elementName`** while `matched ≥ 1` (Decision 13: the string can finish the end tag with the literal after it) |
| `script(closerMatched, commentMatched)` *(Amendment 4, new — split out of `rawText`)* | script data (.4), script data less-than sign (.15), script data end tag open/name (.16), script data escape start (.17), script data escape start dash (.18); **and nothing from .19 onward** | `</script` + delimiter → as for `rawText` (matched across runs, `</scripts>` closes nothing); the four-scalar sequence `<!--` → `scriptUnmodelled` (the only entry into the escaped states, §13.2.5.17–18: `<!` then `-` then `-`; `<!-x` returns to script data). Both matchers restart on mismatch with the "the mismatching scalar may begin the string" rule; they share the `<` | `script` |
| `scriptUnmodelled` *(Amendment 4, new)* | *(stands for .19–.31 — script data escaped … double escaped end tag name — which are **not modelled**)* | nothing — like `unknown`, it consumes every scalar and never changes; it never reconverges with the data path, so a `<script>` that contained `<!--` refuses every later interpolation on the page with the script message | `script` |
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
- ~~**Script-data sub-states (.15–.31) into a mode plus matchers.** … **This
  is modelled, not poisoned.**~~ *(Struck by Amendment 4.)* The collapsed
  model was wrong at `<script><!-->` (escape start dash → `>` reconsumes in
  script data, so the browser is back in *plain* script data and the first
  `</script>` closes it; the model stayed "escaped" and a later `<a href={ z }>`
  was emitted plain — html5lib confirms the injection). Amendment 4 models
  .15–.18 exactly on literal text (two matchers sharing the `<`) and
  **poisons on `<!--`** with `scriptUnmodelled`. The old objection —
  "the diagnostic would say 'which @if arm ran'" — is answered by giving the
  poisoned path its own `State.script` and therefore the script message,
  which names the cause ("after a `<script>` whose content contains `<!--`").
  The cost is that a page with an old-style `<script><!-- … //--></script>`
  block refuses every interpolation after it; no Prose view has one, and the
  remedy is to delete the `<!--` (browsers have not needed it since HTML 4).
- **CDATA section (.69–.71): three states, not the restart matcher.**
  `]]]>` closes a CDATA section (end state: `]` → stay); a generic
  "restart on mismatch" matcher for the closer `]]>` drops to 1 at the third
  `]` and misses the `>`. Decision 9's table spells the three states.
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
| 1 | `<!{ x }--> <a href={ z }>` (x = `foo`), `<!-{ x }-> …`, `<!{ x } > <a title="--> <b href={ z }>"` (x = `--`) | plain / injects | `interpolationInComment` at `{ x }` *(Amendment 4: was `interpolationInMarkupDeclaration`)* |
| 2 | `<!--> <a href={ z }>`, `<!---> …`, `<!-- x --!> …` | plain (stuck in `comment`) / injects | quoted |
| 3 | `<a ={ z }>`, `<a/={ z }>`, `<a x="y"={ z }>` | quoted, quotes become name chars / injects | `interpolationInsideTag` |
| 3b | `<a={ z }>` | same | `interpolationAsElementName` (a browser's tag name is `a="zz`) |
| 4 | `</ <script><a href={ z }></script>`, `</<script>…`, `</1<!-- > <a href={ z }>`, `<? <script>…`, `<?<!-- > …` | plain / injects | quoted (bogus comment ends at the `>` of `<script>` / `<!-- >`) |
| 5 | `<svg><script><b href={ z }></script></svg>`, same with `<style>` | plain (`rawText`) / injects | `interpolationInScript` for `<script>` (the script path refuses on its own, fork or no fork); `interpolationInTextElement` for `<style>` (fork: RAWTEXT path plain, data path quoted) *(Amendment 4)* |
| 6 | `<textarea><a x=" </textarea><b href={ z }> ">`, same with `<title>` | plain (`quotedValue`) / injects | `interpolationInTextElement` (RCDATA path plain, data path quoted… the paths disagree) |
| 7 | `<script><!--<script></script><a x="</script><b href={ z }>` | plain (`quotedValue`) / injects | `interpolationInScript` *(Amendment 4: the script path became `scriptUnmodelled` at `<!--` and never exits; the data path's opinion is irrelevant because a script refusal wins)* |
| 8 | `<svg><![CDATA[ > <!-- ]]> <b href={ z }>` | plain (`comment`) / injects | `interpolationInComment` *(Amendment 4: CDATA path quoted, bogus path inside `<!-- ]]> <b href=` — a comment refusal wins over a quoted path)* |
| 9 | `<script>x</scripts><!-- </script><b href={ z }>-->`, `<script>x</scripts><a href="</script><b href={ z }>">` | plain / injects | `interpolationInScript` *(Amendment 4: the script path stays in script data past `</scripts>`; in the first shape it also hit `<!--` and is `scriptUnmodelled`)* |

Rows 5–9 are the five found while anchoring. *(Amendment 4)* All nine rows,
the preamble's rows 1–5 and the planner's `p4-*` rows are in the committed
harness's reproduction list, and `pass-4-baseline/repro-oracle.txt` is their
html5lib run against `e905c0d` (31 distinct injecting templates). The
implementer reproduces that file in step 22 and drives it to zero in step 34
— the oracle, not this table, is the authority.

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
not (both plain). `codegen-coalesced-text` pins exactly that template and it
must keep compiling byte-for-byte. ~~Prose's `layouts/application.html.erb`
interpolates `theme_mode` inside a `<script>` string literal — both must
keep compiling.~~ *(Struck by Amendment 4: that Prose line is refused under
Option B and the port rewrites it onto a `data-` attribute; see the
preamble and Decision 13.)* So `MarkupContext` gains:

```swift
/// What codegen may do with an interpolation here, agreed by every path.
enum Verdict: Equatable {
    case plain              // every path: text, rawText(matched == 0), quotedValue
    case quoted             // every path: attributeValueStart
    case refuse(State)      // some path refuses — see the combine rule for which state
    case ambiguous(Reason)  // the paths disagree on plain/quoted, or one is unknown
    enum Reason: Equatable { case arms, textElement }
}
var verdict: Verdict
```

*(Amendment 4 rewrote the comments: `comment` is no longer a plain state,
`rawText` is plain only with no closer in progress, and `refuse` no longer
requires every path to agree — a refusing region path wins.)*

*(Rewritten by Amendment 4.)* Per-path emission: `text`, `quotedValue`, and
`rawText` with `matched == 0` → plain; `attributeValueStart` → quoted;
`script` (including `scriptUnmodelled`) → refuse(.script); `comment` (all
of: comment states, bogus comment, DOCTYPE, the `<!`/`<!-`/`<![CDATA`
prefixes, the CDATA section states) → refuse(.comment); `tag`,
`unquotedValue`, `elementName` (including `rawText` with `matched ≥ 1`) →
refuse(that state); `unknown` → ambiguous. **Combine, in this order:**

1. any path refuse(.script) → `.refuse(.script)`;
2. else any path refuse(.comment) → `.refuse(.comment)`;
3. else any path `unknown` → `.ambiguous(.arms)`;
4. else all paths' emissions equal → that emission;
5. else all paths refuse (with different tag-position states) → `.refuse` with the first path's state;
6. else if the context's `hasRegionFork` flag is set → `.ambiguous(.textElement)`;
7. else → `.ambiguous(.arms)`.

Rules 1–2 exist so that `<script>{ x }</script>` reports the script message
and not "two readings differ": the data path is in element text there and
would otherwise turn the verdict into a fork disagreement. Region refusals
win over everything because on *some* browser reading the author's
interpolation is inside that region, and that is the fact the message must
carry. `hasRegionFork` is a **context-level** `Bool`, not a
path field — a path field would break `Path` equality and the paths would
never reconverge: set when `scan` receives a forked path, OR-ed by `union`,
cleared by `dedupe` whenever the set collapses to one path. (A per-path
"is in `rawText` now" test is not enough: in reproduction row 8 the CDATA
path has already left its region and is in `beforeAttributeValue` when it
disagrees with the bogus-comment path.) `state` keeps its current meaning
(the paths' common `State`, else `.ambiguous`) for tests and docs;
`needsQuotes` switches on `verdict` instead.

~~Soundness of "all plain → plain": whichever path is the browser's, plain
emission of an escaped string is inert in data (no `<`), in a quoted value
(no quote), in a comment/DOCTYPE/bogus comment (no `>`), and in any text
region (no `<`, no `]]>`).~~ *(Struck by Amendment 4 — this is the argument
that was wrong. "No `>`" shows the string cannot close a comment alone; it
says nothing about the string plus the literal `>` after it. The replacement
is Decision 13's per-state ledger, whose test is "escaped output plus the
surrounding literal", and under which `comment` is not a plain state at
all.)* Soundness of "all quoted → quoted" is unchanged: only
`beforeAttributeValue` says quoted, so every path is there and the browser
is too — provided the path that models the browser is in the set, which is
the fork's guarantee. The `Reason` only chooses the message; both reasons
refuse.

*What this costs (rewritten by Amendment 4).* An interpolation inside
`<style>`, `<title>`, `<textarea>`, `<noscript>` and the other RCDATA/RAWTEXT
elements compiles when the content before it, inside the element, contains
nothing the data path would read as a tag, comment or quote and no end-tag
prefix is in progress — `<title>{ title }</title>`,
`<textarea name="body">{ body }</textarea>`, `<style>.a \{ color: { c } \}</style>`.
It is refused when a `<` + letter, `<!--`, `</`, `<?` or an unbalanced quote
precedes it inside the element (`<noscript><img src={ x }></noscript>` —
quoted `src="{ x }"` still compiles) with `interpolationInTextElement`, and
when it sits inside a partly matched end tag (`</tit{ x }le>`) with
`interpolationAsElementName`. An interpolation inside `<script>` is refused
**always**, with `interpolationInScript` — including
`<script>@for i in xs { console.log({ i }); }</script>` and Prose's
`var mode = '{ theme }'`, both of which compiled under every earlier commit
(the `scriptContentIsNotATag` unit expectation inverts for that reason, not
Amendment 3's — Test Strategy). The remedy in the script message is the
`data-` attribute pattern Prose already uses for Stimulus; the remedy in the
text-element message is "keep `<` and quotes out of the content before it,
or move the value to an attribute".

**11. (Amendment 3) Where the spec and a simple scanner diverge, this is the
refuse-versus-model ledger, and two new `CodegenError` cases carry the
refusals no existing remedy fits.** Refusing is always safe (a compile error
is not an injection); modelling is chosen where the construct is plausible in
a real template and the spec's behaviour is a pure tokenizer fact.

| Divergence | Choice | Cost in false refusals |
|---|---|---|
| `<!{ x }`, `<!-{ x }`, `<![CDA{ x }` — a runtime string would finish the opener | **refuse** (`interpolationInComment` — *Amendment 4 folded `interpolationInMarkupDeclaration` into it*) | none: no real template interpolates into `<!` |
| `<!-->`, `<!--->`, `--!>` end a comment | **model** the exit (the six comment states of Decision 9) on literal text — *Amendment 4: the text is always literal because no interpolation may sit inside* | none; before this, a comment closed this way silently unquoted everything after it, and an inexact exit is a lure (`p4-10`) |
| `<!-- { x } -->` — an interpolation inside a comment of any spelling | **refuse** (`interpolationInComment`) — *Amendment 4*. The string plus the literal after it can complete `-->`, `--!>`, `<!-->` (preamble rows 1–3) | `<!-- { x } -->` no longer compiles; no Prose view interpolates into a comment (`grep '<!--.*<%' app/views` is empty) |
| `=` with no attribute name | **model** the spec's attribute states; the position is then `.tag` and the existing `interpolationInsideTag` remedy ("write name={ expr }") is exactly right | none: `<a ={ z }>` is a typo |
| `<a={ z }>` — `=` continues the tag name | **model** (tag name takes any scalar); refused as `interpolationAsElementName`, whose message is literally what a browser does | none |
| `<?…>`, `</x…>`, `<!x…>` bogus comments, DOCTYPE internals | **model** the region (ends at `>`) and **refuse** an interpolation inside it (`interpolationInComment`) — *Amendment 4 reverses Amendment 3's "inert, plain"*. The closure test passes for these (the only closer is `>`, which the escaper removes), so this refusal is for uniformity of the rule an author learns — "never inside a comment" — not for safety | none: `<?{ x }>` and `<!DOCTYPE { x }>` are typos |
| RCDATA/RAWTEXT/PLAINTEXT regions (`<style>`, `<title>`, `<textarea>`, `<xmp>`, `<iframe>`, `<noembed>`, `<noframes>`, `<noscript>`, `<plaintext>`) | **model** the region *and* **fork** (Decision 10); **plain** inside while no end-tag prefix is matched; **refuse** (`interpolationAsElementName`) while one is — *Amendment 4* | interpolations after markup-like content inside those elements (Decision 10), and `</tit{ x }le>`-style splits |
| `<script>` in HTML or inline SVG | **model** entry, the appropriate end tag, and `<!--` (§13.2.5.4, .15–.18) on literal text; **refuse** every interpolation inside (`interpolationInScript`); **fork** at the start tag as for the other regions — *Amendment 4* | Prose's `var mode = '{ theme }'` and `<script>@for … { console.log({ i }) }</script>` are refused; the `data-` attribute pattern replaces them |
| script-data escaped and double-escaped states (.19–.31) | ~~**model** exactly~~ **poison** on `<!--` inside `<script>` (`scriptUnmodelled`, never exits, script message) — *Amendment 4* | every interpolation after a `<script>` whose content has `<!--`; no Prose view has one |
| `<![CDATA[ … ]]>` | **model** the three CDATA section states on literal text and **fork** with bogus comment; **refuse** an interpolation inside (`interpolationInComment`) — *Amendment 4* | `<svg><![CDATA[ { x } ]]></svg>` no longer compiles; no Prose view has CDATA |
| foreign content, integration points, insertion modes that ignore a start tag, the scripting flag | **never tracked** — the fork covers every case by keeping both tokenizer futures | as above |
| `</scripts>` and other non-appropriate end tags | **model** (delimiter after the closer) | none; before this the scanner left the region early |

~~*The two new cases*~~ *(Rewritten by Amendment 4.)* **The three new cases**
(sibling `CodegenError` cases; position the interpolation's `{`; one
sentence, no trailing period, `LexError` house style; **no existing message
changes**, so no existing golden moves — Amendment 3's
`interpolationInMarkupDeclaration` is not built and does not exist):

- `case interpolationInComment(position: SourcePosition)` — fires for
  `Verdict.refuse(.comment)`: inside `<!-- … -->` in any of its states,
  inside a bogus comment (`<?…>`, `</ …>`, `<!x…>`) or DOCTYPE, inside
  `<![CDATA[ … ]]>`, and on the `<!`, `<!-`, `<![CDATA` prefixes. Message:
  `An interpolation cannot sit inside a comment, a <!DOCTYPE>, a <![CDATA[ section or the <! that opens one — a runtime value could complete the closer together with the text after it, so move the interpolation outside or delete it`.
  Why not reuse: `interpolationAsElementName` says "write each tag out" —
  there is no tag; `interpolationInsideTag` says "write name={ expr }" —
  there is no attribute; `interpolationInAmbiguousContext` says "make every
  arm leave the tag in the same place" — there is no arm. Doc comment names
  `<!-- { x } -->` with `x = "--"` and `<!{ x }-->`, and states that the
  escaper's five entities leave `-`, `!` and `]` alone.
- `case interpolationInScript(position: SourcePosition)` — fires for
  `Verdict.refuse(.script)`: inside `<script>` on any browser reading, and
  anywhere after a `<script>` whose content contained `<!--`. Message:
  `An interpolation cannot sit inside <script> (in HTML or inline SVG) or anywhere after a <script> whose content contains <!-- — keep the script static (literal braces are written \{ \}), pass the value through a data- attribute the script reads such as data-theme-mode={ mode } or a Stimulus data-*-value, and keep <!-- out of scripts`.
  The remedy is the pattern the Prose views already use for every value a
  Stimulus controller reads: `data-comment-edit-comment-id-value="<%= comment.id %>"`
  (`comments/_comment.html.erb:19`), and for structured data a JSON string
  on a quoted attribute, `data-traffic-chart-data-value="<%= @views_by_day.to_json %>"`
  (`admin/traffic/show.html.erb:35`). In a Cumulus template that is
  `data-comment-edit-comment-id-value={ comment.id }` (auto-quoted) or
  `data-traffic-chart-data-value="{ json }"`; the layout's theme script
  becomes `<html data-theme-mode={ themeMode }>` read with
  `document.documentElement.dataset.themeMode`. The braces clause is there
  because a stray `{ … }` in JavaScript is lexed as an interpolation (ADR
  0002) and would otherwise be reported as an interpolation the author did
  not write. Doc comment names both producers and says the second one is a
  poison: the path never exits, so the refusal reaches the end of the file.
- `case interpolationInTextElement(position: SourcePosition)` — fires for
  `Verdict.ambiguous(.textElement)`. Message (reworded from Amendment 3:
  `<script>` is out of the list, and `<!--` is no longer the example because
  a `<!--` on the data path is now a comment refusal):
  `A browser may read the content of this <style>, <title>, <textarea> or similar element either as text or as markup (inside inline SVG or MathML, or with scripting off for <noscript>), and the two readings place this interpolation differently — keep < and quotes out of the element's content before it, or move the value to an attribute`.
  Why not reuse `interpolationInAmbiguousContext`: its remedy is "make every
  arm leave the tag in the same place", and the author wrote no arm; that is
  the wrong-remedy class Amendment 2 already refused to ship. Rewording the
  existing message would move `diagnostic-ambiguous-attribute-arms` and
  `diagnostic-ambiguous-after-loop`; a new case moves nothing.

`interpolationInAmbiguousContext` keeps both of its producers (arms, loops)
and is also what a poisoned set reports — its message covers those. The
`CodegenError` type doc gains "or inside a comment, a script, or an element
whose content a browser might read as markup".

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
- `tools/review/html5-oracle/Probes.swift` — the Swift half, originally
  verbatim from `ZZReview3Probes.swift`; *(Amendment 4)* now extended by the
  planner (env-var `outDir`, payload alphabet, `p4-*` rows, region-wrapping
  fuzz, Prose-shaped realistic list — see the harness section below).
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
to forbid tooling. A README in the tool directory (written by the planner
for Amendment 4) says what it is, how to run it, the committed baselines,
and that it is review-time only.

**Harness changes — made by the planner for Amendment 4, committed in
`tools/review/html5-oracle/`** (Amendment 3's list of changes for step 22 is
superseded; the implementer makes only the two *after-run* edits named at
the end of this section):

- `outDir` reads `CUMULUS_ORACLE_OUT` (fatalError if unset) and creates it.
- **Payload alphabet.** Reproductions render each case for
  `x ∈ {"", "--", "-", "!", "--!", "]", "]]", "]]]", "foo", "DOCTYPE", "le", "ipt", "/"}`;
  `z` is always `zz onxx=alert(1)`, `y` is `yy onyy=1`. The fuzz picks a
  payload **per interpolation** from a list that mixes marker strings
  (`zz onxx=1`), marker strings with closer fragments attached
  (`zz onxx=1--`, `zz onxx=1-`, `--zz onxx=1`, `zz onxx=1--!`, `]]zz onxx=1`,
  `zz onxx=1]]`, …) and bare closer fragments (`--`, `-`, `!`, `--!`, `]`,
  `]]`, `]]]`, `/`, `ipt`, `le`, `ript`, `tle`). Pass 3's single payload
  could not complete a closer; this one can.
- **Reproduction list** = pass 3's 24 + the six `repro-b` cases + Decision
  9's rows 5–9 + 23 `p4-*` rows: the preamble's rows 1–5, the mid-closer
  shapes (`</tit{ x }`, `</sty{ x }`, `</scr{ x }`, `<{ x }style`), the two
  exact-exit lures (`<!--> <a x="--> <b href={ z }>">` and the
  double-escaped one), `<script><!-- x --> </script><a href={ z }>` (the
  poison case), `<!DOCTYPE { x }>`, the plain-inside-region shapes that B
  refuses (`<!-- { x } -->`, `<script>var m = '{ x }';</script>`,
  `<svg><![CDATA[ { x } ]]></svg>`), the plain-inside-region shapes that stay
  legal (`<style>.a \{ color: { x } \}</style>`, `<title>{ x }</title>`,
  `<textarea name="body">{ x }</textarea>`), `<svg><title>x</title></svg><a href={ z }>`,
  `<svg><![CDATA[ x ]]]></svg><a href={ z }>` (the `]]]>` closer),
  `<script>x</script ><a href={ z }>` (appropriate end tag with whitespace),
  and the Prose layout rewrite
  `<html data-theme-mode={ x }><script>var m = document.documentElement.dataset.themeMode;</script><title>{ y }</title><a href={ z }></html>`.
- **Fuzz.** Fragments gain `<svg>`, `</svg>`, `<title>`, `</title>`,
  `<textarea>`, `</textarea>`, `<noscript>`, `</noscript>`, `<![CDATA[`,
  `]]>`, `]`, `<?`, `</scripts>`, `<script><!--`, `</scr`, `ipt>`, `</sty`,
  `le>`, `</tit`, `<script`, `--`, `]]`. The generator gains a second
  branch (15 % at depth < 2) that wraps a generated inner string in
  `<!-- … -->`, `<!--…>`, `<script>…</script>`, `<svg><![CDATA[ … ]]></svg>`,
  `<style>…</style>`, `<title>…</title>` or `<textarea>…</textarea>`, so
  interpolations land inside regions on purpose. Four executions per
  compiled template instead of three; the JSON cap is 80 000 lines.
- **Realistic list.** Must-compile gains the rewritten Prose layout head,
  `<title>{ title }</title>`, `<textarea name="body" rows="3">{ body }</textarea>`,
  `<noscript><img src="{ pixel }"></noscript>`, the SVG-title rejoin, the
  neutral script loop, `<script src="/app.js" data-comment-edit-comment-id-value={ id }></script><a href={ z }>`,
  `<div data-controller="traffic-chart" data-traffic-chart-data-value="{ json }"></div>`,
  `<style>.a \{ color: { c } \}</style><a href={ z }>`, a static comment
  followed by `<a href={ z }>`, `<!--><a href={ z }>`, and
  `<script>if (a<b) \{ x = 1 \}</script><a href={ z }>` (a static script
  with a `<` in it — the data path must rejoin at `</script>`).
  Must-refuse gains `<script>@for i in xs { console.log({ i }); }</script>`
  (moved from must-compile), `<script>var mode = '{ theme }';</script>`,
  `<!-- { x } -->`, `<svg><![CDATA[ { x } ]]></svg>` and
  `<script><!-- x --></script><a href={ z }>`.
- `refusalKey` buckets unknown cases as `other:<description>` so the
  after-run report is readable before the keys are added.

**Baseline, measured by the planner against `e905c0d` with this harness and
committed as `pass-4-baseline/`** (step 22 reproduces these exactly):

```
repro:  parsed=715   rendered-html-with-injection=331 distinct-templates=31
fuzz:   parsed=26888 rendered-html-with-injection=97  distinct-templates=66
fuzz-report: total=40000 compiled=8792 lexOrParse=0
             refused=[ambiguous 14883, elementName 1087, insideTag 694, partial 316]
             executions=35168 jsonLines=26888  scanner-oracle hits: 6
realistic:   5 × UNEXPECTEDLY COMPILED, 0 × REFUSED
```

The 31 injecting reproductions include `p4-1`, `p4-2`, `p4-3` (rows 1–3),
`p4-7`, `p4-8`, `p4-9` (mid-closer), `p4-10`, `p4-11` (exact-exit lures),
and every pass-3 row. `p4-4` and `p4-5` are *not* hits at baseline — as the
implementer predicted, they are safe today and would have regressed under
Amendment 3. The six scanner-oracle hits (pass 3 had 0) are the scanner
disagreeing with a fresh scan of its own output once a payload carries `-`
or `]` — the same class, seen from inside.

**Acceptance in step 34**, after the two after-run edits to `Probes.swift`
(`isSafe` on `verdict` with `.plain`/`.quoted` safe; `refusalKey` gains the
three new cases): `oracle.py` over `fuzz.jsonl` and `repro.jsonl` reports
`rendered-html-with-injection=0 distinct-templates=0`; `scanner-oracle
hits: 0`; the realistic report has no `REFUSED:` line and no
`UNEXPECTEDLY COMPILED:` line; every reproduction marked "refused" in
Decision 9's table or in the `p4-*` list above shows `REFUSED:` with the
named error in `repro-report.txt`.

**13. (Amendment 4) Option B — the scanner never judges an interpolation
inside a comment, a `<script>` or a CDATA section; every state that still
permits one passes the "escaped output plus surrounding literal" test; and
region exits are found on literal text.** Written against
`MarkupContext.swift` and `TemplateCodegen.swift` at `e905c0d` (Amendment 3
is unbuilt; the current code has fifteen `Scan` cases, `rawText(closer:
matched:)` for `script`/`style` only, no fork, no `verdict`).

*The test.* For a scanner state S in which codegen would emit an escaped
runtime `String` plain, ask: is there a string over the escaper's output
alphabet (everything but `& < > " '`) such that *preceding literal* +
*string* + *following literal* moves the browser's tokenizer somewhere the
scanner — which reads the interpolation as empty — does not go? If yes,
plain emission in S is unsound. The per-state ledger:

| State | Closer / opener that could be completed | Alphabet needed | Verdict |
|---|---|---|---|
| `data` | `<` (tag open) | `<` — **not** in the alphabet; a preceding literal `<` would already have moved the scanner to `tagOpen` | **plain, sound** |
| `attributeValueQuoted(q)` | `q` alone — a single scalar, no multi-scalar closer | `"`/`'` — not in the alphabet | **plain, sound** |
| `beforeAttributeValue` (auto-quoted) | codegen wraps the string in `"…"`; then as above, and `requireValueEnds` guarantees the closing quote precedes a delimiter | — | **quoted, sound** |
| `rawText` (RCDATA/RAWTEXT), `matched == 0` | `</name` + delimiter; needs `<` to begin | `<` — not in the alphabet; and no prefix is in progress | **plain, sound** (character references decode to characters, never to markup, in RCDATA) |
| `rawText`, `matched ≥ 1` | the rest of `</name` plus the delimiter — `<` + `/`, `</tit` + `le>`, `</title` + ` ` (a full match awaiting its delimiter is still `matched ≥ 1`: `</titlezz …` is not an appropriate end tag, html5lib confirms) | letters, `/`, space — **all in the alphabet** | **refuse** as `elementName` — `interpolationAsElementName`, whose message ("an element name cannot be an interpolation") is exactly what the author wrote |
| `comment`, `commentEndDash`, `commentEnd`, `commentEndBang`, `commentStart`, `commentStartDash` | `-->`, `--!>`, `<!-->`, `<!--->` — the string supplies `-`, `--`, `!`, `--!` and the literal supplies `>` | `-`, `!` — in the alphabet (preamble rows 1–3) | **refuse** — `interpolationInComment` |
| `bogusComment` (incl. DOCTYPE), `markupDeclarationOpen`, `commentOpenDash`, `cdataOpen` | `>` alone for the first; the openers `<!--`/`<![CDATA[` for the prefixes | `>` not in the alphabet; `-`, `[`, letters are | **refuse** — `interpolationInComment` (the prefixes for safety; the bogus/DOCTYPE inside for one rule an author can learn) |
| `cdataSection*` | `]]>` — string supplies `]`, `]]`; literal supplies `>` or `]>` | `]` — in the alphabet (preamble row 5) | **refuse** — `interpolationInComment` |
| `script`, `scriptUnmodelled` | `</script` + delimiter (needs `<` — sound on its own), **but** the escaped/double-escaped states are not modelled, so the scanner cannot say where the region ends once `<!--` is in play, and inline-SVG `<script>` is markup | — | **refuse** — `interpolationInScript` (the maintainer's decision; no per-payload argument is attempted) |
| `tag`-family, `elementName`-family, `attributeValueUnquoted` | — | — | **refuse** (unchanged from earlier amendments) |
| `unknown` | — | — | **refuse** `interpolationInAmbiguousContext` (unchanged) |

Every state with a "sound" verdict above is one where the alphabet cannot
produce the *first* scalar of any closer or opener and no closer is in
progress; that is the whole argument, and it does not depend on what a
payload might contain beyond "no `<`, `>`, `"`, `'`, `&`". The
`hasRegionFork` combine rule then requires every path to be individually
sound before emitting plain, so a browser reading the page under either
tree-builder future sees an inert string.

*Scope, settled per element.*

- **`<script>` — refused**, in HTML and inline SVG, every sub-state. Prose
  has exactly one interpolation inside a script (`layouts/application.html.erb:6`)
  and it moves to `<html data-theme-mode={ themeMode }>` — the same
  mechanism as all thirty-odd `data-*-value` attributes the Prose Stimulus
  controllers read. Recorded as a port note in the preamble.
- **`<style>` — stays legal** under the RCDATA/RAWTEXT row. RAWTEXT has no
  escape states, its only exit is the appropriate end tag, and the
  `matched ≥ 1` refusal closes the mid-closer hole. Prose interpolates no
  `<style>` content today (`grep '<style' app/views` is empty; theme colours
  ride on `style="background-color: <%= … %>"`, a quoted attribute), so no
  need pulls a refusal *or* a permission; permission is chosen because the
  machinery exists for `<title>` regardless and a refusal would be a rule
  with no safety gain. CSS-context escaping remains the standing Non-Goal.
- **`<title>`/`<textarea>` (RCDATA) — stay legal**, same row.
  `codegen-coalesced-text` pins `<title>{ title }</title>`; Prose's layout
  has `<title><%= content_for(:title) || site_name %></title>` and every
  form has a `text_area`. html5lib confirms the fork is still needed for
  them (`<svg><title><a href=zz onxx=1></title></svg>` puts `onxx` on `<a>`),
  and Amendment 3's row 6 (`<textarea><a x=" </textarea><b href={ z }> ">`)
  is closed by the fork's disagreement.
- **`<noscript>`, `<xmp>`, `<iframe>`, `<noembed>`, `<noframes>`,
  `<plaintext>` — stay legal** under the same row and fork; nothing in Prose
  uses them except `<noscript>` around a pixel, which is `src="…"` and
  compiles.
- **Comments, bogus comments, DOCTYPE, CDATA — refused.** One state
  (`State.comment`), one message.

*Region exit: literal scanning, not poison-on-first-interpolation.* Two
policies were on the table. (a) Poison the context from the first
interpolation inside an abandoned region onward. (b) Allow no interpolation
inside, so the region's text is fully literal and its closer can be scanned
exactly against the spec. **(b) is chosen**, for three reasons. First, under
B there *is* no first interpolation inside a comment/script/CDATA region to
poison from — it is refused — so (a) collapses into "poison every page that
contains a comment", and every fixture in the corpus starts with one. Second,
exactness of the exit is not optional: an inexact exit is a *lure* even with
no interpolation inside the region (`<!--> <a x="--> <b href={ z }>">`,
`p4-10`, injects today exactly because the scanner leaves the comment late
and quotes `z` inside what the browser reads as a quoted value). Third,
literal text makes exactness cheap: the six comment states, the three CDATA
states and the appropriate-end-tag rule are pure tokenizer facts with no
payload in them. The one region whose exit is *not* tractable on literal
text without the states the maintainer ruled out — script data after
`<!--` — uses poison (`scriptUnmodelled`), with the script message so the
author is told the cause. That path never rejoins the data path, so a
`<script>` containing `<!--` makes the rest of the page ambiguous forever;
every later interpolation is refused with the script message, and a loop
around such a script is non-neutral (its exit contains a path its entry did
not). This is the honest answer for a construct no Prose view has.

*Why not Option A.* A closure rule — "in comment state, add every sub-state
reachable from here over the escaper's output alphabet, and emit plain only
if all of them are still inside the comment" — was rejected because: (1) it
reintroduces payload reasoning into the scanner, which is the exact place
Amendment 3 was wrong; (2) from `comment` the reachable set over
`{-, !, …}` includes `commentEnd`, whose next literal `>` closes the
comment, so the rule's answer depends on the *following* literal text, and
that text may sit across directive arms and loop iterations — a second
walker, which Decision 7 already rejected; (3) the oracle cannot confirm it
without enumerating payloads per state; (4) what it would buy is
`<!-- { x } -->` and `<script>var m = '{ x }'</script>`, one of which no
Prose view writes and the other of which has an idiomatic, safer spelling.

*Directive arms and loops under B.* Nothing new: a `@if` whose arms leave
one path in a comment and one in data joins to a set with a comment path,
and rule 2 of the combine refuses the next interpolation with the comment
message; a loop whose body opens a comment it does not close is non-neutral
as before (Decision 7); a loop whose body holds a whole `<!-- … -->`,
`<script>…</script>` (without `<!--`) or `<![CDATA[ … ]]>` is neutral because
the paths reconverge and dedupe at the region's exit. The
`diagnostic-ambiguous-after-loop` fixture's `<!--{ y }-->` is reached with
the context equal to `MarkupContext.unknown` — a single path that ignores
`<!--` — so rule 3 fires and its `expected.diagnostics` stays byte-identical
(step 25 proves it).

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
- *(Amendment 4)* **"No `{ expr }` inside a comment, a `<script>` or a
  CDATA section" is an app-developer-visible rule, and this plan's verdict is
  that it is covered by ADR 0002's escaping policy as a *restriction*, not
  a new API — so the pipeline does not stop — with one flag for the
  maintainer.** The argument: ADR 0002 locks "`{ expr }` interpolates with
  HTML escaping always on" and "raw output exists only through `SafeHTML`";
  it does not promise that `{ expr }` is legal in every markup position, and
  three earlier refusals of the same kind (`<div { attrs }>`, `<{ tag }>`,
  the arm/loop ambiguity) were accepted at the plan gate as compiler-library
  errors on the ground that they change which templates are *refused*, never
  what a compiling template renders. This one is the same: no new syntax, no
  type an app developer names, no runtime change. What is different is that
  it is the first refusal that **reshapes a real Prose view** (the theme
  script), so it is recorded in three places an author will meet it — the
  `interpolationInScript` message, the conventions skill, and the Goldens
  README. **Flag:** if the maintainer reads "where `{ expr }` may appear" as
  part of the template language's contract rather than an escaping-policy
  limit, the right record is a one-paragraph addendum to ADR 0002 ("`{ expr }`
  is refused inside comments, `<script>` and CDATA; pass values to scripts
  through `data-` attributes") — a short, separate change that this plan
  recommends filing as a follow-up either way, but does not treat as a
  prerequisite. That reading would stop the pipeline until the addendum
  lands; the planner does not think it is required, for the reasons above.
- *(Amendment 5)* **The flag is resolved: the record lands in this PR, as
  a new one-paragraph ADR — `docs/adr/0005-where-interpolation-is-refused.md`
  — not as an edit to 0002.** Review pass 4 agreed with the reading above
  (covered enough to merge, no `/design-api`: no new syntax, type or
  signature; the remedy uses existing syntax) and asked for the paragraph
  to ship now rather than as a follow-up that drifts, because this is the
  first refusal that reshapes a correct Prose view. The reviewer suggested
  appending it to 0002; `docs/adr/README.md` says records are "never
  edited after acceptance — superseding decisions get new records", and it
  names no addendum form, so the least surprising shape that obeys it is a
  new record whose status line says it *extends* 0002 and does not
  supersede it. The record is transcribed by the implementer, not produced
  by a `/design-api` session: it documents a restriction the compiler
  already enforces, quotes the three `CodegenError` cases that enforce it,
  and adds nothing an app developer names. The verbatim text is in the
  Amendment 5 preamble.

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

~~**Amendment 3 — files the third re-run touches (steps 22–30)**~~
**Amendment 4 — files the fourth re-run touches (steps 22–36).** Amendment
3's list is replaced in full; nothing from it was built.

- `Sources/CumulusTemplates/MarkupContext.swift` — *(amend, substantially)*:
  `Path.Scan` rebuilt per Decision 9 as amended — cases named after their
  tokenizer states, the in-tag states split (`beforeAttributeName`,
  `attributeName`, `afterAttributeName`, `beforeAttributeValue`,
  `attributeValueQuoted`, `attributeValueUnquoted`,
  `afterAttributeValueQuoted`, `selfClosingStartTag`), the comment states
  completed (`commentStart`, `commentStartDash`, `commentEndDash`,
  `commentEnd`, `commentEndBang`), `bogusComment`,
  `markupDeclarationOpen`/`commentOpenDash`/`cdataOpen`, the three
  `cdataSection*` states, `rawText(closer:matched:)` narrowed to
  RCDATA/RAWTEXT/PLAINTEXT with the appropriate-end-tag delimiter,
  `script(closerMatched:commentMatched:)` and `scriptUnmodelled`; `tagName`
  takes any scalar; `State.script` added, `State.comment` widened (doc lists
  everything it covers), `State.rawText`'s doc says `matched ≥ 1` reports
  `elementName`; `Verdict`, `verdict` and the combine rule of Decision 10 as
  amended; the context-level `hasRegionFork` flag; `consume` returns an
  optional forked `Path` and `scan` drives scalars from the outer loop;
  `closeTag()` forks on the ten region elements. The `Scan` doc comment
  carries Decision 9's table (as amended); `State.text`'s doc loses the "a
  `<!DOCTYPE …>` reports this too" sentence; the header's "deliberately
  dumb" paragraph says the scanner is a named subset of WHATWG §13.2.5, that
  region tags fork, and that comments, scripts and CDATA are recognised but
  never judged from inside.
- `Sources/CumulusTemplates/TemplateCodegen.swift` — *(amend)*: `needsQuotes`
  takes the context's `verdict` and switches on `Verdict`; three new throw
  sites; the header's item 2 names the tokenizer, the fork, and the three
  refused regions in one sentence each; the "closure is never computed"
  paragraph is unchanged.
- `Sources/CumulusTemplates/CodegenError.swift` — *(amend)*: the three cases
  of Decision 11 as amended (`interpolationInComment`,
  `interpolationInScript`, `interpolationInTextElement`), their `position`
  and `message`; the type doc sentence. **Not** `interpolationInMarkupDeclaration`.
- `Tests/CumulusTemplatesTests/MarkupContextTests.swift` — *(amend)*: the
  spec-taken `scans` rows, the region rows that now report `.ambiguous`, the
  `verdicts` table, the fork/reconverge tests, the script-poison and
  CDATA-closer rows (Test Strategy).
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — *(amend)*: every
  reproduction class as a refusal (Decision 9's nine rows, the preamble's
  five, the `p4-*` shapes), the positives that must keep compiling, the
  inverted `scriptContentIsNotATag`, the three new cases in
  `attributeErrorsAreDiagnostics`.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-comment/{input.html,expected.diagnostics}`
  — *(new)*: `<!-- { x } --> <a href={ z }>` through the real lexer — the
  preamble's row 1 shape.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-script/{input.html,expected.diagnostics}`
  — *(new)*: Prose's `<script>var mode = '{ theme }';</script>` — the shape
  the port will actually meet.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-text-element/{input.html,expected.diagnostics}`
  — *(new)*: `<noscript><img src={ pixel }></noscript>` — the fork's
  refusal in the one text-element shape a Prose-style page plausibly writes
  (quoted `src="{ pixel }"` compiles; the fixture comment says so).
- `Tests/CumulusTemplatesTests/Goldens/codegen-text-regions/{input.html,expected.tokens,expected.ast,expected.swift}`
  — *(new)*: one positive fixture for everything B keeps legal, so the
  rule's edge is pinned from both sides: `<!--> <a href={ z }>` and
  `<!-- x --!> <b title={ y }>` (comment closers, values quoted),
  `<html data-theme-mode={ mode }>` + a **static** `<script>` reading
  `dataset.themeMode` (the Prose rewrite), `<title>{ title }</title>`,
  `<textarea name="body">{ body }</textarea>`,
  `<style>.a \{ color: { c } \}</style>`, and a trailing `<a href={ z }>`
  after the regions (paths reconverged, value quoted). All props are
  `String`, so `Models.swift` is untouched.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-ambiguous-after-loop/input.html`
  — *(amend, line 1 only — carried forward from Amendment 3, still
  accurate)*: "leaves a comment open, so a second pass moves the markup"
  becomes "ends its comment at once and leaves a tag open, so a second pass
  moves the markup". **`expected.diagnostics` must be byte-identical.**
- `Tests/CumulusTemplatesTests/Goldens/README.md` — *(amend)*: "eleven
  `diagnostic-*`" → fourteen; a row for `codegen-text-regions` and the three
  diagnostic fixtures; the "Attribute quoting" loop paragraph's "a body that
  leaves a comment open" sentence corrected (carried forward); a new
  paragraph "Comments, scripts and CDATA are never interpolated; text
  elements fork the scanner" naming the rule, the `data-` remedy, the ten
  elements and the four new fixtures.
- `Tests/CumulusViewTests/CompiledGoldens/codegen-text-regions.swift` —
  *(new)*: verbatim copy; `expectedMirroredCount` 11 → 12 in
  `Tests/CumulusViewTests/CompiledGoldenTests.swift` *(amend)* with one
  render test: hostile `z`/`y` come out quoted, `mode = "x onmouseover=1"`
  lands inside `data-theme-mode="…"`, and `title`/`body`/`c` with `<` and
  `"` in them are escaped in place.
- `.claude/skills/cumulus-conventions/SKILL.md` — *(amend)*: one bullet:
  `{ expr }` is a compile error inside an HTML comment, inside `<script>`
  (HTML or inline SVG) and inside `<![CDATA[`; pass a value to a script
  through a `data-` attribute (`<html data-theme-mode={ mode }>`, or a
  Stimulus `data-*-value`), exactly as Prose's controllers do; inside
  `<style>`, `<title>`, `<textarea>` it is legal where nothing before it in
  the element looks like a tag or quote.
- `tools/review/html5-oracle/Probes.swift` — *(amended by the planner;
  two after-run edits by the implementer in step 34)*: `isSafe` on
  `verdict`; `refusalKey` gains the three cases.
- `tools/review/html5-oracle/README.md`, `tools/review/html5-oracle/pass-4-baseline/*`
  — *(new, written by the planner; not touched by the implementer except to
  add the after-run summary lines to the README's Baselines section in
  step 35)*.

**Amendment 4 does not touch:** any existing `expected.*` (the
`diagnostic-ambiguous-after-loop` edit is to `input.html`'s comment line and
leaves its expectation byte-identical — step 25 proves it), the four existing
diagnostic messages, the golden harness, `Package.swift`, `.gitignore`,
`Sources/CumulusView/**`, `CompiledGoldens/Models.swift`, the
lexer/parser/token/AST files, `docs/adr/` (see ADR Coverage's flag), CI
configuration (`.github/workflows/ci.yml`, `bin/check`), `oracle.py`,
`pass-3-baseline/*`.

**Not touched:** `Sources/CumulusView/**`, `Sources/CumulusTemplates/{Lexer,Token,Parser,TemplateNode,TemplateAST,DirectiveKeyword}.swift`
(no token or AST change; no `expected.tokens`/`expected.ast` may move), every
existing `expected.*` and every existing `CompiledGoldens/*.swift`,
`Package.swift`, `docs/adr/`, the golden harness (`GoldenHarness/**`), the
two existing diagnostic messages.

**Amendment 5 touches:**

- `docs/adr/0005-where-interpolation-is-refused.md` — **new**, one
  paragraph: the positions where `{ expr }` is refused, why in one
  sentence, the remedy per region, a pointer to #5 / PR #40. Extends 0002;
  0002 itself is not edited (README: "never edited after acceptance").
- `Sources/CumulusTemplates/CodegenError.swift` — the
  `.interpolationInTextElement` `message` string only: lead with quoting,
  replace "keep `<` and quotes out … or move the value to an attribute"
  with a remedy that is true for every shape the case fires on.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-text-element/expected.diagnostics`
  — its one line follows the message. New in this PR; not on `master`.
- `docs/plans/issue-5.md` — this amendment.

**Amendment 5 does not touch:** `MarkupContext.swift`,
`TemplateCodegen.swift` (both nits below are left), any other `message`
string or doc comment in `CodegenError.swift`, any other `expected.*`,
`Goldens/README.md`, the conventions skill, `docs/adr/0002-*.md`,
`docs/adr/README.md`, `tools/review/html5-oracle/**`, anything under
`Sources/CumulusView/`.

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

~~**Amendment 3 — the third re-run starts here.**~~ *(Amendment 3's steps
22–30 were never run and are replaced below in full.)*

**Amendment 4 — the fourth re-run starts here.** Every step ends with
`bin/check` green except 22 and 23, which end with the listed tests
*failing*. The harness step is first and gates everything else.

22. **Reproduce the committed oracle baseline against `e905c0d` before
    touching anything.** The planner already extended and committed the
    harness and its baseline; this step proves the implementer's environment
    reproduces it, so the "after" numbers in step 34 mean something.
    `python3 -m venv .build/oracle-venv && .build/oracle-venv/bin/pip install html5lib==1.1`
    (skip if present). Then exactly:

    ```sh
    cp tools/review/html5-oracle/Probes.swift Tests/CumulusTemplatesTests/ZZOracleProbes.swift
    CUMULUS_ORACLE_OUT=$PWD/.build/oracle swift test --filter ZZOracleProbes
    rm Tests/CumulusTemplatesTests/ZZOracleProbes.swift
    git status --porcelain            # nothing under Tests/
    .build/oracle-venv/bin/python3 tools/review/html5-oracle/oracle.py .build/oracle/repro.jsonl | tail -1
    .build/oracle-venv/bin/python3 tools/review/html5-oracle/oracle.py .build/oracle/fuzz.jsonl  | tail -1
    head -2 .build/oracle/fuzz-report.txt
    grep -c 'UNEXPECTEDLY COMPILED' .build/oracle/realistic-report.txt
    ```

    **Required output, byte-for-byte on the summary lines:**
    `parsed=715 rendered-html-with-injection=331 distinct-templates=31`;
    `parsed=26888 rendered-html-with-injection=97 distinct-templates=66`;
    `total=40000 compiled=8792 lexOrParse=0 … executions=35168 jsonLines=26888`
    and `scanner-oracle hits: 6`; `5`. The repro `HIT` lines must include
    `p4-1-comment-payload-dashes` (x=`--`), `p4-2-comment-payload-dash`
    (x=`-`), `p4-3-comment-payload-bang` (x=`!`), and must **not** include
    `p4-4-script-comment-payload` or `p4-5-cdata-payload-bracket`.
    `diff .build/oracle/repro-oracle.txt tools/review/html5-oracle/pass-4-baseline/repro-oracle.txt`
    (after `tee`-ing the oracle output) is empty. If any number differs,
    stop: either the harness copy is stale or the checkout is not `e905c0d`
    + plan commits. Record the four summary lines in the PR body as the
    "before".
23. **Pin every reproduction as a failing test.** (a) Add the three
    `CodegenError` cases of Decision 11 as amended (position, message,
    conformance rows in `attributeErrorsAreDiagnostics`) so the tests
    compile — nothing throws them yet. (b) In `CodegenAttributeContextTests`
    add the refusals and positives Test Strategy names under Amendment 4.
    (c) In `MarkupContextTests` add the spec-taken `scans` rows and the
    `verdicts` table; `verdict` does not exist yet, so add it as a stub that
    maps `state` naively (plain for text/rawText/quotedValue, quoted for
    attributeValueStart, refuse(.comment) for comment, refuse for the rest,
    ambiguous for `.ambiguous`) — the fork rows, the comment/script/CDATA
    refusals and the mid-closer rows fail, which is the point. `swift build
    --build-tests` passes; `swift test` shows exactly the new refusal tests,
    the fork rows and the inverted `scriptContentIsNotATag` failing, and
    every positive (including the Prose-rewrite shapes) passing.
24. **Rebuild `Path.Scan` per Decision 9 as amended, without the fork.**
    Rename and split the cases; add the comment states, `bogusComment`,
    `markupDeclarationOpen`/`commentOpenDash`/`cdataOpen`, the three
    `cdataSection*` states, the appropriate-end-tag delimiter on `rawText`,
    `script`'s two matchers and `scriptUnmodelled`, `tagName` taking any
    scalar, `State.script`, the widened `State.comment`, the `matched ≥ 1 →
    .elementName` mapping. Put Decision 9's table (as amended) in the `Scan`
    doc comment. Add `Verdict` for real (single-path: rules 1–5 of the
    combine). Run the whole suite, then the mechanical check that has caught
    every regression so far:
    `git status --porcelain -- Tests/CumulusTemplatesTests/Goldens Tests/CumulusViewTests/CompiledGoldens`
    prints **nothing** — *any* line is a false positive in an existing input
    (`html-passthrough`'s `if (a < b && c > d)` inside a static `<script>`
    must stay static; its `<!DOCTYPE html>` and every fixture's leading
    `<!-- props … -->` comment contain no interpolation; `codegen-coalesced-text`'s
    `<title>{ title }</title>` must be plain with `matched == 0`;
    `diagnostic-ambiguous-after-loop` reaches `<!--{ y }-->` with the
    `unknown` context, so its error must still be
    `interpolationInAmbiguousContext` at `3:32`, not the comment case). The
    preamble's rows 1–3, Decision 9's rows 1–4 and 7, 9, the mid-closer
    tests and the comment/script/CDATA refusals now pass; the fork rows
    (Decision 9's 5, 6, 8; `<noscript>`; the `svg-title` rejoin) still fail.
25. **The fork and the full verdict.** `consume` returns the forked path;
    `scan` drives scalars from the outer loop with per-scalar dedupe;
    `closeTag()` forks on the ten region elements and `cdataOpen` on its
    final `[`; `hasRegionFork`; the combine rule's steps 6–7;
    `needsQuotes` switches on `verdict` and throws the three new cases.
    Every step-23 test passes. Repeat the step-24 `git status` check — this
    is the step that moves `codegen-coalesced-text` if ambiguity is decided
    by `State` instead of `verdict`, and moves
    `html-passthrough`/`codegen-literal-escapes`/`escaped-braces` if the
    region path and the data path fail to reconverge at `</script>` or
    `</style>` (a leftover `tagName`, matcher counter or `isClosingTag` on
    one of them: reset every field the moment it stops mattering, as
    Amendment 1's `closeTag()` rule says). Then prove the after-loop fixture
    by hand: `swift test --filter GoldenTests` green and
    `git diff --stat -- Tests/CumulusTemplatesTests/Goldens/diagnostic-ambiguous-after-loop`
    empty.
26. **The four fixtures and the corrected comment.** Write the four
    `input.html` files from Files to Touch. Neither comment line contains a
    brace or an `@`-keyword (trap 1). Regenerate with
    `CUMULUS_UPDATE_GOLDENS=1 swift test`; **delete the `expected.tokens` /
    `expected.ast`** update mode writes for the three `diagnostic-*`
    fixtures (trap 2). Read every new expectation by hand: the comment
    diagnostic at line 3, the column of the `{` after `<!-- `; the script
    diagnostic at the `{` after `'`; the text-element diagnostic at the `{`
    after `src=`; the `codegen-text-regions` `.swift` with `href=\"`,
    `title=\"` and `data-theme-mode=\"` in raw runs, plain `buffer.text(title)`,
    `buffer.text(body)`, `buffer.text(c)`, and the static script emitted
    inside one `buffer.raw`. Edit line 1 of
    `diagnostic-ambiguous-after-loop/input.html` as Files to Touch says, run
    check mode, and prove
    `git diff --stat -- Tests/CumulusTemplatesTests/Goldens/diagnostic-ambiguous-after-loop`
    shows `input.html` only. Then
    `git status --porcelain -- Tests/CumulusTemplatesTests/Goldens` shows
    exactly four `??` directories, that one ` M input.html`, and ` M README.md`
    once step 30 is done — nothing else.
27. **The compiled copy.** Copy `codegen-text-regions/expected.swift` into
    `CompiledGoldens/`, `expectedMirroredCount` → 12, one render test per
    Files to Touch: hostile values, every attribute value quoted, `onxx`/
    `onmouseover` never after a space outside quotes, the comment closers
    and the static script rendered verbatim, `<` in `title`/`body`/`c`
    escaped in place.
28. **Fuzz-scale sanity of neutrality, by hand.** In a scratch test (delete
    it after): `@for i in xs { <!-- { i } --> }` refuses with the comment
    message; `@for i in xs { <!-- static --><li>{ i }</li> }<p>{ y }</p>`,
    `@for s in xs { <script src={ s }></script> }<p>{ y }</p>` and
    `@for i in xs { <svg><![CDATA[ x ]]></svg><li>{ i }</li> }<p>{ y }</p>`
    compile with plain `buffer.text(y)`; `<script><!-- --></script>@for i in xs { <li>{ i }</li> }`
    refuses `{ i }` with the script message (poison, not the loop
    message).
29. **Docs.** `MarkupContext` header and `Scan` table (if not complete from
    step 24); `TemplateCodegen` header; `CodegenError` type doc; conventions
    skill bullet. Nothing in `docs/adr/` (ADR Coverage's flag is the
    maintainer's call, recorded in the PR body).
30. **Goldens README.** Count, four rows, the corrected loop sentence
    (carried forward from Amendment 3), the new paragraph. Repeat the
    step-26 `git status` line; it now shows ` M README.md` too.
31. **Prose-shaped sanity, by hand.** Compile these through the pipeline in
    a scratch test and delete it: the rewritten `application.html.erb` head
    (`<html data-theme-mode={ themeMode }>`, the static theme script,
    `<title>{ title }</title>`, `<meta name="application-name" content="{ siteName }">`);
    a `<form>` with `<textarea name="body">{ post.body }</textarea>` and
    `<select>@for t in tags { <option value={ t.slug } @if t.selected { selected }>{ t.name }</option> }</select>`;
    `<div data-controller="comment-edit" data-comment-edit-comment-id-value={ comment.id }>`;
    an inline SVG icon `<svg><title>x</title><path d="…"/></svg><a href={ path }>`.
    All compile, none quoted where the source was quoted. And the
    *original* Prose head with `var mode = '{ themeMode }'` refuses with the
    script message at the `{`.
32. **Harness after-run edits.** In `tools/review/html5-oracle/Probes.swift`:
    `isSafe` takes `MarkupContext.Verdict` (`.plain`/`.quoted` → true, else
    false) and `execute` records `ctx.verdict` instead of `ctx.state` in
    `Hit`; `refusalKey` gains `.interpolationInComment → "comment"`,
    `.interpolationInScript → "script"`, `.interpolationInTextElement →
    "textElement"`. Nothing else in the file changes.
33. *(reserved — intentionally empty so step numbers in the Test Strategy
    and Risks sections stay stable if a reviewer inserts a step here.)*
34. **Oracle acceptance.** Repeat step 22's commands exactly. Required:
    `rendered-html-with-injection=0 distinct-templates=0` for both
    `repro.jsonl` and `fuzz.jsonl`; `scanner-oracle hits: 0`;
    `grep -c 'UNEXPECTEDLY COMPILED\|^REFUSED:' realistic-report.txt` → `0`;
    every reproduction that Decision 9's table or Decision 12's `p4-*` list
    marks refused shows `REFUSED:` with the named error in
    `repro-report.txt`, and `p4-14`…`p4-16` (comment/script/CDATA plain) are
    among them while `p4-17`…`p4-23` compile. Delete the copied probe file;
    `git status` clean apart from the files in Files to Touch.
35. **Record the after-run.** Append the four after-run summary lines to the
    "Baselines" section of `tools/review/html5-oracle/README.md` under a
    "After Amendment 4 (`<sha>`)" heading. Do not overwrite
    `pass-4-baseline/`.
36. **`/preflight`**, then commit **staging explicit paths** — never
    `git add -A` / `commit -a` — including `tools/review/html5-oracle/**`
    and this plan. The PR body names M0, quotes the step 24/25/26 "no
    existing golden moved" checks, the final
    `git diff master...HEAD --name-only --diff-filter=M -- Tests/CumulusTemplatesTests/Goldens Tests/CumulusViewTests/CompiledGoldens`
    (must list only `Goldens/README.md`,
    `Goldens/diagnostic-ambiguous-after-loop/input.html`,
    `CompiledGoldens/Models.swift` and `CompiledGoldenTests.swift`), the
    oracle before/after, links all three review comments, the Prose port
    note (theme script → `data-theme-mode`), ADR Coverage's flag for the
    maintainer, Decision 12's CI question, and the three standing traps as
    follow-ups to file against #8/#15.

*(Amendment 5 — steps 1–36 are built as `f078d89` and are not redone.)*

37. **The ADR record.** Create
    `docs/adr/0005-where-interpolation-is-refused.md` with exactly the text
    in the Amendment 5 preamble ("The record, verbatim"). Do not edit
    `docs/adr/0002-html-first-compiled-templates.md` or
    `docs/adr/README.md` — the README says accepted records are never
    edited. Do not run `/design-api`; the record introduces no syntax, type
    or signature (ADR Coverage, Amendment 5). Check it against
    `Sources/CumulusTemplates/CodegenError.swift`: every case name it
    quotes must exist and every remedy it names must be one the
    corresponding message already gives (after step 38).
38. **The text-element remedy.** In `CodegenError.swift`, replace the
    `.interpolationInTextElement` `message` string with the wording in the
    Amendment 5 preamble ("The message, verbatim"), keeping the multi-line
    literal shape, the `\` continuations under the repo's 110-column
    `lineLength`, and no trailing period. Then rewrite the single line of
    `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-text-element/expected.diagnostics`
    by hand: same `error: 3:20: ` prefix, then the new message. Prefer the
    hand edit to `GoldenRunner.update`, which would also write
    `expected.tokens`/`expected.ast` into the fixture (Risks, standing
    trap 2); if update mode is used anyway, delete those two files. Change
    no other `message` string, no doc comment, and nothing in
    `Goldens/README.md` or `.claude/skills/cumulus-conventions/SKILL.md` —
    neither repeats the old remedy wording (planner's grep for `move the
    value to an` and `keep < and quotes` hits only the message and its
    fixture).
39. **Prove the blast radius.** `git diff f078d89 --stat` must list only
    `Sources/CumulusTemplates/CodegenError.swift`,
    `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-in-text-element/expected.diagnostics`,
    `docs/adr/0005-where-interpolation-is-refused.md` and
    `docs/plans/issue-5.md`. The step 36 command
    `git diff master...HEAD --name-only --diff-filter=M -- Tests/CumulusTemplatesTests/Goldens Tests/CumulusViewTests/CompiledGoldens`
    must still print exactly its four files. `git diff f078d89 --
    Sources/CumulusTemplates/CodegenError.swift` must show one hunk, inside
    the `.interpolationInTextElement` arm of `message`.
40. **`bin/check`**, then commit **staging the four paths explicitly**.
    The commit body names M0 and says the message and fixture are new in
    this PR. Amend the PR body: ADR Coverage's flag is resolved by 0005
    (link it), the text-element remedy is corrected, and — per review pass
    4's recommendation — mark the PR ready for review. No oracle re-run
    (Test Strategy, Amendment 5).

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

~~**Amendment 3 — `MarkupContextTests` / `CodegenAttributeContextTests` /
golden fixtures**~~ *(never built; replaced in full by the Amendment 4
sections below).*

**Amendment 4 — `MarkupContextTests`** (same suite; every expected value in
a new row is taken from the spec state named in Decision 9 as amended, not
from what the scanner happens to do):

- `scans` rows, spec-taken, unchanged from Amendment 3's list except the
  `State` name: `("<a =", .tag)`, `("<a x =", .attributeValueStart)`,
  `("<a/=", .tag)`, `("<a x/=", .tag)`, `("<a x=\"y\"=", .tag)`,
  `("<a x=\"y\"z=", .attributeValueStart)`, `("<a=", .elementName)`,
  `("<a\"x=", .elementName)`, `("<!", .comment)`, `("<!-", .comment)`,
  `("<![CDATA", .comment)`, `("<!x", .comment)`, `("<!>", .text)`,
  `("<!->", .text)`, `("<!DOCTYPE html PUBLIC \"a>", .text)`,
  `("<!-->", .text)`, `("<!--->", .text)`, `("<!-- x --!>", .text)`,
  `("<!-- x --!", .comment)`, `("<!-- x --", .comment)`,
  `("<!-- x ---", .comment)`, `("<!-- <!-->", .text)`, `("<?x", .comment)`,
  `("<?x>", .text)`, `("</ x", .comment)`, `("</<script>", .text)`,
  `("</1<!-- >", .text)`, `("</>", .text)`, `("<<a", .elementName)`,
  `("<1", .text)`.
- `scans` rows for the Amendment 4 states: `("<script>", .ambiguous)` (script
  path `.script`, data path `.text`); `("<script>x</script>", .text)`;
  `("<script>x</scripts>", .ambiguous)`; `("<script><!--", .ambiguous)`;
  `("<script><!-- x --></script>", .ambiguous)` (the poisoned path never
  rejoins); `("<script><!-x</script>", .text)` (`<!-` + non-dash is not an
  escape start); `("<title>x</tit", .ambiguous)` (rawText path
  `.elementName`, data path `.elementName` — equal `State`s but unequal
  paths; add a `verdicts` row for it below); `("<svg><![CDATA[ x ]]>", .text)`
  (both paths back in data); `("<svg><![CDATA[ x ]]]>", .text)`;
  `("<svg><![CDATA[ x ]]", .ambiguous)`.
- `scans` rows that **move** because a region now forks (Decision 10):
  `("<script>if (a<b) x=", .rawText(closer: "</script"))` → `.ambiguous`,
  `("<textarea>a < b", .text)` → `.ambiguous`. Rows that reconverge stay:
  `("<script>x</SCRIPT>", .text)`, `("<script>x</script><a href=", .attributeValueStart)`,
  `("<style>.a{color:red}</style>", .text)`, `("<!-- <a href=", .comment)`,
  and the incremental `("<script></scr", "ipt>", .text)`.
- New `verdicts` table, `@Test(arguments:)` over `(text, MarkupContext.Verdict)`:
  `("<title>", .plain)`, `("<textarea><a x=\"", .plain)`,
  `("<style>.a ", .plain)`, `("<noscript><img src=\"", .plain)`,
  `("<!-->", .plain)`, `("<a href=", .quoted)`,
  `("<script>x</script ><a href=", .quoted)`,
  `("<script>x</script/><a href=", .quoted)`,
  `("<svg><![CDATA[ x ]]><b href=", .quoted)`,
  `("<svg><![CDATA[ x ]]]><b href=", .quoted)`,
  `("<svg><title>x</title></svg><a href=", .quoted)`;
  refusals: `("<script>", .refuse(.script))`, `("<script>var m = '", .refuse(.script))`,
  `("<svg><script><b href=", .refuse(.script))`,
  `("<script>x</scripts><a href=", .refuse(.script))`,
  `("<script><!-- x --></script><a href=", .refuse(.script))`,
  `("<script><!--<script></script><a x=\"</script><b href=", .refuse(.script))`,
  `("<!-- ", .refuse(.comment))`, `("<!-- x --", .refuse(.comment))`,
  `("<!", .refuse(.comment))`, `("<!-", .refuse(.comment))`,
  `("<![CDATA", .refuse(.comment))`, `("<!DOCTYPE ", .refuse(.comment))`,
  `("<?x ", .refuse(.comment))`, `("<svg><![CDATA[ ", .refuse(.comment))`,
  `("<svg><![CDATA[ > <!-- ]]> <b href=", .refuse(.comment))` (rule 2 beats
  the CDATA path's `quoted`),
  `("<title>x<", .refuse(.elementName))`, `("<title>x</tit", .refuse(.elementName))`,
  `("<title>x</title", .refuse(.elementName))`, `("<style>x</sty", .refuse(.elementName))`,
  `("<a ", .refuse(.tag))`, `("<", .refuse(.elementName))`;
  fork disagreements: `("<script>if (a<b) x=", .refuse(.script))` (rule 1,
  **not** `.ambiguous(.textElement)`), `("<style>a<b x=", .ambiguous(.textElement))`,
  `("<textarea><a x=\" </textarea><b href=", .ambiguous(.textElement))`,
  `("<noscript><img src=", .ambiguous(.textElement))`,
  `("<plaintext><a href=", .ambiguous(.textElement))`.
- `regionPathsReconvergeAtTheEndTag`: after `"<script>if (a<b) x=\"y\"</script>"`
  the context `== MarkupContext()`; the same for `<title>`, `<textarea>`,
  `<style>` and `<svg><![CDATA[ a > b ]]>`. `scriptWithCommentNeverRejoins`:
  after `"<script><!-- x --></script><p>"` the context `!= MarkupContext()`
  and `verdict == .refuse(.script)`. `unknownUnionStaysAmbiguous` is
  unchanged and the poison verdict is `.ambiguous(.arms)`.
- `cdataCloserIsNotTheRestartMatcher`: `"<svg><![CDATA[ x ]]]><b href="` →
  `.quoted` (an implementer who reuses the `</script` matcher for `]]>` gets
  `.refuse(.comment)` on the CDATA path and fails this row).

**Amendment 4 — `CodegenAttributeContextTests`** (hand-built AST,
`Self.position`; in-tag loop bodies use the `"<b "` prefix with the space —
trap 3):

- Refused with `interpolationInComment`: `commentPrefixIsRefused` over
  `"<!"`, `"<!-"`, `"<![CDA"`; `interpolationInsideACommentIsRefused` over
  `"<!-- "`, `"<!-- x -"`, `"<!-- x --"`, `"<?"`, `"</ "`, `"<!DOCTYPE "`,
  `"<svg><![CDATA[ "` (parameterised; each followed by `.interpolation("x")`
  and a closing literal); `cdataInForeignContentIsNotAssumed` (row 8).
- Refused with `interpolationInScript`: `interpolationInsideScriptIsRefused`
  over `"<script>"`, `"<script>var m = '"`, `"<svg><script><b href="`,
  `"<script>x</scripts><a href="` (row 9, first shape),
  `"<script><!--<script></script><a x=\"</script><b href="` (row 7);
  `scriptCommentPoisonsThePage`
  (`[.text("<script><!-- x --></script><a href="), .interpolation("z"), .text(">")]`);
  `proseThemeScriptIsRefused`
  (`[.text("<script>var mode = '"), .interpolation("theme"), .text("';</script>")]`);
  and the inverted `scriptContentIsNotATag` — renamed
  `interpolationInsideScriptWithMarkupIsRefused`, same node list, now
  `#expect(throws: CodegenError.interpolationInScript(position: Self.position))`.
- Refused with `interpolationAsElementName`: `endTagPrefixInsideATextElementIsRefused`
  over `"<title>x<"`, `"<title>x</tit"`, `"<style>x</sty"`, `"<title>x</title"`
  (each followed by `.interpolation("x")`, `.text(">")`).
- Refused with `interpolationInsideTag`: `equalsWithoutAnAttributeNameIsRefused`
  over `"<a ="`, `"<a/="`, `"<a x=\"y\"="`; with `interpolationAsElementName`:
  `"<a="` (add to `elementNameInterpolationIsRefused`'s arguments).
- Refused with `interpolationInTextElement`:
  `rcdataThatOpensAQuoteIsNotAssumed` (`<textarea><a x=" </textarea><b href={ z }> ">`),
  `rawTextInsideForeignContentIsNotAssumed` (`<svg><style><b href={ z }></style></svg>`),
  `noscriptUnquotedSourceIsRefused` (`<noscript><img src={ x }></noscript>`).
- Positives (compile, and the assertion says what the emitted Swift
  contains): `commentClosersEndTheComment` (`<!-->`, `<!--->`, `--!>` each
  followed by `<a href={ z }>` → `href=\"` in the raw run);
  `abruptCommentDoesNotLureAQuote`
  (`[.text("<!--> <a x=\"--> <b href="), .interpolation("z"), .text(">\">")]`
  → plain `buffer.text(z)`, no inserted `\"` — the `p4-10` lure);
  `bogusCommentEndsAtTheNextGreaterThan` (Decision 9's row 4 → quoted);
  `textElementContentWithoutMarkupIsPlain` (`<title>{ x }</title>`,
  `<textarea>{ x }</textarea>`, `<style>.a \{ color: { x } \}</style>`,
  `<noscript><img src="{ x }"></noscript>` → plain `buffer.text(x)`, no `\"`);
  `staticScriptWithMarkupRejoins`
  (`[.text("<script>if (a<b) \\{ x = 1 \\}</script><a href="), .interpolation("z"), .text(">")]`
  → quoted — note the escaped braces are literal text by the time the AST is
  hand-built, so spell them `{ x = 1 }` inside the `.text`);
  `dataAttributeOnScriptTagIsQuoted`
  (`[.text("<script src=\"/a.js\" data-comment-edit-comment-id-value="), .interpolation("id"), .text("></script><a href="), .interpolation("z"), .text(">")]`
  → both quoted); `loopOverWholeScriptElementsIsNeutral`
  (`@for s in xs { <script src={ s }></script> }` then `{ y }` → plain);
  `loopOverWholeCommentsIsNeutral`
  (`@for i in xs { <!-- static --><li>{ i }</li> }` then `{ y }` → plain);
  `svgTitleRejoinsBeforeTheNextTag` (`<svg><title>x</title></svg><a href={ z }>` → quoted);
  `cdataTripleBracketCloses` (`<svg><![CDATA[ x ]]]></svg><a href={ z }>` → quoted).
- `attributeErrorsAreDiagnostics` gains all three new cases.

**Amendment 4 — golden fixtures:** `diagnostic-interpolation-in-comment`,
`diagnostic-interpolation-in-script`, `diagnostic-interpolation-in-text-element`
(diagnostics only — same convention and same reasons as Amendment 2's two),
`codegen-text-regions` (tokens, ast, swift, plus the compiled copy and
render test). The `diagnostic-ambiguous-after-loop` fixture's expectation is
untouched; only its input comment changes. Every reproduction is pinned both
as a hand-built unit test (the case) and, where a fixture exists, through
the real lexer (the message and the position), as the corpus convention
requires.

**What changes in existing tests, and why it is not a regression:**
`scriptContentIsNotATag` inverts because under Option B *no* interpolation
is legal inside `<script>` — not, as Amendment 3 argued, because of the `<`
before it (that reason still holds for inline SVG, but the refusal no longer
depends on it). The two `scans` rows that move to `.ambiguous` do so because
the region now has two tokenizer futures and `state` reports honestly that
they differ; the `verdicts` table pins what codegen actually does there. The
`("<!-- <a href=", .comment)` row keeps its `State` and gains a `verdicts`
row saying that state now refuses. The `("</a", …)` row and every other
Amendment 2 expectation are unchanged. **No existing `expected.*`, compiled
copy, or diagnostic message changes** — the step 24/25/26 checks are the
proof, and step 26 proves the one edited input's expectation is
byte-identical. The planner's grep over `Goldens/*/input.html` and
`GoldenHarnessFixtures/*/input.html` found no fixture that interpolates
inside a comment or a `<script>` (`html-passthrough`'s script is static;
`codegen-literal-escapes`'s script is static; every leading
`<!-- props … -->` is static; `diagnostic-ambiguous-after-loop`'s
`<!--{ y }-->` is reached in the `unknown` context and keeps its error), so
**no existing golden moves under B**.

**Acceptance beyond the suite:** Decision 12's oracle run in step 34,
against the baseline the implementer reproduced in step 22. It is not a
Swift test and never will be under this plan; it is the reviewer's tool,
made reproducible.

**Amendment 5 adds no test and moves exactly one expectation.** The
reworded `interpolationInTextElement` message is pinned by the existing
`diagnostic-interpolation-in-text-element/expected.diagnostics`, whose one
line is rewritten by hand in step 38 and then proved by the golden suite in
check mode (`bin/check`). That fixture and that message are **new in this
PR** — `git show master:Sources/CumulusTemplates/CodegenError.swift | grep
-c interpolationInTextElement` prints `0` — so the rewrite is not a
regression of anything on `master`. `CodegenTests.attributeErrorsAreDiagnostics`
already covers the new string's two invariants (non-empty, no trailing
period) with no change. The three unit refusals in
`CodegenAttributeContextTests` (`rcdataThatOpensAQuoteIsNotAssumed`,
`rawTextInsideForeignContentIsNotAssumed`,
`noscriptUnquotedSourceIsRefused`) match on the case, not the text, and are
untouched. The ADR record is prose; the gate's lint step does not read
`docs/`. Every *other* message and every other `expected.*` stays
byte-identical, proved in step 39 by
`git diff master...HEAD --name-only --diff-filter=M -- Tests/CumulusTemplatesTests/Goldens Tests/CumulusViewTests/CompiledGoldens`
(same four-file answer as step 36 — the text-element fixture is `A`, not
`M`, against `master`) and by `git diff f078d89 --stat` listing only
`CodegenError.swift`, the one `expected.diagnostics`, the new ADR file and
this plan.

**The html5lib oracle is not re-run.** `tools/review/html5-oracle/Probes.swift`
classifies refusals by `CodegenError` case (`case .interpolationInTextElement:
return "textElement"`), never by message text, and no scanner, verdict or
emitter line changes; a re-run would reproduce step 34's numbers by
construction.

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
- ~~*(Amendment 3)* **No refusal inside bogus comments** (`<?{ x }>`,
  `</ { x }>`).~~ *(Reversed by Amendment 4: bogus comments and DOCTYPE
  internals are refused with the comment message, for one rule an author
  can learn. See Decision 11's ledger.)*
- *(Amendment 3, kept)* **No JS/CSS-context escaping inside text elements**
  — the original Non-Goal stands for `<style>`, `<title>`, `<textarea>`.
  *(Amendment 4)* For `<script>` the question no longer arises: nothing is
  interpolated there.
- *(Amendment 4)* **No modelling of the script-data escaped or
  double-escaped states (§13.2.5.19–31), no CDATA `]`-counting against a
  payload, no comment sub-state recovery against a payload.** That is the
  maintainer's decision. An implementer who finds themselves writing
  "if the payload ends with `-`…" has left the plan. The scanner reasons
  about literal text only; the payload's alphabet appears in exactly one
  place, Decision 13's ledger, and only to justify refusals.
- *(Amendment 4)* **No Option A closure rule**, and no lookahead over the
  literal text after an interpolation to decide whether a comment's `>` is
  coming. Decision 13 says why.
- *(Amendment 4)* **No exception for "obviously safe" script
  interpolations** — not `JSON`-typed props, not a `SafeJS` type, not
  string-literal detection (`'{ x }'`). Prose has one such line and its
  rewrite is one attribute; anything cleverer is an M1+ gap issue with its
  own ADR, if a port ever needs it.
- *(Amendment 4)* **No refusal of `<style>`, `<title>`, `<textarea>` content
  for uniformity with `<script>`.** Decision 13 argues each; a refusal there
  would move `codegen-coalesced-text` and refuse Prose's `<title>`.
- *(Amendment 4)* **No poison from a comment or CDATA section.** Their exits
  are exact on literal text; only `<script>` after `<!--` poisons.
- *(Amendment 4)* **No fixture that pins the Prose theme script as it is
  written in ERB.** The port note is in the preamble and the PR body; the
  fixture pins the *refusal* (`diagnostic-interpolation-in-script`) and the
  *rewrite* (`codegen-text-regions`), which is what the port needs.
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
- *(Amendment 4)* **No fix for the three standing traps, a fifth time.**
  (1) An `@`-keyword or a brace inside a fixture's leading HTML comment is
  lexed as a directive or interpolation. (2) `GoldenRunner.update` writes
  `expected.tokens`/`expected.ast` into `diagnostic-*` fixtures; delete by
  hand. (3) A hand-built loop test whose body sits inside a tag must spell
  the prefix `"<b "` with the trailing space, or `tagName` grows per
  iteration and the loop is non-neutral for the wrong reason. All three are
  named in the PR body as follow-ups to file against #8/#15; none is touched
  here.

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
- *(Amendment 3, amended)* **Reconvergence depends on field hygiene, again.**
  A region path leaving at `</script>`/`</style>`/`</title>` must have both
  matcher counters, `tagName` and `isClosingTag` back at their defaults, or
  it will not equal the data path that read the end tag as an end tag, every
  loop with a script inside becomes non-neutral, and `html-passthrough` /
  `codegen-literal-escapes` / `escaped-braces` move. Step 25's `git status`
  check and `regionPathsReconvergeAtTheEndTag` are the guards. *(Amendment
  4)* The one path that must **not** reconverge is `scriptUnmodelled`;
  `scriptWithCommentNeverRejoins` pins that it does not.
- *(Amendment 3, rewritten by Amendment 4)* **The `scriptContentIsNotATag`
  inversion is a behaviour change an author can hit — and so is the whole
  script refusal.** `<script>var mode = '{ theme }';</script>` compiled
  under every earlier commit, is the literal shape of Prose's layout, and is
  refused now with a message that names the alternative. The maintainer's
  standing rule is that a refusal is never a security regression; the port
  cost is one attribute. It is recorded here and in the preamble so the
  reviewer does not read it as an accident, and so the port's `/port` run
  knows to expect it.
- *(Amendment 3, amended)* **Message length.** `interpolationInScript`'s
  and `interpolationInTextElement`'s messages are each two clauses longer
  than the house style has needed so far. #8 owns formatting; keep them one
  sentence with no trailing period and let #8 wrap them. Do not shorten the
  script message by dropping the `data-` example or the `<!--` clause — the
  first is the remedy, the second is the only thing that tells an author
  why an interpolation *after* a script was refused.
- *(Amendment 3, amended)* **The oracle is only as good as its fragments and
  its payload.** Pass 3's fuzz missed rows 5–9 because its fragment list had
  no `<svg>`, `<textarea>`, `<title>` or `<![CDATA[`, and missed the
  preamble's rows 1–3 because its one payload had no `-`, `!` or `]`.
  Decision 12's harness adds both; a future reviewer adding a scanner state
  must add the fragments *and the payload characters* that reach it, and the
  README says so.
- *(Amendment 4)* **A `<!--` inside `<style>` is a false refusal with a
  confusing message.** `<style>/* <!-- */ .a \{ color: { c } \}</style>` puts
  the data path in a comment; rule 2 refuses `{ c }` with the comment
  message though the author is inside CSS. html5lib confirms RAWTEXT ignores
  the `<!--`, so this is the safe direction on the wrong browser reading,
  and it is rare (a CSS comment containing `<!--`). Not fixed; recorded so
  the reviewer does not read it as a hole.
- *(Amendment 4)* **The combine rule's order is now load-bearing for
  messages, not only for safety.** Swapping rules 1 and 2 would report
  `<script><!-- </script> <a href={ z }>` as "inside a comment" (the data
  path is in one) instead of "after a script containing `<!--`". The
  `verdicts` rows pin the order; keep the switch in the order Decision 10
  lists.
- *(Amendment 4)* **Two matchers share the `<` inside `<script>`.** `</scr`
  and `<!-` both begin with `<`; on `<` both counters start, on `/` one
  continues and the other resets, on `!` the reverse. A single "restart on
  mismatch" counter cannot track both. The spec's own states (.15 script
  data less-than sign → `/` or `!`) are the simplest correct shape; the
  `("<script><!-x</script>", .text)` and `("<script></scr", "ipt>", .text)`
  rows pin the two branches.
- *(Amendment 4)* **`matched ≥ 1` refusal reaches ordinary text.** A
  literal `<` inside `<textarea>` or `<title>` followed by an interpolation
  — `<title>a <{ x }</title>` — is refused as an element name, while
  `<title>a < { x }</title>` (space after `<`) is plain. That mirrors the
  existing `x<y` window in element text (Decision 8) and needs the same
  `&lt;`. Documented in `State.rawText`'s doc; not fixed.
- *(Amendment 4)* **The ADR question is open** (ADR Coverage). If the
  maintainer rules that the refusal needs an ADR 0002 addendum, the build
  waits on a one-paragraph record; nothing in the code changes.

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

**After Amendment 4: still high, for a different reason, and smaller than
Amendment 3 would have been.** What is removed: the three-mode script
sub-model, the "all plain → plain" soundness argument, and every place the
scanner reasoned about what a payload might contain. What replaces it is
smaller and dumber — a refusal per region, three CDATA states, two literal
matchers inside `<script>`, one poison — and the correctness argument is a
one-line test per permitted state (Decision 13's ledger) that a reviewer can
check without the spec open. The scanner is still a ~25-case tokenizer
subset with a fork and a verdict, its blast radius is still the XSS boundary,
and the acceptance bar is still an external parser; that keeps it `high`.
The reason a *fifth* amendment is unlikely is not that the grammar is now
complete — it is that the grammar no longer has to be: every region whose
grammar could interact with a payload is refused, the harness now carries the
payload alphabet that would expose such an interaction, and the baseline
proves the harness sees it. Build routes to the `high` lane; review stays at
the rigor it has had.

**After Amendment 5: unchanged (high for the PR as a whole); the amendment
itself is low.** One new one-paragraph ADR record, one diagnostic string,
one `expected.diagnostics` line. Nothing in the scanner, the verdict, the
emitter or the runtime moves, so the html5lib oracle is not re-run.
