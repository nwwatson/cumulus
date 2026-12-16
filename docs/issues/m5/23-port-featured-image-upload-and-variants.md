---
title: "Port: featured image upload and its responsive WebP variants (post page, OG, related posts, digest)"
labels: [complexity:high, area:port, kind:feature]
depends_on: [10-core-attachments-and-storage, 11-risk-image-variants-with-vips]
---
## Milestone & why now
M5, track B, and the end of the longest chain on the critical path
(01 → 09 → 10 → 23). A post's picture today is `featuredImagePath`, an
imported `/uploads/…` string (`app/models/Post.swift:29`) with no way to
set it: the post form has no file field and the port's autosave drops any
`File` entry (`autosave_controller.js:77-84`). Every page serves the
original file at full size: the post page (`posts/show.html:34-38`),
related posts (`components/related_posts.html:8-10`), the meta tags and
JSON-LD (`components/post_meta_tags.html:12,29`, `helpers/Schema.swift:78`)
and the digest (`DigestMailer.swift:59-68`, which leaves WebP out and
carries a TODO(M5) for the variant).

Prose's behaviour:
- **Upload:** `has_one_attached :featured_image` (`post.rb:25`); a
  `file_field accept: "image/*"` in the drawer's settings, with the current
  image above it (`admin/posts/_settings_fields.html.erb:101-109`);
  `featured_image` permitted (`admin/posts_controller.rb:72`). Choosing a
  file saves at once: autosave treats a file `change` as a save
  (`autosave_controller.js:42-46`), posts the `FormData` as multipart, and
  drops empty file inputs so a save without a new file keeps the old one
  (`:75-82`). There is no remove button and no server-side type or size
  check.
- **Variants** (`helpers/image_optimization_helper.rb`), all WebP quality 80:
  - post page and admin preview: `srcset` at 400, 768 and 1536 wide
    (`resize_to_limit`), `src` the 768, `sizes="(max-width: 768px) 100vw,
    768px"`, lazy, async (`:6-16,65-82`);
  - OG and JSON-LD image: 1200 wide (`:20-34`); a non-image blob falls back
    to the original;
  - related posts: `resize_to_fill [400, 225]` (`posts/_related_posts.html.erb:9`);
  - digest mail: 1072 wide in the original format, since mail clients don't
    render WebP (`digest_mailer.rb:2,28-34`).
- Variants are made on first request and cached by Active Storage.

## App-developer API
App code (prose-swift), on draft 01/10's attachment type and 11's variants
(exact spellings are 01's):
```swift
@Model("posts")
struct Post { var featuredImage: Attachment?  /* replaces featuredImagePath */ }

enum FeaturedImage {
    static let srcsetWidths = [400, 768, 1536]
    static let ogWidth = 1200
    static let digestWidth = 1072
}

<img src={ context.variantURL(post.featuredImage, .limit(width: 768), format: .webp) }
     srcset={ FeaturedImage.srcset(post.featuredImage, in: context) }
     sizes="(max-width: 768px) 100vw, 768px" loading="lazy" decoding="async" …>
```
Once draft 09 decodes multipart, the port's `autosave_controller.js` goes
back to posting `FormData` as Prose does, dropping empty file inputs, and
`Post.Draft` gains `featuredImage: FormFile?`.

## Rails analogue / deliberate divergence
`has_one_attached` plus `ImageOptimizationHelper`. Divergences:
- uploads must be raster images (JPEG, PNG, GIF, WebP) within draft 10's
  size cap. Prose accepts any file; an SVG served from the site's origin is
  a stored XSS. Owner decision 2 leans to "fix", as Prose never ran in
  production;
- whether variants are made on upload or on first request is draft 01's
  decision; this draft only needs each URL to answer the right bytes.

## Acceptance Criteria
- [ ] The post settings show the current image and a file field. Choosing a
      file saves the post at once through autosave (JSON answer), and the
      image appears on the next render. Test (request) plus manual check.
- [ ] A save with the file field left empty keeps the stored image, as
      Prose's empty-input drop does. Test.
- [ ] Every other post field still saves through the multipart body (the
      URL-encoded path keeps working for clients that send it). Test.
- [ ] A non-image (text, PDF), an SVG, and an image over the size cap are
      refused: 422 with an error, the old image kept. Tests.
- [ ] The post page renders `src` at 768, `srcset` at 400/768/1536 with
      `w` descriptors, Prose's `sizes`, `loading="lazy"`,
      `decoding="async"`; each URL answers `image/webp` no wider than its
      width, and an image narrower than a width is not enlarged. Tests.
- [ ] `og:image`, `twitter:image` and the Article JSON-LD `image` are the
      absolute 1200-wide WebP URL; with no featured image they fall back to
      the site default (draft 20) as today. Tests.
- [ ] Related posts render a 400×225 fill. Test.
- [ ] The digest links a 1072-wide variant in the original format at its
      absolute URL; the WebP skip and its TODO(M5) in `DigestMailer.swift`
      are removed. Test.
- [ ] The admin preview (draft 24), when it exists, uses the same tag.
- [ ] `featuredImagePath` and the seeds' `/uploads/` images move to
      attachments. Nothing is imported: Prose never ran in production, so
      no path compatibility is kept.
- [ ] Deleting a post deletes its image and variants (`Post+Destroy.swift`).
      Test.
- [ ] Manual check, recorded in the PR: upload a large JPEG, open the post
      on a narrow and a wide window, and see the browser pick different
      widths.

## Tests
prose-swift `AppTests` against a real Mongo, with the storage service from
draft 10 pointed at a temp directory. Variant tests need draft 11's vips
and skip cleanly when it is absent.

## Out of scope
- AI-generated featured images (40).
- Images inside the body and the gallery variants (#255, with Lexxy).
- The default OG image upload (20) and the email header logo (21).
- A "remove image" button: Prose has none.
