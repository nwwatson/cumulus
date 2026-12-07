# Issue #212: CLI: `cumulus g auth` — User, Session, sessions controller, auth filters, setup-when-empty

Planned against `master` at b1af43b (#210 merged as PR #240; #211 open in a
parallel session, branch `automated/issue-211-datetime-local-b3f74b`, no
commits or plan yet). "Read" means checked in a checkout or source file
during planning. "Probed" means compiled or run. Anything marked **unprobed**
has a named fallback in this plan.

## Understanding

Replace the placeholder `Generate` command in `Sources/cumulus/CLI.swift`
with a real `cumulus g auth`. Run inside a `cumulus new` app, it copies a
fixed set of app files out of a new bundled resource tree
(`Sources/cumulus/AuthTemplate/`). It prints a Rails-style `create …` line
for each file. Then it prints the lines the developer adds by hand. It edits
no existing file (ADR 0029 §5).

The generated files reproduce the Prose behaviour ADR 0029 lists as ported.
They use only framework API that is already on `master`, plus #211's
`RenderedForm`:

| Generated | Prose source read | Behaviour |
|---|---|---|
| `User` | `app/models/user.rb`, `user/authenticatable.rb`, `concerns/identity_backed.rb`, `validators/password_complexity_validator.rb` | email trimmed and lowercased; presence, format (`URI::MailTo::EMAIL_REGEXP`), uniqueness; bcrypt digest; role `admin`/`writer`; `displayName` (#216 swaps in `Identity`) |
| `Session` | `app/models/session.rb` | 43-character token (`SecureToken.urlSafe(bytes: 32)`), `expiresAt` 14 days out, IP address, user agent cut to 500 characters |
| `Session.resume`, `startSession`, `endSession`, `RequireAuthentication` | `concerns/authentication.rb`, `concerns/authorization.rb` (`require_staff`) | ADR 0029's samples. `resume` deletes an expired or userless session and its cookie, as Prose's `resume_session` does |
| `Admin.SessionsController` | `admin/sessions_controller.rb` | new, create and destroy. Sends you to setup when there are no users, and to `/admin` when you are signed in. A failed sign-in answers 422 with "Invalid email or password." |
| `Admin.SetupController` | `admin/setup_controller.rb` | Creates the first user as admin. Sends you to `/admin` once any user exists |
| `Admin.DashboardController` | `admin/dashboard_controller.rb` (stub only) | A starter page for signed-in users, with a sign-out form |
| Views | `admin/sessions/new`, `admin/setup/new`, `layouts/admin_auth`, `admin/shared/_form_errors` | Plain HTML forms with `{ context.csrfTokenField }`, the error box, and a layout that shows flash |

**Flash text is copied from `config/locales/en.yml`:**
- sign-in: "Signed in successfully."
- sign-out: "Signed out successfully."
- sign-in required: "Please sign in to continue."
- setup: Prose says "Welcome to %{site_name}! Your admin account has been
  created." The generated app has no site name, so it says "Welcome! Your
  admin account has been created." That is the one deliberate text change.

**Password rules, as probed against ActiveModel 8.1 and Prose's validator:**
- Prose's complexity rules apply only when a password is given: at least 12
  characters, plus an uppercase letter, a lowercase letter, a number and a
  symbol, each with Prose's message.
- `has_secure_password` adds three rules:
  - "Password can't be blank" on create;
  - a 72-byte maximum, where Rails says only "is too long";
  - "Password confirmation doesn't match Password".
- The generated maximum message is "is too long (maximum is 72 bytes)". That
  is a deliberate change: bytes are not characters, so Rails' message misleads.

**The open design point that ADRs 0026 §4 and 0030 §6 hand to this issue:**
where a model keeps input it never stores, such as `password`. This plan
settles it with app code only:
- `User` declares `var password: String?` and `var passwordConfirmation: String?`
  as ordinary stored optionals.
- The `.custom` rule reports on `\.password` and `\.passwordConfirmation`.
  Both are real stored fields, so `errors.add(\.password, …)` does not trap,
  and the full messages read "Password …".
- `beforeSave` sets both to `nil`. `@Model` leaves a `nil` optional out of the
  document, so the plaintext never reaches the database. `create` writes
  the copy taken after the hooks run.
- Hashing happens before `create`, through
  `user.setPassword(_:confirmation:using:)`, which takes an
  `AsyncPasswordHasher`:
  - the controller passes `req.password.async`;
  - tests and seeds pass `app.password.async`.
  - This mirrors Rails, where `password=` hashes on assignment, before
    validation. The hook cannot hash: `WriteContext` has no request, and
    hashing there would skip the test cost line.
- This needs no framework change and no new public API.

**Interpretations this plan is written against:**

1. **#211 must merge first. This is a hard prerequisite, not a soft one.**
   Generated tests import `TestBrowser` and `RenderedForm` from the
   CumulusTesting **product**. Today CumulusTesting is in no product
   (`Package.swift`: "Not in any product"). `RenderedForm` does not exist,
   and the app template's `AppTests` does not depend on CumulusTesting. #211
   adds all three (its acceptance criterion 1). Without them, the generated
   tests cannot meet "each form has a round-trip test" or "generated tests
   use `TestBrowser`". So step 0 waits for #211 and rebases onto it. What
   this plan needs from #211 is listed under Risks. The datetime-local
   helper is **not** used: the auth forms have no date field.
2. **"Generated tests use `TestBrowser`"** (the ADR 0032 sub-box) means
   the tests `cumulus g auth` writes. The `cumulus new` app has no form, so
   its `AppTests` does not change. The other half of the sub-box is the
   `cumulus new` layout gaining `{ context.csrfMetaTags }`, which is one line
   in `AppTemplate/app/views/layouts/application.html`.
3. **"`cumulus new` is unchanged: auth is opt-in"** means `cumulus new` writes
   no auth file. The layout line from point 2 is the only change to what
   `cumulus new` emits.
4. **Run against the generated app's database.** The issue asks that the
   generated app's tests pass against Mongo. The gated test runs
   `swift test` in the generated app with `CUMULUS_TEST_MONGO_URL` pointed
   at a database of its own, `cumulus_generated_212`, and drops it
   afterwards. When Mongo is unreachable it skips only that step, as the
   existing gated test does (`NewCommandTests.generatedAppBuildsAndServesThePage`).
   The generated app's own tests need Mongo. So do the `AppTests` that
   `cumulus new` already writes, which boot `configure` and connect. They do
   not skip themselves, and that convention is kept.
5. **Command shape:** `cumulus g auth [directory] [--force]`. The
   `directory` argument defaults to `.`, like `cumulus dev`, `db` and
   `routes`, and is checked by `Dev.applicationDirectory`. `--force`
   overwrites, and those lines print `force` instead of `create`, as Rails'
   generators do.

## Milestone

**M2, Admin CRUD.** PRD §5: "Generated auth (sessions + bcrypt)". PRD §4.7
says auth is generated into the app.

The Prose need: the admin's first-user setup, sign-in and sign-out
(`admin/setup_controller.rb`, `admin/sessions_controller.rb`,
`concerns/authentication.rb`). The M2 acceptance line, "write and publish a
post through the Swift admin", needs a signed-in admin. #216 ports Prose's
authentication by running this generator.

## ADR Coverage

- **`cumulus g auth`, its printed lines, the generated file set and the
  generated code's shape:** ADR 0029. §5 gives the generator, files and
  printed lines; §1–4 give the session, flash, `Current` and passwords; §6
  gives cookies; §7 gives form tokens.
- **Typed `Resource`/`Root`/`Namespace` routes, `req.form` Drafts and
  `FormOutcome`:** ADR 0027.
- **Plain-HTML forms, the error box and the round-trip tests:** ADR 0028.
- **`TestBrowser` in the generated tests, the `autocomplete="off"` field,
  and the `cumulus new` layout follow-up:** ADR 0032.
- **The `[directory]` argument and `--force`:** these come from the issue
  text and the existing `dev`/`db`/`routes` commands. They add no new design.
- **Where `password` lives before hashing:** ADR 0026 §4 and ADR 0030 §6
  hand this decision to #212. It is decided above in app code only, with no
  framework API. It is recorded in the generated `User`'s `///` comments, in
  the conventions skill (step 9) and in the PR body. If review asks for an
  ADR record, the fix is a short extends-record of 0026 in the same PR. That
  does not block this work.
- **Framework API added: none.** Every generated call already exists on
  `master` or comes with #211:
  - `RequestLocal`, `BeforeFilter`, `Abort.redirect(to:)`,
    `Resource(new:create:destroy:)`, `Root(in:)`, `Namespace`,
    `Group(before:)`, `StartFormToken`;
  - `req.signedCookies`, `req.flash`, `req.resetFormToken()`,
    `SecureToken.urlSafe`, `render(_:alert:)`, `FormOutcome`, `req.form`;
  - `@Model`, `ValidationRule.custom`, `beforeValidation`/`beforeSave`,
    `create`/`save`/`delete`, `where().exists`/`first`;
  - Vapor's `req.password.async` and `app.passwords.use(.bcrypt(cost:))`.

  **Bcrypt is in Vapor's own module** (read):
  - `.build/checkouts/vapor/Sources/Vapor/Bcrypt/Bcrypt.swift` declares
    `public var Bcrypt: BCryptDigest`, backed by Vapor's `CVaporBcrypt`
    target.
  - `Application.swift:157` sets `passwords.use(.bcrypt)`, and
    `BcryptHasher.swift` sets the default cost to 12.
  - `AsyncPasswordHasher.hash(_: String) -> EventLoopFuture<String>` and
    `verify(_:created:) -> EventLoopFuture<Bool>` run on the thread pool,
    and `.get()` awaits them.
  - So no dependency is added.

## Files to Touch

**Generator (CLI):**
- `Sources/cumulus/CLI.swift`: `Generate` becomes a command group. It gets
  `subcommands: [GenerateAuth.self, GeneratePending.self]` and
  `defaultSubcommand: GeneratePending.self`. `GeneratePending` is hidden
  (`shouldDisplay: false`) and keeps today's `generator` + `.remaining`
  arguments and its "lands with its milestone" line, so `cumulus g model …`
  is unchanged.
- `Sources/cumulus/GenerateAuth.swift` (new): the `auth` subcommand.
  - It takes `@Argument directory = "."` and `@Flag --force`.
  - `run()` checks the directory with `Dev.applicationDirectory`, prints a
    `create  <path>` or `force   <path>` line per file, then prints
    `AuthGenerator.instructions(manifest:)`.
  - `///` comments name the Rails analogue (`bin/rails generate
    authentication`) and the divergences.
- `Sources/cumulus/AuthGenerator.swift` (new): `struct AuthGenerator { let
  app: URL }`.
  - `templateRoot()` finds the bundled `AuthTemplate` through
    `Bundle.module`, and throws `GeneratorError.templatesMissing` if absent.
  - `files(from:)` lists the template's files, relative and sorted, reusing
    `AppGenerator.relativePath(of:under:)` and `isExcludedTemplateEntry`.
  - `generate(force:from:)` works in two phases. Phase 1 refuses with
    `GeneratorError.filesExist([String])` when any target path exists and
    `force` is false. Phase 2 creates the directories and writes the bytes
    verbatim. There are no placeholders.
  - It holds the printed snippets as static strings: `routesSnippet`,
    `modelsLine`, `configureSnippet`, `secretHint`, and `testingProductLine`,
    which is printed only when `Package.swift` lacks `CumulusTesting`.
- `Sources/cumulus/AppGenerator.swift`: adds a `filesExist([String])` case
  to `GeneratorError`, with its `description`: "these files already exist
  (pass --force to overwrite): …". No other change.
- `Package.swift`: the `cumulus-cli` target gets
  `resources: [.copy("AppTemplate"), .copy("AuthTemplate")]`. #211 also
  edits this file, in other hunks.

**Generated files: new resource tree under `Sources/cumulus/AuthTemplate/`.**
Every `.swift` file here must lint clean under the repo's `.swift-format`.
It is byte-identical to the app template's, and `bin/check` lints `Sources`.
None of these files may import a driver module, because `DriverBoundaryTests`
scans all of `Sources`.
- `app/config/auth_routes.swift`: `extension Routes` with `admin`,
  `adminRoot`, `adminSetup` and `adminSession`, exactly as in ADR 0029's
  surface.
- `app/models/User.swift`: the `@Model("users")` struct.
  - Stored fields: `id`, `email`, `displayName`, `passwordDigest`, `role`
    (a nested `enum Role: String, Codable, Sendable { case admin, writer }`),
    `password: String?`, `passwordConfirmation: String?`, `createdAt` and
    `updatedAt`.
  - `indexes`: `[Index(\.email, unique: true)]`.
  - `validations`:
    `.presence(\.displayName)`, `.presence(\.email)`,
    `.format(\.email, User.emailFormat)`, `.unique(\.email)`, and
    `.custom(passwordRules)`.
  - `emailFormat` is a computed static Regex, because `Regex` is not
    `Sendable`.
  - `beforeValidation` normalizes the email. `beforeSave` clears the two
    input fields.
  - Extension helpers:
    - `init(displayName:email:role:)`, which keeps the memberwise init;
    - `setPassword(_:confirmation:using:)`;
    - `static func normalize(_ email:)`;
    - `static func authenticate(_ login: Login, on req: Request) async throws -> User?`;
    - nested Drafts `User.Login { email, password }` and
      `User.Setup { displayName, email, password, passwordConfirmation }`.
- `app/models/Session.swift`: the `@Model("sessions")` struct.
  - Fields: `id`, `userID`, `token`, `expiresAt`, `ipAddress: String?`,
    `userAgent: String?`, `createdAt` and `updatedAt`.
  - `indexes`: `[Index(\.token, unique: true)]`.
  - `init(userID:request:)` lives in an extension. It sets the token, sets
    `expiresAt` to now plus 14 days, takes the IP from
    `req.remoteAddress?.ipAddress`, and cuts the user agent the way Rails'
    `truncate(500)` does: longer than 500 becomes the first 497 characters
    plus `...`.
  - `static func resume(_ req: Request) async throws -> (Session, User)?`.
- `app/models/Current.swift`: `enum Current` with `session` and `user`
  `RequestLocal`s, as in ADR 0029.
- `app/controllers/Authentication.swift`: `startSession`, `endSession` and
  `struct RequireAuthentication: BeforeFilter`, as ADR 0029 samples them.
  This is Rails' `concerns/authentication.rb`.
- `app/controllers/admin/Admin.swift`: `enum Admin {}`, the namespace the
  admin controllers live in (Rails: `module Admin`).
- `app/controllers/admin/SessionsController.swift`: `new`, `create` and
  `destroy`.
- `app/controllers/admin/SetupController.swift`: `new` and `create`.
- `app/controllers/admin/DashboardController.swift`: `show`.
- `app/views/layouts/auth.html`: `Layouts.Auth(title:)`.
  - In the head: charset, `noindex` robots meta, title,
    `{ context.csrfMetaTags }`, the tracked stylesheet and
    `{ context.importmapTags }`.
  - In the body: the two flash lines from ADR 0029, then `@children`.
- `app/views/admin/sessions/new.html`: `@template(email: String)`, a form
  with `id="session_form"`.
- `app/views/admin/setup/new.html`: `@template(user: User, errors:
  [String])`, a form with `id="setup_form"` that uses `<FormErrors>`.
- `app/views/admin/dashboard/show.html`: `@template(user: User)`. It shows
  `displayName`, and has a sign-out form with `id="sign_out_form"` and a
  `_method=delete` field.
- `app/views/components/form_errors.html`: the ADR 0028 error box,
  verbatim.
- `Tests/AppTests/AuthTests.swift`: one `@Suite(.serialized)` holding the
  request and model tests, driven by `TestBrowser`.
- `Tests/AppTests/AuthFormTests.swift`: `RenderedForm` round-trip tests,
  one per form. They need no database.

**`cumulus new` (the ADR 0032 follow-up):**
- `Sources/cumulus/AppTemplate/app/views/layouts/application.html`: add
  `{ context.csrfMetaTags }` in `<head>`, before the stylesheet link.

**Tests (framework repo):**
- `Tests/CumulusCLITests/GenerateAuthCommandTests.swift` (new): unit
  tests and the gated generate-then-build-then-test case.
- `Tests/CumulusCLITests/NewCommandTests.swift`: one new case. The
  generated `application.html` contains `{ context.csrfMetaTags }` and no
  auth file. `generatedTree` is unchanged.

**Docs:**
- `.claude/skills/cumulus-conventions/SKILL.md`: under "Sessions, cookies
  and flash", replace the closing "Users and sessions are app code…"
  bullet with a short `cumulus g auth` subsection. It covers the command,
  the printed steps, the password-input convention, `App.Session` in
  tests, and the sign-in and setup redirects.
- `docs/issues/m2/README.md`: tick `#212` and its ADR 0032 sub-box.
- `.claude/agent-memory/…`: only what the implementer learns. Stage
  explicit paths.

## Order of Operations

0. **Wait for #211, then rebase.**
   - Run `gh issue view 211 --json state`. Do not start until it is closed
     and merged.
   - `git fetch origin && git rebase origin/master`.
   - Re-read what #211 actually merged, and adjust the test code in steps
     6–7 to match:
     - the `CumulusTesting` product and its line in
       `AppTemplate/Package.swift`;
     - `RenderedForm`'s initializer, `decode`, `unsetFields(of:)` and
       subscript;
     - whether `RenderedForm` exposes `authenticity_token`. See
       Risks: #211's issue comment may forbid a second token reader;
     - any change to `NewCommandTests.swift`.
   - Check: `swift build` passes on the rebased tree.

1. **Command group.**
   - Edit `CLI.swift` as above. Add `GenerateAuth` as a stub that only
     parses.
   - Unit tests in `GenerateAuthCommandTests`:
     - `parseAsRoot(["g", "auth"])` gives `GenerateAuth` with
       `directory == "."` and `force == false`;
     - `["generate", "auth", "app", "--force"]` sets both;
     - `["g", "model", "Post"]` falls through to `GeneratePending` with
       `generator == "model"`.
   - **Unprobed:** that ArgumentParser's `defaultSubcommand` receives an
     unknown first word. `CommandParser.descendingParse` was read, and
     falls back to the default when no subcommand matches. If that test
     fails, keep one `Generate` command that dispatches on its `generator`
     string, with a `@Flag var force` declared before the `.remaining`
     array, and pin `["g", "auth", "--force"]` the same way.
   - Check: `swift test --filter GenerateAuthCommandTests`.

2. **Generator engine.**
   - Add `AuthGenerator`, the `GeneratorError.filesExist` case and the
     `Package.swift` resource line.
   - Create `Sources/cumulus/AuthTemplate/` holding only a `.keep`, so the
     engine is testable first. Delete the `.keep` in step 3.
   - Unit tests, writing into a temp app made by `AppGenerator`:
     - writes every template file byte for byte;
     - refuses a directory that is not an app;
     - a single pre-existing target file throws `.filesExist` naming it,
       and writes **nothing**: the other paths do not exist afterwards and
       the planted file is unchanged;
     - `force: true` overwrites and reports `force`;
     - excluded artifacts (`.DS_Store`, `.build`) planted in a copied
       template root are skipped.
   - Check: the filtered suite passes.

3. **Generated app code** (Swift files under `AuthTemplate/app/`).
   - Write `User.swift`, `Session.swift`, `Current.swift`,
     `Authentication.swift`, the four controller files and
     `auth_routes.swift`.
   - **Exact behaviour:**
     - `User.normalize` is
       `trimmingCharacters(in: .whitespacesAndNewlines).lowercased()`.
       `beforeValidation` applies it to `email`, and so does
       `authenticate`.
     - `emailFormat` is `URI::MailTo::EMAIL_REGEXP` without `\A`/`\z`,
       because the rule matches the whole string. It is written as an
       extended-delimiter literal `#/…/#`, so the backtick and `/` need no
       escaping. The same check covers this literal.
     - `passwordRules` is a `.custom` rule. When `password` is nil, it adds
       `can't be blank` on create and nothing on update. Otherwise:
       - an empty value on create gets `can't be blank`;
       - fewer than 12 `Character`s gets `is too short (minimum is 12
         characters)`;
       - no ASCII `A–Z` gets `must include an uppercase letter`;
       - no ASCII `a–z` gets `must include a lowercase letter`;
       - no ASCII digit gets `must include a number`;
       - nothing outside `[A-Za-z0-9]` gets `must include a symbol`;
       - more than 72 UTF-8 bytes gets `is too long (maximum is 72 bytes)`;
       - a non-nil `passwordConfirmation` that differs gets `doesn't match
         Password`, on `\.passwordConfirmation`.
       - Check the characters with `unicodeScalars` ranges, not Regex.
     - `setPassword` sets `password` and `passwordConfirmation`, then sets
       `passwordDigest = try await hasher.hash(plain).get()`.
     - `authenticate` looks the user up by the normalized email with
       `where(\.email == …).first`. When none is found, it still runs one
       `req.password.async.hash(login.password)` at the configured cost and
       returns nil. That is Rails 8's `authenticate_by`, and it meets ADR
       0029 §4's "dummy check of the same cost" without a cached digest.
       Otherwise it returns the user only when `verify` passes.
     - `Session.resume` reads `req.signedCookies["session_token"]`, then:
       - no cookie or no session: nil;
       - `expiresAt <= Date()`: delete the session, delete the cookie, nil;
       - no user with that `userID`: delete the session, delete the
         cookie, nil;
       - otherwise `(session, user)`.
     - `startSession` and `endSession` follow ADR 0029's samples verbatim:
       the cookie `expires: session.expiresAt`, and `req.resetFormToken()`
       in both.
     - `RequireAuthentication` follows ADR 0029's sample verbatim.
     - `SessionsController`. Every action that returns a page returns
       `some AsyncResponseEncodable`, as in the ADR 0027/0029 samples. The
       routes live in another file (see Risks, #194).
       - `new` and `create` start with a private
         `redirectUnlessNeeded(req)`, which throws a redirect to setup
         when no user exists, and to `/admin` when `Session.resume`
         succeeds.
       - `new` renders `AdminSessionsNew(email: "")`.
       - When sign-in fails, `create` returns
         `.invalid(render(AdminSessionsNew(email: login.email), alert:
         "Invalid email or password."))`. Re-rendering the typed email is
         what Rails 8's generator does (`value: params[:email_address]`).
       - `destroy` calls `endSession`, then
         `.redirect(to: Routes.adminSession.newPath(), notice: "Signed out
         successfully.")`.
     - `SetupController`:
       - `new` and `create` redirect to `/admin` when any user exists.
       - `create` decodes `User.Setup`, builds `User(displayName:email:role:
         .admin)`, calls `setPassword` with `req.password.async`, then
         `create`s it.
       - On `ValidationFailed<User>` it returns
         `.invalid(render(AdminSetupNew(user: user, errors:
         failed.errors.fullMessages)))`.
       - On success it calls `startSession` and redirects to `/admin` with
         the welcome notice.
     - `DashboardController.show` returns
       `render(AdminDashboardShow(user: Current.user.value))`.
   - Every public-facing type and function gets a `///` comment naming its
     Rails analogue. `User`'s doc states the password-input convention and
     warns that `insert(on:)` runs no hooks, so it would store a
     plaintext `password`.
   - Check:
     - `swift format lint --strict --recursive Sources` is clean;
     - the step-2 suite passes with the real tree;
     - the files compile for the first time in step 7's gated build. So
       write step 7's test early and run it as soon as step 5 is done.

4. **Generated views.**
   - Write the four pages, the layout and the component listed above. Each
     form has an `id`, puts `{ context.csrfTokenField }` first, posts to a
     typed path (`Routes.adminSession.path()`, `Routes.adminSetup.path()`),
     and labels every input.
   - **Setup page:**
     - its inputs carry `value={ user.displayName }` and
       `value={ user.email }`;
     - the password inputs never echo a value;
     - autocomplete values follow Prose: `name`, `email`, `new-password`.
   - **Sign-in page:** `value={ email }`, `autocomplete="email"` and
     `current-password`.
   - **Dashboard page:** the sign-out form holds the token field, the
     hidden `_method` set to `delete`, and a `<button>Sign out</button>`.
   - Check: templates compile in step 7's build. The repo's golden suites do
     not see these files.

5. **Generated tests.** Write `AuthTests.swift` and `AuthFormTests.swift`,
   following Test Strategy below. Use `App.Session` and `App.Routes`
   everywhere.

6. **Printed instructions.**
   - `instructions(manifest:)` returns, after the `create` lines:
     1. the `routesSnippet` to add inside `body`:
        ```
                Group(before: StartFormToken()) {
                    adminSetup
                    adminSession
                    Group(before: RequireAuthentication()) { adminRoot }
                }
        ```
     2. "add `User.self, Session.self` to `app.cumulus.models`";
     3. the `configureSnippet` to put before
        `try app.cumulus.routes(Routes.self)`:
        ```
            try app.cumulus.secrets.configure()
            if app.environment == .testing { app.passwords.use(.bcrypt(cost: 4)) }
        ```
     4. "outside development and testing, set `SECRET_KEY_BASE` (at least
        32 bytes): `openssl rand -hex 64`";
     5. "create the indexes: `swift run App db prepare`";
     6. only when the manifest lacks `CumulusTesting`, the
        `.product(name: "CumulusTesting", package: "cumulus")` line for
        `AppTests`, for apps made before #211.
   - Unit test: pin each snippet constant inside the printed text, and pin
     whether step 6 appears, using two manifests.
   - Check: the suite passes.

7. **The gated generate-build-test case**, in `GenerateAuthCommandTests`.
   - Signature:
     `@Test("generated auth builds and its tests pass", .enabled(if: env["CUMULUS_GENERATOR_BUILD"] == "1", …), .timeLimit(.minutes(30)))`.
   - Procedure:
     1. `AppGenerator` makes `hello` with a `--path` dependency on the repo
        root, as the existing gated test does.
     2. `AuthGenerator(app:).generate(force: false)`. Assert the returned
        list equals the expected file list.
     3. Apply the printed lines using the **same static strings**. Each
        anchor must be found (`#require`):
        - insert `routesSnippet` after the
          `Get("up", HealthController.show)` line;
        - replace `app.cumulus.models = [Note.self]` with
          `[Note.self, User.self, Session.self]`;
        - insert `configureSnippet` before
          `    try app.cumulus.routes(Routes.self)`.
     4. `swift format lint --strict --configuration <app>/.swift-format
        --recursive app Tests`, run in the app, must exit 0. This proves
        both the generated files and the inserted lines.
     5. `swift build --build-tests --package-path <app>` must exit 0.
     6. Running `AuthGenerator.generate(force: false)` again throws
        `.filesExist` and changes no file's bytes. Snapshot `app/` and
        `Tests/` before and after.
     7. If `TestDatabase.isReachable()`, run
        `swift test --skip-build --package-path <app>` with
        `environment: ["CUMULUS_TEST_MONGO_URL": <server URL with path /cumulus_generated_212>]`.
        It must exit 0. Then drop that database, on the error path too,
        copying the existing test's do/catch.
   - Reuse the `run`/`withTemporaryDirectory` helpers. Copy them into the
     new file as `private static` helpers. Refactoring them out of
     `NewCommandTests` is a non-goal.
   - Check: `CUMULUS_GENERATOR_BUILD=1 swift test --filter
     GenerateAuthCommandTests` with Mongo up (step 7.7 runs), and once with
     Mongo down (it skips cleanly).

8. **The `cumulus new` layout line.**
   - Add `{ context.csrfMetaTags }` to the template's `application.html`.
   - Add the `NewCommandTests` case "the layout emits the csrf meta tags; no
     auth file is generated":
     - the generated layout contains the line;
     - `Set(generatedTree)` is disjoint from the auth file list.
   - Check:
     - `swift test --filter NewCommandTests`;
     - the existing gated `generatedAppBuildsAndServesThePage` still
       passes. Its `AppTests` match by `contains`, and the empty meta
       output adds only a blank line.

9. **Docs and ledger.**
   - Update the SKILL.md subsection.
   - Tick `#212` and `ADR 0032 follow-up: cumulus new layout emits
     context.csrfMetaTags; generated tests use TestBrowser` in
     `docs/issues/m2/README.md`.
   - In the PR body, record:
     - the password-input decision;
     - the "Welcome!" and "maximum is 72 bytes" text changes;
     - that `resume` also deletes the cookie, as Prose does.

10. **Gate.**
    - `bin/check`, then
      `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests` with
      Mongo running.
    - Then the Linux proof, run in a named `swift:6.2-noble` container on
      its own filesystem, with a `timeout`:
      - feed it `git archive "$(git write-tree)"`, not a macOS `tar`, which
        adds AppleDouble `._*` files;
      - run a `mongo:8` container on a shared docker network;
      - set `CUMULUS_TEST_MONGO_URL`;
      - run `CUMULUS_GENERATOR_BUILD=1 swift test --filter
        GenerateAuthCommandTests`.
    - State both results in the PR body. Commit the agent memory as part of
      this step, staging explicit paths.

## Test Strategy

**Unit tests in the framework repo**, in
`Tests/CumulusCLITests/GenerateAuthCommandTests.swift`, `@Suite("cumulus g auth")`:
- **"the auth template matches the file list".** A private
  `generatedAuthFiles` array of the 16 paths under Files to Touch (9 Swift app files, 5 views, 2 test files) is
  compared both ways with `AuthGenerator.files(from: templateRoot())`. This
  is the issue's "unit test of the file list". It fails when a template
  file is added without updating the list, as `generatedTree` already does
  for `cumulus new`.
- **"parses `g auth`, its directory and `--force`; other generators keep
  the milestone message"** (step 1).
- **"writes every file into an app"**, **"refuses a directory that is not
  an application"**, **"refuses existing files and writes nothing"**,
  **"`--force` overwrites and prints `force`"** and **"skips artifacts
  planted in the template"** (step 2).
- **"prints the routes group, the models, the secrets and bcrypt lines,
  and the SECRET_KEY_BASE hint"**, plus **"prints the CumulusTesting line
  only when the manifest lacks it"** (step 6).
- **"generated auth builds and its tests pass"**, gated (step 7). It covers
  the build, the lint, the refusal on re-run, and the generated tests
  against Mongo.

**`NewCommandTests`:** one new case (step 8). No existing case or table
changes. `generatedTree` stays as it is, which is the proof for "`cumulus
new` is unchanged".

**The generated app's own tests**, `Tests/AppTests/AuthTests.swift`:
- **Setup.**
  - `@Suite("Auth", .serialized)`. This suite is the only writer of `users`
    and `sessions`, so each test first deletes every `User` and
    `App.Session` through `all(on:)` and `delete(on:)`. There is no
    driver access, because `DriverBoundaryTests` forbids driver imports
    under `Sources`.
  - Each test boots with `withApp(configure: configure)`, gets `db` from
    `app.cumulus.database.current`, and drives requests with a
    `TestBrowser`.
  - Private helpers:
    - `makeUser(app:email:password:)` uses `setPassword(… using:
      app.password.async)` and `create`;
    - `get` and `post` wrap `app.testing().test`, passing `browser.headers`
      and calling `browser.absorb`.
  - Test password: `Correct-Horse-9`.
- **Cases:**
  - **"setup creates an admin and signs in"**:
    - with no users, `GET /admin/setup/new` is 200;
    - posting `displayName`, `email=" Ada@Example.COM "`, the password and
      its confirmation answers 303 with `Location: /admin` and a
      `session_token=` `Set-Cookie`;
    - the stored user has `role == .admin`, `email == "ada@example.com"`,
      `password == nil` and `passwordConfirmation == nil`;
    - its `passwordDigest` starts with `$2b$`, does not contain the
      plaintext, and `app.password.verify` accepts it;
    - `App.Session.count == 1`;
    - `GET /admin` is 200 and shows the welcome notice and the display
      name.
  - **"setup refuses a bad password and stores nothing"**: a mismatched
    confirmation and a short password answer 422. The body holds
    `Password is too short (minimum is 12 characters)` and
    `Password confirmation doesn't match Password` inside the error box.
    `User.count == 0`.
  - **"setup redirects once a user exists"**: `GET /admin/setup/new` is 303
    to `/admin`.
  - **"login succeeds"**: an email typed in another case answers 303 to
    `/admin` and sets `session_token`. `GET /admin` is 200 with "Signed in
    successfully."
  - **"login fails with 422 and the alert"**: both a wrong password and an
    unknown email answer 422, and the body contains "Invalid email or
    password." No session is created.
  - **"the sign-in page redirects when not needed"**: with no users, 303 to
    `/admin/setup/new`. Signed in, 303 to `/admin`.
  - **"sign-out deletes the cookie and the session"**:
    - `POST /admin/session` with `_method=delete` answers 303 to
      `/admin/session/new`;
    - the exact header
      `session_token=; Expires=Thu, 01 Jan 1970 00:00:00 GMT; Max-Age=0; Path=/; HttpOnly; SameSite=Lax`
      is present. In the testing environment there is no `Secure` and no
      `__Host-`;
    - a new `form_token` cookie is set;
    - `App.Session.count == 0`;
    - `GET /admin` then redirects to sign-in.
  - **"sign-out without a session redirects without crashing"**: make a
    user, load the sign-in page for the token, then post `_method=delete`
    with no session cookie. The answer is 303 to `/admin/session/new`.
  - **"an expired session is signed out and its document deleted"**: sign
    in, then set the stored session's `expiresAt` 60 s in the past with
    `save(on:)`. `GET /admin` is 303 to `/admin/session/new`, carries a
    `session_token` delete header, and `App.Session.count == 0`.
  - **"a protected route redirects to setup with no users, else to sign-in
    with the alert"**: `GET /admin` is 303 to `/admin/setup/new`. After
    `makeUser`, it is 303 to `/admin/session/new`, and following that
    shows "Please sign in to continue."
  - **"email is normalized and unique in any letter case"**: a model-level
    `create` of `ADA@example.com` after `ada@example.com` throws
    `ValidationFailed<User>`, whose `errors[\.email]` is `["has already
    been taken"]`. A stored `" Bo@X.io "` reads back `bo@x.io`.

**The generated app's round-trip tests**, `Tests/AppTests/AuthFormTests.swift`,
`@Suite("Auth forms")`, no database. Each renders with
`RenderContext(csrfToken: "test")` and reads with `RenderedForm(html, id:)`:
- **`session_form`**: `decode(User.Login.self)` gives
  `email == "ada@example.com"`, the rendered value, and `password == ""`.
- **`setup_form`**: `decode(User.Setup.self)` gives `displayName` and
  `email` equal to the user's, and empty passwords. A misspelled required
  name makes `decode` throw, which is what the test exists to catch.
- **`sign_out_form`**: `form["_method"] == "delete"`.
- **The token:** each form also asserts
  `form["authenticity_token"] == "test"`, as ADR 0028 decision 2 shows.
  If #211 merged a `RenderedForm` that refuses to read that field (see
  Risks), drop that one assertion. The request tests still prove the
  token through the header path, and the plan does not add a second
  reader.

