---
name: cumulus-gate-and-golden-mode-probes
description: How to prove golden drift detection and the CUMULUS_UPDATE_GOLDENS guard empirically (PR #61 / issue #15), the filter names that actually match, and the update-mode cleanup trap
metadata:
  type: project
---

Recipe for any PR touching `bin/check`, `ci.yml`, or golden-mode plumbing
(verified 2026-09-22 on PR #61):

- `swift test --filter "Golden files"` matches nothing — filter on the type
  name: `--filter CumulusTemplatesTests.GoldenTests` and
  `--filter CompiledGoldenParityTests`. Build first (`swift build
  --build-tests`) in a fresh worktree or `--skip-build` finds no tests.
- Drift probe: `printf '\n// DRIFT\n' >> Goldens/<fixture>/expected.swift`,
  run, expect `output changed.` + exit 1; the parity suite fails the same
  file too. Compiled copies are kebab-case
  (`CompiledGoldens/codegen-attribute-interpolation.swift`), not the
  PascalCase struct name — writing to a wrong name silently creates a stray
  untracked file.
- **Update-mode trap:** `CUMULUS_UPDATE_GOLDENS=1 swift test` passes green
  and creates ~42 untracked `expected.tokens`/`expected.ast` files under
  every `diagnostic-*` fixture (#36). Clean with
  `git clean -f -- Tests/CumulusTemplatesTests/Goldens` and re-check status.
- The `bin/check` guard fires on any non-empty value (`=0` too); harness
  only blesses on `== "1"`. CI-side mirror of the guard can only trip on an
  `env:` block in ci.yml itself — theatre, accepted as twin-rule hygiene.
- `mongodb/mongodb-atlas-local:8.0` entrypoint is a Go `runner`; it does
  reference `/docker-entrypoint-initdb.d` (grep the binary via
  `docker run --rm --entrypoint sh`), `.sh` handling unconfirmed.

**Why:** the reviewer must not accept "drift detection already exists" on
the PR's say-so; the perturbation is the proof and it takes under a minute.

**How to apply:** any gate/harness PR; also whenever a PR body claims a
guard was "proven in both directions". Related:
[[golden-review-verification]], [[cumulus-review-workflow]].
