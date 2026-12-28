# 0082 — Attachment storage spellings: `AttachmentStore`, `Data` bytes, `AttachmentKey`, the refusals and errors, variant specs, the temp-root helper, boot and the pre-#438 variant branch

**Status:** accepted · 2026-12-16 · extends 0069 decisions 2, 3, 4, 6, 7, 8,
9 and 11, and 0075

Issue #437 (draft 10). ADR 0069 settles the design of Disk storage,
attachments and image variants, and ADR 0075 asks it for
`Attachment(rebuiltFrom:)` and `exists(_:)`, but names several things
without spelling them. The plan for #437 (`docs/plans/issue-437.md`, "ADR
Coverage", gaps G1-G13) proposed one spelling for each; the owner accepted
all thirteen on 2026-12-16, G11 and G12 (readings that narrow 0069's text)
explicitly. None changes the design of 0069; each is a name or a reading of
it.

## Decisions

### 1. One `AttachmentStore` for requests and jobs (G1)

`public struct AttachmentStore: Sendable` is what both `req.attachments`
and `app.cumulus.attachments` return. It is configured with one of two
spellings:

```swift
try app.cumulus.attachments.configure(root: app.directory.workingDirectory + "storage/")
try app.cumulus.attachments.configure(
    root: app.directory.workingDirectory + "storage/", variants: ImageVariant.self)
```

A relative root throws `AttachmentError.rootNotAbsolute` (every path handed
to `vips` later must be absolute, 0069 decision 1). A second call replaces
the root and the variant set; the middleware and the boot handler are
installed once.

### 2. Bytes are `Data` (G2)

```swift
public func store(_ file: UploadedFile, accepting: AcceptedTypes) async throws -> Attachment
public func store(_ bytes: Data, filename: String, accepting: AcceptedTypes) async throws -> Attachment
public func storePrivate(_ bytes: Data, filename: String, contentType: HTTPMediaType) async throws
    -> PrivateAttachment
```

`accepting:` has no default on `store` (0069 always writes it) and defaults
to `.images` on `attach` (0069 decision 9's signature).

### 3. `AcceptedTypes` (G3)

A `Sendable` struct with one value, `.images`.

### 4. `ImageType` and `AttachmentKey` (G4)

`ImageType` is a `String` enum with raw values `image/jpeg`, `image/png`,
`image/gif` and `image/webp`, stored as that string. Its `description` is
the raw value (0069's API sample prints `image.contentType.description`);
`fileExtension` is `jpg`, `png`, `gif` or `webp`.

`AttachmentKey` is `Codable` as a single string, `Hashable` and
`CustomStringConvertible`, with a public failable `init?(_ string: String)`
(ADR 0075 calls `AttachmentKey(id)`) that accepts exactly 32 characters of
`[0-9a-f]`. Decoding anything else throws `DecodingError`.

### 5. `AttachmentRefused` (G5)

An enum with three cases, `.notAnImage`, `.tooManyPixels` and `.empty`.
The field message `attach` adds is "must be a JPEG, PNG, GIF or WebP image"
for `.notAnImage` and `.empty` (0069's text), and "has too many pixels (the
limit is 40 megapixels)" for `.tooManyPixels`. It conforms to the
`package` protocol `JSONErrorDescribing` with status 422 and the same
sentence prefixed "The file", so `Group(errors: .json)` answers 422.
Uncaught elsewhere it is a 500, as `ValidationFailed` is.

### 6. `AttachmentError`, the typed storage failure (G6)

```swift
public enum AttachmentError: Error, Sendable, Equatable, CustomStringConvertible {
    case notConfigured
    case rootNotAbsolute(root: String)
    case rootNotWritable(root: String, reason: String)
    case uploadRouteWithoutStorage(method: String, path: String, environment: String)
    case writeFailed(path: String, reason: String)
    case downloadOutsideRequest
}
```

- `notConfigured`: `store`, `storePrivate` or `download` used before
  `configure`.
- `rootNotWritable`: the boot refusal (decision 11 below).
- `uploadRouteWithoutStorage`: the other boot refusal.
- `writeFailed`: a failed directory create, write or rename at `store`
  time (a read-only or missing root, a full disk).
- `downloadOutsideRequest`: `download` called on the application's store.

It is not an `AbortError`, so the answer is the 500 page. Each description
names the setting and the fix, as `BaseURLError`'s do.

### 7. `download` (G7)

`download(_ file: PrivateAttachment) async throws -> Response`. Vapor's
`FileIO` exists only on a `Request`, so the store keeps an optional request
(`package`), set by `req.attachments`. A file that is not on disk is
`Abort(.notFound)` (Rails' `ActiveStorage::FileNotFoundError`). The header
filename follows ADR 0045 decision 1's character rule: ASCII letters,
digits and `. _ - + @` are kept, every other scalar becomes `_`, the result
is cut to 64 characters, and it is `download` when empty.

### 8. `Attachment(rebuiltFrom:)` is failable (G8)

`Attachment(rebuiltFrom: RichText.Attachment)` is `nil` unless `id` is a
valid key and `contentType` is exactly one of the four `ImageType` raw
values (`image/*` is `nil`). A missing `filename` becomes `upload` (what
`UploadedFile`'s display name uses); a missing `byteSize` becomes `0`. It
does not look at `kind`: the app's `switch` already did.

### 9. Variant spellings (G9)

`AttachmentVariant` is `CaseIterable & Sendable` with
`var transform: ImageTransform`. `ImageTransform` has
`.limit(width:format:)` and `.fill(width:height:format:)`;
`ImageTransform.Format` has `.webp(quality:)`, `.original` and `.mailSafe`.
The spec name in a URL:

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

### 10. The test helper (G10)

In CumulusTesting, beside `app.cumulus.mail.recording()`:

```swift
extension AttachmentStore {
    @discardableResult public func configureTemporaryRoot() throws -> String
    @discardableResult public func configureTemporaryRoot<V: AttachmentVariant>(variants: V.Type) throws -> String
}
```

A fresh root under the system temp directory, removed when the application
shuts down; it returns the root. No new top-level type name in
CumulusTesting. The tiny image bytes the framework's own tests use are
`package`, not public.

### 11. Boot behaviour (G11)

`AttachmentBootHandler` follows ADR 0042 decision 4's pattern. Outside
development and testing, and not for `App assets build` (the image build
stage has no volume; the exemption `AssetBootHandler.isAssetsCommand`
already makes):

- the root's three directories are created, and a probe file is written
  and removed under `tmp/uploads/`; a failure throws `rootNotWritable`. A
  probe write is used because `access(2)` answers yes for root on a
  read-only mount;
- an upload route with no `configure` call throws
  `uploadRouteWithoutStorage` (#437's criterion; 0069 is silent).

**Narrowed reading of 0069 decision 4.** "A boot handler empties
`tmp/uploads/`": Vapor boots before it dispatches a command, so `App
routes` or `App db prepare` run beside a live server on the same volume
would delete the spool files of requests in flight. The sweep therefore
runs only when the command is `serve` (or none), in every environment.

*Amended 2026-12-28 (concurrency review): the sweep removes only files that
nothing has written to for an hour, here and in `tmp/variants/` (ADR 0084
G7). Two servers can share one root, on purpose or while a deploy starts the
new container beside the old one, and the second one's start deleted the
uploads the first was receiving: a 500 for each. A leftover younger than an
hour stays until a later start. Rejected: a directory for each process,
because one that crashed never comes back to empty its own, so another
process would have to judge its age anyway.*

So every command except `assets` needs a writable root outside
development and testing once `configure` is called, `App routes` and
`App db prepare` included: a service that runs one must mount the volume.

### 12. A registered variant not yet on disk, before #438 (G12)

Development and testing serve the original with `Cache-Control: no-cache`,
logged once per process (0069 decision 6's fallback; with no builder it
always applies). Every other environment answers 503 with an error log
naming the key and spec. #438 replaces that one branch with the builder. No
production app reaches it before #438: #449 and #450 are blocked by #438.

### 13. Two constants (G13)

"40 megapixels" is 40,000,000 pixels: more is refused, exactly 40,000,000
passes. The long `Cache-Control` (`public, max-age=31536000, immutable`)
is sent outside development and testing (the boot rule's split), not only
when the environment is named `production`.

## Rails analogue

Active Storage: `ActiveStorage::Blob`, the Disk service, `has_one_attached`,
`rails_blob_path`, `send_blob_stream` and `purge_later`. Each divergence is
0069's; these are names for it.

## Consequences

- Test files that import both `Testing` and `CumulusCore` write
  `CumulusCore.Attachment`: Swift Testing declares its own `Attachment`, and
  the bare name is ambiguous there. Inferred uses (`post.featuredImage?.url`)
  are unaffected. The name 0069 chose is kept.
- prose-swift's move of the `uploads` volume to `/app/storage` is carried
  by #450 (backup in #477), not by #437.
