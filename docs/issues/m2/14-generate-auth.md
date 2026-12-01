---
title: "CLI: `cumulus g auth` — User, Session, sessions controller, auth filters, setup-when-empty"
labels: [complexity:high, area:cli, area:core, kind:feature, needs-adr]
depends_on: [04-design-sessions-flash-auth, 05-odm-save-update-delete, 06-odm-validations, 07-odm-callbacks, 09-routes-crud-verbs-namespace, 10-form-decoding-and-outcomes, 11-sessions-and-flash, 12-csrf-protection, 13-form-builder]
---
## Milestone & why now
M2. PRD §4.7 says auth is generated into the app, the Rails 8 way, and
the port's admin login is the first consumer. Today
`Sources/cumulus/CLI.swift`'s `Generate` command only prints "lands with
its milestone". The generated files should reproduce the Prose
behaviour ADR 04 lists as ported:
- `User`: email, bcrypt password digest and role (admin/writer).
  `display_name` handling is per ADR 04; Prose stores it on Identity.
- `Session`: the token, `expiresAt` 14 days out, IP and user agent.
- Sessions controller: new, create and destroy. Failure re-renders
  with "Invalid email or password." and 422.
- Setup controller: creates the first user as admin when no users exist.
- An `Authenticate` filter that resumes the session and destroys an
  expired one.
- A `RequireAuthentication` filter: redirect to setup when there are no
  users, otherwise to login with "Please sign in to continue."
- Password-complexity validation.

## App-developer API
```bash
cumulus g auth          # in an app directory; refuses to overwrite existing files unless --force
```
The command prints Rails-style `create …` lines (like `cumulus new`)
and the routes and indexes to add (or edits them, as ADR 04 decides).

## Rails analogue / deliberate divergence
`bin/rails generate authentication` (Rails 8). It differs in that the
generated controllers use the typed Draft, outcome and routes APIs, and
`Current.user` is a `@RequestLocal`.

## Acceptance Criteria
- [ ] Generating into a fresh `cumulus new` app and then building with
      `swift build` succeeds (the generator-builds-output test, behind
      `CUMULUS_GENERATOR_BUILD=1` like the existing one).
- [ ] The generated app's tests pass against Mongo:
  - setup creates an admin and signs in;
  - login succeeds and fails (422 with the alert);
  - sign-out deletes the cookie and the session;
  - an expired session is treated as signed out and its document
    deleted;
  - a protected route redirects to login, or to setup when no users
    exist.
- [ ] Passwords are stored only as bcrypt digests (a test asserts the
      plaintext is absent from the stored document), and email is
      normalized (trimmed, lowercased) before uniqueness.
- [ ] Re-running in an app that already has the files exits non-zero and
      writes nothing, unless `--force` is given.
- [ ] The generated files pass the generated app's `.swift-format`
      lint.
- [ ] `cumulus new` is unchanged: auth is opt-in.

## Tests
- Generator into a temp dir, then build (gated nested build).
- The generated app's own Swift Testing suite.
- A unit test of the file list.

## Out of scope
- Passkeys and API tokens (M5).
- Magic-link subscriber sessions (M3).
- Password reset and rate limiting (Prose has neither; ADR 04 records
  them).
- `cumulus g model|controller|scaffold` (15).
