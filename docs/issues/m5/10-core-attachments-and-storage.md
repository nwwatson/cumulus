---
title: "Core/ODM: attachments and the storage service (per the ADR from draft 01)"
labels: [complexity:high, area:core, area:odm, kind:feature]
depends_on: [01-design-attachments-storage-and-variants, 09-core-multipart-forms]
---
## Milestone & why now
M5. This implements the storage half of the ADR from draft 01. Prose
attaches files in six places:
- `Post.featured_image` (`post.rb:25`);
- `avatar` (`identity/profileable.rb:5`);
- `default_og_image` (`site_setting.rb:14`);
- `email_header_logo` (`site_setting/email_branding.rb:23`);
- `Export.file` (`export.rb:8`), which is private;
- the API's loose assets (`api/v1/assets_controller.rb:5-15`), which
  answer `url`, `filename`, `content_type` and `byte_size`.

Two of these attach from a job, with no request:
`generate_featured_image_job.rb:10` and `export.rb:43`. Exports are
streamed through an admin-only controller because blob URLs never expire
(`admin/export_downloads_controller.rb:2-6,17`).

Prose stores on Disk, or S3 when `AWS_*` is set (`config/storage.yml`,
`production.rb:25`). **Owner decision 4, 2026-12-15:** production storage
is Disk on a volume. The port builds only the Disk service; its root is on
the `uploads` volume that draft 51 backs up.

prose-swift has plain path strings, `Post.featuredImagePath`
(`app/models/Post.swift:29`) and `SiteSetting.defaultOGImagePath`
(`app/models/SiteSetting.swift:22`), with files in `public/uploads/` on a
named volume (`Dockerfile`, `compose.yaml`). There is no upload path.
Cumulus has no storage service and no attachment type.

First port consumer: draft 23 (featured image). Drafts 22, 21, 20, 36,
40 and 43 follow.

## App-developer API
As the ADR from draft 01 settles it. The shape below is illustrative:
```swift
// configure.swift: Disk on the uploads volume (owner decision 4)
try app.cumulus.storage.use(.disk(root: "public/uploads/"))

@Model("posts")
struct Post {
    var id: ObjectID
    var featuredImage: Attachment?   // key, filename, contentType, byteSize, checksum
}

// controller: the draft's UploadedFile (draft 09) becomes an Attachment
if let file = draft.featuredImage {
    post.featuredImage = try await req.storage.store(file, accepting: .images)
}
try await post.save(on: req.db)   // the replaced file is purged after the save

// template
<img src={ post.featuredImage?.url } alt={ post.title }>

// job: bytes, no request
export.file = try await context.application.storage.store(
    data, filename: export.downloadFilename, contentType: .zip, visibility: .private)

// private file, behind the admin filter
return try await req.storage.download(export.file, disposition: .attachment)
```

## Rails analogue / deliberate divergence
Active Storage: `has_one_attached`, `ActiveStorage::Blob`, the Disk
service, `rails_blob_path`, and `send_blob_stream`. The divergence is
that there are no callbacks: an attachment is a typed value on the model,
and the purge of a replaced file is explicit or tied to `save`, as the
ADR says (ADR 0040 §8: an explicit line beats a hidden hook). Unlike
Active Storage, the content type is checked on the server.

## Acceptance Criteria
- [ ] A storage service with a Disk implementation stores, reads,
      streams and deletes by key. Keys are random (`SecureToken`) and
      never come from the filename. A key with `/`, `..` or NUL cannot
      be made or read. Test `storageKeysCannotTraverse`.
- [ ] The content type is sniffed from the leading bytes, never taken
      from the client. JPEG, PNG, GIF and WebP pass `.images`. Anything
      else is refused as a validation failure: a 422 with the model's
      errors, not a 500. That includes HTML renamed `.png`, SVG
      (same-origin script) and an empty file. Tests
      `contentTypeIsSniffedNotDeclared` and `svgRefusedAsImage`.
      Prose checks only the `accept="image/*"` attribute, so this is a
      deliberate tightening, recorded in the PR.
- [ ] Public attachments are served with the stored content type,
      `X-Content-Type-Options: nosniff` and a long `Cache-Control`.
      `Content-Disposition` is `inline` only for the image allowlist,
      and `attachment` for everything else (Rails'
      `content_types_allowed_inline`). Test `servedAttachmentHeaders`.
- [ ] A private attachment has no public URL. It is read only through
      `req.storage.download`, which streams it without loading the
      whole file into memory. Tests `privateAttachmentHasNoPublicURL`
      and `downloadStreamsLargeFile` (a file of at least 50 MB, with
      peak memory recorded in the PR).
- [ ] Replacing an attachment removes the old file only after the save
      succeeds. Deleting the model removes its files (Prose's
      `purge_later`). A save that fails validation leaves the old file
      in place and no orphan of the new one. Mongo integration tests
      `replacePurgesOldFile` and `failedSaveLeavesNoOrphan`.
- [ ] A job can store bytes with no `Request`. Test
      `storeFromJobContext`.
- [ ] A model with `Attachment?` round-trips through MongoDB, and
      `where(\.featuredImage == nil)` works. Mongo integration test
      `attachmentFieldRoundTrips`.
- [ ] A storage failure (a read-only or missing root, a full disk) is a
      typed error. The answer is a 500 page, and no document refers to
      a file that was never written. Test `storageFailureWritesNoDocument`.
- [ ] Outside development and testing, boot is refused when a route
      accepts uploads and no storage is configured, or the Disk root is
      not writable (the ADR 0042 decision 4 pattern). Test
      `bootRefusesUnwritableStorage`.
- [ ] The Disk service works in a `swift:6.2-noble` container, writing
      as uid 1000 to a named volume, as prose-swift's image does. The
      PR records this.
- [ ] prose-swift's Disk root is on the `uploads` volume (`compose.yaml`
      and the production deploy), the volume draft 51 names in its
      backup. Variants (draft 11) are stored under the same root.
- [ ] `/// ` docs on every public type name the Rails analogue. The
      cumulus-conventions skill gains an "Attachments" section.

## Tests
Mongo integration (a real mongod; skips cleanly when absent), request
tests through `TestBrowser` with draft 09's multipart helper, and a
container check.

## Out of scope
- Image variants and dimensions (draft 11).
- Lexxy direct uploads (#255) and the attachment element in rich text
  (draft 16).
- Any import or continuity with Rails' stored files. Prose never ran in
  production and holds no real data (owner fact, 2026-12-15). Replacing
  prose-swift's `/uploads/…` seed paths with attachments is draft 23's
  job.
- A sweeper for unattached blobs, and mirror or CDN services.
- S3 or any object storage: not built (owner decision 4).
- `has_many_attached`. Its one Prose use, `Message`, is unused (owner
  decision 3).
