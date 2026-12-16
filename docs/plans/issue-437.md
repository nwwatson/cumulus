# Issue #437: Core/ODM: attachments and the storage service (per the ADR from draft 01)

Planned 2026-12-16 against `master` at `b3a0b40` (the #439 merge; #436 is
`88b0ad6`). Labels: `area:odm`, `area:core`, `kind:feature`,
`complexity:high`. Blocked by #428 (ADR 0069, accepted) and #436 (merged).

## Understanding

Build the storage half of ADR 0069: a Disk store under `storage/`, the
`Attachment` and `PrivateAttachment` values a model holds, server-side image
sniffing with a 40-megapixel cap, the `/uploads/` middleware, the streamed
private download, the explicit `attach` and `purge` calls, and the boot
checks. ADR 0069 governs; the issue's "Changes from the accepted M5 ADRs"
section and ADR 0069 override the issue's sketch wherever they differ:

| Issue sketch | What is built (ADR 0069) |
|---|---|
| `req.storage`, `app.cumulus.storage.use(.disk(root:))` | `req.attachments`, `app.cumulus.attachments.configure(root:variants:)` (Vapor owns `storage`) |
| root `public/uploads/` | root `storage/` with `public/`, `private/`, `tmp/uploads/`; URL prefix stays `/uploads/` |
| keys from `SecureToken` | 32 lowercase hex characters (16 random bytes); not `SecureToken.urlSafe` |
| `Attachment` with a `checksum` | `key`, `filename`, `contentType`, `byteSize` only (decision 3) |
| `store(file, accepting:)` then `save` purges | `attach(_:to:of:accepting:save:)` in CumulusData (decision 9) |
| `store(…, visibility: .private)` | `storePrivate(…)` returning `PrivateAttachment` |
| `download(file, disposition:)` | `download(_:)`, always `attachment` |

**What belongs to #437 and what to #438 (image variants).** The issue says
variants are out of scope; its amendments then add `unregisteredVariantIs404`
and `pixelBombRefusedBeforeVips`, and ADR 0069's "Tests each draft must add"
also puts `variantFallsBackToOriginalWithoutVipsInDevelopment` under #437.
#438's own body says it adds no API and "exercises the variant API that the
ADR defines". Read together:

- **#437 builds everything that does not run `vips`:** `AttachmentVariant`,
  `ImageTransform`, the registered set in `configure(root:variants:)`,
  `Attachment.url(_:)` and `srcset(_:)`, the spec names in URLs, the
  middleware's parse of a variant URL, the 404 for a spec outside the set,
  serving a variant file that is already on disk, the development and
  testing fallback to the original, and the Swift header read behind the
  40-megapixel cap.
- **#438 builds everything that does:** `VariantBuilder` (the actor, the
  child process, the timeout, the coalescing), the vips half of
  `AttachmentBootHandler` (`bootRefusesWithoutVips`), the timing and memory
  numbers, and the bomb's second line of defence in the child.
- `pixelBombRefusedBeforeVips` in #437 proves the refusal happens at
  `store`, with nothing written under `public/`. No vips exists yet, so
  "before vips" holds by construction; #438 keeps the test and adds the
  child-side row.

**Already done by #436, verify only:** ADR 0069's "a JSON body on an upload
route is collected like a URL-encoded one, up to 1 MiB" is
`UploadBody.reading` (`Sources/CumulusCore/Routing/UploadRoute.swift`).

**How this meets what #439 landed (`b3a0b40`).**

