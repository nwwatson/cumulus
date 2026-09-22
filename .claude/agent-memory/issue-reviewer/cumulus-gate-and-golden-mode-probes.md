---
name: cumulus-gate-and-golden-mode-probes
description: How to prove golden drift detection, the CUMULUS_UPDATE_GOLDENS guard, and update-mode withholding empirically (PR #61 / #67), the filter names that match, the stale-stage-file blind spot, and the atlas-local runner-binary probe
metadata:
  type: project
---

Recipe for any PR touching `bin/check`, `ci.yml`, or golden-mode plumbing
(verified 2026-09-22 on PR #61, extended on PR #67):

- `swift test --filter "Golden files"` matches nothing — filter on the type
  name: `--filter CumulusTemplatesTests.GoldenTests`,
  `--filter CompiledGoldenParityTests`, `--filter GoldenHarnessTests`. Build
  first (`swift build --build-tests`) in a fresh worktree or `--skip-build`
  finds no tests.
- Drift probe: `printf '\n// DRIFT\n' >> Goldens/<fixture>/expected.swift`,
  run, expect `output changed.` + exit 1; the parity suite fails the same
  file too. Compiled copies are kebab-case
  (`CompiledGoldens/codegen-attribute-interpolation.swift`), not the
  PascalCase struct name — writing to a wrong name silently creates a stray
  untracked file.
- **Update-mode withhold (since #67 / issue #36):** `GoldenRunner.update`
  writes stage files only when `!output.hasErrors`; rejected fixtures get
  `expected.diagnostics` only, warning-only fixtures still pin every stage,
  nothing is ever deleted. Before #67 an update run left ~46 stray
  `expected.tokens`/`expected.ast` under `diagnostic-*`; clean with
  `git clean -f -- Tests/CumulusTemplatesTests/Goldens` if reviewing an
  older branch.
- **Blind spot to re-check on any harness PR:** `GoldenCompiler.produce`
  re-runs lexer/parser independently of the driver, so for a
  codegen-rejected fixture `output.stages[.tokens]`/`[.ast]` are non-nil.
  Consequence (probed on #67 with a scratch test): a *matching* stale
  `expected.tokens` beside a rejected fixture passes check silently; once
  it drifts, check fails with `output changed.` and update mode will not
  rewrite it — `rm` is the only exit (probed: after `rm`, check and
  update are both clean). Precise rule: check flags a stage iff `produce`
  returned nil for it — the rejecting stage and everything after — and
  silently compares the stages before it. So beside a *parser*-rejected
  fixture a stale `expected.ast` IS flagged and only `expected.tokens` is
  silent; beside a codegen-rejected one both are silent. Docs that state
  the codegen case as the general rule are over-general in the safe
  direction. Check-mode change was out of scope for #36; follow-up
  recommended in the plan amendment, with the user, not filed as of
  2026-09-22.
- Scratch-test probe shape that works: a `ZZScratchProbe.swift` in
  `Tests/CumulusTemplatesTests/` using `GoldenCorpus.harnessFixtures`,
  `GoldenRunner.compile/check/update` on a temp copy, `print("PROBE …")`,
  `swift test --skip-build --filter ZZScratchProbe | grep PROBE`, then `rm`
  and `git status --porcelain`. Under 10s after the first build.
- The `bin/check` guard fires on any non-empty value (`=0` too); harness
  only blesses on `== "1"`. CI-side mirror of the guard can only trip on an
  `env:` block in ci.yml itself — theatre, accepted as twin-rule hygiene.
- `mongodb/mongodb-atlas-local:8.0` entrypoint is `/usr/local/bin/runner
  server` (Go). `docker run --rm --entrypoint sh <image> -c 'grep -a -o
  ... /usr/local/bin/runner'` (no `strings`/`which` in the image) finds one
  `/docker-entrypoint-initdb.d` reference and a bundled `/usr/bin/mongosh`
  — `.js` plausible, `.sh` still unevidenced. Round 2 raised the README's
  unhedged `.sh` claim as Should Fix; check whether it was hedged before
  trusting `init/README.md` or the compose comment.
- Round-2 pass on #61 (2026-09-22, `ccb0408`): still clean. Gate at HEAD =
  419 tests / 7 binaries / **2** skips (the commit body says 6 — count `➜`
  lines yourself). Empty-but-exported `CUMULUS_UPDATE_GOLDENS=` passes
  the guard (`-n`), which is fine because the harness ignores it too.
- #67 (issue #36): `2f8f0f4` clean on all four criteria with one Should
  Fix (the doc overstatement above); `c0a7b5a` discharged it with prose
  only — pass 2 mergeable, no test added by agreement (pinning the gap
  would enshrine it). `ParserFullSyntaxTests` and the
  `Lexer full syntax` suite in `LexerTests.swift` both hand-pin
  `layout-basic`/`component-children` beside their goldens on purpose —
  duplication, not contradiction.
- GitHub env-var reality check for "mirror" wording: `vars.*`/secrets are
  never auto-exported; only `env:` blocks, a prior step's `$GITHUB_ENV`,
  a container image `ENV`, or a self-hosted runner's process env can set
  a bare variable. On GitHub-hosted runners with official actions, the
  ci.yml guard can only trip on an `env:` edit to ci.yml — but that *is*
  one real thing it enforces, so do not let a comment call it pure
  documentation either.

**Why:** the reviewer must not accept "drift detection already exists" or
"check mode will flag it" on the PR's say-so; the perturbation is the proof
and it takes under a minute.

**How to apply:** any gate/harness PR; also whenever a PR body claims a
guard was "proven in both directions"; also whenever a README describes what
check mode does with a file — probe the matching-stale case, not just the
drifted one. Related: [[golden-review-verification]],
[[cumulus-review-workflow]].
