---
title: "Mail: file and log delivery for development, and a recording delivery for tests"
labels: [complexity:medium, area:mail, kind:feature]
depends_on: [02-design-mail, 09-mail-mailers-and-rendering]
---
## Milestone & why now
M3. Porting the magic-link flow needs a developer to read the link out
of a mail without a SendGrid account, and tests need to assert on what
was sent. Prose: `delivery_method = :test` in test,
`ActionMailer::Base.deliveries`; development mail goes to the log.

## App-developer API
As ADR 0042 (the mail ADR) settles it — ADR 0042 supersedes the sketch below. Its sketch:
```swift
app.cumulus.mail.delivery = .file(directory: "tmp/mail")   // development default
app.cumulus.mail.delivery = .log

// tests (CumulusTesting)
let outbox = app.cumulus.mail.recording()
try await browser.post("/subscriptions", form: ["email": "a@example.com"])
let mail = try #require(outbox.last(to: "a@example.com"))
try await browser.get(#require(mail.firstLink(containing: "/subscriber_session")))
```

## Rails analogue / deliberate divergence
`delivery_method :test | :file | :logger`,
`ActionMailer::Base.deliveries`, `assert_emails`. Divergence: the
recorder is a value the test holds, not a global array.

## Acceptance Criteria
- [ ] `.file` writes one file per message under the directory, holding
      from, to, subject, headers, the text part and the HTML part, and
      creates the directory if absent; test `fileDeliveryWritesMessage`.
- [ ] Two messages delivered in the same millisecond get two files.
- [ ] `.log` logs recipient, subject and the text part at info level and
      never the HTML part; test with a captured logger.
- [ ] A file delivery whose directory cannot be written throws the ADR's
      typed delivery error naming the path.
- [ ] The recording delivery returns messages in delivery order and is
      safe to append from concurrent tasks (Swift 6 strict concurrency,
      no `@unchecked Sendable` without its proof comment).
- [ ] `firstLink(containing:)` (or the ADR's name) finds an absolute URL
      in the HTML or text part and returns its path and query so
      `TestBrowser` can follow it; a mail with no such link returns nil;
      tests for both.
- [ ] `cumulus new`'s `configure.swift` selects file delivery in
      development and the recorder is reachable from generated tests;
      `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
      passes.
- [ ] `tmp/mail` is in the generated `.gitignore`.

## Tests
Unit tests in `CumulusMailTests`; one CumulusFixtures round trip through
`TestBrowser`; generator-builds-output.

## Out of scope
- A browser inbox for development mail (letter_opener). The file is
  enough until it is not.
- SendGrid (draft 11).
