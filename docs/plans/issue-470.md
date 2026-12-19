# Issue #470: Port: exports — Markdown ZIP and JSON backups built by ExportJob, broadcast on `exports`, streamed to admins

Planned 2026-12-17 against cumulus `origin/master` bfdce6d, prose-swift
`origin/master` 85ae266 (after the #466 AI chat merge) and prose-rails
c176ff7. Nothing was built while planning; every "probed" below says what
was run.

## Where the work happens

| What | Where |
|---|---|
| Framework gap G1 (below) | a cumulus issue, an ADR, a cumulus PR. **First, and blocking.** |
| The port | a new prose-swift worktree `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-470`, branch `issue-470-exports`, off prose-swift `origin/master` (85ae266 or later) |
| Plan and ledger | this cumulus worktree: `docs/plans/issue-470.md`, `docs/issues/m5/README.md`. That PR says `Closes #470`. |
| Rails source | `/Users/nwwatson/Projects/full-stack-vapor/prose-rails` (read only) |

prose-swift's `Package.swift` depends on `../cumulus` (the main checkout),
so G1 must be merged and that checkout fast-forwarded before the port
builds.

## Understanding

Port Prose's export feature to prose-swift: an admin asks for a Markdown
ZIP or a JSON backup, a job builds it into private storage, the admin
index row updates over the `exports` broadcast stream, and the finished
file is downloaded through the app.

### What Prose does (read, with file:line)

- **Model** `app/models/export.rb`: `format` markdown/json (`:4`), `status`
  pending/processing/completed/failed (`:5`), `belongs_to :user` (`:7`),
  `has_one_attached :file` (`:8`), `recent` = `created_at desc` (`:10`).
  `download_filename` is `prose-export-<created_at date>-<id>.<zip|json>`
  (`:26-32`), content type `application/zip` or `application/json`
  (`:34-36`). `mark_processing!` also clears `error_message` (`:38-40`).
  `complete_with!` attaches, then sets `completed` and `completed_at`
  (`:42-45`). `fail_with!` stores `error.message.to_s.truncate(500)`
  (`:47-49`): Rails' `truncate(500)` gives at most 500 characters, the
  last three being `...` when it cut. After create, every export outside
  the newest 10 is destroyed with its file (`:12`, `:53-56`); the new one
  counts as one of the 10. Migration `db/migrate/20260917120129_create_exports.rb:13`
  indexes `created_at`.
- **Admin** `app/controllers/admin/exports_controller.rb`: `require_admin`
  (`:3`); `index` (`:5-7`); `create` reads `params[:format_type]`, saves,
  enqueues, redirects with "Export started. It will be ready to download
  shortly."; an invalid format redirects with the alert "Unknown export
  format." (`:9-18`); `destroy` redirects with "Export deleted."
  (`:20-23`). Routes: `config/routes.rb:148-149`.
- **Download** `app/controllers/admin/export_downloads_controller.rb`:
  `require_admin` (`:10`), `Export.completed.find` (`:13`), a completed
  export with no file redirects with "That export file is no longer
  available." (`:14`), else `send_blob_stream … disposition: :attachment`
  (`:16`). The reason is at `:2-6`.
- **Job** `app/jobs/export_job.rb`: a deleted export is discarded (`:4`);
  `mark_processing!` then broadcast (`:7-8`); build and complete
  (`:10-11`); any `StandardError` → `fail_with!` and an error log line,
  **not re-raised** (`:12-14`); always a final broadcast if the record
  still exists (`:15-17`); the broadcast is a `replace` of
  `dom_id(export)` with the row partial on `"exports"` (`:22-28`).
- **JSON** `app/services/exports/json_exporter.rb`: the top-level keys
  (`:36-52`), the settings allowlist (`:13-21`, applied at `:56-58`),
  navigation (`:60-64`), authors (`:66-82`), categories (`:84-88`), tags
  (`:90-92`), posts (`:94-107`, every post, ordered by id), pages
  (`:109-118`), labels (`:120-122`), lists (`:124-128`), subscribers
  (`:130-143`). Pretty-printed (`:31`).
- **Markdown** `app/services/exports/markdown_exporter.rb`: every post to
  `posts/<slug>.md`, every page to `pages/<slug>.md`, then the registered
  blobs (`:25-29`); post front matter (`:45-62`), page front matter
  (`:64-75`); nil and `[]` values dropped, document is
  `<yaml>---\n\n<markdown>` (`:77-80`; Ruby's `to_yaml` starts with
  `---\n`); body through `ReverseMarkdown.convert(html, unknown_tags:
  :bypass, github_flavored: true).strip + "\n"`, `""` for a blank body
  (`:82-87`); an image attachment is `<p><img src="../images/…" alt=caption
  or filename></p>`, X posts and YouTube videos are `<p><a href=url>url</a></p>`
  (`:90-106`); the image path is `images/<blob id>-<parameterized base, or
  "file"><lowercased .ext>` (`:109-115`); a missing blob file is skipped
  with a warning, and the link to it stays (`:123-128`).
- **Views** `app/views/admin/exports/index.html.erb` (subscribes at `:2`,
  two `button_to` forms sending `format_type` at `:13`, `:20`, empty state
  at `:34`) and `_export.html.erb` (row `<li id="export_<id>">`, format
  label, status badge, `with_time` date, requester's display name, size
  when completed, error text when failed, Download link with
  `data-turbo="false"` only when completed with a file, delete `button_to`
  with a confirm). Strings: `config/locales/en.yml:661-682` and
  `:1119-1123`. Badge colours: `app/helpers/admin_helper.rb:87-94`.
  Sidebar: `app/views/layouts/_admin_sidebar_content.html.erb:69` (admins
  only, last in System, icon `arrow-down-tray`, path data at
  `admin_helper.rb:23`). Settings page link:
  `app/views/admin/settings/edit.html.erb:8`.

### Framework check

Checked against cumulus bfdce6d (`git diff 0b64cac bfdce6d -- Sources` is
empty, so the Sources read at 0b64cac are current).

| Question | Answer | Evidence |
|---|---|---|
| Store a generated file from a job, no upload, no request | **Yes** | `AttachmentStore.storePrivate(_ bytes: Data, filename:, contentType:)`, `Sources/CumulusCore/Storage/AttachmentStore.swift:178`; `app.cumulus.attachments` has no request, `Application+Attachments.swift:11` |
| Download with `Content-Disposition: attachment` and a chosen filename | **Yes** | `download(_:)`, `AttachmentStore.swift:228-239`, sends `attachment; filename="<stored filename>"`, `nosniff`, `private, no-store`. The filename is the one given to `storePrivate`. It is cut to 64 ASCII characters (`:244`); `prose-export-2026-12-17-<24 hex>.json` is 53, all in the kept set. |
| No storage URL | **Yes** | `PrivateAttachment` has no `url` (compile-fail pin `Tests/CumulusDataTests/CompileFail/attachments-private-has-no-url.swift`) |
| `PrivateAttachment?` as a model field, set by `updateAll` | **Yes** | `Tests/CumulusDataTests/AttachmentIntegrationTests.swift:32,85`; `FieldUpdate.set<V: Encodable>` (`Sources/CumulusData/FieldUpdate.swift:52,59`) |
| Broadcast from a job | **Yes**, as `job.application.cumulus.streams.broadcast(to:_:)` | `Sources/CumulusCore/Streams/Streams.swift:52`. **`JobContext` has no `broadcast` member** (`Sources/CumulusQueue/JobContext.swift:19-41`); the issue body's `job.broadcast(...)` is the pre-ADR spelling, ADR 0071 overrides it. Precedent: prose-swift `app/jobs/SyncMembershipTierJob.swift`, `app/jobs/AiResponseJob.swift`. |
| `streams.record` in tests | **Yes** | `Sources/CumulusTesting/StreamRecording.swift:27` |
| Can a test read the stored bytes | **Yes**, through the download route | the in-memory tester collects the streamed body (`Tests/CumulusCoreTests/AttachmentDownloadTests.swift:34-56`) |
| Read a stored **public image's** bytes (featured and inline images, for the ZIP) | **No. Gap G1.** | `AttachmentStore`'s whole public surface is `configure`, `store` ×2, `storePrivate`, `exists`, `download` (private only), `purge` ×2. `DiskLayout` is internal. Nothing returns an `Attachment`'s bytes or path. |

**G1: no way to read a stored public attachment's bytes.** Rails'
exporter calls `blob.download` (`markdown_exporter.rb:125`). In Cumulus an
app can ask only whether the original exists. The Markdown criteria
(images under `images/`, a missing file skipped and logged) cannot be met
without it. Building `storage/public/<k0k1>/<k2k3>/<key>/original.<ext>`
by hand in prose-swift would copy an internal layout into app code, which
is the workaround the port rule forbids. No existing issue covers it
(`gh issue list --search "attachment bytes read"` returned only #436,
#437, #467, #502).

Proposal for `/design-api` to accept or change (one spelling, not settled):

```swift
// CumulusCore, AttachmentStore. Rails: blob.download
/// The original's bytes, or nil when it is not in public storage.
public func read(_ attachment: Attachment) async throws -> Data?
```

`nil` is Rails' `ActiveStorage::FileNotFoundError`; a read error throws
`AttachmentError`. No request needed. This plan is written against that
shape; if the ADR picks another, only `MarkdownExporter`'s one call site
and one test helper change.

**This port is blocked until G1 lands.** Nothing else in the port needs a
framework change.

### Interpretations this plan is written against (flag each in the PR)

1. **Download of a pending, failed or unknown export redirects with the
   alert**, as the issue's criterion says. Prose answers 404 for those
   (`Export.completed.find`, `export_downloads_controller.rb:13`) and
   redirects only for a completed export without a file. The criterion
   wins; the alert is Prose's "That export file is no longer available."
   for all of them. An id that is not 24 hex characters stays the
   framework's 404 (the `ObjectID` parameter does not parse).
2. **A completed export whose file has gone from disk answers the
   framework's 404** (`AttachmentStore.swift:231`). There is no public
   `exists` for a private file; #580 tracks the purge race. Not planned
   around.
3. **The stream route stays behind `RequireAuthentication` alone** (ADR
   0071 decision 6). Only the admin-only index signs a subscription to
   `exports`, so a writer is never handed one. A writer who replays an
   admin's token is admitted by the ADR's design; the row holds no
   export content, only status, requester name and size.
4. **Chats and messages are not exported.** Prose's exporter has no
   `chats` or `messages` key (`json_exporter.rb:36-52`; `grep -i
   "chat\|message" app/services/exports/*.rb` in prose-rails finds
   nothing). See Non-Goals.
5. **JSON keys Prose has and prose-swift lacks are left out**, not sent as
   null: `locale`, `email_provider` (the port sends through SendGrid only)
   from the settings allowlist. Everything else in `:13-21` maps to a
   stored field (table in step 6).
6. **`posts[].user_id` is the id of the `User` whose `identityID` is the
   post's `authorID`** (prose-swift's `authorID` is an `Identity` id), so
   it still points into `authors[].id` as it does in Prose; `null` when no
   user has that identity. Same for pages.
7. **Enum values are spelled as Prose spells them** where the raw values
   differ: `visibility` `members_only` / `paid_only`, `theme_mode`
   `visitor_choice`. Reuse whatever mapping the REST API (`PostJSON`,
   `ApiSiteController`) already has; add a small one only if none exists.
8. **Tables are not converted.** The criterion's element list has no table
   element, so a table's text is kept (cells separated by a space, one row
   per line). ReverseMarkdown with `github_flavored: true` would write a
   GFM table; record the difference in the PR and README.
