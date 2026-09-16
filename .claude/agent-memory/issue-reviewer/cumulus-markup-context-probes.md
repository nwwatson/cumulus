---
name: cumulus-markup-context-probes
description: What to probe on CumulusTemplates changes that classify markup position (MarkupContext / attribute auto-quoting) — arm-join drift, loop fixpoint, partial-prefix states, scanner-vs-browser grammar gaps; plus the differential-fuzz + html5lib oracle recipe
metadata:
  type: project
---

Any codegen feature that decides output from "where in the HTML am I"
(`MarkupContext`, attribute auto-quoting, future component/slot emission)
must be probed on two axes: (a) *across directive arms and loop iterations*,
and (b) *against a spec-compliant HTML5 tokenizer*, because the scanner is a
hand-rolled approximation and every place it is more lenient than a browser
(scanner says comment/rawText, browser says data) is an unquoted-attribute hole.

Confirmed instances (PR #40, issue #5, three review passes):

- **Linear context across arms (pass 1).** Fixed in `3ba9120` by a deduped
  set of scanner paths joined at arms; `.ambiguous` on disagreement.
- **Loop join not a fixpoint (pass 2).** Fixed in `e905c0d`: `body ⊆ entry`
  ⇒ context = entry; else throw at a body interpolation; else poison with a
  never-clearing `unknown` path. Pass 3 audited the poison through `union`,
  `isSubset`, `dedupe`, nested loops, `@switch` — sound. The subset test is
  sound because the abstract scan over-approximates concrete states even
  when nested loop rules are not pointwise.
- **Partial-prefix states mapped to a lenient `State` (pass 2: `<{ tag }>`;
  pass 3: `<!{ x }`, `<!-{ x }`).** A runtime string completing `<!--` or
  `<tag` decides the parse state. Rule: every `Scan` case that is a prefix of
  a longer construct must *refuse* an interpolation, never map to `.text`.
- **Scanner-vs-browser grammar gaps (pass 3).** `<!-->`, `<!--->`, `--!>`
  close a comment in browsers (scanner stayed in comment — 113/115 fuzz
  hits); `=` with no attribute name before it is an attribute *name* in
  browsers (codegen's inserted quotes become name chars); `</`+non-letter and
  `<?` open a bogus comment to the next `>` (scanner fell to text and was
  lured into rawText/comment by a `<script>`/`<!--` inside it). Check the
  scanner against the WHATWG tokenizer states, not against intuition — the
  pass-2 fixture itself described `<!-->` as "opening a comment", which is
  wrong in HTML.
- Capitalised tags (`<SCRIPT>`, `</STYLE>`) never reach the scanner — lexed as
  components — so a unit row for them tests nothing reachable.

**Why:** the scanner only classifies *template* text, so every hole is an
author-mistake hole; the maintainer still treats "silent non-quote" holes as
Blocking even for absurd templates because the `TemplateCodegen` header
promises "every runtime path".

**How to apply — the recipe that found all of it (≈2 s in Swift, ≈1 min in
python):** scratch test in `Tests/CumulusTemplatesTests` (then delete it; do
not add it while `bin/check` is running or it contaminates the gate). Generate
40k templates from fragments (`<a href=`, `"`, `'`, `>`, `<!--`, `-->`,
`<!-->`, `--!>`, `<!`, `<`, `</`, `<h`, `=`, `<script>`, `</script>`,
`{ y }`, `@if c { … } @else { … }`, `@for i in xs { … }`, `@while c { … }`),
run `Parser(tokens: Lexer(source:).tokenize()).parse()` → `TemplateCodegen.emit()`,
parse the emitted `buffer.raw`/`buffer.text`/`if`/`} else`/`for`/`while`
lines into a tree, execute 3× with random arms and 0–3 iterations,
substituting payload `zz onxx=1` (escaped) for every `text`. Oracle A: fresh
single-path `MarkupContext` over the concrete prefix must be
text/comment/rawText/quotedValue. Oracle B: dump `{src, html}` JSON lines and
parse with html5lib (`pip install --target ./pylib html5lib` in the
scratchpad; `namespaceHTMLElements=False`); any attribute named `onxx*` or
element named `zz*` is an injection. Oracle A alone missed everything in pass
3 — always run B. Related: [[cumulus-codegen-probes]],
[[cumulus-lexer-fragile-areas]], [[cumulus-review-workflow]].
