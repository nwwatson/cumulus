---
name: cumulus-sanitizer-attachment-probes
description: How PR #494 (issue #443, ADR 0075 attachments, tables, RichText) was reviewed — two-commit standalone swiftc differential for "preset X is byte-for-byte unchanged", RichText invariants, probe false positives, and the non-blocking gaps found
metadata:
  type: project
---

PR #494 (#443, ADR 0075: `attachments:` knob, tables kept, `RichText`) had no Blocking findings on 2026-12-16.

**Why:** an allowlist widening claims "the other presets do not change"; the in-tree tests pin that on a handful of literals, so it needs an independent differential. Extends [[cumulus-sanitizer-preset-probes]].

**How to apply** to the next sanitizer or `RichText` change:

- **Two-commit differential.** `git archive <base> Sources/CumulusView | tar -x` and the same for HEAD into the scratchpad, then `swiftc -O -swift-version 6 -package-name cumulus` each with a shared `main.swift` (must be named `main.swift`; `-package-name` is required since `HTMLBuffer` uses `package`). The whole module compiles standalone now, `RichText` included, in a few seconds. Dump JSONL per input, diff in Python. 70,767 inputs ran in about 10 s.
- Inputs: corpus `input` fields, fidelity inputs, random splices of fragments, and structured well-formed elements with random attribute subsets. Drop strings with lone surrogates before `JSONDecoder` reads them.
- For "unchanged except feature F", filter inputs by a tag regex for F (`</?(table|…)[\s/>]`) and require zero differences outside it.
- `RichText` invariants worth asserting on sanitizer output: nil closure leaves no `<action-text-attachment`; `attachments(in:)` count equals the element count; `editorHTML` `.unchanged` is byte-identical; `editorHTML` with hostile `.file`/`.content` values sanitizes back to the stored bytes.
- **Probe traps.** Search for `<action-text-attachment`, never the bare name: the name survives as plain text. An `editorHTML` round-trip only holds when `.file` passes the element's own `filename`/`filesize`, because those are kept attributes; a probe passing other values reports thousands of false failures.

Non-blocking gaps reported, to look for again:

- Content skipped inside an attachment element is unreported by `removals(in:)`, including an unterminated element that swallows the rest of the body (ADR-conformant, risky for Markdown writers #463/#464).
- `editorHTML`'s doc comment says a save "drops all that this added"; false for `filename`/`filesize`.
- Lexxy saves always report `content`/`previewable`/`url`/`data-direct-upload-id` removals (matters for #255 if removals are shown to writers).
- A kinds set holding only invalid names behaves as kinds off (text kept), not as a valid set (content dropped).

Recurred: a downstream prose-swift follow-up named only in the PR body with no issue or ledger box. See [[cumulus-review-workflow]].
