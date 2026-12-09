---
title: "Design: subscriber sessions on public pages, signed expiring tokens, form tokens on public forms"
labels: [complexity:high, area:core, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M3. ADR 0029 fenced three things to this milestone: "Resuming the session
on public pages", "Magic-link sessions", and "M3's public forms must
decide where their token starts". The subscribe form is on public pages;
the unsubscribe and email-preferences links arrive by mail and carry a
signed token.

What Prose does (`prose-rails/app/controllers/subscriber_sessions_controller.rb`,
`concerns/subscriber_authentication.rb`, `concerns/identity_authentication.rb`,
`models/subscriber/authenticatable.rb`, `unsubscribes_controller.rb`,
`models/subscriber/email_preferences.rb`, `mailers/application_mailer.rb`):
- **Magic link:** `auth_token` is 32 random bytes stored in the clear on
  the subscriber, valid 15 minutes, consumed on use; consuming confirms
  the subscriber.
- **Subscriber session:** a permanent signed `subscriber_id` cookie
  (httponly, lax). It is not a `Session` row. Every public request
  resumes it and drops the cookie if the subscriber is gone or
  unconfirmed.
- **Identity:** `current_identity` is the admin user's identity or the
  subscriber's.
- **Signed tokens:** `message_verifier("unsubscribe")` over the
  subscriber id, 30 days; `message_verifier("email_preferences")`, 30
  days. Purpose-scoped, expiring, not stored.
- **One-click unsubscribe:** mail providers POST to the
  `List-Unsubscribe` URL with no cookie and no form token.

What Cumulus has: `SignedCookies` (set/delete/read, HMAC under
`SECRET_KEY_BASE`), `SecureToken.urlSafe(bytes:)`, the `form_token`
cookie started by a filter on admin pages, `Group(formToken: .skip)`.
Sign and verify are internal to `SignedCookies`.

## App-developer API
```swift
// a signed, expiring, purpose-scoped token that is never stored
let token = req.secrets.verifier("unsubscribe").sign(subscriber.id, expiresIn: .days(30))
guard let id = req.secrets.verifier("unsubscribe").verify(token, as: ObjectID.self) else { … }

// resuming on public pages — app code, as ADR 0029 makes identity app code
struct ResumeSubscriberSession: BeforeFilter { … Current.subscriber = … }

// routes
Group(before: ResumeSubscriberSession(), StartFormToken()) { … public routes … }
Group(formToken: .skip) { Resource(UnsubscribesController.self, only: [.show, .create]) }
```

Questions the ADR must answer, each with its rejected alternative:
1. **The verifier.** Public API for signing a Codable value with a
   purpose and an expiry (Rails `MessageVerifier`). Key derivation per
   purpose from `SECRET_KEY_BASE`, the wire format, constant-time
   comparison, and what `verify` returns for expired, tampered and
   wrong-purpose tokens (one `nil`, or a typed reason?).
2. **Magic-link tokens.** Prose stores the token in the clear. Keep
   that, store a digest, or use the verifier with no stored token (then
   single use needs a stored nonce anyway)? Name the threat each choice
   leaves.
3. **Where the public form token starts.** ADR 0029 rejected a token on
   every page because it sets a cookie for every visitor and hurts page
   caching. The subscribe form is in the layout of every public page.
   Options: start it on every public page after all; fetch it lazily;
   exempt the subscribe POST and defend it another way (it only ever
   sends a mail to the address typed). Decide, and say what M4's cache
   will see.
4. **One-click unsubscribe.** `Group(formToken: .skip)` plus the signed
   token as the only credential: confirm that is the answer and that the
   GET shows a confirmation page and only the POST unsubscribes.
5. **Resuming a subscriber session.** A filter on every public route
   that reads one signed cookie and does one query. Is anything needed
   from the framework beyond what #209 shipped? Does `g auth`'s generated
   `Current` extend cleanly to a second identity kind (ADR 0035)?
6. **Cookie lifetime and sign-out.** Prose's cookie is permanent and is
   not revocable server-side. Keep, or give it a `Session`-like row?
7. **Enumeration and abuse.** The subscribe endpoint answers the same
   for a new and a known address (Prose does). Rate limiting does not
   exist in Prose or Cumulus; say whether M3 adds any.

## Rails analogue / deliberate divergence
`ActiveSupport::MessageVerifier` (`generate(expires_in:)`, `verified`),
`cookies.signed.permanent`, `protect_from_forgery` (Rails starts a
session for any page that renders `csrf_meta_tags`). Expected
divergence: the verified payload is decoded into a named Swift type, not
whatever was marshalled.

## Acceptance Criteria
- [ ] ADR `docs/adr/00NN-public-sessions-and-signed-tokens.md` is
      accepted and answers the seven questions, each with a rejected
      alternative.
- [ ] The ADR has a threat table in ADR 0029's form covering: token
      replay, token theft from a forwarded mail, forged unsubscribe,
      cross-site subscribe POST, session cookie theft.
- [ ] The ADR says which parts are framework (draft 13, draft 14) and
      which are app code in the port (draft 19, draft 20).
- [ ] ADR 0029's "fenced to M3" rows are updated to point at this ADR.
- [ ] `needs-adr` is not on drafts 13 and 14; the ADR number is written
      into each.

## Tests
None. Design issue; drafts 13, 14, 19 and 20 carry the tests.

## Out of scope
- Passkeys (M5). Password reset (ADR 0029: Prose has none).
- Subscriber handles, the reading list, memberships and payment gating.
- Encrypted (not just signed) cookies or tokens.
