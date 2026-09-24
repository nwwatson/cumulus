---
name: cumulus-codegen-probes
description: How to verify TemplateCodegen / #sourceLocation / compiled-golden claims on CumulusTemplates codegen PRs — the swiftc scratch loop, why -typecheck hides the #fileID warning, the literal-escape holes, and the component-call seams (PR #46)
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
- **Since #7, swiftc negatives live in `SourceLocationTests`** (stub
  runtime + `expectTypeError(in:reportedAt:naming:)`), not in the golden
  tree — a non-compiling `expected.swift` would break the compiled corpus.
  Confirm they *ran* (`swift test --filter SourceLocationTests`, look for
  "started"/"passed", not "skipped") — they are `.enabled(if: swiftcRuns)`.
- **Literal escape holes**: `TemplateCodegen.literal` now escapes `< 0x20`
  and `0x7F` (DEL) — fixed by PR #46's lineage; re-check only if the escape
  table is touched. U+2028/2029/0085/00A0/FEFF are legal in a literal. Check
  `sourceFile` is escaped when interpolated into `#sourceLocation(file: "…")`.
- **Component-call seams (PR #46)**: names and attribute labels are emitted
  verbatim, and `Lexer.takeIdentifier` accepts anything `isLetter ||
  isNumber || _`, so `<Card 1x="y" />` emits `Card(1x: "y")` — a Swift
  *parse* error at the template line rather than a type error. Probe with a
  scratch test calling `TemplateCompiler(source:path:).compile()` and
  printing `.swift`; also probe `<Card></Card>` (must emit no `children:`)
  and `<Card> </Card>` (whitespace is children). Neither has a parser-level
  test; only codegen unit tests and the README claim them.
- `// swift-format-ignore-file` in the generated header is load-bearing
  (lint of `Tests/` is recursive); confirm hand-written files in the same
  directory do not carry it.
- **Does a `SourceLocationTests` case prove *its own* pragma?** (PR #87,
  #65.) Print the generated Swift from the scratch package, then run two
  counterfactuals through `swiftc -typecheck` with the suite's stub
  runtime: `sed 's/line: 5)/line: 2)/'` (arm pragma carrying the parent's
  line) and delete the pragma pair (`awk 'NR==a||NR==b{next}1'` — check
  the row numbers with `grep -n ""` first, an off-by-one removes the
  statement instead). Both must move the diagnostic off `file:<line>:`.
  The `swift:6.2-noble` image is pulled locally; the same files re-run
  there in seconds and pin the Linux wording. `bin/check` has no Linux
  step — a claim that "the gate's Linux probe" covers something is wrong.
- zsh trap in probe one-liners: `echo =====` is `=cmd` expansion ("====
  not found") and aborts the chain; quote it or use `-----`.
- **"Pin swiftc wording" chores (PR #93 for #90, clean, 2026-09-24).**
  Four checks settle them in minutes: (1) `swift test --filter
  SourceLocationTests` and count "passed" lines against the new test
  count — the trait skips silently; (2) regenerate each shape with
  `.build/debug/cumulus-template-compiler X.html X.swift posts/show.html`
  and `cat -n` it to confirm the *pragma placement* the doc comment
  claims (the `@layout` `Slot` collision really is after
  `#sourceLocation()`; the component body really is inside the tag's
  pragma); (3) `git diff master...HEAD --stat -- Sources docs/adr
  Tests/*/Goldens Tests/CumulusViewTests/CompiledGoldens` must be empty;
  (4) the PR body must quote both toolchains' transcripts and every
  `naming:` substring must be a subset of both. `reportedAt:` prefixes
  cannot be vacuous — `expectTypeError` needs prefix + `error:` +
  substring on one line — so a "header line" pin is a real pragma pin
  by construction. Remember the CLI product writes `posts.show.html`
  where the in-process compiler the test uses writes `posts/show.html`;
  the transcript and the test prefix legitimately differ there.

- **Join-pin tests (#94): mutate the join, not the test.** For a test that
  claims to pin the fork/join (`@if`/`@else`, `@switch` arms) run four
  one-line `sed` mutants on `TemplateCodegen.swift` and `git checkout --`
  between each: `.switch` adopts `entry` instead of `body`; `switchJoin =
  switchJoin ?? arm` (first arm wins); `switchJoin = arm` (last arm wins);
  `insideSwitch ? switchEntry : context` -> `context` (sequential). The
  sequential one is an *equivalent* mutant (outer `context` never advances
  inside a switch) and the raw edit trips warnings-as-errors on the unused
  `let` — keep it referenced with `(switchEntry, context).1`. A two-arm
  refuse/accept pair for `@children` is blind to exactly one of
  first-arm/last-arm wins, whichever arm is the in-content one;
  `switchArmsAreJoined` (` href="` vs ` href=`) catches both because its
  refusal needs the *union*. Report the blind spot as Should Fix and name
  the swapped-order assertion that closes it.

**Why:** the review's value here is in the seams the plan could not test
before the code existed; PR #39's code was correct and the findings were
all at these seams (DEL, unescaped path, risk not filed on #10). PR #46 was
likewise clean, with the only findings at the identifier-passthrough seam
and in process (follow-up announced, not filed).

**How to apply:** run the probes above in the scratchpad on any PR
touching `TemplateCodegen`, the `.swift` golden stage, or
`CompiledGoldens/`. Related: [[cumulus-review-workflow]],
[[golden-review-verification]], [[cumulus-position-arithmetic]].
