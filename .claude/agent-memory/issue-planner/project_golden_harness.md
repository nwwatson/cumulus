---
name: cumulus-golden-harness-contract
description: Rules the template-compiler golden harness enforces — PENDING fixtures, stage seam, update mode — that constrain any lexer/parser/codegen plan
metadata:
  type: project
---

`Tests/CumulusTemplatesTests/GoldenHarness/` enforces contracts a plan must
respect: a fixture must pin at least one expectation; a fixture marked
`PENDING` (waiting on an unlanded stage, e.g. ADR-0004 slot fixtures waiting
on #6/#7) must pin *none*, and the harness fails it if it does; diagnostics
are the shared failure channel (a fixture either compiles clean or has
`expected.diagnostics`, never both). New stages plug in by adding a
`GoldenStage` case plus a `GoldenCompiler.produce` branch.

Quirk to plan around: `GoldenRunner.update` writes *every* stage that
produced output before the throw, so a fixture rejected at codegen (lexer
and parser succeed) gets `expected.tokens`/`expected.ast` written beside
`expected.diagnostics` in update mode. The corpus convention is
diagnostics-only for `diagnostic-*` fixtures; plans must tell the
implementer to delete the extra files by hand (check mode passes either
way). The `.html` stage stays `nil` until #10, so "golden proof of rendered
output" means `expected.swift` + a verbatim copy in
`Tests/CumulusViewTests/CompiledGoldens/` with an inline render test.

**Why:** The harness exists so downstream compiler issues cannot drift from
locked syntax; blessing output for a stage that does not exist would pin
nonsense.

**How to apply:** When a plan changes token/error *formatting*, it must also
regenerate `Goldens/*/expected.*` AND the self-test fixtures under
`GoldenHarnessFixtures/` — and must not "helpfully" un-PEND a fixture whose
stage has not landed. Sequence format changes before behavior changes so the
two diffs stay separable. Related: [[cumulus-project-shape]].
