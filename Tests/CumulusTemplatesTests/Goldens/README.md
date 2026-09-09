# Golden fixtures for the template compiler

One directory per case, each exercising exactly one feature of the syntax
(docs/adr/0002, docs/adr/0004). `input.html` — plus any companion templates it
needs — is the compiler's input. Beside it sit the expectations, one file per
stage, all plain text so they read in a PR diff:

| File | Stage | Landed by |
|---|---|---|
| `expected.tokens` | lexer | #9 (extended by #2) |
| `expected.ast` | parser — the node tree, indented by nesting | #3 |
| `expected.swift` | codegen — the generated `Template` struct | #4 |
| `expected.html` | rendered output | #14 |
| `expected.diagnostics` | the input is expected to be **rejected** | #8 |

Each token line leads with the token's `line:column` — positions are part of
the lexer's contract (#8 formats diagnostics from them), so a position that
moves is a golden diff. Each AST line leads with the position of the token
that *opened* the node, so the two files line up construct for construct.

A fixture pins whichever of these its stage can produce; a fixture pinning
nothing at all is a failure, and so is one pinning a stage that does not exist
yet. Diagnostics are the shared failure channel: a fixture either compiles
cleanly or has `expected.diagnostics`, never both and never neither.

## PENDING fixtures

A `PENDING` file naming the blocking issue marks an agreed input whose stage
has not been built — ADR 0004 pins slot syntax this way so #6 and #7 cannot
drift from it. Such a fixture must hold no expectations; the harness fails it
if it does, which is how the marker gets noticed and deleted once the stage
lands.

| Fixture | Input files | Pinned by | Implemented by |
|---|---|---|---|
| `layout-basic` | `layout.html`, `input.html` | ADR 0004 | #6 |
| `component-children` | `card.html`, `input.html` | ADR 0004 | #7 |

## Working on these

`CUMULUS_UPDATE_GOLDENS=1 swift test` rewrites expectations in place; CI never
sets it. Read what it wrote before committing — see `.claude/commands/golden.md`.

One trap worth knowing: an HTML comment at the top of `input.html` is lexed
like any other text, so braces inside it become interpolations and an `@if` or
`@for` inside it becomes a directive. Keep fixture comments free of braces and
`@`-keywords unless those are what the fixture is about.
