# Review: PR #87 — issue #65

Branch `issue-65-prove-sourcelocation-empty-else-if`, one commit `6bc6160` on `cb32014`.

**Verdict: approve.** No Blocking findings. The proof was re-run rather than read: the test's template was compiled through `TemplateCompiler` from a scratch package, the generated Swift was handed to `swiftc -typecheck` against the suite's stub runtime on Apple Swift 6.4 and in `swift:6.2-noble` (6.2.4), and two counterfactual pragmas were tried to confirm the assertion would fail if the arm's pragma were wrong. `swift test --filter SourceLocationTests` passes (13 tests, the new one ran with swiftc). `swift format lint --strict` is clean on the four touched Swift files.

## Acceptance Criteria

- [x] **`TemplateNode.swift`'s note states line = template's, column = generated line's** — met, `Sources/CumulusTemplates/TemplateNode.swift:80-86`. Says "lands on the template's *line* (the arm's own pragma); the *column* is the generated `} else if  {`'s", and links the canonical section in `TemplateCodegen.swift:145-152` and the test. The `@else foo` refusal rationale above it is unchanged.
- [x] **`SourceLocationTests` gains an `@else if { }` negative that proves the line claim** — met, `Tests/CumulusTemplatesTests/SourceLocationTests.swift:65-84`. It is a genuine proof of the *arm's* pragma, not the `@if`'s:
  - Generated Swift (probed) carries `#sourceLocation(file: "posts/show.html", line: 2)` on the `if` and `line: 5` on `} else if  {`; swiftc reports `posts/show.html:5:16: error: missing condition in 'if' statement` on 6.4 and 6.2.4 alike.
  - Counterfactual 1 — arm pragma rewritten to `line: 2` (the parent's): swiftc reports `posts/show.html:2:16:`; the `reportedAt: "posts/show.html:5:"` prefix does not match, the test fails.
  - Counterfactual 2 — arm pragma pair removed: swiftc reports `generated.swift:16:16:`; no `posts/show.html:5:` line, the test fails.
  - Column 16 in the comment is right (8 spaces + `} else if` puts `if` at 16); template column 7 is right (`@else if`). The column is not asserted, which is correct: it is indentation, not the claim.
- [x] **Unqualified column claims elsewhere corrected** — met. Independent grep of `Sources/`, `docs/adr`, `docs/PRD.md`, `docs/PLAN.md`, `CLAUDE.md`, `.claude/skills`, `Tests/**/README.md` for `#sourceLocation` / `column` / "point at" / "template line" found the same two sites the PR fixes and nothing further:
  - `SourcePosition.swift:6-9` — was "needs the column because generated Swift is mapped back with `#sourceLocation`" (false: the pragma has no column parameter); now says the column serves `Diagnostic` (#8) and swiftc's column is always the generated statement's. Correct.
  - `Lexer.swift:347` — "positions the statement at the `{`" → "puts the statement on the `{`'s line". Correct.
  - Left alone and verified line-only (accurate): `Parser.swift:373`, `ParseError.swift:11`, `LexError.swift:7`, `CodegenError.swift:16`, `Token.swift:52`, `TemplateNode.swift:15,32`, `Diagnostic.swift:1-12` (template-compiler's own `file:line:column`, not swiftc's), `TemplateProp.swift:78-81` (template-compiler positions), `Goldens/README.md:72,135`, ADR 0002:18, ADR 0004:108, PRD:125, `cumulus-conventions/SKILL.md:146-148,171`.

Out-of-scope rule holds: no parser/lexer/codegen behaviour changes (diff to `Sources/` is comments only); `@else if { }` still compiles with zero template diagnostics (probed).

Tests as code: `expectTypeError` requires the template to compile, a non-zero swiftc exit, and a stderr line beginning with the exact `file:line:` prefix followed by `error:` and the substring — real swiftc, no mocks. The two counterfactuals above show the assertion discriminates.

Checklist: `docs/issues/m0/README.md` #65 ticked in the same commit.

## Blocking

None.

## Should Fix

None.

## Nits

- `.claude/agent-memory/issue-planner/feedback_probe_language_claims.md:39-40` says "`bin/check`'s Linux probe runs 6.2 while the local toolchain is 6.4". `bin/check` has no Linux step (its only Linux mention is the disabled CI's generator jobs); per CLAUDE.md the Linux probe is a manual `swift:6.2-noble` run. Reword to "the repo's Linux probe (`swift:6.2-noble`, run by hand)" so a future planner does not expect the gate to cover it.
- The plan (`docs/plans/issue-65.md`, Test Strategy / Risks) intended the test's doc comment to say that a future toolchain rewording the message is a stale substring, not a remap regression. The committed comment omits that sentence. The helper already prints full stderr on failure, so this is a convenience, not a gap.
