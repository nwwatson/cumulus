---
name: cumulus-auth-generator-probes
description: How PR #243 (issue #212, `cumulus g auth`) was reviewed — scratch generated-app mutant loop (~5 s per mutant once built), the empty-password digest footgun, and the two surviving mutants (no form-token reset at sign-in, no setup guard on POST)
metadata:
  type: project
---

PR #243 (#212, 2026-12-07): no Blocking. Local `master` was stale again
(53 files vs the real 29 against `origin/master`), see
[[cumulus-signed-cookie-flash-probes]].

**Why:** #216 (auth port) and any later user-edit screen build on the
generated `User`/`Session`, so these questions come back.

Findings worth re-checking on #216 and any user-edit work:

- `User.setPassword("")` hashes the empty string into `passwordDigest`.
  On update the password rule ignores an empty value, so `save` succeeds,
  and sign-in with an empty password then returns 303 to `/admin` (probed).
  Rails' `password=` ignores `""`, and `authenticate_by` returns nil for a
  blank password. The PR body said "ignored on update, like Rails" — false
  for `setPassword`. Reported as Should Fix, because nothing in M2 edits a
  password.
- Two mutants survived the generated suite (22 tests): dropping
  `req.resetFormToken()` from `startSession`, and dropping
  `redirectIfSetUp` from `SetupController.create` (only the GET is tested).
- The unknown-email path hashes rather than verifying a dummy digest. The
  plan accepted this as Rails 8's `authenticate_by`. Nothing can test the
  timing, so read the code.
- A hidden default subcommand (`GeneratePending`) puts the name
  `generate pending` into the usage text that bare `cumulus g` prints.
  Graded as a nit.

**How to apply (the recipe, ~4 min cold, then ~5 s per mutant):**

1. `$(swift build --show-bin-path)/cumulus new $S/hello --path $PWD`, then
   `cumulus g auth $S/hello`.
2. Apply the printed lines with a python replace, using the same anchors
   as `applyPrintedLines`.
3. Run `swift build --build-tests`.
4. Run `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_review_N
   swift test --skip-build`.
5. Add a `ZZProbeTests.swift` in `Tests/AppTests` for request probes.
6. Validate the loop with a control mutant that a test must kill
   (`password = nil` removed from `beforeSave` was killed).
7. Back up each file before you mutate it.
8. Drop the scratch database with `mongosh … --eval 'db.dropDatabase()'`.

The generated app's test database defaults to `<app>_test`. `MONGO_URL` is
never consulted in testing, so the generated suite's delete-all-users
cannot reach development data.

Related: [[cumulus-form-token-probes]], [[cumulus-generator-probes]],
[[cumulus-review-workflow]].
