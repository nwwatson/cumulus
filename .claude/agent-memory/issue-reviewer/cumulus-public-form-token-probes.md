---
name: cumulus-public-form-token-probes
description: How PR #325 (issue #302, ADR 0041 decisions 3-6 — public form tokens, tests and docs only) was reviewed — no Blocking; what was checked, the unfiled #308 gap, and what #307/#308 reviews should re-check
metadata:
  type: project
---

PR #325 (issue #302, 2026-12-09) had no Blocking. It adds no framework API:
tests, `///` comments, the `cumulus new` README and ADR pointer notes.

**Why:** #307 and #308 (prose-swift ports) build the real public group on
what this PR pinned, and one gap was left unfiled.

- **Unfiled gap:** a `Resource`/`Resources` `create:` action must return
  `FormOutcome` (303 or 422 only), so ADR 0041 decision 4's "POST renders the
  done page" has no spelling. The PR body and the planner memory both name
  it; no issue and no `docs/issues/m3/README.md` box existed at review time.
  Check it when #308 is reviewed.
- Stale local `master` a third time: `master...HEAD` showed 82 files,
  `origin/master...HEAD` the real 13. Always `git fetch origin master` first
  ([[cumulus-signed-message-probes]]).
- "Amend ADR X" in an AC is met by italic pointer notes, no sentence
  deleted. That is the repo's precedent and not an ADR-edit violation
  ([[cumulus-review-workflow]]).
- The framework never reads `Origin`. A "cross-site POST" test's arm with no
  cookie equals the no-prior-GET test; only the arm that sends the victim's
  cookie adds anything.
- A cookie-less POST under `.skip` inside a `StartFormToken` group still
  gets a `form_token` `Set-Cookie` (filters run). No test pins it.
- `routes(_:)` only throws `secretsNotConfigured` when the table has a
  non-GET route; a GET-only table behind `StartFormToken` boots and then
  answers 500 per request.

**How to apply:**

- `swift test --filter 'PublicFormToken|RouteTableCommand|readmeSaysWhereTheFormTokenStarts'`
  runs 18 tests in seconds on a warm build; the README test needs no
  `CUMULUS_GENERATOR_BUILD`.
- The suite defines its own private `RouteDefinition` in the test file, so
  the four route-shape mutants (drop/add `StartFormToken`, drop/add `.skip`)
  are test-file edits and can be graded by reading.
- The reviewer's constraints forbid writing a report file even when the
  caller asks for `docs/reviews/…`: return it inline and name the path.

Related: [[cumulus-form-token-probes]], [[cumulus-routes-cli-probes]].