9. **A YouTube embed** (`<iframe src="https://www.youtube.com/embed/<id>">`,
   the only embed prose-swift stores) becomes a paragraph holding a plain
   link to that `src`. Prose links the stored watch URL, which prose-swift
   does not keep. X posts are not ported, so nothing to convert.
10. **The archive is built in memory** as one `Data` and handed to
    `storePrivate`, the shape ADR 0069 decided ("A job storing bytes").
    Prose streams blobs in chunks. See Risks.
11. **Entries past ZIP's 32-bit limits fail the export** with a clear
    message (ZIP64 is not written).

## Milestone

M5 (the full Prose port), track E, draft 43, kept by owner decision 1 of
2026-12-15. The Prose need: `app/models/export.rb`,
`app/jobs/export_job.rb`, `app/services/exports/*`, the two admin
controllers. Ledger lines: `docs/issues/m5/README.md` `| #470 (43) | …`
and `- [ ] #470 (43-port-exports)`.

## ADR Coverage

- **Covered:** private storage and download, ADR 0069 decisions 3 and 7
  and its "A job storing bytes, and the private download" sample (which
  names this job); spellings in ADR 0082. Broadcast, subscription,
  `<TurboStreamSource>`, forms in broadcast markup and `streams.record`,
  ADR 0071 (its samples name `ExportJob`, `AdminExportRow`,
  `StreamName.exports`). Sanitizer set the converter reads, ADR 0031 as
  extended by ADR 0075 (tables, `action-text-attachment`, the `embeds`
  knob).
