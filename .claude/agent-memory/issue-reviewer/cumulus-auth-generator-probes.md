---
name: cumulus-auth-generator-probes
description: How PR #243 (issue #212, `cumulus g auth`) was reviewed (r1 no Blocking, r2 clean) — scratch generated-app mutant loop (~5 s per mutant), the empty-password footgun and its fix, the comment-out-a-line mutant script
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

**r2 (3ee5ab9, clean):** all five r1 items resolved. Four comment-out
mutants (setPassword empty guard, authenticate empty guard, setup POST
`redirectIfSetUp`, `resetFormToken` in `startSession`) each killed by a
named test; 26/26 otherwise. Mutant script: back up, `sed -i ''
"${l}s/^/\/\/ MUT /"`, `swift build --build-tests`, `swift test
--skip-build | grep ✘`, restore. Trap: `cmd | head; echo $?` reports
head's exit — use `${pipestatus[1]}` or redirect to /dev/null.
Rails reference: both `password=` and `authenticate_by` test `empty?`,
not `blank?`, so a whitespace-only password is not a finding.

Related: [[cumulus-form-token-probes]], [[cumulus-generator-probes]],
[[cumulus-review-workflow]].

**#264 (#245, ADR 0035, `Current` split; 2026-12-08, no Blocking).** The
checkout was on the stacked #246 branch with another review running, so:
`git show <sha>:<path>` for reading, and `git worktree add --detach
$S/wt <sha>` for running (warm `swift build --product cumulus` 13 s;
`swift test --filter 'GenerateAuthCommandTests|GeneratedFileWriterTests'`
about 4 min cold, 35 tests). Remove the worktree afterwards.

- Seven-app binary loop, seconds each: own `Current.swift` (shasum before
  and after), `--force` re-run, fresh app twice (count `create` then
  `identical`), a twin at `app/lib/Current.swift`, own `Current` plus an
  edited `User.swift` (must refuse naming only `User.swift`), lowercase
  `current.swift`, `--help`.
- Found: a twin-caused `skip` prints the "In app/models/Current.swift
  (kept)" step for a file that does not exist. ADR-letter conformant, so
  Should Fix on the wording, not on the ADR.
- Surviving mutant: `keptCurrent: false` in `GenerateAuth.run()`. Printed
  steps are tested as pure functions; `runCommand` never captures stdout.
  Expect the same wiring gap on any generator that prints a conditional
  step.
- A `swiftc -typecheck` stand-in gives different first errors from the
  app's `swift build` for duplicate statics and duplicate types (the
  planner's `project_auth_generator_facts.md` records both). Do not call a
  skill's quoted diagnostic false from the stand-in alone.

**#266 (#246, `g auth` follow-ups; 2026-12-08, no Blocking).** Six new
generated tests; all six mutants killed (two `checkPassword` moves, init
ignoring `passwordDigest`, `create` guard removed, and two helper mutants).

- For a "cookies only" test helper, mutate it both ways: return the full
  browser headers (the refused test must fail) and return no headers (the
  accepted pair must fail). That proves the pair is not vacuous.
- A python mutant script with `assert anchor in source` plus backup and
  restore is safer than line-number `sed` when the template moves.
- Compose probe for a `${VAR:?msg}` line, seconds each with
  `docker compose config -q`: commented, live unset, live empty, `.env`
  beside the file, process environment over `.env`.
- Recurring: the PR body's "follow-up, not in scope" (`g scaffold` prints
  `secrets.configure()` with no SECRET_KEY_BASE step) was not filed and had
  no milestone box. `Seeds.swift` still says nothing in `Application` but
  `app.directory` is promised to seeds, against ADR 0029 decision 4.
- The scratchpad is shared with the orchestrator and the other reviewer
  (`hello`, `compose-probe` were theirs). Work in your own subdirectory and
  remove only that.
