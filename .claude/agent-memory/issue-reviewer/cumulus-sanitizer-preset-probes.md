---
name: cumulus-sanitizer-preset-probes
description: How PR #408 (issue #393, ADR 0065 HTMLSanitizer.comment) was reviewed — standalone swiftc probe of the sanitizer sources, a scratch html5lib oracle for a new preset, citation checks, and what recurred
metadata:
  type: project
---

PR #408 (#393, ADR 0065, the comment sanitizer preset) had no Blocking findings on 2026-12-15.

**Why:** the sanitizer is the XSS boundary; a second preset (and any third) needs the same independent checks, and the in-tree oracle only knows the rich-text grammar.

**How to apply** to the next sanitizer PR (a third preset, #399's use of `.comment`, an allowlist change):

- `Sources/CumulusView/Sanitizer/*.swift` + `Sources/CumulusView/SafeHTML.swift` compile standalone with `swiftc -O` and a scratch `main.swift` (no Vapor, about 30 s). Faster than a scratch test target, and nothing in the tree is touched.
- For a preset the in-tree oracle (`tools/review/sanitizer-oracle/`) does not cover, write a scratch one: dump outputs as JSONL from the standalone probe (corpus inputs plus random splices of corpus slices), parse with html5lib 1.1 in a scratchpad venv, check elements, attributes, schemes and any fixed attribute prefix. Feed it one bad line to prove it can fail. #408: 60,666 outputs, 0 findings.
- Hand inputs worth repeating: author `rel` before a fixed-valued `rel`; repeated `href` both orders; NUL, `&Tab;`, `&NewLine;`, BOM, NBSP in a scheme; quotes inside `title`; `rel`/`target` on a non-`a`; unterminated `<a`.
- Rebuilding a rule table in a different order (dropped rows first, kept after) is only safe if the name sets are disjoint. Check, don't assume.
- Audit-doc citations were all true here (prose-rails sha256s, line numbers, swift-markdown `HTMLFormatter.swift` sha256 fetched from GitHub raw). My own recollection that `visitText` does not escape was wrong: it calls `htmlEscaped()`. Fetch the file, never grade from memory.
- `//host` and `\\host` hrefs pass as "relative" under 0031's link rule. Accepted, not a finding.

Recurred again: the extended ADR's status line not given "extended by NNNN" (convention in 0032, 0046); a follow-up named in the PR body as "not filed"; planner memory left uncommitted in the worktree. See [[cumulus-review-workflow]].
