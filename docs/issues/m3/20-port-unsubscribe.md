---
title: "Port: unsubscribe — signed link, confirmation page, one-click List-Unsubscribe POST"
labels: [complexity:high, area:port, kind:feature]
depends_on: [13-core-message-verifier, 14-core-public-form-token-and-session-resume, 19-port-subscriber-signup-and-magic-link-session]
---
## Milestone & why now
M3, PRD §5: "unsubscribe". Every list mail the port sends (drafts 22,
24, 25) must carry a working unsubscribe link and the `List-Unsubscribe`
/ `List-Unsubscribe-Post` headers, or the demo mail is not fit to send
to a real inbox. Work happens in `../prose-swift` via `/port`.

Rails sources: `unsubscribes_controller.rb`, `views/unsubscribes/*`,
`mailers/application_mailer.rb` (`generate_unsubscribe_url`,
`set_list_unsubscribe_headers`), `Subscriber#unsubscribe!`,
`#resubscribe!`.

## App-developer API
```swift
// routes — no form token: mail providers POST with no cookie
Group(formToken: .skip) { Resource(UnsubscribesController.self, only: [.show, .create]) }

// a mailer helper every list mail uses
extension Mail {
  func listUnsubscribe(_ subscriber: Subscriber, urls: AppURLs, secrets: Secrets) -> Mail { … }
}
```

## Rails analogue / deliberate divergence
As the Rails files above. Decisions:
1. Prose redirects home with an alert on an invalid signature but lets
   `Subscriber.find` raise (a 404) for a valid token naming a deleted
   subscriber. The port answers both with the invalid-link redirect.
2. No webhook dispatch on unsubscribe.
3. The confirmation page's form must work with no form token, since the
   visitor arrives from a mail client with no cookies.

## Acceptance Criteria
- [ ] `GET /unsubscribe?token=` with a valid token renders the
      confirmation page and changes nothing (mail scanners prefetch
      links); test `getDoesNotUnsubscribe`.
- [ ] `POST /unsubscribe?token=` with no cookie and no form token sets
      `unsubscribedAt` and renders the done page; test
      `oneClickPostUnsubscribes`.
- [ ] A second POST with the same token is harmless and leaves the
      original `unsubscribedAt`.
- [ ] An expired (30 days, injected clock), altered, empty or
      wrong-purpose token (an email-preferences token) redirects home
      with the invalid-link alert on both GET and POST and changes
      nothing; one test each.
- [ ] A valid token for a deleted subscriber gets the same redirect.
- [ ] An unsubscribed subscriber is excluded from `Subscriber.confirmed`
      and their subscriber cookie stops resuming a session.
- [ ] Subscribing again with the same address follows Prose: test names
      what `subscribe_or_sign_in!` plus the magic link does to
      `unsubscribedAt` and pins it.
- [ ] The mailer helper adds `List-Unsubscribe: <absolute url>` and
      `List-Unsubscribe-Post: List-Unsubscribe=One-Click`, and the URL
      in the header verifies for that subscriber; test
      `listUnsubscribeHeaderVerifies`.
- [ ] `cumulus routes` shows the unsubscribe routes as form-token
      opt-outs.

## Tests
prose-swift `AppTests` through `TestBrowser` with cookies cleared, real
MongoDB, injected clock.

## Out of scope
- Per-list unsubscribe and email frequency (draft 24).
- The comment-notification unsubscribe (M4).
- SendGrid's own unsubscribe groups and suppression sync.
