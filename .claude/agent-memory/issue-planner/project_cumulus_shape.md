---
name: cumulus-project-shape
description: How cumulus organizes work — M0 template-compiler critical path, issue dependency chain, and where the authoritative docs live
metadata:
  type: project
---

Cumulus work is organized as a milestone ladder (PRD §5, M0–M5) with one GitHub
epic per milestone; only the current milestone is expanded into issues
(docs/PLAN.md). The M0 expansion ledger — proposed complexity, dependency
order, and the cross-reference repairs applied to filed issues — lives at
`docs/issues/m0/README.md` and is the fastest way to learn what an issue
depends on and why it was sized the way it was.

**Why:** M0 is the template compiler (lexer #2 → parser #3 → render runtime
#14 → codegen #4 → escaping #5 → diagnostics #8 → layouts #6 → components #7
→ plugin #10), named in PRD §6 as the critical path; every other milestone
renders through it.

**How to apply:** Before planning any `area:templates` issue, read
`docs/issues/m0/README.md` for the dependency row, then the ADRs
(0002 syntax, 0004 slots) — the issue bodies alone are stale on
cross-references. Prose Rails app for port/gap work is at
`~/Projects/full-stack-vapor/prose-rails`. Related: [[cumulus-golden-harness-contract]].
