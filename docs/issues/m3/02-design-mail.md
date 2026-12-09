---
title: "Design: CumulusMail — mailers, HTML and text parts, layouts, URLs outside a request, delivery"
labels: [complexity:high, area:mail, kind:api-design, needs-adr]
depends_on: [01-design-queue]
---
## Milestone & why now
M3. Every M3 flow ends in a mail: confirmation and magic link
(`subscriber_mailer.rb`), campaign (`newsletter_mailer.rb`), new post
(`post_notification_mailer.rb`), digest (`digest_mailer.rb`). Today
`Sources/CumulusMail/Mail.swift` has `EmailAddress`, `MailMessage`
(from/to/subject/html/text, no headers) and an empty `MailDelivery`
protocol. Nothing renders a template into a message and nothing delivers.

What Prose's mailers need (`prose-rails/app/mailers/`,
`app/views/*_mailer/`, `app/views/layouts/mailer.*`,
`app/services/email_service*`, `app/services/app_url_options.rb`):
- an HTML part and a text part per mail, each inside a layout
  (`mailer.html.erb`, `mailer.text.erb`, `newsletter_mailer.html.erb`);
- shared partials (`mailer/_cta_button`, `mailer/_footer`);
- absolute URLs built with no request (`subscriber_session_url(token:)`,
  `unsubscribe_url(token:)`), from `APP_HOST`;
- headers: `List-Unsubscribe`, `List-Unsubscribe-Post`;
- a default `from` (`SMTP_FROM`);
- `deliver_later` everywhere;
- a mailer that declines to send (`DigestMailer#digest` returns early);
- **delivery:** Prose's default is SMTP through Action Mailer; SendGrid's
  HTTP API is an admin setting used for campaigns only, with
  `custom_args` and open/click tracking. PRD §4.5 locks SendGrid HTTP
  first, and there is no SMTP client in the dependency graph (Vapor ships
  none; adding one needs its own ADR). So the port sends all mail over
  SendGrid HTTP. The ADR records that divergence.

## App-developer API
```swift
struct SubscriberMailer: Mailer {
  func confirmation(_ subscriber: Subscriber) -> Mail {
    Mail(to: subscriber.email, subject: "Confirm your subscription to \(site.name)",
         html: SubscriberMailerConfirmation(subscriber: subscriber, link: urls.subscriberSession(token: …)),
         text: SubscriberMailerConfirmationText(…))
  }
}

try await SubscriberMailer(…).confirmation(subscriber).deliverLater(on: req.queue)
try await mail.deliverNow(on: app.cumulus.mail)

// configure.swift
app.cumulus.mail.delivery = app.environment == .production ? .sendGrid(apiKey: …) : .file(directory: "tmp/mail")
app.cumulus.mail.defaultFrom = "noreply@example.com"
```

Questions the ADR must answer, each with its rejected alternative:
1. **What a mailer is.** PRD §4.5 says "classes". A struct with methods
   returning a value, free functions, or a `Mail` template type? How does
   it reach site settings and branding (Prose loads `SiteSetting` in
   every mailer)?
2. **Rendering.** HTML parts are `.html` templates and text parts are
   `.txt` templates (ADR 0012). Where do mail views live and what are
   their type names (ADR 0007)? Do `@layout` and components work
   unchanged? A mail template that names `Date` or `ObjectID` hits #166.
3. **`RenderContext` outside a request.** Mail renders in a worker with
   no `Request`: no flash, no form token, and asset paths must be
   absolute. Decide what context a mail template gets.
4. **Absolute URLs.** Where the app's base URL comes from outside a
   request (an env-backed setting, Rails' `default_url_options`), and
   whether the same setting answers #195 (host authorisation) or leaves
   it open.
5. **The message.** Headers, reply-to, per-message metadata (SendGrid
   `custom_args`), multiple recipients (Prose sends one message per
   recipient).
6. **`deliverLater`.** The job that carries a mail: does it store the
   rendered message or the mailer call's arguments (Rails stores the
   arguments and renders in the job)? Stored HTML is simpler and typed;
   stored arguments render fresher data. Depends on ADR 01's job shape.
7. **Delivery adapters.** `MailDelivery`'s final shape, its error type,
   which failures retry, and the M3 adapters: SendGrid HTTP, file, log.
   SMTP is named as a gap, not built.
8. **Tests.** How an app test asserts "this mail was sent to that
   address with this link" (Rails: `ActionMailer::Base.deliveries`), and
   how a test follows a link out of a recorded mail (the magic-link flow
   needs it).
9. **Previews.** Prose's admin renders a campaign preview through the
   mailer layout. Is rendering a mail to a browser response a framework
   feature or two lines in the app?
10. **Generated shape.** What `cumulus g mailer <Name> <action…>` writes
    (draft 15).

## Rails analogue / deliberate divergence
ActionMailer (`mail(to:subject:)`, `default from:`, `layout`,
`deliver_later`, `default_url_options`, `ActionMailer::Base.deliveries`,
previews). Expected divergences: a mail's parts are compiled template
values, so a missing text part or a wrong prop is a compile error where
Rails finds the view by name at send time; no `headers[]` mutation — the
message is a value.

## Acceptance Criteria
- [ ] ADR `docs/adr/00NN-mail.md` is accepted and answers the ten
      questions above, each with a rejected alternative.
- [ ] The ADR writes `SubscriberMailer.confirmation` and
      `NewsletterMailer.campaign` (headers, layout, text part, absolute
      unsubscribe URL) in the chosen API.
- [ ] The ADR states that SMTP is not built, why, and what the port does
      instead; PRD §4.5 is edited if "classes" or anything else changes.
- [ ] The ADR says whether #166 must close before mail templates are
      ported, and whether #195 is answered, pulled into M3, or left.
- [ ] `needs-adr` is not on drafts 09–12; the ADR number is written into
      each.

## Tests
None. Design issue; drafts 09–12 carry the tests.

## Out of scope
- An SMTP adapter. Inbound mail. Attachments and inline images (no Prose
  mail has one). i18n of subjects (PRD §8 Q3) — subjects are Swift
  strings.
- SendGrid's event webhook and open/click analytics (M5, with the
  dashboards).
