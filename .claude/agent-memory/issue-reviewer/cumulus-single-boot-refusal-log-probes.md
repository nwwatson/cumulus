---
name: cumulus-single-boot-refusal-log-probes
description: How PR #576 (issue #529 — generated Entrypoint no longer re-reports an execute() error Vapor already logged) was reviewed read-only; what to check when a template stops logging or a test counts log lines
metadata:
  type: project
---

PR #576 (#529, 2026-12-17): code clean; one process Blocking (gated generator
run and `bin/check` still "pending a gate slot" in a draft PR body) and one
Should Fix (prose-swift follow-up box added to the ledger but the issue not
filed, so the box has no `nwwatson/prose-swift#N`).

**Why:** a PR that deletes a log call is only safe if every path was logged
elsewhere, and a text-pin test cannot show the line count changed.

**How to apply:**

- "Vapor already reports it" is checked at the template's version floor, not
  only the resolved version: the vapor checkout has all tags, so
  `git -C .build/checkouts/vapor show 4.106.0:Sources/Vapor/Application.swift`
  works. `execute()` has had the report-and-rethrow body since at least 4.92.0.
- For exactly-once count assertions, open the error's `description` and count
  the needle in one line. Cumulus refusal texts name their setting twice (once
  in the fault, once in the remedy line), so the bare setting name counts 2.
- A template-text test that forbids `report(error` after a split does not see
  a second line written with `logger.warning` or `print`; only the gated
  count does. Say which test carries the behaviour, and treat an unrun gated
  test as the missing proof.
- A read-only review can still lint: `git archive <branch> Sources Tests | tar
  -x` into the scratchpad, copy the branch's `.swift-format` beside it, then
  `swift format lint --strict -r Sources Tests`.
- Pre-existing, unfiled: a plain boot error logs at `warning`, so a log level
  above that exits 1 with no line at all.

Related: [[cumulus-log-delivery-boot-probes]], [[cumulus-generator-probes]],
[[cumulus-review-workflow]].
