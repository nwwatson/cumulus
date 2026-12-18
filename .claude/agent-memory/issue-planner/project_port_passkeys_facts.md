---
name: port-passkeys-facts
description: Facts found planning #465 (passkeys port) that any later auth, third-party-dependency or toolchain plan reuses — check a named library's security advisories, swift-webauthn API traps, webauthn-ruby FakeClient as a local oracle, what the newer Swift images do with the Dockerfile's flags, how a port carries a missing query-wide delete
metadata:
  type: project
---

Found 2026-12-17 planning #465 (cumulus bfdce6d, prose-swift 85ae266). Re-check before citing.

- **Read a named dependency's security advisories, not only its tags.**
  `gh api repos/<owner>/<repo>/security-advisories` showed GHSA-6hhq-f689-wcc5 (high, a remote
  process crash) against every swift-webauthn before 1.0.0-beta.4. The issue's "pin beta.2 to stay
  on Swift 6.2" option was written two days earlier without it. Reproduce the advisory in a scratch
  package before putting it in front of the owner.
  **Why:** the issue's library facts were checked with `gh repo view` and tags only.
  **How to apply:** any issue that proposes pinning an older version of anything.
- **`gh api repos/<old-owner>/<repo>` follows renames silently**; read `.full_name`. swift-webauthn
  lives at `brokenhandsio/swift-webauthn` (the issue had the move backwards).
- **swift-webauthn (beta.2 and beta.4, probed on macOS 6.4.4 and Linux):** no `excludeCredentials`
  on creation options (add the key in an app `Encodable` that calls `options.encode(to:)` then
  opens its own keyed container; JSONEncoder merges them); origin is compared as an exact string;
  errors are three unrelated types (`WebAuthnError`, an internal client-data enum whose
  `"\(error)"` is `originDoesNotMatch`/`challengeDoesNotMatch`, `DecodingError`), and
  `"\(WebAuthnError)"` differs between betas; `finishRegistration` returns `Credential.id` in
  padded standard base64 while every other id is base64url; the sign-count rule equals
  webauthn-ruby's. beta.3+ need tools 6.3; beta.2 resolves `valpackett/SwiftCBOR` 0.7.1, beta.4
  `brokenhandsio/swift-cbor` `1.0.0-rc-3`.
- **webauthn-ruby 3.4.3 is installed locally** (`~/.local/share/mise/installs/ruby/3.4.13`, run
  with `LC_ALL=en_US.UTF-8`) and ships `WebAuthn::FakeClient` / `FakeAuthenticator`: an
  independent software authenticator. Shared `authenticator:` across clients gives a
  wrong-origin assertion with a valid signature; copying `@credentials["localhost"]` to another
  RP id gives a wrong-RP one. swift-webauthn verified its output.
- **Newer Swift images:** `swift:6.3-noble` (6.3.3) and `swift:6.4-noble` (6.4.4) exist. On
  6.4-noble `swift build -c release -Xswiftc -no-whole-module-optimization` (the Dockerfile's #194
  workaround) fails with "unable to open dependencies file (…-primary.d)"; without the flag a small
  package builds, and so does the whole prose-swift app in release, whole-module (503 s, no #194
  hang; binary not run). 6.3-noble accepts the flag. prose-swift debug-builds on 6.4-noble (97 s).
  Probe trap: `swift build | grep … | head -N` kills the build with SIGPIPE (status 141) once N
  lines match; the macro plugin's harmless "Corrupted JSON" lines match `error`.
  cumulus `bin/linux-check` hard-codes `swift:6.2-noble` (line 56), so an app that needs tools 6.3
  cannot use `--app`.
- **Swift 6.2 cannot type-check a long `[UInt8]` `+` chain** ("unable to type-check this
  expression in reasonable time") that 6.4 accepts: build byte arrays with `append(contentsOf:)`
  in anything that must compile in the container.
- **`Index.expiring` (TTL) is `package`** (ADR 0070 decision 6) and #506 (query-wide delete) is
  open. Ports carry a per-document delete loop marked `TODO(#506)`; that precedent makes "expired
  rows nobody consumed" a non-blocking gap, offered to the owner as a choice.
- **A single-use server-side record needs no new API:** load by id, then gate on
  `delete(on:) -> Bool` (ADR 0067); check the loaded copy's fields after the delete.
- **Recorded crypto fixtures vs a random server challenge:** call the real endpoint, then
  overwrite the stored challenge with the fixture's; a replay test must reset whatever second
  check (a counter) would also refuse, or a missing consume goes unnoticed.
- Adding a required production variable to prose-swift moves `ProductionSettingsTests.required`
  and `compose.yaml` (a literal is allowed, as `APP_URL` is); adding a model moves the two seeded
  lines in `SeedsTests` and `bin/demo-m1`'s `EXPECTED`.

Related: [[cumulus-port-repo-facts]], [[port-rest-api-facts]], [[cumulus-webhook-and-crypto-facts]],
[[cumulus-swift62-existential-hang]].
