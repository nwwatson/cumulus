# 0069 — Attachments: Disk storage, multipart uploads and named image variants built by the `vips` CLI

**Status:** accepted · 2026-12-15 · extends 0027
(decision 3: multipart and a per-route body limit; decision 2: `_method`
from multipart, closing #230) and 0029 decision 7 (the form token in a
multipart body) · decision 9 extended by 0094

Issue #428. Implemented by #436 (draft 09, multipart), #437 (draft 10,
storage and attachments) and #438 (draft 11, the libvips risk probe). First
port consumers: #450 (draft 23, featured image), then #449 (22, avatar),
#448 (21, email logo), #447 (20, OG image) and the API (36), AI image (40)
and export (43) drafts. Owner decision 4 (2026-12-15) is recorded here:
**storage is Disk on a volume; S3 and object storage are not built.**

## Pulling need (M5)

M5 is "Rails Prose can be turned off". Prose stores six kinds of file
through Active Storage and prose-swift can upload none of them:

- `has_one_attached`: `Post#featured_image` (`app/models/post.rb:25`),
  `avatar` (`app/models/identity/profileable.rb:5`), `default_og_image`
  (`app/models/site_setting.rb:14`), `email_header_logo`
  (`app/models/site_setting/email_branding.rb:23`) and `Export#file`
  (`app/models/export.rb:8`, attached from a job at `:43`, private: streamed
  only through `admin/export_downloads_controller.rb:2-17` because blob URLs
  never expire);
- loose blobs: the API's `assets_controller.rb:5-15` (multipart `file` or
  base64 `data`, answering `url`, `filename`, `content_type`, `byte_size`)
  and rich-text images rendered by `active_storage/blobs/_blob.html.erb:1-14`.

prose-swift (origin/master) has path strings instead: `Post.featuredImagePath`
(`app/models/Post.swift:29`), `Identity.avatarPath` (`app/models/Identity.swift:25`)
and `SiteSetting.defaultOGImagePath` (`app/models/SiteSetting.swift:22`),
pointing at files on the `uploads` named volume mounted at
`/app/public/uploads` (`compose.yaml:38-42`, `Dockerfile:67-71`), served by
`FileMiddleware` with `no-cache` (`app/config/configure.swift:62-63`).
`DigestMailer.swift:59-68` leaves image variants as `TODO(M5)`.

Cumulus has no multipart decoding (`Forms/Request+Form.swift:23-26,51`), no
storage, no attachment type, and a 1 MiB collected body on every POST,
PATCH and PUT (`Routing/Cumulus+Routes.swift:48-60,103-109`).

### What Prose's variants are (surveyed)

All libvips through image_processing 2.1 and ruby-vips (`Gemfile:49-51`,
`Dockerfile:19` installs `libvips`). `WEBP_OPTIONS` is
`{ format: :webp, saver: { quality: 80 } }` (`image_optimization_helper.rb:4`).

| Call site | Rails transform | Format |
|---|---|---|
| post show and admin preview (`image_optimization_helper.rb:6-16,65-83`; `posts/show.html.erb:39`, `admin/posts/_preview.html.erb:32`) | `resize_to_limit [w, nil]`, w ∈ 400, 768, 1536; `src` 768 | WebP q80 |
| OG and JSON-LD (`:20-34`; `structured_data_helper.rb:18`, `meta_tags_helper.rb:68`) | `resize_to_limit [1200, nil]` | WebP q80 |
| rich-text image (`:36-47`, `_blob.html.erb:3`) | limit 400/768/1536; gallery 400/800; `fallback:` a `representation` of 1024×768 or 800×600 | WebP q80 |
| author pages (`:49-61`; `authors/index.html.erb:21` size 96, `authors/show.html.erb:17` size 128) | `resize_to_fill [s, s]` | WebP q80 |
| admin profile (`admin/profiles/edit.html.erb:15`) | `resize_to_fill [96, 96]` | original |
| related posts (`posts/_related_posts.html.erb:9`) | `resize_to_fill [400, 225]` | original |
| digest mail (`digest_mailer.rb:2,27-34`) | `resize_to_limit [1072, nil]` | original ("Email clients can't render WebP") |
| default OG image, email header logo (`site_helper.rb:12-16`, `admin/newsletter_settings/edit.html.erb:32`) | none: the original | original |

Prose accepts any file in every upload: the forms only set
`accept="image/*"` (`admin/settings/edit.html.erb:54`,
`admin/profiles/edit.html.erb:23`), and the API stores whatever it is sent
with the client's content type (`assets_controller.rb:6,8-9`). An SVG is
stored XSS when served inline from the site's origin. **Owner decision 2
(fix defects): uploads are raster-only.**

## The app developer's code (prose-swift)

### Configuration

```swift
// app/config/configure.swift — before FileMiddleware, as app.assets is.
// Disk on the `uploads` volume (owner decision 4), now mounted at /app/storage.
try app.cumulus.attachments.configure(
    root: app.directory.workingDirectory + "storage/",
    variants: ImageVariant.self)
app.middleware.use(
    FileMiddleware(publicDirectory: app.directory.workingDirectory + "public/", cachePolicy: .noCache))
```

### The variant set (app code, ported from `image_optimization_helper.rb`)

```swift
// app/models/ImageVariant.swift
import Cumulus

/// Every image size Prose serves. The framework builds only these: a URL
/// naming any other transform is a 404.
enum ImageVariant: AttachmentVariant {
    case card, column, retina      // srcset 400w / 768w / 1536w
    case gallery                   // rich-text gallery 800w (#255)
    case og                        // Open Graph and JSON-LD
    case avatar96, avatar128       // author index, author page, admin profile
    case related                   // related posts card
    case digest                    // digest mail: never WebP

    var transform: ImageTransform {
        switch self {
        case .card: .limit(width: 400, format: .webp(quality: 80))
        case .column: .limit(width: 768, format: .webp(quality: 80))
        case .retina: .limit(width: 1536, format: .webp(quality: 80))
        case .gallery: .limit(width: 800, format: .webp(quality: 80))
        case .og: .limit(width: 1200, format: .webp(quality: 80))
        case .avatar96: .fill(width: 96, height: 96, format: .webp(quality: 80))
        case .avatar128: .fill(width: 128, height: 128, format: .webp(quality: 80))
        case .related: .fill(width: 400, height: 225, format: .original)
        case .digest: .limit(width: 1072, format: .mailSafe)
        }
    }
}
```

