---
title: "Design: attachments, storage and image variants"
labels: [complexity:high, area:core, area:view, area:odm, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M5 ("Rails Prose can be turned off"). Prose stores six kinds of file
through Active Storage, and prose-swift can upload none of them:
- `has_one_attached`: `Post#featured_image` (`post.rb:25`),
  `Identity#avatar` (`identity/profileable.rb:5`),
  `SiteSetting#default_og_image` (`site_setting.rb:14`),
  `#email_header_logo` (`site_setting/email_branding.rb:23`) and
  `Export#file` (`export.rb:8`, admin-only, streamed by
  `admin/export_downloads_controller.rb:2-16` so a leaked URL is useless);
- rich-text blobs in Lexxy bodies (`post.rb:24`, `page.rb:9`,
  `newsletter.rb:11`), rendered by `active_storage/blobs/_blob.html.erb:3`.

Writers: the admin forms (`admin/posts_controller.rb:72`,
`profiles_controller.rb:20`, `settings_controller.rb:9`,
`newsletter_settings_controller.rb:14`), the API (`api/v1/assets_controller.rb:5-10`,
multipart or base64), MCP (16 MiB bodies, `mcp/sessions_controller.rb:12-14`)
and the AI image job (`generate_featured_image_job.rb:10`).

**Variants Prose actually uses**, all libvips (`Dockerfile:19`, `Gemfile:49-51`):

| Call site | Variant | Format |
|---|---|---|
| post show, admin preview (`image_optimization_helper.rb:6-16`) | limit width 400, 768, 1536; default 768 | WebP q80 |
| OG/JSON-LD (`:27-34`) | limit width 1200 | WebP q80 |
| rich-text image (`:36-47`) | limit 400/768/1536, gallery 400/800; fallback 1024×768 or 800×600 | WebP q80 |
| author pages (`:49-61`, `authors/show:17`, `authors/index:21`) | fill 128×128, 96×96 | WebP q80 |
| admin profile (`admin/profiles/edit.html.erb:15`) | fill 96×96 | original |
| related posts (`posts/_related_posts.html.erb:9`) | fill 400×225 | original |
| digest mail (`digest_mailer.rb:2,32`) | limit width 1072 | original (mail clients lack WebP) |

The OG image and email logo are served as originals (`site_helper.rb:16`).
Prose stores on Disk on a volume by default; S3 only when
`ACTIVE_STORAGE_SERVICE=amazon` (`storage.yml:9-20`, `production.rb:25`,
`deploy.yml:65` commented out, `deploy.yml:89-90` mounts `prose_storage`).
**Owner decision 4, 2026-12-15:** production storage is Disk on a volume.
S3 is not built.

prose-swift today: `Post.featuredImagePath` and `Identity.avatarPath` are
`String?` paths to `/uploads/<key>.<ext>` originals copied by the importer
(#122), kept on the `uploads` volume (`compose.yaml:39-42`). No upload path,
no variants; `DigestMailer.swift:60` carries `TODO(M5): image variants`.

Cumulus has no multipart decoding (ADR 0027 :204-209), no storage, no
attachment type, and a 1 MiB body cap on every POST/PATCH/PUT
(`Cumulus+Routes.swift:103-109`, applied at `:49`).

## App-developer API
A sketch built from the call sites above. `/design-api` settles it.
```swift
@Model("posts")
struct Post {
    var featuredImage: Attachment?          // Rails: has_one_attached :featured_image
}

extension Attachment.Variant {               // app code, from image_optimization_helper.rb
    static let card = Variant(width: 400, format: .webp(quality: 80))
    static let column = Variant(width: 768, format: .webp(quality: 80))
    static let retina = Variant(width: 1536, format: .webp(quality: 80))
    static let og = Variant(width: 1200, format: .webp(quality: 80))
    static let digest = Variant(width: 1072)                       // original format
    static let avatar128 = Variant(fill: 128, 128, format: .webp(quality: 80))
}

// AdminPostsController.update
var post = try await Post.find(\.slug, slug, on: req.db)
let form = try req.multipartForm(AdminPost.Draft.self)            // file fields typed
if let file = form.featuredImage {
    post.featuredImage = try await req.application.cumulus.storage.store(file, on: req.db)
}
```
```html
<img src="{ context.attachmentURL(post.featuredImage, .column) }"
     srcset="{ srcset(post.featuredImage, [.card, .column, .retina]) }" …>
```

The ADR must decide:
1. **Image processing route.** The vips CLI (`vipsthumbnail`/`vips`
   from Ubuntu noble's `libvips-tools`) shelled out in the container, or
   a C shim (a system-library target over `libvips` via pkg-config).
   Weigh: the build stays dependency-free vs. process spawn per variant;
   macOS development needs `brew install vips` either way; WebP support in
   noble's libvips. Draft 11 is the probe that proves the choice in a
   `swift:6.2-noble` build and an `ubuntu:noble` runtime. Whether a Swift
   package wraps libvips was **not checked**; the ADR surveys and records
   what it finds (prime directive 3).
2. **Disk layout.** Storage is Disk on a volume (owner decision 4,
   2026-12-15). The ADR names the root directory and the key-to-path
   layout. The root must sit on prose-swift's `uploads` volume, the one
   draft 51 backs up, so no stored file or variant lives outside the
   backup. The storage protocol stays internal: there is one service.
3. **Where an attachment lives.** An embedded value on the model
   (key, filename, content type, byte size, checksum, width, height) or a
   `blobs` collection referenced by id, as Rails does. Rich-text bodies
   reference blobs too (draft 07 decides the markup).
4. **The 1 MiB body cap.** A featured image or avatar is often larger.
   Decide a per-route limit (and its declaration in the route table), or
   streaming the body to storage. The cap exists because the body is
   collected before any filter runs; a larger cap on a public route is a
   memory DoS. MCP's 16 MiB base64 bodies are draft 37's question but must
   fit the same mechanism.
5. **Multipart and the form token.** `FormToken.submitted` reads only a
   URL-encoded body (`FormToken.swift:34-45`), so a no-JS multipart form's
   `authenticity_token` is never read and the request answers 422. Turbo
   sends `X-CSRF-Token`, so JS-on forms pass. Decide with #230 (`_method`
   in multipart). Draft 09 builds it.
6. **Variants: when made.** Lazily on first request (Rails) or eagerly by
   a job after upload. Where they are stored, how their URL is spelled,
   and what a variant request for a non-image answers.
7. **Serving.** Public files as static (immutable, digested URLs) vs a
   route. **Private attachments** (the export file) must never be served
   without an admin session.
8. **Upload safety.** Content-type sniffing vs the declared type; an
   allowlist for images; SVG and HTML never served inline from the site's
   origin (`X-Content-Type-Options: nosniff`, `Content-Disposition:
   attachment` for anything else); filename path traversal; a pixel limit
   so vips is not a decompression bomb.
9. **Purge.** Replacing or deleting an attachment removes the file and
   its variants (Rails' `purge_later`), and whether that is a job.
10. **The existing path fields.** `featuredImagePath` and `avatarPath`
    are replaced by the new type. Prose never ran in production and holds
    no real data (owner, 2026-12-15), so nothing is migrated: seeds and
    the importer's fixtures change with the model.
11. **Testing.** A temp-dir storage in `TestBrowser`, multipart helpers,
    and whether vips is required on the test host (skip cleanly when
    absent, as Mongo tests do).

## Rails analogue / deliberate divergence
Active Storage: `has_one_attached`, `ActiveStorage::Blob`, the `Disk`
service, `variant(resize_to_limit:)` through image_processing and
ruby-vips. Divergences to weigh: variants are named, typed values, not
option hashes at each call site; no polymorphic `attachments` table;
direct uploads (`/rails/active_storage/direct_uploads`) are not assumed.

## Acceptance Criteria
- [ ] An ADR is accepted that answers questions 1–11, with owner
      decision 4 (Disk on a volume) recorded in it.
- [ ] The ADR shows the prose-swift code for the featured image (form,
      show page srcset, OG URL, digest mail), the avatar, and one
      rich-text image.
- [ ] The ADR lists every variant in the table above and maps each to a
      named variant, or records it as dropped with a reason.
- [ ] The ADR names its threats (stored XSS through an uploaded file,
      memory DoS through the body cap, path traversal, decompression
      bomb, a private file served publicly) and the test that covers each.
- [ ] If the ADR adds a dependency or a system library, it says so and
      updates CLAUDE.md's dependency line.
- [ ] The ADR names the tests drafts 09, 10 and 11 must add.

## Tests
None. This is a design issue; drafts 09, 10 and 11 carry the tests.

## Out of scope
- S3 or any object storage, and direct uploads to it: not built (owner
  decision 4).
- Video and PDF previews (Rails `representation` of non-images). Prose
  shows a file name for those (`_blob.html.erb:6-12`).
- Lexxy itself (#255) and the attachment markup in bodies (draft 07).
- Image generation (draft 40).
