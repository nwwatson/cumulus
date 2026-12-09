---
title: "Mail: SendGrid HTTP delivery"
labels: [complexity:high, area:mail, kind:feature]
depends_on: [02-design-mail, 09-mail-mailers-and-rendering]
---
## Milestone & why now
M3. "Reaches a real inbox." PRD §4.5 locks SendGrid's HTTP API as the
production delivery. Prose's `email_service/sendgrid.rb` posts to
`/v3/mail/send` with a from, one personalization, text and HTML content,
`custom_args` (`newsletter_id`, `subscriber_id`), open and click
tracking, and the two `List-Unsubscribe` headers; it logs and carries on
when the response is not 2xx.

No Swift SendGrid package is adopted: the call is one JSON POST over
Vapor's HTTP client, which is already in the graph. That is the plan,
not a missing dependency.

## App-developer API
As ADR 0042 (the mail ADR) settles it — ADR 0042 supersedes the sketch below. Its sketch:
```swift
app.cumulus.mail.delivery = .sendGrid(apiKey: try Environment.require("SENDGRID_API_KEY"))
```

## Rails analogue / deliberate divergence
`sendgrid-ruby` behind `EmailService::Sendgrid`; Action Mailer's
delivery-method plug point. Divergence from Prose: a non-2xx response is
a thrown, typed error so the queue's retry applies, where Prose logs and
counts the mail as sent.

## Acceptance Criteria
- [ ] A delivered message produces one POST to
      `https://api.sendgrid.com/v3/mail/send` with a bearer token and a
      JSON body matching SendGrid's v3 schema: `from`,
      `personalizations[0].to`, `subject`, `content` with `text/plain`
      before `text/html`; test `sendGridBodyMatchesSchema` against a
      local stub server.
- [ ] Message headers are sent in the `headers` object, except those
      SendGrid reserves (the ADR lists them), which are refused with a
      typed error before any request.
- [ ] Per-message metadata is sent as `custom_args` with string values.
- [ ] A message with no text part is sent with HTML only and no empty
      `text/plain` entry.
- [ ] 202 succeeds. 429 and 5xx throw an error the queue treats as
      retryable; 400, 401 and 403 throw one it does not retry, carrying
      SendGrid's error messages; tests for each class.
- [ ] A connection failure or timeout throws the retryable error; the
      request timeout is set and tested.
- [ ] The API key never appears in an error description or a log line;
      test `apiKeyIsRedacted`.
- [ ] The base URL can be overridden for tests only (package-scoped, not
      public API).
- [ ] A `cumulus new` app in production with `.sendGrid` selected and no
      key fails at boot naming `SENDGRID_API_KEY`.
- [ ] One opt-in live test (`CUMULUS_SENDGRID_LIVE=1`, a key and a
      recipient from the environment) sends a real message in SendGrid's
      sandbox mode and is skipped otherwise.

## Tests
Integration against a stub HTTP server started in-process (the real
client, a fake SendGrid). The live test is opt-in and never runs in
`bin/check`.

## Out of scope
- SMTP (named as a gap in the mail ADR).
- The event webhook, open/click tracking settings and analytics (M5).
- Batch sends with many personalizations: Prose sends one message per
  recipient.
- Storing the key in the database as Prose's admin setting does: the
  key comes from the environment.
