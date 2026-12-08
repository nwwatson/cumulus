---
name: cumulus-index-force-probes
description: How PR #265 (issue #258, db prepare --force proof index + raw restore) was reviewed — scratch real-Mongo probe recipe for IndexPreparer run-order changes, the shared-live-index ordering hole, and the unpinned properties to look for
metadata:
  type: project
---

PR #265 (issue #258, 2026-12-08) had no Blocking: `--force` builds a
`cumulus_prepare_<name>` proof before dropping, and puts a dropped sparse or
text index back from its raw `listIndexes` document.

**Why:** the preparer's safety lives in its run order, and the PR's tests
covered only the single-replacement paths. Reading the order alone did not
show which corners were real; six scratch probes against the server did, in
one build.

**How to apply — for any later change to `IndexPreparer.Execution.run`:**

- **Probe recipe.** A `ZZScratchProbe<N>.swift` in `Tests/CumulusDataTests`
  with its own `@Model("zz<N>_*")` types, a copy of the `withCollection`
  helper (it is `private` in `IndexIntegrationTests.swift`), and `print` of
  `report.lines` plus raw `listIndexes` before and after. Run with
  `swift test --filter "ZZScratchProbe<N>|IndexIntegrationTests|IndexPlanTests|TextSearchIntegrationTests|IndexTests"`
  (about two minutes warm). Delete the file, check `git status`, and check
  no `zz<N>_*` collection is left in `cumulus_test`.
- **`Document` literals with mixed value types do not compile** (`["locale":
  "en", "strength": 2]`): build nested documents by subscript assignment.
- **Shapes worth feeding every time:** two declarations sharing one live
  index in both declaration orders; two provable replacements with the
  second refused; a proof that passes followed by a create refused for
  another reason (an undeclared same-keys index under another name gives
  code 85); a leftover proof plus a real conflict; a refusal on the second
  of two collections; a live index with `hidden`, `collation` and a partial
  filter for restore fidelity.

**What the review found:**

- **Shared live index, name-matching declaration first.** Declared
  `[Index(\.b), Index(\.a, unique: true, sparse: true)]` over a hand-named
  live `b_1 { a: 1 }` with duplicate `a`: the first create takes the name,
  the second is refused, the put-back fails with code 86, and no index
  covers `a`. The PR's `lost` test used the other order, where an equivalent
  index ends up in place. Filed as Should Fix (a hand-named index is
  required); the fix is to run the name-matching replacement last.
- **Unpinned properties.** No PR test reached `dropProofs()` with a proof
  outstanding, and none had two provable replacements on one collection, so
  "all proofs before any drop" was indistinguishable from per-replacement
  proving. Both behaved correctly under probe.
- **Doc absolutes.** "Nothing on that collection has been dropped" ignores
  step 1's `--prune` and leftover-proof drops. Version claims named 8.2.6 as
  what tests, compose and CI use; they pin floating `mongo:8`, and the
  repo's `docker-compose.yml` runs `mongodb-atlas-local:8.0`.

Related: [[cumulus-risk-probe-transcript-review]] (the #214 probe that found
this gap), [[cumulus-database-boot-probes]], [[cumulus-review-workflow]].
