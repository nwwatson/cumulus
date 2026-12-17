---
name: cumulus-readonly-fields-probes
description: Post-merge review of PR #374 (#366, ADR 0061 readonlyFields) — the unannotated-declaration near-miss that silently disables the feature, the mutant set that the suite kills, and the probes that came back clean
metadata:
  type: project
---

PR #374 (#366, ADR 0061, reviewed post-merge 2026-12-12): no Blocking, one
strong Should Fix.

**Why:** `readonlyFields` guards mail-sending claims in Prose (Post, Newsletter);
a silent failure mode means duplicate mass mail, so later ODM requirements
typed as KeyPath arrays need the same check.

- **Near-miss witness, verified by scratch test:** `static let readonlyFields =
  [\Post.claimedAt]` (no annotation, one element or same-typed elements)
  infers `[WritableKeyPath<Post, Date?>]`, does not witness the
  `[PartialKeyPath<Self>]` requirement, compiles with no diagnostic under
  warnings-as-errors (the conformance comes from the `@Model` extension
  macro), and `save` overwrites the claim. `indexes` / `validations` do not
  have this hole (`[Index<M>]` infers exactly). Any future protocol
  requirement typed `[PartialKeyPath<Self>]` with a default has it; the fix
  is a `@Model` macro diagnostic on a same-named member without the exact
  annotation.
- **Mutants the suite kills (run in a scratch worktree, ~15 s each after the
  first build):** always-`replaceOne`; keep the model's value in `$literal`;
  drop `$literal`; drop the `_id` guard. Not pinned: an unchanged save on the
  pipeline path (matched 1, modified 0) — probe passes.
- **Clean probes:** 150-round claim-vs-3-stale-saves race lost 0; BSON types
  identical to the `replaceOne` path; dictionary keys `$a`, `a.b`, `""`
  accepted by both paths on mongod 8; stored explicit null stays null; a
  whole `@Embedded` value as a readonly field works; a `beforeSave` hook's
  assignment to a readonly field is dropped (documented).
- Readonly fields move to the end of the stored document on every save (key
  order differs from the `replaceOne` path).
- Bad KeyPaths trap at the first `save`, not at boot or `db prepare`, though
  `app.cumulus.models` is available; ADR 0061 §1 chose this.
- "Amended by ADR N" one-line pointers inside an older ADR are established
  practice (0026, 0029, 0041), not a breach of never-edit.

**How to apply:** for #M4 `lovesCount` and any new readonly declaration,
check the annotation is spelt in full; re-run the near-miss scratch model if
the macro gains a diagnostic. Related: [[cumulus-data-macro-probes]],
[[cumulus-query-builder-probes]].
