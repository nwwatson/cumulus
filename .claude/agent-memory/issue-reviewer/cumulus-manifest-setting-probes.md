---
name: cumulus-manifest-setting-probes
description: How to review a Package.swift swiftSettings/policy PR (PR #85 / #62 warnings-as-errors) — dump-package count, plant-a-warning negative probe, zsh pipestatus trap, what was and was not reproduced
metadata:
  type: project
---

PR #85 (#62, `treatAllWarnings(as: .error)` on all 17 non-plugin targets)
was clean. Recipe for the next manifest-setting PR:

- `swift package dump-package | grep -c <setting>` must equal the number of
  non-plugin targets (`.plugin` takes no `swiftSettings`; `Package.init`
  has none either, so "per target via a shared `let`" is the only spelling).
- `git diff master...HEAD -- Package.resolved` must be empty; a setting
  resolves nothing.
- Negative probe: drop `func zz() { let unused = 1 }` into
  `Sources/CumulusCore/ZZReviewProbe.swift`, `swift build --target
  CumulusCore`, expect `error: initialization of immutable value`, delete,
  rebuild, `git status --short` empty. Same scratch-then-delete pattern as
  [[cumulus-review-workflow]].
- zsh: `${pipestatus[1]}` (lowercase), not `PIPESTATUS`, or the build exit
  code prints empty.
- Root `Package.swift` is outside the gate's lint paths; run `swift format
  lint --strict Package.swift Sources/cumulus/AppTemplate/Package.swift`
  yourself.
- The `swift:6.2-noble` build is a multi-minute Vapor compile; I did not
  reproduce it and said so — the PR body's record was accepted as the
  evidence.

**Why:** the build being the test means the only evidence is empirical;
without the planted-warning probe a reviewer is trusting the PR body.

**How to apply:** any PR touching `swiftSettings`, `unsafeFlags`, or the
generated app's manifest. The generated app deliberately carries no
warnings-as-errors (#62 DX decision, comment in AppTemplate/Package.swift)
— do not ask for it.

Related: [[cumulus-review-workflow]], [[cumulus-generator-probes]].