- **Missing: G1 needs `/design-api`.** No accepted ADR gives an app a way
  to read a stored public attachment's bytes. It is new app-developer-
  facing API on `AttachmentStore`, so it needs an ADR (an `extends 0069`
  record; take the next free number from `ls docs/adr` and from open PRs,
  0087 and 0088 are unused on `origin/master` today). **The pipeline
  stops at step 0 until that ADR is accepted and implemented.**
- **No ADR needed for the app code:** the stored-only ZIP writer (issue
  option 2, the recommended one), the HTML-to-Markdown converter and the
  YAML emitter are prose-swift code with no new dependency. Choosing
  ZIPFoundation, or any other package, would need an ADR first; this plan
  does not.

## Files to Touch

### cumulus, G1 (its own issue and PR; listed so the scope is visible)

- `docs/adr/00NN-read-a-stored-attachment.md` — the `/design-api` record.
- `Sources/CumulusCore/Storage/AttachmentStore.swift` — the read call.
- `Tests/CumulusCoreTests/AttachmentStoreTests.swift` — bytes back, `nil`
  after `purge`, `nil` for a private key, `notConfigured` before
  `configure`.
- `.claude/skills/cumulus-conventions/SKILL.md` — one line where the
  attachment calls are listed.
- `docs/issues/m5/README.md` — a box for the G1 issue.

### cumulus, this issue's PR

- `docs/plans/issue-470.md` — this plan.
- `docs/issues/m5/README.md` — tick `- [ ] #470 (43-port-exports)`; add a
  box for any follow-up filed (streamed archive, see Non-Goals).

### prose-swift, new files

- `app/models/Export.swift` — `@Model("exports")`: `id`, `format`
  (`Format`: markdown, json), `status` (`Status`: pending, processing,
  completed, failed), `errorMessage: String?`, `completedAt: Date?`,
  `userID: ObjectID`, `file: PrivateAttachment?`, `createdAt`,
  `updatedAt`; `Index(\.createdAt)`; `retentionLimit = 10`; `recent`
  query (`createdAt` descending, then `id` descending); `downloadFilename`,
  `fileExtension`, `contentType` (`.zip` / `.json`), `domID`
  (`"export_\(id.hexString)"`).
- `app/models/Export+Lifecycle.swift` — `request(format:by:on:)` (create),
  `prune(on:attachments:)`, `markProcessing`, `complete(with:)`,
  `fail(with:)` (each a field-scoped `updateAll` on `\.id == id` that
  reports whether a document matched), `destroy(on:attachments:)` (delete,
  then purge the file), `truncatedMessage(_:)` (Rails `truncate(500)`).
- `app/models/Export+View.swift` — `formatLabel` ("Markdown archive",
  "Full site JSON"), `statusLabel` ("Queued", "Processing", "Ready",
  "Failed"), `statusBadgeClass` (`admin_helper.rb:87-94`), `isDownloadable`.
- `app/jobs/ExportJob.swift` — the job (step 5).
- `app/services/exports/ExportBuilder.swift` — `struct ExportBuilder:
  Sendable` holding `build: @Sendable (Export.Format, JobContext) async
  throws -> Data`, `.standard` (the two exporters), and
  `Application.exportBuilder` (a storage key that answers `.standard`
  when unset, so `configure.swift` needs no line; tests set it to force a
  failure).
- `app/services/exports/JSONExporter.swift` — the document and its
  `Encodable` row types, and `static let siteSettingKeys` (the allowlist).
- `app/services/exports/MarkdownExporter.swift` — documents, image
  registry, archive assembly.
- `app/services/exports/HTMLToMarkdown.swift` — the converter, over
  `CanonicalHTML.parse` (`app/helpers/CanonicalHTML.swift`, the existing
  reader of sanitizer output).
- `app/services/exports/FrontMatter.swift` — the YAML emitter.
- `app/services/exports/ZipArchive.swift` — the stored-only writer and
  CRC-32.
- `app/controllers/admin/ExportsController.swift` —
  `Admin.ExportsController` (index, create, destroy) and
  `Admin.ExportDownloadsController` (show).
- `app/config/admin_exports_routes.swift` — `Routes.adminExports` and
  `Routes.adminExportDownload`.
- `app/views/admin/exports/index.html` — the page.
- `app/views/components/admin/export_row.html` — `AdminExportRow`.
- `Tests/AppTests/Support/ExportsTestDatabase.swift` — database names,
  `withApp` (calls `configureTestServices`, then
  `configureTemporaryRoot(variants: ImageVariant.self)`), fixtures, a raw
  request helper that returns status, headers and body **bytes**
  (`AdminBrowser.Answer` keeps a `String` body and drops headers).
- `Tests/AppTests/ExportModelTests.swift`,
  `Tests/AppTests/AdminExportsTests.swift`,
  `Tests/AppTests/ExportJobTests.swift`,
  `Tests/AppTests/JSONExporterTests.swift`,
  `Tests/AppTests/MarkdownExporterTests.swift`,
  `Tests/AppTests/HTMLToMarkdownTests.swift`,
  `Tests/AppTests/FrontMatterTests.swift`,
  `Tests/AppTests/ZipArchiveTests.swift`.
- `Tests/AppTests/Fixtures/html-to-markdown/<case>.html` and `<case>.md` —
  the golden pairs.

### prose-swift, existing files (the shared ones other ports edit are marked ⚠)

- ⚠ `app/config/configure.swift` — add `Export.self` to
  `app.cumulus.models` (after `Chat.self, Message.self,` on a line of its
  own: `Export.self,`) and `ExportJob.self` to `app.cumulus.queue.jobs`
  (after `AiResponseJob.self`).
- ⚠ `app/config/routes.swift` — a new `Group(before: RequireAdmin()) {
  adminExports; adminExportDownload }` at the end of the
  `RequireAuthentication(), LoadAdminLayout()` group, after the
  membership-tiers group, with a comment naming `require_admin`
  (`exports_controller.rb:3`, `export_downloads_controller.rb:10`).
- ⚠ `app/streams/StreamName+Prose.swift` — `static let exports =
  StreamName("exports")`.
- ⚠ `Tests/AppTests/SeedsTests.swift` — append `, exports 0` to both
  `seededLine` and `productionSeededLine` (after `messages 0`).
