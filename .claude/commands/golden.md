---
description: Add or refresh golden-file tests for the template compiler
---
Target template/case: $ARGUMENTS

Golden tests are the template compiler's contract. The harness lives in
Tests/CumulusTemplatesTests/GoldenHarness/ and runs every directory under
Tests/CumulusTemplatesTests/Goldens/ as its own test case. Read
Goldens/README.md for the fixture layout — briefly: `input.html` plus any
companion templates, and one expectation file per stage that exists
(`expected.tokens`, `expected.swift`, `expected.html`), or
`expected.diagnostics` when the input must be REJECTED.

1. For a NEW case: write input.html exercising exactly one feature of the
   syntax (docs/adr/0002, slots in 0004) — interpolation, escaping, @if/@for,
   a component call, a layout, a form field. Small and single-purpose.
   Document the props in an HTML comment at the top, and keep that comment
   brace-free: it is lexed like any other text, so `{ … }` inside it becomes
   an interpolation in expected.tokens.
2. Generate expectations with `CUMULUS_UPDATE_GOLDENS=1 swift test` (the gate,
   `bin/check`, refuses to run with it set), then review the result BY HAND
   for correctness — escaping via
   HTMLBuffer.text, #sourceLocation lines, prop struct shape — before
   committing it. Never bless output you haven't read. A fixture the compiler
   rejects gets `expected.diagnostics` and nothing else — check mode refuses
   any `expected.tokens`/`.ast`/`.swift` beside it, so delete those when an
   input becomes rejected.
3. If the stage your fixture needs does not exist yet, commit the input with a
   `PENDING` file naming the blocking issue and no expectations. The harness
   skips it and fails if it ever pins one, so the marker cannot go stale.
4. For a REFRESH after an intentional codegen change: regenerate, then show
   the expected.* diff in the conversation and justify every hunk — an
   unexplained hunk is a bug, not a refresh.
5. New compiler stage? Add a case to `GoldenStage`, teach
   `GoldenCompiler.produce` to run it, and discovery, diffing, and update mode
   apply unchanged.
6. Run /preflight when done.
