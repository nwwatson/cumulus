---
title: "Mail: mailers that render HTML and text templates into a message, with headers and absolute URLs"
labels: [complexity:high, area:mail, area:view, kind:feature]
depends_on: [02-design-mail]
---
## Milestone & why now
M3. Prose's five mailers each render an HTML and a text view inside a
layout, with absolute links and (for list mail) `List-Unsubscribe`
headers. `Sources/CumulusMail/Mail.swift` has a message value with no
headers and nothing that fills it from a template.

## App-developer API
As ADR 0042 (the mail ADR) (draft 02) settles it — ADR 0042 supersedes the sketch below. Its sketch:
```swift
struct SubscriberMailer: Mailer {
  func confirmation(_ subscriber: Subscriber) -> Mail {
    Mail(to: subscriber.email, subject: "Confirm your subscription to \(site.name)",
         html: SubscriberMailerConfirmation(subscriber: subscriber, link: link),
         text: SubscriberMailerConfirmationText(subscriber: subscriber, link: link))
  }
}
```
```html
<!-- app/views/subscriber_mailer/confirmation.html -->
@template(subscriber: Subscriber, link: String)
@layout(Layouts.Mailer(siteName: …))
<p>Click to confirm.</p>
<CtaButton href={ link } label="Confirm" />
```

## Rails analogue / deliberate divergence
`ActionMailer::Base#mail`, `layout "mailer"`, `default from:`,
`default_url_options`, `headers[]`. Divergence: parts are compiled
template values, so a mailer with no text part or a wrong prop fails the
build.

## Acceptance Criteria
- [ ] A mailer method returns a message whose HTML body is the rendered
      `.html` template inside its layout and whose text body is the
      rendered `.txt` template; test `mailRendersBothParts`.
- [ ] HTML parts escape interpolation exactly as page templates do
      (`{ subscriber.email }` containing `<` is escaped); text parts are
      not HTML-escaped (ADR 0012); tests for each.
- [ ] A message with no `from` takes the configured default; a mail sent
      with no default and no `from` fails with a typed error naming the
      setting; test `missingFromIsRefused`.
- [ ] Headers set on a mail reach the message verbatim; a header name or
      value containing CR or LF is refused with a typed error (header
      injection); tests `headersArePreserved`,
      `headerInjectionIsRefused`.
- [ ] A recipient address or subject containing CR or LF is refused the
      same way.
- [ ] Rendering works with no `Request`: the test renders from a bare
      `Application`. The context a mail template receives is the ADR's;
      using a request-only member (flash, form token) from a mail
      template is a compile error or the ADR's stated runtime refusal.
- [ ] Absolute URLs come from the ADR's base-URL setting; with the
      setting absent in production, boot fails naming it; in development
      it defaults as the ADR says; tests for both.
- [ ] `assetPath` inside a mail template yields an absolute URL.
- [ ] A mailer can decline to send (Prose's digest returns early), by
      the ADR's mechanism, and delivering a declined mail is a no-op;
      test `declinedMailIsNotDelivered`.
- [ ] A golden test covers a mail template pair if the ADR changed
      codegen (new context type, new view root); otherwise the ADR
      reference says no compiler change was needed.
- [ ] `Tests/CumulusMailTests` exists.

## Tests
Unit and render tests in `CumulusMailTests`; a mailer added to
CumulusFixtures and exercised in `CumulusFixturesTests`; golden files
only if the compiler changes.

## Out of scope
- Delivery adapters (drafts 10, 11) and `deliverLater` (draft 12).
- Attachments, inline images, CSS inlining (Prose's mail views carry
  inline styles already).
- Multipart MIME assembly: SendGrid's API takes the parts as JSON.