### The model

```swift
@Model("posts")
struct Post {
    var id: ObjectID
    // …
    var featuredImage: Attachment?        // Rails: has_one_attached :featured_image
}

@Model("exports")
struct Export {
    var id: ObjectID
    // …
    var file: PrivateAttachment?          // has no URL; admin download only
}
```

### Routes and the form

```swift
static let adminPosts = Resources(
    in: admin, param: "slug",
    index: Admin.PostsController.index, new: Admin.PostsController.new,
    create: Admin.PostsController.create, edit: Admin.PostsController.edit,
    update: Admin.PostsController.update, destroy: Admin.PostsController.destroy
).acceptingUploads(upTo: "10mb")          // only this resource's writes; others keep 1 MiB
```

```html
<form action={ Routes.adminPosts.path(post.slug) } method="post" enctype="multipart/form-data">
  { context.csrfTokenField }
  <input type="hidden" name="_method" value="patch">
  …
  <input type="file" name="featuredImage" accept="image/jpeg,image/png,image/gif,image/webp">
</form>
```

### The controller (draft 23)

```swift
extension Admin {
    struct PostDraft: Decodable, Sendable {
        var title: String
        // … the other ADR 0027 fields …
        var featuredImage: UploadedFile?      // nil when the file input was left empty
    }

    struct PostsController: Controller {
        func update(_ req: Request, slug: String) async throws -> FormOutcome {
            var post = try await Post.editable(by: Current.user.value).find(\.slug, slug, on: req.db)
            let draft = try req.form(PostDraft.self)          // URL-encoded or multipart
            post.apply(draft)
            do {
                try await req.attachments.attach(draft.featuredImage, to: \.featuredImage, of: &post, on: req.db) {
                    try await $0.save(on: req.db)
                }
            } catch let failed as ValidationFailed<Post> {   // a refused file is a field error too
                return .invalid(
                    render(AdminPostsEdit(post: post, savedSlug: slug, errors: failed.errors.fullMessages)))
            }
            return .redirect(to: Routes.adminPosts.editPath(post.slug), notice: "Post updated.")
        }

        func destroy(_ req: Request, slug: String) async throws -> FormOutcome {
            let post = try await Post.editable(by: Current.user.value).find(\.slug, slug, on: req.db)
            if try await post.delete(on: req.db) {
                await req.attachments.purge(post.featuredImage)   // Rails: purge_later
            }
            return .redirect(to: Routes.adminPosts.path(), notice: "Post deleted.")
        }
    }
}
```

The avatar (draft 22) is the same three lines with `\.avatar` on
`Identity`, on `ProfilesController.update` (`Resource(…).acceptingUploads(upTo: "10mb")`).

### The show page, OG tag and related posts

```html
@if let image = post.featuredImage {
  <img src={ image.url(ImageVariant.column) }
       srcset={ image.srcset([ImageVariant.card, .column, .retina]) }
       sizes="(max-width: 768px) 100vw, 768px"
       loading="lazy" decoding="async" alt={ post.title } class="post-detail__featured-image-img">
}
```

```swift
// MetaTags (app code): OG and JSON-LD need absolute URLs
let ogImage = post.featuredImage.map { baseURL.absolute($0.url(ImageVariant.og)) }
    ?? site.defaultOGImage.map { baseURL.absolute($0.url) }      // original, as site_helper.rb:16
```

```html
<!-- posts/_related_posts -->
@if let image = post.featuredImage {
  <img src={ image.url(ImageVariant.related) } class="related-posts__image" alt={ post.title }>
}
<!-- authors/show -->
@if let avatar = identity.avatar {
  <img src={ avatar.url(ImageVariant.avatar128) } loading="lazy" decoding="async" alt={ identity.name }>
}
```

### The digest mail (replaces `DigestMailer.swift:59-68`)

```swift
func imageURL(of post: Post) -> String? {
    post.featuredImage.map { baseURL.absolute($0.url(ImageVariant.digest)) }
}
```

### One rich-text image (with ADR 0075's markup and, later, #255)

The body stores the attachment's key and content type in its attachment
element (ADR 0075 decides the element); the renderer turns it back into an
`Attachment` and writes Prose's `_blob.html.erb` figure:

```html
@template(image: Attachment, inGallery: Bool)
<figure class="attachment attachment--preview">
  @if inGallery {
    <img src={ image.url(ImageVariant.gallery) } srcset={ image.srcset([ImageVariant.card, .gallery]) }
         sizes="(max-width: 800px) 100vw, 800px" loading="lazy" decoding="async" alt="">
  } else {
    <img src={ image.url(ImageVariant.column) } srcset={ image.srcset([ImageVariant.card, .column, .retina]) }
         sizes="(max-width: 768px) 100vw, 768px" loading="lazy" decoding="async" alt="">
  }
</figure>
```

### A job storing bytes, and the private download

```swift
// ExportJob (draft 43): no request
export.file = try await context.application.cumulus.attachments.storePrivate(
    data, filename: export.downloadFilename, contentType: .zip)

// Admin.ExportDownloadsController.show, behind RequireAdmin
guard let file = export.file else { throw Abort.redirect(to: Routes.adminExports.path()) }
return try await req.attachments.download(file)     // streamed, Content-Disposition: attachment
```

### The API's loose asset (draft 36)

The JSON response type is ADR 0070's; `Created` and `AssetJSON` below only
show what goes into it.

```swift
let image = try await req.attachments.store(upload, accepting: .images)   // multipart part
// or, for the base64 form: try await req.attachments.store(bytes, filename: name, accepting: .images)
return Created(AssetJSON(url: baseURL.absolute(image.url), filename: image.filename,
                         contentType: image.contentType.description, byteSize: image.byteSize))
```

## Decisions

### 1. Image processing: shell out to the `vips` CLI (question 1)

Variants are built by running `vips thumbnail` as a child process, not by
linking libvips.

- **The build stays dependency-free.** No system-library target, no
  `pkg-config`, no change to `Package.swift`. Cumulus and every generated
  app still build on a host without libvips; CLAUDE.md's dependency line
  does not change. The runtime image gains one apt package
  (`libvips-tools`, which carries `vips` and `vipsheader`); the build
  image gains nothing.
