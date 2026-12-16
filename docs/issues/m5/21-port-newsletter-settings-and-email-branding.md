---
title: "Port: newsletter settings — email branding, header logo, preheader, footer and social links"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [10-core-attachments-and-storage]
---
## Milestone & why now
M5, track B. Every mail the port sends uses Prose's default branding only:
`EmailBranding` says the `email_*` columns and the header logo "are edited
on the admin's settings page, which has not been ported (TODO(M5))"
(`app/models/EmailBranding.swift:7-11`). Three more markers wait on the
same page: the site's default template (`Newsletter.swift:222-226`), the
default preheader (`:228-235`) and the social links
(`Newsletter.swift:142-143`).

Prose's behaviour:
- **Route:** `resource :newsletter_settings, only: [:edit, :update]`
  (`routes.rb:131`), sidebar "Newsletter settings" under Audience
  (`_admin_sidebar_content.html.erb:43`). Same `SiteSettingsResource` as
  settings: redirect with "Newsletter settings saved." or 422.
- **Fields** (`admin/newsletter_settings_controller.rb:8-15`):
  `email_default_template` (minimal, branded, editorial), `email_header_logo`
  (an upload), four colours (accent, background, body text, heading),
  `email_font_family` (system, georgia, helvetica, verdana),
  `email_preheader_text` (`maxlength: 150`, client side only),
  `email_footer_text`, four `email_social_*` URLs, `email_provider` and
  `sendgrid_api_key`.
- **Validations** (`site_setting/email_branding.rb:25-28`): template and
  font in their tables, colours hex, all blank-allowed. No validation on the
  social URLs (`url_field` in the browser only).
- **Reads:** `email_branding` falls back to the defaults for each blank
  colour and gives the logo's absolute blob URL (`email_branding.rb:35-51`);
  `Newsletter#resolved_template`, `#preheader` and the social links fall
  back to these columns (`newsletter/templatable.rb:11,19,28-31`); the
  logo shows in `layouts/mailer.html.erb:25-26` and the branded template.
- **Preview:** `email_branding_preview_controller.js` (93 lines) and
  `color_pair` update a sample mail as you edit.
- **Who:** any signed-in user. Owner decision 2 (leaning "fix", as Prose
  never ran in production): admin-only here, like settings (20).

What the port already decided: all mail goes through SendGrid with
`SENDGRID_API_KEY` and `MAIL_FROM` from the environment, and there is no
SMTP (`app/config/configure.swift:79-117`). So `email_provider` and
`sendgrid_api_key` are not ported, and this page stores no secret. That is
why this draft depends on 10 (the logo) but not on 20 or 15.

## App-developer API
App code (prose-swift):
```swift
static let adminNewsletterSettings = Resource("admin/newsletter_settings",
    edit: Admin.NewsletterSettingsController.edit, update: Admin.NewsletterSettingsController.update)

extension SiteSetting {   // new fields, Prose's structure.sql defaults
    var email: EmailSettings = EmailSettings()   // @Embedded
}
@Embedded struct EmailSettings {
    var defaultTemplate: NewsletterTemplate = .minimal
    var accentColor = "#18181b"; var backgroundColor = "#f4f4f5"
    var bodyTextColor = "#3f3f46"; var headingColor = "#18181b"
    var fontFamily: EmailFont = .system
    var preheaderText = ""; var footerText = ""
    var socialTwitter: String?; var socialGitHub: String?
    var socialLinkedIn: String?; var socialWebsite: String?
    var headerLogo: Attachment?                  // draft 10
}

func emailBranding(now: Date, baseURL: BaseURL) -> EmailBranding   // reads the stored values
```

## Rails analogue / deliberate divergence
A port of the controller and `SiteSetting::EmailBranding`. Divergences:
- no provider or SendGrid key (environment, as configured today);
- the social URLs must be `http(s)` (a `javascript:` href in a mail link is
  refused), fixing an unvalidated field;
- the fields are one embedded document instead of 14 columns.

## Acceptance Criteria
- [ ] `/admin/newsletter_settings` shows the stored values and a live
      preview; update redirects with "Newsletter settings saved.". Tests.
- [ ] A writer is redirected with the not-authorized alert; signed out
      redirects to sign-in; no form token is refused. Tests.
- [ ] Validation answers 422 with the form for: an unknown template, an
      unknown font, a colour `red`, a preheader of 151 characters, a social
      URL `javascript:alert(1)` or `ftp://x`. Blank colours are accepted and
      fall back to the defaults when mail is built. Tests.
- [ ] Every mailer's branding comes from the stored settings: a test sends
      a subscriber confirmation, a post notification, a digest and a
      newsletter, and each body has the saved accent colour, font stack and
      footer text.
- [ ] A newsletter with no template uses the site default; with no
      preheader it uses the site preheader; the branded and editorial
      templates render the social links that are set and no link for one
      that is blank. Tests (they replace the three TODO(M5) notes).
- [ ] The header logo: a PNG, JPEG, GIF or WebP upload is stored and every
      mail shows it at its absolute URL (`APP_URL` origin, never the request
      host, ADR 0050). Any other type, SVG included, is refused. Removing
      or replacing it works. Tests.
- [ ] The `TODO(M5)` notes in `EmailBranding.swift` and `Newsletter.swift`
      that this page answers are removed.
- [ ] The sidebar gains "Newsletter settings" under Audience.
- [ ] Manual check, recorded in the PR: the preview follows each edit, and
      a test newsletter in a mail client shows the logo and colours.

## Tests
prose-swift `AppTests` against a real Mongo; mail through the recording
delivery (`app.cumulus.mail.recording()`).

## Out of scope
- SMTP and a per-site SendGrid key (the port's configuration decision).
- SendGrid event analytics (41).
- Per-newsletter overrides beyond what the newsletter form already has.
