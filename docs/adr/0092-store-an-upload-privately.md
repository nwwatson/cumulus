# 0092 — `storePrivate(_:contentType:)` takes an `UploadedFile`, and a long download name keeps its extension

**Status:** proposed · 2026-12-21 · extends 0069 (decisions 7 and 8) and
0082 (decisions 2 and 7)

Issue #255 (the Lexxy editor, M5 track B), which is its only consumer. Reads
with ADR 0075's amendment of the same date, which decides how a body refers
to such a file.

## The need

Prose's editor sets no type limit, so a writer can attach a PDF or any other
file to a post, page or newsletter. The owner kept that for the port
(2026-12-21). Cumulus cannot store one today:

- `store(_:accepting:)` takes `.images` only. ADR 0069 decision 8 makes
  that a rule: public storage holds four raster types, so an uploaded HTML
  or SVG file can never run on the site's origin.
- `storePrivate` accepts any type, but only as `Data`. An `UploadedFile`'s
  bytes are not readable from app code, by design (ADR 0069 decision 5), so
  an app cannot pass one on.

The need is met without loosening the first rule: the file goes to private
storage, which is only ever sent as a download.

## The app developer's code (prose-swift)

```swift
// app/models/BodyFile.swift: a file other than an image, attached to a body
@Model("body_files")
struct BodyFile {
    var id: ObjectID
    var file: PrivateAttachment
}

// app/controllers/admin/BodyFilesController.swift, on a route
// declared `.acceptingUploads(upTo: "10mb")`
let stored = try await req.attachments.storePrivate(upload, contentType: .binary)
var bodyFile = BodyFile(id: ObjectID(), file: stored)
try await bodyFile.create(on: req.db)

// app/controllers/BodyFilesController.swift, public
func show(_ req: Request, id: ObjectID) async throws -> Response {
    guard let bodyFile = try await BodyFile.where(\.id == id).first(on: req.db) else {
        throw Abort(.notFound)
    }
    return try await req.attachments.download(bodyFile.file)
}
```

## Decisions

### 1. The signature

```swift
extension AttachmentStore {
    public func storePrivate(_ file: UploadedFile, contentType: HTTPMediaType) async throws
        -> PrivateAttachment
}
```

It renames the spool file into `storage/private/`, as `store` does for a
public image, so a large upload is never read into memory. The name is the
upload's own cleaned `filename`. It throws `AttachmentError.notConfigured`
and `.writeFailed` as its `Data` sibling does. On a failure the spool file is
removed when the request ends.

### 2. The app names the type; the browser's claim is not a default

`contentType:` is required, as on the `Data` form. There is no overload that
reads `declaredContentType`, because the client chooses that value and
`download` sends the stored type in a header.

prose-swift passes `.binary` (`application/octet-stream`) for every file.
`Content-Disposition: attachment` stops a page from opening one, but it does
not stop `<script src>` from loading one. With `nosniff` and a type that is
not JavaScript, the browser refuses that too. A file stored as
`text/javascript` would be runnable from the site's own origin.

### 3. A long download name keeps its extension

ADR 0082 decision 7 cuts the header filename to 64 characters from the end,
so `<70 characters>.pdf` downloads with no `.pdf`. The export names it was
written for are short. A writer's file names are not, and with decision 2's
type the extension is all the reader's computer has to go on.

The rule becomes: when the name is over 64 characters and ends in a `.` and
1 to 10 ASCII letters or digits, the part before the extension is cut so
that the whole is 64. Every other name is cut as before. The character rule
is unchanged. ADR 0045's own copy of the rule is not touched.

### 4. Who may download is the app's decision

`download` checks nothing, as today: "the route's filters are the only gate"
(ADR 0069 decision 7). prose-swift's route is public and finds the file
through a `BodyFile`, never through a storage key. An export has no
`BodyFile`, so the route cannot reach one.

## Rails analogue and the divergence

`ActiveStorage::Blob.create_and_upload!(io: upload)`, then
`rails_blob_path(blob, disposition: "attachment")`. Rails keeps every type in
one service and decides at serving time which types may show inline
(`content_types_allowed_inline`). Here the two kinds are two types,
`Attachment` and `PrivateAttachment`, so serving a PDF or an HTML file
inline does not compile.

## Rejected

- **`AcceptedTypes.any`, or `.pdf`, on the public `store`.** It reopens ADR
  0069 decision 8. Every consumer of `Attachment` would also have to handle
  one with no variants, dimensions or `ImageType`.
- **Making `UploadedFile`'s bytes readable.** It is more than the need, and
  invites reading a whole upload into memory.
- **A raw body route (`acceptingBody`) and the `Data` form.** It needs no
  framework change, but holds each file in memory and gives images and other
  files two different upload requests.

## Touches

- **CumulusCore:** `Storage/AttachmentStore.swift` (the method, and
  `headerFilename`), and the doc comments of `UploadedFile` and
  `PrivateAttachment`.
- **No new dependency, target or migration.** Stored files do not change.
- **Tests:**
  - `AttachmentStoreTests`: an upload is moved, not copied; it lands under
    `private/` and is not visible to `exists`; the declared type is ignored;
    `notConfigured` is thrown. `headerFilename` keeps an extension at 64 and
    65 characters, and cuts as before when there is no extension or it is
    over 10 characters.
  - `AttachmentDownloadTests`: an HTML upload stored as `.binary` answers
    `application/octet-stream`, `nosniff` and `attachment`.

## Out of scope

- PDF thumbnails (ADR 0069 excludes them).
- Showing a PDF inline.
- Removing files no body refers to any more, as for images (ADR 0069).
