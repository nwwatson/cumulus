# Golden fixtures for the template compiler

One directory per case, each exercising exactly one feature of the syntax
(docs/adr/0002, docs/adr/0004). `input.html` — plus any companion templates it
needs — is the compiler's input; a non-HTML fixture's primary is `input.xml`,
`input.rss` or `input.txt` instead (ADR 0012, see "Formats" below), and a
directory may hold exactly one primary. Beside it sit the expectations, one file per
stage, all plain text so they read in a PR diff:

| File | Stage | Landed by |
|---|---|---|
| `expected.tokens` | lexer | #9 (extended by #2) |
| `expected.ast` | parser — the node tree, indented by nesting | #3 |
| `expected.swift` | codegen — the generated `Template` struct (a `Layout` when it declares `children: Slot`) | #4 (landed; slots and `@layout` by #6, components by #7) |
| `expected.html` | rendered output — never produced; rendering is proved by `CumulusViewTests/CompiledGoldens` and `CumulusFixturesTests` | — |
| `expected.diagnostics` | every diagnostic, errors and warnings, rendered as `file:line:col:` blocks | #8 |

A companion template beside `input.html` — the harness self-test's
`GoldenHarnessFixtures/companion/part.html` — is compiled too, as its own test
case named `<fixture>/<stem>` (`companion/part`), and its expectations carry
its stem as a prefix: `part.expected.tokens`, `part.expected.swift`,
`part.expected.diagnostics`. Its generated type is named from that fixture
name (`companion/part` → `CompanionPart`); no companion in this corpus is flat
today. A companion one directory down — `layout-basic/layouts/public.html`,
or `component-children/components/card.html` — is the case
`<fixture>/<dir>/<stem>` (`layout-basic/layouts/public`), its expectations sit
beside it (`layouts/public.expected.swift`), and its type is named from its
fixture-relative view path exactly as an app's is: `layouts/public.html` →
`Layouts.Public`, `components/card.html` → `Card` (ADR 0007). Every companion
shares the directory's `PENDING` marker. All companions compile into one test
module, so two fixtures may not both hold `layouts/public.html` — they would
redeclare `Layouts.Public`; pick a fresh name (`template-header` reuses
`layout-basic`'s on purpose).

Each token line leads with the token's `line:column` — positions are part of
the lexer's contract (#8 formats diagnostics from them), so a position that
moves is a golden diff. Each AST line leads with the position of the token
that *opened* the node, so the two files line up construct for construct.

A fixture pins whichever of these its stage can produce; a fixture pinning
nothing at all is a failure, and so is one pinning a stage that does not exist
yet. Diagnostics of every severity share one file, and the contract is: a
fixture pins `expected.diagnostics` iff the compiler reports anything; it pins
stage outputs iff the stages produced them. A rejected fixture has diagnostics
and no later stages; a fixture that compiles with a warning
(`warning-unused-children`) has both.

## Diagnostics format

`expected.diagnostics` is exactly what `Diagnostic.render` prints — what the
build plugin's `cumulus-template-compiler` writes to the build log. Each
diagnostic is a `file:line:col: severity: message` line, then the source line
under a right-aligned line-number gutter, then a caret under the column;
diagnostics are sorted by position and follow one another with no blank line:

```
diagnostic-unclosed-block.html:3:3: error: Unclosed '@for' block — expected '}'
    3 |   @for post in posts {
      |   ^
```

The file is the fixture's name with its input's extension appended
(`<fixture>.html`, or `xml-feed.rss` for an `input.rss`), the same string
codegen writes into `#sourceLocation(file:)`. The extension is also the
fixture's format: the harness compiles every primary under the view path
`<fixture>.<ext>`. The real plugin
passes two different strings — the template's absolute path to diagnostics and
`PragmaFileName`'s dotted view path (`posts.show.html`) to the pragma. The
lexer and the parser report at most one error per file; codegen reports every
refusal, and warnings are reported beside errors (`diagnostic-collected` pins
all three at once). Every error case a template can reach has a `diagnostic-*`
fixture; the parser's `unexpectedBlockOpen`, `unexpectedBlockClose`,
`componentTagTokenOutsideTag`, `unclosedDirectiveBlock` and `unclosedFill` (all
unreachable from `Lexer`, which balances block tokens itself and rejects an
unclosed block as `LexError.unclosedBlock` or `LexError.unclosedFill`) and
codegen's `unnameablePath` (a path, not an
input) are unit-tested only. That a Swift type error inside a template
expression is reported at the `.html` line is proved by `SourceLocationTests`,
which runs `swiftc` on generated code.

