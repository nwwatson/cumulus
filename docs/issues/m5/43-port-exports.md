---
title: "Port: exports — Markdown ZIP and JSON backups built by ExportJob, broadcast on `exports`, streamed to admins"
labels: [complexity:high, area:port, kind:feature]
depends_on: [10-core-attachments-and-storage, 13-core-websocket-turbo-streams]
---
## Milestone & why now
M5, track E, kept only if owner decision 1 keeps exports. prose-swift has
no export.

Prose's behaviour:
- **Model** (`app/models/export.rb`): `format` (markdown, json), `status`
  (pending, processing, completed, failed), `error_message`,
  `completed_at`, `user`, an attached `file`. Only the newest 10 are kept;
  creating an export destroys the rest with their files (`:53-56`).
  The filename is `prose-export-<date>-<id>.zip|json` (`:26-36`).
- **Admin** (`admin/exports_controller.rb`, admin role only): index,
  create (an unknown format redirects with an alert), destroy. The index
  subscribes to `exports` (`admin/exports/index.html.erb:2`).
- **Job** (`export_job.rb`): marks processing and broadcasts, builds the
  file, attaches it and completes; any error marks it failed with the
  message truncated to 500 characters; it always broadcasts a replace of
  `dom_id(export)` at the end.
- **Download** (`admin/export_downloads_controller.rb`): admin only,
  completed exports only, streamed through the app with
  `disposition: attachment`, because a JSON export holds every
  subscriber's email and a blob URL never expires (`:2-6`).
- **JSON** (`exports/json_exporter.rb`): `{format: "prose", version: 1,
  exported_at, site, authors, categories, tags, posts, pages,
  navigation_items, mailing_lists, subscriber_labels, subscribers}`. Site
  settings are an **allowlist** (`:13-21`), so no key or secret is
  exported; no password digest or auth token is exported.
- **Markdown** (`exports/markdown_exporter.rb`): a ZIP of
  `posts/<slug>.md` and `pages/<slug>.md` with YAML front matter (nil and
  empty values dropped) and the body converted by ReverseMarkdown, plus
  `images/<id>-<slugified name>.<ext>` for the featured image and inline
  images, referenced as `../images/…`. Embeds become plain links. A
  missing file is skipped with a warning.

**Paywall (owner decision 2).** The ledger lists exports among the
paywall leaks. An export is a full-site backup, so it holds every post in
full by design; what protects paid content is that only an admin can make
or fetch one, and that the download has no shareable URL. The criteria
keep both.

**Honest gaps.**
- **ZIP.** No zip library is in either graph. Options, a port decision
  recorded in the PR:
  1. **ZIPFoundation** (`weichsel/ZIPFoundation`). Verified with
     `gh repo view` on 2026-12-15: MIT, release 0.9.21 of 2026-11-21. On
     Linux its manifest links the system `zlib` (`zlib1g-dev` in the
     build image). Its Swift 6 strict-concurrency status is not verified.
  2. **A stored-only ZIP writer in app code**: local headers, CRC-32 and
     a central directory, no compression, about 150 lines. Images are
     already compressed and Markdown is small. No dependency.
     **Recommended.**
  3. Shelling out to `zip` in the container: rejected, it adds an image
     package and a process per export.
- **HTML to Markdown.** No Swift package was found or verified. Post
  bodies are sanitized by the `post` preset (ADR 0031), a closed element
  set, so the port writes a converter for exactly that set.
- **YAML.** No YAML library is in the graph. Front matter is emitted by
  hand with every string double-quoted and escaped.

## App-developer API
App code:
```swift
struct ExportJob: Job {
    var exportID: ObjectID
    func perform(_ job: JobContext) async throws {
        var export = try await Export.find(\.id, exportID, on: job.db)
        try await export.markProcessing(on: job.db)
        try await job.broadcast(to: "exports", .replace(export.domID, ExportRow(export: export)))
        // build with JSONExporter or MarkdownExporter into storage (draft 10), complete or fail, broadcast
    }
}
```

## Rails analogue / deliberate divergence
rubyzip and reverse_markdown become app code; the file lives in draft
10's storage. Exported ids are hex ObjectIDs. The JSON keys stay Prose's
for the fields prose-swift has.

## Acceptance Criteria
- [ ] `Export` model and admin routes (index, create, destroy,
      `GET /admin/exports/:id/download`). A writer is refused on every
      one. Tests.
- [ ] Creating an export keeps the newest 10 and deletes the others'
      files. Test.
- [ ] The job moves pending → processing → completed, or → failed with
      the error truncated to 500 characters, and broadcasts a replace of
      the row on `exports` at start and end. Tests, including a forced
      failure.
- [ ] JSON: the allowlisted settings only; a test sets every secret field
      prose-swift has and asserts none appears; no password digest,
      session or subscriber token appears. Test.
- [ ] JSON lists every post and page whatever its status or visibility,
      with `content_html`, and every subscriber with labels and lists.
      Test.
- [ ] Markdown: one file per post and page, front matter quoted so a
      title holding `: "` and a newline round-trips through a YAML parser
      in the test, and images under `images/` linked as `../images/…`.
- [ ] The converter maps the Markdown-expressible elements of the post
      allowlist (`SanitizerAllowlist.swift:31-36`: headings, `p`, `br`,
      `strong`/`b`, `em`/`i`, `del`, `a`, `ul`/`ol`/`li`, `blockquote`,
      `code`, `pre`, `img`, `hr`, `figure`/`figcaption`) and keeps the rest's text, as ReverseMarkdown's
      `unknown_tags: :bypass` does. Golden-style tests: HTML in, Markdown
      out.
- [ ] The archive opens with `unzip -t` and the system's ZIP reader. Test
      runs `unzip -t` where available, else skips.
- [ ] A missing image file is skipped and logged; the export still
      completes. Test.
- [ ] Download streams the file with `Content-Disposition: attachment`
      and the Prose filename; a pending, failed or unknown export
      redirects with an alert. No storage URL is exposed. Tests.
- [ ] Manual check, recorded in the PR: the index row updates without a
      reload, and the ZIP opens in Finder.

## Tests
prose-swift `AppTests` against a real Mongo, with storage in a temp dir.

## Out of scope
- Importing an export back (Prose has no importer for it).
- Compression (option 2), scheduled exports, exports per author.
