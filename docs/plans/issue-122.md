# Issue #122: Port: SQLite→Mongo importer — Rails-side `prose:export` (rendered rich text, files) + Swift-side `import` into the ODM

## Understanding

Move Prose's public content out of the Rails app and into prose-swift's
MongoDB, in two halves:

1. **Rails half, `prose:export`** — runs inside the Rails app, because only
   Rails can resolve the `<action-text-attachment sgid="…">` tags (signed
   with `SECRET_KEY_BASE`; blobs, `XPost`, `YouTubeVideo` —
   `db/structure.sql:22, 116, 118`) and render them through the app's
   sanitizer allow-list (`config/initializers/action_text.rb`). It writes six
   JSONL files and a `files/` directory of original blobs.
2. **Swift half, `import`** — runs inside prose-swift's `App` binary and
   inserts the rows through the ODM (`insert(_:on:)`, #161), giving each
   SQLite id a new `ObjectID` and re-pointing references through an id map.

**Almost nothing lands in cumulus** (PRD §8 Q5, which the issue adopts: "an
app-repo script; it dies after the migration"). What changes where:

| Repo | What lands | Reviewed by |
|---|---|---|
| **cumulus** (this repo) | `docs/plans/issue-122.md`; tick ledger line 111 (`- [ ] #122`) in `docs/issues/m1/README.md`. **No framework source changes, no new public API, no gap issue expected** (see ADR Coverage). | cumulus PR |
| **prose-swift** (`/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`, git, `master`) | The Swift importer (`app/importer/`), a checked-in three-post sample export, Mongo integration tests, the README section, **and the Rails-side source** under `script/rails-export/` (see the next paragraph). | prose-swift PR |
| **prose-rails** (`…/prose-rails`) | Nothing permanent. The export files are copied into a **scratch copy** of it to run the Minitest and a seeded smoke export. | — |

**Interpretation I am planning against (flag for the reviewer): the Rails
code is tracked in prose-swift, not written into prose-rails.** The issue
says "a rake task added to that repo". But `prose-rails` is a **plain copy,
not a git repository** (`git rev-parse` fails there), and prose-swift's
CLAUDE.md calls it "a read-only reference copy". An untracked edit there
can't be reviewed and is lost the next time the copy is refreshed. So the
four Rails files live in `prose-swift/script/rails-export/`, laid out as
they'd sit in a Rails root. Installing them is one `cp -R … <rails-root>/`.
For tests they're installed into a scratch copy of prose-rails, and the
owner installs them into the **production** Prose app to produce the real
export. **That real-data export can't be produced or verified from this
machine.** There's no production database or `storage/` here
(`prose-rails/storage/` holds only `.keep`, and `db/` has no SQLite file).
It's #127's step. This issue proves the export on Rails fixtures plus a
seeded development database, and proves the import on a checked-in sample
plus that seeded export. If the owner wants the files committed somewhere
else, only the "where" changes; the plan doesn't.

**Spelling divergence from the issue: the command is `swift run App import
<dir>`, not `swift run prose import`.** The executable product is `App`, and
the models live in that executable target. SwiftPM doesn't let a second
executable import them, so the importer has to be an `App` subcommand,
registered as a Vapor/ConsoleKit `AsyncCommand` next to cumulus's `App db
prepare` (the precedent). It isn't swift-argument-parser, which is not a
dependency of prose-swift. In the deployed image it's `App import …`.

**What the Rails code actually does (read, not summarised) and what the export must do about it:**

- `ActionText::Content#to_s` renders attachments **inside** their
  `<action-text-attachment sgid=… url=… filename=…>` wrapper
  (`render_action_text_attachments` sets `node.inner_html`, and the wrapper
  survives the sanitizer because `action_text.rb` allows
  `ActionText::Attachment.tag_name` + `ATTRIBUTES`). So Rails *serves* the
  tag with its sgid today. Rendering is necessary but not sufficient: the
  export must **unwrap** every `action-text-attachment` node (replace it
  with its children) to meet "zero hits". This is verified in the installed
  gem: `actiontext-8.1.2/app/helpers/action_text/content_helper.rb`,
  `render_action_text_attachments` → `attachment.node.tap { |node|
  node.inner_html = … }`. That same file pins the sanitizer as
  `Rails::HTML4::Sanitizer.safe_list_sanitizer`, so any re-parse uses
  `Nokogiri::HTML.fragment` (HTML4), the same parser `TocExtractor` uses.
- Inline images render through `optimized_blob_image_tag`
  (`app/helpers/image_optimization_helper.rb:38`) as `<img src=…/rails/
  active_storage/representations/redirect/<signed_blob_id>/<variation>/…>`
  with a WebP `srcset`/`sizes` (variants). The export resolves each `src`
  back to its blob (`Rails.application.routes.recognize_path(URI(src).path)`
  → `signed_blob_id`/`signed_id` → `ActiveStorage::Blob.find_signed!`).
  Then it copies the **original** to `files/<blob.key><ext>`, sets `src` to
  that path, and **removes `srcset` and `sizes`**. That's PRD §6: originals
  only, variants are M5. A non-image representable blob (a PDF preview) has
  no original that can stand in an `<img>`, so raise naming the post. An
  `<img>` that isn't an Active Storage URL (a Trix `RemoteImage`) breaks the
  criterion "every `<img src>` points at `files/…`", so raise listing the
  slug and src. The owner decides; the export doesn't download things.
- TOC: `posts/show.html.erb:40–47` serves, when `show_toc &&
  toc.has_toc?` (≥3 headings), `sanitize(toc.content_with_anchors, tags:
  allowed_tags + %w[id], attributes: allowed_attributes + %w[id])`, and
  otherwise `@post.content` without anchors. The export reproduces exactly
  that branch for `content_html`, and always writes `toc` = every
  `TocExtractor#headings` entry as `{level, text, id}`. #124 applies the
  `showTOC && count >= 3` rule, as the #121 plan anticipated.
- `TocExtractor.new(@post.content)` reads the rendered HTML, which includes
  the `<div class="trix-content">` layout wrapper. `content_html` keeps that
  wrapper, because it's what Prose serves.
- Plain text: Rails' `seo_description` (`post.rb:31`, `page.rb:26`) uses
  `content.to_plain_text`. `Post::Searchable#update_body_plain` stores the
  same string in `body_plain`. Export `content_plain =
  record.content&.to_plain_text.to_s` for both posts and pages (pages have
  no `body_plain` column).
- `users` collapse: `posts.user_id`/`pages.user_id` → `users.identity_id`.
  The export resolves it Rails-side and emits `author_identity_id`. The
  identities exported are exactly `Identity.where(id:
  User.select(:identity_id))` (`identity/profileable.rb:14`), all with
  `is_author: true`. Commenter and subscriber identities are out of scope
  (comments/subscribers are later milestones). Exporting them would only
  copy PII the public pages never show.
- `bio_html` = `MarkdownRenderer.to_html(bio)` (`markdown_renderer.rb`,
  `unsafe: false`), and `null` when `bio` is blank.
- `SiteSetting.current` is `first_or_create!`, a write. The export uses
  `SiteSetting.first`, and if there's no row it emits one built (unsaved)
  the way `current` would build it: `site_name: "Prose"`,
  `site_description: "A thoughtfully crafted publication"`, timestamps at
  export time. More than one row → raise.
- Categories: `has_many :posts, dependent: :nullify` + FK
  (`structure.sql:221`), so a deleted category already shows up as
  `category_id: null`. The importer still maps an id that's absent from
  `categories.jsonl` to `nil` and counts it as a warning. `post_tags` has an
  FK with `dependent: :destroy`, so a dangling tag id is corruption: fail.
  The same goes for a dangling author.
- Enums export by Rails **name**: `status` `draft|scheduled|published`
  (posts) and `draft|published` (pages); `visibility`
  `public|members_only|paid_only` (`post/accessible.rb:5`); `theme_mode`
  `light|dark|visitor_choice`. The importer maps them explicitly to the
  Swift cases (`membersOnly`, `paidOnly`, `visitorChoice`) and fails on an
  unknown value, naming file, line, field and value.
- Times: `datetime(6)` is microseconds and BSON dates are milliseconds.
  Export every time as `t.utc.iso8601(3)`. Rails' views use `iso8601`, which
  is second-precision (`posts/_post.html.erb:12`), so an imported `Date`
  re-formatted at second precision equals Rails' `iso8601` string exactly.
  That's the criterion's check.
- Blobs are read with `blob.download`, which doesn't care about the
  service: production may be `local` or `amazon`
  (`config/environments/production.rb:25`).

**Blocker status (verified 2026-10-27 with `gh issue view`):** #121
CLOSED, #106 CLOSED, #161 (`insert(on:)`, `InsertFailed`) CLOSED. Nothing
blocks this issue. This worktree is 0/0 against `origin/master`
(`dcf773c`). prose-swift is on `master` at `596bb22` and already has the six
models, `app.cumulus.models`, and the `Tests/AppTests/Support/TestDatabase`
gate (#121).

## Milestone

**M1 — Public Prose, read-only.** PRD §5 names "a **SQLite→Mongo importer**
for existing Prose content (posts, categories, tags, identities, rendered
rich text carried over as stored HTML)", and M1's acceptance is "prose-swift
serves the **real** blog content". The Prose need: every public page
(#123–#126) and the M1 demo (#127, step 2 "prose import (22) into the
compose mongo") read data only this importer produces. `SiteSetting.single`
throws "run `prose import` (#122)" until it runs. Ledger:
`docs/issues/m1/README.md` line 111, `- [ ] #122 — port-sqlite-importer`.

## ADR Coverage

- **No new cumulus API.** Every framework call the importer makes already
  exists and is covered: `insert(_:on:)` / `InsertFailed` (ADR 0013 §11,
  shipped in #161); `count(on:)`, `where(.in(\.id, …))` (§3–4); `Index.name`
  and `app.cumulus.models` (§8); `SafeHTML(trusted:)` (§1); `ObjectID`
  (§12).
- **`--replace` drops through `db.mongo`, the escape hatch that ADR 0013 §12
  names for exactly this.** Its text is "`db.mongo: MongoDatabase` is the
  single documented escape hatch (the importer's `--replace` drops through
  it); using it requires `import MongoKitten` in the app." So prose-swift
  adds MongoKitten as a direct package dependency, with the same URL and
  `from: "7.2.0"` floor as cumulus's `Package.swift:31` so SwiftPM unifies
  the pin. `import MongoKitten` appears in **one** importer file only, as
  ADR 0015 asks ("apps keep that last set small"). This is the ADR-sanctioned
  path, not a workaround of a gap. A `Model.deleteAll`/`drop` API would be
  new app-facing API, which ADR 0013 §11 ("writes in M1 are insert only")
  did not grant. It would need `/design-api` and is a Non-Goal.
- **Indexes are created by `db prepare` itself, invoked in-process.** ADR
  0013 §8 says "Only `cumulus db prepare` creates indexes". The importer
  doesn't create indexes. It runs the `db` command group that
  `app.cumulus.database.connect()` registers (`DatabaseConfiguration.swift`,
  `asyncCommands.use(DatabaseCommandGroup(), as: "db")`) through Vapor's
  public `AnyAsyncCommand.run(using:)` with input `["App", "prepare"]`. That
  is the same code path as `App db prepare`. No `IndexPreparer` access (it's
  `package`) and no new API.
- App-side types (`ImportCommand`, `ProseImporter`, the row structs,
  `ImportError`) are prose-swift code, not framework API.
- **#139** (`Predicate`/`SortOrder` vs Foundation in Vapor-importing files)
  doesn't bite as long as no Vapor-importing file *spells* `Predicate<…>` or
  `SortOrder`. Leading-dot `.in(…)` resolves. Keep it that way.

Verdict: **no needs-adr stop.** Nothing app-developer-facing is introduced
without an accepted ADR.

## Files to Touch

### cumulus (this repo, this issue's PR)

- `docs/plans/issue-122.md` — this plan.
- `docs/issues/m1/README.md` — tick line 111 (`#122`). Tick only, in the PR
  that closes the issue, after the prose-swift PR merges.

### prose-swift (its own branch + PR)

- `Package.swift` — add `.package(url:
  "https://github.com/orlandos-nl/MongoKitten.git", from: "7.2.0")` and
  `.product(name: "MongoKitten", package: "MongoKitten")` to the `App`
  target only (ADR 0013 §12). Add `exclude: ["Fixtures"]` to `AppTests` so
  the sample export isn't an "unhandled file" warning (tests locate it via
  `#filePath`).
- `Package.resolved` — commit whatever SwiftPM rewrites. Pins should not
  move (MongoKitten is already pinned transitively), but `originHash` may
  change.
- `app/importer/ExportRows.swift` — new. `Decodable` structs mirroring the
  JSONL rows, keyed by Rails column names via `CodingKeys` (snake_case):
  `PostRow`, `PageRow`, `CategoryRow`, `TagRow`, `IdentityRow`,
  `SiteSettingRow`, `TOCRow`. Also `ExportReader.load(from:) throws ->
  Export`, which reads each file, splits it into lines, and decodes each
  line with an ISO-8601-with-milliseconds date strategy. Errors name
  `file:line`.
- `app/importer/ProseImporter.swift` — new. `struct ProseImporter
  { exportDirectory, publicDirectory, idMapURL, replace }` with `static let
  models` (the six, in insert order) and `func run(on app: Application,
  console: any Console) async throws -> ImportReport`. Also the pure
  mapping step `ImportPlan.make(from: Export, idMap:) throws -> ImportPlan`
  (enums by name, id re-pointing, `files/` → `/uploads/` rewriting, the
  file-existence check), the post-insert count and integrity checks,
  `ImportReport`, and `enum ImportError: Error, CustomStringConvertible`
  (`notEmpty(counts)`, `badRow(file:line:reason)`, `unknownEnum(…)`,
  `missingAuthor(…)`, `missingTag(…)`, `missingFile(…)`, `countMismatch(…)`,
  `danglingReferences(…)`, `siteSettingsCount(Int)`).
- `app/importer/ImportDatabase.swift` — new, **the only `import MongoKitten`
  in the app**. `static func drop(_ models: [any Model.Type], on db:
  Database) async throws` → `db.mongo[M.collection].drop()` per collection,
  with a `///` comment citing ADR 0013 §12 / ADR 0015. MongoDB ≥ 7 accepts
  dropping a missing collection; local is 8.0.26.
- `app/importer/ImportCommand.swift` — new. ConsoleKit `AsyncCommand`:
  `@Argument export`, `@Flag replace`, `@Option public` (defaults to
  `app.directory.workingDirectory + "public/"`), and `@Option id-map`
  (defaults to `<export>/id-map.json`). It prints the report. On any error
  it prints `error: …`, runs `try? await context.application.asyncShutdown()`
  and `exit(1)`, never rethrows: an error escaping `main` traps, the same
  reason `DatabasePrepareCommand` gives, and prose-swift's `Entrypoint` still
  rethrows.
- `app/config/configure.swift` — one line after the models registration:
  `app.asyncCommands.use(ImportCommand(), as: "import")`.
- `.gitignore` — add `public/uploads/` (imported content isn't source; the
  deploy story for it is #127's).
- `README.md` — new section "Importing Prose content (one-shot, cumulus
  #122)". It covers: installing the Rails files, the export command (with
  zsh quoting), the import sequence #127 runs, `--replace`, the id map, the
  JSONL format table (the cross-repo contract), and the statement that the
  importer dies after the migration.
- `script/rails-export/lib/prose_export.rb` — new (Ruby). `class
  ProseExport` (autoloaded: `config.autoload_lib(ignore: %w[assets tasks])`,
  `config/application.rb:17`), `#initialize(dir)` and `#run → {name =>
  count}`. Holds all the rendering and post-processing described in
  Understanding.
- `script/rails-export/lib/tasks/prose_export.rake` — new. `namespace :prose
  { task :export, [:dir] => :environment }` (the existing `lib/tasks/
  prose.rake` uses the same namespace). Aborts with usage when `dir` is
  missing, and aborts if `dir` exists and isn't empty. Prints
  `"<name>.jsonl <count>"` per file.
- `script/rails-export/test/lib/prose_export_test.rb` — new Minitest
  (`ActiveSupport::TestCase`, fixtures `:all`).
- `script/rails-export/test/fixtures/files/prose_export_pixel.png` — new
  1×1 PNG (prose-rails' `test/fixtures/files/` is empty).
- `Tests/AppTests/Fixtures/prose-export/` — new hand-written sample export:
  six `.jsonl` files and `files/` with four tiny PNGs. Contents are under
  Test Strategy.
- `Tests/AppTests/Support/ImportTestDatabase.swift` — new. Derives
  `mongodb://…/prose_swift_import_test` from `CUMULUS_TEST_MONGO_URL` (or
  the default) with `URLComponents` by replacing the path. Builds a
  `.testing` app connected with `connect(to:)` and `app.cumulus.models =
  ProseImporter.models`. Also holds a temp-directory helper.
- `Tests/AppTests/ImportPlanTests.swift` — new, database-free.
- `Tests/AppTests/ImportIntegrationTests.swift` — new, Mongo-gated,
  `.serialized`.

Nothing under `cumulus/Sources`, no goldens, no `AppTemplate` change.

## Order of Operations

`FSV=/Users/nicholaswatson/Projects/full-stack-vapor`. Each step ends
verifiable.

1. **Preflight.** In this worktree, `git fetch origin` and `git rev-list
   --left-right --count HEAD...origin/master` → `0 0` (rebase if not). In
   `$FSV/cumulus` (the main checkout, which is prose-swift's `../cumulus`),
   confirm it's on `master` = `origin/master` and has
   `Sources/CumulusData/Model+Insert.swift`. In `$FSV/prose-swift`:
   `git status --porcelain` is empty and you're on `master`; branch
   `port/importer`. Check `mongosh --quiet --eval 'db.version()'` (≥ 7) and
   `bundle check` in `$FSV/prose-rails`.

2. **Write the format contract first.** Add the README's JSONL table to
   prose-swift. Both halves are written against it. Row keys, all
   snake_case, `null` for absent:
   - `categories`: `id, name, slug, description, position, created_at, updated_at`
   - `tags`: `id, name, slug, created_at, updated_at`
   - `identities`: `id, name, handle, bio_html, website_url, twitter_handle, github_handle, avatar, is_author, created_at, updated_at`
   - `pages`: `id, title, slug, status, meta_description, show_in_navigation, position, published_at, content_html, content_plain, author_identity_id, created_at, updated_at`
   - `posts`: `id, title, subtitle, slug, status, visibility, published_at, featured, reading_time_minutes, loves_count, meta_description, show_toc, content_html, content_plain, toc ([{level, text, id}]), featured_image, category_id, tag_ids, author_identity_id, created_at, updated_at`
   - `site_settings`: `id, site_name, site_description, theme_mode, heading_font, subtitle_font, body_font, heading_font_size, subtitle_font_size, body_font_size, background_color, dark_theme, dark_bg_color, dark_text_color, dark_accent_color, block_crawlers, default_og_image, created_at, updated_at`

   File fields (`avatar`, `featured_image`, `default_og_image`, every body
   `<img src>`) are `files/<blob key><.ext>`. Times are
   `YYYY-MM-DDTHH:MM:SS.sssZ`. Rows are ordered by `id`.

3. **Rails half, red first.** Make a scratch copy: `S=$(mktemp -d)/prose-rails;
   rsync -a --exclude tmp/ --exclude log/ --exclude storage/
   $FSV/prose-rails/ $S/ && mkdir -p $S/tmp $S/log $S/storage`. Write the
   Minitest and the pixel fixture under `script/rails-export/`, then
   `cp -R $FSV/prose-swift/script/rails-export/. $S/`. Run `(cd $S &&
   bin/rails db:test:prepare && bin/rails test test/lib/prose_export_test.rb)`
   and confirm it fails on the missing `ProseExport`.

4. **Rails half, green.** Write `prose_export.rb` and `prose_export.rake`.
   Re-copy, re-run until green, then run `bin/rubocop lib/prose_export.rb
   lib/tasks/prose_export.rake test/lib/prose_export_test.rb` in `$S`
   (rubocop-rails-omakase) until clean. Order inside `ProseExport#run`:
   1. Refuse a non-empty directory.
   2. Export categories → tags → identities (authors only) → site_settings
      → pages → posts, each `order(:id)`, with `includes` for rich text,
      tags, `user`, and attachment blobs.
   3. Per body: `html = record.content.to_s`. Posts take the TOC branch.
      If the html contains `action-text-attachment`, `<img`, or
      `/rails/active_storage/`, re-parse and post-process: unwrap the
      attachment nodes, resolve each img to its blob, copy the original,
      rewrite `src`, and strip `srcset`/`sizes`. Otherwise emit Rails'
      string **verbatim**, so the no-attachment path never reformats.
   4. Verify, and raise on failure: no `action-text-attachment`, no
      `/rails/active_storage/`, every `img[src]` starts with `files/` and
      the file exists.
   5. Write each blob once (dedupe by key).

5. **Smoke the export on seeded data.** Run `(cd $S && bin/rails db:prepare
   db:seed && bin/rails 'prose:export['$S/../export']')`, then `grep -c
   action-text-attachment` across the files (expect 0) and `wc -l *.jsonl`.
   Keep this export for step 9.

6. **Swift half, pure mapping first.** Write `ExportRows.swift`, the
   `ImportPlan` part of `ProseImporter.swift`, the sample export, and
   `ImportPlanTests`. Then run `swift build --build-tests` and `swift test
   --filter ImportPlanTests` in prose-swift (no Mongo needed).

7. **Swift half, database steps.** Add the MongoKitten dependency,
   `ImportDatabase.swift`, `ProseImporter.run`, `ImportCommand.swift`, the
   `configure` line, `ImportTestDatabase.swift`, and
   `ImportIntegrationTests`. `run` has a fixed order, and **no write happens
   before step iii**:
   1. Load and plan. Every validation error throws here.
   2. Count the six collections. If any is non-empty and `replace` is off,
      throw `notEmpty` listing the counts.
   3. If `replace` is on, call `ImportDatabase.drop(models)` and remove
      `<public>/uploads/`.
   4. Run `db prepare` in-process: `var ctx = CommandContext(console:
      console, input: CommandInput(arguments: ["App", "prepare"]));
      ctx.application = app; try await app.asyncCommands.commands["db"]!
      .run(using: &ctx)`. If `"db"` is absent (not connected), throw.
   5. Copy `files/` entries the plan references into `<public>/uploads/`.
   6. Insert identities → categories → tags → site_settings → pages →
      posts with `M.insert(_:on:)`. Let an `InsertFailed` propagate
      unchanged: its description carries the server's `E11000 … dup key: {
      slug: "…" }`.
   7. `count(on:)` each collection must equal its line count, else throw
      `countMismatch`.
   8. Integrity: distinct `categoryID`s, `tagIDs` and `authorID`s (posts and
      pages) each counted with `.where(.in(\.id, ids)).count(on:)` against
      their collection. The dangling total must be 0, else throw.
   9. Write the id map JSON (`{"posts": {"12": "<hex>"}, …}`) and return
      the report.

   The command prints one line per collection:
   `posts          3  (posts.jsonl: 3 lines)`, then `dangling references:
   0`, `categories set to nil: N`, and `id map: <path>`. Run `bin/check`
   with Mongo up.

8. **The 200 proof.** In `ImportIntegrationTests`, import into a temp
   `public/`, then boot through the real `configure` with `app.directory =
   DirectoryConfiguration(workingDirectory: tmpRoot)` set before `configure`
   runs, and GET each imported path. Vapor's `DirectoryConfiguration`
   should append the trailing `/` that `configure`'s `workingDirectory +
   "public/"` relies on; check this in the test.

9. **End-to-end smoke on the seeded export** (manual; paste the transcript
   into the prose-swift PR body). Use `export MONGO_URL=mongodb://
   localhost:27017/prose_import_smoke` and run `swift run App import
   $S/../export --public $(mktemp -d)/public`, which should print counts
   equal to the `wc -l` from step 5 and `dangling references: 0`. Run it
   again: it refuses and exits 1. Run it with `--replace`: same counts.
   Then `mongosh prose_import_smoke --quiet --eval
   'db.dropDatabase()'`.

10. **README.** Write the one-shot section, including the exact sequence
    #127 runs: install the files into the Rails app; `RAILS_ENV=production
    bin/rails 'prose:export[/path/export]'` where production's database,
    storage and `SECRET_KEY_BASE` live; copy the directory to the Swift
    host; `App import /path/export` (it runs `db prepare` itself);
    `--replace` to redo. Run `bin/check`, commit, open the prose-swift PR
    (`master`) with steps 4/5/9's output, and merge.

11. **cumulus PR.** On this issue's branch: commit this plan and tick ledger
    line 111. The PR body links the prose-swift PR, states that the
    Rails-side files live in `prose-swift/script/rails-export/` and why, and
    that the real-data export is #127's. Run `bin/check` here (docs-only, so
    expect it green) and state the result.

## Test Strategy

**Rails (Minitest, `script/rails-export/test/lib/prose_export_test.rb`,
run in the scratch copy).** `setup` attaches rich text to the
`published_post`/`published_page` fixtures. `published_post` has
`show_toc: true`, and its content holds:

- three `<h2>`s;
- a blob attachment (`ActiveStorage::Blob.create_and_upload!(io:
  file_fixture("prose_export_pixel.png").open, filename: "pixel.png")`,
  `<action-text-attachment sgid="#{blob.attachable_sgid}">`);
- an `XPost.create!(url:, embed_html: "<blockquote class=\"twitter-tweet\">
  <p>hi</p></blockquote>")` attachment (created directly, so there's no
  oEmbed HTTP call);
- a `YouTubeVideo.create!(url:, video_id: "abc123")` attachment;
- a literal `<script>alert(1)</script>`.

A featured image and an author avatar get attached too. Each test exports
into `Dir.mktmpdir`. Cases:

- `writes six jsonl files and files/` — each line count equals the
  matching relation count (`Post.count`, `Identity.where(id:
  User.select(:identity_id)).count`, …; `site_settings` = 1).
- `expands every attachment` — no file contains `action-text-attachment`
  or `/rails/active_storage/`.
- `rewrites every body image to an existing original` — every `img[src]`
  in every `content_html` starts with `files/`, the file exists and its
  bytes equal the blob's; there's no `srcset`.
- `sanitizes with the app allow-list` — `<blockquote` and `<iframe
  src="https://www.youtube.com/embed/abc123"` survive, and `<script` does
  not.
- `applies TOC anchors only when show_toc and three headings` — the `toc`
  entries match `TocExtractor` ids, `content_html` has `id="…"` on the
  h2s, and a post with `show_toc: false` keeps headings without ids while
  still exporting `toc`.
- `leaves bodies without attachments byte-identical to what Rails serves`
  — `content_html == page.content.to_s`.
- `maps users to identities and enums by name` —
  `author_identity_id == post.user.identity_id`; `"published"`,
  `"members_only"` (set on one post), and `"visitor_choice"`.
- `writes times as UTC milliseconds` — `Time.iso8601(row["published_at"])
  .iso8601 == post.published_at.utc.iso8601`.
- `renders bios with MarkdownRenderer`.
- `exports a post without a category with category_id null` — the
  `draft_post` fixture.
- `does not write site_settings when none exists` — `SiteSetting.delete_all`;
  export; `SiteSetting.count == 0` and one row with `site_name "Prose"`.
- `refuses a non-empty directory`.
- `rake task wires to ProseExport` — `Rails.application.load_tasks;
  Rake::Task["prose:export"].invoke(dir)` produces the files.

**Swift, database-free (`@Suite("Import plan") struct ImportPlanTests`)**
over the sample export:

- `decodesEverySampleRow` — the counts are 3/2/2/2/1/1.
- `mapsEnumsByRailsName` — `members_only` → `.membersOnly`,
  `visitor_choice` → `.visitorChoice`; an unknown value throws
  `ImportError.unknownEnum` naming `posts.jsonl:2`.
- `rewritesFilePaths` — `featuredImagePath == "/uploads/<key>.png"`, body
  `src="/uploads/…"`, and no `files/` left in any `bodyHTML`.
- `missingFileThrowsBeforeAnyWrite`.
- `repointsReferencesThroughOneIDMap` — `post.authorID == identity id`,
  and `tagIDs` resolve.
- `unknownCategoryBecomesNilAndIsCounted`.
- `unknownAuthorThrows`.
- `datesEqualRailsISO8601` — the parsed `publishedAt`, formatted at
  second precision in UTC, equals the second-precision string of the
  sample's value, and the millisecond component survives.

**Swift, Mongo-gated (`@Suite("Import against MongoDB", .serialized,
.enabled(…TestDatabase.isReachable()))`).** The suite is the sole writer of
`prose_swift_import_test`, a separate database from `ScopeTests`'
`prose_swift_test`, so the "empty database" precondition isn't polluted by
seeded scope data. Each test starts with `ImportDatabase.drop` and a fresh
temp `public/`.

- `importsIntoAnEmptyDatabaseRefusesTwiceAndReplaces` (criterion 3):
  1. Import; the report counts equal the line counts, and so does each
     `count(on:)`.
  2. Import again without `replace`; `#expect(throws: ImportError.self)`
     and counts unchanged.
  3. Import with `replace`; the counts match again and the ObjectIDs
     differ from the first run's id map.
- `createsUniqueIndexesBeforeInsert` (criterion 4): copy the sample to a
  temp dir and append a fourth post line reusing post 1's slug.
  `#expect(throws: InsertFailed<Post>.self)` and the error's description
  contains that slug.
- `everyReferenceResolves` (criterion 5): the report says 0 dangling, the
  test re-checks with its own `.in` queries, and the post whose category
  was absent has `categoryID == nil`.
- `roundTripsEnumsAndTimestamps` (criterion 6): `Post.find(\.slug, …)` has
  the right `status`/`visibility`, and `createdAt`/`updatedAt`/`publishedAt`
  equal the sample's instants.
- `importedFilesServeThroughFileMiddleware` (criterion 7): GET each of
  `featuredImagePath`, `avatarPath`, `defaultOGImagePath` and one body
  image → `200` with bytes equal to the source PNG; also
  `app.cumulus.models.map { $0.collection }` from `configure` equals
  `ProseImporter.models.map { $0.collection }`.

**Sample export** (`Tests/AppTests/Fixtures/prose-export/`):

- **Posts:**
  - post 1: published, category 1, tags 1 and 2, a featured image, an
    inline image, three TOC entries.
  - post 2: scheduled, `members_only`, `category_id: null`.
  - post 3: draft, `category_id: 99` (absent).
- **Categories:** two. **Tags:** two.
- **Identities:** two authors, one with an avatar and `bio_html`.
- **Pages:** one, published.
- **Site settings:** one row with `visitor_choice` and `default_og_image`.
- **Files:** four ~70-byte PNGs.

**Existing tests and goldens:** unchanged in both repos. `AppTests` and
`ScopeTests` keep passing. The `configure` change adds a command and no
middleware or route, so the template tests are unaffected. No cumulus
test, golden or generator test changes; cumulus's `bin/check` must stay
green on a docs-only diff.

**Loops:** `swift test --filter ImportIntegrationTests` five times in a row
(the suite is serialized, and the cross-suite parallelism with
`ScopeTests` is safe because the databases differ).

## Non-Goals

- **No cumulus framework change.** No `Model.drop`/`deleteAll`, no public
  index-prepare API, no `cumulus import` (PRD §8 Q5, rejected by the
  issue). If the port does hit a real gap, stop, file it `kind:gap` in
  cumulus, add a ledger box, and fix it first. Don't patch around it in
  prose-swift.
- **No pre-insert duplicate-slug check in Swift.** The unique index *is*
  the check (criterion 4). A Swift-side dedupe would hide whether the index
  exists.
- **No image variants, resizing, WebP or `srcset` regeneration** (PRD §6;
  M5). Originals only.
- **No downloading of remote images or oEmbed re-fetches.** The export
  raises on non-Active-Storage `<img>` and lets the owner decide.
- **Out-of-scope tables stay out:** comments, loves (the `loves_count`
  column is carried verbatim; `Love` rows aren't), subscribers,
  newsletters, memberships, users/sessions/passkeys, post versions, post
  views, chats, API tokens, `identities.settings`, and every AI, email,
  Stripe and `locale` column of `site_settings`.
- **No incremental or two-way sync, no resumable import.** A failed import
  is rerun with `--replace`.
- **Don't write into `$FSV/prose-rails`** (the reference copy). Use a
  scratch copy.
- **Don't catch prose-swift up with other template drift** (routes DSL,
  assets, `Entrypoint` exit-not-rethrow, Dockerfile/compose). #123 and #127
  own those. The import command handles its own exit status instead.
- **No Docker or compose wiring for `public/uploads`** (volume vs. `COPY`).
  That's #127's deploy decision; the README names the question.
- **Don't recompute `reading_time_minutes`, `body_plain` or slugs**
  Swift-side. They're imported values until M2.
- **Don't make `CumulusTesting` a product** to share the gate. The
  existing app-side `TestDatabase` stays the pattern (#121's Non-Goal).

## Risks

- **The real export is untestable here.** There's no production SQLite,
  `storage/` or `SECRET_KEY_BASE` on this machine. Real content may contain
  shapes the fixtures and seeds don't: remote images, PDF attachments,
  galleries, missing attachables (`ActionText::Attachables::
  MissingAttachable` renders a placeholder; the export should raise on it,
  naming the slug). All of these are designed to fail loudly, not
  silently, but #127 may hit them first.
- **Render context in a rake task.** Action Text renders through
  `ApplicationController.renderer` outside a request. Image URLs may come
  out path-only or as `http://example.org/…`, which is why the resolver
  takes `URI(src).path`. Building a variant URL shouldn't need libvips, but
  if rendering raises on variant creation, `brew install vips` is present
  here (`/opt/homebrew/bin/vips`), and the production host already has it.
- **Parser reformatting.** Re-serialising through Nokogiri (HTML4, matching
  the sanitizer) can change markup (attribute quoting, `<br>`, iframe
  whitespace). That's mitigated
  by touching only bodies that need post-processing, and pinned by the
  "byte-identical" test.
- **`recognize_path` on Active Storage routes.** They're drawn into the app
  routes, so this should work, but the parameter name differs per route
  (`signed_blob_id` vs `signed_id`). Handle both, and let the test prove
  it.
- **In-process `db prepare` exits the process on a conflict**
  (`DatabasePrepareCommand` calls `exit(1)`). In the importer that's the
  desired loud failure. In a test it would kill the runner. The tests use a
  fresh, dropped database, so no conflict can arise. The fallback, if that
  invocation proves brittle, is: document `App db prepare` as a separate
  first step, and have the importer verify the declared index names with
  `listIndexes()` in `ImportDatabase.swift`, still the one escape-hatch
  file.
- **Partial import on failure.** Inserts are ordered and committed per
  collection, so a duplicate slug in `posts` leaves the earlier collections
  populated. The error text and README say "fix the export, rerun with
  `--replace`".
- **ISO-8601 with fractional seconds on Linux.** Use
  `Date.ISO8601FormatStyle(includingFractionalSeconds: true)`
  (swift-foundation), not `JSONDecoder.DateDecodingStrategy.iso8601`, which
  rejects fractions. The importer has to run in the Linux image (#127), so
  probe one decode in a `swift:6.2-noble` container before the PR.
- **`Package.resolved` churn** from adding MongoKitten directly. The pin
  must not move. If it does, the version floor differs from cumulus's: fix
  the floor, don't update the pin.
- **Cross-repo contract drift.** The README table is the contract. The
  Rails test pins the key set per file (`row.keys.sort ==` the README
  list), and step 9's end-to-end smoke proves the Swift decoder accepts
  what Rails actually wrote.

## Complexity Assessment

**high**, and I agree with the `complexity:high` label. The code is
moderate in size (≈4 Swift files and 2 Ruby files), but the work spans two
languages and three trees, one of them without version control. The Rails
half depends on subtle Action Text behaviour that this plan had to read out
of the source: the wrapper surviving the sanitizer, variant URLs that have
to be reversed to blobs, and the TOC branch. The Swift half combines the
ADR's driver escape hatch, in-process `db prepare`, file copying, and
database-isolated integration tests. And the decisive proof, the real
export, can only happen in #127. The cumulus part of it is trivial (plan +
tick).

## Amendment 1 — review fixes (2026-10-27)

From the review of PR 164 / prose-swift PR 2 (non-blocking findings 1 and 3;
finding 2, merge order, is a process note and needs no code):

1. `prose-swift/app/models/SiteSetting.swift` (~line 40): the thrown message
   says ``run `prose import` ``; change it to ``run `App import` `` (the
   shipped command). Update any test or README text that pins the old string.
2. `prose-swift/app/importer/ProseImporter.swift` `ImportReport.lines`: counts
   are padded to a fixed width 3, so collections with ≥1000 documents
   misalign. Compute the width from the largest count (and the label column
   likewise if it is fixed). Add a database-free test in `ImportPlanTests`
   pinning alignment for a count ≥1000.

Files touched: only prose-swift (`SiteSetting.swift`, `ProseImporter.swift`,
`ImportPlanTests.swift`, and README if it quotes the old message). Land as one
new commit on `port/importer`. Nothing else changes; no cumulus source.
