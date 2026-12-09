---
title: "Core: signed, expiring, purpose-scoped tokens (message verifier)"
labels: [complexity:high, area:core, kind:feature]
depends_on: [03-design-public-sessions-and-signed-tokens]
---
## Milestone & why now
M3. Prose's unsubscribe link and email-preferences link carry
`message_verifier("unsubscribe")` / `("email_preferences")` tokens over
the subscriber id, valid 30 days, stored nowhere
(`mailers/application_mailer.rb`, `models/subscriber/email_preferences.rb`,
`unsubscribes_controller.rb`). M4's comment-notification unsubscribe
uses the same thing. Cumulus signs cookies
(`Security/SignedCookies.swift`) but its sign and verify are internal
and have no expiry or purpose.

## App-developer API
As the ADR from draft 03 settles it. Its sketch:
```swift
let verifier = req.secrets.verifier("unsubscribe")
let token = try verifier.sign(subscriber.id, expiresIn: .days(30))
guard let id = verifier.verify(token, as: ObjectID.self) else { … invalid link … }
```
A verifier must also be reachable with no request, for mailers running
in a worker.

## Rails analogue / deliberate divergence
`Rails.application.message_verifier(name)`, `generate(value, expires_in:)`,
`verified(token)`. Divergence: the payload decodes into a named Codable
type; there is no Marshal and no `purpose:` separate from the verifier's
name.

## Acceptance Criteria
- [ ] A token round-trips its payload; test `tokenRoundTrips` for
      `ObjectID` and `String`.
- [ ] A token is URL-safe with no escaping needed in a query string.
- [ ] `verify` rejects, without throwing: a token past its expiry
      (injected clock), a token with one byte changed in the payload, in
      the signature and in the expiry, a truncated token, an empty
      string, and a token signed by a verifier with a different purpose
      name; one test per case.
- [ ] A token signed under a different `SECRET_KEY_BASE` is rejected.
- [ ] Signature comparison is constant-time (uses the crypto library's
      authentication-code verification, not `==` on strings); the test
      or a code comment points at the call.
- [ ] A payload of the wrong type for `as:` is rejected, not a crash.
- [ ] The expiry is inside the signed bytes: moving it later invalidates
      the signature.
- [ ] A signed cookie value is not accepted as a verifier token and the
      reverse (distinct key derivation or framing), test
      `cookieSignatureIsNotAToken`.
- [ ] With secrets unconfigured, asking for a verifier fails with the
      existing `SecretsError`, naming `SECRET_KEY_BASE`.
- [ ] The `///` docs name the Rails analogue and state that tokens are
      signed, not encrypted: the payload is readable by its holder.

## Tests
Unit tests in `CumulusCoreTests`, with an injected clock.

## Out of scope
- Encryption. Key rotation (Rails' `rotate`). Revocation lists.
- The magic-link token itself, if the ADR keeps it a stored random
  value as Prose does (draft 19).
