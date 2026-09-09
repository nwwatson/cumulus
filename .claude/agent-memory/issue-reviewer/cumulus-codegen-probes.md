---
name: cumulus-codegen-probes
description: How to verify TemplateCodegen / #sourceLocation / compiled-golden claims on CumulusTemplates codegen PRs — the swiftc scratch loop, why -typecheck hides the #fileID warning, and the literal-escape holes to probe
metadata:
  type: project
---

On codegen PRs (#4 lineage: `TemplateCodegen`, `CompiledGoldens/`), the
claims worth probing are about what *swiftc* does with the emitted text, and
`bin/check` alone does not prove them.

- **`bin/check`'s build is usually cached** in a worktree (3 "Compiling"
  lines on PR #39), so "no warnings" from the gate is weak. Strong check:
  `swiftc -typecheck -swift-version 6 -warnings-as-errors
  -strict-concurrency=complete -I .build/arm64-apple-macosx/debug/Modules
  -module-name Probe Tests/CumulusViewTests/CompiledGoldens/*.swift`.
- **`#fileID` collision warning fires only under `swiftc -c`, not
  `-typecheck`.** That is why the #4 plan's `"<fixture>/input.html"` string
  looked fine while planning and warned at build. Probe with two files
  carrying `#sourceLocation(file:)` whose last path component matches,
  compiled with `-c -module-name M`. Confirmed that real view paths
  (`posts/show.html` vs `users/show.html`) collide — #10 must make the
  `file:` last component unique per module.
- **Line-mapping proof**: copy a golden into the scratchpad, strip
  `import CumulusView`, add a 7-line `FakeView.swift` (HTMLBuffer with
  `raw(StaticString)`/`text`, `RenderContext`, `protocol Template:
  Sendable`) plus `Models.swift`, inject a misspelled member, and
  `swiftc -typecheck`. Diagnostics must land on `<fixture>.html:<template
  line>`. Verified: `#sourceLocation` cannot sit between `switch x {` and
  its first `case`, so the first arm is counted, not pragma'd.
- **Literal escape holes**: `TemplateCodegen.literal` escaped `< 0x20` but
  not `0x7F` (DEL), which Swift rejects as "unprintable ASCII character".
  U+2028/2029/0085/00A0/FEFF are legal in a literal. Check any new escape
  table for DEL and for `sourceFile` being interpolated unescaped into
  `#sourceLocation(file: "…")`.
- `// swift-format-ignore-file` in the generated header is load-bearing
  (lint of `Tests/` is recursive); confirm hand-written files in the same
  directory do not carry it.

**Why:** the review's value here is in the seams the plan could not test
before the code existed; PR #39's code was correct and the findings were
all at these seams (DEL, unescaped path, risk not filed on #10).

**How to apply:** run the four probes above in the scratchpad on any PR
touching `TemplateCodegen`, the `.swift` golden stage, or
`CompiledGoldens/`. Related: [[cumulus-review-workflow]],
[[golden-review-verification]], [[cumulus-position-arithmetic]].
