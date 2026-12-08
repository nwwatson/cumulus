---
name: cumulus-auth-generator-facts
description: Facts read or probed while planning #212 (`cumulus g auth`) — Vapor's bcrypt surface, Rails has_secure_password messages, the non-persisted password convention proposed for ADR 0026's open point, the CumulusTesting-product dependency on #211, generated-app test DB isolation, ArgumentParser defaultSubcommand routing, and which repo scans reach generator resource templates
metadata:
  type: project
---

Planning #212, 2026-12-06 (master b1af43b). Re-check before citing.

- **Bcrypt ships in Vapor's own module** (read): `Sources/Vapor/Bcrypt/Bcrypt.swift`
  (`public var Bcrypt: BCryptDigest`, C target `CVaporBcrypt`). `Application.init` calls
  `passwords.use(.bcrypt)` (cost 12, `BcryptHasher.swift`); `app.password.sync` fatalErrors only if a
  provider was removed. `AsyncPasswordHasher.hash(String) -> EventLoopFuture<String>` and
  `verify(_:created:) -> EventLoopFuture<Bool>` run on the thread pool (`.get()` to await). No ADR
  is needed for "bcrypt".
- **Rails `has_secure_password` messages (probed, ActiveModel 8.1 + bcrypt gem in the local mise
  ruby 4.0.10):** "Password can't be blank" (create), "Password is too long" (>72 bytes, no
  number in the text), "Password confirmation doesn't match Password". A nil confirmation skips the
  check. Prose's complexity validator runs only `if password.present?`.
- **ADR 0026 §4 / 0030 §6 left "where non-persisted input like `password` lives" to #212.** The
  plan proposed (app code only, no framework API): ordinary stored `String?` fields `password` and
  `passwordConfirmation` (so `errors.add(\.password, …)` does not trap), a `.custom` rule, and
  `beforeSave` setting both to nil, because `@Model` omits nil optionals from the document.
  Hashing happens before `create` via `setPassword(_:confirmation:using: AsyncPasswordHasher)`
  (hooks have no request). Check the merged #212 for whether it stuck.
- **CumulusTesting is in no product until #211.** Any generated-app test that uses `TestBrowser` or
  `RenderedForm` hard-depends on #211 merging first (the CumulusTesting product, and the app
  template's `AppTests` depending on it). #211's issue comment forbids "a second reader" of
  `authenticity_token`, which conflicts with ADR 0028's `form["authenticity_token"]` sample; the
  merged `RenderedForm` decides.
- **Isolate the generated app's test DB:** the generated app's testing env reads
  `CUMULUS_TEST_MONGO_URL`. A gated nested `swift test` must pass a database of its own
  (`cumulus_generated_<issue>`) and drop it, or the app's deletes may hit the shared `cumulus_test`.
- **`DriverBoundaryTests` scans every `.swift` under `Sources`**, including CLI resource trees
  (`Sources/cumulus/*Template/**`), so generated app code and tests can never import
  MongoKitten/BSON. Read stored documents back through the model, not raw.
- **ArgumentParser `defaultSubcommand` (read, not run):** `CommandParser.descendingParse` falls back
  to the default subcommand when the next word matches no subcommand. That is how a command group
  can keep a catch-all "lands with its milestone" child. Pin it with a `parseAsRoot` test.
