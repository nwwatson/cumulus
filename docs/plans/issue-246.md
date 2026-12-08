# Issue #246: CLI: `g auth` follow-ups from the #216 port — error order, seed path, SECRET_KEY_BASE, tokenless sign-in test

## Understanding

Five small fixes to what `cumulus g auth` writes and prints. Four come from
the #216 port's baseline diff in prose-swift (`git diff 7368fdc 4a8b02d`);
the fifth comes from the issue's one comment (review of prose-swift#10). The
issue leaves open where each fix belongs, and asks for that decision to be
recorded on the issue. The decisions this plan is written against:

| # | Item | Decision | Why |
|---|---|---|---|
| 1 | Password error order | **Generator template** (`User.checkPassword`) plus a generated test | The order is behaviour of generated code. Rails runs `has_secure_password`'s validators (blank, too long, confirmation) before an app's own. |
| 2 | Seed path | **Generator template** (`User`'s convenience init, three doc comments, a generated test) plus the conventions skill. **ADR 0025 is not edited.** | The ADR is right: `firstOrInsert` is synchronous and inserts. It is the generated `User`'s comments that describe a path that does not exist. Accepted ADRs are never edited (docs/adr/README.md). |
| 3 | `SECRET_KEY_BASE` | **Printed step** (names `compose.yaml`, the line, and `.env`) plus the **`cumulus new` template**: the line commented out in `compose.yaml`, a commented note in `.env.example` | The printed step covers apps made before this change. The template tells new apps where the value goes. See "Why the line is commented out" below. |
| 4 | Tokenless sign-in | **Generator template** (two generated tests) | They test generated routes with existing CumulusTesting API. |
| 5 | Sign-in POST guards | **Generator template** (two generated tests) | `SessionsController.create` is generated code the port did not change. |

No item changes a framework target. ADR 0029 is not edited either: its
decision 1 already says "the boot error and the generator's printed steps
both say so", and decision 4 already says "Seeds have no request, so they use
`app.password`".

### Facts the plan rests on (read or probed on master 124e34b)

- `Sources/CumulusData/Query+FirstOrInsert.swift`:
  `public func firstOrInsert(on db: Database, _ make: () throws -> M) async throws -> M`.
  `make` is synchronous and the write is `insert(on:)`, which runs **no hooks
  and no validations**. So a seed cannot `await setPassword`, a set `password`
  would be stored, and the email is **not** normalized by `beforeValidation`.
- Vapor has a synchronous hasher: `app.password.hash(_ password: String) throws -> String`
  (`Sources/Vapor/Passwords/PasswordHasher.swift:15`). The generated
  `AuthTests` already calls its sibling `app.password.verify`.
- `ValidationErrors` keeps its entries in the order they were added
  (`Sources/CumulusData/ValidationErrors.swift`, `entries` array;
  `fullMessages` maps it). So `fullMessages` is a faithful order pin.
- `TestBrowser.headers` adds `X-CSRF-Token` once a page with the meta tag was
  absorbed. Every POST in the generated `AuthTests` therefore passes the token
  check by header. `TestBrowser` has no cookies-only reader, and this issue
  adds none.
- `RenderedForm(_ html: String, id: String)` takes a whole page, and
  `form["authenticity_token"]` reads the field. ADR 0032 decision 1 ("Split
  with #211") says a form *field* comes from `RenderedForm`, so reading it here
  is the intended use, not a second token reader.
- The token check answers 422 before the action runs
  (`Sources/CumulusCore/Security/FormToken.swift`).
- `Secrets.configure()` (`Sources/CumulusCore/Security/Secrets.swift`) reads
  `SECRET_KEY_BASE` only outside development and testing, and ADR 0029
  decision 1 says an app with only GET routes boots without calling it. The
  `cumulus new` template's `configure.swift` does not call it.
- Probed with Docker Compose v5.6.0, against the template's `compose.yaml`
  with the line added under the app service's `environment:`:
  - commented out: `docker compose config` exits 0 (a comment is not
    interpolated);
  - live and unset, or set to the empty string: every command fails, `down`
    included, with `required variable SECRET_KEY_BASE is missing a value: set
    SECRET_KEY_BASE (openssl rand -hex 64)`;
  - live, with `SECRET_KEY_BASE=…` in a `.env` beside `compose.yaml`: the
    value is passed to the app service. The unquoted YAML scalar parses.

### Why the line is commented out in the template

- A new app never calls `secrets.configure()`, so the value would be read by
  nothing.
- A live `${SECRET_KEY_BASE:?…}` makes every compose command fail until the
  variable is set (probed above). `docker compose up` in a fresh app would
  stop working, and so would `bin/check-docker`, which runs the generated
  `compose.yaml` with no such variable.

The comment is keyed on the real condition, "once `configure.swift` calls
`app.cumulus.secrets.configure()`", not on `g auth`, because `g scaffold`
prints the same call (see Non-Goals).

## Milestone

M2 (docs/PRD.md §5). The Prose need is the admin authentication port, #216:
each item is a change that port had to carry in app code, and that the next
app to run `cumulus g auth` would hit again. #246 is a child of #216 in
`docs/issues/m2/README.md`.

## ADR Coverage

No new app-developer-facing framework API.

- The generated files and the printed steps are covered by ADR 0029
  decision 5 ("It prints the lines to add… It edits no existing file") and
  decision 1 (the printed steps name `SECRET_KEY_BASE` and `openssl rand -hex 64`).
- The seed path uses ADR 0025 decision 2 (`firstOrInsert`) and ADR 0029
  decision 4 (`app.password` in seeds) as they stand.
- The new tests use ADR 0032's `TestBrowser` and ADR 0028's `RenderedForm` as
  they stand.
- The `passwordDigest:` parameter is on an app-owned type the generator
  writes, not on a framework type.

## Files to Touch

- `Sources/cumulus/AuthTemplate/app/models/User.swift` — item 1: move the
  "too long" and "doesn't match" checks above the complexity checks in
  `checkPassword`, and say in its doc comment that the errors come in Rails'
  order. Item 2: add `passwordDigest: String = ""` to the convenience init and
  correct three doc comments (type, init, `setPassword`).
- `Sources/cumulus/AuthTemplate/Tests/AppTests/AuthTests.swift` — six new
  tests (order, seeded user signs in, tokenless POST, field-only POST, two
  guard POSTs); a cookies-only helper and an optional `headers:` parameter on
  the private `post`; correct `makeUser`'s doc comment, which says "as seeds
  would".
- `Sources/cumulus/AuthGenerator.swift` — item 3: reword `secretHint` so it
  names `compose.yaml`'s app service and `.env`, and add one static holding
  the compose line. `instructions(manifest:)` keeps its signature and its step
  count. Only the "Printed steps" section changes.
- `Sources/cumulus/AppTemplate/compose.yaml` — item 3: the line, commented
  out, under the app service's `environment:`, with a short comment above it.
- `Sources/cumulus/AppTemplate/.env.example` — item 3: a commented note and a
  commented `# SECRET_KEY_BASE=`.
- `Tests/CumulusCLITests/GenerateAuthCommandTests.swift` — extend
  `printsTheLinesToAdd` (it pins `secretHint` today) for the new step text.
- `Tests/CumulusCLITests/NewCommandTests.swift` — pin the commented line in
  the generated `compose.yaml` and the note in `.env.example`. The existing
  pins there are `contains` checks plus one count of `image:`; see Risks.
- `.claude/skills/cumulus-conventions/SKILL.md` — the `g auth` bullets near
  lines 567–580: the printed-steps bullet ("the `SECRET_KEY_BASE` hint") and
  the password bullet ("seeds and tests: `app.password.async`", "never use
  `insert` for users").
- `docs/issues/m2/README.md` — tick #246.
- `.claude/agent-memory/issue-planner/` — already updated by the planner;
  stage those paths explicitly with the PR (the directory is versioned).

Not touched, on purpose: `AuthTemplate/app/models/Current.swift`,
`GeneratedFile.swift`, `AuthGenerator.generate`/`files`, the
`generatedAuthFiles` list (all #245's), `AppTemplate/README.md` (another
session's), `bin/check-docker`, `SessionsController.swift`,
`SetupController.swift`, any `Sources/Cumulus*` target, any ADR.

## Order of Operations

0. Branch from current `origin/master`. If #245 has merged, rebase onto it
   first; the two issues share three files (see Risks).

1. **Item 1, `User.checkPassword`.** After the "can't be blank" guard, check
   length over 72 bytes, then the confirmation, then the five complexity
   rules in their present order. Messages do not change. Add one sentence to
   the doc comment: `has_secure_password`'s errors (blank, too long,
   confirmation) come before the complexity errors, as in Rails.

2. **Item 2, `User`.**
   - The convenience init becomes
     `init(displayName:email:role:passwordDigest:)` with `passwordDigest`
     defaulting to `""`, passed through to the memberwise init. Every existing
     call site (two in `SetupController`, the tests) compiles unchanged.
   - Type doc comment: replace "Use `create(on:)` for users." with: use
     `create(on:)` for users from a form; seeds write through `firstOrInsert`,
     which inserts, so they pass a ready digest to the init (from
     `app.password.hash`, the synchronous hasher, because `make` is
     synchronous) and leave `password` `nil`. Add the consequence that is easy
     to miss: `insert` runs no `beforeValidation` and no validations, so a
     seed passes the email already as stored (lowercase, trimmed;
     `User.normalize`). A seed with a mixed-case email inserts cleanly and can
     never sign in, because `authenticate` looks up the normalized form.
   - Init doc comment: with no `passwordDigest` the user has no password yet,
     call `setPassword` before `create`; seeds pass a ready digest.
   - `setPassword` doc comment: `req.password.async` in a controller,
     `app.password.async` in tests (drop "seeds and").

3. **Items 1, 2, 4, 5: `AuthTests.swift`.** Helpers first: a private
   function that returns only the browser's `Cookie` header, and an optional
   `headers:` parameter on `post` (default: `browser.headers`, as today) so a
   test can send those instead. Change `makeUser`'s comment to "as setup
   does". Then the six tests in Test Strategy. Keep the file passing
   `swift format lint --strict` under the app's `.swift-format` (110 columns);
   the gated test lints it.

4. **Item 3, `AuthGenerator.swift`.** Add a static for the compose line,
   exactly:
   `SECRET_KEY_BASE: ${SECRET_KEY_BASE:?set SECRET_KEY_BASE (openssl rand -hex 64)}`
   Reword `secretHint` (keep the name, the tests and the skill use it) into a
   multi-line step that says, in this order: outside development and testing
   the app refuses to boot without `SECRET_KEY_BASE` of at least 32 bytes;
   in `compose.yaml`, under the `app` service's `environment:`, add the line
   (shown indented six spaces, built from the static), or uncomment it if it
   is there; then set `SECRET_KEY_BASE` in the environment or in the `.env`
   beside `compose.yaml`; `openssl rand -hex 64` makes one. Wording rule: the
   step must stay true for an app with no `compose.yaml` and for one whose
   file already has the commented line, so say "add … (uncomment it if it is
   already there)" and do not assert that the file exists or lacks it.

5. **Item 3, the app template.**
   - `compose.yaml`: under `MONGO_URL:` in the app service, a comment (signs
     the session, flash and form-token cookies; uncomment once
     `configure.swift` calls `app.cumulus.secrets.configure()`, which
     `cumulus g auth` and `g scaffold` ask for; every compose command then
     needs the variable, from the environment or a `.env` beside this file;
     `openssl rand -hex 64`), then the line as `# ` + the exact static text,
     at the six-space indent of `MONGO_URL:`. The comment must not contain the
     text `image:` (an existing test counts it).
   - `.env.example`: after the `MONGO_URL=` line, a blank line and a note
     (not read in development or testing, where a fixed public key is used;
     every other environment refuses to boot without at least 32 bytes once
     the app calls `secrets.configure()`; `docker compose` reads it from
     `.env` for `compose.yaml`; `openssl rand -hex 64`), then
     `# SECRET_KEY_BASE=`.

6. **CLI tests** (`GenerateAuthCommandTests`, `NewCommandTests`), as in Test
   Strategy.

7. **Skill.** In `SKILL.md`: the printed-steps bullet names the
   `SECRET_KEY_BASE` step as "the `compose.yaml` line and `.env`"; the
   password bullet says `app.password.async` is for tests, and that seeds pass
   `passwordDigest: try app.password.hash(…)` and an already-normalized email
   inside `firstOrInsert` and leave `password` nil, replacing "never use
   `insert` for users" with "never `insert` a user whose `password` is set".

8. **Gates.** `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` with
   MongoDB reachable (without it the generated tests are built but not run,
   and the six new tests prove nothing). Iterate on the generated tests in a
   scratch app first (`cumulus new --path` + `g auth` + the printed lines);
   the gated test takes about four minutes per run. Copy files back byte for
   byte.

9. **Record and tick.** Post the decision table from Understanding as a
   comment on #246 (`gh issue comment 246`), which is an acceptance criterion.
   Tick #246 in `docs/issues/m2/README.md` in the same PR. State both gate
   results in the PR body.

## Test Strategy

**Generated tests** (suite `Auth` in
`AuthTemplate/Tests/AppTests/AuthTests.swift`; real MongoDB; they run inside
the gated `generatedAuthBuildsAndItsTestsPass`):

1. *Password errors come in Rails' order.* A `User` with valid name and
   email, `password` set directly to 73 lowercase letters and
   `passwordConfirmation` to something else (set the two fields directly, as
   `AuthFormTests.setupFormRoundTrips` does, so nothing is hashed). `create`
   throws `ValidationFailed<User>` and `errors.fullMessages` **equals**, in
   order: too long, confirmation doesn't match, must include an uppercase
   letter, a number, a symbol. Equality on the whole array pins both moved
   checks; moving either back fails it. Nothing is stored.
2. *A user seeded with a digest can sign in.* Run the same
   `User.where(\.email == …).firstOrInsert(on:)` twice, the closure building
   the user with `passwordDigest: try app.password.hash(password)`. Expect:
   one user; the second run returns the same id and the same digest (bcrypt
   salts differ, so an equal digest shows `make` was not called again); the
   stored `password` is nil; then GET the sign-in page, POST the credentials
   and get 303 to `/admin` with one session. An init that ignores the
   parameter fails the sign-in.
3. *A sign-in POST with no token is refused.* Make a user, GET the sign-in
   page, require `browser.formToken != nil` (so the test is not vacuous), then
   POST the right credentials with the cookies-only headers and no
   `authenticity_token` field: 422, no `session_token` Set-Cookie, zero
   sessions.
4. *The form's own token field is enough.* Same start; read
   `RenderedForm(page.body, id: "session_form")["authenticity_token"]`, POST
   it as a field with the cookies-only headers: 303 to `/admin`, one session.
5. *Sign-in POST redirects to setup while there are no users.* Take the token
   from `GET /admin/setup/new` (the sign-in page is a bodiless redirect in
   this state), POST any credentials to `/admin/session`: 303 to
   `/admin/setup/new`, zero sessions.
6. *Sign-in POST redirects to the admin when already signed in.* Sign in, GET
   `/admin` to take the new token (sign-in resets it), then POST to
   `/admin/session` with a **wrong** password: 303 to `/admin`, still one
   session, no `session_token` Set-Cookie. The wrong password is the point:
   with right credentials and the guard removed, `create` would also answer
   303 to `/admin`, and the status would pin nothing.

Mutants to run in the scratch app, each of which must fail at least one of
the above: both `checkPassword` moves reverted (one at a time); the init
dropping `passwordDigest`; `redirectUnlessNeeded` removed from `create`
(tests 5 and 6 must both fail). Name the results in the PR body.

**CLI tests** (ungated, in `bin/check`):

- `GenerateAuthCommandTests.printsTheLinesToAdd`: besides today's pins,
  `secretHint` contains `compose.yaml`, `app`, `environment`, `.env`, and the
  compose-line static; the static equals the exact text in step 4. Update the
  test's display name if it says "hint".
- `NewCommandTests` (extend `composeRunsTheAppBesideMongo`, and the
  `.env.example` block near line 183): the generated `compose.yaml` contains
  `"      # " + AuthGenerator`'s compose-line static, so the printed line and
  the template cannot drift; no line of it, trimmed, starts with
  `SECRET_KEY_BASE:` (the pin for "not required in a new app", which
  otherwise only the opt-in `bin/check-docker` would catch); `.env.example`
  contains `# SECRET_KEY_BASE=` and no line starting `SECRET_KEY_BASE=`.

**Existing tests that keep passing unchanged:** `templateMatchesTheFileList`
(no file is added or removed), `writesEveryFileIntoAnApp`,
`setupRefusesABadPassword` (it checks presence, not order), the scaffold and
controller goldens (their stdout is not touched). No golden changes.

**Not run by any gate:** the compose line itself. It was probed for this plan
(Understanding). If Docker is at hand, run `bin/check-docker` once to confirm
the template's commented line leaves it green, and say in the PR body whether
it was run.

## Non-Goals

- **No change to ADR 0025, 0029 or 0032**, and no new ADR.
- **No new CumulusTesting API** (for example `TestBrowser.cookieHeaders`).
  The cookies-only helper is a private function in the generated test. A
  public reader would be new API and need `/design-api`.
- **No change to `firstOrInsert`** (an async `make`, a `firstOrCreate` that
  runs hooks). The seed path works with what exists.
- **Do not make `SECRET_KEY_BASE` live in the template's `compose.yaml`, and
  do not add `secrets.configure()` to the template's `configure.swift`.**
- **Do not change `g scaffold`'s printed steps or its goldens.** It prints
  `try app.cumulus.secrets.configure()` with no word about `SECRET_KEY_BASE`,
  so it has the same production gap. That is a follow-up issue to file
  (suggested title: "CLI: `g scaffold`'s secrets step does not say where
  SECRET_KEY_BASE goes"); add its box under #213 in the ledger if filed.
- **Do not make the printed step depend on whether `compose.yaml` exists.**
  That would change `instructions(manifest:)`'s signature for little gain.
- **Do not change the "is too long (maximum is 72 bytes)" text**, though
  Rails says only "is too long". #212 chose it on purpose.
- **Do not touch `AppTemplate/README.md`**, `Current.swift`,
  `GeneratedFile.swift` or the auth file list. Do not add a seed example to
  the template's `seeds.swift` (a new app has no `User`).
- **Do not port prose-swift's code.** Its `identityID`, `AdminBrowser` and
  `DevUsers` are port-only. The generated `User` keeps `displayName`.
- No refactor of the test helpers into a shared support file.

## Risks

- **#245 in parallel.** Both issues edit `AuthGenerator.swift` (there:
  `generate`; here: the printed-steps section), `GenerateAuthCommandTests.swift`
  (there: the file list and new tests; here: `printsTheLinesToAdd`),
  `SKILL.md` (there: the file list bullet; here: the two bullets after it)
  and `docs/issues/m2/README.md` (adjacent lines). The hunks do not overlap in
  meaning, but the second PR to merge will likely need a small rebase.
- **`NewCommandTests` counts `image:`** in `compose.yaml` and expects exactly
  one. A comment containing that text breaks it.
- **The gated test needs MongoDB to mean anything** for this issue. A run
  where the server is absent passes without executing one new test.
- **Test 6's design is easy to get wrong** (right credentials make the
  mutant invisible to a status check). Run the mutant.
- **Token timing in tests 5 and 6.** The token must come from a page that
  renders in that state: setup's page when there are no users, `/admin` after
  sign-in. A stale or missing token gives 422 from the token check, before
  the guard, and the test would fail for the wrong reason.
- **A `.env` serves two readers.** Vapor loads it at boot and compose reads
  it for interpolation. The note must not suggest that a `SECRET_KEY_BASE`
  there changes development (it is not read there).
- Linux: nothing here is path-case or Glibc sensitive; no container probe is
  planned beyond the usual gates.

## Complexity Assessment

low — template text, doc comments, one reworded printed step and tests, with
no framework code and no new file; the only care needed is in the mutant
checks for the new generated tests and the overlap with #245.
