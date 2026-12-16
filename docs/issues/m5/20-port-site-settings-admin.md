---
title: "Port: site settings admin — name, appearance, typography, crawlers, OG image, and the Stripe and AI keys"
labels: [complexity:high, area:port, kind:feature]
depends_on: [15-odm-encrypted-fields, 10-core-attachments-and-storage]
---
## Milestone & why now
M5, track B. prose-swift's `SiteSetting` carries only what the public pages
read (`app/models/SiteSetting.swift:8-9`): name, description, theme mode,
typography, colours, `blockCrawlers` and an imported `defaultOGImagePath`.
Nothing edits it; the site name can only change in Rails. Drafts 31 (tiers)
and 39 (AI) read keys this page stores.

Prose's behaviour:
- **Route:** `resource :settings, only: [:edit, :update]` (`routes.rb:130`).
  `SettingsController` permits 28 fields (`admin/settings_controller.rb:8-19`)
  and shares `SiteSettingsResource` (`concerns/admin/site_settings_resource.rb`):
  `SiteSetting.current`, `assign_attributes_ignoring_mask`, save, redirect
  with "Settings saved.", or 422 with the form.
- **Sections** (`admin/settings/edit.html.erb`, 399 lines): general (name,
  description, locale, default OG image upload `:47-56`); appearance
  (background swatch with a live preview, theme mode radios, dark theme
  with three custom colour pickers and a preview, `:60-170`); typography
  (three fonts, three size sliders 0.75–6.0, live preview, `:172-240`);
  search engines (`block_crawlers` toggle); fediverse (`:254-279`);
  payments (Stripe publishable, secret and webhook secret, currency,
  `:281-328`); AI (Claude, Gemini and OpenAI keys, model, image model, max
  tokens, `:330-393`). Links to exports and navigation for admins (`:6-13`).
- **Validations:** fonts in `GOOGLE_FONTS`, sizes 0.75–6.0
  (`site_setting/typography.rb:44-48`); `background_color` and `theme_mode`
  in their tables (`appearance.rb:17-20`); `dark_theme` in `DARK_THEMES`,
  the three dark colours hex only when `custom` (`dark_theme.rb:12-17`);
  `ai_model`, `image_model` in their lists and `ai_max_tokens` 1–16384
  (`ai_configuration.rb:24-26`); `payments_currency` in
  `Currency::NAMES` (`payment_configuration.rb:11`); `site_name` present.
- **Secrets** (`masked_secrets.rb`): the seven keys are encrypted
  (`encrypts`, e.g. `payment_configuration.rb:7-9`), shown as eight bullets
  when set, and a submitted mask leaves the stored key alone; a blank clears
  it.
- **Stimulus:** `custom_select`, `range_slider`, `toggle`, `color_pair`,
  `background_preview`, `typography_preview`, `dark_theme_preview`.
- **Who:** any signed-in user (`base_controller.rb:5`), so a writer can
  read and replace the Stripe and AI keys. Listed as a Prose defect; owner
  decision 2 recommends the fix, and it now leans firmly to "fix" because
  Prose never ran in production.

## App-developer API
App code (prose-swift):
```swift
static let adminSettings = Resource("admin/settings", edit: Admin.SettingsController.edit,
    update: Admin.SettingsController.update)        // inside Group(before: RequireAdmin()) — draft 19

@Model("site_settings")
struct SiteSetting {
    // existing fields, plus:
    @Encrypted var stripeSecretKey: String?          // draft 15's spelling, pending its ADR
    @Encrypted var claudeAPIKey: String?
    var paymentsCurrency = "usd"; var aiModel = "claude-sonnet-4-5-20250929"
    var defaultOGImage: Attachment?                  // draft 10, replaces defaultOGImagePath
}

struct SecretField { static let mask = String(repeating: "•", count: 8) }
mutating func apply(_ form: SiteSetting.Form)        // skips a secret whose value == mask
```
If owner decision 5 moves the keys to environment variables, 15 is not a
dependency, the payments and AI sections show only "configured / not
configured", and `SiteSetting` carries no key.

## Rails analogue / deliberate divergence
`SiteSettingsResource` becomes one controller and an `apply(_:)` that knows
the mask. Divergences:
- admin-only (`RequireAdmin`, Prose's `require_admin`), fixing the defect;
- `locale` is dropped: no i18n (PRD §8 Q3) unless decision 1 keeps `es`;
- the fediverse section is not here: 46 adds it with the ActivityPub key;
- the export and navigation links appear once 43 and 19 exist.

## Acceptance Criteria
- [ ] `/admin/settings` renders every kept section with the stored values.
      A writer is redirected with the not-authorized alert on edit and
      update; signed out redirects to sign-in. Tests.
- [ ] Update saves every field and redirects with "Settings saved."; each
      validation above has a failing case answering 422 with the form and
      its error (a blank name, a font outside the list, size 0.5 and 6.5,
      an unknown background, `custom` with `#12345`, `ai_max_tokens` 0 and
      16385, currency `xyz`). Tests.
- [ ] A dark colour that is not hex is accepted when the theme is not
      `custom`, as Prose does. Test.
- [ ] Secrets: a set key renders as eight bullets in a `type="password"`
      field and its value never appears in the HTML. Submitting the mask
      keeps the stored key; a blank clears it; a new value replaces it.
      Stored values are encrypted at rest (a raw read of the document shows
      no plaintext). Tests.
- [ ] The default OG image: uploading a JPEG, PNG, GIF or WebP stores it
      and the public pages' meta tags use its URL; another content type
      (an SVG included) is refused with an error. Tests.
- [ ] `blockCrawlers` changes `/robots.txt` on the next request. Test.
- [ ] The public layout reflects a saved font, size, background or theme
      mode on the next request (no cache). Test.
- [ ] The seven Stimulus controllers are ported; the previews update
      without a request. Manual check, recorded in the PR.
- [ ] The sidebar gains "Settings" under System (admins only here).

## Tests
prose-swift `AppTests` against a real Mongo through `AdminBrowser`;
`ThemeHelperTests` for the render side.

## Out of scope
- Newsletter settings and email branding (21).
- ActivityPub fields and key generation (46).
- Using the Stripe or AI keys (30–33, 39, 40).
- `locale` and the Spanish UI (owner decision 1).