- *Size cap.* The 10 MiB upload cap is the route's
  `.acceptingUploads(upTo: "10mb")`, declared by the app (ADR 0069
  decision 4). Storage adds no size constant of its own, so a job can store
  any bytes. `acceptingBody(upTo:)` (ADR 0070) is a different mechanism and
  cannot share a route value with `acceptingUploads`
  (`RouteError.bodyAndUploads`, ADR 0081). An API asset route (#463) that
  takes multipart uses `acceptingUploads` inside
  `Group(formToken: .skip, errors: .json)`; its base64 JSON form is then
  collected up to 1 MiB. Nothing in #437 changes either modifier.
- *422 answers.* An HTML write action catches `ValidationFailed<M>` from
  `attach` and returns `FormOutcome.invalid(…)`. Inside
  `Group(errors: .json)`, `ValidationFailed` already answers 422
  (`JSONErrorDescribing`). A bare `store` throws `AttachmentRefused`; this
  plan makes it `JSONErrorDescribing` too (gap G5), so a JSON API answers
  422 without a `catch`. Actions returning `any WriteResponse` need nothing
  new.
- *Boot hook.* `routes(_:)` now runs `RouteBootHook`s and installs
  once-only lifecycle handlers; the upload-route check (step 7) uses the
  same place.

**Found while planning (probed, Swift 6.4.4, macOS):** Swift Testing has its
own `Attachment` type. A file that imports both `Testing` and `CumulusCore`
and writes the bare type name fails with `'Attachment' is ambiguous for type
lookup in this context`. `CumulusCore.Attachment` compiles. Inferred uses
(`post.featuredImage?.url`) are unaffected. The ADR's name is settled; test
files, including `@Model` structs declared in test files, must write
`CumulusCore.Attachment`. See Risks and the open question.

**Not done in this repository:** the criterion "prose-swift's Disk root is
on the `uploads` volume". ADR 0069 "Consequences" assigns the move to
`/app/storage` to draft 23, and #450's body already lists it ("Remount the
`uploads` volume at `/app/storage`"). This plan does not touch prose-swift.
It records the carry-over in the M5 ledger and the PR body (step 12).

## Milestone

M5, "Rails Prose can be turned off" (docs/PRD.md §5). The Prose need: six
kinds of stored file (`post.rb:25`, `identity/profileable.rb:5`,
`site_setting.rb:14`, `site_setting/email_branding.rb:23`, `export.rb:8`,
`api/v1/assets_controller.rb:5-15`), none of which prose-swift can upload.
First consumer #450 (featured image), then #449, #448, #447, #463, #470.
Owner decision 4 (docs/issues/m5/README.md): storage is Disk on a volume, no
S3. Owner decision 5 (keys from the environment) does not apply: storage has
no key, and the framework reads no environment variable; the app passes the
root in `configure`.

## ADR Coverage

**Covered.** ADR 0069 (accepted 2026-12-15) decisions 2, 3, 6 (the parts
listed above), 7, 8, 9 and 11, plus its "Settled by the sibling ADRs"
section for `Attachment(rebuiltFrom:)` and `exists(_:)` (ADR 0075). ADR 0079
names what #436 built. ADR 0042 decision 4 is the boot-refusal pattern; ADR
0040 decision 8 is why there is no save hook. No dependency is added.

**No ADR is edited.** ADR 0069 names several things without spelling them.
Following #436 (ADR 0079) and #439 (ADR 0081), each gap below has one
proposed spelling. **The pipeline stops at the plan gate until the owner
accepts them**; step 1 then records them as a new extends-record,
`docs/adr/0082-attachment-storage-spellings.md` (next free number by `ls`;
no open PR claims one). G11 and G12 are readings that narrow ADR 0069's text,
not only names, so they need an explicit yes.

- **G1. The store's type.** One `public struct AttachmentStore: Sendable`,
  returned by both `Request.attachments` and
  `Application.Cumulus.attachments`. Two configure spellings:
  `configure(root: String) throws` (decision 11 uses it) and
  `configure<V: AttachmentVariant>(root: String, variants: V.Type) throws`.
  It throws `AttachmentError.rootNotAbsolute` for a relative root (every
  path handed to `vips` later must be absolute, decision 1). A second call
  replaces the root and the set; the middleware and handler install once.
- **G2. Bytes are `Data`.**
  `store(_ bytes: Data, filename: String, accepting: AcceptedTypes) async throws -> Attachment`
  and
  `storePrivate(_ bytes: Data, filename: String, contentType: HTTPMediaType) async throws -> PrivateAttachment`.
  `accepting:` has no default on `store` (the ADR always writes it) and
  defaults to `.images` on `attach` (decision 9's signature).
- **G3. `AcceptedTypes`** is a `Sendable` struct with one value, `.images`.
- **G4. `ImageType` and `AttachmentKey`.** `ImageType` is a `String` enum
  with raw values `image/jpeg`, `image/png`, `image/gif`, `image/webp`,
  stored as that string; `description` is the raw value (the API sample
  prints `image.contentType.description`); `fileExtension` is `jpg`, `png`,
  `gif`, `webp`. `AttachmentKey` is `Codable` as a single string, `Hashable`,
  `CustomStringConvertible`, with a public `init?(_ string: String)` (ADR
  0075 line 474 calls `AttachmentKey(id)`) that accepts exactly 32
  characters of `[0-9a-f]`. Decoding anything else throws `DecodingError`.
- **G5. `AttachmentRefused`** is an enum, `.notAnImage`, `.tooManyPixels`,
  `.empty`. Field messages `attach` adds: "must be a JPEG, PNG, GIF or WebP
  image" for `.notAnImage` and `.empty` (the ADR's text), and "has too many
  pixels (the limit is 40 megapixels)" for `.tooManyPixels`. It conforms to
  the `package` protocol `JSONErrorDescribing` with status 422 and the same
  sentence prefixed "The file", so `Group(errors: .json)` answers 422.
  Uncaught elsewhere it is a 500, as `ValidationFailed` is.
- **G6. `AttachmentError`**, the typed storage failure the issue asks for
  and the ADR does not name: a public enum, `Error, Sendable, Equatable,
  CustomStringConvertible`, not an `AbortError` (so the answer is the 500
  page):
  - `notConfigured`: `store`, `storePrivate` or `download` used before
    `configure`;
  - `rootNotAbsolute(root:)`;
  - `rootNotWritable(root:reason:)`: the boot refusal;
  - `uploadRouteWithoutStorage(method:path:environment:)`: the other boot
    refusal;
  - `writeFailed(path:reason:)`: a failed directory create, write or
    rename at `store` time (read-only root, missing root, full disk);
  - `downloadOutsideRequest`: `download` called on the application's
    store.
  Each description names the setting and the fix, as `BaseURLError` does.
- **G7. `download`.**
  `download(_ file: PrivateAttachment) async throws -> Response`. Vapor's
  `FileIO` exists only on a `Request`, so the store keeps an optional
  request (`package`), set by `req.attachments`. A file that is not on disk
  is `Abort(.notFound)` (Rails' `ActiveStorage::FileNotFoundError`). The
  header filename follows ADR 0045 decision 1's character rule: ASCII
  letters, digits and `. _ - + @` kept, every other scalar `_`, cut to 64
  characters, `download` when empty.
- **G8. `Attachment(rebuiltFrom: RichText.Attachment)`** is failable. It is
  `nil` unless `id` is a valid key and `contentType` is exactly one of the
  four `ImageType` raw values (`image/*` is `nil`). A missing `filename`
  becomes `upload` (what `UploadedFile.displayName` uses); a missing
  `byteSize` becomes `0`. It does not look at `kind`: the app's `switch`
  already did.
- **G9. Variant spellings.** `AttachmentVariant` is
  `CaseIterable & Sendable` with `var transform: ImageTransform`.
  `ImageTransform` has `.limit(width:format:)` and
  `.fill(width:height:format:)`; `ImageTransform.Format` has
  `.webp(quality:)`, `.original`, `.mailSafe`. The spec name, from the
  ADR's three examples:

  | Transform | Spec |
  |---|---|
  | `.limit(width: 768, format: .webp(quality: 80))` | `limit-w768-webp80` |
  | `.limit(width: 400, format: .original)` | `limit-w400` |
  | `.limit(width: 1072, format: .mailSafe)` | `limit-w1072-mail` |
  | `.fill(width: 400, height: 225, format: .original)` | `fill-400x225` |
  | `.fill(width: 96, height: 96, format: .webp(quality: 80))` | `fill-96x96-webp80` |

  The extension is `webp` for `.webp`; the original's for `.original`; the
  original's for `.mailSafe` unless the original is WebP, then `png`.
  `srcset` joins `"<url> <width>w"` with `", "`, the width being the
  transform's.
- **G10. The test helper** (decision 11, "a temp-root helper"), in
  CumulusTesting beside `app.cumulus.mail.recording()`:

  ```swift
  extension AttachmentStore {
      /// A fresh root under the system temp directory, removed when the
      /// application shuts down. Returns the root.
      @discardableResult public func configureTemporaryRoot() throws -> String
      @discardableResult public func configureTemporaryRoot<V: AttachmentVariant>(variants: V.Type) throws -> String
  }
  ```

  No new top-level type name in CumulusTesting. The tiny image bytes the
  tests need are `package`, not public (open question 3).
- **G11. Boot behaviour** (`AttachmentBootHandler`, ADR 0042 decision 4
  pattern). Outside development and testing, and not for `App assets build`
  (the image build stage has no volume; the same exemption as
  `AssetBootHandler.isAssetsCommand`):
  - the root's three directories are created and a probe file is written
    and removed under `tmp/uploads/`; failure throws `rootNotWritable`. A
    probe write is used because `access(2)` answers yes for root on a
    read-only mount;
  - an upload route with no `configure` call throws
    `uploadRouteWithoutStorage` (the issue's criterion; the ADR is silent).
  **Narrowed reading:** ADR 0069 decision 4 says "a boot handler empties
  `tmp/uploads/`". Vapor boots before it dispatches any command, so
  `App routes` or `App db prepare` run beside a live server on the same
  volume would delete the spool files of requests in flight. The sweep
  therefore runs only when the command is `serve` (or none), in every
  environment.
- **G12. A registered variant that is not on disk, before #438.**
  Development and testing: the original, `Cache-Control: no-cache`, logged
  once per process (ADR decision 6's fallback; with no builder it always
  applies). Any other environment: 503 with an error log naming the key and
  spec. #438 replaces that one branch with the builder. No production app
  can reach it before #438: #449 and #450 are blocked by #438.
- **G13. Two constants.** "40 megapixels" is 40,000,000 pixels; more is
  refused, exactly 40,000,000 passes. The long `Cache-Control` is sent
  outside development and testing (the boot rule's split), not only when
  the environment is named `production`.

## Files to Touch

New, `Sources/CumulusCore/Storage/` (the directory ADR 0069 names):

- `AttachmentKey.swift` — the validated 32-hex key, its random generator, the two shard components.
- `ImageType.swift` — the four raster types, their media-type strings and extensions.
- `Attachment.swift` — the public value, its Codable shape, `url`, `url(_:)`, `srcset(_:)`, `init?(rebuiltFrom:)`.
- `PrivateAttachment.swift` — the private value; `contentType` stored as a string; no URL.
- `AcceptedTypes.swift` — `.images`.
- `AttachmentRefused.swift` — the three refusals, their messages, the 422 JSON mapping.
- `AttachmentError.swift` — the typed storage and boot errors (G6).
- `ImageSniffer.swift` — magic bytes and header dimensions, hand-written, no decoder.
- `DiskLayout.swift` — internal: paths under the root for a key, the spool, the strict `/uploads/` URL parse.
- `AttachmentVariant.swift` — `AttachmentVariant`, `ImageTransform`, `ImageTransform.Format`, spec names and output extensions.
- `AttachmentStore.swift` — `configure`, `store` (two forms), `storePrivate`, `exists`, `purge` (two forms), `download`; the storage keys.
- `Application+Attachments.swift` — `app.cumulus.attachments` and `req.attachments`.
- `AttachmentMiddleware.swift` — owns `/uploads/`, never falls through, never reads `private/`.
- `AttachmentBootHandler.swift` — writable root, spool sweep, and the upload-route check's handler.

Changed, Sources:

- `Sources/CumulusCore/Routing/Cumulus+Routes.swift` — `routes(_:)` records the first upload route and installs the upload-route boot check once; doc comment.
- `Sources/CumulusCore/Routing/UploadRoute.swift` — doc comment only: `configure` now repoints `uploadSpoolDirectory`.
- `Sources/CumulusCore/Forms/UploadedFile.swift` — doc comment only (`#437` placeholders become the real call names). No surface change.
- `Sources/CumulusCore/JSON/JSONErrors.swift` — one row for `AttachmentRefused` in `ErrorFormat`'s doc table (the code path is the existing `JSONErrorDescribing` case).
- `Sources/CumulusCore/Cumulus.swift` — the namespace doc comment lists `app.cumulus.attachments`.
- `Sources/CumulusData/AttachmentStore+Attach.swift` (new) — `attach(_:to:of:accepting:save:)`; builds `ValidationFailed<M>`.
- `Sources/CumulusTesting/AttachmentStore+TemporaryRoot.swift` (new) — G10.
- `Sources/CumulusTesting/TestImages.swift` (new) — `package` byte arrays: one small valid JPEG, PNG, GIF, WebP, plus header-only builders for chosen dimensions.
- `Sources/CumulusFixtures/Models/Profile.swift` (new) — `@Model("profiles")` with `name` (present) and `avatar: Attachment?`.
- `Sources/CumulusFixtures/Models/FixtureVariant.swift` (new) — a two-case `AttachmentVariant` enum.
- `Sources/CumulusFixtures/Controllers/ProfilesController.swift` — `update` uses `attach`; `edit` loads the profile.
- `Sources/CumulusFixtures/views/profiles/edit.html` — shows the stored avatar (`<img>` with the original's URL) and the 422 errors.
- `Sources/CumulusFixtures/CumulusFixtures.swift` — `configureTemporaryRoot(variants:)` replaces the hand-set spool directory.
- `Sources/CumulusFixtures/README.md` — inventory: fourth model, the variant enum, the changed controller.

Tests:

- `Tests/CumulusCoreTests/AttachmentKeyTests.swift`, `ImageSnifferTests.swift`, `AttachmentStoreTests.swift`, `AttachmentVariantTests.swift`, `AttachmentServingTests.swift`, `AttachmentDownloadTests.swift`, `AttachmentBootTests.swift` (new).
- `Tests/CumulusDataTests/AttachmentIntegrationTests.swift` (new, Mongo) and `AttachTests.swift` (new, no Mongo).
- `Tests/CumulusDataTests/CompileFail/attachments-private-has-no-url.swift` (new) and `CompileFailTests.swift` (one test, the header comment).
- `Tests/CumulusQueueTests/AttachmentJobTests.swift` (new, Mongo).
- `Tests/CumulusFixturesTests/ProfileUploadRequestTests.swift` — rewritten for the stored avatar (see Test Strategy); `FixtureAppTests.swift`, `FixtureModelTests.swift` and any route-table or inventory pin the new model moves.

Docs:

- `docs/adr/0082-attachment-storage-spellings.md` (new) and `docs/adr/README.md` (index line).
- `.claude/skills/cumulus-conventions/SKILL.md` — a new "Attachments" section (between "Mail" and "Testing rules"), and one line under "Testing rules".
- `docs/issues/m5/README.md` — tick `#437`; add the prose-swift carry-over line.

Not touched: `Package.swift` (no dependency, no target), `Sources/CumulusView`,
`Sources/CumulusTemplates`, `Sources/cumulus` (the generator), ADR 0069,
ADR 0075.

## Order of Operations

Each step ends with `swift build` clean under warnings-as-errors and its own
tests passing. Write the tests of a step with the step.

1. **Branch and record the spellings.** Branch from `master`. With the
   owner's answers to G1-G13, write ADR 0082 in the form of ADR 0079 and
   0081 (status line "extends 0069 decisions 2, 3, 4, 6, 7, 8, 9 and 11, and
   0075"), and add its index line. If the owner changed a spelling, the ADR
   and the rest of this plan follow the owner.
2. **Values.** `AttachmentKey`, `ImageType`, `AcceptedTypes`, `Attachment`,
   `PrivateAttachment` with hand-written `Codable` (four keys: `key`,
   `filename`, `contentType`, `byteSize`). `Attachment` has no public
   memberwise initializer: values come from `store`, `rebuiltFrom` and
   decoding. For `PrivateAttachment.contentType`, store
   `HTTPMediaType.serialize()` and parse it back; if Vapor has no public
   parser, set it on an `HTTPHeaders` value and read `.contentType`.
   `HTTPMediaType`'s own `==` treats a `*` type as equal to anything and
   compares without case, so write `PrivateAttachment`'s `==` and `hash`
   over the stored string, not the synthesized ones. Tests: `AttachmentKeyTests`
   (first half of `storageKeysCannotTraverse`), the Codable shape.
3. **Sniffer.** `ImageSniffer` reads from an open file descriptor with
   seeks, never the whole file, and returns `(ImageType, width, height)` or
   a refusal. `AttachmentRefused` with it. Rules:

   | Type | Magic | Dimensions |
   |---|---|---|
   | PNG | `89 50 4E 47 0D 0A 1A 0A` | bytes 12-15 must be `IHDR`; width big-endian u32 at 16, height at 20 |
   | GIF | `GIF87a` or `GIF89a` | logical screen: width little-endian u16 at 6, height at 8 |
   | WebP | `RIFF` at 0, `WEBP` at 8 | by the FourCC at 12: `VP8 ` needs start code `9D 01 2A` at 23, width u16 LE at 26 and height at 28, each masked `0x3FFF`; `VP8L` needs `2F` at 20, then 32 bits LE at 21: width-1 in bits 0-13, height-1 in bits 14-27; `VP8X` has width-1 as 24-bit LE at 24 and height-1 at 27 |
   | JPEG | `FF D8 FF` | walk the segments: skip `FF` fill bytes; `D0`-`D7` and `01` have no length; every other marker has a big-endian u16 length that includes itself. The first `C0`-`CF` except `C4`, `C8`, `CC` is the frame header: height u16 BE at payload offset 1, width at 3. Reaching `DA` (scan) or `D9` first, a length under 2, or the end of file is `notAnImage` |

   Zero bytes is `.empty`. A header too short to hold its dimensions, a zero
   width or height, or any other content (SVG, HTML, PDF, HEIC's `ftyp`) is
   `.notAnImage`. The JPEG walk seeks from segment to segment (EXIF and ICC
   segments can put the frame header hundreds of kilobytes in) and gives up
   as `.notAnImage` after a fixed number of segments; pick the bound, state
   it in a comment, pin it with a test. Multiply width by height with
   overflow reported (a WebP `VP8X` or PNG can declare 2^32 squared), and
   refuse more than 40,000,000 as `.tooManyPixels`. Tests: `ImageSnifferTests`.
4. **The store.** `DiskLayout`, `AttachmentError`, `AttachmentStore`, the
   two accessors, the CumulusTesting helper and `TestImages` (the tests need
   them from here on).
   - `configure` checks the root is absolute, normalises a trailing `/`,
     saves the root and the registered specs in `application.storage`, sets
     `uploadSpoolDirectory` to `<root>tmp/uploads/`, and once per
     application installs `AttachmentMiddleware` and
     `AttachmentBootHandler`. It creates no directory and never throws for
     an unwritable root: that is the boot handler's job outside development,
     and `store`'s typed error everywhere.
   - `store(UploadedFile)`: sniff the spool file, make a key, create
     `public/<k0k1>/<k2k3>/<key>/`, `rename` the spool file to
     `original.<ext>`. `byteSize` is the file's size on disk.
   - `store(Data)` and `storePrivate(Data)`: write to a random name in
     `tmp/uploads/` with an exclusive create (as `MultipartBody` does:
     `O_CREAT | O_EXCL`, mode `0600`), then take the same path, so no
     partial file is ever under `public/` or `private/`. `store` sniffs the
     written file; `storePrivate` does not sniff. A private file's extension
     comes from nothing the client sent: name it `original` with no
     extension.
   - Every failed `mkdir`, write or `rename` removes what the call made and
     throws `AttachmentError.writeFailed`. Directories are created `0700`;
     files keep `0600`.
   - `exists` stats the public original only. `purge` removes the key's
     directory, leaves the shard directories, logs a failure at `warning`
     and never throws; `nil` does nothing.
   - A `package` entry that stores an existing file by path as a private
     attachment (the same rename path), for the 50 MB test.
   Tests: `AttachmentStoreTests`.
5. **Variant surface.** `AttachmentVariant`, `ImageTransform`, the spec
   grammar of G9 (render and strict parse are inverses), `url(_:)`,
   `srcset(_:)`. Tests: `AttachmentVariantTests`.
6. **Serving.** `AttachmentMiddleware`: a path that does not start with
   `/uploads/` goes to `next`; everything under it is answered here. Read
   the raw `request.url.path` with no percent-decoding; any byte outside
   the grammar (`%`, `.`-only segments, a second `/`, upper-case hex) is a
   404 before any filesystem call. Only GET and HEAD are served. Grammar:
   `/uploads/<32 hex>/<name>.<ext>`, `name` is `original` or a spec, `ext`
   one of the four. Then:
   - `original.<ext>`: stream `public/…/original.<ext>` or 404;
   - a spec whose file exists: stream it;
   - a spec not in the registered set: 404;
   - a registered spec with no file: G12.
   Stream with `req.fileio.asyncStreamFile(at:)` and then set
   `X-Content-Type-Options: nosniff`, `Content-Disposition: inline`, and
   `Cache-Control` as a literal string (`public, max-age=31536000,
   immutable`, or `no-cache`), as `AssetMiddleware` does.
   `download`: `asyncStreamFile(at:mediaType:)` on
   `private/…/original`, then `nosniff`,
   `Content-Disposition: attachment; filename="…"` (G7) and
   `Cache-Control: private, no-store`. Tests: `AttachmentServingTests`,
   `AttachmentDownloadTests`.
7. **Boot.** `AttachmentBootHandler` (G11), sync `didBoot` only, as the
   other handlers. In `routes(_:)`, keep the first route with an
   `uploadLimit` (hidden `_method` POSTs included) in storage and install,
   once, the handler that throws `uploadRouteWithoutStorage` at boot outside
   development and testing when `configure` was never called. Checking at
   boot, not in `routes(_:)`, makes the order of the two `configure` calls
   irrelevant. Tests: `AttachmentBootTests`.
8. **`attach`.** In CumulusData, as ADR 0069 decision 9 writes it. Order:
   `nil` file → run `save`, return. Otherwise `store`; an
   `AttachmentRefused` becomes `ValidationFailed<M>` with one message on
   `field` (G5) and `save` is not run; any other error propagates. Then set
   the field, run `save`; if it throws, purge the new file, restore the old
   value, rethrow; if it returns, purge the old value. The probe for this
   plan compiled this signature and the ADR's call site
   (`{ try await $0.save(on: req.db) }`) under Swift 6 with warnings as
   errors. Tests: `AttachTests`, `AttachmentIntegrationTests`, the
   compile-fail fixture.
9. **A job.** `AttachmentJobTests` in CumulusQueueTests (the target that
   can see `JobContext`), in the shape of `EncryptedFieldJobTests`.
10. **The fixture app.** `Profile`, `FixtureVariant`, the controller, the
    template, `configure`, the README. Rewrite
    `ProfileUploadRequestTests`. Run `swift test --filter CumulusFixturesTests`
    and fix every pin the fourth model or the changed page moves.
11. **Docs.** `///` on every public declaration with its Rails analogue
    (Active Storage: `has_one_attached`, `ActiveStorage::Blob`, the Disk
    service, `rails_blob_path`, `send_blob_stream`, `purge_later`,
    `content_types_allowed_inline`), each stating where it differs. The
    skill's "Attachments" section: configure, the model field, the route
    modifier, the controller's `attach` and `purge`, templates, a job, the
    private download, the test helper, what is refused, and that test files
    write `CumulusCore.Attachment`. The other doc comment edits in Files to
    Touch.
12. **Measure, gate, ledger.** The 50 MB measurement and the container
    check (Test Strategy). `bin/check`. Tick `#437` in
    `docs/issues/m5/README.md` and add under it:
    `- [ ] prose-swift: the `uploads` volume moves to `/app/storage` in `compose.yaml` and the `Dockerfile` (#437's criterion; carried by #450, backup in #477)`.
    The PR body states: the `bin/check` result; the deliberate tightening
    against Prose (server-side sniffing, raster only); the peak-memory
    numbers; the container transcript; that the prose-swift criterion is
    carried by #450; and the Swift Testing name clash.

## Test Strategy

Swift Testing only. No mocked driver and no mocked filesystem: every storage
test writes under a `configureTemporaryRoot()` directory. Mongo suites use
`.enabled { await TestDatabase.isReachable() }` and one test database each.
In test files the type is written `CumulusCore.Attachment`.

Named by the issue, its amendments and ADR 0069:

| Test | Suite (file) | What it pins |
|---|---|---|
| `storageKeysCannotTraverse` | Attachment keys (`AttachmentKeyTests`) | 1,000 generated keys are 32 `[0-9a-f]`; `AttachmentKey(_:)` refuses `/`, `..`, NUL, upper case, 31 and 33 characters, a filename; decoding a document holding such a key throws; no public API builds a path from a string |
| `uploadsPathCannotTraverse` | Attachment serving | `/uploads/../…`, `%2e%2e`, `%2F`, a doubled slash, a 31-character key, a NUL, an unknown extension: 404 each, with a canary file one level above `public/` never returned |
| `contentTypeIsSniffedNotDeclared` | Image sniffer, and Profile upload requests | store level: HTML bytes named `x.png` declared `image/png` are `.notAnImage`; a PNG declared `text/html` and named `x.txt` is stored as `.png` with a `.png` URL. Request level (Mongo): the HTML-as-PNG upload answers 422 with "Avatar must be a JPEG, PNG, GIF or WebP image" and nothing under `public/` |
| `svgRefusedAsImage` | Image sniffer | an SVG with and without an XML prolog, a PDF, a HEIC header and an empty file are refused; `.empty` for the last |
| `pixelBombRefusedBeforeVips` | Image sniffer | a 50000×50000 PNG header of under 100 bytes is `.tooManyPixels`; so are GIF, WebP `VP8X` and JPEG equivalents; exactly 40,000,000 passes; `public/` is empty afterwards |
| `servedAttachmentHeaders` | Attachment serving | stored content type, `nosniff`, `inline`, `no-cache` in testing and the literal immutable header in a production-named application; a second request with `If-None-Match` is 304 |
| `privateAttachmentHasNoPublicURL` | Compile-fail fixtures | `attachments-private-has-no-url.swift`: `file.url` on a `PrivateAttachment` fails at its marked line; the control (line removed) typechecks |
| `uploadsNeverServesPrivate` | Attachment serving | a private file's key under `/uploads/<key>/original`, `…/original.zip` and `…/original.jpg` is 404; `exists` is false for a public value rebuilt with that key |
| `downloadStreamsLargeFile` | Attachment download | a file of 64 MiB written in 1 MiB chunks (never held in memory by the test) is downloaded over `.running(port: 0)`: status, `Content-Length`, byte count and a rolling checksum match; the route records `response.body.buffer == nil`, which a load-then-send implementation fails |
| `unregisteredVariantIs404` | Attachment serving | with `FixtureVariant` registered, a well-formed spec outside the set (`limit-w9999-webp80.webp`) is 404 and no file appears; a registered spec whose file was placed on disk by the test is served |
| `variantFallsBackToOriginalWithoutVipsInDevelopment` | Attachment serving | testing environment: a registered spec with no file answers the original's bytes with `no-cache`; a production-named application answers 503 (G12) |
| `storeFromJobContext` | Attachments in a job (`AttachmentJobTests`, Mongo) | a job calls `job.application.cumulus.attachments.storePrivate` and `store(bytes…)`; after `performEnqueued` the files are on disk. A no-Mongo twin, `storeWithoutARequest`, in `AttachmentStoreTests` |
| `bootRefusesUnwritableStorage` | Attachment boot | production-named application, root under a regular file: boot throws `rootNotWritable`. Also: an upload route with no `configure` throws `uploadRouteWithoutStorage`; neither throws in testing or for `["App", "assets", "build"]`; the spool sweep runs for `serve` and not for `routes` |
| `attachmentFieldRoundTrips` | Attachment integration (Mongo) | a model with `Attachment?` and one with `PrivateAttachment?` round-trip; the stored sub-document has exactly the four keys; `where(\.avatar == nil)` and `!= nil` each find the right documents |
| `replacePurgesOldFile` | Attachment integration (Mongo) | `attach` a second file: the old key's directory is gone only after the save, checked from inside the `save` closure (old file still there) and after; `delete(on:)` then `purge` removes the last one |
| `failedSaveLeavesNoOrphan` | Attachment integration (Mongo) | a save that fails validation: the old file stays, the field holds the old value, and `public/` holds exactly the old key's directory. Also with no old file: `public/` holds no key directory |
| `storageFailureWritesNoDocument` | Attachment integration (Mongo) | root under a regular file: `attach` throws `AttachmentError.writeFailed`, the collection is empty, and the same through a request is the 500 page |

Also added: Codable shape and `rebuiltFrom` cases (G8); `exists`; `purge` of
`nil` and of a missing directory; a refused store leaves no directory; each
sniffer row of step 3 with truncated and zero-dimension inputs and the JPEG
segment bound; spec render/parse round trip, `url(_:)` and `srcset` strings
from the G9 table; `download` headers, the filename rule and the 404 for a
missing file; `AttachTests` (no Mongo): a refused file throws
`ValidationFailed` with the G5 message and never calls `save`, and a `nil`
file calls `save` once and stores nothing; `AttachmentRefused` inside a
`Group(errors: .json)` route answers 422.

**A read-only or full disk.** Failures are induced by putting the root under
a regular file (`ENOTDIR`), which fails for every user. `chmod` is not used:
root ignores it. A full disk cannot be produced in a test; it takes the same
`writeFailed` path as any failed `write`, and the PR says so.

**Existing tests that change, and why that is not a regression.**
`ProfileUploadRequestTests` pinned #436's interim fixture: any bytes
accepted, a notice naming the file, nothing stored. The fixture now stores
the avatar, so `uploadsAFile` sends a real PNG and reads it back from its
`/uploads/` URL, the 1,234 bytes of `7` become the 422 case, and the suite
gains the Mongo gate (the action loads and saves a `Profile`). The
token-less 422 stays Mongo-free: the form token is checked before the
action. The spool-is-empty assertions stay. Multipart parsing without Mongo
is still covered by `Tests/CumulusCoreTests/Multipart*Tests.swift`, which do
not change. Fixture inventory pins move with the fourth model. No golden
changes: the template compiler is untouched.

**The 50 MB peak-memory measurement (recorded in the PR).**
`downloadStreamsLargeFile` prints `getrusage(RUSAGE_SELF).ru_maxrss` before
and after the download (bytes on macOS, kilobytes on Linux). Run it alone,
`swift test --filter downloadStreamsLargeFile`, on macOS and in the
container. The in-process test client collects the body, so the number
includes one copy on the client side; to show the server adds none, run the
same test once with `download` temporarily changed to read the file into
memory and send it, and record both figures. The control edit is not
committed. The test asserts structure, not RSS: suites run in parallel in
one process and an RSS bound would flake.

**The container check (recorded in the PR).** `swift:6.2-noble` on its
native filesystem, as uid 1000 (the image's stock `ubuntu` user), with every
test root on a named volume. `FileManager.temporaryDirectory` follows
`TMPDIR`, so:

```sh
docker volume create cumulus-437-uploads
docker run --rm -u 0 -v cumulus-437-uploads:/app/storage swift:6.2-noble \
  chown 1000:1000 /app/storage          # what prose-swift's `install -d -o 1000` does in its image
git archive --format=tar "$(git write-tree)" > /tmp/cumulus-437.tar   # not macOS tar of the tree: AppleDouble files
docker run --rm -u 1000:1000 -e HOME=/tmp/home -e TMPDIR=/app/storage/tmp-tests \
  -v cumulus-437-uploads:/app/storage -v /tmp/cumulus-437.tar:/src.tar:ro swift:6.2-noble bash -c '
    mkdir -p "$HOME/cumulus" "$TMPDIR" && cd "$HOME/cumulus" && tar -xf /src.tar &&
    swift test --filter "Attachment|ImageSniffer" && ls -ln /app/storage'
docker volume rm cumulus-437-uploads
```

This recipe was written, not run; adjust it and paste the transcript. It
proves `rename` from the spool into `public/` on one volume, the modes, and
the Glibc spellings of `open`, `rename` and `getrusage`. Mongo suites skip
in that container. Then build the whole test tree there once with a timeout
(the Swift 6.2 existential hang, #194), and confirm the Swift Testing
`Attachment` clash and its `CumulusCore.` fix on 6.2 as well. Expect the
harmless `Corrupted JSON` line (ADR 0017).

**Gate.** `bin/check` before the PR. The generator is not changed, so
`CUMULUS_GENERATOR_BUILD=1` is not needed.

## Non-Goals

- **Anything that runs `vips`:** `VariantBuilder`, concurrency limits, the
  build timeout, `bootRefusesWithoutVips`, a warm-up job, EXIF stripping,
  timing numbers. #438. Leave one clearly marked branch in the middleware
  (G12) for it; build no protocol or injection point for the builder.
- A public `StorageService` protocol, an S3 or mirror service, a `blobs`
  collection, `has_many_attached`, direct uploads (#255).
- `checksum`, `width` or `height` on `Attachment` (ADR decision 3).
- A save or delete hook, or a `static let attachments` declaration on the
  model (ADR decision 3, rejected). `@Model` and the macros do not change.
- A size cap inside `store`. The cap is the route's `acceptingUploads`.
- An orphan sweeper, purging a body's images when a post is deleted,
  re-encoding or stripping metadata from originals.
- Changes to `RichText`, the sanitizer or the template compiler. If
  `<img src={ post.featuredImage?.url }>` does not render as wanted, write
  `@if let` as ADR 0069 does and file a gap; do not change the compiler here.
- Changes to `acceptingUploads`, `acceptingBody`, `MultipartBody`, the
  public surface of `UploadedFile`, or the #502 follow-ups.
- `acceptingUploads` on nested route values (ADR 0079 decision 3).
- The generator: `cumulus new` apps get no `storage/` directory, ignore
  line, Dockerfile line or `configure` call. Suggest a follow-up only if a
  generated app needs uploads.
- Public test image fixtures in CumulusTesting (open question 3).
- prose-swift: `compose.yaml`, `Dockerfile`, models, seeds. #450 and #477.
- Editing ADR 0069, 0075 or 0079.

## Risks

- **The `Attachment` name and Swift Testing.** Probed on 6.4.4 only. Every
  app test that names the type must qualify it. If the owner would rather
  rename, that is an ADR change and this plan waits.
- **`PublicTypeNameTests`** scans new public names against Foundation and
  Vapor. Nine or so names arrive (`Attachment`, `PrivateAttachment`,
  `AttachmentKey`, `AttachmentStore`, `AttachmentRefused`, `AttachmentError`,
  `AttachmentVariant`, `ImageTransform`, `ImageType`, `AcceptedTypes`). A
  clash is settled by the owner, not by an alias.
- **Boot-refusal radius.** Outside development and testing every command
  but `assets` now needs a writable root once `configure` is called:
  `App routes`, `App db prepare`, `App db seed`. A compose service that runs
  one of them without the volume will refuse to boot. #450 must mount the
  volume on every such service; say so in the PR.
- **The spool sweep** deletes files other processes may be writing. G11
  limits it to `serve`; two `serve` processes on one volume would still
  collide. Prose runs one.
- **`rename` across filesystems.** The spool and the root must share a
  filesystem. `configure` guarantees it by repointing the spool; a test that
  sets `uploadSpoolDirectory` after `configure` gets `writeFailed` (`EXDEV`).
  Do not add a copy fallback.
- **Tests write where the process runs.** Any test application that calls
  `configure` with a default-looking root, or declares an upload route
  without the helper, creates `storage/` in the repository. Use
  `configureTemporaryRoot` everywhere and check `git status` after
  `swift test`.
- **The JPEG walk** is the one part of the sniffer that reads past the
  first bytes. A bound that is too small refuses real photographs with
  large ICC profiles; none bounds nothing. Test with a header built to put
  the frame header after 300 KB of `APPn` segments.
- **An unbooted test application** never runs the boot handler, so `store`
  must create its own directories; do not rely on boot for that.
- **Blocking file calls in async code.** Follow `MultipartBody`: direct
  POSIX calls for small work. `store(Data)` of a large buffer blocks one
  cooperative thread for the write; acceptable for the sizes Prose stores,
  noted in the doc comment.
- **Fixture pins.** Adding a model and changing the profile page moves
  inventory and page pins in `CumulusFixturesTests`; fix each as a pin
  moved by a declared change.
- **Compile-fail and `PublicTypeNameTests` suites** spawn compilers and
  block the cooperative pool; the new fixture adds one more run to a
  `.serialized` suite.

## Complexity Assessment

high — about fourteen new source files across three targets, a hand-written
four-format header parser that is a security boundary, a middleware that
must never fall through or reach `private/`, ordering guarantees around a
save that need real MongoDB to prove, boot refusals with a wide radius, a
fixture rewrite, and two recorded measurements, one of them in a container.
