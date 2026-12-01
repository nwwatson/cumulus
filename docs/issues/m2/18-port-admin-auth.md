---
title: "Port: admin authentication — User, Session, setup, sign in/out (via `cumulus g auth`)"
labels: [complexity:high, area:port, kind:feature]
depends_on: [14-generate-auth]
---
## Milestone & why now
M2. Nobody can write a post until someone can sign in. Port the Prose
entry points:
- `admin/setup_controller.rb` (first user becomes admin, only when no
  users exist);
- `admin/sessions_controller.rb` (new, create, destroy);
- `concerns/authentication.rb` and `admin/base_controller.rb`'s
  `require_authentication`;
- `models/user.rb`, `user/authenticatable.rb` and `models/session.rb`;
- the views `admin/sessions/new.html.erb` (without the passkey block)
  and `admin/setup/new.html.erb`, plus the `admin_auth` layout.

Start from `cumulus g auth` output (draft 14). Any edit the port has
to make to the generated code is evidence about the generator; file it
against 14 or as a gap. Don't silently diverge.

`User` links to the M1 `Identity` (`app/models/identity.rb` already
exists in prose-swift). The display name lives on `Identity.name`, as
in Prose's `IdentityBacked`, which builds it from the email local part
when blank.

The development seeds gain Prose's two users
(`db/seeds.rb`: admin@example.com as admin, writer@example.com as
writer). Their password lives in the seeds file, as in Prose.

## App-developer API
The generated code, as adjusted. Routes, per draft 09:
```swift
Resource(in: Self.admin, "setup", new: Admin.SetupController.new, create: Admin.SetupController.create)
Resource(in: Self.admin, "session", new: …, create: …, destroy: …)
```

## Rails analogue / deliberate divergence
These are the Rails files themselves. The one divergence is that the
passkey button is omitted (M5).

## Acceptance Criteria
- [ ] With an empty users collection:
  - `GET /admin` redirects to `/admin/setup/new`;
  - submitting valid setup creates an admin user and its identity,
    signs in, and lands on `/admin` with "Welcome" (Prose's
    `flash.admin.setup.welcome` text);
  - setup is unreachable once any user exists.
- [ ] Sign-in:
  - correct credentials redirect to `/admin` with "Signed in
    successfully.";
  - wrong credentials re-render with 422 and "Invalid email or
    password.";
  - the email is matched case-insensitively and trimmed.
- [ ] Sign-out (`DELETE /admin/session`, via `data-turbo-method`)
      removes the session document and the cookie, then redirects to
      login with "Signed out successfully."
- [ ] An expired session (`expiresAt` in the past) is treated as signed
      out and deleted.
- [ ] Password complexity matches Prose: at least 12 characters, with an
      upper-case letter, a lower-case letter, a digit and a symbol. The
      setup form shows the error and responds 422.
- [ ] `db seed` creates the two development users idempotently
      (`firstOrInsert`, ADR 0025).
- [ ] Every form carries the CSRF token, and a request test proves a
      tokenless sign-in POST is rejected.

## Tests
prose-swift VaporTesting request tests against Mongo, covering each
criterion above.

## Out of scope
- Passkeys and API tokens (M5).
- Role-based gating: Prose gates no post actions by role (writers can
  edit any post). `require_admin` sections are not ported in M2.
- Profile editing.
