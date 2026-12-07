# Issue #216: Port: admin authentication — User, Session, setup, sign in/out (via `cumulus g auth`)

Planned against cumulus `origin/master` 1c5647b (#212 merged as PR #243) and
prose-swift `master` 6945fce. "Read" means checked in a source file during
planning. "Probed" means generated, built or run during planning, on Swift
6.4 / macOS, in a scratch copy of prose-swift pointed at this worktree.

## Understanding

Run `cumulus g auth` inside prose-swift, then adapt the output until it
behaves as Prose's admin sign-in does. The work lands in **two
repositories**, as #127 did:

1. **prose-swift** (`~/Projects/full-stack-vapor/prose-swift`, GitHub
   `nwwatson/prose-swift`, default branch `master`): the generated files, the
   adaptations, the seeds, the tests. PR title:
   "Port admin authentication (cumulus#216)".
2. **cumulus** (this branch, `automated/issue-216-port-auth-5cb249`): this
   plan, the M2 ledger tick, the agent-memory files, and the follow-up
   issues the port's evidence produces. No file under `Sources/` or `Tests/`
   is expected to change.

The Rails source is `~/Projects/full-stack-vapor/prose-rails` (a plain copy,
not a git repository). Files read for this plan:
`app/controllers/admin/{setup,sessions,base}_controller.rb`,
`app/controllers/concerns/{authentication,authorization}.rb`,
`app/controllers/application_controller.rb`,
`app/models/{user,session,identity,current,site_setting}.rb`,
`app/models/user/authenticatable.rb`, `app/models/concerns/identity_backed.rb`,
`app/validators/password_complexity_validator.rb`,
`app/views/admin/{sessions,setup}/new.html.erb`,
`app/views/layouts/admin_auth.html.erb`,
`app/views/layouts/shared/_flash.html.erb`,
`app/views/admin/shared/_form_errors.html.erb`,
`app/views/layouts/_admin_sidebar_content.html.erb`,
`app/helpers/admin_helper.rb`, `config/locales/en.yml`, `db/seeds.rb`,
`db/structure.sql`, and `test/controllers/admin/{setup,sessions}_controller_test.rb`.

### What the survey found (probed)

- **The generator refuses in prose-swift.** `cumulus g auth <prose-swift>`
  prints `Error: these files already exist (pass --force to overwrite):
  app/models/Current.swift` and writes nothing. prose-swift has had its own
  `Current` (`site`, `navigation`, `baseURL`) since M1. `--force` would
  overwrite it. This is a generator gap (see the table below), with a
  manual way round it that is procedure, not app code.
- **With `Current.swift` moved aside, the generated code builds and its
  tests pass in prose-swift unchanged.** After merging the two `Current`
  enums and adding the printed lines (routes group, models, the
  `secrets.configure()` and bcrypt lines, the `CumulusTesting` product),
  `swift build --build-tests` succeeded and both generated suites passed
  against a real MongoDB. `swift format lint --strict` accepts the generated
  files with prose-swift's `.swift-format`.
- **Two existing prose-swift tests fail once `User` and `Session` join
  `app.cumulus.models`**, and both are pins that must move, not regressions:
  - `SeedsTests.seedingTwiceChangesNothing`: the printed `seeded:` line
    gains the two new collections.
  - `ImportIntegrationTests.swift:184`: it asserts
    `app.cumulus.models` equals `ProseImporter.models`.
- **`PagesControllerTests` "the catch-all matrix" failed on
  `/assets/tailwind.css`** in the scratch copy. `app/assets/builds/` is
  git-ignored and was empty there, and it is empty in the real checkout too.
  This is unrelated to auth. Step 1 records whether it fails on prose-swift
  `master` before the port, so the PR body can say so.
- **No framework gap blocks the port.** Everything the adaptations below
  need is on `master`: `Group(before:)` takes several filters; form-token
  verification accepts the `X-CSRF-Token` header as well as the field (read,
  `FormToken.swift`); `app.password.hash(_:)` is Vapor's synchronous hasher
  (read, `PasswordHasher.swift:15`); `firstOrInsert` exists.

### Prose behaviour the issue body misstates

Plan against the Rails source in each case.

- **Sign-out is not `data-turbo-method`.** Prose's only sign-out control is
  `button_to t('shared.sign_out'), admin_session_path, method: :delete`
  (`_admin_sidebar_content.html.erb:81`). `button_to` renders a
  `method="post"` form with a hidden `_method=delete` field and the token,
  which is exactly what the generated sign-out form is. Vendored Turbo
  8.0.23 has no `_method` handling (read), so it submits that form as a
  POST and Cumulus's method override routes it. **Interpretation planned
  against:** keep the generated form. The tests prove both wire shapes: the
  POST with `_method=delete`, and a real `DELETE /admin/session` carrying
  `X-CSRF-Token`, which is what Turbo would send for a `data-turbo-method`
  link if #217's layout chooses one.
- **"Builds it from the email local part when blank."** In Rails,
  `default_identity_name` is `@pending_display_name || email.split("@").first`,
  and `""` is truthy in Ruby. So only an *absent* display name falls back to
  the local part. A submitted blank one builds an identity named `""`,
  which fails `Identity`'s `validates :name, presence: true` inside the
  autosave, leaving `users.identity_id` (NOT NULL) unset. Read, not run; the
  form's `required` attribute keeps browsers from sending it.
  **Interpretation planned against:** the issue's sentence. A display name
  that is empty or only whitespace is treated as absent and the name comes
  from the normalized email's local part. This does not copy the Rails
  wart; record it in the prose-swift PR body.
- **Expired sessions are never deleted in Rails.** `find_session_from_cookie`
  looks through `Session.active`, so the `expired?` branch in
  `resume_session` never runs (ADR 0029, "Prose's behaviour"). The issue's
  criterion asks for deletion and the generated `Session.resume` does it.
  Keep the generated behaviour.
- **The API sketch's `Resource(in: Self.admin, "setup", …)`** is spelled
  `Resource("setup", in: admin, …)` in the generated `auth_routes.swift`.
  The generated spelling wins.

### Expected divergences from the generated code

Every edit to a generated file must map to a row here. An edit that maps to
no row means stop and classify it before continuing (step 9).

| # | Divergence | Class | What happens |
|---|---|---|---|
| 1 | `app/models/Current.swift` already exists, so the generator refuses | **generator gap** | File an issue (step 12). Port procedure: step 3 |
| 2 | Display name lives on `Identity.name`; `User` gains `identityID`, loses `displayName` | port-only (ADR 0029 §5 names it) | Steps 5–6 |
| 3 | Welcome flash needs the site name: "Welcome to %{site_name}! Your admin account has been created." | port-only (#212 recorded the generic text as deliberate) | Step 6 |
| 4 | Layout is Prose's `admin_auth`: site name heading, Rails flash markup, Tailwind classes, `noindex,nofollow`, viewport | port-only | Step 7 |
| 5 | Sign-in and setup pages carry Prose's markup, labels ("Display name", "Password confirmation"), the setup message and "Create account" | port-only | Step 7 |
| 6 | The error box carries Prose's `_form_errors` markup | port-only | Step 7 |
| 7 | Admin pages need `Current.site`, and Rails' `SiteSetting.current` creates the document when it is missing | port-only | Step 6 |
| 8 | Password error order: Rails lists `has_secure_password`'s errors (blank, too long, confirmation) before Prose's complexity errors; the generated `checkPassword` lists complexity first | generator nit | Reorder in the port (step 5); report in the evidence issue |
| 9 | Seeds: ADR 0025's `firstOrInsert` takes a synchronous `make` and writes with `insert`, which runs no hooks. The generated `User` doc comment says seeds call the async `setPassword` and must use `create` | generator gap (documentation and seed path) | Port sets `passwordDigest` from `app.password.hash` inside `make` (step 8); report in the evidence issue |
| 10 | The printed "set SECRET_KEY_BASE" step names no file; an app with the template's `compose.yaml` refuses to boot in production until the variable is passed | generator nit | Port edits `compose.yaml`, `.env.example`, `bin/demo-m1` (step 10); report in the evidence issue |
| 11 | Generated suites do not skip when MongoDB is absent (generated-app convention, kept on purpose by #212) | port-only | prose-swift suites gate on `TestDatabase.isReachable()` (step 9) |
| 12 | Generated tests empty `users` and `sessions` in the shared test database | port-only | A database of the suite's own (step 9) |
| 13 | The generated suite has no "POST without a token is refused" test for sign-in | generator nit | Port adds it (the issue requires it); report in the evidence issue |

Deliberately **not** changed, though they differ from Rails (all decided by
ADR 0029 or #212; do not edit them):

- field names stay the generated `displayName`, `email`, `password`,
  `passwordConfirmation` (Rails nests them as `user[display_name]`; ADR 0028
  names fields after the Draft's properties);
- form `id`s stay (`session_form`, `setup_form`, `sign_out_form`; Rails has
  none, `RenderedForm` needs them);
- the session cookie expires with the session (Rails: 20 years);
- sign-in and sign-out reset the form token;
- an unknown email still hashes once;
- the 72-byte message says "(maximum is 72 bytes)";
- flash texts "Signed in successfully.", "Signed out successfully.",
  "Please sign in to continue." and "Invalid email or password." already
  match `en.yml` and the Rails controller.

## Milestone

**M2 — Admin CRUD** (PRD §5, epic #19). The Prose need: nobody can write a
post through the Swift admin until someone can sign in. #217 (admin layout),
#218 (admin posts) and #219 (the M2 demo) all sit behind this issue.

## ADR Coverage

**No new app-developer-facing API.** Everything here is app code in
prose-swift on accepted decisions:

- ADR 0029 (sessions, flash, auth; §5 names this issue and the `Identity`
  divergence) and ADR 0032 (form token, `TestBrowser`);
- ADR 0026 and 0030 (writes, validations, hooks);
- ADR 0027 and 0028 (form requests, plain-HTML forms, `RenderedForm`);
- ADR 0025 (seeds, `firstOrInsert`);
- ADR 0010 (routes DSL, `RequestLocal`).

No ADR is missing. If the generator-gap issue for row 1 is later answered
with a new flag or a new file layout, that is its own issue's design
question, not this one's.

## Files to Touch

### cumulus (this branch)

- `docs/plans/issue-216.md` — this plan.
- `docs/issues/m2/README.md` — tick `#216`; add one unticked box under it per
  follow-up issue filed in step 12.
- `.claude/agent-memory/issue-planner/*.md` — whatever memory files this
  session changed; staged by explicit path (the directory is versioned on
  purpose).

Nothing under `Sources/` or `Tests/`. If that stops being true, see step 2's
fallback.

### prose-swift — generated, then left as generated

- `app/config/auth_routes.swift` — the admin namespace and the three route
  declarations. No edit expected.
- `app/models/Session.swift` — no edit expected.
- `app/controllers/Authentication.swift` — `startSession`, `endSession`,
  `RequireAuthentication`. No edit expected.
- `app/controllers/admin/Admin.swift` — no edit expected.
- `app/controllers/admin/SessionsController.swift` — no edit expected beyond
  what the layout rename forces (none: it names only its page type).

### prose-swift — generated, then adapted

- `app/models/Current.swift` — the generated `session` and `user` merged
  into the existing enum beside `site`, `navigation`, `baseURL`; both doc
  comments kept (row 1).
- `app/models/User.swift` — `identityID: ObjectID` replaces `displayName`;
  the `.presence(\.displayName)` rule goes; the convenience init takes
  `identityID`; a second init (or parameter) takes a ready `passwordDigest`
  for seeds; `checkPassword` reordered to Rails' order; `Setup` keeps its
  `displayName` field; the seed sentence in the doc comment corrected
  (rows 2, 8, 9).
- `app/controllers/admin/SetupController.swift` — builds the `Identity`,
  creates the user, then the identity; the welcome text with the site name
  (rows 2, 3).
- `app/controllers/admin/DashboardController.swift` — loads the user's
  `Identity` for the display name. Still a stub; #217 replaces the page
  (row 2).
- `app/views/layouts/auth.html` → renamed `app/views/layouts/admin_auth.html`
  (`Layouts.AdminAuth`) — Prose's `admin_auth` layout (row 4).
- `app/views/admin/sessions/new.html` — Prose's markup, without the passkey
  block (row 5).
- `app/views/admin/setup/new.html` — Prose's markup; takes
  `displayName: String, email: String, errors: [String]` because `User` no
  longer has a display name (rows 2, 5).
- `app/views/admin/dashboard/show.html` — takes `displayName: String`; uses
  `Layouts.AdminAuth`; the generated sign-out form stays.
- `app/views/components/form_errors.html` — Prose's `_form_errors` markup
  for the no-heading case (row 6).
- `Tests/AppTests/AuthTests.swift` — the generated request tests on a
  database of the suite's own, gated on MongoDB, with the port's new cases
  (rows 11–13).
- `Tests/AppTests/AuthFormTests.swift` — the generated round-trip tests,
  updated for the new template parameters and the error-box markup.

### prose-swift — existing files that change

- `app/models/Identity.swift` — a small extension: the default name rule
  (`Identity.name(displayName:email:)`), and an initializer for a new
  staff identity (`isAuthor: true`, no handle). No change to stored fields.
- `app/models/SiteSetting.swift` — `SiteSetting.current(on:)`: the first
  document, or a created one with Rails' defaults (row 7). `single(on:)`
  stays for the public pages.
- `app/filters/LoadAdminSite.swift` — **new**. Sets `Current.site` from
  `SiteSetting.current(on:)` for the admin routes (row 7).
- `app/config/routes.swift` — the admin group in `body`.
- `app/config/configure.swift` — `User.self, Session.self` in the models
  list; `secrets.configure()` and the bcrypt test-cost line before
  `routes(_:)`.
- `app/config/seeds.swift` — passes `app` on so the user seeds can hash.
- `app/seeds/DevUsers.swift` — **new**. The two users and their password.
- `app/seeds/DevData.swift` — returns (or exposes) the `ada` and `grace`
  identities the users link to; its header comment's count line.
- `Package.swift` — `.product(name: "CumulusTesting", package: "cumulus")`
  in `AppTests`.
- `Tests/AppTests/Support/AuthTestDatabase.swift` — **new**. The auth
  suite's database and app boot.
- `Tests/AppTests/SeedsTests.swift` — the `seeded:` line; drops `users` and
  `sessions` too; new cases for the seeded users.
- `Tests/AppTests/ImportIntegrationTests.swift` — line 184's equality
  becomes "the importer's six are among the registered models".
- `compose.yaml` — `SECRET_KEY_BASE` for the app service, required (row 10).
- `.env.example` — documents `SECRET_KEY_BASE` (not read in development or
  testing).
- `bin/demo-m1` — exports a throwaway `SECRET_KEY_BASE`; the `EXPECTED`
  seeded line.
- `README.md` — an "Admin" section (setup, the seeded users and password,
  sign-in URL); the Seeds section's count line; `SECRET_KEY_BASE` under
  Deploy.
- `CLAUDE.md` — the ledger pointer names `docs/issues/m2/README.md`.

`docs/demos/m1/` in cumulus is a committed transcript of a past run. Do not
edit its `seeded:` line.

## Order of Operations

### Before any code

1. **Baselines.**
   - prose-swift: `git checkout master && git pull --ff-only`, then branch
     `issue-216-admin-auth`.
   - Run prose-swift's `bin/check` on `master` with MongoDB up. Record the
     result. If `PagesControllerTests` fails on `/assets/tailwind.css`,
     note it as present before the port (build the stylesheet once with
     `cumulus dev` or the tailwind CLI if you want it green; do not fix it
     in this PR).
2. **Give the port a cumulus that has `g auth`.** prose-swift's
   `Package.swift` says `path: "../cumulus"`: the **main** checkout at
   `~/Projects/full-stack-vapor/cumulus`. It is on `master`, clean, at
   b1af43b, 17 commits behind (no #211, no #212).
   - `git -C ~/Projects/full-stack-vapor/cumulus pull --ff-only` and confirm
     `git log -1` shows 1c5647b or later.
   - Build the CLI there:
     `swift build --package-path ~/Projects/full-stack-vapor/cumulus --product cumulus`.
   - Never point prose-swift's `Package.swift` at a worktree.
   - **Fallback, only if the port turns up a framework fault that blocks
     it:** stop the port. File the gap in `nwwatson/cumulus` (`kind:gap`,
     its area, `needs-adr` if it adds app-facing API — then `/design-api`
     runs first). Fix it on this branch in this worktree, with tests and
     `bin/check`. Then
     `git -C ~/Projects/full-stack-vapor/cumulus checkout --detach automated/issue-216-port-auth-5cb249`
     (git allows a detached checkout of a branch a worktree holds), repeat
     after each cumulus commit, and put `master` back when done. In that
     case the cumulus PR merges **first**. Never work round the fault in
     prose-swift, and never paste app code into a framework target.

### prose-swift: generate

3. **Run the generator, and keep its output as its own commit.**
   - Confirm the refusal once and keep the message for the gap issue:
     `"$(swift build --package-path ../cumulus --show-bin-path)/cumulus" g auth "$PWD"`.
   - `git mv` is not needed: copy `app/models/Current.swift` to a scratch
     path outside the repository, delete it, run `g auth` again (16
     `create` lines), then merge by hand: one `enum Current` holding the
     generated `session` and `user` and the existing `site`, `navigation`,
     `baseURL`, each with its doc comment.
   - Do **not** use `--force`.
   - Apply the printed steps: the routes group, the two models, the two
     `configure` lines, the `CumulusTesting` product.
   - `swift build --build-tests`, then run the two generated suites. They
     passed at this point during planning.
   - Commit: "Generate admin auth with `cumulus g auth` (cumulus <sha>)".
     This commit is the baseline: `git diff <this commit> HEAD -- <the 16
     paths>` is the record of every divergence.
4. **Fix the two pins the new models break** (same commit or the next):
   `ImportIntegrationTests.swift:184` and the `seeded:` line (final wording
   in step 8).

### prose-swift: adapt

5. **`User` on `Identity`** (rows 2, 8).
   - Stored fields: `id, email, identityID, passwordDigest, role, password,
     passwordConfirmation, createdAt, updatedAt`.
   - Validations: presence, format and uniqueness of `email`, and the
     password rule. Email normalization in `beforeValidation` stays.
   - `checkPassword` order, to match Rails' error order: blank (create
     only); too long; confirmation; then too short, uppercase, lowercase,
     number, symbol. Messages unchanged.
   - `Identity.name(displayName:email:)`: the trimmed display name, or when
     that is empty the part of `User.normalize(email)` before the first `@`.
   - Rails' `role` column defaults to writer; the Swift initializer keeps
     `role` required. No default is added.
6. **Setup, the site and the dashboard stub** (rows 2, 3, 7).
   - `SiteSetting.current(on:)`: `first(on:)`, else `create` one with
     `name: "Prose"`, `description: "A thoughtfully crafted publication"`
     (`site_setting.rb:21`) and the struct's other defaults. Two first
     requests at once can create two; Rails has the same race.
   - `LoadAdminSite` sets `Current.site` only. The public `LoadSiteContext`
     is untouched.
   - Routes: `Group(before: LoadAdminSite(), StartFormToken()) { adminSetup;
     adminSession; Group(before: RequireAuthentication()) { adminRoot } }`.
   - `SetupController.create`, in this order:
     1. redirect if any user exists;
     2. decode `User.Setup`;
     3. build the `Identity` in memory (new `ObjectID`, the name rule,
        `isAuthor: true` — Rails' `Identity.authors` is "has a user");
     4. build the `User` with that `identityID`, `setPassword`, `create`.
        A `ValidationFailed<User>` re-renders with 422, the typed display
        name and email, and **nothing written**;
     5. write the identity. If that throws, delete the user and rethrow;
     6. `startSession`, redirect to `/admin` with
        "Welcome to \(site name)! Your admin account has been created."
   - Say in the controller's doc comment that the two writes are not one
     transaction (Rails wraps them in one), and why the user goes first.
   - `DashboardController.show` reads the identity by `Current.user`'s
     `identityID` and passes its name. If the identity is missing, show the
     email. Do not add an identity to `Current`: Rails' `Current.identity`
     means the signed-in *reader*, a different thing (M3).
7. **Views** (rows 4–6). Copy Rails' markup and classes.
   - `layouts/admin_auth.html`: `<html class="h-full bg-gray-50">`; the
     title; viewport; `<meta name="robots" content="noindex,nofollow">`;
     `{ context.csrfMetaTags }`; the same stylesheet links
     `layouts/public.html` uses for Rails' `stylesheet_link_tag :app`;
     `{ context.importmapTags }`; the site name `<h1>`; the `:auth` flash
     variant from `_flash.html.erb` (alert first, then notice); the content
     wrapper. `csp_meta_tag` is left out: Prose's CSP initializer is all
     comments, so the tag renders nothing (confirm by reading
     `config/initializers/content_security_policy.rb`).
   - Titles: "Sign in — \(site name)" and "Setup — \(site name)".
   - `admin/sessions/new.html`: labels "Email" and "Password", the
     `admin_input_classes` string from `admin_helper.rb:62` written out,
     submit "Sign in". The passkey block is not ported; say so with
     `TODO(M5)` in a Swift `///` comment on the controller, not in the
     template (an HTML comment would ship in the page).
   - `admin/setup/new.html`: the message "Create your admin account to get
     started.", labels "Display name", "Email", "Password", "Password
     confirmation", submit "Create account".
   - `components/form_errors.html`: the red box and
     `<ul class="list-disc pl-5 text-sm text-red-700">`, for the no-heading,
     empty-`wrapper_class` call the setup page makes. Do not add the
     `heading` parameter until a page needs it (#218).
   - The typed email stays in the sign-in field after a failure (generated
     behaviour, pinned by the generated test). Rails' form does not refill
     it; keep the generated behaviour and note it in the PR body.
8. **Seeds.**
   - `DevUsers`: `admin@example.com` (admin) and `writer@example.com`
     (writer), password `P@ssw0rd!Strong1` as a constant in the file, as in
     `db/seeds.rb`.
   - Each is `User.where(\.email == …).firstOrInsert(on: db) { … }`, with
     `passwordDigest: try app.password.hash(DevUsers.password)` computed
     **inside** `make`, so a second run hashes nothing. `password` and
     `passwordConfirmation` are nil: `insert` runs no hooks and would store
     them otherwise.
   - **Which identities (interpretation, flagged):** Rails seeds "Alice
     Thornton" and "Ben Carroway" with their users. The port's data set
     (#127) is deliberately its own and already has author identities. The
     admin links to the seeded `ada` identity and the writer to `grace`, so
     the identity and author counts, `SeedsTests`' route matrix and
     `bin/demo-m1`'s pins do not move. Take both ids from what
     `firstOrInsert` returned.
   - The printed line becomes `seeded: posts 14, categories 4, tags 9,
     identities 4, pages 2, site_settings 1, users 2, sessions 0` (expected
     from the models order; confirm against the command's output). Update
     `SeedsTests.seededLine`, `DevData`'s header comment, `README.md` and
     `bin/demo-m1`'s `EXPECTED`.
9. **Tests** (see Test Strategy). While adapting, keep checking the diff
   against the baseline commit. Any hunk in a generated file that maps to no
   row in the divergence table stops the work: decide "port-only" or
   "generator gap", add the row to the PR body, and for a gap that blocks,
   go to step 2's fallback.
10. **Deploy files** (row 10).
    - `compose.yaml`: `SECRET_KEY_BASE: ${SECRET_KEY_BASE:?…}` on the app
      service, with a comment giving `openssl rand -hex 64`. The entrypoint's
      `db prepare` boots `configure` too, so the variable must reach it; the
      image build's `App assets build` needs none (ADR 0018, read in
      `Secrets.swift`).
    - `bin/demo-m1`: export a generated value before the first compose call.
    - `.env.example`, `README.md`, `CLAUDE.md` as listed.
    - If Docker is reachable, run `bin/demo-m1` to the end. It also proves
      the generated controllers compile on Swift 6.2 (see Risks). If Docker
      is not reachable, say so with an unchecked box in both PR bodies.

### Close out

11. **Gates.**
    - prose-swift: `bin/check` with MongoDB up (so the Mongo suites run
      rather than skip), and once more with `CUMULUS_TEST_MONGO_URL`
      pointing at a closed port to prove the new suites skip cleanly.
    - cumulus: `bin/check` on this branch. The generator did not change, so
      the `CUMULUS_GENERATOR_BUILD=1` run is not needed — unless step 2's
      fallback touched `Sources/cumulus`.
12. **File the evidence** in `nwwatson/cumulus`, after checking open issues
    for duplicates:
    - one `kind:gap`, `area:cli` issue for row 1: `g auth` cannot be used in
      an app that already has `app/models/Current.swift`, which is the name
      the conventions skill teaches for request context. Quote the refusal
      and the manual merge. State the problem; do not design the fix there.
    - one `area:cli` follow-up issue for rows 8, 9, 10 and 13, each with the
      hunk or the missing line as evidence. Leave out any row the finished
      port did not in fact need.
    - Put the full "divergence → class → issue" table in the prose-swift PR
      body, built from the baseline diff.
13. **cumulus commit:** this plan, the ledger tick with the new follow-up
    boxes, and the agent-memory files by explicit path. Message: "Plan #216
    and tick it in the M2 ledger"; the body names M2.
14. **Merge order.** With no framework change: the prose-swift PR merges
    first, then the cumulus PR, which closes #216. With a framework change
    (step 2's fallback): the cumulus PR first, restore the main checkout to
    `master` and pull, re-run prose-swift's `bin/check`, then merge the
    port.

## Test Strategy

All in prose-swift, Swift Testing, `VaporTesting` request tests through the
real route table and a real MongoDB. No mocked driver.

**`AuthTestDatabase`** (new support file): `SiteTestDatabase.withApp(database:
"prose_swift_auth_test", dropping: [User.self, Session.self, Identity.self,
SiteSetting.self])` then `configureServices(app)`. The suite is `.serialized`
and gated with `.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") {
await TestDatabase.isReachable() }`, as every other Mongo suite here is. It
is the only writer of that database. Tests write `App.Session` (Vapor has a
`Session` too).

**Suite "Auth"** (`AuthTests.swift`). Keep all 17 generated cases, adapted
to the new helper and to `Identity`. Each acceptance criterion and the case
that proves it:

| Criterion | Case |
|---|---|
| Empty `users`: `GET /admin` → `/admin/setup/new` | generated "a protected route redirects to setup with no users, else to sign-in with the alert" |
| Valid setup creates an admin and its identity, signs in, lands on `/admin` with the welcome | generated "setup creates an admin and signs in", extended: one `Identity` exists, its `name` is the typed name, `isAuthor` is true, `user.identityID` is its id; the body contains "Welcome to Prose! Your admin account has been created." (the site name comes from a seeded `SiteSetting` with a distinctive name in one variant, so the test proves interpolation rather than a literal) |
| Setup unreachable once a user exists | generated "setup redirects once a user exists" and "setup POST redirects once a user exists" (also: no second identity) |
| Sign-in success, "Signed in successfully." | generated "login succeeds" |
| Wrong credentials: 422, "Invalid email or password." | generated "login fails with 422 and the alert" |
| Email case-insensitive and trimmed | generated "login succeeds" (it posts `" ADA@Example.com "`) and "email is normalized and unique in any letter case" |
| Sign-out removes the session document and cookie, redirects with "Signed out successfully." | generated "sign-out deletes the cookie and the session", extended to fetch `/admin/session/new` afterwards and assert the notice text; **new** "a real DELETE with the token header signs out" (`DELETE /admin/session`, `browser.headers`, no body) |
| Expired session is signed out and deleted | generated "an expired session is signed out and its document deleted" |
| Password complexity, error shown, 422 | generated "setup refuses a bad password and stores nothing", extended: zero identities; **new** parameterized case over five passwords, each missing exactly one rule (11 characters; no upper; no lower; no digit; no symbol), asserting that rule's `<li>` and 422; **new** order pin: with a mismatched confirmation and a short password, the confirmation `<li>` comes before the too-short `<li>` |
| CSRF on every form; tokenless sign-in refused | `AuthFormTests` pins `form["authenticity_token"]` on all three forms; **new** "a sign-in POST with no token is refused": cookies only, no `X-CSRF-Token` header and no field → 422, no session; **new** "the form's own field is enough": the field value read with `RenderedForm` from the fetched page, no header → 303 |

New cases beyond the criteria:

- "a blank display name takes the email's local part": setup with
  `displayName` of spaces and `Grace.Hopper@Example.com` gives an identity
  named `grace.hopper`.
- "setup works on a database with no SiteSetting": the page is 200, one
  `SiteSetting` now exists with name "Prose", and a second request creates
  no second one.
- "a failed setup writes nothing": zero users, identities and sessions.
- "the dashboard names the signed-in user from their identity".

**Suite "Auth forms"** (`AuthFormTests.swift`, no database): the four
generated cases, with `AdminSetupNew(displayName:email:errors:)`, the new
error-box markup string, and `AdminDashboardShow(displayName:)`. Pages now
read `Current.site`, so these render inside `RequestScope.run { Current.site.value = … }`,
as `LayoutTests.swift:20` does.

**Suite "Development seeds"** (`SeedsTests.swift`):

- the `seeded:` line and count pins updated (not a regression: two new
  collections are registered);
- `withSeededApp` also drops `users` and `sessions`;
- **new** "the two development users are seeded once": after two runs there
  are exactly two users, with the roles and emails above, no stored
  `password`, each `identityID` resolving to the `ada` and `grace`
  identities, and digests unchanged by the second run;
- **new** "the seeded admin can sign in": through the sign-in form with the
  seeds' password constant, landing on `/admin`.

**Existing tests that change, and why that is not a regression:**
`ImportIntegrationTests.swift:184` (the app now registers more models than
the importer writes) and the seeded line (above).

**Not golden-file work.** No template-compiler behaviour changes. No
generator test changes in cumulus.

**Mutants worth running by hand before the PR** (revert each):
remove `StartFormToken()` from the admin group (the form pages must 500 or
the token tests fail); drop `isAuthor: true`; swap the two writes in setup
(the "failed setup writes nothing" case must fail); make the display-name
fallback use the raw email (the lowercase pin must fail).

## Non-Goals

- **No change to the generator or its template** in this PR. Rows 1, 8, 9,
  10 and 13 are filed as issues, not fixed here.
- **No admin layout, sidebar, real dashboard or sign-out placement.** #217
  owns `layouts/admin.html` and replaces the stub page. Do not port
  `_admin_sidebar_content.html.erb`.
- **No passkeys, API tokens, `require_admin`, role gating or profile
  editing** (issue, M5). `User.Role` exists and is stored; nothing reads it.
- **No session resume on public pages.** Rails runs `resume_session` on
  every request; ADR 0029 fences that to M3. `Current.user` stays readable
  only behind `RequireAuthentication`.
- **No `Current.identity`, `Current.subscriber`, magic links or reader
  sign-in** (M3).
- **No locale handling.** `set_locale` and `es.yml` are not ported (no
  i18n); texts are the English strings written out.
- **No `allow_browser` check, no CSP.**
- **No change to the public `LoadSiteContext` or `SiteSetting.single`.**
  Public pages on an empty database behave as M1 left them.
- **No `csrfMetaTags` in `layouts/public.html`.** Public pages have no
  forms in M2 and are outside `StartFormToken`.
- **No Identity validations** (`name` presence, handle rules). Admin
  profile editing brings them.
- **No transactions, and no public "validate without writing" API.** The
  setup flow orders its two writes instead.
- **No TTL index on `sessions`** (#214), no sweeping of expired sessions.
- **No new seeded identities** for Alice Thornton and Ben Carroway, and no
  edit to `docs/demos/m1/`.
- **Nothing in `g model|controller|scaffold`** (#213, designed in a
  parallel session).
- **No fix for the tailwind stylesheet test** if step 1 shows it failing
  on `master`.

## Risks

- **The main cumulus checkout is shared.** Fast-forwarding it in step 2
  changes what every prose-swift build sees. It is clean and on `master`, so
  the pull is safe, but if step 2's fallback detaches it, other sessions
  that expect `master` there will be surprised: restore it promptly.
- **Two writes without a transaction.** A crash between creating the user
  and its identity leaves a user whose identity is missing. The dashboard
  stub tolerates it; #217's layout must too. Recorded in the controller's
  doc comment.
- **`SiteSetting.current` writes on a GET.** That is Rails' behaviour, and
  the "no action writes" pins in the public suites do not cover admin
  routes. Keep it out of `LoadSiteContext`.
- **Swift 6.2 on Linux was not probed in this plan.** PR #243 reports the
  generated app building and passing in `swift:6.2-noble`, and the 6.2
  hang (#194) concerned route actions over file-private types. The
  adaptations here add none, but `bin/demo-m1`'s image build is the only
  Linux proof for the adapted code: give it a timeout, and if Docker is
  down, build prose-swift in a `swift:6.2-noble` container when it is back.
- **Production cookies are `Secure` and `__Host-` prefixed.** `bin/demo-m1`
  only fetches public pages over plain HTTP, so it is unaffected; signing
  in over HTTP against the production image will not work. That is #219's
  concern, not this issue's.
- **The seeded password is public** (it is in Rails' seeds too). `db seed`
  refuses production without `--allow-production`; the README says the
  demo's users are not for a real deployment.
- **`firstOrInsert` never updates.** A development database seeded before
  this PR gains the users on the next `db seed`; one seeded after it keeps
  its digests even if the constant changes. Same rule as every other seed.
- **Sync bcrypt inside `make`** blocks a thread for about a quarter of a
  second per user at cost 12, in a one-shot command. Acceptable; do not
  move it into request code.
- **Template drift.** prose-swift is never regenerated. `git diff b1af43b
  origin/master -- Sources/cumulus/AppTemplate` is two lines (read): the
  `CumulusTesting` product, which step 3 adds, and `{ context.csrfMetaTags }`
  in the template's `application.html`, which the port takes in
  `admin_auth.html` only (see Non-Goals for the public layout).

## Complexity Assessment

**medium** — lower than the `complexity:high` label: the generated code
already builds and passes in prose-swift once `Current.swift` is merged, no
framework change is expected, and what remains is one model relinked to
`Identity`, five templates restyled, a seeds file and about ten new test
cases, spread over two repositories with a fixed order.

## Amendment (review fixes, 2026-12-07)

The port is built: prose-swift `issue-216-admin-auth` at 4a8b02d
(nwwatson/prose-swift#10), cumulus `automated/issue-216-port-auth-5cb249` at
debdcbe (PR #247). The review found nothing blocking. The user chose to fix
its non-blocking items 1–3 before merge. This section plans those fixes and
supersedes the original plan wherever the two disagree (steps 6 and 8, and
the Risks bullets "`SiteSetting.current` writes on a GET" and "The seeded
password is public").

All three fixes are **port-only app code in prose-swift**. None reveals a
framework or generator gap, none edits a file the generator wrote except
`SetupController.swift` (already under divergence row 2), and no new row is
needed in the divergence table. No new app-developer API, so no ADR.
Nothing under cumulus `Sources/` or `Tests/` changes.

### Decisions

**1. An anonymous request no longer creates the `SiteSetting`.**
Chosen: the reviewer's third option, in this form — `LoadAdminSite` uses
the stored document; when there is none it creates one **only if a user
exists**, and otherwise sets `Current.site` to an unsaved default (name
"Prose", description "A thoughtfully crafted publication", the same values
`SiteSetting.current(on:)` writes).

- Why not the README note alone: it leaves a deployed site one crawler
  request away from a refused import. A note does not fix a write that an
  unauthenticated GET can cause.
- Why not teaching the importer to ignore a lone default document: the
  importer's "refuse a populated database" check is its safety rule, and
  "is this document the default?" is a comparison that goes stale the first
  time a default changes. It also leaves the write-on-anonymous-GET in
  place.
- Why "only if a user exists" rather than a third write inside setup: setup
  already makes two writes with no transaction. A third would add a new
  failure state (account made, no settings document, public pages failing
  with `SiteSettingMissing`, nothing to repair it). With this rule setup
  writes nothing new, and the redirect to `/admin` that follows a successful
  setup creates the document on arrival. It also repairs itself: any later
  admin request recreates a missing document.
- Setup still works on an empty database, which is why the filter exists:
  the setup page and the welcome flash read the unsaved default's name.
- What remains true and goes in the README: the importer still refuses once
  setup has run (there is an identity and, after the first admin page, a
  settings document), and `--replace` after setup drops `identities`, so
  the admin's `identityID` points at nothing. The order is "import first,
  then set up". That is the reviewer's first option, kept as documentation
  beside the code fix.
- Known small window: between a successful setup POST and the next admin
  request, public pages still fail as they did before setup. The browser's
  own redirect closes it.

**2. The development users are seeded only in development and testing.**
Chosen: the code fix. `seeds(_:_:)` calls `DevUsers.seed` only when
`app.environment` is `.development` or `.testing`; every other environment
(production, and any custom one such as staging) gets the content and no
users.

- ADR 0025 does not conflict: §1 hands the seeds function the `Application`
  so it can decide such things, and §3's guard is about whether seeding runs
  at all, not what it writes.
- An allow-list, not "skip production": a staging host is also a real host.
- Consequences to carry through: `App db seed --allow-production` prints
  `… site_settings 1, users 0, sessions 0`, so `bin/demo-m1`'s `EXPECTED`
  changes again; setup stays reachable on the demo container; and #219's
  production-shaped demo must create its admin through setup rather than
  sign in as a seeded user (say so in a comment on #219).

**3. The setup rollback gets a test through one small seam, and a failed
rollback is logged, not swallowed.**

- Seam, app-side and internal: the two-write sequence moves out of the
  action into one function on `Admin.SetupController` that takes the
  identity write as a closure parameter whose default is the real
  `identity.create(on:)`. The action calls it with the default. A test
  calls it with a closure that throws. Nothing else is injectable. No
  protocol, no new type.
- Why test it at all: a no-op in place of the delete survives the suite
  today, and the state it guards against (setup closed, an admin account
  with no identity) cannot be undone from the browser.
- When the rollback itself fails: the function logs at error level, naming
  the user's id and saying that the account exists without an identity and
  setup is now closed, then rethrows the **original** identity error (the
  request is a 500 either way). The resulting state is the one the
  controller's doc comment already describes for a crash between the two
  writes: the account can sign in and the dashboard shows the email. The doc
  comment gains the recovery step: delete the `users` document with the
  logged id and run setup again.
- Explicit decision not to test: the rollback-failure branch itself. Forcing
  it needs a second seam (an injectable delete) for one log line; it is
  verified by reading. Say so in the PR body.

**Not fixed here, by decision:**
- Review item 4 (a flaky pre-existing test): the PR body is corrected and an
  issue filed; no code change in this PR.
- Review item 5 (sign-in POST's guard is unpinned): generated code, so it
  goes to cumulus#246 as a comment.
- The review's nits (the `ImportIntegrationTests` subset assertion, grapheme
  versus code-point length, the `required` display-name input) stay as they
  are unless the user asks.

### Files to Touch

prose-swift, branch `issue-216-admin-auth`:

- `app/filters/LoadAdminSite.swift` — the three-way rule from decision 1;
  the doc comment says when it writes and why an anonymous request on an
  empty database never does.
- `app/models/SiteSetting.swift` — an unsaved default value that
  `current(on:)` and `LoadAdminSite` both build from, so the two cannot
  drift; `current(on:)`'s doc comment no longer says the admin always
  creates.
- `app/config/seeds.swift` — the environment check around `DevUsers.seed`,
  through a small pure function (below) so it can be tested without a
  production boot.
- `app/seeds/DevUsers.swift` — `DevUsers.isSeeded(in: Environment) -> Bool`
  (development and testing only); the header comment says where the users
  are and are not written.
- `app/controllers/admin/SetupController.swift` — the two writes move into
  the function with the closure parameter; the rollback failure is logged;
  the doc comment gains the rollback-failure state and the recovery step.
- `Tests/AppTests/AuthTests.swift` — changed and new cases (Test Strategy).
- `Tests/AppTests/SeedsTests.swift` — new cases for the environment rule.
- `bin/demo-m1` — `EXPECTED` ends `users 0, sessions 0`; its header comment
  if it names the users.
- `README.md` — Admin section: the users are seeded in development and
  testing only; "import first, then set up", and what `--replace` after
  setup does. Deploy section: beside the `db seed --allow-production`
  recipe, one sentence that it writes content and no users. Seeds section:
  the count line differs by environment.

cumulus, this branch:

- `docs/plans/issue-216.md` — this amendment.
- `.claude/agent-memory/issue-planner/project_port_auth_facts.md` and
  `MEMORY.md` — if changed by the amending session; staged by explicit path.

### Order of Operations

A1. **Site setting** (decision 1). Change `SiteSetting` and `LoadAdminSite`.
    Update the existing case "setup works on a database with no SiteSetting,
    and creates one once" first, so it fails for the right reason, then make
    it pass.
A2. **Seeds** (decision 2). Add `DevUsers.isSeeded(in:)`, guard the call in
    `seeds(_:_:)`, update `bin/demo-m1` and the README lines.
A3. **Rollback** (decision 3). Extract the function, add the log line, add
    the test, update the doc comment.
A4. **Mutants, by hand, each reverted:**
    - make `LoadAdminSite` call `SiteSetting.current(on:)` unconditionally
      (the anonymous-request cases must fail);
    - make it never create (the "after setup" case must fail);
    - make `isSeeded` return true (the production case must fail);
    - replace the rollback delete with a no-op (the new rollback case must
      fail).
A5. **Gates.** prose-swift `bin/check` with MongoDB up; run it three times,
    because of the flaky test below, and record each result. If Docker is
    reachable, `bin/demo-m1` to the end (it now also proves the production
    seed line); if not, an unchecked box in the PR body.
A6. **Correct the prose-swift PR body** (review item 4). The gate statement
    must name every failure a reader will see, each marked as present before
    this PR:
    - `PagesControllerTests.swift:122-123`, `/assets/tailwind.css`
      (git-ignored build output absent);
    - `TaxonomyControllerTests.swift:94`, intermittent: `HTTP.base`
      (`Tests/AppTests/Support/HTTP.swift:38`) is computed twice and the two
      reads can straddle a second boundary.
    Also add to the body: the three fixes, the "rollback-failure branch is
    verified by reading" statement, and the changed production seed line.
A7. **File and comment.**
    - prose-swift issue for the flaky `HTTP.base` test (state the cause;
      the fix is to read it once per test; not fixed in this PR).
    - Comment on cumulus#246 with review item 5: removing
      `redirectUnlessNeeded` from `SessionsController.create` survives the
      generated suite; only the GET is tested.
    - Comment on cumulus#219: the production demo has no seeded users;
      its admin comes from setup.
A8. **Commits.** prose-swift: one commit, "Keep anonymous admin requests
    from writing, seed users in development only, and pin the setup
    rollback", body naming M2 and cumulus#216. cumulus: one commit with this
    amendment (and memory files by explicit path). Push both. Merge order is
    unchanged: prose-swift#10 first, then cumulus#247.

### Test Strategy

Swift Testing request tests against the real MongoDB, in the existing
suites and on their existing databases. No mocked driver.

**Suite "Auth"** (`AuthTests.swift`, database with no `SiteSetting`, via the
existing `withAuthApp(site: nil)`):

- **changed** "setup works on a database with no SiteSetting": the page is
  200 and shows "Prose", and `SiteSetting.count` is still **0** afterwards.
  The old assertion (one document after a GET) is removed on purpose: that
  write is the defect.
- **new** "an anonymous visit to an empty database writes nothing the
  importer counts": `GET /admin` (303 to setup), `GET /admin/setup/new`,
  `GET /admin/session/new` and one refused setup POST; then every value of
  `ProseImporter.counts(on:)` is 0. Asserting through the importer's own
  count is the point: it is the check `App import` makes.
- **new** "setup on an empty database creates the settings document on the
  first admin page": a valid setup POST answers 303 with the welcome text
  naming "Prose"; after following it to `/admin` there is exactly one
  `SiteSetting`, named "Prose"; a second admin request creates no second
  one; and `GET /` now answers 200.
- **new** "a stored SiteSetting is used as it is": with a seeded document of
  a distinctive name, the setup page shows that name and the count stays 1
  (keeps the existing interpolation pin honest under the new rule).
- **new** "setup deletes the user when the identity cannot be written":
  calls the extracted function with an identity write that throws a marker
  error; expects that same error, zero users, zero identities, zero
  sessions.

**Suite "Development seeds"** (`SeedsTests.swift`):

- **new** "the development users are seeded in development and testing
  only": `DevUsers.isSeeded(in:)` is true for `.development` and `.testing`,
  false for `.production` and for `Environment(name: "staging")`.
- **new** "seeding a production environment writes content and no users":
  on the seeds suite's database, set `app.environment = .production` after
  `configureServices` (so no `SECRET_KEY_BASE` is needed), run
  `db seed --allow-production` through the existing `Self.db` helper, and
  expect the printed line to end `users 0, sessions 0`, `User.count == 0`,
  the content counts unchanged, and `GET /admin` to redirect to setup.
  Setting `environment` after boot is unprobed; if the command path objects,
  call `seeds(app, db)` directly with the environment set and assert the
  counts.
- unchanged: the testing-environment cases keep `users 2` and the seeded
  admin's sign-in.

**Existing pins that change, and why that is not a regression:** the
"creates one once" assertion above (the behaviour it pinned is the review
finding), and `bin/demo-m1`'s `EXPECTED` (production no longer gets users).

**Not tested, by decision:** the rollback-failure log branch (decision 3).

### Risks

- **`LoadAdminSite` runs one more query on the empty path** (does a user
  exist) and none on the normal path. No index is needed; it stops after one
  document.
- **A site whose settings document is deleted while users exist** gets a
  default one back on the next admin request, including an anonymous one.
  That is Rails' behaviour and is not the importer scenario, which needs an
  empty database.
- **`bin/demo-m1` cannot be checked without Docker.** Its `EXPECTED` line is
  derived from the new production test's output; copy the string from that
  test, do not retype it.
