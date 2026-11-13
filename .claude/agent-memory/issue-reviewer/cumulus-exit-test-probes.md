---
name: cumulus-exit-test-probes
description: How PR #185 (issue #180, PredicateTrapTests exit tests pinning the unresolvable-KeyPath preconditionFailure) was reviewed — three source mutants from a git-archive copy, the contiguous-substring point, and the recurring unfiled doc-comment follow-up
metadata:
  type: project
---

PR #185 (#180, 2026-11-13) was clean: no Blocking.

**Mutant recipe for a "pin the trap" exit test** (git-archive scratch copy,
cold `swift build --build-tests` ~95 s on 6.4, then ~15 s per mutant with
`swift test --filter <Suite>`): (1) replace the `preconditionFailure` with a
`return` — must fail on "expected .failure, got EXIT_SUCCESS"; (2) reword
the stable prefix; (3) replace `\(M.self)` with a literal. Mutant 3 is the
one that needs care: the stdlib KeyPath rendering (`\Pot.glaze?.colour?`)
also contains the model name, so two separate `contains("Pot")` /
`contains("has no stored field for")` checks would pass it. Only a single
contiguous `"<Model> has no stored field for"` substring catches it — check
for that shape on any later trap-message pin.

**Why:** a mutation of the asserted string in the test (what plans
usually do) proves the assertion can fail, not that the source is pinned.

**How to apply:** "runs without MongoDB" is checked by running the filter
with `CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:1/none`. The `#if DEBUG`
stderr gate is the accepted shape (owner's issue comment); its `#else`
branch is never compiled by the gate — say unverified, not Blocking.
"Left for a follow-up" doc-comment sweeps (`Index.init`, `Index.text`,
`Query.text`, `Request.db`, and `Predicate`'s own type-level `///`) were
again not filed as an issue or checklist box — third time; see
[[cumulus-doc-contract-review]] and [[cumulus-review-workflow]].
