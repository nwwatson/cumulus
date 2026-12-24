# 0092 — Private files from an `UploadedFile`, and `serve(_:)` plays video and audio and opens PDFs in the browser

**Status:** accepted · 2026-12-21 · extends 0069 (decisions 7 and 8) and
0082 (decisions 2 and 7)

Issue #255 (the Lexxy editor, M5 track B), which is its only consumer. Reads
with ADR 0075's amendment of the same date, which decides how a body refers
to such a file.

## The need

Prose's editor sets no type limit, so a writer can attach any file to a
post, page or newsletter. The owner kept that for the port, and asked that
videos and audio play and PDFs open in the browser (2026-12-21). Cumulus can
do neither today:

- `store(_:accepting:)` takes `.images` only. ADR 0069 decision 8 makes
  that a rule: public storage holds four raster types, so an uploaded HTML
  or SVG file can never run on the site's origin.
- `storePrivate` accepts any type, but only as `Data`. An `UploadedFile`'s
  bytes are not readable from app code, by design (ADR 0069 decision 5).
- `download(_:)` always answers `Content-Disposition: attachment`.

Files stay in private storage. A short, closed list of types may be shown in
the browser; every other file is still only ever a download.

## The app developer's code (prose-swift)

```swift
// app/models/BodyFile.swift: a file other than an image, attached to a body
@Model("body_files")
struct BodyFile {
    var id: ObjectID
    var file: PrivateAttachment
}

// app/controllers/admin/BodyFilesController.swift, on a route
// declared `.acceptingUploads(upTo: "200mb")`
let stored = try await req.attachments.storePrivate(upload)
var bodyFile = BodyFile(id: ObjectID(), file: stored)
try await bodyFile.create(on: req.db)

// app/controllers/BodyFilesController.swift, public
func show(_ req: Request, id: ObjectID) async throws -> Response {
    try await req.attachments.serve(find(id, on: req).file)
}

func download(_ req: Request, id: ObjectID) async throws -> Response {
    try await req.attachments.download(find(id, on: req).file)
}

// the body component picks the element
switch bodyFile.file.inlineType?.kind {
case .video: // <video controls preload="metadata" playsinline src="…">
case .audio: // <audio controls preload="metadata" src="…">
case .pdf:   // a link to `show`, which opens the browser's PDF viewer
case nil:    // a link to `download`
}
```

## Decisions

### 1. `storePrivate(_ file: UploadedFile)` names the type from the bytes

```swift
extension AttachmentStore {
    public func storePrivate(_ file: UploadedFile) async throws -> PrivateAttachment
}
```

It renames the spool file into `storage/private/`, as `store` does for a
public image, so a long video is never read into memory. The name is the
upload's own cleaned `filename`. It throws `AttachmentError.notConfigured`
and `.writeFailed` as its `Data` sibling does.

`contentType` is the ``InlineType`` whose signature the leading bytes carry,
else `application/octet-stream`. The browser's `declaredContentType` and the
file's extension are never used. There is no `contentType:` argument: an app
has no better source for it than those two.

The `Data` sibling is unchanged: the app names the type and nothing reads the
bytes, so `serve(_:)` shows data stored as `.pdf` as a PDF whatever it holds.
That is safe for decision 3's reason: the browser is only ever told a listed
type, with `nosniff`.

### 2. The types a browser may show are a closed enum

```swift
public enum InlineType: Sendable, CaseIterable {
    case mp4, webm            // kind .video
    case m4a, mp3, wav, ogg   // kind .audio
    case pdf                  // kind .pdf
    public enum Kind: Sendable { case video, audio, pdf }
    public var kind: Kind { get }
    public var contentType: HTTPMediaType { get }
}

extension PrivateAttachment {
    public var inlineType: InlineType? { get }   // from the stored contentType
}
```

| Case | Signature | Sent as |
|---|---|---|
| `mp4` | `ftyp` at 4, an MP4 major brand | `video/mp4` |
| `m4a` | `ftyp` at 4, brand `M4A ` | `audio/mp4` |
| `webm` | EBML header with DocType `webm` | `video/webm` |
| `mp3` | `ID3`, or an MPEG layer III frame header | `audio/mpeg` |
| `wav` | `RIFF` at 0, `WAVE` at 8 | `audio/wav` |
| `ogg` | `OggS` | `audio/ogg` |
| `pdf` | `%PDF-` at 0 | `application/pdf` |

HTML, SVG, XML, plain text and JavaScript are not cases, and an app cannot
add one. QuickTime (`.mov`, what an iPhone records) is not one either: not
every browser plays it, and nothing here converts video. It downloads.

### 3. `serve(_:)` shows a listed type and downloads the rest

```swift
extension AttachmentStore {
    public func serve(_ file: PrivateAttachment) async throws -> Response
}
```

When `inlineType` is not `nil`, the response has that case's own
`Content-Type`, `X-Content-Type-Options: nosniff`, `Content-Disposition:
inline; filename="…"` and `Cache-Control: private, no-cache` with an ETag.
Otherwise it is exactly `download(_:)`.

**Why an uploaded script still cannot run.** Safety rests on the type sent,
not on the signature check being hard to fool:

- A file whose bytes match nothing is `application/octet-stream` and
  `attachment`. HTML, SVG and JavaScript land here.
