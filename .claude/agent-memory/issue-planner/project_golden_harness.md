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

Update-mode rule (landed in PR #67, `GoldenRunner.update` has an
`if !output.hasErrors` guard — verify before relying on it): a fixture with
any `error:` diagnostic is *diagnostic-only* — update mode writes
`expected.diagnostics` and creates or rewrites no stage file; a fixture that
only *warns* compiles and pins every stage beside its diagnostics. Update
mode never deletes a stage file.

Check-mode asymmetry (verified by code reading 2026-09-22, out of scope for
#36, follow-up recommended in that plan's amendments): check mode's "the
compiler reported errors, so the stage produced nothing" failure fires only
when `output.stages[stage]` is nil. `GoldenCompiler.produce` re-runs the
lexer (`.tokens`) and lexer+parser (`.ast`) independently of the driver;
`.swift` is the driver's output. So **check mode flags a stale stage file
iff it is at or after the rejecting stage, and silently compares the stages
before it** — lexer-rejected: all flagged; parser-rejected: `tokens`
compared, `ast`/`swift` flagged; codegen-rejected: `tokens`/`ast` compared,
`swift` flagged. A silently-compared stale file passes while it matches,
says "output changed" once it drifts, and update mode will not rewrite it —
only `rm` fixes it. A plan that converts a passing fixture into a rejected
one must tell the implementer to delete those files by hand. Do not plan a
test that pins this behaviour; it is a gap, not a contract. Describe it by
stage position, never as "flags swift, compares tokens/ast" — that is only
the codegen row and was flagged as imprecise in #67 review.

`LexerFullSyntaxTests` (token kinds) and `ParserFullSyntaxTests` (trees) both
hand-pin the four ADR-0004 golden inputs (`layout-basic/{input,layouts/public}.html`,
`component-children/{input,components/card}.html` after #47/#74) read via
`GoldenCorpus.goldens`; a plan that moves those goldens must reconcile both
suites (path string + parser test title), and the compiled corpus copies in
`Tests/CumulusViewTests/CompiledGoldens/` (dotted name = path,
`goldenPath(for:)` maps dots after the first to `/`, `expectedMirroredCount`
pinned) plus `CompiledGoldenTests.companionGoldenPath`.

Companion naming (post-#47, #74 planned 2026-09-23): a companion one directory
below its fixture is compiled by its *fixture-relative* view path, so
`components/` and `layouts/` companions derive `Card` / `Layouts.Public`
natively and the corpus needs no aliases. The *flat* companion path
(`<fixture>/<stem>` → `FixtureStem`) is exercised only by
`GoldenHarnessFixtures/companion/part.html`, which must stay flat. Moving a
companion changes exactly its `expected.swift` (header, struct name, pragma
paths); `.tokens`/`.ast` carry no path — checksum them before/after as the
tripwire. Watch for issue acceptance criteria like "no `ComponentChildren*`
name remains": the *primary* fixture types (`ComponentChildren`) legitimately
match such globs — flag and narrow the reading in Understanding.

Linux proof for golden/corpus moves: `swift:6.2-noble` container with the
repo *cloned onto the container filesystem* (`git config --global --add
safe.directory /src` first), never a `-v` bind mount of the macOS checkout;
record it in the PR body as the implementer's run (PR #73 precedent).

The `.html` stage stays `nil` **permanently** (the #10 plan, 2026-09-17,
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
