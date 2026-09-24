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
- `<Card>@if a {</Row>}</Card>` — closed by #64 / PR #86 (2026-09-23):
  the block arm now looks the closer up across the whole `openComponents`
  stack; no match → `unexpectedComponentClose`, outer match →
  `componentCloseCrossesBlockOpen` naming the outer one. Still feed the
  neighbours (`<Outer><Card>@if a {</Outer>}…`, already-closed `<Row>`,
  `@switch`/`@for` bodies) — all true at #86.
- **Issue bodies can misquote their own repro.** #64 wrote the input
  without the block's `}`; that spelling is `LexError.unclosedBlock`
  (true, and out of scope), and the quoted parser message belongs to the
  review's input. Probe the literal AC string first; if it never reaches
  the branch the issue cites, grade the substituted input and ask for the
  substitution to be stated in the closing comment — not Blocking.
- Codegen messages need the same check (`interpolationInTextElement`, PR
  #40 pass 4, named a remedy already applied in its own fixture).

**Probe recipe (verified):** scratch SwiftPM package in the scratchpad with
`.package(name: "cumulus", path: "<worktree>")`, `platforms:
[.macOS(.v15)]` — `.v14` fails resolution — and an executable that loops
`TemplateCompiler(source:path:).compile()` — it *returns* a `Result`
(`r.errors: [any TemplateDiagnostic]`, `r.swift`), it does not throw, so
loop `r.errors` printing `type(of: e) @ e.position :: e.message`; the
target needs `import Foundation` for `replacingOccurrences` (or escape
newlines by hand). `// swift-tools-version:6.0` is enough. `rm -rf .build`
first: a stale `probe` binary from an earlier session in the same
scratchpad ran and printed *master's* messages after the build failed,
which is a silent way to review the wrong tree. Diagnostic goldens are
verified by comparing `expected.diagnostics` lines to this output; the
rename check is `git diff --name-status` (`R100` on `input.html`) plus
`git ls-files --others` under `Goldens/`.

Related: [[cumulus-position-arithmetic]], [[golden-review-verification]],
[[cumulus-review-workflow]].
