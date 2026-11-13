# Review: PR #185 (issue #180), head `54e6072`

Reviewed by the `issue-reviewer` agent against issue #180's acceptance
criteria (the contract), with `docs/plans/issue-180.md` as context only.

**Verdict: no Blocking findings. All six acceptance criteria are met.**

## Acceptance Criteria

- [x] **Exit test in the `RequestLocalTests.readingOutsideAScopeTraps` shape, calling `Predicate<M>.path(_:)` through an optional embedded value** — `Tests/CumulusDataTests/PredicateTrapTests.swift:21-32`, `pathThroughAnOptionalEmbeddedTraps` calls `Predicate<Pot>.path(\Pot.glaze?.colour)` where `glaze: Glaze?` is an `@Embedded`. A second test (`:34-45`) reaches the same trap through the public `==` operator.
- [x] **Asserts model name and `has no stored field for`; not the KeyPath rendering** — one contiguous substring, `"Pot has no stored field for"` (`:28`, `:41`), which stops before the rendering. The assertion sits under `#if DEBUG`, as the owner's issue comment offered and the plan approval accepted.
- [x] **Stale "no death tests" comments corrected** — `IndexTests.swift:172-174`, `DatabaseTests.swift:227-230`, plus the approved third in `QueryTests.swift:33-34`. `grep -rni "death test" Tests Sources` now prints nothing. The new wording is accurate: it says those traps are still unpinned.
- [x] **No behaviour change in `Predicate.swift`; ADR 0021 not amended** — the diff there is three `///` lines only (`:31-33`), and `docs/adr/` is absent from the diff. The new doc sentence matches ADR 0021 line 13.
- [x] **Closing PR body names the pinning test** — it names `PredicateTrapTests.pathThroughAnOptionalEmbeddedTraps` with file and suite, and has `Closes #180`.
- [x] **`bin/check` passes; the new test runs without MongoDB** — `bin/check` passed on macOS (orchestrator's run; the reviewer did not repeat it). The suite was run with `CUMULUS_TEST_MONGO_URL=mongodb://127.0.0.1:1/none` and both tests passed; neither opens a connection.

## Blocking

None.

## Non-blocking (Should Fix)

1. **The follow-up named in the PR body is not filed.** The body says the debug-only caveat on `Index.init`, `Index.text`, `Query.text` and `Request.db` "is left for a follow-up". No open issue covers it, and `docs/issues/m1/README.md` has no box for it. Either file it and add the box, or reword the PR body to say none is planned.
2. **The same unqualified claim survives in the file this PR edited.** The type-level doc on `Predicate` (`Sources/CumulusData/Predicate.swift:17-19`) still says a non-stored KeyPath "traps naming the model (ADR 0013 §2)", fifteen lines above the sentence that was qualified. It is public documentation, while `path(_:)` is internal. Outside the AC; add it to the follow-up in item 1 or fix it here.

## Notes

- **The tests pin the source, not just themselves.** In a `git archive` scratch copy, three source mutants each failed both tests:
  - Replacing the `preconditionFailure` with a `return` failed with "expected exit status .failure, but .exitCode(EXIT_SUCCESS)".
  - Rewording the prefix failed on the `contains` line.
  - Replacing `\(M.self)` with a literal also failed. The KeyPath rendering (`\Pot.glaze?.colour?`) contains "Pot" too, so two separate `contains` checks would have passed this mutant; the single contiguous string is the right choice.
- **Not verified: the `#else _ = result` branch.** Nothing in the gate builds tests with `-c release`, so that branch has never been compiled in this repo. The plan probed the shape only in a scratch package.
- **Not verified: Linux on this branch.** The `swift:6.2-noble` container was not run on this branch. The PR body says so. The test file differs from the one probed during planning only by its comment, so the risk is low.
- Lint is clean on the five touched Swift files (`swift format lint --strict`).
- The planner's agent-memory additions agree with what was observed.
- Nits: none.
