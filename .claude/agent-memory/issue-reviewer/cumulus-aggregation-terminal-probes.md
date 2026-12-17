---
name: cumulus-aggregation-terminal-probes
description: PR #492 (#480, ADR 0076 count(groupedBy:per:on:), DateBucketCounts.filled, countDistinct) review — no Blocking; mongosh pipeline probe replaces source mutants, TZ runs, 6.2 overload-replica wording check
metadata:
  type: project
---

PR #492 (#480, ADR 0076, 2026-12-16): no Blocking. Fixed-shape aggregation
terminals in `Query+Terminals.swift` plus `DateBucketCounts.swift`.

**Why:** #455/#456/#461 build on these, and more count terminals may follow
the same pattern.

**How to apply:** for any new aggregation terminal:

- **The `package` pipeline accessor is a second copy of the stage list**, not
  what `buildAggregate` sends (only stage bodies are shared; same as
  `groupPipeline`). The shape test therefore cannot catch a stage dropped
  from the terminal. Check that an integration test fails for each dropped
  stage: filter, `$ne: null` (null `_id` fails to decode as `Date`), `$sort`.
- **mongosh probe instead of a source mutant** (about 2 s, no build): write
  the documented pipelines into a `.js` file, run against a private database
  (`getSiblingDB('cumulus_review_<n>_probe')`, drop it at the end). Run the
  unsorted pipeline 20 times to see whether group order ever comes out
  ascending by chance (it did not; two orders seen), and
  `explain().aggregate` then grep `"stage":"…"` for `IXSCAN` to back an
  "uses the model's indexes" criterion.
- **UTC claims:** `TZ=America/Los_Angeles` and `TZ=Pacific/Kiritimati swift
  test --skip-build --filter …` are cheap and settle "never the machine's
  zone".
- **Compile-fail wording on 6.2 without a container build:** a 15-line
  standalone replica of the overload set, `docker run --rm -v dir:/lin:ro
  swift:6.2-noble swiftc -typecheck`, shows the diagnostic in seconds. A
  `--filter DateBucket` container run does not match the camelCase
  `dateBucket…DoesNotCompile` test, so "passed in the container" may not
  include the compile-fail case.
- A missing and an explicit-null group key collapse into one `_id: null`
  group in the pair pipeline; the `///` did not say so (non-blocking).
- Recurring: PR body described the pipeline order wrongly while code and ADR
  agreed; planner memory left uncommitted in the worktree; local draft files
  under `docs/issues/m5/` lag the GitHub issues (check `gh issue view`).
- Shared machine: heavy runs go through `.m5-gate/run-gated.sh <n>` with a
  per-issue `CUMULUS_TEST_MONGO_URL` database.

Related: [[cumulus-query-builder-probes]], [[cumulus-update-all-batches-probes]].
