---
title: "Port: admin profile — name, handle, Markdown bio, links and an avatar with square variants"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [10-core-attachments-and-storage, 11-risk-image-variants-with-vips]
---
## Milestone & why now
M5, track B. An author can't change their name, bio or picture in the Swift
admin: `Identity` is written only by setup, seeds and the importer, and
`avatarPath` is an imported `/uploads/…` string (`app/models/Identity.swift:24-25`).
The author pages print the original file at whatever size it was
(`authors/index.html:16-17`), where Prose prints a square WebP variant.

Prose's behaviour:
- **Route:** `resource :profile, only: [:edit, :update]` (`routes.rb:129`);
  sidebar "Profile" under System (`_admin_sidebar_content.html.erb:63`).
- **Controller** (`admin/profiles_controller.rb`): edits
  `current_user.identity`; permits `name`, `handle`, `bio`, `avatar`,
  `website_url`, `twitter_handle`, `github_handle`; success redirects to
  edit with "Profile updated.", failure renders 422.
- **Validations:**
  - `name` present (`identity.rb:12`);
  - `handle`: stripped and lowercased, 3–30 of `[a-zA-Z0-9_]`, unique
    ignoring case (`identity/handleable.rb:5-9`). A blank submission
    normalizes to `""`, which fails the length rule, so a handle can't be
    cleared once set;
  - `website_url` http(s), `twitter_handle` 1–15 of `[A-Za-z0-9_]` after a
    leading `@` is dropped, `github_handle` `[A-Za-z0-9-]+`
    (`identity/profileable.rb:7-12`).
- **Bio:** stored as Markdown; `bio_html` is `MarkdownRenderer.to_html`
  (Commonmarker, `unsafe: false`, hardbreaks, autolink, strikethrough,
  `services/markdown_renderer.rb`), printed through `sanitize`
  (`authors/show.html.erb:31`).
- **Avatar:** `has_one_attached :avatar` (`profileable.rb:5`), no type or
  size check on the server. The form shows a 96×96 fill
  (`profiles/edit.html.erb:15`). Public pages use `optimized_avatar_tag`:
  `resize_to_fill [size, size]`, WebP quality 80, lazy (96 on the index,
  128 on the profile; `image_optimization_helper.rb:49-61`).

What the port has: `bioHTML` only (`Identity.swift:15-20`), so there is
no Markdown to edit. swift-markdown is already an app dependency for
comments (`app/helpers/CommentMarkdown.swift`).

## App-developer API
App code (prose-swift), on draft 01/10's attachment type and 11's variants:
```swift
@Model("identities")
struct Identity {
    var bio: String?                    // new: the Markdown
    var bioHTML: SafeHTML?              // derived on save
    var avatar: Attachment?             // replaces avatarPath
    static var validations: [ValidationRule<Identity>] { … }
}

static let adminProfile = Resource("admin/profile", edit: Admin.ProfilesController.edit,
    update: Admin.ProfilesController.update)

<img src={ context.variantURL(identity.avatar, .fill(width: 96, height: 96), format: .webp) } …>
```
The exact attachment and variant spellings are draft 01's; this draft uses
whatever it settles.

## Rails analogue / deliberate divergence
A port of the controller and `Identity::Profileable` / `Handleable`.
Divergences:
- `bioHTML` is rendered on save, not on every read, and cleaned with
  `HTMLSanitizer.comment` (ADR 0065), the Markdown-in preset;
- the avatar must be a raster image (JPEG, PNG, GIF, WebP): Prose accepts
  any file, and an uploaded SVG served from the site's origin is a stored
  XSS. Owner decision 2 leans to "fix", as Prose never ran in production;
- a blank handle clears it (nil), rather than failing: the sparse unique
  index (`Identity.swift:31`) needs nil, not `""`.

## Acceptance Criteria
- [ ] `/admin/profile` (edit) shows the signed-in user's identity with the
      avatar at 96×96 or the initial placeholder. Test.
- [ ] Update saves name, handle, bio, links and redirects with "Profile
      updated.". Tests.
- [ ] Each validation has a failing case answering 422 with the form: a
      blank name, handle `ab`, `a b`, a 31-character handle, a handle
      another identity has in another case (`Ada` vs `ada`), website
      `javascript:alert(1)`, Twitter `@toolongtwitterhandle`, GitHub `a_b`.
      `@ada` saves as `ada`. Tests.
- [ ] A blank handle stores nil; the author drops off `/authors` as Prose's
      `with_handle` does. Test.
- [ ] The bio is stored as Markdown; `bioHTML` is derived on save with
      Prose's options (hardbreaks, autolink, strikethrough); `<script>` and
      a `javascript:` link in a bio never reach `/authors/:handle`. Tests.
- [ ] Avatar: uploading a PNG stores it and `/authors` and `/authors/:handle`
      render a square WebP variant at 96 and 128 with `loading="lazy"`
      `decoding="async"`. An SVG, a text file and a file over draft 10's
      size cap are refused with an error and the old avatar kept. Tests.
- [ ] Every write checks the form token; signed out redirects to sign-in.
      Writers may edit their own profile (Prose does), and no route edits
      another user's identity. Tests.
- [ ] `avatarPath` and the seeds' `/uploads/` avatars move to attachments
      (seeds attach the three sample PNGs). Nothing is imported: Prose never
      ran in production.
- [ ] The sidebar gains "Profile" under System.

## Tests
prose-swift `AppTests` against a real Mongo; `IdentityProfileTests`,
`AuthorsControllerTests`. Variant generation needs draft 11's vips in the
test environment, or the test skips cleanly when it is absent.

## Out of scope
- Reader handles and the availability check (44).
- Passkeys and password change (38; Prose's profile has neither).
- Cropping in the browser.
