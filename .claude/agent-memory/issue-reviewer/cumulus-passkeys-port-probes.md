---
name: cumulus-passkeys-port-probes
description: Review notes for #465 (prose-swift PR #75 + cumulus #597, WebAuthn passkeys on swift-webauthn 1.0.0-beta.4) — one process Blocking (manual browser check unrecorded), code sound; the read-only checklist for a WebAuthn port and the library facts worth not re-deriving
metadata:
  type: project
---

#465 (2026-12-18): no code Blocking, one process Blocking (AC "manual
check in the PR" unticked), four Should fix. Read-only, about 15 tool
calls; the orchestrator had run both gates.

**Why:** more auth work follows (subscriber passkeys are out of scope now,
password change, a library bump off the beta), and the same shape of
"fixtures from a fake client, no real browser" will recur.

**How to apply:**

- **Read the library in `.build/checkouts/swift-webauthn`, not memory.**
  Facts at beta.4: `finishRegistration` never compares `id`/`rawId` with
  `attestedCredentialData.credentialID` and hands the callback
  `id.asString()` (base64url); `Credential.id` is padded standard base64;
  `finishAuthentication` ignores `rawId`; the count rule is "must rise
  unless both are zero"; `requireUserVerification` defaults to false;
  origin is an exact string compare; `AuthenticatorSelection` also encodes
  `requireResidentKey`.
- **The unbound credential id is not a hole** with attestation `none` (the
  client authors authData anyway) plus a unique index. Say why instead of
  flagging it.
- **Fake-client fixtures make the manual browser check load-bearing.** List
  what only a browser proves (real `userHandle`, options accepted by
  `navigator.credentials`, exact origin string, discoverability) when
  grading that AC. Same family as [[cumulus-sse-broadcast-probes]] and
  [[cumulus-site-settings-port-probes]].
- **Boot checks that "refuse what cannot work": try case and default
  ports.** `https://EXAMPLE.com`, `:443`, an upper-case or dot-terminated
  RP id all booted, and a test pinned the upper-case row as accepted.
  Fail-closed, so Should fix.
- **Conditional-update race guards are usually unpinned.** Ask what test
  fails when the extra `where` clause is deleted; suggest extracting the
  claim into a Bool-returning model method.
- **A Dockerfile toolchain or flag change with `bin/demo-m1` not yet run**
  is a Should fix of its own: the Linux gate is a debug test build, so
  nothing has booted the release binary.
- **The issue text can be wrong about upstream.** It said the library moved
  to swift-server; `gh api repos/swift-server/swift-webauthn -q .full_name`
  answers `brokenhandsio/swift-webauthn`. Check before nitting a URL.
- `passkey_controller.js` was byte-identical to prose-rails (`diff`), which
  satisfies "only URL and token-header changes".

Related: [[cumulus-auth-port-probes]], [[cumulus-admin-profile-port-probes]],
[[cumulus-form-token-probes]], [[cumulus-fresh-db-default-probes]].