- `if let (a, _) = try await f()` and `guard let (x, y) = …` on an optional tuple compile on Swift
  6.4.2 with warnings as errors (ADR 0029's `Session.resume` shape). 6.2 not probed.
- Prose flash texts live in `prose-rails/config/locales/en.yml` (`flash.admin.sessions.signed_in`,
  `…signed_out`, `flash.authentication.sign_in_required`, `flash.admin.setup.welcome`, which needs
  `site_name`).

- **ArgumentParser 1.8.2, hidden default subcommand (probed 2026-12-07):** a bare parent (`cumulus g`)
  with a required argument on the hidden default child prints `Usage: cumulus generate pending …` and
  `See 'cumulus generate pending --help'` and exits 64. A `usage:` override fixes the Usage line but NOT
  the See line. What works: make the argument optional and throw
  `CleanExit.helpRequest(Parent.self)` from `validate()`, which prints the parent's help and exits 0.
  In-process pins: `parseAsRoot` runs `validate()`; `fullMessage(for:)` / `exitCode(for:)` /
  `message(for:)` give the text and status `main()` would use, so you can test a refusal's exit code
  without spawning the binary.
- **Rails blank-password semantics:** `password=` ignores `""` (it sets neither the attribute nor
  the digest), and "can't be blank" on create comes from the empty digest. `authenticate_by` returns nil
  before any lookup when a password is blank. The generated `User` was first shipped without this; the
  review of PR #243 caught it.
- **`StartFormToken` sets `form_token` only when the request has none,** so a `form_token=`
  Set-Cookie on a POST response can only come from `req.resetFormToken()`. That makes it a robust
  assertion for a token reset. A second check: the stale `browser.formToken` plus the new cookie gives a
  422 (`FormToken.swift`).
- **Mutant testing of generated-app code:** iterate in a scratch consumer app (`cumulus new --path`
  + `g auth` + printed lines), not through the ~4 min gated test. Copy back byte for byte;
  `writesEveryFileIntoAnApp` checks that the copies match the template.

**Why:** each of these decided a line in the #212 plan; the bcrypt and #211-dependency facts were
explicit caller questions.

**How to apply:** cite for #213 (scaffold generator: resource tree, file-list test, gated build), #216
(port runs `g auth`), any generator that writes tests into an app, and any later password or
non-persisted-input model work. Related: [[cumulus-csrf-and-turbo-facts]],
[[cumulus-cookie-and-secrets-facts]], [[cumulus-swiftpm-consumer-facts]],
[[cumulus-vapor-command-facts]], [[cumulus-swift62-existential-hang]].

**Added 2026-12-08 planning #246 (g auth follow-ups; master 124e34b). Re-check before citing.**
- **Compose interpolation (probed, Docker Compose v5.6.0, `docker compose -f x.yaml config`, no daemon
  needed):** a `${VAR:?msg}` inside a YAML comment is not interpolated; live and unset **or empty**, every
  command fails, `down` included; a `.env` beside the file supplies it; the unquoted scalar
  `${SECRET_KEY_BASE:?set SECRET_KEY_BASE (openssl rand -hex 64)}` parses. So a required variable can
  only ship commented out in the `cumulus new` template: `bin/check-docker` runs the generated
  `compose.yaml` with no extra variables.
- **Pins on the app template's deploy files:** `NewCommandTests.composeRunsTheAppBesideMongo` counts the
  substring `image:` (exactly one) — a comment containing it breaks the test. The other compose and
  `.env.example` pins are `contains` checks. `printsTheLinesToAdd` pins `AuthGenerator.secretHint`.
- **`g scaffold` prints `secrets.configure()` with no SECRET_KEY_BASE step** (`GenerateScaffold.secretsSnippet`):
  the same production-boot gap as `g auth` had. Key template comments on "once configure calls
  `secrets.configure()`", not on one generator.
- **`insert` skips `beforeValidation` too:** a user seeded through `firstOrInsert` with a mixed-case email
  inserts cleanly (the query matches its own document) and can never sign in, because `authenticate`
  normalizes the login. Seed docs must say "pass the email as stored".
- **A redirect-guard test on a sign-in POST needs wrong credentials** in the already-signed-in state:
  with right ones, the action without the guard also answers 303 to the same place.
- `ValidationErrors.fullMessages` is insertion-ordered, so array equality pins error order.
- **Parallel-issue overlap is wider than the caller's list:** check the sibling's ADR "What changes"
  section. #245 (ADR 0035) also edits `AuthGenerator.swift`, `GenerateAuthCommandTests.swift`, SKILL.md
  and the ledger.

**Added 2026-12-08 planning #245 (ADR 0035, `Current` split into declaration + extension file):**
- **A real `swift build` and a one-shot `swiftc -typecheck` report different first errors for a
  duplicate declaration.** Two `static let user` on one type across files: `swiftc -typecheck`
  says `invalid redeclaration of 'user'` at the second declaration; `swift build` of a generated
  app stops at `ambiguous use of 'user'` at a use site (`DashboardController.swift`) and never
  names either declaring file. Two `enum Current` in two files: `swift build` says
  `invalid redeclaration of 'Current'` in both; `-typecheck` with an extension present says
  `'Current' is ambiguous for type lookup` instead. Probe a claimed diagnostic with the app
  build, not only the stand-in.
- **A generator template change is an upgrade path for apps that already ran the generator.**
  Moving a declaration to a new file means a re-run creates the new file beside the app's old
  copy. Ask "what does a second run do in prose-swift?" for every template restructure.
- Static stored properties in an extension of an enum, struct or final class in another file
  compile in Swift 6 mode with warnings as errors on 6.4.2 and 6.2.4; `enum Current {}` passes
  the repo's `swift format lint --strict`.
- Generator output is sorted by path, so `Current+Authentication.swift` prints before
  `Current.swift` (`+` < `.`), and `Tests/…` before `app/…`. ADR sample transcripts get this wrong.
- `GeneratedFileWriter` derives its refusal list from the `skip`/`force` actions; any new
  "kept on purpose" class must be tracked apart from the action.
- A warm scratch-app probe without the printed steps is enough for a build-only question
  (`cumulus new --path <worktree>` with the main checkout's `.build/debug/cumulus`, `g auth`,
  `swift build --build-tests`: 91 s). The main checkout's binary may be used read-only when it
  is at the same commit.