## Codegen fixtures

`expected.swift` is the emitter's byte-exact contract: the file header, the
`#sourceLocation` pragma pairs, the literal encoding of text, the indentation,
and the `break` codegen writes into an otherwise empty `@case`. The pragma
`file:` is the fixture's name with its input's extension (`codegen-props.html`,
`text-trim.txt`), not `<name>/input.html`: a `#fileID` whose last path
component repeats inside one module is a compiler warning, and every fixture's
input is `input.<ext>`.

| Fixture | Pins | Mirrored in the compiled corpus |
|---|---|---|
| `codegen-props` | props become `let`s reached by the memberwise init; the pragma per prop | yes |
| `codegen-imported-names` | ADR 0051: the preamble imports Foundation, CumulusData and CumulusView, so a prop names `ObjectID` and an expression calls `Date(…)` | yes |
| `codegen-attachment-prop` | ADR 0086: CumulusData re-exports `Attachment`, so a prop names it, optional or not, without the generated file importing CumulusCore | yes |
| `codegen-coalesced-text` | text on both sides of the header is one `raw` append | yes |
| `codegen-literal-escapes` | quotes, tabs, backslashes, `"#` and unescaped braces in a literal | yes |
| `codegen-switch` | `@case`/`@default` become case labels; the empty arm gets a `break` | yes |
| `codegen-multiline-clause` | a clause spanning template lines is emitted verbatim | yes |
| `codegen-multiline-interpolation` | an interpolation whose expression starts on the line after its `{` keeps that newline, so `buffer.text(` spans two lines and swiftc reports the expression's own line | yes |
| `codegen-escaping-by-type` | every interpolation in element text is one `buffer.text` — `String`, `SafeHTML` and an optional are indistinguishable in the emitted Swift (in a text-only position the call is `buffer.escaped`: `codegen-text-only-positions`) | yes |
| `codegen-attribute-interpolation` | an unquoted attribute value gains the quotes codegen inserts; quoted values pass through; a quote opened in an `@if` closes inside the block | yes |
| `codegen-conditional-attribute-value` | an `@if` supplying one of two whole attribute values: each arm quotes its own, and the join leaves the tag where both arms left it | yes |
| `codegen-text-regions` | what stays legal around comments, scripts and text elements: `<!-->` and `--!>` end a comment, a static `<script>` and a `data-` attribute replace an interpolated script, `<title>`/`<textarea>` content is `buffer.escaped` (ADR 0038), `<style>` content is `buffer.css` of a `SafeCSS` prop, and values after them are quoted and `buffer.escaped` | yes |
| `codegen-style-css` | ADR 0021: every interpolation in HTML `<style>` content is `buffer.css` — the issue's font stack, a `Double`, an `Int`, a `SafeCSS?`, and `<noscript><style>` — while the same `SafeCSS` in `<title>` and in a `style="…"` attribute is `buffer.escaped` (ADR 0038) | yes |
| `codegen-text-only-positions` | ADR 0038: `<title>` and `<textarea>` content, a compiler-quoted value (`value={ … }`) and a quoted one (`title="{ … }"`) are `buffer.escaped`, whose `SafeHTML` overloads are unavailable, so a body reaches them as `.value`; the same `SafeHTML` in element text and in `<noscript>` content stays `buffer.text`, raw | yes |
| `layout-basic` | a page's `@layout(…)` wraps its whole body in the layout's `Slot`; the companion `layouts/public.html` is `Layouts.Public`, emitted inside `extension Layouts { … }`, a `Layout` with `var children: Slot = .empty` rendering `@children` in `<main>` | yes (both) |
| `template-header` | pins the shape of a layout that declares its own `@layout`; `layout-nested` pins the chain; `children` is emitted last | yes |
| `layout-children-twice` | `@children` twice, once inside an `@if`, is two `children.render` statements | yes |
| `layout-nested` | a page → inner layout → outer layout chain through real `@layout(…)` expressions: `input.html` names `Layouts.Inner`, the companion `layouts/inner.html` is `Layouts.Inner`, a `Layout` that names `Layouts.Outer`, and `layouts/outer.html` renders `@children` bare | yes (all three) |
| `layout-named-slot-filled` | ADR 0009's named slots, in the shape of Prose's `posts/show` `content_for(:head)`: two top-level `@fill` blocks become `layout.head = Slot { … }` and `layout.sidebar = Slot { … }` under each `@fill`'s pragma, in source order before `layout.children`, with a comment between them; the companion `layouts/page.html` (`Layouts.Page`) declares `head: Slot?` and `sidebar: Slot?` as `var … = nil` in declaration order before `children`, and renders `@slot(head)` bare in `<head>` after a closed `<title>` and `@slot(sidebar)` inside `@if let sidebar` — both as `(name as Slot?)?.render(…)` (ADR 0014) | yes (both) |
| `layout-named-slot-nil` | a page naming `layout-named-slot-filled`'s `Layouts.Page` with no fill: no `layout.head` line, the `nil` defaults carry it | yes |
| `warning-unused-slot` | a `head: Slot?` that nothing renders or passes on still compiles, to `var head: Slot? = nil` on a `Template`, beside its `warning:` block | no — its warning is the point, and nothing about the emitted shape is new |
| `component-call` | a component tag is an init call plus `.render(into:context:)`: expression and literal attributes in source order, a body as a trailing `children: Slot { buffer, context in … }`, a self-closing call with no arguments, and a multi-line tag as one statement under the open tag's line | no — headerless, and `comment` is free |
| `component-children` | ADR 0004's pinned input: a `@for` compiled inside the card's slot closure, and `<Card title="Empty" />` passing no `children:` so the companion `components/card.html` (a `Layout`) renders its `.empty` default | yes (both) |
| `component-nested` | components compose: `components/panel.html` calls `components/badge.html` in each arm of an `@if` and renders the caller's children with `@children`; the page passes a body holding another component call | yes (all three) |
| `xml-feed` | ADR 0012's feed shape as `input.rss`: an `XMLTemplate` with `static let mediaType: XMLMediaType = .rss` over an `XMLBuffer`; the `<?xml …?>` prolog is the first byte of the first literal; `<rss>` with three namespace attributes, the self-closing `<atom:link …/>`, `<content:encoded>{ post.body.value }</content:encoded>` (a `SafeHTML` body unwrapped on purpose, then escaped), `@for`, `@if let` and `{ tag.name }` in a quoted attribute; every directive line vanished with its indentation and line break | yes |
| `xml-sitemap` | `input.xml`: the same conformance with `mediaType = .xml`, a default-namespace root and an indented `@for` | yes |
| `text-trim` | `input.txt`: ADR 0012's robots template as a `TextTemplate` over a `TextBuffer`, plus a line holding only `{ comment }` (kept), a literal `<Robot>` (text — the scanner is off) and `\{ \}` (still escapes); the header's line break, the `@if`, `} @else {` and `}` lines are gone, the blank line before `Sitemap:` stays | yes |

