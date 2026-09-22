---
name: cumulus-parser-diagnostic-wording
description: CumulusTemplates parser diagnostics — the "wrong about the world" defect class, the inputs that expose it (double @else, other-name closer), and the scratch-package recipe that proves a message rather than reads it off the diff
metadata:
  type: project
---

The review question for every template-compiler message is: run the input,
read the sentence, ask whether each claim in it is true of *that* source and
whether the remedy it names exists there. Issue #35 / PR #63 (2026-09-22)
reworded the crossed-nesting and separated-`@else` messages to name the
construct the developer edits; the messages are now right for the issue's
repros, and the traps that remain are neighbours of those repros.

**Why:** #8 attaches carets to these strings; a specific-and-false sentence
is worse than the vague-but-true one it replaced. The parent agent treats a
new message that is wrong in a subtler way as Blocking.

**How to apply — inputs to always feed a parser-diagnostic PR:**

- `@if a {x} @else {y} @else {z}` (chain already terminal). Round 1 of
  PR #63 reported "separated by content" with nothing between — blocking;
  round 2 (`a90f770`) added `elseAfterTerminalElse` naming the `@if` and
  the terminal `@else` and it is closed. Still feed it, plus the `<p>`
  variant, the `@else foo`-after-terminal variant, and a nested-chain
  input (the sibling walk must name the *outer* `@if`).
- A stray `@else` carrying a clause is judged before its clause is read,
  so "has nothing to attach to" wins over `malformedElseClause` — true and
  not misleading, but confirm the sentence never mentions the clause.
- `<Card>@if a {</Row>}</Card>` — still says `Unclosed <Card> — expected
  '</Card>'` with `</Card>` on the line (pre-existing; the `component.name
  == name` guard's comment claims truth "either way"). Raised Should Fix.
- Codegen messages need the same check (`interpolationInTextElement`, PR
  #40 pass 4, named a remedy already applied in its own fixture).

**Probe recipe (verified):** scratch SwiftPM package in the scratchpad with
`.package(name: "cumulus", path: "<worktree>")`, `platforms:
[.macOS(.v15)]` — `.v14` fails resolution — and an executable that loops
`TemplateCompiler(source:path:).compile()` printing `type(of: e) @
e.position :: e.message` and `r.swift` for accepted inputs. `rm -rf .build`
first: a stale `probe` binary from an earlier session in the same
scratchpad ran and printed *master's* messages after the build failed,
which is a silent way to review the wrong tree. Diagnostic goldens are
verified by comparing `expected.diagnostics` lines to this output; the
rename check is `git diff --name-status` (`R100` on `input.html`) plus
`git ls-files --others` under `Goldens/`.

Related: [[cumulus-position-arithmetic]], [[golden-review-verification]],
[[cumulus-review-workflow]].
