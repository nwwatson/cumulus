---
name: cumulus-golden-harness-contract
description: Rules the template-compiler golden harness enforces — PENDING fixtures, stage seam, update-mode diagnostic-only rule, filter spelling, safe probe — that constrain any lexer/parser/codegen plan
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

Update-mode rule (decided in the #36 plan, 2026-09-22 — verify
`GoldenRunner.update` has the `if !output.hasErrors` guard before relying on
it): a fixture with any `error:` diagnostic is *diagnostic-only* — update mode
writes `expected.diagnostics` and creates no stage file; a fixture that only
*warns* compiles and pins every stage beside its diagnostics. Update mode
never deletes a stage file. Until that guard is on master, `update` writes
every stage `produce` returns (lexer/parser re-run independently of the
driver), so a codegen-rejected fixture gets `expected.tokens`/`expected.ast`
and plans must tell the implementer to delete them by hand (check mode passes
either way). Measured 2026-09-22: 46 stray files across 33 of 44
`diagnostic-*` fixtures from one update run; only lexer-rejected ones stay
clean. The `.html` stage stays `nil` **permanently** (the #10 plan, 2026-09-17,
kept it so: rendering needs the plugin, and the proof of rendered output is
`expected.swift` + a verbatim copy in `Tests/CumulusViewTests/CompiledGoldens/`
with an inline render test, plus `CumulusFixturesTests` once #10 lands). Do
not plan an `expected.html` corpus without a named need.

Cheap, safe probe for update-mode behaviour: `CUMULUS_UPDATE_GOLDENS=1 swift
test --skip-build --filter CumulusTemplatesTests.GoldenTests`, then `git status
--porcelain`, then `git clean -fq -- Tests/CumulusTemplatesTests/Goldens`
(cold worktree build ≈85s). The filter must be the type name:
`--filter "Golden files"` (the suite display name, as an older plan wrote it)
matches nothing and exits 0 with "No matching test cases were run".
`GoldenTests` iterates `Goldens/` only — `GoldenHarnessFixtures/` are reached
solely by `GoldenHarnessTests`, so a corpus update run never touches them.

The harness passes `<fixture>.html` as the template path, and #10's
`TemplateCompiler` parameters (`pragmaFile`, `diagnosticsFile`) default to
`path`, so plugin-side naming policy never moves a golden — a golden that
moves under a plugin/tool change is a false positive.

**Why:** The harness exists so downstream compiler issues cannot drift from
locked syntax; blessing output for a stage that does not exist would pin
nonsense.

**How to apply:** When a plan changes token/error *formatting*, it must also
regenerate `Goldens/*/expected.*` AND the self-test fixtures under
`GoldenHarnessFixtures/` — and must not "helpfully" un-PEND a fixture whose
stage has not landed. Sequence format changes before behavior changes so the
two diffs stay separable. Related: [[cumulus-project-shape]],
[[cumulus-build-plugin-facts]].