Two classes of fixture pin no `expected.swift`: the `diagnostic-*` fixtures
are rejected before or during codegen, and a PENDING fixture (below) pins no
expectation at all.

### Slots

`children: Slot` and `@children` are pinned from both sides:
`diagnostic-reserved-children-name` (a `children` prop of any other type),
`diagnostic-reserved-layout-name` (a `layout` prop of any type, which the
generated `var layout` for `@layout(…)` would shadow),
`diagnostic-reserved-buffer-name` and `diagnostic-reserved-context-name` (a
`buffer` or `context` prop of any type, which `render(into:context:)`'s own
parameters, declared in every generated template, would shadow),
`diagnostic-undeclared-children` (`@children` with no declaration), and
`diagnostic-children-outside-content` (`<a title="@children">` — a slot emits
markup, so it may only sit where every path is in element content; a quoted
attribute value, where an escaped `{ expr }` is legal, is refused, as are text
elements such as `<title>`, and not inside, or after, a loop whose body leaves
the markup somewhere else, which the unit tests cover). A declared slot with no
`@children` is a *warning*, which `TemplateCodegen.warnings()` returns and
`warning-unused-children` pins: it compiles, so it pins every stage, and its
`expected.diagnostics` holds the one `warning:` block. A fixture that warns
with no `expected.diagnostics` checked in fails, so the corpus cannot start
warning unnoticed.

