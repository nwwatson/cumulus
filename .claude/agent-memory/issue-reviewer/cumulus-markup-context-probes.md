---
name: cumulus-markup-context-probes
description: What to probe on CumulusTemplates changes that classify markup position (MarkupContext / attribute auto-quoting) — the soundness rule to apply by hand, arm-join drift, loop fixpoint, partial-prefix states, scanner-vs-browser grammar gaps; plus the differential-fuzz + html5lib oracle recipe and its known blind spots
metadata:
  type: project
---

Any codegen feature that decides output from "where in the HTML am I"
(`MarkupContext`, attribute auto-quoting, future component/slot emission)
must be probed on two axes: (a) *across directive arms and loop iterations*,
and (b) *against a spec-compliant HTML5 tokenizer*, because every place the
scanner is more lenient than a browser is an unquoted-attribute hole.

**The rule that finally held (pass 4, PR #40 `f078d89`).** A scanner state
may emit an escaped string plain only if no string over the escaper's output
alphabet (everything but `& < > " '`), placed between the *preceding* and
the *following literal text*, can move the tokenizer. "Cannot close the
region by itself" is not enough — pass 3 accepted plain emission in comments
on that weaker argument and `<!-- { x }>` with `x = "--"` broke it. Apply
the rule per `Scan` case by hand; the sound states are exactly those whose
every exit begins with `<`, `"`, `'` and have no partial closer in progress
(`data`, quoted value, RCDATA/RAWTEXT with `matched == 0`). Everything else
must refuse. Regions that refuse can be scanned exactly on literal text.

Confirmed instances across four passes:

- **Linear context across arms (pass 1)** → deduped path set joined at arms,
  `.ambiguous` on disagreement.
- **Loop join not a fixpoint (pass 2)** → `body ⊆ entry` ⇒ entry; else
  throw at a body interpolation; else never-clearing `unknown` poison.
- **Partial-prefix states mapped to a lenient `State` (passes 2–3)** —
  `<{ tag }`, `<!{ x }`, `<!-{ x }`. Rule: every prefix of a longer construct
  refuses.
- **Scanner-vs-browser grammar gaps (pass 3)** — `<!-->`, `<!--->`, `--!>`,
  `=` with no attribute name, `</`+non-letter and `<?` bogus comments. Check
  against the WHATWG tokenizer states by name, never intuition.
- **Payload completes a closer with the following literal (pass 4)** — the
  class above; fixed by refusing comments/script/CDATA and forking at every
  tree-builder-decided switch (RCDATA/RAWTEXT/script/PLAINTEXT/CDATA vs
  data) so plain is emitted only when every future agrees.
- Capitalised tags (`<SCRIPT>`, `</TEXTAREA>`) never reach the scanner —
  lexed as components, which fails loudly.

**Why:** the scanner only classifies *template* text, so every hole is an
author-mistake hole; the maintainer still treats silent non-quote holes as
Blocking even for absurd templates because the `TemplateCodegen` header
promises "every runtime path".

**How to apply — the harness.** `tools/review/html5-oracle/` (README has the
run recipe; venv at `.build/oracle-venv`). Copy `Probes.swift` into
`Tests/CumulusTemplatesTests/ZZ…swift`, run with `CUMULUS_ORACLE_OUT`, delete
the copy before `bin/check`. A clean run is the *start*: pass 3's run was
clean because its only payload was `zz onxx=1`. Blind spots the committed
harness still has, all covered once in a pass-4 scratch copy and clean
(patch: derive from the committed file with string replacements so the
additions are explicit): control chars/NUL/FF/NBSP payloads, char-ref tails
(`amp;`, `#60;`), whole element names as payloads, closer case/whitespace
variants (`</script\f>`, `</script/>`, `</script\u{A0}>` must *not* close),
iframe/xmp/noembed/noframes/plaintext/template/math-mi/svg-style wrappers,
`@switch` (the interpreter needs `switch`/`case`/`default`/`break` lines),
and html5lib `scripting=True` as a second parse for the `<noscript>` fork.
Related: [[cumulus-codegen-probes]], [[cumulus-lexer-fragile-areas]],
[[cumulus-review-workflow]], [[cumulus-parser-diagnostic-wording]].