- **Isolation is the stronger reason.** libvips decodes hostile input. A
  crash, a decoder bug, a runaway allocation or a hang kills a child, not
  the server, and a child can be killed on a timeout and capped
  (`VIPS_CONCURRENCY=1`, `VIPS_BLOCK_UNTRUSTED=1`, a small operation cache).
  In-process, a libvips segfault takes every request down with it, and Swift
  cannot cancel a C call.
- **The spawn is cheap next to the work.** A `fork`+`exec` costs
  milliseconds; resizing a 12 MP JPEG costs hundreds. Each variant is built
  once (decision 6), so the spawn is paid once per variant per upload.
- **macOS development:** `brew install vips`, documented in prose-swift's
  README. Without it, development and tests still run (decision 6, 11).
- **How it runs.** Foundation's `Process`, awaited through its
  `terminationHandler` resumed into a checked continuation, never
  `waitUntilExit()` first (the Linux hang recorded at
  `Sources/cumulus/Subprocess.swift:3-22`) and never a blocking wait on a
  cooperative-pool thread. Arguments are an array, never a shell string;
  every path passed is absolute and built from a key (decision 2), so a
  file name can neither inject an argument nor begin with `-`. stderr is
  captured (capped) for the typed error; stdout is discarded.
- **The command,** per transform (draft 11 pins the exact spelling):
  `vips thumbnail <in> <out>[Q=80,strip] <w> --size down` for `limit`
  (no upscaling, matching `resize_to_limit`), and
  `vips thumbnail <in> <out>[…] <w> --height <h> --crop centre` for `fill`
  (`resize_to_fill`). `thumbnail` applies the EXIF orientation and shrinks
  on load. Whether noble's libvips spells metadata stripping `strip` or
  `keep=none` (renamed around 8.15) is **unverified** and is draft 11's
  first check.
  *Amended 2026-12-16 (#438): noble's libvips is 8.15.1, which accepts
  both; `keep=none` is pinned. The command as built adds `--height
  10000000` to `limit` (without it a portrait is bounded by its height
  too), `--fail-on truncated`, `--export-profile srgb` and
  `--vips-cache-max=0`; see ADR 0084 G3.*

**Survey (prime directive 3).** A web search (2026-12-15) found Swift
wrappers of libvips: `t089/swift-vips` (Linux and macOS, needs libvips
≥ 8.12), `gh123man/SwiftVips` (partial), `TimOliver/VIPSKit` (Apple only)
and `ivantokar/hokusai`. **None was read or built for this ADR.** Each would
be a new framework dependency plus a system library at build time, needing
its own ADR; the in-process crash and hang argument above applies to all of
them. Recorded so a later ADR can revisit with numbers, not adopted.

**What draft 11 (#438) must prove, or this decision is amended:** the
command runs in `ubuntu:noble` with `libvips-tools` from a
`--static-swift-stdlib` binary; noble's libvips saves WebP; every transform
in the variant set comes out at the right size and format from one fixture;
EXIF metadata is stripped; a hung child is killed at the timeout; four
concurrent builds fit a 512 MB container; and the timing threshold in
decision 6. If WebP save is missing on noble, draft 11 stops and files it;
the fallback is `.original` for every WebP variant, recorded as an amendment.

*Rejected:*
- **A C shim over libvips (system-library target).** It puts libvips
  headers into every build, including macOS hosts and every `cumulus new`
  app, and a decoder crash or hang takes the server with it.
- **A Swift libvips package.** A new dependency (ADR required) with the same
  in-process exposure, and none was verified here.
- **ImageMagick or a pure-Swift codec.** Prose's pixels come from libvips;
  ImageMagick has the larger history of decoder CVEs, and pure-Swift
  WebP/JPEG encoding does not exist as a vetted package.

### 2. Disk layout: `storage/` on the `uploads` volume, one directory per key (question 2)

- **One service, Disk.** Owner decision 4. The storage service is an
  internal type; there is no public `StorageService` protocol and no
  `.s3`. Configured once with `app.cumulus.attachments.configure(root:variants:)`.
- **The root is `storage/`** (Rails' Disk default), outside `public/`.
  prose-swift moves the `uploads` volume's mount from `/app/public/uploads`
  to `/app/storage` (`compose.yaml`, `Dockerfile`'s `install -d -o 1000`),
  so originals, variants and private files all sit on the one volume that
  draft 51 backs up. Nothing stored lives outside it. Keeping the root
  under `public/` was rejected: `FileMiddleware` would serve the private
  subtree to anyone who learns a key, and the protection would depend on
  middleware order.
- **Keys** are 32 lowercase hex characters (16 bytes from
  `SystemRandomNumberGenerator`, as `SecureToken` draws). Not
  `SecureToken.urlSafe`: its base64url alphabet is case-sensitive (two keys
  could collide on macOS's case-insensitive APFS) and may begin with `-`,
  which a CLI reads as a flag. A key never comes from a filename; a string
  that is not exactly 32 `[0-9a-f]` characters is refused before any path is
  built.
- **Layout:**

  | What | Path under the root |
  |---|---|
  | public original | `public/<k0k1>/<k2k3>/<key>/original.<ext>` |
  | its variants | `public/<k0k1>/<k2k3>/<key>/<spec>.<ext>` |
  | private original | `private/<k0k1>/<k2k3>/<key>/original.<ext>` |
  | upload spool | `tmp/uploads/<random>` |

  `<ext>` is `jpg`, `png`, `gif` or `webp` from the sniffed type (decision 8),
  never from the client. Sharding by the first four characters keeps
  directories small, as Rails' Disk service does. One directory per key
  makes purge one `rmdir -r` (decision 9). `tmp/` is on the same filesystem,
  so storing a spooled upload is a `rename`, not a copy.
- **URLs:** `/uploads/<key>/original.<ext>` and `/uploads/<key>/<spec>.<ext>`.
  The URL prefix stays `/uploads/` so prose-swift's links keep their shape.

### 3. An attachment is an embedded value on the model; there is no `blobs` collection (question 3)

```swift
public struct Attachment: Codable, Sendable, Hashable {
    public let key: AttachmentKey           // validated 32-hex key
    public let filename: String             // the client's name, display only
    public let contentType: ImageType       // .jpeg, .png, .gif, .webp: sniffed
    public let byteSize: Int
    public var url: RoutePath { get }       // the original
    public func url<V: AttachmentVariant>(_ variant: V) -> RoutePath
    public func srcset<V: AttachmentVariant>(_ variants: [V]) -> String   // "…/limit-w400-webp80.webp 400w, …"
}

public struct PrivateAttachment: Codable, Sendable, Hashable {
    public let key: AttachmentKey
    public let filename: String
    public let contentType: HTTPMediaType   // stored as its string
    public let byteSize: Int
    // no url, no variants
}
```

- **A field type, stored as a sub-document** (`featuredImage: {key,
  filename, contentType, byteSize}`). It is a plain `Codable` value, not
  `@Embedded`: nothing queries inside it, and ADR 0021 already says an
  optional sub-document's own fields resolve to no path. The property
  itself resolves, so `Post.where(\.featuredImage == nil)` works (#437's
  `attachmentFieldRoundTrips`). No change to `@Model` or the macros.
- **Public and private are two types.** `PrivateAttachment` has no `url`, so
  "a private file served publicly" is a compile error, not a review
  finding. `Attachment` is always one of four raster types (decision 8), so
  every `Attachment` is variable and `url(_:)` never needs Rails'
  `variable?` fallback.
- **No checksum, width or height.** No Prose screen reads them: Prose never
  writes `width`/`height` on an `<img>`, and Rails' MD5 serves its own
  integrity check and S3. The pixel limit (decision 8) reads the header
  dimensions at store time without keeping them. Adding a field later is
  additive.
- **Why no `blobs` collection.** Serving needs no lookup: the key and
  extension in the URL find the file, and the extension gives the content
  type. A `blobs` collection would add a join on every render, a second
  write per upload and a consistency problem between two collections with
  no transactions (MongoKitten, single node), for no Prose screen.
- **Loose files** (the API's asset, rich-text images, #255) are an
  `Attachment` no model field holds: the API answers its URL, and a body
  stores its key and content type in the attachment element (ADR 0075
  decides the element and which keys the sanitizer lets through). Purging a
  body's images when a post is deleted, and sweeping orphans, are not built
  (out of scope); a body's images stay on disk, as unattached blobs do in
  Rails until `unattached` is swept.
- **Lexxy's direct upload (#255), later.** Lexxy imports
  `@rails/activestorage`'s `DirectUpload` (#255). Its protocol is a JSON
  POST that reserves a blob and answers an upload URL, then a PUT of the
  bytes. The Cumulus path, when #255 pulls it, is a pair of routes: a
  reservation answering a signed, expiring token (ADR 0041's
  `SignedMessage`: key, byte size, content type, expiry; no database row),
  and a PUT route with `.acceptingUploads(upTo:)` that streams the body to
  `tmp/`, sniffs it, and renames it into place. Nothing in this ADR blocks
  it: it needs only `store` and the key layout. It is not designed further
  here.

*Rejected:* `has_one_attached`-style declarations
(`static let attachments = [\.featuredImage]`) that `save` and `delete`
honour. A hidden hook, more magic than it's worth (ADR 0040 decision 8);
decision 9's explicit helper is three lines.

### 4. The body limit is declared per route; upload routes stream to disk (question 4)

- **Default unchanged.** Every POST, PATCH and PUT in the route table keeps
  the 1 MiB collected body (`Cumulus+Routes.swift:103-109`). A larger body
  is 413 before any filter, as today.
- **`.acceptingUploads(upTo: ByteCount)`** on `Resources`, `Resource`,
  `PostRoute` and member routes (ADR 0057) marks that route's write
  methods as upload routes. `ByteCount` is Vapor's (string and integer
  literals, `Utilities/ByteCount.swift:13-30`). `cumulus routes` prints the
  limit beside the route (a new `RouteEntry` field).
- **Upload routes register with `body: .stream`**
  (`HTTPBodyStreamStrategy.stream`, `RoutesBuilder+Method.swift:5-26`), and
  the Cumulus handler reads `req.body` as an `AsyncSequence`
  (`Concurrency/RequestBody+Concurrency.swift:77`) before anything else:
  - a `Content-Length` over the limit is 413 at once; a body that passes the
    limit while streaming is 413 at the first byte over, and its spool files
    are removed;
  - a multipart body is fed to MultipartKit's `MultipartParser`
    (`multipart-kit` 4.7.1, already in Vapor's graph, `vapor/Package.swift:64,105`;
    a non-`Sendable` class, so it lives inside that one task). Text parts are
    kept in memory, capped at 1 MiB together; each file part is written as
    it arrives to a file in `tmp/uploads/`;
  - a URL-encoded body on an upload route is collected in memory up to
    1 MiB, as on any route.
- **Order is unchanged** (ADR 0027 decision 3, ADR 0029 decision 7): the
  body is read, then the form token is checked, then `_method`, then the
  filters and the action. **The cost of an unauthenticated upload** is
  therefore bounded and documented: up to the route's limit in disk writes
  per request (not memory), removed when the request ends. Peak memory per
  upload request is the text parts plus one chunk. This is the honest bound;
  checking the session before the body would mean reading the token from a
  header only, which breaks no-JS forms.
  *Amended 2026-12-16 (#502): as built, the bound is 1 MiB of text parts
  and file-part names and types, plus 16 KiB of header bytes for the part
  being read, plus Vapor's buffered chunks (high-water mark 20), plus the
  reader's own short-lived copies of the chunk it is handling. The reviews
  of PR #490 found each term.*
- **Spool cleanup.** The route wrapper removes every spool file the request
  made when the handler returns or throws. A stored upload has already been
  renamed out of `tmp/`. A boot handler empties `tmp/uploads/` (a crash
  leaves files behind).
- **MCP's 16 MiB base64 JSON bodies** (draft 37) are not multipart and
  cannot be spooled by part. The mechanism they fit is the same route-level
  declaration: ADR 0070 decides whether to add a collected-in-memory form
  (`.acceptingBody(upTo:)`) behind bearer auth. This ADR adds only
  `acceptingUploads`.
- **Limit for Prose:** 10 MiB on the post, profile, settings and newsletter
  settings writes and the API asset route. Phone photos are 3–8 MB; the
  pixel limit (decision 8) is the real guard.

*Rejected:*
- **Raising the global cap.** Every public POST (comments, subscribe) would
  let an anonymous client make the server buffer 10 MiB in memory.
- **Collecting upload routes in memory at their limit.** 10 MiB × concurrent
  unauthenticated requests is a memory DoS in a 512 MB container.
- **Reading the token and `_method` from the first parts and refusing early.**
  Part order is the browser's DOM order, not a guarantee.

### 5. Multipart forms, the form token and `_method` (question 5, #230)

- **`req.form(T.self)` reads `multipart/form-data` too,** under the same
  Draft rules as URL-encoded bodies (ADR 0027 decision 3: blank → `nil`,
  absent `Bool` → `false`, last repeated value wins, `\r\n` → `\n`, the same
  `Date`/`Decimal`/`ObjectID` parsing and errors). Text parts go through the
  existing `FormDecoder` value path; MultipartKit's `FormDataDecoder` is
  **not** used, because it differs on all of those rules (ADR 0027 decision 3
  records why) and it silently drops a truncated final part (it never checks
  that the parser reached the closing boundary,
  `FormDataDecoder/FormDataDecoder.swift:64-87`).
- **`UploadedFile` is the only type a file part can decode into:**

  ```swift
  public struct UploadedFile: Decodable, Sendable {
      public let filename: String          // sanitised, display only
      public let declaredContentType: String?   // the client's; never trusted
      public let byteCount: Int
      // the spool file is internal; `req.attachments.store` takes it
  }
  ```

  A file part for a `String` field, or a text part for an `UploadedFile`
  field, is `FormError.invalid(field:)`. An empty file input
  (`filename=""`, zero bytes) is `nil` for `UploadedFile?` and
  `FormError.missing` for a required one. A file part reaches a Draft only
  through a declared `UploadedFile` field, so `role=admin` cannot arrive as a
  file and a file cannot arrive as text.
  *Amended 2026-12-16 (#502): a blank text part sent for an
  `UploadedFile?` field, and an empty file input sent for an optional field
  of any other type, are each `nil`, as a blank value is; for a required
  field each is `FormError.invalid(field:)`.*
- **Malformed bodies are 400, never a trap.** `MultipartParser.init`
  preconditions a non-empty boundary (`MultipartParser.swift:51-53`), so a
  missing or empty `boundary` parameter is `FormError.unreadable` **before**
  the parser is made. A body that ends before the closing boundary (the
  parser has no "finish" check; Cumulus tracks that the epilogue was
  reached), a part with no `name`, and a parser syntax error are each
  `FormError.unreadable`. A wildcard content type stays 415.
- **The form token in a multipart body.** `FormToken.submitted`
  (`Security/FormToken.swift:39-45`) also reads `authenticity_token` from the
  multipart text parts. A no-JS multipart form passes on its field; a
  multipart POST with neither the field nor `X-CSRF-Token` is 422. Turbo
  sets `X-CSRF-Token` on every non-safe fetch from the `csrf-token` meta
  (vendored `turbo.min.js`, `prepareRequest`), and its `FetchEnctype`
  includes `multipart/form-data`, so JS-on forms already pass on the header.
- **`_method` in a multipart body (#230).** `MethodOverride.choice`
  (`Routing/MethodOverride.swift:32-41`) reads `_method` from the multipart
  text parts too, under the URL-encoded rules (400 unknown, 404 undeclared).
  It is found without a file part in memory, because file parts are spooled
  (decision 4). This matters with JavaScript on: Turbo has no `_method` code
  (ADR 0027 decision 2), so a Turbo-submitted edit form with a file POSTs
  multipart with `_method=patch` in the body.
- **Only upload routes accept multipart.** On a route without
  `acceptingUploads`, `req.form` still answers 415 for multipart, so a file
  can't be pushed at a 1 MiB route at all.
- **Filenames.** The client's filename is kept for display only: path
  components are dropped (everything to the last `/` or `\`), NUL and
  control characters are removed, it is truncated to 255 bytes of UTF-8,
  and an empty result becomes `upload`. It never reaches a path (keys do,
  decision 2).
  *Amended 2026-12-16 (#502): a result that is exactly `.` or `..` also
  becomes `upload`.*

### 6. Variants: named, typed, built lazily on first request (question 6)

- **The app declares one finite set,** an `AttachmentVariant` enum (a
  `CaseIterable & Sendable` protocol with `var transform: ImageTransform`),
  registered with `configure(root:variants:)`. `ImageTransform` is
  `.limit(width:format:)` or `.fill(width:height:format:)`; `Format` is
  `.webp(quality:)`, `.original` or `.mailSafe` (the original if JPEG, PNG
  or GIF; PNG if the original is WebP, so a WebP upload still mails). A
  template can only name a case of the app's enum, so a typo is a compile
  error, and every URL the app can render names a registered transform.
- **The URL names the transform, not the case:**
  `/uploads/<key>/limit-w768-webp80.webp`, `fill-400x225.jpg`,
  `limit-w1072-mail.png`. Changing `.column`'s width changes its URL, so
  variant URLs are immutable and can be cached forever (decision 7). The
  `<ext>` is the output format's, resolved against the original's type.
- **Lazy (Rails' behaviour).** The serving middleware (decision 7) answers a
  variant URL from disk if the file exists. If not, and the spec is in the
  registered set, and the original exists, it builds the variant with `vips`
  (decision 1) into a temporary file beside it, renames it into place
  (so no partial variant is ever served), and serves it. A spec outside the
  set is 404 without touching vips: an attacker cannot ask for arbitrary
  sizes, and the work any client can cause is bounded by
  (stored images × registered variants), each built once.
- **Bounded concurrency.** An actor admits at most N builds at once (default
  2; draft 11 sets it from the memory numbers) and coalesces concurrent
  requests for the same variant into one build. A build has a timeout
  (default 30 s) after which the child is killed and the request is 503;
  the next request tries again.
- **A failed build** (truncated original, vips error) is logged with the key
  and spec, answers 500's page, and leaves no file behind. It is not cached
  as a failure; draft 11 records whether that needs a negative cache.
- **vips absent.** Outside development and testing, boot is refused when a
  variant set is registered and `vips --version` does not run (the ADR 0042
  decision 4 pattern). In development and testing, a variant URL serves the
  original with `no-cache` and logs once, so a Mac without `brew install
  vips` still shows pages.
- **Why not eager in a job.** Eager needs the set of variants per field at
  store time, a job, and a document update when it finishes (or templates
  that guess whether a variant exists). Lazy needs none of that, and Prose
  does it. **Draft 11's numbers can amend this:** if building a post's
  first-view set (the 768 `src` plus OG) from a 24 MP JPEG exceeds 2 s p50
  in the container, a `store` that enqueues a warm-up job for that set is
  added (the lazy path stays as the fallback).
  *Amended 2026-12-16 (#438): measured on arm64, the set is 0.32 s p50
  raw and 0.341 s p50 through the app, so lazy stands and no warm-up job
  is added; see ADR 0084.*
- **A non-image has no variants** by construction: `Attachment` is always
  raster (decision 8) and `PrivateAttachment` has no `url(_:)`.

### 7. Serving: one middleware owns `/uploads/`; private files only through `download` (question 7)

- **`AttachmentMiddleware`**, installed by `configure`, before
  `FileMiddleware`, owns the `/uploads/` prefix and never falls through, as
  `AssetMiddleware` owns `/assets/` (`Assets/AssetMiddleware.swift:5-35`). It
  parses `/<key>/<name>.<ext>` strictly (a malformed key or name is 404
  before any filesystem access), maps it to the sharded path under
  `storage/public/`, and streams with `req.fileio.asyncStreamFile(at:)` (as
  `AssetMiddleware.swift:42-43` does). It never reads `storage/private/`.

  *Amended 2026-12-17 (#558): it no longer calls `asyncStreamFile`; it opens
  the file once and streams from that descriptor. See ADR 0084's amendment
  of the same date.*
- **Headers on every served file:** `Content-Type` from the extension
  (four raster types only), `X-Content-Type-Options: nosniff`,
  `Content-Disposition: inline`, and in production
  `Cache-Control: public, max-age=31536000, immutable` (keys and specs never
  change meaning, decision 6). Development and testing send `no-cache`.
- **Private files** (`PrivateAttachment`, the export) live under
  `storage/private/` and have no URL. `req.attachments.download(_:)` streams
  one with its stored content type, `nosniff`,
  `Content-Disposition: attachment; filename="…"` (the ADR 0045 filename
  rules) and `Cache-Control: private, no-store`, without loading it into
  memory. The admin filter in front of the route is the only gate, as
  Prose's `require_admin` (`export_downloads_controller.rb:10`).

  *Amended 2026-12-24 (#580): it opens the file once and streams from that
  descriptor, as the middleware does. See ADR 0092 decision 4's amendment of
  the same date.*

### 8. Upload safety: sniff, allowlist raster, cap pixels (question 8)

- **Sniffed, never declared.** `store(_:accepting: .images)` reads the
  leading bytes: JPEG (`FF D8 FF`), PNG (`89 50 4E 47 0D 0A 1A 0A`), GIF
  (`GIF87a`/`GIF89a`), WebP (`RIFF`….`WEBP`). Anything else, including SVG,
  HTML renamed `.png`, PDF, HEIC and an empty file, is refused. The client's
  content type and extension are ignored. **Public attachments are always
  one of these four** (owner decision 2, raster-only); the API's loose
  assets (draft 36) accept `.images` only, a deliberate tightening of
  `assets_controller.rb:6`.
- **Refusal is a validation error, not a 500.** `attach` (decision 9) turns
  a refused file into `ValidationFailed<M>` on that field ("must be a JPEG,
  PNG, GIF or WebP image"), so the form re-renders with 422. `store` alone
  throws a typed `AttachmentRefused` (`.notAnImage`, `.tooManyPixels`,
  `.empty`) for the API to map to its JSON error.
- **Pixel limit.** Before storing, Cumulus reads the declared dimensions
  from the header (PNG `IHDR`, GIF logical screen, WebP `VP8 `/`VP8L`/`VP8X`,
  JPEG `SOFn`) in Swift, with no decoder, and refuses more than 40
  megapixels (a 24 MP phone photo fits; a 50000×50000 PNG bomb does not). A
  header that cannot be read is `notAnImage`. vips never sees a refused
  file, and the child's own memory and timeout caps (decision 1) are the
  second line.
- **Never inline from the origin unless raster:** only the four types are
  ever served by the middleware, all `inline` with `nosniff`; private files
  are always `attachment`. SVG and HTML never reach `storage/public/`.
- **Path traversal:** keys are validated hex (decision 2), filenames never
  reach a path (decision 5), the middleware parses its path strictly, and
  spool names are random.
- **Metadata:** variants strip EXIF, including GPS (decision 1). The
  **original is served as uploaded**, EXIF included, as Rails does; the only
  originals Prose links are the site OG image and email logo, which admins
  upload. Stripping originals would mean re-encoding them, which this ADR
  does not do; recorded as a known gap.

### 9. Attach and purge are explicit calls; the file goes only after the save (question 9)

```swift
extension AttachmentStore {
    /// Stores `file` (when not nil), sets `model[keyPath: field]`, runs `save`,
    /// then purges the replaced file. If `save` throws, the new file is
    /// deleted, the field is restored, and the error is rethrown.
    public func attach<M: Model>(
        _ file: UploadedFile?, to field: WritableKeyPath<M, Attachment?>, of model: inout M,
        accepting: AcceptedTypes = .images, save: (inout M) async throws -> Void
    ) async throws

    public func purge(_ attachment: Attachment?) async
    public func purge(_ attachment: PrivateAttachment?) async
}
```

*Extended 2026-12-26 (ADR 0094, #554): `attach` takes `on:` and writes the
field itself after `save`, the field must be in `readonlyFields`, and
`attach` of a stored image and `purge(_:of:on:)` were added.*

- A `nil` file runs `save` and touches nothing (an edit that leaves the
  input empty keeps the image).
- **No orphan, no premature delete.** The old file is removed only after
  `save` returned; a `ValidationFailed` (or any error) deletes the new file
  and restores the old field value, so the re-rendered form shows the stored
  image. This is the Rails ≥ 6 order (upload after commit, purge after
  replace).
- **Purge is inline, not a job.** Removing one key directory is a few
  `unlink`s; a job would add a Mongo round-trip and a retry policy for no
  gain. A purge failure is logged, not thrown: the document is already
  saved, and a leftover directory is an orphan, not corruption. A crash
  between save and purge leaves an orphan too; a sweeper is out of scope.
- **Delete purges explicitly** after `delete(on:)` reports a removal
  (ADR 0067), as the controller above does. Exports purge in their cleanup
  job (draft 43).
- `attach` lives in CumulusData (it needs `Model` and builds
  `ValidationFailed<M>` through its `package` initializer); `store`,
  `purge`, `download` and the middleware live in CumulusCore.

### 10. The path fields are replaced, not migrated (question 10)

`Post.featuredImagePath`, `Identity.avatarPath` and
`SiteSetting.defaultOGImagePath` become `featuredImage: Attachment?`,
`avatar: Attachment?` and `defaultOGImage: Attachment?`;
`SiteSetting.emailHeaderLogo: Attachment?` and `Export.file:
PrivateAttachment?` are new. Prose never ran in production and holds no
data (owner, 2026-12-15), so nothing is migrated. prose-swift's seeds
(`app/seeds/DevUploads.swift`, `db/seeds/uploads/*.png`) store their
placeholder images through `attachments.store` instead of copying files
into `public/uploads/`. That is draft 23's change; the importer is retired
by draft 49.

### 11. Testing: a temp-dir root, multipart helpers, vips optional (question 11)

- **`TestBrowser`** gains a multipart submit: fields, one or more files
  (bytes, filename, declared type) and the form token, documented for app
  tests. It builds the body with MultipartKit's `MultipartSerializer`.
- **A temp-dir root per test application**: `configure(root:)` pointed at a
  fresh directory under the system temp dir, removed when the test ends.
- **Fixtures are generated,** not downloaded: tiny valid JPEG/PNG/GIF/WebP
  byte arrays for the sniffing tests, and vips-generated large images for
  draft 11.
- **vips is optional on the test host.** Tests that build variants skip
  cleanly when `vips --version` fails, as Mongo tests do without mongod.
  Everything else (sniffing, pixel limits, storage, serving originals,
  multipart, the dev fallback of decision 6) runs without it.

## Variant mapping (acceptance: every row of the issue's table)

| Prose call site | Variant | Notes |
|---|---|---|
| post show / admin preview, 400/768/1536, `src` 768 | `.card`, `.column`, `.retina` | as Prose |
| OG / JSON-LD 1200 | `.og` | as Prose |
| rich-text image 400/768/1536 | `.card`, `.column`, `.retina` | as Prose |
| rich-text gallery 400/800 | `.card`, `.gallery` | used when #255 lands |
| rich-text `fallback:` 1024×768 / 800×600 | **dropped** | only reached for previewable non-images (`responsive_image_tag`'s `unless attachable.image?`); uploads are raster-only, so it is dead |
| author index fill 96 WebP | `.avatar96` | as Prose |
| author page fill 128 WebP | `.avatar128` | as Prose |
| admin profile fill 96 original | **merged into `.avatar96`** | same pixels on an admin-only page; one variant fewer |
| related posts fill 400×225 original | `.related` | as Prose (`.original`) |
| digest 1072 original | `.digest` (`.mailSafe`) | fixes Prose: a WebP original no longer mails as WebP |
| default OG image, email logo | original (`image.url`) | as Prose (`site_helper.rb:16`) |

## Threats and the test that covers each

| Threat | Guard | Test (draft) |
|---|---|---|
| Stored XSS through an uploaded file (SVG, HTML as `.png`) | sniffed raster allowlist; only four types under `public/`; `nosniff` | `contentTypeIsSniffedNotDeclared`, `svgRefusedAsImage` (10); `servedAttachmentHeaders` (10) |
| Memory DoS through the body cap | 1 MiB default; upload routes spool to disk, 413 at limit+1 before filters | `plainRouteKeepsFormLimit`, `uploadOverLimitIs413`, `uploadSpoolsFilesNotMemory` (09) |
| Spool files left behind | removed when the handler returns or throws; boot sweep | `uploadTempFilesRemovedAfterError` (09) |
| Path traversal | hex keys; filenames never paths; strict middleware parse | `filenameIsNotAPath` (09); `storageKeysCannotTraverse`, `uploadsPathCannotTraverse` (10) |
| Decompression bomb | Swift header read, 40 MP cap before vips; child timeout and caps | `pixelBombRefusedBeforeVips` (10); bomb row of draft 11's failure modes |
| A private file served publicly | `PrivateAttachment` has no URL; `storage/private/` never served | `privateAttachmentHasNoPublicURL`, `uploadsNeverServesPrivate` (10) |
| Arbitrary variant sizes as CPU DoS | only registered specs build; bounded concurrency | `unregisteredVariantIs404` (10), `concurrentVariantRequestsBuildOnce` (11) |
| A vips crash or hang taking the server down | child process, timeout kill | hung-child row of draft 11 |
| CSRF on multipart forms | token read from multipart field or header | `multipartFormTokenField`, `multipartWithoutTokenIs422` (09) |

## Rails analogue and the divergence

Active Storage: `has_one_attached`, `ActiveStorage::Blob`, the Disk service,
`variant(resize_to_limit:/resize_to_fill:)` through image_processing and
ruby-vips, `rails_blob_path`, `send_blob_stream`, `purge_later`, and
`Rack::MethodOverride` reading `_method` from multipart. The deliberate
differences:

- **Variants are a typed, finite enum,** not option hashes at each call
  site. Swift cannot build a signed variant URL from an arbitrary hash at
  runtime the way Rails does with `variation_key`; it does not need to, since
  the server accepts only the registered set.
- **An attachment is a value on the model,** not a polymorphic
  `active_storage_attachments` row and a `blobs` row.
- **Public and private are two types,** where Rails relies on the developer
  not calling `url_for` on a private blob.
- **No callbacks:** `attach` and `purge` are explicit calls (ADR 0040
  decision 8).
- **Content types are sniffed and limited to raster images** on the server;
  Rails trusts the client unless the app adds a validation.
- **Variants are made by a child process,** not in-process FFI.
- **No direct uploads** until #255 pulls them (decision 3), and no S3
  (owner decision 4).

## Alternatives rejected (beyond those in each decision)

- **`Attachment.Variant` as open static values** (`static let card = Variant(width: 400, …)`,
  the issue's sketch). The framework cannot enumerate an extension's
  `static let`s, so it could not refuse unregistered sizes without a second
  registration list that can drift. The enum gives the allowlist for free.
- **Variant URLs naming the case** (`/uploads/<key>/column.webp`). Changing
  a case's transform would serve stale bytes from every cache.
- **Signed variant URLs (Rails' `variation_key` + signature).** It solves
  arbitrary hashes, which the enum removes; more machinery than it's worth.
- **Naming the service `req.storage`.** Vapor already has
  `Request.storage` and `Application.storage` (`Request.swift:260`,
  `Application.swift:18`), so the issue's sketch would not compile. The
  accessor is `req.attachments` / `app.cumulus.attachments`.

## What the implementation touches

- **CumulusCore**
  - `Forms/`: `MultipartBody` (streamed parse into text parts and spool
    files), `UploadedFile`, `Request+Form.swift` (multipart branch, doc
    comment), `FormDecoder` (file-part path), `FormError` (doc).
  - `Routing/`: `acceptingUploads(upTo:)` on route values, a body policy on
    the registrar, `.stream` registration and the spooling wrapper in
    `Cumulus+Routes.swift`, `RouteEntry`'s limit column, `MethodOverride`
    reading multipart.
  - `Security/FormToken.swift`: multipart field.
  - `Storage/` (new): `AttachmentStore` (`configure`, `store`,
    `storePrivate`, `purge`, `download`), `Attachment`, `PrivateAttachment`,
    `AttachmentKey`, `ImageType`, `AttachmentRefused`, `ImageSniffer`
    (magic bytes and header dimensions), `AttachmentVariant`,
    `ImageTransform`, `VariantBuilder` (actor; runs `vips`),
    `AttachmentMiddleware`, `AttachmentBootHandler` (writable root, vips
    present, spool sweep).
- **CumulusData:** `AttachmentStore.attach(_:to:of:accepting:save:)`.
- **CumulusTesting:** `TestBrowser` multipart submit; a temp-root helper.
- **CumulusFixtures:** one form with a file field and `_method=patch`, a
  model with `Attachment?`, a variant enum.
- **cumulus-conventions skill:** an "Attachments" section.
- **No new dependency and no `Package.swift` change.** MultipartKit 4.7.1
  is already resolved through Vapor, and Vapor re-exports it
  (`@_exported import MultipartKit`, `vapor/Sources/Vapor/Exports.swift:30`),
  so `import Vapor` in CumulusCore reaches `MultipartParser` and
  `MultipartSerializer`. CLAUDE.md's dependency line does not change. The
  runtime image gains the system package `libvips-tools` (prose-swift's
  `Dockerfile`; draft 11 names the exact packages). That is an app image
  change, not a Cumulus build dependency.

### Tests each draft must add

- **#436 (draft 09):** `multipartDraftMatchesURLEncoded`, `emptyFileInputIsNil`,
  `filePartInTextFieldIsInvalid`, `filenameIsNotAPath`,
  `malformedMultipartIs400` (missing/empty boundary, truncated body, no
  `name`), `multipartMethodOverride` (with a file field),
  `multipartFormTokenField`, `multipartWithoutTokenIs422`,
  `uploadOverLimitIs413`, `plainRouteKeepsFormLimit`,
  `multipartOnPlainRouteIs415`, `uploadSpoolsFilesNotMemory`,
  `uploadTempFilesRemovedAfterError`; the fixture app's end-to-end upload;
  a `swift:6.2-noble` run.
- **#437 (draft 10):** `storageKeysCannotTraverse`, `uploadsPathCannotTraverse`,
  `contentTypeIsSniffedNotDeclared`, `svgRefusedAsImage`,
  `pixelBombRefusedBeforeVips`, `servedAttachmentHeaders`,
  `privateAttachmentHasNoPublicURL` (a compile-fail fixture:
  `PrivateAttachment` has no `url`), `uploadsNeverServesPrivate`,
  `downloadStreamsLargeFile`, `unregisteredVariantIs404`,
  `variantFallsBackToOriginalWithoutVipsInDevelopment`; Mongo:
  `attachmentFieldRoundTrips`, `replacePurgesOldFile`,
  `failedSaveLeavesNoOrphan`, `storageFailureWritesNoDocument`;
  `storeFromJobContext`, `bootRefusesUnwritableStorage`; a container check
  writing as uid 1000 to a named volume.
- **#438 (draft 11):** `proseVariantSizes` (every `ImageVariant` transform
  from one 4000×3000 JPEG; `limit` never upscales; `.mailSafe` from a WebP
  gives PNG), `variantStripsExif`, `concurrentVariantRequestsBuildOnce`,
  `failedBuildLeavesNoVariant`, `hungVipsIsKilled`; the container probe and
  transcript its issue lists, including the 2 s threshold of decision 6 and
  `bootRefusesWithoutVips`.

## Out of scope

- S3 or any object storage and direct uploads to it (owner decision 4).
- Direct uploads for Lexxy (#255): the shape is sketched in decision 3, not
  built.
- The rich-text attachment element and its sanitizer rules (ADR 0075,
  draft 07/16).
- An orphan sweeper, purging a body's images on delete, mirrors, CDNs.
- Video and PDF previews; HEIC input (refused by the sniffer; draft 11
  records what an iPhone upload does).
- Stripping metadata from originals (decision 8 gap).
- `has_many_attached` (its one Prose use, `Message`, is dropped, owner
  decision 3).
- AI image generation (draft 40), which stores bytes through `store`.

## Consequences

- #436, #437 and #438 build against this ADR; `needs-adr` comes off them
  once it is accepted.
- #437's illustrative `req.storage` becomes `req.attachments`, and its
  `app.cumulus.storage.use(.disk(root: "public/uploads/"))` becomes
  `configure(root: …"storage/", variants:)`.
- #438's illustrative `variant(.limit(width: 768), format: .webp(quality: 80))`
  becomes the registered enum; the lazy-versus-eager call is confirmed or
  amended by its timing numbers against decision 6's 2 s threshold.
- prose-swift (draft 23, with draft 51's backup): the `uploads` volume is
  mounted at `/app/storage`, not `/app/public/uploads`; the runtime image
  adds `libvips-tools`.

## Settled by the sibling ADRs

Three additions the M5 designs written alongside this one ask of it, accepted
here so #437 builds them:

- **A JSON body on an upload route** is collected like a URL-encoded one, up
  to 1 MiB (ADR 0070, the API's base64 asset form). Larger is a 413.
- **`Attachment(rebuiltFrom:)`**, a public initializer that rebuilds an
  `Attachment` from a rich-text element's key, content type, filename and
  size (ADR 0075).
- **`req.attachments.exists(_:) async -> Bool`**, true only for a file in
  *public* storage, so a forged or private key in a post body renders
  nothing (ADR 0075).

**Owner confirmed, 2026-12-15:** the `uploads` volume moves to
`/app/storage`; the admin profile's avatar is the WebP variant; the digest
mails WebP originals as PNG (`.mailSafe`); uploads are capped at 10 MiB and
images at 40 megapixels.
