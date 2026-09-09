# Issue #5: Escaping policy in codegen: SafeHTML is the only raw path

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
state machine, `MarkupContext`, is fed every text run in source order
(through directive bodies and `@else` arms alike, since a tag can straddle an
`@if`) and reports the state at the point of each `{ expr }`:

| State | Entered by | An interpolation here is… |
|---|---|---|
| `text` | start; `>` that closes a tag; `-->` | plain `buffer.text(expr)` (unchanged) |
| `comment` | `<!--` | plain (unchanged) |
| `rawText(closer)` | the `>` closing `<script` or `<style` (ASCII case-insensitive), until `</script`/`</style` | plain (unchanged — same as ERB; see Risks) |
| `tag` | `<` followed by an ASCII letter or `/` + letter, in `text` | **error** `CodegenError.interpolationInsideTag` (Decision 3) |
| `attributeValueStart` | `=` in `tag`; survives whitespace | **auto-quoted** (Decision 1) |
| `unquotedValue` | a non-quote, non-whitespace character in `attributeValueStart`; back to `tag` on whitespace or `>` | **error** `interpolationInsideTag` — a partial unquoted value (`href=/t/{ slug }`) cannot be quoted correctly |
| `quotedValue(quote)` | `"` or `'` in `attributeValueStart`; back to `tag` on the matching quote | plain (unchanged) |

The scanner is deliberately dumb: it does not know element names beyond
`script`/`style`, does not validate HTML, and never buffers across text runs
(a `</script` split by an interpolation is not a case worth handling). A
literal `<` in element text followed by a letter (`x<y`) will put it in `tag`
state until the next `>`; HTML itself requires `&lt;` there, so that is
documented, not fixed. Component tags never reach this scanner: the lexer
turns `<Card …>` into tokens, not text, and #7 emits them as Swift calls.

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

### Interpretations flagged

- "A golden test proves a `String` containing `<script>` is escaped, and the
  same content wrapped in `SafeHTML` is not" is read as: the `expected.swift`
  golden pins that codegen emits *the same* `buffer.text(…)` for both props
  (it cannot tell them apart and does not try), and the compiled copy's
  render test pins the two different outputs. There is no `expected.html`
  until #10.
- "Correct in both text and attribute-value contexts" is read as covering the
  unquoted shape the issue's DX block shows, not only the quoted ERB shape
  that already works. Decision 1.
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
as unsafe as it looks.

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
- The two diagnostics are compiler-library errors, like every `LexError`,
  `ParseError` and `CodegenError` case before them; no ADR names stage-level
  compiler types.
- `MarkupContext` is `internal` to `CumulusTemplates`. No new public API.

## Files to Touch

- `Sources/CumulusTemplates/MarkupContext.swift` — **new**; the internal
  state machine of Decision 2: `struct MarkupContext { private(set) var
  state: State; mutating func scan(_ text: String) }`, stdlib only (no
  Foundation — `CumulusTemplates` imports nothing).
- `Sources/CumulusTemplates/TemplateCodegen.swift` — thread a `MarkupContext`
  through `emit(_ nodes:…)`, `emit(keyword:…)` and `emit(_ branch:…)` as
  `inout`; feed every text run (and the inserted quotes) to it; branch on its
  state at `.interpolation` per Decisions 1, 3, 4; amend the doc comment that
  says codegen rewrites only literal encoding.
- `Sources/CumulusTemplates/CodegenError.swift` — add
  `interpolationInsideTag(position:)` and
  `partialUnquotedAttributeValue(position:)` with `position` and `message`
  per Decision 3.
- `Tests/CumulusTemplatesTests/MarkupContextTests.swift` — **new**; unit
  tests for the state machine (Test Strategy).
- `Tests/CumulusTemplatesTests/CodegenTests.swift` — add a
  `@Suite("Codegen attribute context")` with hand-built ASTs (Test Strategy).
- `Tests/CumulusTemplatesTests/Goldens/codegen-escaping-by-type/{input.html,expected.tokens,expected.ast,expected.swift}`
  — **new** fixture: a `String` prop, a `SafeHTML` prop and an optional prop
  interpolated in element text; pins that all three emit `buffer.text`.
