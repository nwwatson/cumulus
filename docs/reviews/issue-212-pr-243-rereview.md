# Re-review: #212 `cumulus g auth` — PR #243 (at 3ee5ab9)

Reviewed against the acceptance criteria of #212. The plan, including Amendment 1, was used for context only. The diff is `origin/master...HEAD`. The fix commits are 53d6274 and 3ee5ab9 (5 files, +151/−5).

**Verdict: nothing blocks merge, all five findings from the first review are resolved, and no regression was introduced.**

**What the review ran:**
- The generated suite in a scratch app, against `cumulus_rereview_212`: **26/26 passed**. The scratch app is byte-identical to `AuthTemplate`, and its database was dropped afterwards.
- Four mutants, made in the scratch app only. **All four were killed.**
- The built binary: bare `g`, `g model Post`, `g model`, `g --help`, `help g`, `g pending`, `g auth --help`, plus generate, a re-run and `--force`.
- `swift test --filter GenerateAuthCommandTests`: 12/12 passed.

## Acceptance Criteria

- [x] **Generate, add the printed lines, then `swift build`.** This is the gated test. The fix commits do not change the file list. It passed on 3ee5ab9 (89 tests).
- [x] **The generated tests pass against Mongo** (`AuthTemplate/Tests/AppTests/AuthTests.swift`):
  - setup: :23
  - login success: :110
  - login failure, 422 with the alert: :141
  - sign-out: :177
  - sign-out with no session: :201
  - expired session: :214
  - protected route: :232
- [x] **Passwords are stored only as bcrypt digests, and email is normalized.**
  - These checks are unchanged.
  - New: an empty password never becomes a digest (`User.swift:95`) and never signs in (`User.swift:114`).
- [x] **The tests write `App.Session`,** including the new tests (`AuthTests.swift:106,133,318`).
- [x] **A re-run exits non-zero and writes nothing unless `--force`.**
  - The binary exits 1 and the tree checksums are unchanged. `--force` exits 0.
  - An ungated test covers this at `GenerateAuthCommandTests.swift:72-92`.
- [x] **The generated files pass `.swift-format` lint:** `swift format lint --strict` in the gated test.
- [x] **`cumulus new` is unchanged.** The fix commits do not touch `AppTemplate` or `NewCommand`.
- [x] **Forms use `{ context.csrfTokenField }`, each has a round-trip test, and the error box is generated.** None of this changed in the fix commits, and `AuthFormTests` passes.
- [x] **ADR 0032 follow-ups:** the layout emits `csrfMetaTags`, and the tests use `TestBrowser`.

## Prior findings

| # | Item | Status | Evidence |
|---|---|---|---|
| SF1 | An empty password replaced the digest, then signed in | **Resolved** | `setPassword` returns early (`User.swift:95`), and `authenticate` returns nil before lookup (:114). This matches Rails `empty?` semantics. Both mutants were killed (`AuthTests.swift:277-284`, :315-318). The create path is pinned at :288. |
| SF2 | No test protected the setup POST guard | **Resolved** | `AuthTests.swift:88-108` posts a valid second admin. The mutant on `SetupController.swift:22` was killed at :104–106. |
| SF3 | No test protected the form-token reset at sign-in | **Resolved** | `AuthTests.swift:116,127-133` checks for a fresh `form_token`, a changed cookie, and a 422 for the stale token. The mutant on `Authentication.swift:13` was killed. |
| Nit 1 | Bare `cumulus g` leaked `generate pending` | **Resolved** | `CLI.swift:41-53`. The bare command prints generator help listing `auth`, with no "pending", and exits 0. `g model Post` is unchanged. The test is at `GenerateAuthCommandTests.swift:58-70` and fails without the fix. |
| Nit 2 | The refusal was not tested through the exit code | **Resolved** | `GenerateAuthCommandTests.swift:72-92`. |

The PR body describes the fixed behaviour. No doc outside `docs/plans` and `docs/reviews` mentions `generate pending` or exit 64.

## Blocking

None.

## Should Fix

None.

## Nits

None.