- ⚠ `bin/demo-m1` — append `, exports 0` to `EXPECTED` (line 206).
- ⚠ `Tests/AppTests/AdminPostsTests.swift` — the route-table pin near
  line 828 gains `GET /admin/exports`, `POST /admin/exports`,
  `DELETE /admin/exports/:id`, `GET /admin/exports/:id/download` (GET rows
  only if the pin lists GETs; follow the list's own rule).
- ⚠ `app/views/components/admin_sidebar.html` — an Exports link, admins
  only, last in System after Webhooks (inside the same `@if` as Webhooks).
- ⚠ `app/helpers/AdminIcon.swift` — `case arrowDownTray` with the path at
  `admin_helper.rb:23`.
- ⚠ `Tests/AppTests/AdminLayoutTests.swift` — the two whole-sidebar pins
  (near lines 176 and 322), the href list (near 478-490, add
  `/admin/exports` last) and the writer test (add: no `/admin/exports`).
- ⚠ `Tests/AppTests/AdminPostsViewTests.swift` — its two sidebar pins
  (near lines 201 and 347).
- `app/views/admin/settings/edit.html` — the "Export your content
  (Markdown or JSON) →" link under the description
  (`settings/edit.html.erb:8`).
- `app/controllers/admin/SettingsController.swift` — drop the
  `TODO(cumulus#470)` comment (line 51).
- `Tests/AppTests/AdminSettingsTests.swift` — pin the link (and update
  any whole-page pin it moves).
- `README.md` — a `### Exports` section under `## Admin` (what is
  exported, the differences in "Interpretations", the in-memory limit),
  and remove `- No "Export your content" link yet (cumulus#470).` (line
  491).

No `Package.swift`, `Dockerfile` or `compose.yaml` change: no dependency,
and `/app/storage` is already writable (`Dockerfile:75`).

## Order of Operations

0. **G1 first. Stop here until it is done.** File the cumulus issue ("Gap:
   read a stored public attachment's bytes, found planning #470"), label
   it `needs-adr`, run `/design-api`, implement, gate with `bin/check`,
   merge, and add its box to the M5 ledger. Then fast-forward the main
   cumulus checkout (only if it is clean) so `../cumulus` has the call.
   Create the worktree: `git -C ../prose-swift worktree add
   ../prose-swift-470 -b issue-470-exports origin/master`. Check `gh pr
   list --repo nwwatson/prose-swift` for open PRs that touch the ⚠ files.
   Heavy commands go through
   `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 470 <cmd>`.

1. **`ZipArchive`** (no Mongo, no app). `struct ZipArchive { mutating func
   add(_ name: String, _ bytes: Data) throws; func finish() -> Data }`.
   Per entry: local header (signature `0x04034b50`, version needed 10,
   flags `0x0800` (UTF-8 names), method 0, DOS time and date from one
   instant given at init in UTC, CRC-32, both sizes, name), then the
   bytes. At the end the central directory (`0x02014b50`, version made by
   `0x0314`, external attributes `0o100644 << 16`) and the end record
   (`0x06054b50`). No data descriptors, no extra fields, no compression.
   CRC-32 is the reflected `0xEDB88320` table, written here (Foundation
   has none; do not import zlib). `add` throws a typed `ZipError` for: an
   empty name, a name starting with `/`, holding `\`, a NUL or a `..`
   segment, a duplicate name, more than 65,535 entries, or any size or
   offset at or over `0xFFFF_FFFF`. Verify with step 1's tests.

2. **`FrontMatter`.** Input is an ordered list of `(key, value)` where a
   value is `.string`, `.bool` or `.strings`. Output starts `---\n`, one
   `key: value` line each, lists as `key:\n  - "…"` lines; the caller adds
   the closing `---\n\n`. **Every string is double-quoted**: `\` → `\\`,
   `"` → `\"`, LF → `\n`, CR → `\r`, TAB → `\t`, every other C0 control
   and DEL → `\xNN`, U+0085 → `\N`, U+2028 → `\L`, U+2029 → `\P`, U+FEFF →
   `﻿`. Booleans are bare `true` / `false`. Keys are the fixed ASCII
   names. `nil` strings and empty lists are dropped by the caller
   (`markdown_exporter.rb:78`); an empty string is kept, as in Prose.

3. **`HTMLToMarkdown`.** `static func markdown(_ html: SafeHTML, image:
   (RichText.Attachment) -> String?) -> String`, walking
   `CanonicalHTML.parse`. Rules:
   - `h1`–`h6`: `#`×n, a space, the inline content; a blank line after.
   - `p`: inline content, blank line after. `br`: two spaces and a newline.
   - `strong`/`b`: `**…**`. `em`/`i`: `_…_`. `del`: `~~…~~`. Empty content
     writes nothing.
   - `a` with `href`: `[text](href)`; without, its text.
   - `img`: `![alt](src)`.
   - `ul`/`ol`/`li`: `- ` or `1. ` (numbered from 1), nested lists
     indented under their item.
   - `blockquote`: every line prefixed `> `.
   - `code` outside `pre`: backticks, with a longer fence when the text
     holds a backtick. `pre`: a fenced block, text verbatim and unescaped,
     the info string from `pre`'s `lang` or the inner `code`'s
     `language-…` class when present.
   - `hr`: `* * *` (ReverseMarkdown's form).
   - `figure`: its content. `figcaption`: its text as its own paragraph.
   - `action-text-attachment`: `image(reference)` returns the relative
     path for a `blob` image; write `![caption ?? alt ?? filename](path)`
     as its own paragraph; `nil` writes nothing.
   - `iframe`: a paragraph `[src](src)` (interpretation 9).
   - **Everything else** (`span`, `div`, `mark`, `sub`, `sup`, `kbd`,
     `time`, the table elements, …): the element is dropped and its
     children are converted in place (`unknown_tags: :bypass`). Table rows
     end a line and cells are joined by a space (interpretation 8).
   - Text: `&nbsp;` to a space; `\`, `*`, `_`, `` ` ``, `[`, `]` escaped
     with a backslash; a line that would start with `#`, `>`, `-`, `+` or
     `<digits>.` gets its first character escaped.
   - The result is trimmed and ends with one newline; `""` for a blank
     body.
   The goldens say what the exact output is. Where the Rails oracle is
   available (`script/rails-oracle` in prose-swift, or a local Ruby with
   the `reverse_markdown` version in prose-rails' `Gemfile.lock`), write
   each golden's `.md` from ReverseMarkdown's real output and note every
   fixture where the port deliberately differs. If the gem cannot be run
   without installing something, ask before installing; failing that,
   hand-write the goldens and **say in the PR that they were not checked
   against the gem.** Do not claim "as ReverseMarkdown writes it" unprobed.

4. **`Export` model.** Fields and helpers as in Files to Touch. Register
   in `configure.swift`; update the two seeded lines and `bin/demo-m1`.
   - `request(format:by:on:)`: build with `createdAt == updatedAt == now`,
     `create`, then `prune`.
   - `prune(on:attachments:)`: `recent.all`, drop the first 10, and for
     each of the rest `delete(on:)` then `attachments.purge(file)` (purge
     after the delete reports a removal, ADR 0069). Two exports made in
     the same millisecond have no defined order (BSON dates are whole
     milliseconds, ObjectId tails are random); tests give explicit
     `createdAt` values.
   - `truncatedMessage`: at most 500 `Character`s; when longer, the first
     497 plus `...`.
   - `downloadFilename`: the date is `createdAt` in UTC as `yyyy-MM-dd`.
   - `markProcessing` sets `status`, clears `errorMessage`, touches
     `updatedAt`; `complete(with:at:)` sets `file`, `status`,
     `completedAt`; `fail(with:)` sets `status` and `errorMessage`. Each
     returns `Bool` (one document matched).

5. **`ExportJob`.** `struct ExportJob: Job, Equatable { var exportID:
   ObjectID }`.
   ```
   guard let export = first(where id) else { return }        // export_job.rb:4
   guard try await export.markProcessing(on: job.db) else { return }
   broadcast(reread)                                          // start
   do {
       let data = try await job.application.exportBuilder.build(export.format, job)
       let file = try await attachments.storePrivate(
           data, filename: export.downloadFilename, contentType: export.contentType)
       if try await !export.complete(with: file, at: job.now, on: job.db) {
           await attachments.purge(file)                      // deleted meanwhile: no orphan
       }
   } catch is CancellationError {
       throw CancellationError()                              // shutdown: let the queue retry
   } catch {
       _ = try await export.fail(with: error, on: job.db)
       job.logger.error("[ExportJob] Export <hex> failed: <type>: <message>")
   }
   if let stored = first(where id) { broadcast(stored) }      // end, always
   ```
   - **Plain `catch` only.** No typed-throws `catch .someCase` pattern in
     this job or in any action: Swift 6.2 release builds crash on it
     inside async actions. Match with `catch is T` / `catch let e as T`
     or a plain `catch` that inspects and rethrows.
   - The failure message is `String(describing: error)` (or
     `localizedDescription` for an `Error` that is `LocalizedError`), then
     `truncatedMessage`.
   - Errors from the status writes themselves propagate, and the queue
     retries (up to five attempts); a retry is safe, since
     `markProcessing` runs again and a file is stored only on success.
   - The broadcast is `job.application.cumulus.streams.broadcast(to:
     .exports, .replace(export.domID, AdminExportRow(export: export,
     requestedBy: name)))`. The job looks the requester's name up
     (`User` → `Identity.name`) and passes it. **The row component must
     not read `Current.*`**: a job has no request scope and an unset
     `RequestLocal` traps the process.
   - Register in `app.cumulus.queue.jobs`.

6. **`JSONExporter`.** `static func document(on db: Database, now: Date)
   async throws -> Data`. `Encodable` structs with snake-case `CodingKeys`
   and hand-written `encode(to:)` so a nil is `null`, as `PostJSON` does.
   Encoder: `[.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]`
   (Prose's key order is insertion order; `JSONEncoder` cannot keep one,
   so keys are sorted: record it). Dates: `Date.iso8601` from
   `Date+Prose.swift`. Ids: `hexString`. Sorts: by `id.hexString` where
   Prose orders by id.
   - Top level: `format: "prose"`, `version: 1`, `exported_at`, `site`,
     `authors`, `categories`, `tags`, `posts`, `pages`,
     `navigation_items`, `mailing_lists`, `subscriber_labels`,
     `subscribers`.
   - `site`, **an allowlist written key by key, never a dump of the
     model**:

     | Key | prose-swift field |
     |---|---|
     | `site_name`, `site_description` | `name`, `description` |
     | `theme_mode`, `block_crawlers` | `themeMode`, `blockCrawlers` |
     | `heading_font`, `subtitle_font`, `body_font`, `heading_font_size`, `subtitle_font_size`, `body_font_size` | `typography.*` |
     | `background_color`, `dark_theme`, `dark_bg_color`, `dark_text_color`, `dark_accent_color` | `colors.background`, `.darkTheme`, `.darkBackground`, `.darkText`, `.darkAccent` |
     | `email_accent_color`, `email_background_color`, `email_body_text_color`, `email_heading_color`, `email_font_family`, `email_footer_text`, `email_preheader_text`, `email_default_template`, `email_social_twitter`, `email_social_github`, `email_social_linkedin`, `email_social_website` | `email.*` (stored values, not the `resolved…` ones) |
     | `ai_model`, `ai_max_tokens`, `image_model`, `payments_currency` | same names |

     Left out because prose-swift has no field: `locale`,
     `email_provider`. Never written: `activityPubPrivateKey`,
     `activityPubPublicKeyPEM`, `activityPubEnabled`,
     `activityPubUsername`, `defaultOGImage`, `email.headerLogo`.
   - `authors`: every `User` with its `Identity`: `id`, `email`, `role`,
     `name`, `handle`, `bio`, `website_url`, `twitter_handle`,
     `github_handle`, `created_at`. No `passwordDigest`.
   - `categories` (`Category.ordered`): `id`, `name`, `slug`,
     `description`, `position`. `tags` by name: `id`, `name`, `slug`.
   - `posts`, **`Post.where()` with no scope** (drafts, scheduled,
     members-only and paid-only included): `id`, `title`, `subtitle`,
     `slug`, `status`, `visibility`, `featured`, `show_toc`,
     `meta_description`, `category_id`, `user_id`, `published_at`,
     `created_at`, `updated_at`, `tag_ids` and `mailing_list_ids` (sorted
     hex), `featured_image` (the attachment's `filename`, or null),
     `content_html` (`bodyHTML` as stored).
   - `pages`, every page: `id`, `title`, `slug`, `status`,
     `meta_description`, `user_id`, `published_at`, `created_at`,
     `updated_at`, `content_html`.
   - `navigation_items` by location, position, id: `label`, `url`,
     `location`, `position`, `open_in_new_tab`.
   - `mailing_lists`: `id`, `name`, `slug`, `description`, `frequency`,
     `active`, `subscribe_by_default`. `subscriber_labels` by name: `id`,
     `name`, `color`.
   - `subscribers`: `id`, `email`, `confirmed_at`, `unsubscribed_at`,
     `email_frequency`, `created_at`, `label_ids`, `mailing_list_ids`
     (sorted hex). No `authTokenDigest`, no `authTokenSentAt`.

7. **`MarkdownExporter`.** `static func archive(on db:, attachments:
   AttachmentStore, logger:, now:) async throws -> Data`.
   - Posts: every post, `posts/<slug>.md`. Front matter, in Prose's order:
     `title`, `subtitle`, `slug`, `status`, `visibility`, `published_at`,
     `author` (the `Identity` name of `authorID`), `category` (name),
     `tags` (names, sorted), `featured` (bool), `meta_description`,
     `featured_image` (`../<image path>` when the post has one). Pages:
     `title`, `slug`, `status`, `published_at`, `author`,
     `meta_description`, at `pages/<slug>.md`.
   - Document: `FrontMatter` + `---\n\n` + `HTMLToMarkdown`.
   - Image registry: path `images/<key>-<base>.<ext>` where `<key>` is the
     attachment key, `<base>` is the filename without its extension,
     `parameterized`, or `file` when that is empty, and `<ext>` is
     `contentType.fileExtension`. Inline images come from
     `Attachment(rebuiltFrom: reference)` for `blob` references; one whose
     reference does not rebuild writes nothing. The same key registers
     once.
   - After the documents, for each registered image in a stable order
     (sorted by path): `try await attachments.read(image)` (G1). `nil` →
     `logger.warning("[MarkdownExporter] Skipping missing file for
     attachment <key>")` and no entry; the link in the Markdown stays, as
     in Prose. Bytes → `add`.
   - A slug that `ZipArchive` refuses (a `/`, a `..`) fails the export
     with the `ZipError`; slugs are parameterized on save, so this is a
     guard, not a path anyone should hit.

8. **Routes, controllers, views.**
   - `Routes.adminExports = Resources(in: admin, index:, create:,
     destroy:)`; `Routes.adminExportDownload = Get(
     "admin/exports/:id/download", Admin.ExportDownloadsController.show)`
     (the shape of `adminWebhookDeliveries`).
   - `index`: `Export.recent.all`, the requesters' names in one lookup,
     and `updates: try Routes.adminStreams.subscription(to: .exports, on:
     req)`.
   - `create`: `req.form` of a type with `formatType: String?` (key
     `format_type`); `Export.Format(rawValue:)` failing, or a missing
     value, → `.redirect(to: Routes.adminExports.path(), alert: "Unknown
     export format.")` and nothing is created or enqueued. Else
     `Export.request`, `req.queue.enqueue(ExportJob(exportID:))`, redirect
     with the notice "Export started. It will be ready to download
     shortly."
   - `destroy`: `find`, `destroy(on:attachments:)`, redirect with "Export
     deleted."
   - `ExportDownloadsController.show(_ req:, id: ObjectID) -> Response`:
     `where(\.id == id).first`; not found, not `completed`, or `file ==
     nil` → set `req.flash.alert` to "That export file is no longer
     available." and `throw Abort.redirect(to:
     Routes.adminExports.path().description)` (the idiom in
     `RequireAdmin`); else `return try await
     req.attachments.download(file)`. Use an optional read, not a `catch`
     pattern, for "not found".
   - `index.html`: `@template(exports: [AdminExportListing], updates:
     StreamSubscription)`, `@layout(Layouts.Admin(title: "Export Content —
     …"))`, `<TurboStreamSource subscription={ updates } />`, the two
     cards each a POST form with a hidden `format_type`, then `<ul>` of
     rows or the "No exports yet." empty state. Classes and strings from
     the ERB.
   - `export_row.html`: `@template(export: Export, requestedBy: String?)`,
     `<li id={ export.domID } …>`, as `_export.html.erb`: date with
     `shortDateTime`, size with `humanSize`, the Download link
     (`data-turbo="false"`) only when `isDownloadable`, the delete form
     (hidden `_method=delete`, `data-turbo-confirm="Delete this export?"`,
     copy the form shape from `components/admin/api_token_list.html`). The
     delete form must **not** carry `data-turbo="false"`: in a broadcast
     row it has no token field and posts with Turbo's `X-CSRF-Token`
     header (ADR 0071 decision 5).
   - Sidebar link and icon; settings page link; drop the TODO.

9. **Tests** (Test Strategy), then update the shared pins listed under
   Files to Touch.

10. **README.**

11. **Gate.** In the prose-swift worktree: `run-gated.sh 470 bin/check`
    with Mongo up. Then `bin/linux-check --app
    ../prose-swift-470` from the cumulus checkout (case-sensitive paths,
    Glibc `Process`, `unzip` in the container). Because the job and the
    download action are async code with `catch`, also build once in
    release (`swift build -c release`) in the container.

12. **Manual check, recorded in the prose-swift PR.** `App db seed`, `App
    serve`, sign in as the admin, open `/admin/exports`, start both
    exports, and confirm each row goes Queued → Processing → Ready
    without a reload. Download both. Open the ZIP in Finder, and run
    `unzip -t` on it. Open one `posts/*.md` and check the image link
    resolves inside the unpacked folder. Sign in as a writer and confirm
    `/admin/exports` redirects.

13. **Ledger** in this cumulus worktree: tick `- [ ] #470
    (43-port-exports)`, add boxes for follow-ups filed. The PR body says
    `Closes #470`, links the prose-swift PR and the G1 PR, and reports the
    `bin/check` result (docs-only fast path, if that is what ran).

## Test Strategy

Swift Testing throughout. Every Mongo-using suite is `@Suite("…",
.serialized, .enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") {
await TestDatabase.isReachable() }, .testDatabases)`;
`TestDatabaseScopingTests.everyMongoSuiteIsScoped` fails the run
otherwise. Each suite gets its own database name from
`ExportsTestDatabase`. Storage is a temp root
(`configureTemporaryRoot(variants: ImageVariant.self)` after
`configureTestServices`), never the repository's `storage/`. No mocked
driver.

**`ZipArchiveTests`** (no Mongo):
- `crc32KnownValues`: `""` → `0`, `"123456789"` → `0xCBF43926`.
- `structure`: build three entries (ASCII name, a UTF-8 name, a binary
  body holding every byte value), then parse the result in the test from
  the end record: entry count, each name, sizes, method 0, flag `0x0800`,
  each local header at its recorded offset, and each body's CRC
  recomputed. Runs everywhere, so Linux has a structural pin even where
  no tool exists.
- `unzipAccepts`: write the archive to a temp file and run `unzip -t`;
  expect exit 0. Enabled only where `unzip` is found (`/usr/bin/unzip` on
  macOS and in `swift:6.2-noble`, both probed); otherwise the test is
  skipped with that reason. Spawn as `FeaturedImageVariantTests` does.
- `refusals`: each bad name, a duplicate, an empty archive (valid: just
  the end record).

**`FrontMatterTests`** (no Mongo):
- `exactText`: a fixed input → the exact emitted text, including a title
  `Notes: "draft"` + newline + `second line`, a backslash, a tab, U+2028,
  an empty string, a list, `true`. Runs everywhere.
- `roundTripsThroughPsych`: the same and a few more hostile strings
  (leading `-`, `#`, `{`, `yes`, `1e3`, `~`, an emoji, a lone `'`) are
  emitted and parsed by `ruby -ryaml -rjson -e 'puts
  JSON.generate(YAML.safe_load(STDIN.read))'`; the JSON is decoded and
  compared with the input, strings as strings. **Psych is the chosen
  parser** because it is Prose's own and what Jekyll reads front matter
  with. Enabled only when `ruby -ryaml -e ''` exits 0 (probed: Ruby 3.3.6
  on the planning Mac parses the escapes above; the `swift:6.2-noble`
  container has neither Ruby nor Python, so it skips there). A YAML
  reader written inside the test would only agree with itself, so none is
  written; `exactText` is the pin that always runs.

**`HTMLToMarkdownTests`** (no Mongo), golden-style: one parameterized test
over `Fixtures/html-to-markdown/*.html`, each sanitized with
`HTMLSanitizer.post` first and compared with its `.md`. Cases: headings
1-6; paragraphs and `br`; `strong`/`b`/`em`/`i`/`del` nested; links with
and without `href`; nested `ul`/`ol`; `blockquote` with two paragraphs;
inline `code` holding a backtick; `pre` with and without a language;
`img`; `hr`; `figure` with `figcaption`; unknown elements (`span`, `mark`,
`sub`, a table) keeping their text; text needing escapes; an
`action-text-attachment` with and without a caption; an unknown
attachment; a YouTube iframe; an empty body. A `PENDING`-free rule: a
fixture with no `.md` fails.

**`ExportModelTests`** (Mongo): `downloadFilename` for both formats and a
date near midnight UTC; `truncatedMessage` at 499, 500, 501 and 600
characters (500 back, ending `...`, for the last two); `retention`: 12
exports with explicit `createdAt`, three of the oldest with stored files →
after `prune` exactly the newest 10 remain and the pruned files are gone
(a download of a kept one answers 200; for the pruned, re-insert the
document with its old `file` and expect the download's 404, which proves
the bytes are gone without reading the disk layout); `requestPrunes`: the
eleventh `request` removes the oldest.

**`AdminExportsTests`** (Mongo, requests through the real routes):
- `writerIsRefused`: a writer gets the `RequireAdmin` redirect on `GET
  /admin/exports`, `POST /admin/exports`, `DELETE /admin/exports/:id` and
  `GET /admin/exports/:id/download`; nothing is created, deleted or
  enqueued, and the download body holds none of the file. `signedOut`:
  each redirects to sign-in.
- `indexSubscribes`: the page holds `<turbo-stream-source
  src="/admin/streams?s=` and one row per export (`StreamSubscription`
  has a `package` init, so this is a request test, not a view test).
  `emptyState`. `rowStates`: pending, processing, completed (Download
  link, size), failed (error text, no Download link).
- `createMarkdown` / `createJSON`: one export `pending` for the signed-in
  user, one `ExportJob` enqueued with its id, redirect and notice.
  `createUnknownFormat` and `createMissingFormat`: redirect with "Unknown
  export format.", nothing created, nothing enqueued.
- `destroy`: document and file gone, notice.
- `downloadCompleted`: status 200, `Content-Disposition` exactly
  `attachment; filename="prose-export-<date>-<hex>.zip"` (and `.json`),
  `Content-Type`, `X-Content-Type-Options: nosniff`, `Cache-Control:
  private, no-store`, body bytes equal to what was stored.
  `downloadPending`, `downloadFailed`, `downloadUnknownID`: redirect to
  `/admin/exports` with the alert. `noStorageURL`: the index and the row
  hold no `/uploads/` and no `storage/` string, and `GET
  /uploads/<file key>/original.zip` is a 404.
- `sidebar` and settings-link pins as listed.
- **Never GET `/admin/streams?s=<valid token>` as a signed-in user**: the
  in-memory tester waits for the body and the test hangs.

**`ExportJobTests`** (Mongo, `queue.enqueue` + `performEnqueued`,
`streams.record(.exports)`):
- `completesMarkdown` / `completesJSON`: `completed`, `completedAt` set,
  `file` set with the Prose filename and content type; two messages, both
  `replace`, both targeting `export_<hex>`; the first holds "Processing",
  the last "Ready" and the Download link.
- `forcedFailure`: `app.exportBuilder` replaced by one that throws an
  error whose description is 600 characters → `failed`, `errorMessage` is
  500 characters ending `...`, no file, the job does not throw, nothing
  is re-enqueued, an error line is logged (`RecordingLog`, as
  `AiResponseJobTests.recordLog`), and the last broadcast holds "Failed"
  and the message.
- `clearsOldError`: a failed export run again ends `completed` with
  `errorMessage == nil`.
- `deletedBeforeRun`: no error, no broadcast. `deletedDuringBuild`: the
  builder deletes the export → no error, no orphan file (the returned
  attachment's download is a 404), no final broadcast.
- `rowReadsNoCurrent` is implied by every test here: the job renders the
  row outside a request scope, and a `Current` read would end the
  process.

**`JSONExporterTests`** (Mongo): 
- `topLevelShape`: the eleven keys plus `format`, `version`,
  `exported_at`; valid JSON.
- `noSecrets`: seed a `SiteSetting` with an ActivityPub key pair
  (`activityPubPrivateKey`, `activityPubPublicKeyPEM`), a `User` with a
  real `passwordDigest`, a `Session`, a `Subscriber` with
  `authTokenDigest`, an `ApiToken`, a `Webhook` with a signing secret, and
  a `Chat` with a `Message`; assert the document text holds none of those
  values (digest, session token, PEM body, ciphertext, the message text),
  and that `site`'s key set **equals** `JSONExporter.siteSettingKeys`
  exactly. A second assertion compares that list with the literal list in
  the test, so adding a key means editing the test.
- `everyPostAndPage`: a draft, a scheduled, a published public, a
  members-only and a paid-only post, a draft and a published page → all
  present with `content_html` equal to the stored body, the right
  `status` and `visibility` spellings, `tag_ids`, `category_id`,
  `user_id` pointing into `authors`.
- `subscribers`: confirmed, unconfirmed and unsubscribed subscribers with
  labels and lists → all present with sorted `label_ids` and
  `mailing_list_ids`.
- `nullsAreWritten`: an absent optional is `null`, not a missing key.

**`MarkdownExporterTests`** (Mongo + temp storage): the archive is read
back with the test's own central-directory reader.
- `oneFilePerPostAndPage`: names are exactly `posts/<slug>.md` for every
  post (any status or visibility) and `pages/<slug>.md` for every page.
- `frontMatter`: a post titled `Notes: "draft"` + newline + `more`
  produces the pinned text; keys with nil or empty values are absent;
  where Ruby is available the document's front matter round-trips.
- `images`: a post with a featured image and an inline image → entries
  `images/<key>-<base>.<ext>` with the stored bytes, `featured_image:
  "../images/…"` in the front matter and `![…](../images/…)` in the body;
  a filename with spaces and capitals is slugified; the same image used
  twice is one entry.
- `missingImage`: store an image, reference it, `purge` it → the export
  still completes (run through `ExportJob`), the entry is absent, a
  warning naming the key is logged.
- `unzipAcceptsARealExport`: `unzip -t` on a seeded export where
  available.

**Existing tests that change, and why none is a regression:**
`SeedsTests` (two strings) and `bin/demo-m1` gain `exports 0` because a
model was registered; `AdminPostsTests`' route table gains the new
routes; `AdminLayoutTests` and `AdminPostsViewTests` sidebar pins gain
the Exports link; `AdminSettingsTests` gains the link. Each moves only by
the added line.

No cumulus test changes in this issue's PR (docs only). G1's tests are in
G1's PR.

## Non-Goals

- **Chats and messages in the export.** Prose exports neither
  (`json_exporter.rb:36-52` lists the keys; no `chat` or `message`
  appears in `app/services/exports/`). The `noSecrets` test pins that a
  message's text is absent.
- Also not in Prose's export, so not here: comments, loves, post views,
  post versions, newsletters and deliveries, segments, webhooks, API
  tokens, sessions, membership tiers and memberships, reading-list
  items, fediverse actors and likes.
- Importing an export; compression; scheduled exports; per-author
  exports (the issue's Out of scope).
- ZIPFoundation or any other package. A dependency needs an ADR.
- ZIP64, data descriptors, encryption, file permissions beyond `0644`.
- **A streamed or file-backed archive.** `storePrivate(movingFileAt:)` is
  `package` and ADR 0069 decided `Data`. If the in-memory archive proves
  too large, file a follow-up issue ("store a private file from a path")
  with a measured size; do not write to `storage/` paths from app code.
- A second `Broadcasts` route under `RequireAdmin`, or binding tokens to
  viewers (ADR 0071 decision 6 rejected it).
- A replay for a row whose job finished before the page connected (ADR
  0071: Prose has the same race; a reload shows the state).
- Recovering an export left `processing` by a crashed process (Prose has
  none).
- GFM tables, task lists, footnotes in the converter; converting
  `bodyHTML` of newsletters or comments.
- Changing `AdminBrowser.Answer`; the exports tests carry their own
  byte-returning helper.
- Touching `HTMLSanitizer` or the allowlist (an `extends 0031` matter).
- Editing an accepted ADR to rename `job.broadcast` in the issue's
  sketch; the ADR 0071 spelling is simply used.

## Risks

- **G1 blocks the port** and needs an owner-approved ADR. If the ADR
  picks a different shape (a path, a stream), step 7's read and the
  missing-image test change.
- **Memory.** A Markdown export holds every image and the archive at
  once: about twice the total image size. A site with 300 MB of images
  needs about 600 MB in the server process, since jobs run inside `App
  serve`. State the limit in the README; measure the seeded export's
  peak once and put the number in the PR.
- **Shared-file conflicts** with other M5 ports in flight: every ⚠ file.
  Rebase on prose-swift `origin/master` right before the gate; the
  seeded line and model list conflict textually on every model-adding
  port.
- **`#466` merged while this was planned**, so line numbers for pins in
  `AdminPostsTests`, `AdminLayoutTests` and `AdminPostsViewTests` are
  approximate; find them by content.
- **The stale line reference in the issue.** `SanitizerAllowlist.swift:31-36`
  is now `Sources/CumulusView/Sanitizer/SanitizerAllowlist.swift:47-52`
  (`keptElementNames`, 45 names), and ADR 0075 added the table elements
  and `action-text-attachment`. The converter is planned against the
  current file.
- **Converter fidelity.** Without ReverseMarkdown run locally the goldens
  are the port's own choices. Say which it was in the PR.
- **Blocking child processes in tests** (`unzip`, `ruby`): Swift Testing's
  cooperative pool can stall under many of them. Keep them to three tests
  and run each child off the pool as `FeaturedImageVariantTests` does.
- **Release-build crash class**: the `catch` rule in step 5. The
  container release build in step 11 is the check.
- **`JSONEncoder` key order** differs from Prose's; sorted keys keep the
  output stable across platforms. Float formatting of the font sizes
  (`1.13`) may print differently on Linux and macOS; the tests compare
  decoded numbers, not text.
- **Same-millisecond exports** have no defined retention order; only a
  double-click can produce it, and either order keeps 10.
- **A broadcast row's delete form** works only through Turbo. A
  `data-turbo="false"` on it, or on an ancestor, would answer 422.

## Complexity Assessment

**high** — agreed with `complexity:high`. The admin CRUD, the job and the
broadcast are routine by now, but the port also writes three pieces of
format code from nothing (a ZIP writer with CRC-32, an HTML-to-Markdown
converter over the sanitizer's element set, a YAML emitter), a
secrets-sensitive JSON document over eleven collections, moves about ten
shared pins, and cannot start until a framework gap (G1) has gone through
`/design-api` and its own PR.

## Amendment 2026-12-18: review fixes (owner-approved)

The review of nwwatson/prose-swift#77 (issuecomment-7853963981) had no
blocking findings. The owner chose to fix non-blocking findings 1–3
before merge. Findings 4 (the archive is built in memory) and 5 (the
converter is quadratic on a pathological paragraph) and the nits stay
as documented known limits.

1. **Percent-encode `href` and `src` in the converter**, as Nokogiri's
   serialization does for the gem: at least the space, and the other
   characters Nokogiri encodes, with already-encoded `%XX` left alone.
   Add a golden pair, generated from the gem with
   `script/rails-oracle/html_to_markdown.rb`, for a link and an image
   whose URL holds a space (and a non-ASCII character).
2. **No orphaned private export file:**
   - The job purges the file it stored when `complete` (or anything
     after `storePrivate`) throws.
   - A retry of an export that is already `completed` does no work and
     stores no second file (it may re-broadcast the row).
   - Prune and destroy purge the `file` of the document as deleted.
     Re-read it, or delete and purge in an order that cannot drop a
     file the job set in between. Each path gets a test that checks no
     file is left under `private/`.
3. **Test the cancellation path:** a builder that throws
   `CancellationError` leaves the export `processing` with no error
   stored, and the error propagates out of `perform`.