**No goldens change.** The generated templates are compiled by the
generated app's plugin, not by `CumulusTemplatesTests`. Prose behaviour is
proven by the generated app's tests, which run inside the gated case.
There is no mocked driver anywhere.

## Non-Goals

- **No framework changes.**
  - No `@Model` "transient" attribute, no `deleteAll`, no clock seam for
    apps, no `Authenticatable` protocol, no password wrapper. ADR 0029 §3
    and §4 rejected these.
  - If the generated code seems to need one, stop and file a `kind:gap`
    issue. Do not add it here.
- **The datetime-local helper, `RenderedForm` and the CumulusTesting
  product all belong to #211.** Do not touch `Sources/CumulusTesting/`,
  `Sources/CumulusCore/Forms/` or the date helper. Do not add the
  CumulusTesting line to `AppTemplate/Package.swift` either: #211 does
  that.
- **No editing of existing app files** (`routes.swift`, `configure.swift`,
  `Package.swift`) by the generator. Print only.
- **Not in this issue:**
  - passkeys and API tokens (M5);
  - magic-link sessions (M3);
  - password reset and rate limiting;
  - a session TTL index (#214);
  - `require_admin` (M5);
  - resuming sessions on public pages (M3).
- **No `cumulus g model|controller|scaffold`** (#213). `form_errors.html`
  is generated here. If #213 also emits it, #213 handles the conflict.
- **`cumulus new` is otherwise unchanged:**
  - no flash in `application.html`;
  - no auth mention in the app `README.md`;
  - no change to its `AppTests.swift`.
- **No refactor of `NewCommandTests`' helpers into a shared file**, and no
  generalised template-walk type shared by `AppGenerator` and
  `AuthGenerator`. Duplicating about 20 lines of enumeration is fine; a
  later follow-up can merge them.
- **No styling or Tailwind classes** in the generated views. The port
  (#216/#217) styles its own views.

## Risks

- **What #211 must deliver.** This plan stops at step 0 until #211 has
  merged.
  - **It must provide:**
    1. a `CumulusTesting` library product;
    2. the app template's `AppTests` depending on it;
    3. `RenderedForm(html, id:)`, `decode`, and the `[name]` subscript.
  - **Overlapping files**, where rebase conflicts are likely and should be
    resolved by keeping both:
    - root `Package.swift`: #211 owns the product hunk, #212 the CLI
      resource line;
    - `Sources/cumulus/AppTemplate/Package.swift`: #211 edits it, #212
      only relies on it;
    - `Tests/CumulusCLITests/NewCommandTests.swift`: both may edit it;
    - `docs/issues/m2/README.md`: adjacent tick lines;
    - `.claude/skills/cumulus-conventions/SKILL.md`.
  - **Token reader:** #211's issue comment says round-trip tests get the
    token through `TestBrowser` and must not add "a second reader of the
    `form_token` cookie or `authenticity_token` field". ADR 0028's sample
    reads `form["authenticity_token"]`. Follow whatever #211 merged. Test
    Strategy names the fallback.
- **Transitive imports in the generated tests (unprobed).**
  - `AuthTests` imports `CumulusData` (for `ObjectID`,
    `app.cumulus.database` and `ValidationFailed`). `AuthFormTests` imports
    `CumulusView` (for `RenderContext`).
  - The app's `AppTests` declares only `App`, `VaporTesting` and, after
    #211, `CumulusTesting`. The modules arrive through `App`'s dependency
    on the `Cumulus` product, and through CumulusTesting.
  - This repo relies on the same thing already: `CumulusCLITests` reaches
    `Logging` through CumulusTesting.
  - If the gated build refuses the import, the fix is to add
    `.product(name: "Cumulus", package: "cumulus")` to `AppTests` in the
    app template. That edits #211's line, so coordinate. Also add it to
    the printed CumulusTesting step.
- **Swift 6.2.4 hang, #194 (closed).**
  - Passing a `-> some AsyncResponseEncodable` action to `Resource`'s
    `any` parameters hangs `swift-frontend` on `swift:6.2-noble`, but only
    when the conversion is compiled in the same file as the action
    (always under whole-module optimization).
  - Debug builds are safe here: the routes live in `auth_routes.swift`,
    apart from the controllers, and the generated templates are
    `internal`.
  - The app `Dockerfile` already passes `-no-whole-module-optimization`
    for release builds.
  - Never put a private template beside a controller in the generated
    tests. Give the step-10 Linux container run a `timeout`.
- **ArgumentParser `defaultSubcommand` routing is unprobed.** Step 1 names
  the fallback.
- **`swift format` in the gated test.** It must be on `PATH` as the
  toolchain's `swift format` subcommand on both platforms; `bin/check`
  already relies on that. Lint the whole `app` and `Tests` trees, not only
  the generated files, so the inserted snippets are covered.
- **Gated-test cost.**
  - A second cold consumer build adds about 3 minutes on macOS.
  - Both gated tests may run at the same time, since they are in different
    suites. They build different packages, so there is no `.build/.lock`
    contention, only CPU.
  - Never run `swift build` or `--show-bin-path` on the **cumulus**
    package from inside the test: the outer `swift test` holds its lock.
- **The test database must be isolated.** Without the
  `CUMULUS_TEST_MONGO_URL` override, the generated app would use whatever
  the outer environment sets, which may be `cumulus_test`. Its
  `users`/`sessions` deletes could then hit a shared database. Always pass
  `cumulus_generated_212`, and drop it.
- **The email format literal (unprobed).** `.format(\.email, User.emailFormat)`
  with a computed static Regex compiled in #204's probes. The exact
  `URI::MailTo` literal, with its backtick, `#`, `/` and `{0,61}`, has not.
  Use `#/…/#` delimiters. If it still fails to parse, use the `Regex(…)`
  string initializer: try-built in the computed property, with `try!` and
  a comment saying the pattern is a constant.
- **Known gaps from ADR 0029, unchanged:** two setup requests at the same
  moment can both create an admin; there is no sign-in rate limit; IP
  behind a proxy. The PR body repeats them. No test pins them.

## Complexity Assessment

**High.** There is no new framework API. The work is high because:
- it adds 16 generated files that only compile inside a nested consumer
  build;
- the generated test suite needs Mongo and must run inside the gated test
  against an isolated database;
- the design point ADR 0026 left open is settled here;
- #211 is a hard prerequisite, and its file overlap makes the rebase part
  of the work.

## Amendment 1 — review fixes (PR #243)

The review (`docs/reviews/issue-212-pr-243.md`) found no blockers. It found
three should-fix items and two nits, and the user approved fixing all five
on this branch (`automated/issue-212-g-auth-f95e9e`). This amendment covers
only those five, plus the doc and PR-body text they make wrong. It adds no
framework API and no generated file, so `generatedAuthFiles` and the gated
test's file-list check stay as they are. Milestone, ADR coverage and
Non-Goals above are unchanged.

### What each fix means

1. **Blank password, Rails semantics.**
   - In Rails, `has_secure_password`'s `password=` ignores `""` and sets
     neither `@password` nor the digest. The create-time "can't be blank"
     comes from the empty digest. `authenticate_by` returns nil before any
     lookup when a password is blank.
   - Here:
     - `User.setPassword(_:confirmation:using:)` returns at once when
       `plain.isEmpty`, before touching `password`, `passwordConfirmation`
       or `passwordDigest`.
     - On create, `password` stays nil, so `checkPassword` still adds
       "can't be blank". This is unchanged code; the test pins it.
     - On update, the digest is kept.
     - `User.authenticate` starts with
       `guard !login.password.isEmpty else { return nil }`, before the
       lookup and without hashing. Both paths are then equally fast for an
       empty password, so no email is revealed. This matches
       `authenticate_by`.
   - The two guards are independent defences, and each gets its own test
     and its own killed mutant.
2. **The setup POST guard.** Add a test that POSTs a *valid* new admin
   (a different email, a valid password) to `/admin/setup` while one user
   exists.
   - Without the guard, that request succeeds and also answers 303 to
     `/admin`. So status and location alone cannot kill the mutant.
   - The killing assertions are: `User.count == 1`, no `session_token=`
     Set-Cookie, and `App.Session.count == 0`.
3. **The form token is reset at sign-in.**
   - `StartFormToken` sets `form_token` only when the request has none
     (`Sources/CumulusCore/Security/StartFormToken.swift:40`). So on the
     sign-in POST, the only possible source of a `form_token=` Set-Cookie
     is `req.resetFormToken()`.
   - The test uses two assertions, both robust with `TestBrowser`'s public
     API (`cookies`, `formToken`, `headers`, `absorb`):
     - The sign-in 303 carries
       `setCookies.contains { $0.hasPrefix("form_token=") && !$0.contains("Max-Age=0") }`,
       and `browser.cookies["form_token"]` differs from its value before
       sign-in.
     - Right after sign-in, with no page fetched in between,
       `browser.formToken` is still the pre-sign-in token, while the
       browser has absorbed the new cookie. A
       `POST /admin/session` with `_method=delete` is then refused with
       **422** (`FormToken.swift:88`), and `App.Session.count` stays 1.
   - Under the mutant, the old cookie and the old token still match: the
     POST answers 303 and deletes the session.
4. **Bare `cumulus g` must not say `pending`.**
   - Probed on this branch's binary (ArgumentParser 1.8.2):
     - `cumulus g` prints `Usage: cumulus generate pending <generator> …`
       and `See 'cumulus generate pending --help'`, and exits 64.
     - `cumulus g --help` and `cumulus help g` print `Generate`'s help
       and exit 0.
   - Probed in a scratch package against the same checkout:
     - A `usage:` override on `GeneratePending` fixes the Usage line, but
       the `See 'cumulus generate pending --help'` line still leaks the
       name. **Rejected.**
     - Making `generator` optional (`String?`) and throwing
       `CleanExit.helpRequest(Generate.self)` from `validate()` when it is
       nil does work:
       - bare `g` prints exactly `Generate`'s help (`USAGE: cumulus
         generate <subcommand>`, listing `auth`, no `pending`), exit 0;
       - `g model Post` and `g model` still reach `GeneratePending`;
       - `g auth` is unaffected.
     - In-process, `CumulusCLI.parseAsRoot(["g"])` throws that CleanExit.
       `CumulusCLI.fullMessage(for:)` is the help text and
       `CumulusCLI.exitCode(for:)` is `.success`.
   - **Planned fix: the CleanExit.** The exit status moves from 64 to 0,
     the same as `cumulus g --help`. That matches Rails, where
     `bin/rails generate` with no name prints the generator list.
   - `run()` unwraps with the same
     `guard let generator else { throw CleanExit.helpRequest(Generate.self) }`.
     `run()` can be called without `validate()`, and the guard avoids a
     force unwrap.
5. **Refusal exit code without the gated build.**
   - Test it in-process. Parse `["g", "auth", app.path]` and `run()` it
     once, which succeeds. Then parse and `run()` it again and catch the
     error.
   - Assert:
     - `CumulusCLI.exitCode(for: error) != .success`, and in fact
       `== .failure`;
     - `CumulusCLI.message(for: error)` contains the
       `GeneratorError.filesExist` description;
     - a snapshot of the app is unchanged.
   - A third run with `--force` succeeds.
   - Why this is enough: `exitCode(for:)` is the mapping
     `ParsableCommand.main()` uses for its process exit status, and the
     review observed the binary exit 1.
   - Do **not** spawn `.build/debug/cumulus` here. `swift test` does not
     promise that the executable product is current, and the
     `NewCommandTests` precedent at :973 runs only under the gated flag.

### Files to Touch

- `Sources/cumulus/AuthTemplate/app/models/User.swift`:
  - the empty-`plain` early return in `setPassword`;
  - the empty-password guard at the top of `authenticate`;
  - `///` on both, and on the type header ("The password." paragraph) and
    `checkPassword`, saying that an empty password is ignored: "can't be
    blank" on create, kept on update, and never signs in (Rails:
    `password=` ignores `""`, and `authenticate_by` returns nil).
- `Sources/cumulus/AuthTemplate/Tests/AppTests/AuthTests.swift`: four new
  tests (item 1 ×3, item 2) and stronger "login succeeds" assertions
  (item 3). The details are in Test Strategy.
- `Sources/cumulus/CLI.swift`:
  - `GeneratePending.generator` becomes `String?`;
  - add `validate()` throwing `CleanExit.helpRequest(Generate.self)` when
    it is nil;
  - add the `run()` guard;
  - update the `///` on `GeneratePending` and `Generate` to say that a bare
    `cumulus g` prints the generator help.
- `Tests/CumulusCLITests/GenerateAuthCommandTests.swift`:
  - a bare-`g` case (new test, or added to `parsesTheCommand`);
  - a new "a refused re-run exits non-zero and writes nothing" test;
  - `pending.generator == "model"` still compiles against `String?`, and
    nothing else changes.
- `.claude/skills/cumulus-conventions/SKILL.md` (the `g auth` bullets near
  :569): add one clause saying that `setPassword` ignores an empty password
  (create reports "can't be blank", update keeps the digest) and that
  `authenticate` refuses one.
- `docs/plans/issue-212.md`: this section only.
- **PR #243 body:** the orchestrator edits it, not the implementer. Replace
  line 24 ("**Empty password.** It is treated as nil: …") with:

  > **Empty password.** Ignored, as Rails' `has_secure_password` ignores
  > `password = ""`. `setPassword("")` changes nothing, so create reports
  > "Password can't be blank" and an update keeps the stored digest.
  > `User.authenticate` returns nil for an empty password before any
  > lookup, like `authenticate_by`. (Before review fix 1, an empty
  > password on update replaced the digest and then signed in.)

  The body should also list the five review fixes and the new
  `bin/check` and gated results.
- `docs/issues/m2/README.md`: no change. #212's box is already ticked, and
  no follow-up is filed.

### Order of Operations

Each fix is test-first: write the test, prove it fails on the current code
(or kills the named mutant), then fix.

**Generated-app tests** (items 1–3) only run inside a consumer app. Do not
iterate through the gated test, which is a cold build of about 4 minutes
each time. Instead:

0. **Build a scratch consumer app once**, outside the repo, under the
   session scratchpad:
   - `.build/debug/cumulus new <scratch>/hello --path <this worktree>`.
     `--path` is resolved against the current directory; use an absolute
     path.
   - `cumulus g auth <scratch>/hello`.
   - Apply the printed lines by hand: the routes group, the models, the
     secrets and bcrypt lines, and the CumulusTesting line if it is
     printed. `applyPrintedLines` in `GenerateAuthCommandTests.swift:238`
     is the reference.
   - `swift build --build-tests`.
   - Run with
     `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_amend_212`.
     Drop that database at the end.
   - Edit the scratch copies first. **Copy each final file back into
     `Sources/cumulus/AuthTemplate/**` byte for byte.**
     `writesEveryFileIntoAnApp` checks that the generated copy matches the
     template.
1. **Item 1a, update keeps the digest.**
   - Add the test "an empty password keeps the old one" in the scratch app.
   - Run it: it fails, because the digest changes and the old password no
     longer verifies.
   - Add the `setPassword` guard. The test passes.
2. **Item 1b, create still says blank.**
   - Add "an empty password on create is blank". It passes on the current
     code as well; it is a pin that the guard did not break create.
   - Mutant to kill: delete the `if write.operation == .create { errors.add… }`
     line. The test must fail.
3. **Item 1c, sign-in with an empty password.**
   - Add "sign-in with an empty password fails 422". It plants a
     `hash("")` digest directly, so it does not depend on 1a's guard.
   - Run it: it fails with 303.
   - Add the `authenticate` guard. The test passes.
4. **Item 2.** Add "setup POST redirects once a user exists".
   - Mutant: delete `try await redirectIfSetUp(req)` from
     `SetupController.create`. The test must fail, with `User.count == 2`.
   - Restore the line.
5. **Item 3.** Extend "login succeeds" (or add "sign-in resets the form
   token").
   - Mutant: delete `req.resetFormToken()` from `startSession`. Both
     assertions must fail.
   - Restore the line.
6. **Docs.** Update the `///` in `User.swift` and the SKILL.md clause.
   Copy the scratch `User.swift` and `AuthTests.swift` into the template,
   then `diff -r` the scratch `app`/`Tests` against the template for the 16
   files.
7. **Item 4.**
   - Add the CLI test (see Test Strategy) and run
     `swift test --filter "cumulus g auth"`. It fails: the parse error's
     message contains `pending`.
   - Apply the `CLI.swift` change. The test passes.
   - `.build/debug/cumulus g` prints `Generate`'s help with no `pending`,
     and `g model Post` still prints the milestone line.
8. **Item 5.**
   - Add the exit-code test. It passes on the current code.
   - Prove it with a mutant: in `GenerateAuth.run`, wrap the
     `generate(force:)` call in `do { … } catch { print(error) }` so the
     error is swallowed. The test must fail. Revert.
9. **Gate.**
   - `swift format` the changed files.
   - `bin/check`.
   - `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`,
     with Mongo up so the generated suite runs.
   - Record both results for the PR body. Drop `cumulus_amend_212`.
10. **Commit.** One commit per item group is fine: generated auth fixes;
    CLI usage and exit test; docs. Use an imperative subject; the body
    says M2 and "review fixes for #212 / PR #243". Stage explicit paths.
    If this run learned anything durable, commit the planner and
    implementer memory files too.

### Test Strategy

**Generated `AuthTests`** (`Sources/cumulus/AuthTemplate/Tests/AppTests/AuthTests.swift`,
suite "Auth"). They use the existing helpers (`withAuthApp`, `makeUser`,
`get`, `post`, `Answer`).

- **"an empty password keeps the old one"**
  - `makeUser`; read the user back; save its digest as `old`.
  - `setPassword("", confirmation: "", using: app.password.async)`.
  - Expect `password == nil`, `passwordConfirmation == nil` and
    `passwordDigest == old`.
  - `save(on: db)`; read it back with `User.find`.
  - Expect the digest to equal `old` and
    `app.password.verify(Self.password, created:)` to be true.
  - Kills: the `setPassword` guard removed.
- **"an empty password on create is blank"**
  - `User(…)` followed by `setPassword("", confirmation: "")`.
  - `create` throws `ValidationFailed<User>` with
    `errors[\.password] == ["can't be blank"]`, and `User.count == 0`.
  - Kills: the create-blank line removed. It also guards the new early
    return against setting `password = ""` and so producing the
    complexity messages instead.
- **"sign-in with an empty password fails 422"**
  - `makeUser`; set `user.passwordDigest = try await app.password.async.hash("").get()`
    and `save`. The update path skips `checkPassword` while `password` is
    nil.
  - `GET /admin/session/new`, then `POST /admin/session` with
    `[("email", "ada@example.com"), ("password", "")]`.
  - Expect 422, the body to contain "Invalid email or password.", no
    `session_token=` Set-Cookie, and `App.Session.count == 0`.
  - Kills: the `authenticate` guard removed. Without the guard bcrypt
    verifies `""` against `hash("")`, and the answer is 303.
- **"setup POST redirects once a user exists"**
  - `makeUser`.
  - `GET /admin/session/new` for a page with the csrf meta. The setup GET
    is a body-less 303.
  - `POST /admin/setup` with a valid, different admin (`eve@example.com`
    and `Self.password` twice).
  - Expect 303 to `/admin`, `User.count == 1`, `App.Session.count == 0`,
    and no `session_token=` Set-Cookie.
  - Kills: `redirectIfSetUp` removed from `create`.
- **"login succeeds"** (extended in place; a separate test is also fine):
  - before the POST, `let before = browser.cookies["form_token"]`,
    and `#require` that it is non-nil;
  - after the POST:
    - a `form_token=` Set-Cookie without `Max-Age=0`;
    - `browser.cookies["form_token"] != before`;
  - with no GET in between, `post(app, "/admin/session", [("_method", "delete")], &browser)`
    answers **422**, and `App.Session.count == 1` still.
  - Then `GET /admin` (200, "Signed in successfully."). The flash is not
    consumed by the refused POST, because a 422 from the token check
    happens before the action. If this turns out to be wrong in the
    scratch run, move the `/admin` GET before the refused POST and say so
    in the PR body.
  - Kills: `req.resetFormToken()` removed from `startSession`.
- **Existing generated tests are unchanged.**

**CLI tests** (`Tests/CumulusCLITests/GenerateAuthCommandTests.swift`,
suite "cumulus g auth"). They are ungated and run in `bin/check`.

- **"a bare `cumulus g` prints the generator help without `pending`"**
  - `do { _ = try CumulusCLI.parseAsRoot(["g"]); Issue.record(…) } catch { … }`.
  - Expect `CumulusCLI.exitCode(for: error) == .success`.
  - Expect `CumulusCLI.fullMessage(for: error)` to contain
    `"USAGE: cumulus generate <subcommand>"` and `"auth"`, and not to
    contain `"pending"`.
  - Keep the existing `g model Post` assertion in `parsesTheCommand`
    (`pending.generator == "model"` compiles against `String?`).
  - Before the fix it fails: the message is the
    `Missing expected argument` error naming
    `cumulus generate pending`, with exit code 64.
- **"a refused re-run exits non-zero and writes nothing"**
  - Use `Self.withApp`.
  - The first parsed `run()` succeeds. `Self.snapshot(app)`.
  - The second parsed `run()` throws. Expect
    `CumulusCLI.exitCode(for: error) == .failure` and
    `CumulusCLI.message(for: error)` to contain
    `"these files already exist (pass --force to overwrite): "`, which is
    `GeneratorError.filesExist`'s description (`AppGenerator.swift:65`).
  - The snapshot is unchanged.
  - A third run with `--force` succeeds.
  - Kills: an error swallowed in `GenerateAuth.run`.
  - It writes into the real template via `templateRoot()`, as
    `writesEveryFileIntoAnApp` does. It needs no Mongo.

**Gated:** `generatedAuthBuildsAndItsTestsPass` is unchanged. It now runs
the 5 new and extended generated tests, alongside the existing ones, and
lints them with `swift format lint --strict`.

No golden files are involved. No existing assertion is weakened.
`parsesTheCommand` keeps its `g model Post` assertion; only its type
becomes `String?`.

### Non-Goals (amendment)

- No password-edit form or "leave blank to keep" UI. The fix makes that
  form safe later; it does not build it.
- No change to `checkPassword`'s rules or messages, and none to the
  `Login`/`Setup` decoding (an absent `password` field stays a 400).
- Do not make `generator` validation produce an error exit for bare
  `cumulus g`, and do not hide `pending` some other way, such as renaming
  it or using ArgumentParser private API.
- No binary-spawning exit-code test, and no change to the gated test.
- No framework change (`StartFormToken`, `TestBrowser`, `FormToken`).
- Do not touch the accepted ADR 0029 to describe empty passwords. The
  `///` docs and SKILL.md carry it.

### Risks (amendment)

- **`password=` decoding.** Vapor's URL-encoded decoder should decode
  `password=` to `""` for a non-optional `String`. It was not probed in
  isolation. If it answers 400, the 1c test fails loudly and does not pass
  silently. Check it in the scratch run (step 3) before adding the guard.
- **The flash on the refused POST** (item 3). This is unprobed; the
  fallback is in Test Strategy.
- **The exit-code change.** Bare `cumulus g` moves from 64 to 0. Nothing
  in the repo or the docs pins 64: grep `docs/` and `Tests/` for
  `generate pending` and `Missing expected argument` to confirm. Mention
  the change in the PR body.
- **Byte-for-byte template sync.** An edit made only in the scratch app,
  or only in the template, is caught by `writesEveryFileIntoAnApp` and by
  the gated run, but only if both are run. Step 9 runs both.

### Complexity Assessment (amendment)

The issue's assessment is unchanged (**High**). The amendment alone is
**low**: two one-line guards, one CLI argument made optional with a
`validate()`, and six tests, each with a named mutant. The only cost is
the scratch consumer app needed to iterate the generated tests.