Named slots (ADR 0009) are pinned the same way. `layout-named-slot-filled` and
`layout-named-slot-nil` are the positive side (table above), and
`warning-unused-slot` the warning: a `head: Slot?` that no `@slot(head)`
renders and no Swift payload mentions compiles to `var head: Slot? = nil` and
warns at the prop. Each refusal has its fixture:
`diagnostic-plain-slot-prop` (a non-`children` prop typed plain `Slot`),
`diagnostic-malformed-slot-name` (`@slot(head.x)` — not one identifier),
`diagnostic-fill-missing-block` (`@fill(head)` with no `{`),
`diagnostic-unclosed-fill` (a fill block open at the end of the file),
`diagnostic-undeclared-slot` (`@slot(head)` with no `head: Slot?`),
`diagnostic-children-named-in-slot` (`@fill(children)` and `@slot(children)`,
collected, beside the true `unusedChildren` warning),
`diagnostic-slot-outside-content` (`<a title="@slot(head)">` — `@children`'s
placement rule), `diagnostic-fill-without-layout` (a fill with no
`@layout(…)`), `diagnostic-fill-out-of-place` (a fill after body content and
one inside an `@if` arm, collected), `diagnostic-duplicate-fill` (a second fill
of one name, naming the first's position),
`diagnostic-fill-in-component-body` (`<Card>@fill(head) { … }</Card>`), and
four for a component that crosses a fill's braces, blamed on the fill:
`diagnostic-component-crosses-fill` and `diagnostic-closer-crosses-fill` at the
top level, `diagnostic-component-crosses-nested-fill` and
`diagnostic-closer-crosses-nested-fill` inside an `@if` (#141). Filling
a slot the layout does not declare is Swift's error at the `@fill` line, not
the template compiler's; `SourceLocationTests` proves it with `swiftc`, and
proves that `@slot` inside `@if let` compiles without a warning (ADR 0014).
`diagnostic-slot-passed-as-attribute` declares `body: Slot?` since ADR 0009
made a plain-`Slot` non-`children` prop an error.

### Components

A capitalized tag compiles to a call on the component's struct. The emitted
Swift is the whole contract — codegen never checks a component's name, its
labels or its types — so an unknown component, a wrong prop type, a missing
prop and children passed to a slotless component are Swift errors reported at
the tag's line; `SourceLocationTests` proves each with `swiftc`, because a
golden that does not compile cannot live in the compiled corpus. Three rules
follow from that shape:

- Attributes must be written in the order the callee's `@template` header
  declares its props: a memberwise init takes labels in declaration order, and
  the callee is compiled in another file. Swift reports
  `argument 'limit' must precede argument 'title'` with a fix-it.
- A literal attribute is a Swift `String`, verbatim: `title="A &amp; B"` passes
  the six characters `&amp;`, and `{ }` inside the quotes is literal text.
- An empty pair (`<Card></Card>`) is the self-closing form; any node between
  the tags, whitespace included, is children.

Codegen refuses two things. A component renders markup, so it takes
`@children`'s placement rule — every path in element text, a commented-out
component included — and is refused elsewhere
(`diagnostic-component-outside-content`: a component inside a quoted attribute
value). `children` is the slot, not an attribute
(`diagnostic-slot-passed-as-attribute`). The body is walked from element text
and its exit state discarded; the region, path-set and loop variants are
unit-tested.

Every companion derives its type from its fixture-relative view path
(`components/card.html` → `Card`, `layouts/public.html` → `Layouts.Public`,
ADR 0007); `CompiledGoldens/Models.swift` declares only the model types and
no alias.

### Attribute quoting

`HTMLBuffer`'s escaper covers `& < > " '`, which is everything a quoted
attribute value needs and not enough for an unquoted one — a space would add
an attribute rather than be escaped. So `<a href={ tag.path }>` is emitted as
`href="…"`: codegen supplies the quotes, and the policy stays "one escaper,
chosen by the value's type". Only a *whole* value is quoted this way. An
interpolation anywhere else inside a tag — attribute-name position, or a value
built from more than one piece — is refused, which is what the
`diagnostic-interpolation-inside-tag` and
`diagnostic-partial-unquoted-attribute` fixtures pin.

That answer has to be right on every runtime path, so a directive *branches*
the scanner: each arm is scanned from the state the directive was entered in,
and the arms' exits — plus the entry itself when no `@else` terminates the
chain — are joined. Arms that leave the tag in different places are not an
error by themselves; an *interpolation* reached while they disagree is, which
is what `diagnostic-ambiguous-attribute-arms` pins.
`codegen-conditional-attribute-value` is the positive of the same rule: arms
that each supply a whole value quote their own and rejoin.

A loop body runs again from where it stopped, so one pass proves nothing about
the next. A body that ends where it began leaves the context exactly as the
loop found it — every ordinary `@for` does — and anything else leaves the
markup after the loop unknowable, so the next interpolation is refused with the
same error. `diagnostic-ambiguous-after-loop` pins that: a body that ends its
comment at once and leaves a tag open puts the interpolation after it in an
unquoted attribute value on the second iteration.

An element's name is never an interpolation. `<{ tag }>` and `<h{ level }>` are
refused with their own message, because the escaper leaves letters, spaces and
`=` alone and a value there could spell a whole element with attributes of its
own; `diagnostic-interpolation-as-element-name` pins it.

### Comments, scripts and CDATA are never interpolated; text elements fork the scanner

The escaper leaves `-`, `!`, `]`, `/` and letters alone, so a value can finish
a closer together with the literal text after it: `<!-- { x }>` with `x` set
to two dashes ends the comment, and everything after it is markup. An
interpolation inside an HTML comment of any spelling, a bogus comment, a
`<!DOCTYPE>`, a `<![CDATA[` section or the `<!` that opens one is therefore
refused (`diagnostic-interpolation-in-comment`), and so is one inside
`<script>`, in HTML or inline SVG, or anywhere after a `<script>` whose
content contains `<!--` (`diagnostic-interpolation-in-script` — Prose's
theme script as ERB writes it). A value a script needs goes on a `data-`
attribute the script reads: `<html data-theme-mode={ mode }>`, or a Stimulus
`data-*-value`. The scanner still finds where each of these regions ends,
exactly, on literal text, so `<!-->`, `<!--->` and `--!>` close a comment and
the markup after it is judged as usual.

The ten elements whose start tag switches the tokenizer into a text region —
`<script>`, `<title>`, `<textarea>`, `<style>`, `<xmp>`, `<iframe>`,
`<noembed>`, `<noframes>`, `<noscript>` and `<plaintext>` — do so in HTML
content but not inside inline SVG or MathML, so the scanner keeps both
readings until the element's end tag. In HTML their content splits three
ways (ADR 0021):

- Inside `<title>` and `<textarea>` an interpolation is `buffer.escaped`
  (ADR 0038: a `SafeHTML` there is a compile error naming `.value`, as it is
  in an attribute value), and inside `<noscript>` it is `buffer.text`; each
  compiles when both readings agree
  (`<title>{ title }</title>`); it is refused when they place it differently
  (`diagnostic-interpolation-in-text-element`: `src={ pixel }` inside
  `<noscript>`, where `src="{ pixel }"` compiles).
- Inside `<style>` it is `buffer.css`, which takes only `SafeCSS` and numbers,
  because a browser never entity-decodes RAWTEXT. That holds beside element
  text — HTML and inline-SVG `<style>` alike, which the scanner cannot tell
  apart — and beside `<noscript>` content; beside any other reading
  (`<title><style>`, `<style>a<b x="`) it is refused as a text-element
  disagreement. `codegen-style-css` pins the legal side: numbers, an
  optional, `<noscript><style>`, and the same value escaped in `<title>` and a
  `style="…"` attribute.
- Inside `<xmp>`, `<iframe>`, `<noembed>`, `<noframes>` and `<plaintext>` it
  is refused outright (`diagnostic-interpolation-in-raw-text`, which also
  shows that an attribute on `<iframe>` still compiles).

In every one of them an interpolation inside a partly written end tag is
refused as an element name. `codegen-text-regions` pins the legal side of the
comment, script and text-element rules together.

### Formats

A fixture's input extension is its format (ADR 0012): `.html` is a `Template`,
`.xml` and `.rss` an `XMLTemplate`, `.txt` a `TextTemplate`. `.xml` and `.rss`
lex and scan exactly as HTML does, so every refusal above holds in them
(`{ }` inside `<?xml …?>` is a bogus comment:
`diagnostic-xml-interpolation-in-prolog`) except ADR 0021's text-element split,
which is HTML-only: XML reads no element's content as RAWTEXT, so `<style>`
and `<xmp>` content there is `buffer.text`, as `<title>`'s is; `.txt` has the markup scanner off,
so `<` and any capitalised word after it are text, while `@`-directives,
`{ }` and `\{ \}` work as everywhere. The token and AST stages are lexed in
the fixture's format, so they show the stream the driver saw.

Every non-HTML format drops the lines that hold only directive syntax, with
their indentation and *one* line break: the `@template(…)` line, `@if … {`,
`} @else {`, `@for … {`, `}` and the like (`LineTrimmer`, Erubi's `trim`). A
line holding `{ x }`, even alone, stays; a blank line stays; the file's final
newline stays. `xml-feed`, `xml-sitemap` and `text-trim` pin it; HTML keeps
its whitespace, so no `.html` golden moved when the rule landed.

Components, `@layout`, `@children`, `@slot`, `@fill` and `Slot`/`Slot?` header
props are HTML-only: in a non-HTML format each is refused once, with
`'<Card>' is HTML-only — a .rss template …`, and nothing else fires on it — no
unused-slot warning, no fill-placement error. `diagnostic-xml-html-only-features`
(a slot prop, a layout, a component and `@children`, four errors) and
`diagnostic-text-html-only-features` (a layout, a fill and a slot, three) pin
the set. A non-HTML file under `components/` or `layouts/` is refused by its
path, and is unit-tested in `TemplateCompilerTests`: companions are `.html`
only, so the harness has no way to compile one. In a `.txt` input a props
comment would be output, so `text-trim` carries none; and an `<!-- … -->` before
an XML prolog would precede `<?xml`, so the XML fixtures put theirs after it.

## The compiled corpus

`Tests/CumulusViewTests/CompiledGoldens/` holds verbatim copies of the
`expected.swift` files whose free names resolve against its `Models.swift`.
They are compiled by `swift build --build-tests` under Swift 6 strict
concurrency, so a golden that is not valid Swift breaks the build, and
`CompiledGoldenTests` asserts both that each copy still equals its golden and
what it renders. **After any golden refresh, re-copy the mirrored files** —
the parity test says so with the exact `cp` command.

## PENDING fixtures

A `PENDING` file naming the blocking issue marks an agreed input whose stage
has not been built — ADR 0004 pins slot syntax this way so #6 and #7 cannot
drift from it. Such a fixture must hold no expectations; the harness fails it
if it does, which is how the marker gets noticed and deleted once the stage
lands.

No fixture is pending today; `component-children` was, until #7 landed it.
While `layout-basic` and `component-children` were pending, their ASTs were
pinned in Swift instead; `ParserFullSyntaxTests` still asserts those trees by
hand beside the goldens, and `LexerFullSyntaxTests` their token kinds, so a
golden refresh cannot move either silently.

## Working on these

`CUMULUS_UPDATE_GOLDENS=1 swift test` rewrites expectations in place; the gate
(`bin/check`) refuses to run with it set. Read what it wrote before
committing — see `.claude/commands/golden.md`.

Update mode writes what a fixture is allowed to pin. A fixture the compiler
rejects — any `error:` in its diagnostics — gets `expected.diagnostics` and
nothing else, even though the lexer and parser may have accepted the input
and could describe it: those stages were never chosen, and output nobody read
is not a contract (#36). A fixture that only *warns* compiles, so it pins
every stage beside its `expected.diagnostics`. Stage files are never deleted
by update mode, and check mode refuses any that sit beside a rejected
fixture: any `expected.*` stage file next to an `error:` fails the run with
"a rejected fixture pins only `expected.diagnostics`" — whether or not it
still matches what the lexer or parser make of the input — until you delete
the file or fix the input (#68). So converting a passing fixture into a
rejected one is: change the input, run update mode (which writes
`expected.diagnostics`), delete the stage files check mode now names.

Another trap worth knowing: an HTML comment at the top of `input.html` is lexed
like any other text, so braces inside it become interpolations and an `@if` or
`@for` inside it becomes a directive. Keep fixture comments free of braces and
`@`-keywords unless those are what the fixture is about.
