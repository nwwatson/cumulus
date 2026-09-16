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

**ADR amendment form (decided 2026-09-16, issue #5 Amendment 5):**
`docs/adr/README.md` says accepted records are never edited and defines no
dated-addendum section. When a reviewer asks for an "addendum to ADR
000N", plan a *new* record `000M-<slug>.md` whose status line reads
`accepted · <date> · extends 000N (does not supersede it)`, transcribed by
the implementer with the paragraph given verbatim in the plan — no
`/design-api` when it records a restriction the compiler already enforces
and adds no syntax, type or signature. Compiler *refusals* of
already-expressible markup were repeatedly ruled "covered by 0002's escaping
policy, no ADR" at plan gates; the line was crossed only when a refusal
reshaped a correct Prose view.