- `Tests/CumulusTemplatesTests/Goldens/codegen-attribute-interpolation/{input.html,expected.tokens,expected.ast,expected.swift}`
  — **new** fixture: an unquoted attribute value (quotes inserted), a
  double-quoted and a single-quoted attribute value (untouched), and an
  attribute value inside an `@if` (the quote closes inside the block).
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-interpolation-inside-tag/{input.html,expected.diagnostics}`
  — **new**: `<div { attrs }>`.
- `Tests/CumulusTemplatesTests/Goldens/diagnostic-partial-unquoted-attribute/{input.html,expected.diagnostics}`
  — **new**: `<a href={ base }/posts>`.
- `Tests/CumulusTemplatesTests/Goldens/README.md` — two rows in the codegen
  table, two in the diagnostics sentence, and one paragraph on attribute
  quoting.
- `Tests/CumulusViewTests/CompiledGoldens/codegen-escaping-by-type.swift`,
  `Tests/CumulusViewTests/CompiledGoldens/codegen-attribute-interpolation.swift`
  — **new**; verbatim copies of the two `expected.swift` files.
- `Tests/CumulusViewTests/CompiledGoldens/Models.swift` — `import CumulusView`;
  `Post` gains `var body: SafeHTML = SafeHTML(trusted: "")` and
  `var subtitle: String? = nil` (defaults, so existing copies still compile);
  new `struct Tag: Sendable { var name: String; var path: String; var slug: String; var isNew: Bool = false }`
  and a free function or static `tagPath(_:)` only if the fixture uses one
  (prefer `tag.path` and do not add a helper).
- `Tests/CumulusViewTests/CompiledGoldenTests.swift` —
  `expectedMirroredCount` 8 → 10; render tests for both new copies (Test
  Strategy).
- `.claude/skills/cumulus-conventions/SKILL.md` — one rule under the template
  rules: `name={ expr }` on an ordinary tag is quoted for you; `name="…{ expr }…"`
  is the spelling for anything longer than one expression; an interpolation
  anywhere else inside a tag is a compile error — use `@if` for conditional
  attributes.

**Not touched:** `Sources/CumulusView/**` (the runtime is #14's and is
complete for this issue — do not reopen it), `Sources/CumulusTemplates/{Lexer,Token,Parser,TemplateNode,TemplateAST}.swift`
(no token or AST change; no `expected.tokens`/`expected.ast` may move),
every existing `expected.swift` (no existing fixture interpolates inside a
plain tag — verified by grep while planning — so none may change),
`Package.swift`, `docs/adr/`, the golden harness (`GoldenHarness/**`).

## Order of Operations

Each step ends with `bin/check` (or `swift format lint --strict --recursive
Sources Tests Plugins && swift build --build-tests && swift test`) green.

1. **The by-type golden first, before any codegen change.** Add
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
2. **`MarkupContext`.** Land the state machine and `MarkupContextTests`.
   Pure function of text; no codegen change yet, nothing else moves.
3. **`CodegenError` cases.** Add the two cases, their messages, and a row
   each in `CodegenTests`' diagnostics-conformance test. Nothing throws them
   yet.
4. **Wire the scanner into codegen.** Thread the context through the walk,
   feed text runs, branch at `.interpolation`. Run the full golden suite
   *before* adding any new fixture: `git status` must show **no** modified
   file under `Goldens/` — if any `expected.swift` changed, the scanner has a
   false positive in an existing input (most likely `html-passthrough`'s
   `<script>` or `codegen-literal-escapes`) and the change is wrong. Land the
   hand-built-AST unit tests for the auto-quote emission and both errors.
5. **The attribute golden.** Add `Goldens/codegen-attribute-interpolation/input.html`:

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
6. **The two diagnostic fixtures.** Regenerate. Update mode will also write
   `expected.tokens` and `expected.ast` for them (the lexer and parser
   succeed before codegen throws); **delete those two files** so the fixtures
   match the corpus rule "a fixture either compiles cleanly or has
   `expected.diagnostics`". Check mode is unaffected either way. Read both
   messages and both positions (the `{` on line 3 in each).
7. **Docs.** Goldens README, `TemplateCodegen` doc comment, conventions
   skill.
8. **`/preflight`**, then the PR names M0 and quotes the "no existing golden
   moved" check from step 4.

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
  `rawText`; `"<SCRIPT>"` → `rawText`; `"<script>x</script><a href="` →
  `attributeValueStart`; `"<style>.a\\{color:red\\}</style>"` → `text`;
  `"<p data-x='<a href='"` → `tag` (a `<` inside a quoted value is not a
  tag); `"<textarea>a < b"` → `text`.
- `scanIsIncremental`: feeding `"<a hr"` then `"ef="` equals feeding
  `"<a href="` — the scanner must not depend on run boundaries.

**`Tests/CumulusTemplatesTests/CodegenTests.swift` —
`@Suite("Codegen attribute context")`**, hand-built `TemplateNode` arrays
(the `CodegenDirectiveTests` idiom):

- `unquotedAttributeIsQuoted`: `[.text("<a href="), .interpolation("x"),
  .text(">")]` emits `buffer.raw("<a href=\"")`, the pragma pair around
  `buffer.text(x)`, then `buffer.raw("\">")`; `appendCount == 2`.
- `whitespaceAfterEqualsIsKept`: `.text("<a href= ")` → `raw("<a href= \"")`.
- `closingQuoteFlushesAloneAtBlockEnd`: `if` directive whose children are
  `[.text(" href="), .interpolation("y")]` emits `buffer.raw("\"")` as the
  last statement inside the block.
- `quotedAttributeIsUntouched`: `[.text("<a href=\""), .interpolation("x"),
  .text("\">")]` emits exactly two `raw`s with no inserted quote — byte-equal
  to what #4 emits today.
- `textInterpolationIsUntouched`: the `interpolation` golden's shape,
  asserted again here so a regression in the scanner's `text` state fails
  in a unit test, not only in the corpus.
- `interpolationInAttributeNamePositionIsRejected`: `[.text("<div "),
  .interpolation("attrs")]` throws `CodegenError.interpolationInsideTag` at
  the interpolation's position.
- `interpolationInPartialUnquotedValueIsRejected`: `[.text("<a href=/t/"),
  .interpolation("slug")]` throws `interpolationInsideTag`.
- `unquotedValueFollowedByTextIsRejected`: `[.text("<a href="),
  .interpolation("base"), .text("/posts>")]` throws
  `partialUnquotedAttributeValue` at the interpolation's position.
- `unquotedValueFollowedByInterpolationIsRejected`: `[.text("<a href="),
  .interpolation("a"), .interpolation("b")]` throws (second one hits `tag`
  state → `interpolationInsideTag`).
- `unquotedValueMayEndTheBlock`: `[.text("<a href="), .interpolation("x")]`
  with no following node does **not** throw.
- `selfClosingTailIsAccepted`: following text `"/>"` and `" />"` both
  accepted.
- `scriptContentIsNotATag`: `[.text("<script>if (a<b) f("),
  .interpolation("n"), .text(");</script>")]` emits plain `buffer.text(n)`
  with no error and no quotes.
- Extend `errorsAreDiagnostics` with both new cases (message non-empty,
  position round-trips).

**Golden fixtures (`GoldenTests`)** — the four new directories above, run by
the existing parameterised test. `codegen-escaping-by-type` and
`codegen-attribute-interpolation` pin `tokens`, `ast`, `swift`; the two
`diagnostic-*` pin `diagnostics` only.

**`Tests/CumulusViewTests/CompiledGoldenTests.swift`**

- Parity: discovery picks up both new copies; `expectedMirroredCount == 10`.
- `@Suite("Compiled goldens render")` additions:
  - `stringAndSafeHTMLDiverge`: `CodegenEscapingByType(post: Post(title:
    "<script>alert('x')</script>", body: SafeHTML(trusted:
    "<script>alert('x')</script>")))` renders
    `<h1>&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt;</h1>` and
    `<div class="body"><script>alert('x')</script></div>` — the issue's fifth
    criterion as one assertion pair.
  - `nilOptionalRendersNothing`: `subtitle: nil` → `<p></p>` and no
    `Optional` substring.
  - `unquotedAttributeIsQuotedAndEscaped`: the hostile `Tag` from step 5;
    assert the full `<a href="/t/x y" class="tag &lt;s&gt;" title='a&quot;b&#39; onmouseover=alert(1)'>…</a>`
    line and `!html.contains(" onmouseover")` (the only occurrence is inside
    quotes, preceded by `'` not a space — write the assertion against the
    exact line rather than a substring guess, and adjust the hostile value
    if it makes the exact line unreadable).
  - `conditionalAttributeClosesItsQuoteInsideTheBlock`: `isNew: true` →
    `data-new="&lt;s&gt;" />`; `isNew: false` → `value="…" />` with no
    dangling quote.

**What changes in existing tests, and why it is not a regression:** no
existing assertion, golden, or compiled copy changes. Step 4's `git status`
check is the proof; `expectedMirroredCount` changes only because two copies
are added. If any existing `expected.*` moves, stop — the scanner has a false
positive.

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
  hand (step 6) and mention the quirk in the PR body as a #8/#15 nicety.
- **No edits to existing fixture inputs** and no refresh of any existing
  `expected.swift`. Add fixtures; never bend the corpus to a new rule.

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
  is blessed, or the golden pins the wrong policy.
- **`#sourceLocation` bookkeeping around the inserted quote.** The seeded
  `"` merges into the next `raw`, which sits under no pragma; the
  interpolation keeps its own pair. No line moves, but the implementer should
  eyeball the `if`-body case in the golden where the lone `buffer.raw("\"")`
  precedes the block's closing brace.
- **Message text is #8's product.** Both new messages will be re-read when
  #8 formats diagnostics with snippets; keep them one sentence, no trailing
  period, in the `LexError` house style, so #8 changes formatting and not
  wording.
- **`Models.swift` now imports `CumulusView`.** It already lives in a test
  target that depends on it; the only risk is a name clash with a future
  stub, and `SafeHTML` is the only framework type it names.
- **The `rawText` closer match is per text run.** `</script` split by an
  interpolation is not detected; the scanner would stay in `rawText` until
  the next run containing the closer. Absurd input; documented on the type.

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
