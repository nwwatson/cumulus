# Issue #448: Port: newsletter settings — email branding, header logo, preheader, footer and social links

Planned 2026-12-16 against cumulus `977ea6b` (master; has #437 attachments,
#436 multipart, #468 SendGrid), prose-swift `f1b54a0` (origin/master, has
#444 and #446; branch `issue-448-newsletter-settings`) and prose-rails
`c176ff7`. Everything below was **read** from those trees. Nothing was
built or run for this plan; each claim that needs a build is marked
**unprobed** and has a step that checks it first.

## Understanding

Port Prose's "Newsletter Settings" admin page to prose-swift: one form
that edits the site-wide mail branding (default template, header logo,
four colours, font, preheader, footer text, four social links), stored on
the one `SiteSetting` document, and make every mail the port sends read
those stored values instead of Prose's defaults. The page is admin-only
(owner decision 2, 2026-12-15). The provider and SendGrid key fields are
not ported (the port configures mail from the environment).

**Where the code goes.** All Swift, templates, JavaScript, deploy files
and tests land in **prose-swift**, worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-448` (branch
`issue-448-newsletter-settings`). It builds against `../cumulus`
(`/Users/nwwatson/Projects/full-stack-vapor/cumulus`, master), read-only
for this issue. The cumulus side is this file and the ledger tick, from
the cumulus worktree.

### Prose behaviour planned against (read from the Rails files)

- `config/routes.rb:131`: `resource :newsletter_settings, only: [:edit,
  :update]` in the admin namespace: `GET /admin/newsletter_settings/edit`,
  `PATCH`/`PUT /admin/newsletter_settings`. There is no `show`: `GET
  /admin/newsletter_settings` is a 404 in Prose.
- `concerns/admin/site_settings_resource.rb`: `SiteSetting.current`,
  assign, `save`; redirect to the edit page with
  `flash.admin.newsletter_settings.saved` = "Newsletter settings saved.",
  or `render :edit, status: :unprocessable_entity`.
- `site_setting/email_branding.rb`:
  - `EMAIL_TEMPLATES`: `minimal` "Minimal", `branded` "Branded",
    `editorial` "Editorial" (already `NewsletterTemplate` in the port).
  - `EMAIL_FONT_FAMILIES`, key, name, stack:
    - `system`, "System Default",
      `-apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif`
    - `georgia`, "Georgia", `Georgia, 'Times New Roman', Times, serif`
    - `helvetica`, "Helvetica", `Helvetica, Arial, sans-serif`
    - `verdana`, "Verdana", `Verdana, Geneva, sans-serif`
  - defaults: accent `#18181b`, background `#f4f4f5`, body text `#3f3f46`,
    heading `#18181b` (also the `structure.sql` column defaults; font
    `system`, template `minimal`, footer and preheader `''`, the four
    social columns `NULL`).
  - validations, in this order: template `inclusion … allow_blank`, font
    `inclusion … allow_blank`, the four colours `hex_color: true,
    allow_blank: true`. `HexColorValidator::FORMAT` is
    `/\A#[0-9a-fA-F]{6}\z/`; the default message
    (`config/locales/en.yml:6`) is "must be a valid hex color (e.g.
    #1a1a2e)", so the full message is "Email accent color must be a valid
    hex color (e.g. #1a1a2e)". The inclusion message is "is not included
    in the list".
  - no validation on the preheader (`maxlength: 150` is on the input
    only), the footer text or the social URLs (`url_field` only).
  - `email_font_stack`: the font's stack, `system`'s for a blank or
    unknown key.
  - `email_branding`: each colour `.presence || DEFAULT`; `font_family`
    the stack; `footer_text` `.presence` (a whitespace-only footer is
    none); `site_name`; `logo_url` the blob's absolute URL
    (`rails_blob_url` with `AppUrlOptions`, the configured host), `nil`
    when nothing is attached.
- `newsletter/templatable.rb`: `resolved_template` = the newsletter's
  `.presence`, else the site's `.presence`, else `minimal`;
  `resolved_accent_color` = newsletter, site, `#18181b`;
  `resolved_preheader_text` = newsletter, site, `""`; `email_settings`
  merges the four social URLs, each `.presence`.
- Where the logo shows: `layouts/mailer.html.erb:25-26` (every mail that
  is not a campaign: confirmation, magic link, post notification, digest,
  comment reply) and `newsletter_mailer/_template_branded.html.erb`. The
  minimal and editorial campaign templates print the site name and never
  the logo. The port's `layouts/mailer.html` and
  `components/newsletter_mailer/branded.html` already have the
  `@if let logoURL` branch.
- Social links: `newsletter_mailer/_social_links.html.erb`, rendered by
  the **branded** template (a row `<td align="center" style="padding: 16px
  0 0;">` between the content row and the footer row) and the
  **editorial** template (a row `<td align="center"
  style="background-color: #ffffff; padding: 16px 40px 0; border-left: 1px
  solid #e4e4e7; border-right: 1px solid #e4e4e7;">` between the `<hr>`
  row and the footer row), each only when at least one link is present.
  The partial: one `<table role="presentation" cellpadding="0"
  cellspacing="0" style="margin: 0 auto;">` with one `<td style="padding:
  0 8px; font-size: 13px; font-family: <font stack>;">` per present link,
  in the order Twitter, GitHub, LinkedIn, Website; every cell but the
  first starts with `<span style="color: #d4d4d8; margin-right:
  8px;">&middot;</span>`; the link is `<a href="<url>" style="color:
  #71717a; text-decoration: none;">label</a>`. Labels
  (`en.yml` `newsletter_mailer.social_links`): "Twitter/X", "GitHub",
  "LinkedIn", "Website". The minimal template has no social row.
- The page (`admin/newsletter_settings/edit.html.erb`, 240 lines; copy
  its classes and strings): `<div class="max-w-4xl">`, `<h1>` "Newsletter
  Settings", the form errors with the heading "N error(s) prevented
  settings from being saved:", a fieldset "Email Branding" with two
  columns (fields left; a sticky preview right, `lg:sticky lg:top-20
  lg:self-start`), then the "Email Service" fieldset (not ported), then
  "Save settings". Field labels and help texts are in the ERB and in
  `en.yml` `admin.newsletter_settings.edit` (line 807 on).
  - Each colour is a `color_field` and a `text_field` **with the same
    name**; the text field comes last, so its value is the one Rails
    reads.
  - The logo: the current image (`image_tag …, class: "max-h-12
    rounded"`) when attached, then a file field `accept: "image/*"`. There
    is **no remove control** in Prose.
  - The preview (lines 148-198): a preheader line (placeholder "Preview
    text shown in inbox..." at opacity 0.5 when blank), a "Template: X |
    Font: Y" badge row, a body block (background colour, a 6px accent
    bar, "Newsletter Heading" and one sentence in the heading and body
    colours and the font stack), and a footer block with four social
    icons (each hidden when its field is blank; the row hidden when all
    are) and the footer text (placeholder "Custom footer text" at 0.5).
- `email_branding_preview_controller.js` (93 lines): one `update()` that
  copies the colour inputs to the preview's styles, the selected option
  texts to the badges, the font stack (from the `fonts` value, a JSON
  object key → stack) to heading and body, the preheader and footer texts
  (trimmed, with their placeholders) and shows or hides the social icons.
  It imports `capitalize` from `lib/dom` (the port's `lib/dom.js:18` has
  it). `color_pair_controller.js` keeps the picker and the text in step
  and dispatches `color-pair:change`, which the fieldset routes to
  `update`.
- Sidebar (`layouts/_admin_sidebar_content.html.erb:43`): "Newsletter
  Settings" (`en.yml:91`, capital S), icon `adjustments`, under Audience,
  after Newsletters and before Growth, shown to every user.
- `admin/newsletters/_editor_panel.html.erb:45-46,71,83`: the newsletter
  form's first template choice is "Site Default" / "Use the template set
  in site settings" (`en.yml:699-700`); the accent placeholder is the
  site's accent colour; the preheader placeholder is the site's preheader,
  else "Preview text shown in inbox...".

### Interpretations and flags

1. **The page is at `/admin/newsletter_settings/edit`.** The first
   acceptance line says "`/admin/newsletter_settings` shows the stored
   values"; Prose has no `show`, and the issue's own `Resource(… edit:,
   update:)` gives `GET …/edit` and `PATCH`/`PUT
   /admin/newsletter_settings`. Planned as Prose does it.
2. **"Every mail shows the logo" means every place Prose shows it:** the
   `mailer` layout (five mails) and the branded campaign template. A
   minimal or editorial campaign shows the site name, as in Prose.
3. **`defaultTemplate` and `fontFamily` are the enums the issue sketches,
   so the model cannot hold an unknown value.** An unknown value in the
   posted form is refused by the Draft (`choiceErrors`, the pattern
   `Newsletter.Draft.audienceErrors` already uses), with Rails' full
   messages, before anything is saved: 422 with the form. One consequence:
   a request with both an unknown template and a bad colour shows only the
   template message first. Only a hand-made request can send an unknown
   choice (the form has two selects), so this is accepted. A blank choice
   is `minimal` / `system`, as Rails' `allow_blank` plus its fallbacks.
4. **Two field names differ from the issue's sketch:** `socialGithub` and
   `socialLinkedin`, not `socialGitHub` and `socialLinkedIn`. Cumulus
   humanizes a field path for its message (`ValidationErrors.humanized`),
   and the sketch's names would read "Email social git hub …" and "Email
   social linked in …". The planned names read "Email social github",
   which is Rails' own attribute name humanized.
5. **Three rules Prose does not have, all from the issue:** the preheader
   is at most 150 characters on the server; a social URL must be http(s);
   and the page is admin-only.
6. **"Removing it works" needs a control Prose lacks.** The plan adds a
   "Remove logo" checkbox, shown only when a logo is stored.
7. **The sidebar link is shown to admins only**, since a writer who
   followed it would only be bounced. Prose shows it to everyone (and lets
   everyone in). Label "Newsletter Settings", Prose's string; the issue
   writes it with a small s.
8. **The page's subtitle drops "and delivery"**: "Configure email
   branding for your newsletters." Prose's sentence promises a delivery
   section this page does not have.
9. **This is the first prose-swift change that turns storage on**, unless
   #447 lands first. Two consequences the issue does not mention, both
   planned (step 4, "Storage bootstrap") and flagged as Open question 1:
   - Cumulus's `/uploads/` middleware answers 404 for anything that is not
     `/uploads/<32 hex>/<name>.<ext>` and never falls through
     (`Storage/AttachmentMiddleware.swift`). prose-swift still serves the
     seeds' images as plain files, `public/uploads/og-default.png` and the
     rest, through `FileMiddleware`, and `bin/demo-m1:265` checks one.
     They stay until #449 and #450 replace the path fields. So `configure`
     is called **after** the `FileMiddleware` line for now: Vapor runs
     middleware in the order added, `FileMiddleware` serves a file it
     finds and passes every other request on (**unprobed**; step 4 pins
     it with a test).
   - Outside development and testing the app refuses to boot when the
     storage root is not writable (ADR 0082 decision 11). The image's
     `/app` is root-owned, so the `Dockerfile` and `compose.yaml` gain a
     writable `/app/storage` on a new named volume `storage`. The old
     `uploads` volume stays where it is; #450 removes it with the path
     fields. (The M5 ledger's carry-over line says #450 "moves" the
     volume; step 10 rewords it.)
10. **ADR 0069 decision 10 names the field `SiteSetting.emailHeaderLogo`**;
    the issue, written later, puts it in the embedded `EmailSettings` as
    `headerLogo`. Planned as the issue has it: the stored path is
    `email.headerLogo`, which humanizes to "Email header logo", Rails'
    attribute name. Whether `attach` accepts a KeyPath through an
    `@Embedded` value is **unprobed** (cumulus tests attach to a top-level
    field only); step 1 checks it, and the fallback is ADR 0069's spelling,
    a top-level `emailHeaderLogo` on `SiteSetting`.

### Deliberate differences from Prose

- Admin-only, with `RequireAdmin` (existing, `app/filters/RequireAdmin.swift`).
- No `email_provider`, no `sendgrid_api_key`, no "Email Service" section,
  no webhook URL box (environment configuration; the README documents the
  webhook).
- One embedded document `email` instead of 14 columns; flat form field
  names (ADR 0027).
- The header logo must be a JPEG, PNG, GIF or WebP by its bytes (ADR 0069
  decision 8); Prose accepts any file. The file input's `accept` lists
  the four types instead of `image/*`.
- The colour picker has no name and copies into the text field (the
  port's existing `color_field_controller.js`, as on the label form),
  where Prose posts two fields with one name.
- A native `<select>` for template and font, where Prose wraps one in
  `shared/custom_select` (see Non-Goals).
- The server-rendered preview and the pickers show the **resolved**
  colours (a blank stored colour shows its default), where Prose prints
  the blank value. The text fields show what is stored.
- The logo's URL is the stored original at `APP_URL`'s origin
  (`baseURL.absolute(logo.url)`, ADR 0050), never a variant: Prose links
  the blob itself too. So this issue does not need #438.

## Milestone

M5 (epic #22), track B, admin parity. The Prose need: every mail
prose-swift sends carries Prose's default colours, no footer text and no
logo, because the page that edits them is not ported
(`app/models/EmailBranding.swift:7-11`), and three more `TODO(M5)` notes
in `app/models/Newsletter.swift` (the site default template, the default
preheader, the social links) wait on the same page.

## ADR Coverage

**No new app-developer-facing framework API.** Everything used is
accepted and built on cumulus master:

- ADR 0010 (routes DSL, `Resource`, `BeforeFilter`), ADR 0027
  (`req.form`, Drafts, `FormOutcome`, `_method`);
- ADR 0013 (`@Embedded`, defaults on a missing key, so stored documents
  without `email` decode), ADR 0026 and ADR 0030 (validation rules,
  `.format`, `.length`, `.custom`);
- ADR 0069 decisions 3, 4, 5, 7, 8 and 9 with ADR 0079 and ADR 0082
  (`Attachment`, `Resource.acceptingUploads(upTo:)`, multipart
  `req.form`, `UploadedFile`, `req.attachments.attach` and `purge`,
  `app.cumulus.attachments.configure(root:)`,
  `configureTemporaryRoot()`, `TestBrowser.multipart(fields:files:)`);
- ADR 0050 and ADR 0042 (`BaseURL.absolute`, mail, the recording
  delivery); ADR 0068 (no cache: every request and job reads the stored
  document).

No `/design-api` stop is needed.

## Framework Gaps

**None found.** Three things were checked and are not gaps:

- *Removing an attachment.* `attach` leaves the field alone for a `nil`
  file and has no "remove" form. ADR 0069 decision 9 makes removal an
  explicit `purge` after the save; the controller does that in four lines
  (step 5). If #447 and #449 repeat the same lines, a helper is worth an
  ADR then; not now.
- *Tiny test images.* CumulusTesting's `TestImages` is `package` on
  purpose (ADR 0082 decision 10), so the app's tests carry their own
  bytes.
- *A field error raised outside a validation rule.*
  `ValidationErrors.init()` is internal, so app code cannot build one;
  the unknown-choice messages are plain strings from the Draft, as
  `audienceErrors` are.

If step 1 shows that `attach` traps on `\.email.headerLogo`, use the
fallback in flag 10; do **not** work around it in the controller. If the
fallback also fails, stop and file a `kind:gap` issue in cumulus (no ADR
needed for a bug fix; an ADR only if the fix changes `attach`'s
signature).

## Files to Touch

All paths are in the prose-swift worktree unless they start with
`cumulus:`.

**Model**
- `app/models/EmailSettings.swift` — **new**. `enum EmailFont` (four
  cases, `name`, `stack`, `static var stacksJSON`), `@Embedded struct
  EmailSettings` (the issue's fields, with flag 4's names), its defaults
  as named constants, the resolved accessors, `socialLinks`, the nested
  `Draft` with `choiceErrors`, `apply(_:)`, and `extension SiteSetting {
  static var emailValidations }`. Keeps every new field out of
  `SiteSetting.swift` (the #447 overlap).
- `app/models/SiteSetting.swift` — one stored property, `var email:
  EmailSettings = EmailSettings()`, on the line after `var colors`; one
  `static var validations: [ValidationRule<SiteSetting>] { emailValidations
  }`; in the header comment, "email" leaves the list of dropped columns.
- `app/models/EmailBranding.swift` — `emailBranding(now:baseURL:)` reads
  the stored values; the "Only the defaults are ported … TODO(M5)"
  paragraph is rewritten.
- `app/models/Newsletter.swift` — `NewsletterEmailSettings` gains
  `socialLinks`; `resolvedTemplate` and `emailSettings` take the site's
  `EmailSettings`; the three `TODO(M5)` notes (lines 142-143, 222-226,
  228-235) are removed.

**Mail**
- `app/mailers/NewsletterMailer.swift` — a `site: EmailSettings` property
  passed to `emailSettings`.
- `app/jobs/SendNewsletterJob.swift`, `app/jobs/SendDigestsJob.swift`,
  `app/jobs/SendPostNotificationsJob.swift`,
  `app/jobs/CommentReplyNotificationJob.swift`,
  `app/controllers/SubscriptionsController.swift`,
  `app/controllers/admin/NewslettersController.swift` (the preview) —
  pass `baseURL:` to `emailBranding`; the newsletter job and the preview
  also pass the site's `email`.
- `app/views/components/newsletter_mailer/social_links.html` — **new**,
  `NewsletterMailerSocialLinks`, Prose's `_social_links` partial.
- `app/views/components/newsletter_mailer/branded.html`,
  `…/editorial.html` — the social row, when there are links.
- `app/views/components/admin/newsletter_settings_fields.html` (the
  per-newsletter drawer, existing) — the first template choice becomes
  "Site Default" / "Use the template set in site settings"; the accent
  placeholder reads the site's resolved accent without building a
  branding; the preheader placeholder is the site's preheader, else the
  existing text.

**The page**
- `app/config/admin_newsletter_settings_routes.swift` — **new**,
  `extension Routes { static let adminNewsletterSettings }`.
- `app/config/routes.swift` — one `Group(before: RequireAdmin()) {
  adminNewsletterSettings }` after `adminNewsletterPreview`; the comment
  above the admin group names the third admin-only screen.
- `app/controllers/admin/NewsletterSettingsController.swift` — **new**,
  `edit` and `update`.
- `app/views/admin/newsletter_settings/edit.html` — **new**
  (`AdminNewsletterSettingsEdit`): the form, the fields and the preview.
- `app/javascript/controllers/email_branding_preview_controller.js` —
  **new**, Prose's controller unchanged.
- `app/views/components/admin_sidebar.html` — the link, for admins, after
  Newsletters.
- `app/helpers/AdminIcon.swift` — `case adjustments` (Rails
  `ICONS["adjustments"]`, `app/helpers/admin_helper.rb:16`), placed after
  `.envelope`, not at the end (parallel branches append there).

**Storage bootstrap** (skip each item #447 has already merged)
- `app/config/configure.swift` — the `attachments.configure(root:)` block,
  after the `FileMiddleware` line (exact text in step 4).
- `.gitignore`, `.dockerignore` — `storage/`.
- `Dockerfile` — `RUN install -d -o 1000 -g 1000 /app/storage` beside the
  `public/uploads` line, with a comment.
- `compose.yaml` — `- storage:/app/storage` on the app service and
  `storage:` under `volumes:`, with a comment.
- `README.md` — the deploy and seed sections say where uploads live.

**Tests**
- `Tests/AppTests/Support/TestImages.swift` — **new**: four byte arrays
  (JPEG, PNG, GIF, WebP) copied from
  `cumulus:Sources/CumulusTesting/TestImages.swift`, plus an SVG string
  and a text file's bytes.
- `Tests/AppTests/Support/NewsletterSettingsTestDatabase.swift` — **new**:
  the suite's database and `withApp`, and the multipart send helper.
- `Tests/AppTests/EmailSettingsTests.swift` — **new**, no Mongo.
- `Tests/AppTests/AdminNewsletterSettingsTests.swift` — **new**, Mongo.
- `Tests/AppTests/EmailBrandingTests.swift` — **new**, Mongo: the mails.
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite`
  gains `"PATCH /admin/newsletter_settings", "PUT
  /admin/newsletter_settings"` after `"POST
  /admin/newsletters/:id/schedule"`.
- `Tests/AppTests/AdminLayoutTests.swift`,
  `Tests/AppTests/AdminPostsViewTests.swift` — the whole-document sidebar
  pins gain the link's line; `sidebarLinksOnlyWhatIsPorted` gains
  `"/admin/newsletter_settings/edit"` after `"/admin/newsletters"`; one
  new case, a writer's sidebar has no such link.
- `Tests/AppTests/UnsubscribesTests.swift:276`,
  `Tests/AppTests/SubscribersTests.swift:640` — `emailBranding` now needs
  `baseURL:`.

**cumulus**
- `cumulus:docs/plans/issue-448.md` — this file.
- `cumulus:docs/issues/m5/README.md` — tick `#448`; reword the storage
  carry-over line (step 10).

## Order of Operations

0. **Start state.** In the prose-swift worktree: `git fetch && git log
   --oneline -1 origin/master`. If #447 has merged, rebase first and read
   what it added: skip the storage bootstrap items it already has, keep
   its `validations` and append `+ emailValidations` (Rails' order: after
   the typography, appearance, dark theme and AI rules), and reuse its
   test images and multipart helper instead of adding second copies.
   Confirm `../cumulus` is at `977ea6b` or later (`git -C ../cumulus log
   --oneline -1`). A fresh worktree lacks `app/assets/builds/tailwind.css`
   and `PagesControllerTests` fails for that alone; copy the file from the
   main prose-swift checkout or build it before judging the gate.

1. **The model** (`EmailSettings.swift`, the two lines in
   `SiteSetting.swift`).
   - `EmailFont: String, Codable, Sendable, CaseIterable` with `system,
     georgia, helvetica, verdana`; `name` and `stack` are the table in
     Understanding, character for character.
   - `@Embedded struct EmailSettings: Equatable`: `defaultTemplate:
     NewsletterTemplate = .minimal` (`NewsletterTemplate` gains `Codable`),
     `accentColor = "#18181b"`, `backgroundColor = "#f4f4f5"`,
     `bodyTextColor = "#3f3f46"`, `headingColor = "#18181b"`, `fontFamily:
     EmailFont = .system`, `preheaderText = ""`, `footerText = ""`,
     `socialTwitter`, `socialGithub`, `socialLinkedin`, `socialWebsite:
     String?`, `headerLogo: Attachment?`.
   - Resolved accessors, each Rails' `.presence || DEFAULT`:
     `resolvedAccentColor` and the other three (a blank stored colour
     gives the default), `footer: String?` (`nil` when blank or
     whitespace), `socialLinks: [(label, url)]` as a small `Sendable,
     Equatable` struct, the non-blank ones in the order Twitter, GitHub,
     LinkedIn, Website with the labels "Twitter/X", "GitHub", "LinkedIn",
     "Website".
   - `SiteSetting.emailValidations`, in this order: `.format` on each of
     `\.email.accentColor`, `\.email.backgroundColor`,
     `\.email.bodyTextColor`, `\.email.headingColor` with
     `/#[0-9a-fA-F]{6}/` (a computed static, as `NavigationItem.httpURL`
     is) and the message "must be a valid hex color (e.g. #1a1a2e)";
     `.length(\.email.preheaderText, max: 150)`; one `.custom` rule that
     adds `NavigationItem.socialMessage` ("must be a full http(s) URL for
     social links") on each social field that is not blank and for which
     `url.wholeMatch(of: NavigationItem.httpURL)` is `nil` (the
     `fullyMatches` helper in `NavigationItem.swift` is `fileprivate`;
     do not widen it for this). `.format` passes a blank
     value, which is Rails' `allow_blank`.
   - `EmailSettings.Draft: Decodable, Sendable`: every field a `String?`
     under the property's own name, plus `headerLogo: UploadedFile?` and
     `removeHeaderLogo: Bool`. `choiceErrors: [String]`: "Email default
     template is not included in the list" when `defaultTemplate` is not
     blank and not a `NewsletterTemplate` raw value; "Email font family is
     not included in the list" likewise.
   - `mutating func apply(_ draft:)` on `EmailSettings`: a known template
     or font is set, a blank one becomes `.minimal` / `.system`, an
     unknown one leaves the stored value; each colour, the preheader and
     the footer become the posted string or `""`; each social URL the
     posted string or `nil`. It does not touch `headerLogo`.
   - **Check first:** write `EmailSettingsTests` (no Mongo) and the
     round-trip case of step 7 now. They prove that `Attachment?` inside
     an `@Embedded` struct compiles and stores, and that
     `\SiteSetting.email.headerLogo` resolves to `email.headerLogo`
     (`SiteSetting.emailValidations` being evaluated at all proves the
     other paths: a KeyPath that is not a stored field traps). If it does
     not, apply flag 10's fallback before going on.

2. **Branding reads the stored values** (`EmailBranding.swift`). The
   signature becomes `func emailBranding(now: Date = Date(), baseURL:
   BaseURL) -> EmailBranding`: the four resolved colours,
   `email.fontFamily.stack`, `email.footer`, `logoURL =
   email.headerLogo.map { baseURL.absolute($0.url) }`, the year as today.
   `EmailBranding`'s own property defaults stay (tests build one
   directly). Update the six app call sites and the two test call sites;
   every job has `job.application.cumulus.baseURL`, every controller
   `req.application.cumulus.baseURL`. Build.

3. **Newsletters fall back to the site** (`Newsletter.swift`,
   `NewsletterMailer.swift`, the two templates, the new component, the
   drawer).
   - `func resolvedTemplate(site: EmailSettings) -> NewsletterTemplate`:
     the newsletter's own when it names one, else `site.defaultTemplate`.
   - `func emailSettings(_ branding: EmailBranding, site: EmailSettings)`:
     template as above; accent `accentColor ?? branding.accentColor`
     (already Rails' three-step fallback, since the branding's is
     resolved); preheader `preheaderText ?? site.preheaderText`;
     `socialLinks: site.socialLinks`.
   - `NewsletterMailer` gets `var site: EmailSettings`;
     `SendNewsletterJob` passes `site.email`, the admin preview
     `Current.site.value.email`.
   - `NewsletterMailerSocialLinks(links:, fontFamily:)` and the two rows,
     with the markup in Understanding. No row when `links` is empty.
   - The drawer's three strings. Remove the three `TODO(M5)` notes and
     rewrite their comments to say what the code now does.

4. **Storage bootstrap** (skip what #447 merged).
   - `configure.swift`, directly after the `FileMiddleware` line and
     before `errorPages`, this text, so #447 writes the same lines:

     ```swift
     // Disk storage for uploads (cumulus ADR 0069, ADR 0082): files live
     // under storage/ and are served at /uploads/<key>/…. Configured after
     // FileMiddleware on purpose, while the seeds' images are still plain
     // files in public/uploads/: FileMiddleware serves a file it finds and
     // passes every other request on to the /uploads/ middleware.
     // TODO(cumulus#450): move this above FileMiddleware and register
     // ImageVariant once the path fields are attachments.
     try app.cumulus.attachments.configure(root: app.directory.workingDirectory + "storage/")
     ```
   - `.gitignore` and `.dockerignore`: `storage/`.
   - `Dockerfile`: `RUN install -d -o 1000 -g 1000 /app/storage`, with a
     comment that compose mounts the `storage` volume there and that the
     app refuses to boot when it cannot write it. `compose.yaml`: the
     mount and the volume. `README.md`: both places that describe
     `public/uploads/` say that uploaded files now go to `storage/`
     (volume `storage`), and that `public/uploads/` holds only the seeds'
     images until #450.
   - `Tests/AppTests/Support/TestImages.swift` and the helpers in
     `NewsletterSettingsTestDatabase.swift`:
     - `withApp`: `SiteTestDatabase.withApp(database:
       "prose_swift_newsletter_settings_test", dropping: …)` with the
       models the mail test needs (model it on
       `NewslettersTestDatabase.withApp` in `NewslettersTests.swift`, and
       add `Post`, `PostVersion`, `MailingList` and whatever the digest
       and post-notification fixtures write), then
       `configureServices(app)`, then **`try
       app.cumulus.attachments.configureTemporaryRoot()`** (a second
       `configure` call replaces the root, so no test writes the
       repository's `storage/`), the in-process `App db prepare`, the
       fixture site, and `app.cumulus.mail.recording()`.
     - a multipart POST helper: `browser.multipart(fields:files:)` gives
       the headers and body; send with `AdminBrowser.send(app, .POST,
       "/admin/newsletter_settings", …)`. The form's `_method=patch` goes
       in `fields`, as a browser sends it.
   - Verify: the suite's first two cases (step 7, "storage") pass.

5. **The route, the controller, the sidebar.**
   - Route:

     ```swift
     static let adminNewsletterSettings = Resource(
         "newsletter_settings", in: admin,
         edit: Admin.NewsletterSettingsController.edit,
         update: Admin.NewsletterSettingsController.update
     ).acceptingUploads(upTo: "10mb")
     ```
     10 MiB is ADR 0069 decision 4's figure for this page.
   - `edit`: renders the page with `Current.site.value` and no errors.
   - `update`, in this order:
     1. `var site = try await SiteSetting.current(on: req.db)`; `let
        stored = site.email.headerLogo`.
     2. `let draft = try req.form(EmailSettings.Draft.self)`;
        `site.email.apply(draft)`.
     3. If `draft.choiceErrors` is not empty: `.invalid` with the page
        and those messages. Nothing is stored; the spooled upload, if
        any, is removed by the route when the request ends.
     4. `let removing = draft.removeHeaderLogo && draft.headerLogo ==
        nil`; if so, `site.email.headerLogo = nil`. A new file wins over
        the checkbox.
     5. `try await req.attachments.attach(draft.headerLogo, to:
        \.email.headerLogo, of: &site) { try await $0.save(on: req.db) }`.
        `attach` stores the file, saves, and purges the logo it replaced;
        a refused file or a failed validation throws
        `ValidationFailed<SiteSetting>` and leaves no new file.
     6. On `ValidationFailed`: put `stored` back on `site.email.headerLogo`
        (the page must show the logo that is still stored) and answer
        `.invalid` with `failed.errors.fullMessages`.
     7. After a successful save, `if removing { await
        req.attachments.purge(stored) }`.
     8. `.redirect(to: Routes.adminNewsletterSettings.editPath(), notice:
        "Newsletter settings saved.")`.
   - Sidebar: inside the Audience list, after the Newsletters link,
     `@if Current.user.value.role == .admin { <AdminNavLink
     label="Newsletter Settings" path={
     Routes.adminNewsletterSettings.editPath().description } icon={
     .adjustments } /> }`. Then regenerate the four whole-document sidebar
     pins from the rendered output (component calls add blank lines;
     never hand-write them) and edit the two list pins.

6. **The page and its script.**
   - `edit.html`: `@template(site: SiteSetting, errors: [String])`,
     `@layout(Layouts.Admin(title: "Newsletter Settings — \(Current.site.value.name)"))`.
     The form: `action={ Routes.adminNewsletterSettings.path() }
     method="post" enctype="multipart/form-data"`, `{
     context.csrfTokenField }`, the hidden `_method=patch`, `<FormErrors>`
     with the heading "1 error prevented settings from being saved:" /
     "N errors prevented settings from being saved:".
   - Fields, names equal to the Draft's: two `<select>`s (`defaultTemplate`
     over `NewsletterTemplate.allCases`, `fontFamily` over
     `EmailFont.allCases`, option text the `name`); the logo block (the
     stored image `<img src={ logo.url } class="max-h-12 rounded">`, the
     "Remove logo" checkbox `name="removeHeaderLogo" value="1"`, both only
     when a logo is stored; `<input type="file" name="headerLogo"
     accept="image/jpeg,image/png,image/gif,image/webp">`); four colour
     rows in the label form's `data-controller="color-field"` shape, the
     picker's `value` the resolved colour and no `name`, the text input
     the stored value; `preheaderText` with `maxlength="150"`;
     `footerText` (a two-row textarea); four `type="url"` inputs with
     Prose's placeholders.
   - Preview wiring. The fieldset carries
     `data-controller="email-branding-preview"` and
     `data-email-branding-preview-fonts-value={ EmailFont.stacksJSON }`.
     The targets are Prose's names. Because the port uses `color-field`,
     not `color-pair`, there is no `color-pair:change` event: each
     **picker** is the colour target (`accentColor`, `backgroundColor`,
     `textColor`, `headingColor`) with
     `data-action="input->color-field#pick
     input->email-branding-preview#update"`, and each colour **text**
     input has `data-action="input->color-field#type
     input->email-branding-preview#update"`. Stimulus runs a
     `data-action` list left to right, so the picker is already in step
     when the preview reads it. Selects use `change->…#update`, text
     inputs `input->…#update`.
   - The preview block: Prose's markup (lines 148-198), its inline styles
     built with the resolved colours and `site.email.fontFamily.stack`.
   - `EmailFont.stacksJSON`: a JSON object key → stack with a fixed key
     order (write it with `JSONEncoder` and `.sortedKeys`, or by hand over
     `allCases`); the template's attribute escaping turns `"` into
     `&quot;`, which is what a `data-` attribute needs.
   - `email_branding_preview_controller.js`: Prose's file, byte for byte.
     The importmap's `pinAll` picks it up; `AppTests` "every local pin is
     served" covers it.

7. **Request tests** (`AdminNewsletterSettingsTests`), listed under Test
   Strategy. Write them against the running page; do not use
   `RenderedForm` on it (it refuses multipart forms and file inputs by
   design).

8. **Mail tests** (`EmailBrandingTests`).

9. **Gate and manual checks**, in the prose-swift worktree:
   - `swift format --in-place --recursive app Tests`, then
     `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27038/prose_swift_test
     bin/check`. (prose-swift's tests read `CUMULUS_TEST_MONGO_URL`, else
     `mongodb://localhost:27017/prose_swift_test`; each suite derives its
     own database name from it, `SiteTestDatabase.url(named:)`.)
   - After the run, `git status --short` shows no `storage/` entry and
     `ls storage 2>/dev/null` is empty. If a `storage/` directory
     appeared, a suite uploaded or booted outside development and testing
     without `configureTemporaryRoot()`; fix that suite, do not just
     ignore the directory.
   - Manual, recorded in the PR: run the app
     (`"$(swift build --package-path ../cumulus --show-bin-path)/cumulus"
     dev "$PWD"`), sign in as the seeded admin, open
     `/admin/newsletter_settings/edit`, and confirm that the preview
     follows each colour (picker and typed hex), the template, the font,
     the preheader, the footer and each social field; upload a PNG, save,
     see it on the page; remove it. Then send a test newsletter with the
     branded template in development (mail is written to `tmp/mail/*.eml`)
     and open it in Mail.app: the logo and colours show. The logo loads
     only if `APP_URL` (default `http://localhost:8080`) is reachable from
     the mail client, so keep the server running.
   - If Docker is available: `bin/demo-m1` still passes (it boots the
     production image, which now needs `/app/storage`, and fetches
     `/uploads/og-default.png`, which the middleware order protects).
     State in the PR whether it was run.

10. **cumulus side**, from the cumulus worktree: commit this plan; in
    `docs/issues/m5/README.md` tick `#448` and reword the carry-over line
    under #437 to say that prose-swift got a `storage` volume at
    `/app/storage` with #448 (or #447, whichever merged first) and that
    #450 removes the old `uploads` volume and moves `configure` above
    `FileMiddleware`. Both PR bodies state the `bin/check` result.

## Test Strategy

Swift Testing in prose-swift `AppTests`; Mongo suites carry
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }` and skip cleanly without it; no mocked
driver. Mail goes through `app.cumulus.mail.recording()`. Test files that
import both `Testing` and `CumulusCore` must write `CumulusCore.Attachment`
for the bare type name (Swift Testing has its own `Attachment`); inferred
uses need nothing.

**`EmailSettingsTests`** (no Mongo):
- the defaults are Prose's `structure.sql` defaults;
- `EmailFont`: four cases, each `stack` and `name` exact; `stacksJSON`
  decodes to the same four pairs;
- `emailBranding`: stored values come through; each blank colour gives
  its default; a whitespace-only footer is `nil`; no logo gives `nil`;
- `apply`: every field copied; a blank template and font become
  `minimal` and `system`; an unknown one keeps the stored value and
  `choiceErrors` names it with Rails' sentence; blank social URLs are
  `nil`;
- `socialLinks`: order and labels, blanks left out;
- `Newsletter.emailSettings`: no template uses the site's; an own
  template wins; no preheader uses the site's; an own one wins; accent
  falls back newsletter → site → `#18181b`;
- rendered `NewsletterMailerCampaign` with the branded and the editorial
  template: the set links appear with their labels and hrefs, a blank one
  has no `<a>`, the second cell starts with the `&middot;` span, and with
  no link there is no social table at all; the minimal template never has
  one.

**`AdminNewsletterSettingsTests`** (Mongo, own database, temporary
storage root):
- *storage:* a stored logo's URL answers 200 with `image/png` through the
  app's real middleware; a plain file placed under `public/uploads/` (a
  unique name, created and removed by the test) still answers 200. The
  second case pins the bridge of flag 9 and carries a comment to delete
  it with #450;
- *round trip:* a `SiteSetting` with every email field set and a stored
  logo saves and reads back equal; a document with no `email` key decodes
  to the defaults (insert one through `db.mongo`, the suite's existing
  escape hatch, or save a default site and compare);
- the edit page shows the stored values: each field's value, the two
  selected options, the preview's resolved styles, the fonts JSON
  attribute, `enctype="multipart/form-data"`, and the stored logo's
  `<img>` and "Remove logo" only when there is one;
- an update with every field redirects to
  `/admin/newsletter_settings/edit`, the next page shows "Newsletter
  settings saved.", and the stored document has every value;
- `PUT` and `PATCH` are in the route table and the upload limit is 10 MiB
  (`app.cumulus.routeTable`, as `onlyThePostsRoutesWrite` reads it; the
  entry's `uploadLimit` equals `ByteCount("10mb").value`);
- 422 with the form, the typed values and the message, and nothing
  stored, for each of: template `fancy`; font `comic`; each colour `red`
  (four cases, "Email accent color must be a valid hex color (e.g.
  #1a1a2e)" and its siblings); a preheader of 151 characters (150
  passes); each social field with `javascript:alert(1)` and with
  `ftp://x` (parameterized over the four fields and the two values); a
  social URL with a newline and a second URL after it;
- blank colours are accepted and stored blank;
- the logo: PNG, JPEG, GIF and WebP each store (parameterized), the
  document holds the attachment, and its URL serves the bytes; an SVG, a
  text file renamed `logo.png` and an empty file are each a 422 with
  "Email header logo must be a JPEG, PNG, GIF or WebP image", nothing
  stored, the old logo kept; a second upload replaces the first and the
  first's URL is then a 404; "Remove logo" clears the field and the URL
  is a 404; remove together with a new file keeps the new file; a failed
  validation with "Remove logo" ticked keeps the stored logo on the
  re-rendered page and on disk;
- a writer is sent to `/admin` with "You are not authorized to perform
  this action." from the edit page and from the update, and nothing
  changes; signed out, both redirect to `/admin/session/new`; a multipart
  update with no form token (body built by a `TestBrowser` that has seen
  no page, plus the signed-in cookies) is a 422 and writes nothing.

**`EmailBrandingTests`** (Mongo, same support): save an accent
`#aa3300`, the font `verdana`, the footer "1 Main St" and a logo, then
send through the app's own paths: a subscriber confirmation (the
subscribe form, with a `Host: evil.test` header), a post notification
(the job), a digest (the job) and a newsletter with no template while the
site default is `branded` (send, then `performEnqueued`). Each recorded
HTML body has `#aa3300`, `Verdana, Geneva, sans-serif`, "1 Main St" and
`<img src="http://prose.test/uploads/<key>/original.png"` (the origin the
test app sets as `baseURL`, never `evil.test`). Verdana is used because
its stack has no quote for the template escaping to rewrite. The
newsletter case also asserts the site's preheader. Model the fixtures on
`PostNotificationsTests`, `DigestsTests` and `NewslettersTests`.

**Existing tests that change, and why none is a regression:**
- `AdminPostsTests.onlyThePostsRoutesWrite` — two new write routes exist.
- `AdminLayoutTests` (two documents, `sidebarLinksOnlyWhatIsPorted`) and
  `AdminPostsViewTests` (its whole-document pins) — the admin's sidebar
  has one more link.
- `UnsubscribesTests`, `SubscribersTests` — a changed signature only.

## Non-Goals

- **No `email_provider`, no SendGrid key, no "Email Service" section**,
  no SMTP, no webhook URL box.
- **No `custom_select` component or controller and no
  `color_pair_controller.js`.** #447 ports both for its own page; this
  page uses a native `<select>` and the existing `color-field`
  controller. Swapping the two selects for the custom one after #447
  lands is a follow-up, not part of this issue.
- **No image variants and no `ImageVariant` enum** (#449, #450; #438
  builds them). The logo is the original.
- **No change to `defaultOGImagePath`, `featuredImagePath`, `avatarPath`,
  the seeds' images or `DevUploads`** (#447, #449, #450). No seeded logo.
- **No removal of the `uploads` volume and no move of `configure` above
  `FileMiddleware`** (#450).
- **No new field on the newsletter form** and no template-select card
  script for it (the port's drawer keeps its radios).
- **No logo in the minimal or editorial campaign templates** (Prose has
  none), no social links in the minimal template or in any text part.
- **No change to `SubscriberLabel.colorMessage` or to the newsletter's
  accent message**, though Prose's default hex message differs from the
  label's ("#1a1a2e" against "#6B7280") and `Newsletter` reuses the
  label's. Note it in the PR; fix it separately if wanted.
- **No framework change.** If one seems needed, stop and file it.
- **No general "settings" base type** shared with #447's controller. Two
  controllers of forty lines are cheaper than an abstraction over two
  forms that share one `SiteSetting.current`.
- No cache of the site document (ADR 0068), no orphan sweeper, no EXIF
  stripping of the original.

## Risks

- **#447 runs in parallel on the same model, sidebar and routes.**
  Expected merge points, all small: `SiteSetting.swift` (the `email` line
  sits after `colors`, away from the OG image line #447 rewrites; the
  `validations` body, where the second PR writes `[…] +
  emailValidations`; the header comment), `configure.swift` (the storage
  block, same text), `Dockerfile`, `compose.yaml`, `.gitignore`,
  `.dockerignore`, `README.md`, `routes.swift` (two separate
  `RequireAdmin` groups), `admin_sidebar.html` (Audience here, System
  there), `AdminIcon.swift`, the sidebar pins and
  `onlyThePostsRoutesWrite`, and the test-image and multipart helpers. Two
  declarations of `SiteSetting.validations` in different files do not
  conflict textually and fail only at build: rebuild after every merge of
  master. Regenerate the sidebar pins after the rebase, never by merging
  both sides' lines.
- **Both settings pages save the whole `SiteSetting` document.** Two
  admins saving the two pages in the same second can lose one page's
  change (Rails writes only the changed columns). Accepted for a
  single-admin tool; say so in the PR.
- **The middleware order is read, not run.** If `FileMiddleware` turns
  out not to pass an `/uploads/<key>/…` request on, the storage test of
  step 4 fails at once; the answer then is Open question 1's second
  option, not a workaround.
- **`attach` through an embedded KeyPath is unprobed** (flag 10, step 1).
- **Tests run with the repository as the working directory.** The real
  `configure(root:)` points at `<repo>/storage/`; it creates nothing by
  itself, but an upload or a boot outside development and testing would.
  `SeedsTests.withSeededApp(environment: .production)` switches the
  environment after `configureServices`; it runs commands in process
  without booting today. Step 9's check catches a change in that.
- **Production now needs a writable `/app/storage` for every command but
  `assets`** (ADR 0082 decision 11): `db prepare` in the entrypoint runs
  in the same container, so compose is covered; a host that runs `./App
  routes` or `db seed` as a separate service must mount the volume too.
- **Mail clients fetch the logo from the public site.** In production it
  is served with a one-year immutable cache, which is right because a
  replaced logo gets a new key. A mail already sent keeps pointing at the
  old key, which is purged on replace: old mails then show a broken image
  where Prose's kept blob URLs alive until purge too. Same as Prose;
  noted, not fixed.
- **Tailwind classes new to the port** (`lg:sticky`, `lg:top-20`,
  `file:*`, `max-h-12`) exist only once the stylesheet is rebuilt; the
  manual check needs a rebuilt `tailwind.css`.
- **Linux is not covered by the gate.** The only Linux-specific surface
  here is the image (`install -d`, the volume); `bin/demo-m1` is the
  check when Docker is at hand.

## Open questions

1. **How prose-swift turns storage on before #450** (flag 9). Planned:
   `configure` after `FileMiddleware`, plus a second volume. Alternatives:
   (a) call `configure` before `FileMiddleware` as ADR 0069's sample has
   it and accept that the seeds' images and `bin/demo-m1` break until
   #450; (b) hold #448 and #447 until #450 lands. The plan's choice keeps
   every existing page working and is undone by one moved line.
2. **Enum-typed choices with Draft messages, or string fields with
   `.format` rules** (flag 3)? `Newsletter.template` is the string
   precedent in this repository; the issue sketches the enums. Planned:
   the enums.
3. **Is the "Remove logo" checkbox the wanted control** (flag 6)? Prose
   has none; the acceptance line requires removal.

## Complexity Assessment

**medium** — the label fits, at the top of its band. The feature is one
embedded struct, one two-action controller, one long but copied form, one
copied 93-line script, one small mail component and a signature change at
eight call sites, all on accepted and built framework API. What pushes it
up is being the first prose-swift consumer of storage (the middleware
order, the image and compose files, the test root and image bytes) and
sharing `SiteSetting`, the sidebar and the route pins with #447 in
flight. If #447 merges first, most of that bootstrap disappears and this
is plainly medium; it does not reach high, because nothing here needs a
framework change or a new design.

## Amendment (2026-12-16, owner)

After prose-swift#56 (#447) went up, the owner reaffirmed the 2026-12-15
decision of one `uploads` volume, remounted at `/app/storage` by #450.
#448 therefore adds **no** `storage` volume: `compose.yaml` is unchanged,
and the README drops the text about the volume. The `Dockerfile` takes
#56's lines verbatim, so the two branches share one hunk. The image
creates `/app/storage`, and an upload lives in the container's writable
layer until #450. `configure` stays after `FileMiddleware`, with
`TODO(cumulus#450)` and the pinning test, so #448 alone does not break
the seed images. If #56 merges first, #448 takes #56's `configure` line,
drops `plainUploadsStillServed`, keeps one `TestImages.swift`, and folds
`emailValidations` into any `SiteSetting.validations` that #56 declares.
