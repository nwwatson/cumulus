# Issue #465: Port: passkeys — register and remove in the admin, and discoverable-credential sign-in on the admin sign-in page

Planned 2026-12-17 against cumulus `bfdce6d`, prose-swift `85ae266`
(after #466 merged) and prose-rails `c176ff7`.

**Do not start step 1 until the owner has answered "Owner decisions
needed" (OD1 at least).** OD1 chooses the library version and the
toolchain, and the issue's first acceptance criterion is that choice.
The plan is written against the recommended answers; the section says
what changes for the others.

## Where the work happens

- **Code:** the prose-swift worktree
  `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-465` (branch
  `issue-465-passkeys`). Every path below that starts with `app/`,
  `Tests/`, `bin/`, `Package.swift`, `Dockerfile`, `compose.yaml`,
  `.env.example`, `.github/` or `README.md` is in that worktree. It
  builds against `../cumulus`, the main cumulus checkout, which the
  coordinator keeps on `master`; never edit that checkout.
- **Docs:** this cumulus worktree carries the plan and the ledger tick
  only (`docs/plans/issue-465.md`, `docs/issues/m5/README.md`). No file
  under `Sources/` or `Tests/` in cumulus changes.
- **Rails source, read-only:**
  `/Users/nwwatson/Projects/full-stack-vapor/prose-rails`.
- Two PRs: prose-swift (the port) and cumulus (plan + ledger,
  `Closes #465`). Merge the prose-swift PR first.

## Understanding

Prose staff can register passkeys on an admin page, remove their own,
and sign in on the admin sign-in page with a discoverable credential (no
email typed first). The port does the same in prose-swift with the
`swift-webauthn` library, plus the two divergences the issue fixes:
registration asks for a resident key, and each challenge is a
server-side record that is used once and expires after 5 minutes.

### What Prose does (read from the source, not the issue summary)

- `config/initializers/webauthn.rb`: `allowed_origins` =
  `[WEBAUTHN_ORIGIN]` (default `http://localhost:3000`), `rp_id` =
  `WEBAUTHN_RP_ID` (default `localhost`), `rp_name` "Prose".
- `app/models/passkey.rb`, migration `20260224192846`: `user_id`,
  `credential_id` (string, unique index), `public_key` (string), `name`,
  `sign_count` (default 0), `last_used_at`, timestamps. Presence of
  `credential_id`, `public_key`, `name`; uniqueness of `credential_id`.
  `User has_many :passkeys, dependent: :destroy`.
- `admin/passkeys_controller.rb` (signed-in users, `current_user.passkeys`
  only, admins included: nobody sees or deletes another user's passkey):
  - `index`: newest first.
  - `registration_options`: `options_for_create` with a fresh
    `WebAuthn.generate_user_id` (64 random bytes) each call, `name` =
    the user's email, `display_name`, `exclude` = the user's credential
    ids. Challenge into the session.
  - `create`: form POST with `name` and `credential` (a JSON string).
    Verifies, stores (`name.presence || "Passkey"`), redirects to the
    index with notice "Passkey registered successfully.". On
    `WebAuthn::Error` or `JSON::ParserError`: redirect to the index with
    the exception message as the alert. The session challenge is cleared
    only on success.
  - `destroy`: scoped `find`, so another user's id is a 404. Notice
    "Passkey removed.".
- `admin/passkey_authentication_controller.rb` (no authentication):
  - `options`: `options_for_get` with no `allowCredentials`.
  - `verify`: body `{"credential": {id, rawId, type, response:
    {authenticatorData, clientDataJSON, signature, userHandle},
    clientExtensionResults}}`. Finds the passkey by credential id,
    verifies, stores the new count, touches `last_used_at`, starts the
    session, answers `{"redirect_url": "/admin"}`. Any `WebAuthn::Error`,
    `RecordNotFound`, `TypeError` or `NoMethodError` (a malformed body)
    is 422 `{"error": <message>}`.
- Views: `admin/passkeys/index.html.erb` (register box, table of name /
  registered / last used / remove, or "No passkeys registered. Add one
  to enable passwordless sign-in."); `admin/sessions/new.html.erb:25-44`
  shows the "or" divider and "Sign in with passkey" only when
  `Passkey.any?`; the sidebar link "Passkeys" with the `finger-print`
  icon sits between "Navigation" and "API Tokens"
  (`layouts/_admin_sidebar_content.html.erb:66`), for every signed-in
  user.
- `app/javascript/controllers/passkey_controller.js` and
  `lib/request.js` (the `X-CSRF-Token` header).
- webauthn-ruby 3.4.3 defaults that matter (read from the installed
  gem): algorithms `ES256`, `PS256`, `RS256`; user verification not
  required; the sign-count rule is "if either count is non-zero, the new
  one must be greater" — the same rule swift-webauthn applies.
- Prose's own tests stub `WebAuthn::Credential.from_get`; no real
  ceremony is verified there. The port's tests verify real ones.

### The library, verified 2026-12-17 (`gh api`, a clone of both tags, and probes)

- **Canonical repository: `brokenhandsio/swift-webauthn`.** The issue has
  the move backwards: `gh api repos/swift-server/swift-webauthn` answers
  `full_name: brokenhandsio/swift-webauthn`. Use
  `https://github.com/brokenhandsio/swift-webauthn.git`. Apache-2.0, not
  archived, 178 stars, last push 2026-11-24.
- **Tags:** `1.0.0-beta.1` (2025-11-03), `beta.2` (2026-11-06), `beta.3`
  (2026-11-16), `beta.4` (2026-11-20, commit `cc30f39`). Tools version:
  beta.1 and beta.2 `6.0`; beta.3, beta.4 and `main` `6.3`.
- **A published security advisory covers every version before beta.4.**
  `GHSA-6hhq-f689-wcc5`, severity high, published 2026-11-20, vulnerable
  `0.0.1 – 1.0.0-beta.3`, patched `1.0.0-beta.4`: a registration response
  whose credential public key is the single byte `0x04` makes
  `CredentialPublicKey.init` slice out of range, a Swift trap that kills
  the server process. **Reproduced here on beta.2** (`Fatal error: Array
  index is out of range`); beta.4 throws `WebAuthnError.invalidKeyType`
  for the same bytes. The issue was written without this fact. In this
  port `finishRegistration` is only reached by a signed-in user, so on
  beta.2 any staff account (writers included) could stop the server with
  one request.
- **Dependencies.** beta.2: `SwiftCBOR` (`valpackett/SwiftCBOR`, declared
  `from: "0.4.7"` under its old owner name; resolves to 0.7.1),
  swift-crypto `3.8.1 ..< 6.0.0`, swift-log. beta.4: `brokenhandsio/swift-cbor`
  `from: "1.0.0-rc.1"` (resolves today to the tag `1.0.0-rc-3`; MIT, 12
  stars, tools 6.3, no dependencies of its own unless an environment flag
  is set), swift-crypto `3.8.1 ..< 6.0.0`, swift-log. prose-swift already
  resolves swift-crypto 4.5.2 and swift-log, so either choice adds two
  packages: the library and one CBOR package. `swift-docc-plugin` is
  declared by the library but is not resolved into a consumer's graph
  (checked in the probe's `Package.resolved`).
- **API, the same in beta.2 and beta.4 for every call this port makes**
  (a whitespace-insensitive diff of `Sources/` shows only: the CBOR
  package swap, `public import Foundation`, new public memberwise
  initialisers on the credential types, the `type` key added to
  `RegistrationCredential.encode`, the AAGUID byte handling, and the
  removal of the crashing branch):
  - `WebAuthnManager(configuration: .init(relyingPartyID:relyingPartyName:relyingPartyOrigin:))`.
  - `beginRegistration(user:timeout:attestation:publicKeyCredentialParameters:authenticatorSelection:)`
    returns `PublicKeyCredentialCreationOptions`. Its coding keys are
    `challenge`, `user`, `rp`, `pubKeyCredParams`, `timeout`,
    `attestation`, `authenticatorSelection`: **no `excludeCredentials`**,
    in beta.2, beta.4 and `main`.
  - Resident key: `AuthenticatorSelection(residentKey: .required)`.
    Encoded as `"authenticatorSelection":{"residentKey":"required","requireResidentKey":true}`
    (probed).
  - `beginAuthentication(timeout:allowCredentials:userVerification:)`;
    with `allowCredentials: nil` the encoded JSON has no
    `allowCredentials` key: `{"rpId":…,"userVerification":"preferred","challenge":…,"timeout":60000}`
    (probed).
  - `finishRegistration(challenge:credentialCreationData:requireUserVerification:supportedPublicKeyAlgorithms:pemRootCertificatesByFormat:confirmCredentialIDNotRegisteredYet:)`
    is `async throws`. It checks `clientDataJSON.type == "webauthn.create"`,
    the challenge, the origin (**exact string equality** with
    `relyingPartyOrigin`), `SHA256(rpID) == rpIdHash`, the user-present
    flag, that the key's algorithm is in the supported list, that the
    attestation format is `none` with an empty statement (anything else
    is `attestationVerificationNotSupported`), and calls the closure with
    the credential id.
  - `finishAuthentication(credential:expectedChallenge:credentialPublicKey:credentialCurrentSignCount:requireUserVerification:)`
    is `throws`. It checks type `webauthn.get`, challenge, origin, RP id
    hash, user present, the sign count (`if new > 0 || stored > 0 { new
    must be > stored }`, else `potentialReplayAttack`; equal counts are
    refused, 0 and 0 pass), then the signature over
    `authenticatorData || SHA256(clientDataJSON)` with the stored COSE
    key.
  - **Errors are three unrelated types** (probed): `WebAuthnError` (a
    public `Hashable` struct with static values such as
    `.invalidSignature`, `.relyingPartyIDHashDoesNotMatch`,
    `.potentialReplayAttack`, `.credentialIDAlreadyExists`); an
    **internal** enum `CollectedClientDataVerifyError` for a wrong
    challenge, origin or ceremony type (app code cannot name it; its
    `"\(error)"` is `challengeDoesNotMatch` / `originDoesNotMatch`); and
    `DecodingError` for a body that is not the expected JSON. The text
    of `"\(error)"` for a `WebAuthnError` differs between beta.2 and
    beta.4, so nothing may depend on it.
  - **Credential id spelling trap** (probed): the `Credential` that
    `finishRegistration` returns has `id` in **standard, padded base64**
    (`q6GVl+JMjlQW27hVbzHQUQ==`), while the browser's `id`, the closure's
    argument and `AuthenticationCredential.id` are **base64url**
    (`q6GVl-JMjlQW27hVbzHQUQ`). Store and look up the base64url form;
    never store `Credential.id`.
- **Toolchains.** Local: Swift 6.4.4 (macOS). prose-swift: tools version
  6.2, `Dockerfile:15` and `.github/workflows/ci.yml:25,34` use
  `swift:6.2-noble`, `bin/setup:8` says "Swift 6.2+". Docker Hub has
  `swift:6.3-noble` (6.3.3) and `swift:6.4-noble` (6.4.4).
- **Probe results** (a scratch package that builds a software
  authenticator with swift-crypto P-256, runs both ceremonies and 17
  negative cases):

  | Library | Toolchain | Result |
  | --- | --- | --- |
  | beta.2 | macOS 6.4.4, debug | builds; all cases as expected; the `0x04` key traps |
  | beta.2 | `swift:6.2-noble`, release with the Dockerfile's flags | builds; all cases as expected |
  | beta.4 | `swift:6.2-noble` | does not resolve: "contains incompatible tools version (6.3.0)" |
  | beta.4 | macOS 6.4.4, debug | builds; all cases as expected; the `0x04` key is `invalidKeyType` |
  | beta.4 | `swift:6.3-noble`, release, with and without `-Xswiftc -no-whole-module-optimization` | builds both ways; cases as expected (run on the build without the flag) |
  | beta.4 | `swift:6.4-noble`, release, no extra flag | builds; cases as expected |
  | beta.4 | `swift:6.4-noble`, release with `-Xswiftc -no-whole-module-optimization` | **fails**: `unable to open dependencies file (…/Logging-primary.d)` |
  | prose-swift `85ae266` (no passkeys) | `swift:6.4-noble`, debug `swift build --product App` | builds, 97 s |
  | prose-swift `85ae266` (no passkeys) | `swift:6.4-noble`, `swift build -c release --static-swift-stdlib --product App` (whole-module, **without** the #194 flag) | builds in 503 s, no hang; the binary was not run |
  | prose-swift `85ae266` (no passkeys) | `swift:6.3-noble`, release with the Dockerfile's flags | **inconclusive**: the probe's own output pipe ended the build at step 838 of 1699 after 7 minutes, with no compiler error up to there |

- **An independent software authenticator exists on this machine.**
  webauthn-ruby 3.4.3, the gem Prose uses, ships `WebAuthn::FakeClient`.
  It is installed under
  `~/.local/share/mise/installs/ruby/3.4.13/` and runs
  (`LC_ALL=en_US.UTF-8 <that ruby> script.rb`). A registration and an
  assertion it produced for origin `http://localhost:8080`, RP id
  `localhost`, were verified by swift-webauthn beta.4 in the probe. The
  fixtures come from it (Test Strategy).

### Decisions this plan makes (each is a stated divergence for the README and the PR)

1. **Challenge store.** A `passkey_challenges` document per issued
   challenge; the browser holds only the document's id in a signed
   cookie. Consuming deletes the document, and `delete(on:)` reports
   whether this call removed it (cumulus ADR 0067), so of two requests
   with the same cookie exactly one gets the challenge. Prose keeps the
   challenge in the session until a success; the port burns it on every
   verify attempt, success or failure.
2. **One fixed error message.** `create` redirects with the alert
   "Passkey could not be registered." and `verify` answers 422
   `{"error":"Passkey sign-in failed."}` for every failure. Prose shows
   the exception's message. The library's messages are type names
   (`WebAuthnError(reason: …)`), and a distinct message per check tells
   an attacker which check failed (unknown credential vs bad signature).
   The server log gets the real error at `info`, with no request data.
   See OD4.
3. **Algorithms: ES256, PS256, RS256**, webauthn-ruby's defaults, passed
   to both `beginRegistration` and `finishRegistration`. The library's
   default list also offers RS1 (SHA-1) and ES384/ES512/RS384/RS512/PS384/PS512.
4. **Dev and test origin `http://localhost:8080`**, not Prose's `:3000`:
   8080 is prose-swift's port and its `APP_URL` default.
5. **No user-handle check.** As in Prose, the assertion's `userHandle` is
   ignored; the credential id finds the passkey and the passkey names the
   user.
6. **`has_many :passkeys, dependent: :destroy` is not ported**:
   prose-swift has no user deletion (`ApiToken.swift` says the same).

## Milestone

M5 (PRD §5, "the long tail": "API tokens, passkeys, …"), epic #22, track
E, draft 38. The Prose need: `Admin::PasskeysController`,
`Admin::PasskeyAuthenticationController` and the passkey button on the
sign-in page; `app/controllers/admin/SessionsController.swift:8-10` in
prose-swift marks it `TODO(M5)`.

## ADR Coverage

**No new cumulus API surface, so no cumulus ADR is needed for the port.**
Everything the port calls is already accepted:

- ADR 0029: signed cookies (`req.signedCookies`), `resetFormToken`, the
  generated `startSession`; its decision 2 (cookies are signed, not
  encrypted) is why the challenge is not a cookie value.
- ADR 0032 and `Security/FormToken.swift`: every non-GET route checks the
  form token, from the `authenticity_token` field **or the `X-CSRF-Token`
  header**; `TestBrowser.headers` / `jsonHeaders` send the header.
- ADR 0070: `req.json(_:)`, `JSONResponse` (`.ok`, `.status(.unprocessableEntity, …)`),
  `any WriteResponse`, `Group(errors: .json)`; decision 9's table row
  "38 (#465)" fixes the shapes: `options` has no body, `verify` reads a
  nested `{credential: …}` with `req.json`, answers are `JSONResponse`.
- ADR 0067: `delete(on:) -> Bool`, the single-use primitive.
- ADR 0010 / 0027 / 0064: `Namespace`, `Resources`, `Resource(_:in:create:)`.

**The dependency is prose-swift's, not cumulus's.** CLAUDE.md's "adding a
dependency requires an ADR" rule is about cumulus's own graph (Vapor,
MongoKitten, swift-argument-parser, swift-syntax), which this issue does
not touch. The choice is recorded where the app's other dependencies are:
a comment in `Package.swift`, the README, the PR and the ledger line.
Whether the owner also wants a cumulus ADR ("passkeys are app code"), as
0074 and 0083 did for streaming HTTP and Stripe, is OD3; it is not
required.

**Framework gaps: none that block.** Checked one by one:

| Need | Status |
| --- | --- |
| Form token read from `X-CSRF-Token` on a JSON POST | exists (`FormToken.submitted(by:)`) |
| JSON answers with 200 and 422 from a write route | exists (`JSONResponse`, ADR 0070) |
| A nested JSON body | exists (`req.json`) |
| `startSession` from a JSON action | exists (app code, `Authentication.swift`); the signed-cookie middleware writes cookies on any answer |
| A single-use server-side record | exists (`@Model` + `delete(on:) -> Bool`) |
| Literal `POST` routes inside the form-token check | exists (`Resource("options", in: Namespace(…), create:)`, as `readingListImport` does) |
| Removing expired challenges nobody consumed | **known open gap, not blocking**: the ODM has no query-wide delete (#506, open, `needs-adr`) and its TTL index is `package` (`Index.expiring`, ADR 0070 decision 6). Correctness never depends on it: expiry is checked in code. See OD2. |

## Owner decisions needed

**Answered 2026-12-18 by the owner:** OD1 = **A** (swift-webauthn
1.0.0-beta.4, exact pin; prose-swift's image moves to `swift:6.4-noble`).
OD2–OD5 were not answered separately and are built as recommended;
the owner can overturn them at review.

**Linux gate (2026-12-18):** the owner approved moving cumulus's
`bin/linux-check` to `swift:6.4-noble` in a separate change
(a separate toolchain change). This
port uses the normal Linux gate once that merges, and **must not merge
before it**: until then, other ports' 6.2 Linux runs could not resolve
swift-webauthn. The bin/linux-check follow-up issue this plan proposed is
dropped.

### OD1 — library version and toolchain (blocks step 1)

| | A. beta.4, image to Swift 6.4 | A′. beta.4, image to Swift 6.3 | B. beta.2, stay on 6.2 | C. a fork of beta.2 with the one fix |
| --- | --- | --- | --- | --- |
| Advisory GHSA-6hhq-f689-wcc5 | patched | patched | **vulnerable** (reproduced) | patched by us |
| Dockerfile | `FROM swift:6.4-noble`, and the `-Xswiftc -no-whole-module-optimization` flag is removed: that flag fails on 6.4, and without it the whole app release-builds there (503 s, no #194 hang) | `FROM swift:6.3-noble`; build command unchanged (the flag works there for the library; the app's release build on 6.3 was not completed while planning, so it is unproven) | unchanged | unchanged |
| Matches the toolchain the tests run on (macOS 6.4.4) | yes | no (6.3.3, last released 2026-06-30; nobody on the project runs it) | no | no |
| CBOR parser of attacker bytes | swift-cbor 1.0.0 release candidate, same org as the library, fuzzed upstream since beta.4 | same | SwiftCBOR 0.7.1 | SwiftCBOR 0.7.1 |
| cumulus `bin/linux-check --app` (hard-coded `swift:6.2-noble`, `bin/linux-check:56`) | stops working for prose-swift until it takes an image | same | works | works |
| Upkeep | follow upstream betas | follow upstream betas | stuck on a version upstream has declared vulnerable | own a fork of an auth library |

**Recommendation: A (beta.4 on `swift:6.4-noble`)**, exact pin
`1.0.0-beta.4`, with `Package.resolved` committed (it pins
swift-cbor's release-candidate tag too).

- B is not recommendable: it ships a version with a published
  high-severity advisory that any staff account can trigger, in the
  sign-in path's library.
- C keeps 6.2 everywhere but makes the project the maintainer of a fork
  of security code, for a toolchain move the rest of the stack already
  tolerates (macOS development is on 6.4.4 today).
- A over A′: 6.4.4 is the compiler every test already runs under on
  macOS, and the release build of the whole app was proven on its Linux
  image while planning. It costs one more Dockerfile line: the #194
  workaround flag is dropped, which also turns whole-module optimisation
  back on. That is a change to how the production binary is built, so
  the PR must say it and `bin/demo-m1` must pass on the new image (the
  planning probe built the binary and did not run it). A′ keeps the
  build command as it is but puts production on a compiler nobody else
  uses.
- Either A or A′ means production compiles cumulus with a toolchain
  that cumulus's own Linux probe does not use. The image build
  (`docker build`, `bin/demo-m1`) is this port's Linux proof. A
  follow-up cumulus issue gives `bin/linux-check` an image option (its
  script has tests, so it is not a drive-by edit).
- The library is a beta under any option. The PR names that as a risk
  (acceptance criterion 1).

### OD2 — expired challenges nobody consumed

Every `options` POST stores a document; one that is never verified stays.
`options` for sign-in is unauthenticated (it needs a form token, so one
GET first). Options:

- **(a) Recommended: a bounded sweep in app code.** Before issuing,
  `PasskeyChallenge` loads up to 20 expired documents and deletes each
  (`TODO(#506)`), the pattern `Post+Destroy.swift`, `Webhook.swift` and
  `InboxProcessor.swift` already use while #506 is open. Each request
  adds one document and removes up to 20, so the collection cannot grow
  past what five minutes of requests create. The PR comments on #506 to
  add this caller.
- (b) A cumulus change first: make the TTL index public (an
  extends-record to ADR 0070 decision 6, via `/design-api`) and declare
  `Index.expiring(\.expiresAt, afterSeconds: 0)`. Cleaner, and it blocks
  this port on a new ADR and PR.

Neither affects correctness: `consume` refuses an expired challenge
whether or not the document is still stored.

### OD3 — a cumulus ADR for the app's dependency?

Recommendation: no. Record the choice in `Package.swift`, the README and
the ledger. Say so if an ADR is wanted for the M6 guides.

### OD4 — fixed error messages instead of Prose's exception text

Recommendation: fixed messages (decision 2 above). The alternative is a
small table mapping known `WebAuthnError` values to sentences; it leaks
which check failed and cannot cover the internal error type.

### OD5 — the manual browser check

Acceptance criterion 10 needs a person: register and sign in with a
platform passkey in Safari or Chrome on the dev server, and try to
register the same authenticator twice (expect "This passkey is already
registered.", which proves the hand-added `excludeCredentials`). The
implementer cannot do it; the owner does, and the PR records the result.

## Files to Touch

### prose-swift — build and deploy

- `Package.swift` — add
  `.package(url: "https://github.com/brokenhandsio/swift-webauthn.git", exact: "1.0.0-beta.4")`
  with a comment giving the reason, the beta status, the advisory that
  rules out earlier betas and the Swift 6.3 floor; add
  `.product(name: "WebAuthn", package: "swift-webauthn")` to `App` and
  to `AppTests` (tests name `WebAuthnError`). The tools-version line
  stays `6.2` (a root package may declare less than its toolchain).
- `Package.resolved` — gains `swift-webauthn` and `swift-cbor`; commit it.
- `Dockerfile` — line 15 `FROM swift:6.4-noble AS build`; the `RUN swift
  build` line loses `-Xswiftc -no-whole-module-optimization`; the #194
  comment above it is rewritten to say what was observed (the flag fails
  on 6.4 with "unable to open dependencies file", and the whole-module
  build completes without it). Under A′ only the `FROM` line changes.
- `.github/workflows/ci.yml` — lines 25 and 34, the same image.
- `bin/setup` — line 8, "Swift 6.3+" (the library's floor, whichever image is chosen).
- `bin/demo-m1` — line 119's image label, and the `EXPECTED` seeded line
  (line 206): append `, passkeys 0, passkey_challenges 0`. Nothing else;
  compose passes the two new variables as literals.
- `compose.yaml` — under `APP_URL`, add `WEBAUTHN_RP_ID: localhost` and
  `WEBAUTHN_ORIGIN: http://localhost:8080` as literals with a comment
  (set both to the public host and origin when deploying; the app
  refuses to boot without them).
- `.env.example` — both variables, commented, with the rule.
- `README.md` — `### Passkeys` under `## Admin` (what it does, the
  divergences listed under "Decisions this plan makes", the beta and the
  advisory), the two variables under `## Deploy`, the Swift 6.3 floor
  under `## Setup`.

### prose-swift — app

- `app/config/WebAuthnSettings.swift` (new) — `WebAuthnSettings`
  (`relyingPartyID`, `origin`, a `manager: WebAuthnManager`), its
  validation, `Application.webAuthn` storage (the `StripeSettings.swift`
  pattern) and `configureWebAuthn(_:environment:)`.
- `app/config/configure.swift` — **two edits only**: append
  `Passkey.self, PasskeyChallenge.self,` as a new last line of
  `app.cumulus.models` (after `Chat.self, Message.self,`, line 36), and
  one line `try configureWebAuthn(app)` beside `configureStripe(app)`
  (before `app.cumulus.routes`).
- `app/models/Passkey.swift` (new) — the model, indexes, validations,
  `Passkey.Create` form.
- `app/models/PasskeyChallenge.swift` (new) — the model, `issue`,
  `consume`, the sweep.
- `app/services/Passkeys.swift` (new) — the only file that calls
  `WebAuthnManager`: options for both ceremonies (with the added
  `excludeCredentials`), `register`, `authenticate`.
- `app/controllers/admin/PasskeysController.swift` (new) — `index`,
  `create`, `destroy`.
- `app/controllers/admin/PasskeyRegistrationOptionsController.swift`
  (new) — `create`.
- `app/controllers/admin/PasskeyAuthenticationController.swift` (new) —
  `options`, `verify`.
- `app/controllers/admin/SessionsController.swift` — pass whether any
  passkey exists to the page (both renders); delete the `TODO(M5)`.
- `app/config/admin_passkeys_routes.swift` (new) — the four route
  values (routes are never declared beside their actions, #194).
- `app/config/routes.swift` — **three insertions**, listed in step 9.
- `app/views/admin/passkeys/index.html` (new) — the page.
- `app/views/admin/sessions/new.html` — a `showPasskey: Bool` prop and
  the divider-and-button block.
- `app/views/components/admin_sidebar.html` — the "Passkeys" link
  between "Navigation" and "API Tokens".
- `app/helpers/AdminIcon.swift` — `case fingerPrint` with Prose's
  `ICONS["finger-print"]` path (`app/helpers/admin_helper.rb:12`).
- `app/javascript/controllers/passkey_controller.js` (new) — Prose's
  file. `lib/request.js` is already ported and `pinAll` already maps
  `controllers/`; no importmap edit.

### prose-swift — tests

- `Tests/AppTests/Fixtures/passkeys/generate.rb` (new) and the JSON
  files it writes (new) — Test Strategy lists them.
- `Tests/AppTests/Support/PasskeysTestDatabase.swift` (new) — databases
  and `withApp`.
- `Tests/AppTests/Support/PasskeyFixtures.swift` (new) — loads the JSON,
  plants a fixture's challenge, stores a fixture's passkey.
- `Tests/AppTests/WebAuthnSettingsTests.swift`,
  `PasskeyChallengeTests.swift`, `PasskeyModelTests.swift`,
  `PasskeyCeremonyTests.swift`, `AdminPasskeysTests.swift`,
  `PasskeySignInTests.swift` (all new).
- `Tests/AppTests/Support/TestServices.swift` — add
  `try configureWebAuthn(app) { _ in nil }` to `configureTestServices`,
  so a developer's own `WEBAUTHN_*` cannot break the fixtures.
- `Tests/AppTests/ProductionSettingsTests.swift` — add the two names to
  `required` (line 21).
- `Tests/AppTests/SeedsTests.swift` — append
  `, passkeys 0, passkey_challenges 0` to `seededLine` (line 32) and
  `productionSeededLine` (line 37). Nothing else in that file.
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite`
  (line 785): five new write routes join the exact list.
- `Tests/AppTests/AdminLayoutTests.swift`,
  `Tests/AppTests/AdminPostsViewTests.swift` — the sidebar pins that
  list the links; and `AdminLayoutTests.swift:428`,
  `AuthFormTests.swift:26` call `AdminSessionsNew(email:)`, which gains
  an argument.
- `Tests/AppTests/ModelDeclarationTests.swift` — only if its "indexes
  match the Rails schema" case enumerates every model; read it first.

### cumulus (this worktree)

- `docs/plans/issue-465.md` — this file.
- `docs/issues/m5/README.md` — line 506: `- [x] #465 (38-port-passkeys)
  — nwwatson/prose-swift#<n>`, plus the library choice in one clause;
  add an unticked box for each follow-up filed (the `bin/linux-check`
  image option; the move to 6.4 if the owner wants it tracked).
- `.claude/agent-memory/` — whatever the planner and reviewer recorded;
  it is versioned on purpose.

## Order of Operations

Every step is in the prose-swift worktree unless it says cumulus. Build
with `swift build --build-tests`; run only the named suites while
working (`swift test --skip-build --filter <Suite>`), with a Mongo on
`CUMULUS_TEST_MONGO_URL`. `bin/check` (the full gate) is run once at the
end.

0. **Preconditions.** The owner has answered OD1 (and OD2/OD4 if not the
   recommendations). `git -C ../cumulus rev-parse --abbrev-ref HEAD` is
   `master` at or after `bfdce6d`; if not, stop and tell the coordinator.
   `git fetch origin && git merge --ff-only origin/master` in the
   prose-swift worktree (other ports are merging the same day). Re-read
   `configure.swift`'s model list, `SeedsTests.swift:32,37` and
   `bin/demo-m1:206` after the merge: the plan's line numbers are from
   `85ae266`.
1. **Dependency.** Edit `Package.swift`; `swift build`; commit
   `Package.resolved`. Check it lists `swift-webauthn 1.0.0-beta.4` and
   exactly one new CBOR package.
2. **Toolchain.** Change the image in `Dockerfile` and `ci.yml`, drop
   the #194 flag (option A), and fix `bin/setup`'s text. Prove it:
   `docker build --build-context cumulus=../cumulus .` completes (this is
   the Linux proof for the whole port; rerun it at step 14). Expect about
   nine minutes for the release build. If it fails, or runs past 25
   minutes (the #194 symptom was a `swift-frontend` that never finished),
   stop and report with the output; the fallback is option A′, which is
   the owner's call, not a flag change made on the spot.
3. **Settings and the boot check** (`WebAuthnSettings.swift`,
   `configure.swift`'s one call, `TestServices.swift`). The rule:
   - Read `WEBAUTHN_RP_ID` and `WEBAUTHN_ORIGIN` with the existing
     `setting(_:in:)` (trimmed; blank is unset).
   - Development and testing: default `localhost` and
     `http://localhost:8080` when unset. Every other environment: an
     unset one throws the existing `MissingSetting` (name and purpose).
   - Then, in every environment, validate what is used and throw a typed
     `WebAuthnSettingsError` (an enum with a `description`) when:
     the RP id is not a bare host (it has a scheme, `/`, `:`, `@`,
     whitespace, or is empty after trimming a trailing dot);
     the origin does not parse as `scheme://host[:port]` with scheme
     `http` or `https` and **nothing else** (a path, even `/`, a query,
     a fragment or user info is refused, because the library compares
     the origin string exactly and a trailing slash would fail every
     ceremony); the origin's host, lowercased, is neither equal to the
     lowercased RP id nor ends with `"." + rpID`; the scheme is `http`
     and the host is not `localhost` (browsers offer WebAuthn only on
     secure origins).
   - Store the origin string as given (after trimming) and build the
     manager with `relyingPartyName: "Prose"`.
   - `configureTestServices` calls it with `{ _ in nil }`.
   Verify with `WebAuthnSettingsTests` (needs no Mongo).
4. **`Passkey`** (`@Model("passkeys")`): `id`, `userID: ObjectID`,
   `credentialID: String` (base64url, no padding), `publicKey: String`
   (the COSE key bytes as base64url; Prose stores a string too), `name`,
   `signCount: Int`, `lastUsedAt: Date?`, `createdAt`, `updatedAt`.
   Indexes `Index(\.credentialID, unique: true)`, `Index(\.userID)`.
   Validations: presence of `credentialID`, `publicKey`, `name`;
   `.unique(\.credentialID)`. `Passkey.Create: Decodable` with
   `name: String?` and `credential: String?`. A scope
   `Passkey.of(_ user:)` sorted `createdAt` descending.
5. **`PasskeyChallenge`** (`@Model("passkey_challenges")`): `id`,
   `purpose` (a `String`-backed enum: `registration`, `authentication`),
   `userID: ObjectID?` (set for registration), `challenge: String`
   (base64url of the 32 bytes), `expiresAt: Date`, `createdAt`,
   `updatedAt`. Index `Index(\.expiresAt)` (for the sweep).
   - `static let lifetime: TimeInterval = 300`, `static let cookie =
     "passkey_challenge"`.
   - `issue(_ challenge: [UInt8], purpose:, userID:, for req:, now: Date
     = Date())`: sweep (below); if the request's cookie names a stored
     document, delete it (a browser holds at most one live challenge);
     insert the new one; `req.signedCookies.set(cookie, id.hexString,
     expires: expiresAt)`.
   - `consume(purpose:, userID:, for req:, now: Date = Date()) -> [UInt8]?`,
     in this order: read the cookie and **delete the cookie whatever
     happens next**; parse the id; load the document; `guard try await
     document.delete(on: req.db)` returned `true` (so a concurrent
     second consume gets `nil`); only then check `purpose`, `userID`
     (equal, both sides) and `expiresAt > now`; decode and return the
     bytes. Any failure is `nil`. The delete comes before the checks so
     a wrong-purpose or expired document is removed too, and the checks
     read the loaded copy, whose fields never change after insert.
   - The sweep (OD2 a): `where(\.expiresAt < now).limit(20).all`, delete
     each, `// TODO(#506): one query-wide delete.`
   Verify with `PasskeyChallengeTests`.
6. **`Passkeys` service** (`app/services/Passkeys.swift`), the only
   importer of `WebAuthn` besides the settings file and the tests.
   - `static let algorithms: [PublicKeyCredentialParameters]` = ES256,
     PS256, RS256 (`.init(alg: .algES256)` and so on).
   - `registrationOptions(for user:, identityName:, excluding: [Passkey],
     using manager:)`: `beginRegistration(user: .init(id: <64 random
     bytes from the system generator>, name: user.email, displayName:
     identityName), publicKeyCredentialParameters: algorithms,
     authenticatorSelection: .init(residentKey: .required))`. Leave the
     library's defaults for `timeout` and `attestation` (`none`).
     Return an app `Encodable & Sendable` struct that encodes the
     library's options and then adds the key (probed: two keyed
     containers on one encoder merge):

     ```swift
     func encode(to encoder: any Encoder) throws {
         try options.encode(to: encoder)
         var container = encoder.container(keyedBy: CodingKeys.self)
         try container.encode(excludeCredentials, forKey: .excludeCredentials)
     }
     ```

     `excludeCredentials` is an array of the app's own
     `{ "type": "public-key", "id": <credentialID> }` (the stored
     base64url string as it is), which is what webauthn-ruby sends. Do
     not use the library's `PublicKeyCredentialDescriptor`: it also
     encodes `"transports":[]`, which Prose never sent and whose effect
     in browsers was not checked. The key is always present, `[]` when
     the user has none.
   - `authenticationOptions(using:)`: `beginAuthentication()` with no
     arguments (no `allowCredentials`).
   - `register(_ json: String, challenge: [UInt8], …) async throws ->
     (credentialID: String, publicKey: String, signCount: Int)`: decode
     `RegistrationCredential` from the JSON string with `JSONDecoder`;
     `finishRegistration(challenge:credentialCreationData:supportedPublicKeyAlgorithms:
     algorithms, confirmCredentialIDNotRegisteredYet:)` where the closure
     answers whether no `Passkey` has that id; take the credential id
     from `credentialCreationData.id.asString()` (base64url, **not** the
     returned `Credential.id`) and refuse (throw) unless it equals the
     base64url of `rawID`; `publicKey` is the returned bytes as
     base64url; `signCount` is `Int(credential.signCount)`.
   - `authenticate(_ credential: AuthenticationCredential, challenge:,
     passkey:) throws -> Int`: decode the stored key back to bytes
     (throw when it does not decode), call `finishAuthentication` with
     `credentialCurrentSignCount: UInt32(clamping: passkey.signCount)`,
     return `Int(newSignCount)`.
   Verify with `PasskeyCeremonyTests` (no Mongo for `authenticate`; the
   register closure can be a parameter so that case needs none either).
7. **`Admin.PasskeysController`**:
   - `index`: the user's passkeys newest first, `now` for "last used".
   - `create(_ req:) -> FormOutcome`: `req.form(Passkey.Create.self)`;
     `consume(purpose: .registration, userID: Current.user.value.id)`
     **first**; then `register`; then `Passkey(…, name: blank ? "Passkey"
     : name)` and `create(on:)`. A missing challenge, a missing
     `credential` field, anything `register` throws, or a
     `ValidationFailed<Passkey>` (the unique index losing a race) is
     `.redirect(to: Routes.adminPasskeys.path(), alert: "Passkey could
     not be registered.")` with nothing stored. Success is
     `.redirect(…, notice: "Passkey registered successfully.")`.
   - `destroy(_ req:, id: ObjectID)`: `Passkey.where(\.userID ==
     Current.user.value.id).find(\.id, id, on:)` (404 for another
     user's, for an admin too), delete, `.redirect(…, notice: "Passkey
     removed.")`.
   - **Error handling shape (applies to every action here and in step
     8):** the coordinator reports that Swift 6.2 release builds crash on
     a typed-throws `catch .someCase` pattern inside an async action.
     Whatever the toolchain OD1 picks, write a plain `catch { … }` and
     inspect or rethrow inside it (`if let failed = error as?
     ValidationFailed<Passkey> { … } else { throw error }`); never
     `catch .case`, and do not put `req.json`/`req.form` (typed throws)
     under a pattern catch. Keep database calls outside the `do` that
     wraps the library call, so a Mongo failure stays a 500 and is not
     reported as a bad credential.
8. **`Admin.PasskeyRegistrationOptionsController.create`** →
   `JSONResponse<…>`: build the options, `issue(options.challenge,
   purpose: .registration, userID:)`, `.ok(options)`.
   **`Admin.PasskeyAuthenticationController`**:
   - `options(_:) -> JSONResponse<PublicKeyCredentialRequestOptions>`:
     `issue(…, purpose: .authentication, userID: nil)`, `.ok`.
   - `verify(_:) -> any WriteResponse`, in this order:
     1. Decode `struct Input: Decodable { var credential:
        AuthenticationCredential }` with `req.json`; any failure → the
        422 (Prose answers 422 for a malformed body too). The challenge
        is untouched by a body that does not decode.
     2. `consume(purpose: .authentication, userID: nil)`; `nil` → 422.
        From here the challenge is spent whatever follows.
     3. Find the passkey by `credential.id.asString()`; none → 422.
     4. `Passkeys.authenticate`; a throw → 422.
     5. Store the count and the use, conditionally:
        `Passkey.where(\.id == passkey.id, \.signCount ==
        passkey.signCount).updateAll(.set(\.signCount, to: new),
        .set(\.lastUsedAt, to: now), .set(\.updatedAt, to: now), on:)`;
        a result other than 1 → 422 (another request moved the counter
        between the read and the write). No test can interleave that
        arm; say so in the PR.
     6. Load the user (`User.where(\.id == passkey.userID).first`);
        none → 422.
     7. `try await startSession(user, req)` (the same function password
        sign-in calls), then
        `JSONResponse.ok(Redirect(redirectURL: Routes.adminRoot.path().description))`
        with the key `redirect_url`.
     The 422 is `JSONResponse.status(.unprocessableEntity,
     Failure(error: "Passkey sign-in failed."))`. Log the underlying
     error once at `info` (`req.logger`), with the error value only:
     never the body, the cookie or the credential id.
9. **Routes.** `admin_passkeys_routes.swift`:

   ```swift
   extension Routes {
       /// `GET` and `POST /admin/passkeys`, `DELETE /admin/passkeys/:id`.
       static let adminPasskeys = Resources(
           in: admin, index: Admin.PasskeysController.index,
           create: Admin.PasskeysController.create, destroy: Admin.PasskeysController.destroy)
       /// `POST /admin/passkeys/registration_options`.
       static let adminPasskeyRegistrationOptions = Resource(
           "registration_options", in: Namespace("admin/passkeys"),
           create: Admin.PasskeyRegistrationOptionsController.create)
       /// `POST /admin/passkey_authentication/options` and `/verify`.
       static let adminPasskeyAuthenticationOptions = Resource(
           "options", in: Namespace("admin/passkey_authentication"),
           create: Admin.PasskeyAuthenticationController.options)
       static let adminPasskeyAuthenticationVerify = Resource(
           "verify", in: Namespace("admin/passkey_authentication"),
           create: Admin.PasskeyAuthenticationController.verify)
   }
   ```

   `routes.swift`, three insertions and no reordering:
   - after `adminSession` (inside `Group(before: LoadAdminSite(),
     StartFormToken())`, outside `RequireAuthentication`):
     `Group(errors: .json) { adminPasskeyAuthenticationOptions;
     adminPasskeyAuthenticationVerify }`;
   - after `adminApiTokens` (inside the `RequireAuthentication(),
     LoadAdminLayout()` group, outside every `RequireAdmin`):
     `adminPasskeys` and
     `Group(errors: .json) { adminPasskeyRegistrationOptions }`;
   - a sentence in the admin group's comment.
   All five write routes keep the default form-token check. Confirm with
   `App routes` (or `app.cumulus.routeTable` in the pin test) that the
   five paths and methods are exactly those of Prose's `routes.rb:77-87`.
   If `Resources`/`Resource` cannot express one of them, stop and report
   it as a gap; do not reach for `PostRoute` (it only boots under
   `formToken: .skip`).
10. **Views and the sidebar.** `admin/passkeys/index.html` from Prose's
    ERB, in English (the port has no i18n): title "Passkeys", the
    register box (`data-controller="passkey"`, the error paragraph, the
    name input with `data-passkey-target="nameInput"` and placeholder
    "e.g., MacBook Touch ID", the button `data-action="passkey#register"`),
    the table (name; registered date in the format the API tokens page
    uses; "… ago" or "Never"; a remove form: `POST` with `_method=delete`,
    `context.csrfTokenField` and `data-turbo-confirm="Remove this passkey?
    You won't be able to sign in with it anymore."`), or the empty
    sentence. `sessions/new.html`: `@template(email: String, showPasskey:
    Bool)` and Prose's block inside `@if showPasskey`. `SessionsController`
    computes `try await Passkey.where().exists(on: req.db)` for `new` and
    for the invalid re-render. Sidebar link and icon.
11. **JavaScript.** Copy Prose's `passkey_controller.js`. The URLs
    (`/admin/passkey_authentication/options`, `…/verify`,
    `/admin/passkeys/registration_options`, `/admin/passkeys`), the
    hidden field name `authenticity_token` and `csrfToken()` (the
    `<meta name="csrf-token">` that `context.csrfMetaTags` writes, already
    in both admin layouts) are the same in the port, so the expected diff
    is **empty**; `diff` it against the Rails file and put the result in
    the PR. `window.Turbo` exists (other controllers use it).
12. **Fixtures and tests** (Test Strategy). Generate the fixtures before
    writing the request suites.
13. **Pins and docs.** The shared pins listed under Files to Touch;
    README, `.env.example`, `compose.yaml`, `bin/demo-m1`.
14. **Gate.** `swift format --in-place --recursive app Tests`, then
    `bin/check`. Then the image: `docker build --build-context
    cumulus=../cumulus .`, and `bin/demo-m1` if Docker is available
    (it boots production from compose, which proves the boot check
    passes with compose's literals and the seeded line matches). Record
    all three results in the PR.
15. **PRs.** prose-swift PR: summary, the library choice with the
    advisory and the beta named as a risk, the divergences, the
    `passkey_controller.js` diff result, the untested arm of step 8.5,
    the gate results, and the manual check (OD5) as an open box for the
    owner. Comment on cumulus #506 naming the sweep as a caller. cumulus
    PR: this plan, the ledger tick with the prose-swift PR number, the
    follow-up boxes, `Closes #465`, and "merge after
    nwwatson/prose-swift#<n>". Its diff is `docs/` and `.claude/` only,
    so `bin/check` takes the docs-only fast path; say so in the body.

## Test Strategy

Swift Testing, in prose-swift's `AppTests`. Every suite that touches
Mongo is `@Suite("…", .serialized, .enabled(…the existing Mongo
condition…), .testDatabases)` and uses a database of its own through
`PasskeysTestDatabase.withApp(database:)`
(`TestDatabasesTests.everyMongoSuiteIsScoped` fails the gate otherwise).
`PasskeysTestDatabase` follows `ApiTokensTestDatabase`: drop `User`,
`App.Session`, `Identity`, `SiteSetting`, `Passkey`, `PasskeyChallenge`;
`configureTestServices`; the in-process `App db prepare` (so the unique
`credentialID` index exists); the fixture site setting. Suggested names:
`prose_swift_passkeys_test` (admin page), `prose_swift_passkey_sign_in_test`,
`prose_swift_passkey_model_test`.

### Fixtures: recorded ceremonies from a software authenticator

`Tests/AppTests/Fixtures/passkeys/generate.rb` runs webauthn-ruby 3.4.3's
`WebAuthn::FakeClient` (the gem Prose itself uses, so the recordings come
from an implementation independent of the library under test) and writes
the JSON files beside it. It is run once and the output is checked in;
the header comment gives the command
(`LC_ALL=en_US.UTF-8 ~/.local/share/mise/installs/ruby/3.4.13/bin/ruby
Tests/AppTests/Fixtures/passkeys/generate.rb`, or any Ruby after `gem
install webauthn -v 3.4.3`). `Fixtures/` is already excluded from the
test target. Keys are random, so a re-run replaces the whole set; no
private key is checked in.

Configuration in the script: origin `http://localhost:8080`, RP id
`localhost` (the testing defaults of step 3). Each file is
`{ "challenge": <base64url>, "credential": <what the browser would
send> }`; `registration.json` also records `public_key` and `id` as
webauthn-ruby computed them, for a cross-check.

| File | How it is made | The one check it fails |
| --- | --- | --- |
| `registration.json` | `client.create(challenge:, rp_id: "localhost", user_verified: true)`; the script verifies it with `WebAuthn::Credential.from_create(...).verify` before writing | none |
| `assertion.json` | same client, `client.get(challenge:, sign_count: 1, user_verified: true)`; verified in Ruby against the registration's key | none |
| `assertion-count-2.json` | same client, a new challenge, `sign_count: 2` | none (used after `assertion.json` to show the count moves) |
| `registration-wrong-origin.json` | a second `FakeClient.new("https://evil.example")`, `create(rp_id: "localhost")` | origin |
| `registration-wrong-rp.json` | `create(rp_id: "evil.example")` from a localhost client | RP id hash |
| `assertion-wrong-origin.json` | a client for `https://evil.example` **sharing the first client's authenticator** (`authenticator:` argument), `get(rp_id: "localhost", sign_count: 1)` | origin (the signature is valid) |
| `assertion-wrong-rp.json` | `FakeAuthenticator` keys its credentials by RP id, so copy them first: `creds = auth.instance_variable_get(:@credentials); creds["evil.example"] = creds["localhost"]`, then `client.get(rp_id: "evil.example", sign_count: 1)` | RP id hash (same credential id and key; the signature is valid over the bytes sent) |
| `assertion-wrong-signature.json` | `assertion.json`'s twin with a fresh challenge, the last byte of `authenticatorData`'s counter changed after signing, counter still above 0 | signature |

All four origin and RP negatives were produced this way while planning,
and webauthn-ruby itself refused each with `OriginVerificationError` or
`RpIdVerificationError`; the script should assert that before writing
each file, and assert the two good files verify.

If the Ruby route fails on the implementer's machine, the fallback is a
Swift generator kept as an environment-gated test
(`PROSE_REGENERATE_PASSKEY_FIXTURES=1`) that writes the same files with
swift-crypto P-256: attestation object = CBOR map `{"fmt": "none",
"attStmt": {}, "authData": bytes}`; registration `authData` =
`SHA256(rpID)` ‖ flags `0x45` ‖ 4-byte counter ‖ 16 zero bytes (AAGUID) ‖
2-byte id length ‖ id ‖ COSE key (`A5 01 02 03 26 20 01 21 58 20 <x> 22 58
20 <y>`); assertion `authData` = `SHA256(rpID)` ‖ `0x05` ‖ counter;
signature = ECDSA P-256 DER over `authData ‖ SHA256(clientDataJSON)`.
The planning probe did exactly this and both library versions accepted
it. Build the byte arrays with `append(contentsOf:)`: one long `+` chain
fails to type-check on Swift 6.2 ("unable to type-check this expression
in reasonable time"). Say in the PR which generator produced the files.

**How a fixture meets the server's random challenge.** A recording is
bound to its challenge. A request test therefore calls the real
`options` endpoint (which sets the cookie and stores the document) and
then `PasskeyFixtures.plant(fixture.challenge, on: db)` overwrites the
stored document's `challenge` field. No production seam exists for
this. `optionsChallengeIsTheStoredOne` (below) proves the value the
endpoint returns is the stored one, so planting changes nothing else.

**Every negative has a positive control in the same suite**: the same
setup with the good fixture succeeds, so a 422 cannot come from a
mistake in the setup. And because every failure answers the same 422,
the *reason* for each negative is pinned one level down, in
`PasskeyCeremonyTests`, by error identity.

### Suites and cases

**`WebAuthnSettingsTests`** (no Mongo; the `mailSettingIsRequired`
pattern: `Application.make(.production)`, call
`configureWebAuthn(app) { settings[$0] }`, shut down, assert).
- `productionRequiresBoth` — arguments: each name × `nil`, `""`, `"  "`:
  throws `MissingSetting` with that name.
- `productionRefusesAnOriginOutsideTheRelyingParty` — RP `example.com`
  with `https://evilexample.com`, `https://example.com.evil.test`,
  `https://other.test`: `WebAuthnSettingsError`.
- `productionAcceptsTheHostAndItsSubdomains` — `https://example.com`,
  `https://admin.example.com`, `https://example.com:8443`,
  `https://EXAMPLE.com` with RP `example.com`; and compose's own pair
  `localhost` / `http://localhost:8080`.
- `originMustBeABareOrigin` — a trailing `/`, a path, a query,
  `ftp://…`, no scheme, `http://example.com` (not localhost): refused.
- `relyingPartyIDMustBeAHost` — `https://example.com`,
  `example.com:8443`, `example.com/`: refused.
- `developmentAndTestingDefaultToLocalhost` — both environments, nothing
  set: `localhost` and `http://localhost:8080`; a set pair is used.
- `ProductionSettingsTests.composePassesEveryRequiredVariable` covers
  compose once `required` has the two names.

**`PasskeyCeremonyTests`** (the `Passkeys` service with a manager built
for `localhost` / `http://localhost:8080`; no Mongo).
- `recordedRegistrationVerifies` — returns the credential id equal to
  the fixture's `id` (base64url, no `+`, `/` or `=`), a key that decodes,
  count 0; the key equals the one webauthn-ruby recorded.
- `recordedAssertionVerifies` — returns 1 against a stored count of 0.
- `wrongSignatureIsRefused` — `error as? WebAuthnError == .invalidSignature`.
- `wrongRelyingPartyIsRefused` (both ceremonies) —
  `.relyingPartyIDHashDoesNotMatch`.
- `wrongOriginIsRefused` (both ceremonies) — the error is **not** a
  `WebAuthnError` and `"\(error)" == "originDoesNotMatch"` (the internal
  type; comment that upstream PR #143 would make it a `WebAuthnError`,
  so a library bump changes this line).
- `wrongChallengeIsRefused` — `"\(error)" == "challengeDoesNotMatch"`.
- `signCountMustIncrease` — `assertion.json` (count 1) against stored 1
  and stored 9: `.potentialReplayAttack`; against stored 0: passes.
- `registrationAlreadyKnownIsRefused` — the closure answers `false`:
  `.credentialIDAlreadyExists`.
- `oneByteKeyIsRefusedNotFatal` — a registration built in the test with
  `append(contentsOf:)` whose attested key is the single byte `0x04`
  (layout above, key replaced by `[0x04]`): throws. On a library before
  beta.4 this case kills the test process, which is the pin for
  GHSA-6hhq-f689-wcc5. Skip this case under OD1 option B and say why.
- `registrationOptionsShape` — encode the options for a user with two
  passkeys: `excludeCredentials` is exactly those two `{type, id}`
  objects; `authenticatorSelection.residentKey == "required"`;
  `pubKeyCredParams` algs are `[-7, -37, -257]`; `rp.id`, `rp.name ==
  "Prose"`, `user.name` the email; `user.id` differs between two calls;
  with no passkeys the key is present and `[]`.
- `authenticationOptionsShape` — the encoded JSON has no
  `allowCredentials` key and `rpId == "localhost"`.

**`PasskeyChallengeTests`** (Mongo, model database; requests made with
the test app so the signed cookie is real).
- `consumeReturnsTheChallengeOnce` — issue, consume → the bytes;
  consume again with the **same cookie** → `nil`; no document left.
- `concurrentConsumesGiveOneWinner` — two `async let` consumes of one
  document: exactly one non-nil.
- `expiresAfterFiveMinutes` — issued at `t`: consume at `t + 299 s`
  succeeds; a second document consumed at `t + 300 s` and one at
  `t + 301 s` are `nil`, and each expired document is deleted.
- `purposeAndUserMustMatch` — a registration challenge is not consumed
  as authentication, nor by another user id; the document is gone after
  the attempt.
- `issuingReplacesTheBrowsersPreviousChallenge` and
  `issuingSweepsExpiredOnes` (25 expired stored → 5 left after one
  issue).
- `noCookieNoChallenge` — and a cookie naming a missing or malformed id.

**`PasskeyModelTests`** (Mongo): index list, the three presence rules,
uniqueness (validation and a raw second insert), newest-first scope with
explicit `createdAt` values a second apart.

**`AdminPasskeysTests`** (Mongo; `AdminBrowser.signIn`).
- `indexRequiresSignIn` — redirect to the sign-in page.
- `indexListsOnlyMyPasskeysNewestFirst` — two users with passkeys; the
  other's name is absent; the empty sentence with none; the sidebar link.
- `registrationOptionsExcludeMineAndAskForAResidentKey` — POST with
  `jsonHeaders`: 200; `excludeCredentials` holds my ids and not the
  other user's; `residentKey` required; a `passkey_challenges` document
  with `purpose` registration, my user id, and `challenge` equal to the
  JSON's (`optionsChallengeIsTheStoredOne`, registration half).
- `registersARecordedCredential` — options, plant, POST `name=MacBook`
  and `credential=<registration.json's credential as a string>`: 303 to
  `/admin/passkeys` with the notice; one `Passkey` with that name, the
  fixture's id, a key that verifies `assertion.json` through the
  service, count 0, my user id; no challenge document left. A blank name
  stores "Passkey".
- `badCredentialStoresNothing` — arguments: the wrong-origin and
  wrong-RP registrations, `credential={`, no `credential` field: 303
  with the alert "Passkey could not be registered.", `Passkey.count ==
  0`. Positive control: `registersARecordedCredential`.
- `staleChallengeStoresNothing` — options, plant, set the document's
  `expiresAt` to the past: alert, nothing stored. And with **no**
  options call at all: the same.
- `registrationChallengeIsSingleUse` — register successfully, delete
  the stored passkey, POST the same body with the cookies from before
  the first POST: alert, nothing stored.
- `sameCredentialTwiceIsRefused` — a second user plants the same
  registration: alert, still one passkey.
- `deletesOnlyMyOwn` — a writer's `_method=delete` on the admin's
  passkey is 404 and the count is unchanged; an **admin** deleting a
  writer's is 404 too; my own is 303 with "Passkey removed." and gone.
- `writesNeedTheFormToken` — `registration_options`, `create` and
  `destroy` sent with `AdminBrowser.cookiesOnly` are 422 and change
  nothing.

**`PasskeySignInTests`** (Mongo). A helper stores the user and the
passkey that `registration.json` describes.
- `buttonOnlyWhenAPasskeyExists` — `GET /admin/session/new`: no
  `data-controller="passkey"` with none stored; present once one is;
  and the same on the 422 re-render of a wrong password.
- `optionsHaveNoAllowCredentials` — POST with `jsonHeaders`: 200, no
  `allowCredentials` key, `rpId` localhost, a stored authentication
  challenge with no user id equal to the JSON's challenge
  (`optionsChallengeIsTheStoredOne`, sign-in half), and a
  `passkey_challenge` cookie.
- `goodAssertionSignsIn` — options, plant, POST verify with
  `{"credential": …}`: 200 and exactly `{"redirect_url":"/admin"}`; one
  `Session` for the user; a `session_token` cookie; a **new**
  `form_token` cookie (the `startSession` contract; compare with the
  password test in `AuthTests`); `signCount == 1`, `lastUsedAt` set; the
  browser then gets `GET /admin` as 200. Then a second round with
  `assertion-count-2.json` moves the count to 2.
- `failuresStartNoSession` — arguments: unknown credential (no passkey
  stored), `assertion-wrong-signature`, `assertion-wrong-origin`,
  `assertion-wrong-rp`, and `assertion.json` against a stored count of
  9 (backwards) and of 1 (equal): each 422 with exactly
  `{"error":"Passkey sign-in failed."}`, `Session.count == 0`, no
  `session_token` cookie set, the stored count unchanged, and the
  challenge document gone.
- `replayIsRefused` — sign in with `assertion.json`; keep a copy of the
  browser **from before** the verify (its cookies still name the
  challenge); set the stored count back to 0, so only the consumed
  challenge can refuse; POST the same body with the old cookies: 422,
  still one session. Also assert no challenge document exists after the
  first verify. (Without the reset the sign-count rule would refuse the
  replay and a missing delete would go unnoticed.)
- `staleChallengeIsRefused` — plant, set `expiresAt` to the past: 422,
  no session. And verify with no options call first: 422.
- `registrationChallengeCannotSignIn` — a signed-in browser's
  registration challenge, planted with the assertion's value, then
  verify: 422.
- `malformedBodyIs422` — `{}`, `{"credential":{"id":"x","type":"public-key","response":{}}}`
  (Prose's own test case) and a non-JSON content type: not 200, no
  session; pin the status each gives.
- `optionsAndVerifyNeedTheFormTokenHeader` — with a planted good
  assertion, verify sent with cookies and `Accept` but no
  `X-CSRF-Token`: 422 (the framework's page), no session, **the
  challenge document still there**; the same request with the header
  then answers 200 (so the token was the only thing missing). `options`
  without the header: 422 and no document stored.

### Existing tests that change, and why none is a regression

- `AdminPostsTests.onlyThePostsRoutesWrite`: five write routes are new
  (`POST /admin/passkey_authentication/options`, `POST
  /admin/passkey_authentication/verify`, `POST /admin/passkeys`, `DELETE
  /admin/passkeys/:id`, `POST /admin/passkeys/registration_options`);
  the list is an exact pin of the route table.
- The sidebar pins in `AdminLayoutTests` and `AdminPostsViewTests`: one
  new link.
- `AuthFormTests` and `AdminLayoutTests.swift:428`: `AdminSessionsNew`
  gains `showPasskey`; pass `false` and the existing whole-string pins
  must hold unchanged (the block renders nothing).
- `SeedsTests` two lines and `bin/demo-m1`'s `EXPECTED`: the seeded line
  names every model; two models are new and seed nothing.
- `ProductionSettingsTests.required`: two variables are newly required.

### Not automated

Acceptance criterion 10 (a platform passkey in Safari or Chrome): OD5.
The interleaving arm of step 8.5.

## Non-Goals

- **No cumulus source change.** No public TTL index, no query-wide
  delete, no challenge-store helper in the framework, no
  `bin/linux-check` edit in this issue. If something is missing, stop
  and report it; do not add `package`/`@testable` access or a
  MongoKitten call in the app to get around it.
- Passkeys for subscribers or readers; passwordless account creation;
  conditional UI (autofill); attestation trust (only `none` is
  accepted, as the library allows); rate limiting (Prose has none).
- Renaming a passkey, showing the authenticator model (AAGUID), backup
  state, or transports. Prose has none of them.
- Requiring user verification. Prose does not; the library default
  (`requireUserVerification: false`) stays.
- A stable per-user handle. Prose sends a fresh random `user.id` each
  time; so does the port.
- Rewriting `passkey_controller.js` or `lib/request.js`.
- Moving cumulus's Linux probe or its generated Dockerfile template
  (`Sources/cumulus/AppTemplate`) to a newer Swift, closing or editing
  cumulus #194, or bumping prose-swift's tools-version line. Only
  prose-swift's own Dockerfile and workflow change.
- Seeding passkeys (a seeded credential has no authenticator).
- Reordering or reformatting `configure.swift`, `routes.swift`,
  `SeedsTests.swift` or `bin/demo-m1` beyond the lines named: other
  ports edit them concurrently.
- An ADR in cumulus, unless OD3 asks for one.

## Risks

- **A beta library on the sign-in path**, with one high-severity
  advisory already in its history and a release-candidate CBOR parser
  under it. Mitigations: exact pin plus committed `Package.resolved`;
  the library is called from one file; every refusal is tested with a
  recorded ceremony from an independent implementation; the password
  form stays. A bump is a deliberate PR that reruns the suites.
- **The toolchain move.** Production would compile cumulus and the app
  with Swift 6.4 while cumulus's Linux probe and its app template stay
  on 6.2, and prose-swift's Dockerfile stops matching the template it
  was generated from. Dropping the #194 flag rests on one successful
  release build; the binary it made was not run. Whole-module
  optimisation is on again, so `bin/demo-m1` on the new image is the
  proof that the server still behaves. `bin/linux-check --app` stops
  working for prose-swift until it takes an image option.
- **Origin is compared as an exact string.** A deployed `WEBAUTHN_ORIGIN`
  with a trailing slash, a different port or `http` would fail every
  ceremony; the boot check refuses the first and third, and the README
  says the value must be exactly what the browser's address bar origin
  is.
- **`excludeCredentials` is hand-added** and only a real browser shows
  whether it works (OD5).
- **Fixtures are tied to `localhost` / `http://localhost:8080`**;
  `configureTestServices` pins those. Changing the testing defaults
  means regenerating the fixtures.
- **Planting the challenge** means request tests do not verify a
  ceremony over the endpoint's own random bytes; the two
  `optionsChallengeIsTheStoredOne` assertions and the manual check close
  that.
- **Credential id encoding.** Storing the library's returned
  `Credential.id` (padded standard base64) instead of the base64url id
  would make every sign-in an "unknown credential";
  `recordedRegistrationVerifies` and `goodAssertionSignsIn` pin it.
- **Authenticators that always report a count of 0** (platform
  passkeys) never trip the counter rule; that is the WebAuthn rule and
  Prose's behaviour.
- **Shared files.** `configure.swift`, `routes.swift`, `SeedsTests.swift`
  and `bin/demo-m1` are edited by other ports (#466 landed the same
  day); expect a merge and re-derive the seeded line from the model list
  order after it.
- **Linux `URLComponents`.** The boot check parses an origin; strict and
  lenient parsing differ between platforms. The image build does not run
  tests, so keep the parser to scheme, host and port and compare the
  rebuilt string with the input.
- **Unauthenticated writes.** `options` stores a document per request;
  the sweep bounds it and there is no rate limit, as in Prose.
- **`Closes #465` is on the cumulus PR**, the port in another
  repository: merge order matters.

## Complexity Assessment

**high** — `complexity:high` fits. The code is a few hundred lines, but
it is authentication built on a beta library with an open owner decision
about the toolchain, a single-use store whose ordering is the security
property, a production boot check, recorded cryptographic fixtures with
eight negative paths, and edits to four files other ports are changing.

## Review fixes (2026-12-18, owner-approved)

The review on nwwatson/prose-swift#75 found no Blocking defect in the
code. The owner chose to fix Should-fix 3 and 4 and to keep Should-fix 5
as Prose parity. Each fix is built on the same branch, as a new commit.

- **R1 (review 3): the boot check refuses values that can never pass a
  ceremony.** In `WebAuthnSettings`, these are refused with a message
  naming the variable:
  - an RP id or origin host that is not all lower-case;
  - an RP id or origin host that ends in a dot;
  - an explicit default port (`:443` with https, `:80` with http).

  Refused in every environment, not only production, so a bad value in
  development fails just as loudly. The values are rejected, never
  normalised: the stored string has to be exactly what the browser
  reports. The `WebAuthnSettingsTests` row that accepts
  `https://EXAMPLE.com` becomes a refusal, and refusal rows are added
  for each case above. The doc comment stays true.
- **R2 (review 4): pin the sign-count race guard.** The conditional
  update is extracted into `Passkey.claim(from:to:usedAt:on:) async
  throws -> Bool`, with the same `where(\.credentialID == …, \.signCount
  == from)` and `updateAll`. The controller calls it, and the behaviour
  is unchanged. A Mongo-gated test (`.testDatabases`) shows:
  - a claim from the stored count returns true and writes the new
    count and `lastUsedAt`;
  - a claim from a stale count returns false and writes nothing;
  - two claims from the same count: exactly one succeeds.

  Also add tests for:
  - the "passkey's user is gone" arm of verify (422, no session);
  - the unique-index race arm of create, if a seam already makes it
    reachable without new production code.

  If not, leave a comment saying why it is untested. The rethrow that
  keeps a Mongo failure a 500 stays documented by its comment; it is not
  tested.
- **R3 (review 5): user verification stays "preferred", as in Prose.**
  This is an owner decision. Record it in the README's passkeys
  "same as Prose" list, with the consequence: a security key with no
  PIN signs a staff user in on possession alone. No code change.
- **Nits:** fix the one log comment that overclaims. Leave the others
  as they are.
