# 0091 — `AttachmentStore.read(_:)`: app code reads a public attachment's bytes, `nil` when the file is missing

**Status:** accepted · 2026-12-17 · extends 0069 (decision 2's store) and
0082 (the `AttachmentStore` spellings)

Issue #591. It was found while planning #470 (exports, M5), which is its only consumer.

## The need

Prose's Markdown export copies each post's featured image and inline images
into the ZIP under `images/`. It reads each one with `blob.download`, and it
skips a missing file with a warning
(`prose-rails app/services/exports/markdown_exporter.rb:121-126`).

App code in Cumulus cannot read the bytes of a stored public image.
`AttachmentStore` has three kinds of call (`Sources/CumulusCore/Storage/AttachmentStore.swift`):

- writes: `store` ×2 and `storePrivate`;
- checks: `exists`;
- removals: `purge` ×2.

Its one read, `download(_:)`, streams a *private* file to a browser. It
needs a `Request` and returns a `Response`. `DiskLayout` is internal. The
only way round this from prose-swift would be to build the
`storage/public/…` path by hand. That ties the app to the disk layout, and
the port rules forbid such workarounds.

## The app developer's code

This is the port of `write_blob`, inside prose-swift's `ExportJob`:

```swift
let attachments = job.application.cumulus.attachments
for (path, image) in exporter.images {            // [String: Attachment]
    guard let bytes = try await attachments.read(image) else {
        job.logger.warning("[MarkdownExporter] Skipping missing file for attachment \(image.key)")
        continue
    }
    zip.add(path, bytes)
}
```

## Decision

1. **`public func read(_ attachment: Attachment) async throws -> Data?`** on
   `AttachmentStore`. It works from `app.cumulus.attachments` (a job) and
   from `req.attachments` alike, because no request is needed. It returns
   the bytes of the public original image. It never reads a variant.
2. **A missing file is `nil`.** `read` returns `nil` when nothing is stored
   at the original's path. That covers four cases:
   - a key that was never stored;
   - a key that was purged;
   - a private file's key, whose bytes live under `private/` and are never
     returned by this call;
   - an `Attachment` whose `contentType` is not the stored one (a rebuilt
     rich-text reference, ADR 0075).

   This is the same rule as `exists(_:)`.
3. **Every other failure is a typed throw.**
   - Before `configure`, it throws `AttachmentError.notConfigured`, as
     `store` does. It does not return `nil`: a missing configuration is a
     setup bug, not a missing file.
   - Any other failure throws the new
     `AttachmentError.readFailed(path:reason:)`, whose description names the
     path. That covers an open or read error other than "no such file", and
     an original that is not a regular file.
4. **The whole file is read into memory.** ADR 0069's `storePrivate` takes
   `Data`, so the export's archive is in memory anyway. A chunked read
   would save nothing for the only consumer.

Rails analogue: `ActiveStorage::Blob#download` with no block.

Where Cumulus differs:

- A missing file is a value, not `ActiveStorage::FileNotFoundError`. The
  optional makes the caller handle the case that Prose rescues.
- It also keeps app code clear of a `catch .case` pattern on an async path.
  Swift 6.2 release builds crash on that pattern.
- A private file cannot be read this way. `download(_:)` remains the only
  way out for one.

## Rejected

- **Make the storage path public** (`path(for:)`, or a public
  `DiskLayout`). It exposes the disk layout, which ADR 0069 keeps private.
  It also lets app code write or remove files outside the store's rules.
- **Throw `fileNotFound`, as Rails does.** For the one caller a missing
  file is an expected case, not an error. A throw would push the caller
  toward the `catch .case` pattern that 6.2 release builds crash on.
- **Return an `AsyncSequence` of chunks.** That mirrors `blob.download { }`,
  but the only consumer holds the whole archive in memory. More magic than
  it's worth.
- **Read private files too.** No port needs it, so it would be speculative.
  For a private file, `download(_:)` and its route filters remain the gate.

## Consequences

- Surface added: one public method and one `AttachmentError` case on
  `CumulusCore`.
- No dependency, and no migration.
- #470's `MarkdownExporter` builds on it.
