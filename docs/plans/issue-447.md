# Issue #447: Port: site settings admin — name, appearance, typography, crawlers, OG image, currency and AI models

Planned 2026-12-16 against cumulus `977ea6b` (master, has #437), prose-swift
`f1b54a0` (origin/master, has #444 and #446; branch `issue-447-site-settings`)
and prose-rails `c176ff7`. Everything below was read from those trees. One
thing was run: the template shapes under "Probed" were compiled with a
`cumulus-template-compiler` binary. Nothing else was built; claims that need
a build are marked **unprobed**.

## Understanding

Give prose-swift the page Prose has at `/admin/settings/edit`: one form that
edits the single `site_settings` document (name, description, default OG
image, background, theme mode, dark theme, typography, crawler blocking,
currency, AI models), for admins only, with Prose's seven Stimulus
controllers driving the previews. The Stripe and AI keys are not stored or
edited: each of those two sections shows whether its environment variables
are set.

**Where the code goes.** All Swift, templates, JavaScript and tests land in
**prose-swift**, worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-447` (branch
`issue-447-site-settings`). It builds against `../cumulus`
(`/Users/nwwatson/Projects/full-stack-vapor/cumulus`, master), read-only
for this issue. Never touch
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift`. The cumulus side is
the ledger tick and this file, from the cumulus worktree.

**The Rails source** is `/Users/nwwatson/Projects/full-stack-vapor/prose-rails`.

### Two things the owner must decide before step 1 (the plan has a default for each)

This is the first prose-swift change that calls
`app.cumulus.attachments.configure` (#448 does the same in parallel). An
upload route with no `configure` refuses to boot outside development and
testing (`AttachmentError.uploadRouteWithoutStorage`), so the call cannot be
left to #450. Making it has two effects the issue does not mention:

1. **Every existing `/uploads/<name>` URL becomes a 404.**
   `AttachmentMiddleware` owns the `/uploads/` prefix and never falls
   through (ADR 0069 decision 7;
   `Sources/CumulusCore/Storage/AttachmentMiddleware.swift`: a path that is
   not `/uploads/<32 hex>/<name>.<ext>` returns 404 before `FileMiddleware`
   runs). prose-swift's seeds still point at static files there: three
   avatars (`Identity.avatarPath`, #449), the featured image
   (`Post.featuredImagePath`, #450) and one inline body image
   (`/uploads/inline-diagram.png`, owned by no open issue). After this PR
   those images are broken in a seeded development site until #449 and
   #450 land, and `bin/demo-m1:265` (`route /uploads/og-default.png 200`)
   fails. No `AppTests` case requests a static `/uploads/` file, so
   `bin/check` stays green.
   - **Default (planned):** accept it. The PR body and the README say which
     seeded images are not served and which issue restores each; the demo
     row goes. It adds no code that #449/#450 would delete.
   - Alternative A: move the static seed files off the `/uploads/` prefix
     first (a prefix change in `DevUploads`, `seeds.swift`, the
     `Dockerfile`, `compose.yaml`, `bin/demo-m1` and `SeedsTests`), all of
     which #449/#450 then remove.
   - Alternative B: merge this PR only after #449 and #450 (both blocked by
     #438).
   This is a sequencing fault in the ledger, not a framework gap: ADR 0069
   decision 10 assumed draft 23 replaces every path field at once, while
   drafts 20 and 21 depend only on #437.
2. **Production needs a writable storage root now.** Outside development
   and testing, boot makes `<root>/public`, `private` and `tmp/uploads` and
   writes a probe file, or throws `AttachmentError.rootNotWritable` (ADR
   0082 decision 11), for every command but `assets build`. The image's
   `/app` is root-owned and the app runs as uid 1000 (`Dockerfile`), so the
   container would stop at boot (read from the `Dockerfile`, not run).
   - **Default (planned):** one `Dockerfile` line makes `/app/storage`
     owned by uid 1000. The `uploads` volume is **not** moved (that is
     #450's, and cannot move earlier: the seeds still copy into
     `public/uploads/`). So an uploaded OG image lives in the container's
     writable layer and is lost when the container is replaced, until #450
     mounts the volume there. prose-swift has no production deploy before
     #477.
   - Alternative: #450 lands its volume move first.

If the owner picks an alternative, stop and re-plan steps 1 and 9.

### Prose behaviour planned against (read from the Rails files)

- **Routes** (`config/routes.rb:130`): `resource :settings, only: [:edit,
  :update]` under `namespace :admin`: `GET /admin/settings/edit`, `PATCH`
  and `PUT /admin/settings`.
- **Controller** (`admin/settings_controller.rb`,
  `concerns/admin/site_settings_resource.rb`): `SiteSetting.current`
  (`first_or_create!`), assign, `save`; redirect to the edit page with
  "Settings saved." (`flash.admin.settings.saved`), or re-render `edit`
  with 422. Rails assigns only the parameters sent; the port's form type is
  applied whole (ADR 0027), so every field is always sent.
- **Validations and their full messages**, in Rails' order (concern include
  order in `site_setting.rb`, `site_name` last):
  - fonts in `GOOGLE_FONTS` (`typography.rb:44`): "Heading font is not
    included in the list", "Subtitle font …", "Body font …";
  - sizes 0.75 to 6.0 inclusive (`typography.rb:46-47`): "Heading font size
    must be greater than or equal to 0.75", "… must be less than or equal
    to 6.0" (same for "Subtitle font size", "Body font size");
  - `background_color` in `BACKGROUND_COLORS` (`appearance.rb:18`):
    "Background color is not included in the list";
  - `theme_mode` in `light`, `dark`, `visitor_choice` (`appearance.rb:19`);
  - `dark_theme` in `DARK_THEMES` (`dark_theme.rb:13`): "Dark theme is not
    included in the list";
  - only when `dark_theme == "custom"`, each of the three colours matches
    `\A#[0-9a-fA-F]{6}\z` (`hex_color_validator.rb`): "Dark bg color must
    be a valid hex color (e.g. #1a1a2e)", "Dark text color …", "Dark accent
    color …";
  - `ai_model` in `AI_MODELS`, blank allowed: "Ai model is not included in
    the list"; `ai_max_tokens` an integer, > 0 and <= 16384, nil allowed:
    "Ai max tokens must be greater than 0", "Ai max tokens must be less
    than or equal to 16384"; `image_model` in `IMAGE_MODELS.keys`, blank
    allowed: "Image model is not included in the list"
    (`ai_configuration.rb:24-26`);
  - `payments_currency` in `Currency::NAMES` (usd, eur, gbp, cad, aud),
    blank allowed: "Payments currency is not included in the list"
    (`payment_configuration.rb:11`, `currency.rb`);
  - "Site name can't be blank" (`site_setting.rb:16`).
- **Tables.** `GOOGLE_FONTS` is the 25 fonts in `typography.rb:4-34` in
  that order. `BACKGROUND_COLORS` names: Cream, Snow White, Warm Gray, Cool
  Gray, Soft Linen, Pale Sage, Pale Lavender, Soft Blue (keys and hexes are
  already in `SiteSetting+Theme.swift`). `DARK_THEMES` names: Midnight,
  Charcoal, Ocean, Forest, Custom. `AI_MODELS`:
  `claude-sonnet-4-5-20250929`, `claude-haiku-4-5-20251001`,
  `claude-opus-4-20250514`. `IMAGE_MODELS`: `imagen-4.0-generate-001`,
  `imagen-4.0-fast-generate-001`, `imagen-4.0-ultra-generate-001` (gemini);
  `gpt-image-1`, `gpt-image-1-mini`, `dall-e-3` (openai). Currency select
  labels are `"USD ($)"`, `"EUR (€)"`, `"GBP (£)"`, `"CAD ($)"`, `"AUD ($)"`.
  Column defaults (`db/structure.sql`): `ai_model`
  `claude-sonnet-4-5-20250929`, `ai_max_tokens` 4096, `image_model`
  `imagen-4.0-generate-001`, `payments_currency` `usd`.
- **View** (`admin/settings/edit.html.erb`, strings in
  `config/locales/en.yml:727-806`): title "Settings — <site name>", `<h1>`
  "Site Settings", the subtitle, two admin-only links (exports,
  navigation), the error block (`"N error(s) prevented settings from being
  saved:"`, `pluralize`, no wrapper margin), then the sections in this
  order: name, description, (language), OG image, Appearance, Theme Mode,
  Dark Theme, Typography, Search Engines, (Fediverse), Payment
  Configuration, AI Configuration, "Save settings".
- **Partials:** `shared/_custom_select` (a visually hidden `<select>` in
  `<div class="sr-only" aria-hidden="true">`, a trigger button and an empty
  `<ul role="listbox">` the controller fills), `shared/_range_slider`,
  `shared/_toggle` (a `role="switch"` button, a hidden checkbox, a label
  that toggles).
- **Stimulus:** `custom_select` (imports `lib/dom`, `lib/click_outside`,
  `lib/listbox`), `range_slider`, `toggle`, `color_pair` (dispatches
  `color-pair:change`), `background_preview`, `typography_preview` (adds a
  Google Fonts `<link>` per font), `dark_theme_preview`.
- **OG image:** `has_one_attached :default_og_image`; the meta tag helpers
  use the original through `rails_storage_proxy_url`
  (`site_helper.rb:12-16`, `meta_tags_helper.rb:17,36,48`): no variant, so
  nothing here needs #438.
- **Sidebar** (`layouts/_admin_sidebar_content.html.erb:64`): "Settings",
  icon `cog`, in System, before Navigation.

### Deliberate differences from Prose

Settled by the issue: admin-only; no key fields, no mask, no encrypted
field; no `locale`; no fediverse section; the exports link waits for #470.
Added by this plan:

- **An unknown `themeMode` is a 400**, not a 422: `SiteSetting.themeMode`
  is the `ThemeMode` enum, so the form type's field is the enum and a value
  that does not decode is `FormError.invalid` before the model exists (the
  #446 precedent for `location`). Only a hand-made request sends one. The
  radio values are the enum's raw values (`visitorChoice`, not
  `visitor_choice`), as the public layout's `data-theme-mode` already is.
- **A non-number size or a non-integer `aiMaxTokens` is a 400** for the same
  reason (`Double`, `Int?`).
- **A refused image reports alone.** `attach` throws before `save` runs
  (ADR 0069 decision 9), so other validation errors show only once the
  file is acceptable.
- **Only raster images** (JPEG, PNG, GIF, WebP by their bytes); Prose
  stores anything (ADR 0069 decision 8).
- **After a refused save the sidebar keeps the stored site name**; Rails'
  memoized `SiteSetting.current` shows the unsaved one.
- **Error messages are Rails' full messages word for word**, added as base
  messages (see step 2): the fields live in embedded documents, and the
  framework's humanizer would print "Typography heading font …".
- **The colour picker has no `name`**; only the hex text field is
  submitted (Rails gives both the same name and the text field wins).
- **Payments and AI section text** is the port's own (the keys come from
  the environment); the strings are fixed in step 5.

## Milestone

M5 (epic #22), track B, admin parity. The Prose need: Prose's admin has a
Settings page that is the only way to change the site name, look and
crawler policy; in the port nothing writes `site_settings` but the seeds.
Drafts 31 (#458, tiers) and 39 (#466, AI chat) read the currency and model
fields this page stores.

## ADR Coverage

**No new app-developer-facing framework API.** Everything used is accepted
and built: ADR 0010 (routes, `BeforeFilter`), ADR 0027 (`Resource`,
`FormOutcome`, form types, `_method`), ADR 0026 (validations, `.custom`),
ADR 0069 with 0079 and 0082 (`acceptingUploads(upTo:)`, `UploadedFile`,
`Attachment`, `attach(_:to:of:save:)`, `configure(root:)`,
`configureTemporaryRoot()`, `TestBrowser.multipart`), ADR 0068 (no cache).
ADR 0075 is not used: no rich text here. No `/design-api` stop.

## Framework Gaps

**None blocks.** One is filed and not worked around:

- **`RenderedForm` cannot read an upload form** (non-blocking). It throws
  for `enctype="multipart/form-data"` and for a named `<input
  type="file">` (`Sources/CumulusTesting/RenderedForm.swift`, documented as
  deliberate; no ADR asks for more). So the render → `RenderedForm` →
  `decode(Draft)` → `unsetFields` round trip the other admin suites use is
  unavailable for this form and for #448-#450's. File it in
  `nwwatson/cumulus` (`kind:gap`, `area:testing`, M5; the owner decides
  whether it needs an extends-record) before step 8 and name it in the PR.
  Until it lands, `AdminSettingsTests` pins the field names with a plain
  list (Test Strategy); when it lands, that test becomes a `RenderedForm`
  round trip.

Not gaps (settled): test images are the app's own (ADR 0082 decision 10:
`TestImages` is `package`); `Attachment` has no public initializer (tests
decode one).

## Files to Touch

Paths are in `prose-swift-447` unless they start with `cumulus:`.

**New: app**

- `app/config/admin_settings_routes.swift` — `Routes.adminSettings`.
- `app/config/IntegrationKeys.swift` — `struct IntegrationKeys` (five
  `Bool`s: which variables are set, never their values),
  `Application.integrationKeys`, `configureIntegrationKeys(_:environment:)`.
- `app/controllers/admin/SettingsController.swift` —
  `Admin.SettingsController`: `edit`, `update`.
- `app/models/SiteSetting+Form.swift` — `SiteSetting.Form` (the issue's
  name for the form type) and `apply(_:)`.
- `app/models/SiteSetting+Validations.swift` — `siteRules` and
  `validations`.
- `app/models/SiteSetting+AI.swift` — `aiModels`, `imageModels`,
  `ImageProvider`, `imageProvider`.
- `app/models/Currency.swift` — the five codes, names and symbols, and the
  select label. Not `format` (tiers, #458).
- `app/helpers/SelectOption.swift` — `struct SelectOption { value, label,
  color: String? }`, what one `<option>` shows.
- `app/views/admin/settings/edit.html` — the page (`AdminSettingsEdit`).
- `app/views/components/admin/custom_select.html` — `AdminCustomSelect`
  (`children: Slot`): Prose's wrapper, trigger and listbox around the
  caller's `<select>`.
- `app/views/components/admin/range_slider.html` — `AdminRangeSlider`.
- `app/views/components/admin/toggle.html` — `AdminToggle`.
- `app/views/components/admin/color_pair.html` — `AdminColorPair`.
- `app/javascript/controllers/{custom_select,range_slider,toggle,color_pair,background_preview,typography_preview,dark_theme_preview}_controller.js`
  — Prose's seven files, byte for byte. Their `lib/` imports (`dom`,
  `click_outside`, `listbox`) are already in the port and identical to
  Prose's (`diff -q`, 2026-12-16).

**Changed: app**

- `app/models/SiteSetting.swift` — replace `defaultOGImagePath` with
  `defaultOGImage: Attachment?`; add `paymentsCurrency`, `aiModel`,
  `imageModel`, `aiMaxTokens`; `import CumulusCore`; `unsavedDefault`; the
  doc comment that says AI and Stripe columns are dropped.
- `app/models/SiteSetting+Theme.swift` — ordered tables the selects need:
  `Typography.googleFonts`, `Colors.backgroundOptions`,
  `Colors.darkThemeOptions` (the dictionaries stay; the layout reads them).
- `app/config/configure.swift` — `attachments.configure(root:)` before
  `FileMiddleware`; `configureIntegrationKeys(app)` before the routes.
- `app/config/routes.swift` — one `Group(before: RequireAdmin())` with
  `adminSettings`, after the navigation group.
- `app/helpers/AdminIcon.swift` — `case cog`, placed before `case key`.
- `app/views/components/admin_sidebar.html` — "Settings" in System, inside
  the admin-only block, before "Navigation".
- `app/views/components/index_meta_tags.html`,
  `app/views/components/page_meta_tags.html` — read
  `site.defaultOGImage?.url`.
- `app/views/posts/show.html` — pass
  `Current.site.value.defaultOGImage?.url.description` as
  `defaultImagePath` (`post_meta_tags.html` is not changed: #450 owns it).
- `app/seeds/DevData.swift` — the seeded site no longer names an OG image.
- `app/seeds/DevUploads.swift` — doc comment only (the files are no longer
  served; `defaultOGImage` stays for #450).
- `Dockerfile` — `RUN install -d -o 1000 -g 1000 /app/storage` and its
  comment.
- `bin/demo-m1` — drop the `/uploads/og-default.png` row (line 265); add a
  `touch storage/x` writable check beside line 152.
- `.gitignore`, `.dockerignore` — `storage/`.
- `README.md` — a "Settings" entry in the admin section (who may use it,
  the differences above, the five variable names, the upload rules); the
  Seeds section (which images are not served, and until when); Deploy
  (`/app/storage`, not yet on a volume).

**New: tests**

- `Tests/AppTests/Support/AdminSettingsTestDatabase.swift` — database
  `prose_swift_admin_settings_test`, the `AdminCategoriesTestDatabase`
  shape plus a temporary storage root and fixed integration keys.
- `Tests/AppTests/Support/TestImages.swift` — four tiny valid images and an
  SVG as `[UInt8]`, and `attachment(key:)`, a decoded
  `CumulusCore.Attachment` for view tests.
- `Tests/AppTests/AdminSettingsTests.swift`,
  `Tests/AppTests/SiteSettingValidationTests.swift`,
  `Tests/AppTests/IntegrationKeysTests.swift` — Test Strategy.

**Changed: tests**

- `Tests/AppTests/Support/Fixtures.swift` — `siteSetting(…)` drops
  `defaultOGImagePath: nil`.
- `Tests/AppTests/PostsViewTests.swift` (lines 56, 66, 70) and
  `Tests/AppTests/PageMetaTagsTests.swift` (lines 43, 58, 62) — set
  `site.defaultOGImage = TestImages.attachment(…)` and expect
  `https://example.test/uploads/<key>/original.png`. `PostsViewTests:155`
  (a `defaultImagePath:` string) is unchanged.
- `Tests/AppTests/SeedsTests.swift` — line 265 expects
  `site.defaultOGImage == nil`; line 289 goes; `paths.count >= 6` becomes
  `>= 5`.
- `Tests/AppTests/ThemeHelperTests.swift` — the ordered tables.
- `Tests/AppTests/AdminLayoutTests.swift` — both whole-sidebar pins, the
  href list (`"/admin/settings/edit"` before `"/admin/navigation"`), and
  the writer test.
- `Tests/AppTests/AdminPostsViewTests.swift` — its whole-sidebar pins.
- `Tests/AppTests/AdminPostsTests.swift` — `onlyThePostsRoutesWrite` gains
  `"PATCH /admin/settings"`, `"PUT /admin/settings"` after the
  `navigation_order` rows (copy the rows from the failure output: the
  order is registration order).
- `Tests/AppTests/AppTests.swift` — the importmap key list gains the seven
  `controllers/…_controller` keys.

**cumulus**

- `cumulus:docs/issues/m5/README.md` — tick `#447
  (20-port-site-settings-admin)` with the prose-swift PR number; add
  unticked lines for what this PR leaves: under #450, "seeds store
  `og-default.png` as `SiteSetting.defaultOGImage` (left nil by #447)";
  one for the seeded inline image at `/uploads/inline-diagram.png`, which
  no issue owns; and the `RenderedForm` gap issue once filed.
- `cumulus:docs/plans/issue-447.md` — this file.

## Order of Operations

0. **Setup.** In `prose-swift-447`: confirm the branch and that
   `git -C ../cumulus log --oneline -1` is `977ea6b` or later (do not move
   the shared checkout). The private Mongo is the running container
   `mongo-447` on port 27037; every test command sets
   `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27037/prose_swift_test`
   (the suites derive their own database names from it). The worktree has
   no `app/assets/builds/tailwind.css` (git-ignored); copy it from a
   sibling worktree that built one, or build it, before judging a run.
   Record the baseline: run the gate (step 10's command) before any edit.

1. **Storage.** In `configureServices`, directly before the
   `FileMiddleware` line, exactly (so #448 writes the same lines and the
   second PR to merge keeps the first's):

   ```swift
   // Disk storage for uploaded images (cumulus ADR 0069): originals under
   // storage/public/, served at /uploads/<key>/…, which this call takes
   // over from FileMiddleware. Before FileMiddleware and the routes.
   try app.cumulus.attachments.configure(root: app.directory.workingDirectory + "storage/")
   ```

   No `variants:` (no `ImageVariant` yet; #449/#450 change the call). Add
   `storage/` to `.gitignore` and `.dockerignore`, and the `Dockerfile`
   line after the `public/uploads` one. Verify: `swift build`; the existing
   suites still pass (none requests a static `/uploads/` file).

2. **Model.**
   - `SiteSetting.swift`: in one block right after `blockCrawlers`
     (replacing the `defaultOGImagePath` lines), so #448's `email` field
     merges cleanly beside it:

     ```swift
     /// Rails `has_one_attached :default_og_image` (cumulus ADR 0069).
     var defaultOGImage: Attachment?
     /// Rails `payments_currency`; a key of ``Currency``.
     var paymentsCurrency = "usd"
     /// Rails `ai_model`, `image_model`, `ai_max_tokens`.
     var aiModel = "claude-sonnet-4-5-20250929"
     var imageModel = "imagen-4.0-generate-001"
     var aiMaxTokens: Int?
     ```

     `aiMaxTokens` has no declared default (the issue's sketch): a declared
     default would come back whenever the key is absent, and whether a
     saved `nil` writes the key is **unprobed**. `unsavedDefault(now:)`
     passes `aiMaxTokens: 4096`, Rails' column default for a new row.
     Declared defaults apply to stored documents that lack the keys
     (`@Model`), so nothing is backfilled; a stored `defaultOGImagePath`
     key is ignored and dropped by the next save.
   - `SiteSetting+Theme.swift`: `Typography.googleFonts: [String]` (the 25
     in Rails' order), `Colors.backgroundOptions: [SelectOption]` (value
     the key, label the name, `color` the hex) and
     `Colors.darkThemeOptions: [SelectOption]` (five, `custom` last).
   - `SiteSetting+AI.swift`, `Currency.swift`: the tables in Understanding.
     `imageProvider` is Rails `image_model_provider`: the stored model's
     provider, the first model's when it is blank or unknown.
   - `SiteSetting+Validations.swift`:

     ```swift
     extension SiteSetting {
         static var validations: [ValidationRule<SiteSetting>] { siteRules }
         /// The rules of Prose's Typography, Appearance, DarkTheme,
         /// AiConfiguration and PaymentConfiguration concerns, then
         /// `validates :site_name, presence: true`, in Rails' order.
         static var siteRules: [ValidationRule<SiteSetting>] { … }
     }
     ```

     (`validations` is one line so #448 appends `+ emailRules`.) One
     `.custom` rule per Rails validation, each adding Rails' full message
     with `errors.add(base:)`. Sizes use `(0.75...6.0).contains(size)`, so
     NaN is refused; pick the message by `size < 0.75` or not. Blank
     `aiModel`, `imageModel` and `paymentsCurrency` and a `nil`
     `aiMaxTokens` pass (Rails `allow_blank`, `allow_nil`). The hex rule
     runs only when `colors.darkTheme == "custom"` and is
     `ThemeStyles.hex(value, else: "") == value` or an equivalent
     seven-scalar check, never a `Character` scan.
     Check that the three other writers still pass: `SiteSetting.current`
     creates `unsavedDefault` (valid); the seeds and fixtures use
     `firstOrInsert`/`insert`, which run no validations.
   - `SiteSetting+Form.swift`:

     ```swift
     extension SiteSetting {
         /// What the settings form may set. Rails analogue:
         /// `site_setting_params` (`admin/settings_controller.rb:8-19`)
         /// minus the seven keys, `locale` and the two ActivityPub fields.
         struct Form: Decodable, Sendable {
             var name: String
             var description: String
             var defaultOGImage: UploadedFile?
             var background: String
             var themeMode: ThemeMode
             var darkTheme: String
             var darkBackground: String
             var darkText: String
             var darkAccent: String
             var headingFont: String
             var subtitleFont: String
             var bodyFont: String
             var headingFontSize: Double
             var subtitleFontSize: Double
             var bodyFontSize: Double
             var blockCrawlers: Bool
             var paymentsCurrency: String
             var aiModel: String
             var imageModel: String
             var aiMaxTokens: Int?
         }
         /// Every field but the image, which `attach` sets.
         mutating func apply(_ form: Form)
     }
     ```

     Nothing is trimmed (Rails does not strip these).
   - Update the call sites: `Fixtures.siteSetting`, `DevData` (drop the
     argument), the two meta tag components (`@if let image =
     site.defaultOGImage { … content="{ baseURL }{ image.url }" }`, and
     `site.defaultOGImage == nil` for the card type), `posts/show.html`,
     and the test lines listed above. `TestImages.attachment(key:)` decodes
     `{"key":"<32 hex>","filename":"og.png","contentType":"image/png","byteSize":1}`
     with `JSONDecoder` into `CumulusCore.Attachment` (write the module
     name: Swift Testing has its own `Attachment`).

   Verify: `SiteSettingValidationTests`, `ThemeHelperTests`,
   `PostsViewTests`, `PageMetaTagsTests`, `SeedsTests`.

3. **Integration keys.** `IntegrationKeys.swift`, the
   `WebhookSignatures.swift` pattern:

   ```swift
   /// Which third-party keys the environment has: presence only, never a
   /// value, so nothing here can reach a page. Owner decision 5
   /// (2026-12-15): the keys are environment variables, not settings.
   struct IntegrationKeys: Sendable, Equatable {
       var stripeSecret = false       // STRIPE_SECRET_KEY
       var stripePublishable = false  // STRIPE_PUBLISHABLE_KEY
       var anthropic = false          // ANTHROPIC_API_KEY
       var gemini = false             // GEMINI_API_KEY
       var openAI = false             // OPENAI_API_KEY
   }
   func configureIntegrationKeys(
       _ app: Application, environment: (String) -> String? = { Environment.get($0) })
   ```

   A variable counts as set when `setting(_:in:)` (already in
   `configure.swift`) returns non-nil: unset, empty and blank are "not
   set". `Application.integrationKeys` reads storage and traps when
   `configureIntegrationKeys` never ran, as `webhookSignatures` does. Call
   it in `configureServices` beside `configureWebhooks`. Verify:
   `IntegrationKeysTests`.

4. **Route and controller.**

   ```swift
   extension Routes {
       /// `GET /admin/settings/edit`, `PATCH` and `PUT /admin/settings`.
       /// Rails analogue: `resource :settings, only: [:edit, :update]`.
       /// Admin-only (owner decision 2, 2026-12-15), unlike Prose.
       /// Multipart for the default OG image.
       static let adminSettings = Resource(
           "settings", in: admin, edit: Admin.SettingsController.edit,
           update: Admin.SettingsController.update
       ).acceptingUploads(upTo: "10mb")
   }
   ```

   (`in: admin`, the house spelling, gives the issue's `admin/settings`.)
   In `Routes.body`, after the navigation group:

   ```swift
   // Rails `resource :settings`, behind `require_admin` (cumulus#447).
   Group(before: RequireAdmin()) {
       adminSettings
   }
   ```

   Controller:

   ```swift
   func edit(_ req: Request) async throws -> some AsyncResponseEncodable
   func update(_ req: Request) async throws -> FormOutcome {
       var site = try await SiteSetting.current(on: req.db)
       let form = try req.form(SiteSetting.Form.self)
       site.apply(form)
       do {
           try await req.attachments.attach(form.defaultOGImage, to: \.defaultOGImage, of: &site) {
               try await $0.save(on: req.db)
           }
       } catch let failed as ValidationFailed<SiteSetting> {
           return .invalid(render(/* the page with `site` and failed.errors.fullMessages */))
       }
       return .redirect(to: Routes.adminSettings.editPath(), notice: "Settings saved.")
   }
   ```

   `edit` renders `Current.site.value` (`LoadAdminSite` stored or created
   it: a user exists). Both pass `req.application.integrationKeys` and the
   webhook URL `req.application.cumulus.baseURL.origin + "/webhooks/stripe"`
   (a literal with `TODO(cumulus#460)`: the route does not exist yet).
   **Unprobed** (needs the build): that `Resource` infers its controller
   from these method references with `in: admin` and the modifier chained.
   A failure that is not a spelling fix is a framework gap: stop and file.

5. **Components and the page.** Field `name`s and `id`s are the `Form`'s
   property names. The input and button class strings are Prose's
   `admin_input_classes` and `admin_button_classes(variant: :primary)`
   (already written out in `category_fields.html`).
   - `AdminCustomSelect(children: Slot)`: `<div
     data-controller="custom-select" class="relative mt-2">`, the `sr-only`
     wrapper with `@children`, the trigger button and the empty `<ul>`,
     copied from `shared/_custom_select.html.erb`. Each caller writes its
     own `<select … data-custom-select-target="select">` with its extra
     `data-` attributes and `<option value={ … } @if … {selected }>`;
     background options also carry `data-color={ hex }`.
   - `AdminRangeSlider(name: String, label: String, value: Double,
     previewTarget: String)`: Prose's partial with `min="0.75" max="6"
     step="0.125"`, suffix `rem`, `data-action="input->range-slider#updateDisplay
     input->typography-preview#update"` and
     `data-typography-preview-target={ previewTarget }`.
   - `AdminToggle(name: String, label: String, description: String,
     checked: Bool)`: Prose's partial; the checkbox is the hidden `0` then
     `<input type="checkbox" class="hidden" value="1"
     data-toggle-target="checkbox" @if checked {checked }>`.
   - `AdminColorPair(name: String, label: String, value: String,
     previewTarget: String)`: the nameless `<input type="color"
     data-dark-theme-preview-target={ previewTarget }
     data-color-pair-target="color" data-action="input->color-pair#fromColor">`
     and the named text field (`data-color-pair-target="text"
     data-action="input->color-pair#fromText"`).
   - `edit.html`: `<form id="settings_form" class="mt-8 space-y-6" action={
     Routes.adminSettings.path() } method="post"
     enctype="multipart/form-data">`, `{ context.csrfTokenField }`,
     `_method=patch`. The error block is written here (heading `"\(n)
     error\(n == 1 ? "" : "s") prevented settings from being saved:"`, no
     `mb-6`); the shared `FormErrors` is not changed. Top links: only
     "Manage header, footer and social links →" to
     `Routes.adminNavigation.path()`; the exports link is a
     `TODO(cumulus#470)` comment. The two JSON `data-…-value` attributes
     are built in Swift with `JSONEncoder` and `.sortedKeys` (the
     `ChartJSON` precedent). The OG block shows `<img src={ image.url }
     class="max-h-48 rounded-md">` when one is stored, then `<input
     type="file" name="defaultOGImage" accept="image/*">`.
   - Payments section, the port's text: description "Connect Stripe to
     accept paid memberships. The keys are read from the environment, not
     stored here."; a line `<p data-testid="stripe-keys">`
     "`STRIPE_SECRET_KEY` and `STRIPE_PUBLISHABLE_KEY`: Configured" or "…:
     Not configured" (Configured only when both are set, Prose's
     `payments_configured?`); Prose's "Webhook URL:" line with the URL in
     `<code>`, and "Set `STRIPE_WEBHOOK_SECRET` to the endpoint's signing
     secret."; the currency select.
   - AI section: description "AI features use keys read from the
     environment, not stored here."; `<p data-testid="anthropic-key">`
     "`ANTHROPIC_API_KEY`: Configured|Not configured"; `<p
     data-testid="image-key">` naming the **stored** image model's
     variable (`GEMINI_API_KEY` or `OPENAI_API_KEY`) with that variable's
     own state. Each line states only whether the variables it names are
     set. Then the two model selects (Prose's help under the image model)
     and the `aiMaxTokens` number field (`min="256" max="16384"
     step="256"`, Prose's help).

   **Probed** with the template compiler (2026-12-16, the binary in
   `prose-swift-457/.build/out/Products/Debug/`): a form with
   `enctype="multipart/form-data"` and a file input; `style="background-color:
   { … };"`; a static `onclick="return false;"`; `<option value={ … } @if
   … {selected }>`; a `Double` and an `Int?` in `value={ … }`; `@if …
   {checked }` on a radio; a ternary in `aria-checked` and inside `class`;
   a JSON string in a `data-` attribute (escaped). All compile; the Swift
   type check of the generated file is unprobed, and `HTMLBuffer` has
   `CustomStringConvertible` and optional overloads for both `escaped` and
   `text`.

6. **Stimulus.** Copy the seven controllers from
   `prose-rails/app/javascript/controllers/` unchanged. `pinAll` and
   `eagerLoadControllersFrom` pick them up; add the seven keys to
   `AppTests`' importmap list. `color_field_controller.js` (labels) stays.

7. **Sidebar.** `AdminIcon.cog` with Rails' two `<path>`s
   (`admin_helper.rb:20`); in `admin_sidebar.html`, inside the existing
   `@if Current.user.value.role == .admin` block and before Navigation:
   `<AdminNavLink label="Settings" path={
   Routes.adminSettings.editPath().description } icon={ .cog } />`.
   Regenerate the whole-sidebar pins from rendered output; update the href
   list and the writer test.

8. **`AdminSettingsTests`**, after filing the `RenderedForm` gap.

9. **README, `bin/demo-m1`.** Then, with Docker, run `bin/demo-m1` once:
   it is the only proof that the production image boots with storage
   configured. If it cannot run in the session, say so in the PR body.

10. **Gate.**

    ```
    /Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh issue-447 \
      env CUMULUS_TEST_MONGO_URL=mongodb://localhost:27037/prose_swift_test bin/check
    ```

    Afterwards `git status` must show no `storage/` directory in the
    worktree's index and no file under `storage/` written by a test.

11. **Linux.** New POSIX-backed storage calls run in tests and new files
    are added: in a `swift:6.2-noble` container on its native filesystem (a
    `git archive` of both repos side by side), run `swift build
    --build-tests` and `swift test --filter
    "AdminSettingsTests|SiteSettingValidationTests|IntegrationKeysTests"`
    with a Mongo the container can reach.

12. **Manual check, recorded in the prose-swift PR body** (`cumulus dev`,
    signed in as the seeded admin, browser named): each custom select
    opens, picks by mouse and keyboard and closes on Escape and outside
    click; the background preview follows the select; choosing "Custom"
    shows the three colour pairs, the picker and the text field follow each
    other and the dark preview follows both; each font select and slider
    changes the typography preview and the slider's value label; the
    crawler toggle flips; saving redirects with "Settings saved." and `/`
    shows the new font, size, background and theme. Note that the body-size
    slider snaps the stored 1.13 to 1.125 on load (step 0.125), as Prose's
    does. Upload a JPEG and view source on `/` for `og:image`. With the
    seeded writer: no "Settings" link, and the page redirects to `/admin`
    with the alert.

13. **PRs.** prose-swift PR from `issue-447-site-settings` (gate result,
    manual check, the two owner decisions and what they leave broken, the
    differences from Prose). Cumulus PR: this plan and the ledger lines,
    `Closes #447`. Rebase the prose-swift branch on origin/master last.

## Test Strategy

Swift Testing in prose-swift `AppTests`, real MongoDB, never a mocked
driver; storage is a real temporary directory, never a mock. Mongo suites
carry `.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }` and are `.serialized`.

**`AdminSettingsTestDatabase.withApp`**: `SiteTestDatabase.withApp(database:
"prose_swift_admin_settings_test", dropping: SiteTestDatabase.contentModels
+ [User.self, App.Session.self])`, `configureServices`, then
`try app.cumulus.attachments.configureTemporaryRoot()` (it replaces the
working-directory root and returns the path), `configureIntegrationKeys(app)
{ _ in nil }` (so a developer's own environment cannot change a result),
the in-process `App db prepare`, and `Fixtures.siteSetting().insert`.
`withSignedIn(role:)` as in `AdminCategoriesTestDatabase`. A multipart
submit is `browser.multipart(fields:files:)` sent as `POST
/admin/settings` with `_method=patch` through `AdminBrowser.send`; a
helper `submit(_ overrides:)` starts from one complete valid field list.

**`AdminSettingsTests`** (Mongo):

- `editShowsEverySection`: 200 in the admin layout; the `<h1>`; each kept
  legend; each stored value (the selected option of each select, the
  checked radio, the three slider values, the name and description); no
  `locale`, no `activitypub`.
- `formFieldsAreTheFormTypes`: the `name="…"` attributes inside
  `settings_form` are exactly the 20 `Form` properties plus `_method` and
  `authenticity_token` (the stand-in for the `RenderedForm` round trip;
  cite the gap issue in its doc comment).
- `updateSavesEveryField`: every field changed in one submit; 303 to
  `/admin/settings/edit`; the stored document equals the expectation field
  by field; "Settings saved." on the next page.
- `eachRuleRefuses`, a table of (override, message): blank name; heading
  font `Comic Sans MS`; a size of `0.5` and of `6.5` (each of the three
  sizes at least once); background `neon_pink`; dark theme `custom` with
  `#12345`; dark theme `neon`; `aiMaxTokens` `0` and `16385`; AI model and
  image model outside their lists; currency `xyz`. Each: 422, the page
  with that Rails message and the typed value, and the stored document
  unchanged.
- `boundariesAreAccepted`: sizes `0.75` and `6.0`, `aiMaxTokens` `1`,
  `16384` and blank (stored `nil`).
- `nonHexDarkColourIsAcceptedOffCustom`: `darkTheme=ocean`,
  `darkBackground=blue` → 303 and stored as sent.
- `unreadableValuesAreBadRequests`: `themeMode=sepia`,
  `headingFontSize=big`, `aiMaxTokens=1.5` → 400, nothing stored.
- `noKeyFields`: the edit page has no `<input` whose name contains `key`
  or `secret` and no `type="password"`; a submit carrying
  `stripe_secret_key=sk_live_x` and `claude_api_key=sk-ant-x` is a 303,
  and neither value appears in the next page.
- `keyStatusLines`: with `configureIntegrationKeys` given no variables,
  the three `data-testid` lines say "Not configured"; with both Stripe
  variables and `ANTHROPIC_API_KEY` set to a marker string, the first two
  say "Configured" and the marker is nowhere in the body; with only
  `STRIPE_SECRET_KEY`, the Stripe line says "Not configured"; with
  `imageModel` stored as `dall-e-3` the image line names `OPENAI_API_KEY`,
  and with the default it names `GEMINI_API_KEY`.
- `webhookURLIsShown`: `http://prose.test/webhooks/stripe` in `<code>`.
- `uploadsEachRasterType` (JPEG, PNG, GIF, WebP): 303; the stored
  `defaultOGImage.contentType` is the sniffed type; `GET /` has
  `<meta property="og:image" content="http://prose.test/uploads/<key>/original.<ext>">`
  and `twitter:image`; a GET of that path is 200 with the type; the edit
  page shows the `<img>`.
- `declaredTypeIsIgnored`: PNG bytes sent as `text/plain` named `x.txt`
  are stored as PNG.
- `otherTypesAreRefused`: an SVG declared `image/svg+xml`, the same SVG
  declared `image/png` and named `x.png`, and an empty file part with a
  filename → 422 with "must be a JPEG, PNG, GIF or WebP image", no file
  under the temporary root's `public/`, `defaultOGImage` unchanged.
- `emptyFileInputKeepsTheImage`; `replacingRemovesTheOldFile` (the old
  URL is 404 after the save); `refusedSaveKeepsTheOldImage` (a valid new
  image with a blank name: 422, the old URL still 200, no second
  directory under `public/`).
- `robotsFollowsTheToggle`: `/robots.txt` has the `Allow` form, then
  `Disallow: /` on the request after saving `blockCrawlers=1`, then the
  `Allow` form again after saving `0`.
- `publicLayoutFollowsASave`: after saving heading font `Inter`, heading
  size `3`, background `sage` and theme mode `dark`, `GET /` has
  `--font-display: "Inter", system-ui, sans-serif;`,
  `--heading-font-size: 3.0rem;`, `--color-cream: #f2f5f0;`, the Google
  Fonts link with `family=Inter`, and `<html data-theme-mode="dark">`.
- `writersAreRefused`: `role: .writer`, GET edit and the PATCH → 303 to
  `/admin`, the alert "You are not authorized to perform this action." on
  the next page, the document unchanged.
- `signedOutGoesToSignIn` (both routes → 303 `/admin/session/new`);
  `noFormTokenIsRefused` (the multipart built with a browser that has no
  token: 422, nothing stored).

**`SiteSettingValidationTests`** (Mongo, own database
`prose_swift_site_setting_test`): the rules without HTTP — all messages in
Rails' order for a document that breaks every rule; `unsavedDefault`
validates; `SiteSetting.current` on an empty collection creates a valid
document with `aiMaxTokens == 4096`. That a stored document lacking the
new keys reads the declared defaults is `@Model`'s own guarantee, tested
in cumulus; it is not re-tested here (it would need a second driver-level
call, and `SiteTestDatabase.drop` is meant to be the only one).

**`IntegrationKeysTests`** (no Mongo): unset, empty, blank and
newline-only values are "not set"; a value with a trailing newline is
set; each variable name maps to its own flag.

**`ThemeHelperTests`** (extended): `googleFonts` has 25 entries, in
Rails' first and last positions (`Playfair Display`, `Fira Code`), and
equals `fontCategories`' key set; `backgroundOptions` and the dictionary
agree key by key; `darkThemeOptions` ends with `custom`.

**Changed suites, and why none is a regression:** `PostsViewTests`,
`PageMetaTagsTests`, `SeedsTests`, `Fixtures` pinned the removed path
field; `AdminLayoutTests`, `AdminPostsViewTests`, `AdminPostsTests` gain
one sidebar link and two write routes; `AppTests` gains seven controllers.
No golden files change: no template-compiler behaviour is touched.

## Non-Goals

- **Any key field, mask, encrypted field, `locale`, fediverse section**
  (owner decisions; drafts 42 and 46).
- **Using the keys** or storing their values anywhere, and **compose or
  `.env.example` entries** for the five variables: the issues that read
  them add them (#457-#460, #466). Until then the page says "Not
  configured" under compose, which is true.
- **Moving the `uploads` volume** to `/app/storage`, the backup (#450,
  #477), and **`libvips`** or any `ImageVariant` (#438, #449, #450).
- **Converting `featuredImagePath`, `avatarPath`, the seeded inline image
  or `post_meta_tags.html`** (#449, #450); **storing `og-default.png`
  from the seeds** (left to #450, with a ledger line).
- **A "remove image" button**: Prose has none.
- **Newsletter settings, email branding, `email_*` fields** (#448).
- **The exports link**, the Stripe webhook route (#470, #460).
- **`Currency.format`, tiers, anything that reads `paymentsCurrency`.**
- **Changing shared pieces**: `FormErrors`, `AdminBrowser`,
  `Support/HTTP.swift`, `RequireAdmin`, `LoadAdminSite`,
  `color_field_controller.js`, `ThemeStyles`.
- **A settings cache** (ADR 0068), **partial updates** (the form is
  applied whole), **trimming** values Prose does not trim.
- **Working around `RenderedForm`** with a parser of the app's own, or
  editing any accepted ADR.

## Risks

- **The two owner decisions** at the top: both change what ships.
- **Overlap with #448** (in parallel; same model, sidebar, routes,
  storage call). Shared lines and how this plan keeps them apart:
  `configure.swift` (the storage call, fixed text in step 1);
  `SiteSetting.swift` (one contiguous block after `blockCrawlers`);
  `validations` (one line returning `siteRules`); `routes.swift` (own
  group after navigation); `admin_sidebar.html` (System, while #448's link
  is in Audience); `AdminIcon.swift` (case placed mid-enum); the sidebar
  pins, the href list, `onlyThePostsRoutesWrite`, the importmap list and
  `README.md`. #448 probably wants `AdminCustomSelect`, `AdminColorPair`,
  `color_pair_controller.js`, `custom_select_controller.js` and
  `Support/TestImages.swift` too: same paths and names, an add/add
  conflict the second PR resolves by keeping the first's file. #449 and
  #450 also want `TestImages.swift` and change the storage call to add
  `variants:`. Rebase late, keep both sides' lines, regenerate the sidebar
  pins from rendered output, re-run the gate.
- **Tests writing into the worktree.** `configureServices` now points
  storage at `<cwd>/storage/`. Any suite that uploads without
  `configureTemporaryRoot()` writes there; step 10 checks for it.
  `SeedsTests` and the other suites store nothing.
- **Validations now run on every `save`/`create` of `SiteSetting`.** A
  development database whose stored document breaks a rule (hand-edited)
  can no longer be saved until the form fixes it; the form shows why.
- **Whole-form apply.** A client that omits a field gets a 400
  (`FormError.missing`), where Rails would leave it alone. Every test
  submit must carry all 19 text fields; the helper in Test Strategy does.
- **Upload route cost.** The body (up to 10 MB) is read before the
  filters, so a signed-out client can make the server spool that much per
  request (ADR 0069 decision 4, accepted).
- **Tailwind.** `sr-only`, `size-5`, `translate-x-5`, `scale-95`, `file:`
  variants and `lg:sticky lg:top-20` are new to the port's templates; no
  Tailwind v4 binary runs locally, so step 12 is the proof they are
  emitted. The range-slider rules are already in
  `app/assets/tailwind/application.css`.
- **`typography_preview` loads fonts from Google** at edit time, as
  Prose's does; a blocked network leaves the preview in fallback fonts.
- **Whole-document pins** move by one sidebar line; regenerate, then read
  the diff: only that line may change.

## Complexity Assessment

**high** — the label is right. No framework work and no ADR, but it is the
first use of attachments in prose-swift (a storage root that changes what
`/uploads/` serves and what production needs to boot), a 20-field form with
sixteen rules whose messages are matched to Rails, four new components
and seven Stimulus controllers that can only be checked by hand, and a
dozen shared pins another session is editing at the same time.

## Open questions for the owner

1. **Legacy `/uploads/` images 404 once storage is configured** (three
   seeded avatars, the featured image, the inline diagram) until #449 and
   #450. Accept (planned), move the static seed files first, or hold this
   PR?
2. **`/app/storage` in the image without the volume** (planned), so an
   uploaded OG image does not survive a container replacement until #450.
   Acceptable before the first production deploy?
3. **The seeded inline image** (`/uploads/inline-diagram.png` in a post
   body) is owned by no open issue and stays broken after #450. Which
   issue takes it?
4. **The seeded site loses its default OG image** (the seeds no longer
   name one; #450 stores it with the other seed images). Or should this
   PR store `og-default.png` through `attachments.store` in the seeds?
5. **`RenderedForm` and upload forms**: file as non-blocking (planned), or
   fix first so #447-#450 all get the round-trip test?
6. **Unknown `themeMode` is a 400**, where Prose answers 422. Acceptable
   (the #446 precedent)?
7. **Section text and status lines** for payments and AI are the port's
   own wording (step 5). Approve or reword.
8. **`aiMaxTokens`** has no declared default (the issue's sketch); a new
   site gets Rails' 4096 through `unsavedDefault`, and stored documents
   read `nil` until saved. Acceptable?

## Amendments after approval (2026-12-16)

- The owner approved this plan with the defaults for every open question
  except 3 (the inline image's owner), which stays open and is a ledger line.
- The `RenderedForm` gap was filed as cumulus#526, then closed as a duplicate of #527 (ADR in #533).
- After reading #448's PR (prose-swift#57), the owner chose its position for
  `attachments.configure`: after `FileMiddleware`, with the same comment, so
  the seeds' `/uploads/*.png` keep serving until #449/#450. Side effect 1
  above (legacy uploads 404) no longer applies; `bin/demo-m1` keeps its
  `/uploads/og-default.png` row.

## Amendment 2: review fixes (2026-12-16, owner-approved)

From the review of prose-swift#56 (Should Fix 1-4 and two nits):

1. **Toggle label.** `app/views/components/admin/toggle.html`: clicking the
   label must flip the checkbox once. Drop `for` from the label (or move to
   `change->toggle#render` on the checkbox), keeping the switch and the
   submitted value in step. A test pins the label markup. Record the
   divergence from Prose (inherited bug fixed) in README "Where it differs".
2. **Stripe from `app.stripe`.** Remove `stripeSecret`/`stripePublishable`
   from `IntegrationKeys` (keep the three AI flags); the payments line reads
   a `Bool` derived from `req.application.stripe` (#457's `StripeSettings`),
   never the struct itself, in the template. The settings test helper also
   calls `configureStripe(app) { environment[$0] }` so the no-key-in-HTML
   marker reaches the object that holds the secret. Drop the Stripe rows
   from `IntegrationKeysTests`.
3. **Stale text.** `app/seeds/DevUploads.swift` (seeded files serve via
   FileMiddleware), README Settings and `IntegrationKeys.swift` doc (#457
   already reads the Stripe keys and puts them in compose/.env.example).
4. **TODOs.** Comment on cumulus#460 (webhook URL literal in
   `SettingsController.swift`) and #470 (exports link in `edit.html`); the
   exports TODO becomes a template comment that does not ship in the HTML.
5. **Docs nit.** `///` on `edit`, `page`, `validations`, `imageModel`,
   `aiMaxTokens`.

## Amendment 3: second review (2026-12-16, owner-approved)

The re-review at bdf11a0 found nothing blocking. Applied: `bin/demo-m1`
checks the built stylesheet for the toggle's `w-11`, `size-5` and
`translate-x-5`, and the `configureIntegrationKeys` comment names AI keys
only. The toggle's stale `aria-checked` and missing accessible name
(inherited from Prose) are filed as cumulus#539.
