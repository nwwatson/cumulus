---
description: Add or refresh golden-file tests for the template compiler
---
Target template/case: $ARGUMENTS

Golden tests are the template compiler's contract. Layout (create on first
use): Tests/CumulusTemplatesTests/Goldens/<case>/ containing
`input.html` (template source), `expected.swift` (generated code), and
`expected.html` (rendered output given the fixture props documented at the
top of input.html as a comment).

1. For a NEW case: write input.html exercising exactly one feature of the
   syntax (docs/adr/0002) — interpolation, escaping, @if/@for, a component
   call, a layout, a form field. Small and single-purpose.
2. Run the compiler over it; review the generated Swift BY HAND for
   correctness (escaping via HTMLBuffer.text, #sourceLocation lines, prop
   struct shape) before blessing it as expected.swift. Never bless output
   you haven't read.
3. Add/extend the test that walks the Goldens directory, compiles each
   input, and diffs against expectations with a readable failure diff.
4. For a REFRESH after an intentional codegen change: regenerate, then show
   the expected.swift diff in the conversation and justify every hunk —
   an unexplained hunk is a bug, not a refresh.
5. Run /preflight when done.
