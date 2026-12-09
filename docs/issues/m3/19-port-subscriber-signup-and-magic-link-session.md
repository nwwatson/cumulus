---
title: "Port: subscribers — signup, confirmation and magic-link mail, subscriber session on public pages"
labels: [complexity:high, area:port, kind:feature]
depends_on: [03-design-public-sessions-and-signed-tokens, 10-mail-file-log-and-test-delivery, 12-mail-deliver-later, 14-core-public-form-token-and-session-resume]
---
## Milestone & why now
M3, PRD §5: "subscriber signup/magic-link sessions". Nobody can receive
a newsletter until someone can subscribe and confirm. Work happens in
`../prose-swift` via `/port`; this is the first mailer and the first
enqueue in the port, so it is hand-written (draft 15's generators come
after).

Rails sources: `models/subscriber.rb`, `subscriber/authenticatable.rb`,
`concerns/identity_backed.rb`, `subscriptions_controller.rb`,
`subscriber_sessions_controller.rb`,
`concerns/subscriber_authentication.rb`,
`concerns/identity_authentication.rb`, `mailers/subscriber_mailer.rb`,
`views/subscriber_mailer/*`, `views/layouts/mailer.*`,
`views/mailer/_cta_button`, `_footer`, `views/subscriptions/_form.html.erb`.

## App-developer API
```swift
// POST /subscriptions
func create(_ req: Request) async throws -> some AsyncResponseEncodable {
  let form = try req.form(Subscription.Draft.self)
  try await Subscriber.subscribeOrSignIn(email: form.email, sourcePostID: form.sourcePostID, on: req.db, queue: req.queue)
  return req.redirect(to: "/", flash: .notice("Check your email"))
}

// GET /subscriber_session?token=…
guard var subscriber = try await Subscriber.where(\.authToken == token).first(on: req.db),
      try await subscriber.consumeAuthToken(token, on: req.db) else { …link expired… }
req.signedCookies.set("subscriber_id", subscriber.id.hexString, expires: .distantFuture)
```

## Rails analogue / deliberate divergence
As the Rails files above. Decisions for the port:
1. **HTML branch only.** `SubscriptionsController#create` also answers
   `turbo_stream`; Turbo stream builders are M4. The port redirects with
   flash.
2. **No webhook dispatch.** `WebhookDispatcher.deliver("subscriber.created")`
   is left out (see the ledger: webhooks are proposed for M5).
3. **Default mailing lists** (`after_create :subscribe_to_default_lists`)
   are draft 24.
4. **Email normalisation and case-insensitive uniqueness**
   (`normalizes :email`, `uniqueness: { case_sensitive: false }`):
   stored lower-cased and stripped, with a unique index.
5. **Identity.** A subscriber builds an `Identity` named from the email's
   local part, as `g auth`'s User does (ADR 0026's ordering note on
   orphaned identities applies).
6. **Token storage and the cookie** follow the ADR from draft 03, where
   it diverges from Prose's clear-text `auth_token` and permanent cookie.

## Acceptance Criteria
- [ ] Posting a new address creates one unconfirmed subscriber with an
      identity, and one confirmation mail is recorded to that address
      with an absolute `/subscriber_session?token=` link; test
      `newAddressGetsConfirmationMail`.
- [ ] Posting a known address creates nothing and records one
      magic-link mail; the response is identical to the new-address
      response (no enumeration); test `knownAddressGetsMagicLink`.
- [ ] `  Ada@Example.COM ` and `ada@example.com` are one subscriber.
- [ ] An invalid or blank address creates nothing, sends nothing and
      redirects with the alert flash; test `invalidEmailIsRefused`.
- [ ] Following the link from the recorded mail confirms the subscriber,
      clears the token, sets the subscriber cookie and redirects home
      with the signed-in notice; test `magicLinkSignsIn` via
      `TestBrowser`.
- [ ] The link fails with the link-expired alert and sets no cookie
      when: used a second time, older than 15 minutes (injected clock),
      or altered; one test each.
- [ ] A request for a second link invalidates the first.
- [ ] Public pages show the signed-in state for a confirmed subscriber;
      a cookie naming a deleted or unsubscribed subscriber is dropped
      and the page renders signed out; test `staleCookieIsDropped`.
- [ ] `DELETE /subscriber_session` clears the cookie.
- [ ] An admin signed in at the same time keeps their session;
      `Current.identity` prefers the user's identity, then the
      subscriber's (`identity_authentication.rb`).
- [ ] Both mail parts match Prose's content for the same data (subject,
      link, footer); a render test pins the text part.
- [ ] The subscribe form renders on every public page where Prose shows
      it, with the form-token behaviour the ADR chose.
- [ ] The seeds gain a confirmed, an unconfirmed and an unsubscribed
      subscriber.
- [ ] Every framework gap met is filed here as `kind:gap` and added to
      the M3 ledger before work continues.

## Tests
prose-swift `AppTests` through `TestBrowser` and the recording mail
delivery, against real MongoDB.

## Out of scope
- Turbo-stream responses (M4). Webhooks. Handles and handle
  availability, the reading list, memberships and payment gating.
- `source_post` analytics beyond storing the id.
