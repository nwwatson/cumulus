---
name: cumulus-stream-no-store-probes
description: Review notes for PR #574 (#487, every FormOutcome.stream 200 answers Cache-Control no-store) — what to check when a default response header is added to a FormOutcome answer without a new ADR
metadata:
  type: project
---

PR #574 (2026-12-17, "Part of #487") adds `Cache-Control: no-store` in
`FormOutcome.streamResponse`. Read-only review from `git show origin/<branch>:`
and a `git archive` export for `swift format lint --strict`. No Blocking.

**Why:** a default header on an existing answer is the cheap shape of a gap
issue; the faults are in what the note and tests leave out, not in the line.

**How to apply:**

- **A default on an existing answer needs no `/design-api`** when it adds no
  type, method or parameter and the owning ADR gets a dated `*Amended …*`
  note. Check the note against the answer's *every* caller: here the note
  and doc comment said "answers a write", but `Get` takes any
  `AsyncResponseEncodable`, so a `Get` can return `.stream`. The code covered
  it; no test or note did.
- **Absence pins (`headers[.cacheControl].isEmpty`) pass on master.** Grade
  them by the mutant they kill (line moved into `encodeResponse` or the
  shared `redirect(to:for:)`), and list which answers have no pin
  (`.redirect(toExternal:)`, the JSON twin).
- **Two-repo criteria:** "Part of", unticked ledger box with the reason on
  the line is the honest form. Still check the prose-swift follow-up issue
  exists (`gh issue list -R nwwatson/prose-swift --search …`); here it was
  not filed, so the ledger line had no number.
- A PR body saying `bin/check` is "pending a gate slot" is a Should Fix
  while the PR is a draft, Blocking once it is not.

Related: [[cumulus-autosave-json-outcome-probes]], [[cumulus-fresh-db-default-probes]],
[[cumulus-review-workflow]].
