# Review: #212 `cumulus g auth` — PR #243

Reviewed against the acceptance criteria of #212. The plan (`docs/plans/issue-212.md`) was used for context only. The diff is `origin/master...HEAD`, 29 files.

**How the review probed the PR:**
- It generated a scratch app (`cumulus new` + `g auth`), applied the printed lines, and ran `swift build --build-tests`.
- It ran the generated suite against `cumulus_review_212`: 22/22 passed. That database was dropped afterwards.
- It added a probe test and ran three mutants. A control mutant (removing `password = nil` from `beforeSave`) was killed, which shows the loop works.

**Verdict: nothing blocks merge.** There are three should-fix items.

## Acceptance Criteria

- [x] **Generate, add the printed lines, then `swift build`.**
  - The gated test is `Tests/CumulusCLITests/GenerateAuthCommandTests.swift:181-234`, with `applyPrintedLines` at :238.
  - It passes, and the scratch app built.
- [x] **The generated tests pass against Mongo** (`Sources/cumulus/AuthTemplate/Tests/AppTests/AuthTests.swift`):
  - setup creates an admin and signs in: :23
  - login succeeds: :88
  - login fails with 422 and the alert, for a wrong password and an unknown email: :110
  - sign-out deletes the exact cookie and the session: :146
  - sign-out with no session: :170
  - an expired session is treated as signed out and its document deleted: :183
  - a protected route goes to setup, or to login with the alert: :201
- [x] **Passwords are stored only as bcrypt digests, and email is normalized.**
  - The plaintext checks are at `AuthTests.swift:43-47`. The mutant that removes `password = nil` from `beforeSave` is killed there.
  - Normalization is in `User.swift:61-63`, tested at `AuthTests.swift:220`.
- [x] **The tests write `App.Session`:** `AuthTests.swift:49,102,188,252`.
- [x] **A re-run refuses and writes nothing; `--force` overwrites.**
  - Code: `AuthGenerator.swift:73-88`. Tests: `GenerateAuthCommandTests.swift:87,107,217-221`.
  - The built binary exits 0 on the first run and 1 on a re-run, writing nothing. With `--force` it exits 0 and prints `force` lines.
- [x] **The generated files pass `.swift-format` lint:** `swift format lint --strict` runs at `GenerateAuthCommandTests.swift:207-212`.
- [x] **`cumulus new` is unchanged.**
  - The only change is the ADR 0032 `csrfMetaTags` line in `AppTemplate/app/views/layouts/application.html:7`.
  - `NewCommandTests.swift:216` checks that no auth file is generated.
- [x] **The forms are plain HTML with `{ context.csrfTokenField }`, with round-trip tests and the error box.**
  - Forms: `views/admin/{sessions,setup,dashboard}`, tested at `AuthFormTests.swift:14,25,49`.
  - Error box: `components/form_errors.html`, tested at `AuthFormTests.swift:41`.
- [x] **ADR 0032 follow-ups:** the layout emits `csrfMetaTags`, and the generated tests use `TestBrowser`.

**Accepted deviation from ADR 0029 §4.** For an unknown email the code hashes the password at the configured cost, instead of checking it against a dummy digest. This is Rails 8's `authenticate_by` approach, the timing is the same, and the plan records it at lines 362-367.

## Blocking

None.

## Should Fix

1. **`setPassword("")` replaces the digest, and an empty password then signs in.**
   - **Where:** `Sources/cumulus/AuthTemplate/app/models/User.swift:84-90` and :101-108.
   - **Probed:** `setPassword("", confirmation: "")` followed by `save` passes, because the update path ignores an empty value. After that, `POST /admin/session` with `password=` returns 303 to `/admin`, and the old password no longer works.
   - **Why it matters:** Rails' `password=` ignores `""`, and `authenticate_by` returns nil for a blank password. This PR body says the generator matches that behaviour, and it does not.
   - **Reachability:** nothing in this PR or in M2 edits a password. But the code is copied into apps, and the first "leave blank to keep" edit form will create accounts anyone can sign into.
   - **Fix:**
     - Make `setPassword` do nothing when given an empty password, so create still reports "can't be blank".
     - Have `authenticate` return nil for an empty password.
     - Add a test for the update case.
2. **No test fails if the setup guard is removed from `POST /admin/setup`.**
   - **Where:** `SetupController.swift:22`. Only the GET is tested (`AuthTests.swift:77`).
   - **Probed:** removing `redirectIfSetUp` from `create` survives all 22 tests.
   - **Failure scenario:** a later refactor drops the guard, and anyone can create an admin account.
   - **Fix:** add a POST case to that test, asserting a 303 and `User.count == 1`.
3. **No test fails if the form token is not reset at sign-in** (session fixation, from ADR 0029's threat table).
   - **Where:** `Authentication.swift:13`.
   - **Probed:** removing `req.resetFormToken()` survives all 22 tests.
   - **Fix:** in "login succeeds", assert a fresh `form_token=` Set-Cookie, or assert that the token from before sign-in is refused with 422.

## Nits

- A bare `cumulus g` prints `Usage: cumulus generate pending <generator> …`, which leaks the hidden subcommand's name (`CLI.swift:24-34`). `cumulus g model Post` still behaves as before.
- The refusal is tested through `AuthGenerator.generate`, not through the command's exit code. The binary does exit 1, so this is only a coverage gap.
