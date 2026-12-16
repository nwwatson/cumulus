---
title: "Port: passkeys — register and remove in the admin, and discoverable-credential sign-in on the admin sign-in page"
labels: [complexity:high, area:port, kind:feature]
depends_on: [12-core-json-and-bearer-auth]
---
## Milestone & why now
M5, track E. prose-swift's sign-in page has the password form only;
`app/controllers/admin/SessionsController.swift:8-10` marks passkeys
`TODO(M5)`.

Prose's behaviour (`webauthn` gem 3.4.3, `Gemfile.lock:451`):
- **Config** (`config/initializers/webauthn.rb`): `allowed_origins` from
  `WEBAUTHN_ORIGIN`, `rp_id` from `WEBAUTHN_RP_ID`, both defaulting to
  localhost; `rp_name` "Prose". `config/deploy.yml:67-68` has both
  commented out.
- **Model** (`passkey.rb`): user, `credential_id` (unique), `public_key`,
  `name`, `sign_count`, `last_used_at`. `has_many :passkeys` on User.
- **Manage** (`admin/passkeys_controller.rb`, `routes.rb:83-87`), signed-in
  users, own passkeys only:
  - index, newest first;
  - `POST registration_options` answers JSON options with a fresh random
    `user.id`, name and display name, and the user's credentials
    excluded; the challenge goes in the session (`:7-19`);
  - `create` takes a form POST of `name` and a JSON `credential` string
    built by `passkey_controller.js:79-111`, verifies it against the
    challenge, stores the passkey (name defaults to "Passkey"), clears
    the challenge, and redirects with a notice; any WebAuthn or JSON
    error redirects with the message as alert (`:21-39`);
  - `destroy` removes one of the user's own passkeys (`:41-46`).
- **Sign in** (`admin/passkey_authentication_controller.rb`,
  `routes.rb:77-80`), unauthenticated:
  - `POST options`: `options_for_get` with **no** `allowCredentials`
    (discoverable credentials), challenge in the session (`:7-12`);
  - `POST verify`: find the passkey by the assertion's credential id,
    verify signature, challenge and sign count, store the new count and
    `last_used_at`, clear the challenge, start the session, answer
    `{"redirect_url": "/admin"}`; any failure is 422 `{"error": …}`
    (`:14-34`).
  - The sign-in page shows "Sign in with a passkey" only when any passkey
    exists (`admin/sessions/new.html.erb:25-44`). Both JSON calls send
    the CSRF token in `X-CSRF-Token` (`lib/request.js:9`).
- Registration does not ask for a resident key, so whether a new passkey
  can be used for this discoverable sign-in is up to the authenticator.

Prose never ran in production, so no passkeys carry over; the port's
relying-party id is simply the production domain.

**The Swift library, checked on 2026-12-15** with `gh repo view` and
`gh api`: `swift-server/swift-webauthn` exists (moved from
`brokenhandsio`), Apache-2.0, not archived, 178 stars. It is still
**beta**: 1.0.0-beta.4 (2026-11-20). `WebAuthnManager.beginAuthentication`
takes `allowCredentials: nil` and `finishAuthentication` takes the
stored public key and sign count (`Sources/WebAuthn/WebAuthnManager.swift:151-200`),
so discoverable sign-in works by looking the credential up by id first,
as Prose does. It depends on `brokenhandsio/swift-cbor` (1.0.0-rc.1),
swift-crypto (`3.8.1..<6.0.0`) and swift-log. **Gap:** at beta.4,
`PublicKeyCredentialCreationOptions` has no `excludeCredentials` field
(its coding keys stop at `authenticatorSelection`, `:123-129`), so the
port adds that key to the options JSON itself. **Toolchain catch:**
beta.3 and beta.4 declare `swift-tools-version: 6.3`; beta.1 and beta.2
declare 6.0. prose-swift builds on `swift:6.2-noble` (`Dockerfile:15`).

## App-developer API
App code:
```swift
// a prose-swift dependency, recorded in Package.swift with its reason
.package(url: "https://github.com/swift-server/swift-webauthn.git", exact: "1.0.0-beta.N")

let webauthn = WebAuthnManager(configuration: .init(
    relyingPartyID: env.webauthnRPID, relyingPartyName: "Prose", relyingPartyOrigin: env.webauthnOrigin))

func verify(_ req: Request) async throws -> JSONOutcome {          // names from draft 12
    let credential = try req.json(AuthenticationCredential.self)
    let challenge = try await PasskeyChallenge.consume(for: req, purpose: .authentication)
    guard var passkey = try await Passkey.find(credentialID: credential.id, on: req.db) else { … }
    let verified = try webauthn.finishAuthentication(credential: credential, expectedChallenge: challenge,
        credentialPublicKey: passkey.publicKey, credentialCurrentSignCount: passkey.signCount)
    …
}
```

## Rails analogue / deliberate divergence
`webauthn-ruby` becomes swift-webauthn. Divergences, per owner decision 2
(2026-12-15, fix): registration asks for a resident key
(`residentKey: required`), so every passkey registered here works for
the discoverable sign-in; the challenge is single-use server-side, not
a cookie value (Cumulus cookies are signed, not encrypted, ADR 0029).

## Acceptance Criteria
- [ ] The library choice is recorded: which beta, and either moving
      prose-swift's image to Swift 6.3 or pinning beta.2 with the reason.
      The beta status is named as a risk in the PR.
- [ ] Boot refuses to start in production when `WEBAUTHN_RP_ID` or
      `WEBAUTHN_ORIGIN` is unset, or when the origin's host is not the
      RP id or a subdomain of it. Development defaults to localhost as
      Prose does. Test.
- [ ] Register: options exclude the user's existing credentials (the
      `excludeCredentials` key added by the port, see above) and ask
      for a resident key; a verified credential is stored with name,
      public key and sign count; a bad credential or a stale challenge
      redirects with an alert and stores nothing. Tests with recorded
      fixture ceremonies.
- [ ] Each challenge is single-use and expires after 5 minutes: a second
      `verify` with the same assertion is 422 (replay). Test.
- [ ] Sign in: options carry no `allowCredentials`; verify with an unknown
      credential, a wrong signature, a wrong origin, a wrong RP id hash
      or a sign count that went backwards is 422 and starts no session.
      Tests.
- [ ] A good assertion starts the same session as password sign-in
      (`startSession`), updates the count and `lastUsedAt`, and answers
      the redirect JSON. Test.
- [ ] The options and verify POSTs check the form token from the
      `X-CSRF-Token` header (draft 12). Test.
- [ ] The sign-in button appears only when a passkey exists. Test.
- [ ] A user can delete only their own passkeys (404 otherwise). Test.
- [ ] `passkey_controller.js` is ported with only URL and token-header
      changes. Manual check in the PR: register and sign in with a
      platform passkey in Safari or Chrome on the dev server.

## Tests
prose-swift `AppTests` against a real Mongo, with fixture
registration and assertion payloads generated once from a software
authenticator and checked in.

## Out of scope
- Passkeys for subscribers (Prose has them for staff only).
- Passwordless account creation, attestation trust, conditional UI
  autofill.
- Rate limiting sign-in (Prose has none).
