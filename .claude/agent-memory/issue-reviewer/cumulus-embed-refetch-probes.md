---
name: cumulus-embed-refetch-probes
description: Review of #605 (prose-swift #86, re-fetch empty X/YouTube embeds, compare-and-set on a stored Date) — no Blocking; env-switched mutant recipe, BSON Date equality band, surviving mutants
metadata:
  type: project
---

#605 (prose-swift #86), reviewed 2026-12-21: no Blocking.

- **Env-switched mutants: one build, many runs.** Put every mutant behind
  `ProcessInfo.processInfo.environment["MUT605"] == "n"` in the app sources,
  build once, then loop `MUT605=n swift test --skip-build --filter …`.
  Twenty mutants cost one build plus about 5 s each, against a rebuild per
  mutant. In-place edits were allowed because the request said so; revert
  with `git checkout --` and delete the scratch test.
- **Equality on a stored `Date` in a Mongo filter breaks in a date band.**
  BSON encodes `Int(t * 1000)` and decodes `Double(k) / 1000`; a `Date` read
  back and written into a filter can encode as `k - 1`. Today's dates
  round-trip (0 misses of 80), 2038-02 misses about a third (143 of 400
  claims). cumulus knows (`snappedToBSONMillisecond`, `Model+Write.swift`),
  but that is `package` and not reachable from an app. Whole-second test
  dates never show it. Any app compare-and-set keyed on a Date deserves this
  probe; the robust shape is a range predicate (`<= now - interval`).

**Why:** the tests were written after the code; mutation was the only proof.
Survivors on #86: the job's `isEmpty` guard, the page's re-clean by
`HTMLSanitizer.post` (swap for `SafeHTML(trusted:)` and nothing fails), the
YouTube claim's emptiness predicates, and the scanner's `&` guard.

**How to apply:** for a "second layer" sanitize, plant a hostile record with
`SafeHTML(trusted:)` straight into the collection and print the page slice;
that is the only observation that tells the layers apart. A job that does
not claim stacks one per interval while the worker is down, then all fetch
at once.

Related: [[cumulus-paste-embeds-port-probes]], [[cumulus-source-scan-policy-probes]].