- A file made to pass as a listed type, such as HTML behind `%PDF-`, is sent
  as that listed type. With `nosniff` the browser may not reinterpret it as a
  page, and refuses it as a `<script src>` or stylesheet, because no listed
  type is a script or style type.
- A script inside a real PDF is run, if at all, by the browser's PDF viewer,
  not as the site. This rests on the browser, so the browser check opens such
  a PDF in Safari, Chrome and Firefox.

### 4. `serve` answers `Range` itself

Seeking, and Safari's playback at all, need byte ranges. Public `/uploads`
serving ignores `Range` (ADR 0084). Vapor's `asyncStreamFile` honors one, but
sends no `Accept-Ranges`, and answers 400 when a range ends past the file,
where RFC 9110 has the server clamp it.

So `serve` streams through `OpenedFile`, which gains an optional byte range:

- every 200 and 206 carries `Accept-Ranges: bytes`;
- one satisfiable range is a 206 with `Content-Range`, its end clamped to
  the file;
- a range starting past the end is a 416 with `Content-Range: bytes */<size>`;
- several ranges, a malformed header, or an `If-Range` that is not the ETag
  gets the whole file as a 200.

`/uploads` and `download(_:)` keep today's behavior.

*Amended 2026-12-24 (#580): `download(_:)` now answers through `OpenedFile`
with these same range rules, so a purge can no longer turn a download into a
500: a file gone before the open is a 404, and one removed after it is sent
whole. What changes for a download: it says `Accept-Ranges: bytes`, a range
ending past the file is clamped, one starting past it is a 416, several or a
malformed one get the whole file (Vapor answered 400), and `If-Range` is
honored. `/uploads` still ignores `Range`.*

### 5. A long download name keeps its extension

ADR 0082 decision 7 cuts the header filename to 64 characters from the end,
so `<70 characters>.pdf` downloads with no `.pdf`. The rule becomes: when the
name is over 64 characters and ends in a `.` and 1 to 10 ASCII letters or
digits, the part before the extension is cut so that the whole is 64. Every
other name is cut as before. ADR 0045's own copy of the rule is not touched.

### 6. Who may open a file is the app's decision

`serve` checks nothing, like `download` (ADR 0069 decision 7). prose-swift's
routes are public and find the file through a `BodyFile`, never through a
storage key. An export has no `BodyFile`, so neither route can reach one.

## What the app has to change to use it

- **Upload limit.** 10 MB is too small for most videos. prose-swift's body
  upload route takes 200 MB; its action refuses an image over 10 MB, as the
  other image forms do. An upload is spooled to disk, not held in memory.
- **kamal-proxy.** Kamal turns response buffering on by default, and the
  proxy then stores a whole response before sending any of it. A long video
  would start late, and each seek would copy the rest of the file to the
  proxy's disk. prose-swift sets `proxy.buffering.responses: false`. Request
  buffering stays on; Kamal's default limit there is 1 GB.
- **Disk and backups.** Videos live in the uploads volume that `bin/backup`
  copies, and nothing removes a file no body uses any more.

## Rails analogue and the divergence

`rails_blob_path(blob, disposition: "inline")`, with
`content_types_allowed_inline` deciding at serving time, and
`ActiveStorage::Streaming` answering ranges. Rails' list is a config array
of strings that an app may extend with `text/html`. Here it is an enum, so
allowing a page or script inline does not compile, and the component's
`switch` over `kind` is checked for completeness.

## Rejected

- **More cases in the public `store`.** It reopens ADR 0069 decision 8, and
  every consumer of `Attachment` would have to handle one with no variants
  or dimensions.
- **An `inline: true` flag on `download`, or an app-supplied type list.** One
  mistake in an app would let an uploaded page run as the site.
- **Converting video** (ffmpeg, HLS). A new server dependency and a job
  pipeline for one consumer. Files play as uploaded or download.
- **A separate media origin or object storage.** Stronger isolation, but new
  infrastructure; ADR 0069 leaves S3 out.

## Touches

- **CumulusCore:** `Storage/AttachmentStore.swift` (`storePrivate`, `serve`,
  `headerFilename`), `Storage/OpenedFile.swift` (a range), new
  `Storage/InlineType.swift` with its sniffer, `PrivateAttachment`.
- **No new dependency, target or migration.** Stored files do not change.
- **Tests:**
  - `InlineTypeTests`: each signature, from header bytes; `.mov`, HEIC,
    Matroska, HTML, SVG, JavaScript, a truncated and an empty file are `nil`.
  - `AttachmentStoreTests`: an upload is moved, not copied; the declared type
    and extension are ignored; `headerFilename` at 64 and 65 characters.
  - `AttachmentServeTests`: headers for every case; HTML, SVG and JavaScript
    are `application/octet-stream` and `attachment`; HTML behind `%PDF-` is
    `application/pdf` with `nosniff`; an export's type downloads; first,
    middle, suffix, clamped, unsatisfiable, multiple and malformed ranges;
    `If-Range`; 304; `HEAD`.
- **prose-swift:** a browser check of play, seek and PDF in Safari (Mac and
  iPhone), Chrome and Firefox, once through kamal-proxy.

## Out of scope

- PDF thumbnails and video poster images (ADR 0069 excludes previews).
- `Range` on public `/uploads`.
- Removing files no body refers to any more, as for images (ADR 0069).
