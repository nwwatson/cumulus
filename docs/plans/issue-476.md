# Issue #476: Port: retire the Prose importer and the Rails export script — there is no production data to move

Planned 2026-12-16 against prose-swift `origin/master` `deb6eb8`
(worktree `~/Projects/full-stack-vapor/prose-swift-476`, branch
`issue-476-retire-importer`) and cumulus `origin/master` `e898a5e`.
All prose-swift line numbers below are from `deb6eb8`; re-grep after
the step 0 rebase, because six other sessions are editing the same repo.

## Understanding

Delete the one-shot Prose importer from prose-swift (the Swift half, the
Rails export half, their tests and fixtures, the `App import` command and
every sentence that points at them), then remove the "import the real
Prose content" promise from the cumulus docs. Prose never ran in
production (owner, 2026-12-15), so nothing is imported, ever.

Delivery is **two PRs**: (1) prose-swift, the deletions; (2) cumulus, the
doc lines and the ledger tick, linking PR 1.

**The issue under-describes one thing, and the plan covers it.** The issue
says the tests are "the existing prose-swift suite, minus the deleted
import tests". That is not enough: the rest of the suite is built on four
importer symbols, so deleting `app/importer/` alone breaks the test build
in 19 files.

| Importer symbol | Used outside the importer by | Sites |
|---|---|---|
| `ProseImporter.models` (the six content models) | test support and suites, as the "collections to drop" list | 7 |
| `ProseImporter.counts(on:)` | the "no action writes" tests | 11 |
| `ImportDatabase.drop(_:on:)` (the app's only driver call) | `SiteTestDatabase.withApp`, which every per-suite test database goes through | 1 |
| `ImportError.notConnected` | the "run `db prepare` in process" block, as a throwaway error | 10 |
| `ProseImporter(...).run`, `SampleExport`, `TempDirectory` | `FeedsControllerTests.sampleExportBodiesArePinned` | 1 test |

So the work is: delete the importer, and give the test target its own
copies of those four helpers (in `Tests/AppTests/Support/SiteTestDatabase.swift`).
The feed/sitemap byte-for-byte test is rebuilt on `Fixtures` rather than
deleted, because it is the only whole-document pin of `/feed` and
`/sitemap.xml` and is not an import test.

**`MongoKitten` can be dropped from `Package.swift`. Probed, not
assumed.** In a scratch copy of both repos (`git archive` of the two
SHAs above, Swift 6.4.4, macOS) I applied exactly the change this plan
describes, with the drop helper moved to the test target as

```swift
try await db.mongo[model.collection].drop()
```

in a file that imports only `CumulusData`, and with both `MongoKitten`
lines removed from `Package.swift`. `swift build --build-tests` printed
`Build complete!`. `db.mongo` is CumulusData's documented escape hatch
(ADR 0013 §12); member access on its result needs no `import MongoKitten`
and no declared dependency. `Package.resolved` did not change
(MongoKitten stays in it as cumulus's transitive dependency). **Not
probed on Linux (6.2.4)** — see Risks for the fallback.

**#388 is OPEN** (checked 2026-12-16, no comments). Its body justifies
option 1 with "keeps the 'reads never write' and import rules" and
describes the M1 choice as "an import refuses a database that already has
a settings document". That rule disappears with this issue, so the
acceptance criterion's note on #388 is owed (text in Order of Operations
step 9). This plan does not change `SiteSetting`'s behaviour; #388 does.

Corrections to the issue body's line numbers (all verified by grep):
- the registration is `app/config/configure.swift:30`, not `:29`;
- `Package.swift` has three importer lines, not two: the comment `:10–11`,
  the package `:12`, the product `:32`, plus a fourth mention at `:48`
  (the test target's `exclude` comment);
- the README import section runs `:330–451` (end of file), not `:330–430`;
- comments citing the importer exist in nine more places than the issue
  lists (table in Files to Touch).

## Milestone

M5, track F (production cutover), ledger wave "any time"
(`docs/issues/m5/README.md:433`). The Prose need: M5's acceptance line is
"Rails Prose can be turned off", and the owner settled on 2026-12-15 that
there is no data to move. The importer is also broken against Prose's
current schema (`prose_export.rb:126–127` reads `pages.show_in_navigation`
and `position`, which Prose migration `20260918120000` removed), so every
later port issue would otherwise carry a dead, uncompilable-in-spirit
code path and a direct driver dependency.

## ADR Coverage

No new API surface. This is a deletion. Nothing in cumulus `Sources/`
changes. Accepted ADRs that mention the importer (0013, 0025, 0026, 0031,
0069) are records and are **not** edited (`docs/adr/README.md`).

The test helper keeps using `db.mongo`, the escape hatch ADR 0013 §12
already documents; ADR 0015 asks apps to keep such sites few, and this
leaves exactly one, in test support only.

## Files to Touch

### PR 1 — prose-swift (`~/Projects/full-stack-vapor/prose-swift-476`)

Deleted outright (20 tracked files):
- `app/importer/ProseImporter.swift`, `ExportRows.swift`, `ImportCommand.swift`, `ImportDatabase.swift` — the Swift half.
- `script/rails-export/lib/prose_export.rb`, `lib/tasks/prose_export.rake`, `test/lib/prose_export_test.rb`, `test/fixtures/files/prose_export_pixel.png` — the Rails half. `script/rails-oracle/` stays (it is `PostDerivationsTests`' oracle and mentions neither).
- `Tests/AppTests/ImportPlanTests.swift`, `Tests/AppTests/ImportIntegrationTests.swift` — the import suites.
- `Tests/AppTests/Support/ImportTestDatabase.swift` — `ImportTestDatabase`, `SampleExport`, `TempDirectory`; nothing else needs them once the feeds test is rebuilt.
- `Tests/AppTests/Fixtures/prose-export/` — six `.jsonl` files and four PNGs under `files/`. `Fixtures/editor-features/` and `Fixtures/post-derivations/` stay.

App code and manifest:
- `app/config/configure.swift` — delete line 30, `app.asyncCommands.use(ImportCommand(), as: "import")`. Nothing else. **Collision: high** (see Risks).
- `Package.swift` — delete lines 10–12 (comment + `.package(url: …MongoKitten…)`) and line 32 (`.product(name: "MongoKitten", …)`); reword line 48's comment from "The importer's sample export; tests find it through #filePath." to say the directory holds test data read through `#filePath` (keep `exclude: ["Fixtures"]`, the directory still exists).
- `app/models/SiteSetting.swift` — four edits, comments and one string; no behaviour change. **Collision: high with #388.**
  - `:21` `exported as a path (#122)` → stored as an `/uploads/…` path; only the seeds set it (`app/seeds/DevData.swift:91`), no admin form writes it yet.
  - `:28–30` `M1 never writes on a read; the importer seeds the one document` → the public pages never write on a read; the document comes from `App db seed` or from `current(on:)` on the first admin page after setup.
  - `:39–41` drop the parenthesis `(`App import` refuses a database with a settings document)`; the sentence "an anonymous request on an empty database never writes" stays true and stays.
  - `:66` error text → ``"site_settings is empty: run `App db seed` (development data), or create the first admin at /admin/setup/new (the first admin page after setup creates it)"``. No test pins the text (`ScopeTests.swift:107` checks the type only).
- `app/models/Identity.swift` — `:8–9` `(set by the importer, #122)` → set by `Identity(staffNamed:)` when setup or an admin creates a user (`Identity.swift:44–52`), `false` for a subscriber's identity (`Subscriber.swift:138`), and by the seeds. `:15–19` the `bioHTML` comment: remove "rendered at export (#122)" and the pointer to the deleted `ProseImporter.swift:293`; say it is trusted HTML that only the seeds write today (`DevData.swift:134`, `SafeHTML(trusted:)`), printed raw by `authors/show.html`, and that whichever issue adds a profile form must sanitize on save. `:24` `exported as an `/uploads/…` path (#122)` → an `/uploads/…` path, set by the seeds only.
- `app/models/Page.swift` — `:18` `(exported, #122)` → written with the page; only the seeds build pages today (`DevData.swift:163`). **Collision: #445** (pages admin will compute it on save and will rewrite this line; whoever lands second takes the other's wording).
- `app/models/Post+View.swift` — `:20–22` "The importer (#122) exports the headings and puts their `id` anchors into `bodyHTML` under exactly this condition" → `Post+Write.swift` (`:142` region) computes `tableOfContents` and the anchors on every create and save; seeded posts carry hand-written ones (`DevPosts.swift:157–158`).
- `app/models/Post.swift` — `:10–11` "Imported and seeded posts keep the values…" → "Seeded posts keep…".
- `app/filters/LoadAdminSite.swift` — `:12–14` "leaves the database as `App import` needs it" → "writes nothing".
- `app/filters/LoadAdminLayout.swift` — `:19–20` drop "or `App import --replace` after setup"; keep the `Admin.SetupController` half.
- `app/seeds/DevPosts.swift` — `:158` "as the importer writes it" → "as `Post+Write.swift` writes it". Comment only; no seed data changes.
- `app/helpers/PlainText.swift` — `:7–8` "so saved posts read like imported ones" → "…read like Rails'".
- `app/helpers/TocExtractor.swift` — `:7–8` drop "(the M1 importer stored the export's)".
- `app/helpers/FeedItem.swift` `:20–21` and `app/helpers/PostPageCard.swift` `:33–34` — "breaks the importer's contract (#122)" → "has a dangling `authorID` (nothing enforces the reference)".
- `README.md` — replace the paragraph at `:117–123` ("To bring Prose's content over, import first, then set up…") with two sentences: setup writes the user and its identity, and the first admin page after it writes the settings document; an anonymous visit to `/admin` before setup writes nothing. Delete `:330–451` ("Importing Prose content" through the end of the export-format notes; it is the last section, so the file then ends after "Test"). The "Seeds" section (`:193–226`) is untouched. **Collision: high.**

Tests (rewired, not deleted):
- `Tests/AppTests/Support/SiteTestDatabase.swift` — add four members to `SiteTestDatabase`: `static let contentModels: [any Model.Type]` (`Identity, App.Category, Tag, SiteSetting, Page, Post`, the old `ProseImporter.models` order), `static func counts(on:) -> [String: Int]` over `contentModels`, `static func drop(_:on:)` (the three-line `db.mongo[model.collection].drop()` loop, with a comment naming ADR 0013 §12 and that it is the repo's only driver call), and `struct NoDBCommand: Error {}`. Line 52 calls the local `drop`. Reword the header comment `:8–12` (no "importer's one driver-level operation").
- `Tests/AppTests/Support/PostsTestDatabase.swift` — `:28` `ProseImporter.models` → `SiteTestDatabase.contentModels`; `:32` `ImportError.notConnected` → `SiteTestDatabase.NoDBCommand()`; comments `:14` ("six imported") and `:30–31` ("as the importer runs it (ProseImporter.swift, step iv)") reworded.
- `Tests/AppTests/Support/SubscribersTestDatabase.swift` `:25`, `:28`; `LovesTestDatabase.swift` `:18`, `:23`; `CommentsTestDatabase.swift` `:23`, `:28` — same two renames. (`CommentsTestDatabase`: **collision with #475**.)
- `Tests/AppTests/Support/PostVersionsTestDatabase.swift` `:31`, `AdminAudienceTestDatabase.swift` `:27`, `AdminPostsTestDatabase.swift` `:34` — `ImportError.notConnected` rename only. (`AdminPostsTestDatabase`: possible collision with #483.)
- `Tests/AppTests/NewslettersTests.swift` `:837` — `ImportError.notConnected` rename.
- `Tests/AppTests/SeedsTests.swift` `:90`, `:440` — `ProseImporter.models` rename.
- `Tests/AppTests/PostsControllerTests.swift` `:631`, `:639`; `AuthorsControllerTests.swift` `:233`, `:239`; `PagesControllerTests.swift` `:197`, `:203`; `TaxonomyControllerTests.swift` `:170`, `:176`; `FeedsControllerTests.swift` `:336`, `:341` — `ProseImporter.counts` → `SiteTestDatabase.counts`. (`PagesControllerTests`: possible collision with #445.)
- `Tests/AppTests/AuthTests.swift` — `:238–239` the two renames; `:216–219` reword the doc comment and the test name ("…writes nothing the importer counts" → "…writes no content document"): the reason is now "a crawler on a fresh deploy must not create documents", not the import rule. (**Collision with #388**, which adds an empty-database test nearby.)
- `Tests/AppTests/FeedsControllerTests.swift` `:196–294` — rebuild `sampleExportBodiesArePinned` on `Fixtures` (details in Test Strategy). Rename to "the feed, the sitemap and robots.txt, byte for byte".

### PR 2 — cumulus (this repo, branch from `origin/master`)

- `docs/PRD.md` — `:184` (M1): the importer clause becomes past tense and retired — M1 built a SQLite→Mongo importer (#122) that never ran against real content and was removed by #476. `:192` (M5): delete "importing the real Prose content (#122's importer) and"; the cutover is a parity inventory and a first production deploy, with nothing imported (owner, 2026-12-15, #476). Two more sentences make the same promise outside §5 and should go in the same commit, flagged in the PR body as beyond the criterion's letter: `:199` (§6 Rich text) "Imported Prose content arrives as already-rendered HTML." — delete; `:220` (§8 Q5) — append "Resolved: app-repo script (#122), deleted unused by #476."
- `docs/PLAN.md` — `:84–86`: end the sentence at "The editor-output check moved to #218." and replace "and the test re-runs if M5's import brings real Prose content" with: nothing is imported (#476), so the corpus is the whole regression suite.
- `docs/issues/m5/README.md` — tick line 433 (`- [x] #476 (49-port-retire-the-importer)`), and append the note the criterion asks for: prose-swift PR link, "PRD §5 M1/M5 and PLAN.md's sanitizer risk no longer promise an import", and "#388's option 1 re-read; comment left on #388". Do not add a box; the box exists. Leave the survey line `:108` ("The importer (#122) carries six models only…") as the 2026-12-15 snapshot it is, but the note under the box says it is superseded.
- `docs/security/html-sanitizer-audit.md` — one dated line appended under "Export round-trip" (after `:427`'s paragraph): 2026-12-16, #476 deleted the importer and prose-swift's `Tests/AppTests/Fixtures/prose-export/`; the fixture run above is history, and `ProseExportRoundTripTests` now runs only against an export someone supplies. Append, do not rewrite the dated run. (Not in the acceptance criteria; it stops the audit pointing at a deleted directory as if it existed.)
- `docs/plans/issue-476.md` — this file, committed with PR 2.
- `.claude/agent-memory/issue-planner/*` — already written by the planner; stage the changed paths explicitly (the directory is versioned on purpose).

## Order of Operations

PR 1, in `~/Projects/full-stack-vapor/prose-swift-476`:

0. `git fetch origin && git rebase origin/master`. Re-run the reference
   grep (step 7's command) first to refresh line numbers. Confirm
   `../cumulus` (the main cumulus checkout, the path dependency) is on
   `master` and current; do not point `Package.swift` at a worktree.
1. Add the four members to `Tests/AppTests/Support/SiteTestDatabase.swift`
   and switch every test use over (the renames in Files to Touch). Verify:
   `swift build --build-tests` passes **with the importer still present**.
   This is the commit that makes the deletion safe.
2. Rebuild `FeedsControllerTests.sampleExportBodiesArePinned` on
   `Fixtures`. Verify: that one test passes
   (`swift test --filter FeedsControllerTests`), still with the importer
   present, and the three expected documents in it are unchanged apart
   from the `content:encoded` line's source.
3. Delete the 20 files (`git rm -r app/importer script/rails-export
   Tests/AppTests/Fixtures/prose-export`, and the three test files) and
   line 30 of `configure.swift`. Verify: `swift build --build-tests`.
4. Remove MongoKitten from `Package.swift` (lines 10–12 and 32) and fix
   the line-48 comment. Verify: `swift build --build-tests` prints
   `Build complete!`, and `git diff --stat Package.resolved` is empty.
   Then probe Linux once:
   `git archive` both repos into a scratch dir and run
   `swift build --build-tests` in `swift:6.2-noble` on its native
   filesystem. If Linux refuses the `db.mongo[…].drop()` call without the
   import, use the fallback in Risks and say so in the PR.
5. Comment and error-text edits in `app/` (SiteSetting, Identity, Page,
   Post, Post+View, LoadAdminSite, LoadAdminLayout, DevPosts, PlainText,
   TocExtractor, FeedItem, PostPageCard).
6. README: the `:117–123` paragraph and the `:330–451` deletion.
7. Prove nothing points at a deleted file. This must print nothing:
   ```
   grep -rnIi 'importer\|App import\|#122\|ImportCommand\|ImportDatabase\|ImportError\|ProseImporter\|rails-export\|prose-export\|prose_export\|MongoKitten\|SampleExport\|exported' \
     --exclude-dir=.build --exclude-dir=.git --exclude=Package.resolved .
   ```
   (`Package.resolved` keeps its transitive `mongokitten` pin. Check each
   remaining `import`/`imported` hit by eye: `importmap`, Swift `import`
   lines and "reading list import" style words are fine.)
8. Gate: `swift format --in-place --recursive app Tests`, then
   `bin/check` (lint, build, `swift test`; needs MongoDB on
   `CUMULUS_TEST_MONGO_URL`). Then, with Mongo up:
   `swift run App --help` — the command list must not contain `import`
   (the command boots `configure`, so it needs a reachable Mongo);
   `swift run App db prepare && swift run App db seed` prints the README's
   `seeded: posts 14, categories 4, tags 9, identities 4, pages 2,
   site_settings 1, users 2, sessions 0`; and `bin/demo-m1` passes (needs
   Docker, `curl`, `xmllint`, `openssl`; set `PROSE_DEMO_PORT` to a free
   port, other sessions may hold 8080). State all four results in the PR
   body.
9. Open the prose-swift PR. Then comment on nwwatson/cumulus#388 (public
   repo; describe only this project's code):
   > #476 retires the importer, so "`App import` refuses a database that
   > already has a settings document" no longer exists. Option 1's reason
   > "keeps the import rules" is gone; what remains of it is "public reads
   > never write". With no importer to protect, a third option is open:
   > the public pages call `SiteSetting.current(on:)` (Rails'
   > `first_or_create!`) and write the default document on the first
   > visit. The missing-settings error text now reads "run `App db seed`
   > … or create the first admin at /admin/setup/new".

PR 2, in the cumulus worktree, after PR 1 is open (link it) — merge after
PR 1 merges:

10. Edit `docs/PRD.md`, `docs/PLAN.md`,
    `docs/security/html-sanitizer-audit.md`.
11. Tick `docs/issues/m5/README.md:433` and add the note.
12. `bin/check` (docs-only, but the gate is the rule), state the result
    in the PR body, and list there: the prose-swift PR, the #388 comment
    link, and the two PRD lines changed beyond the criterion (`:199`,
    `:220`).

## Test Strategy

No new suites. The proof is that the surviving suite still builds and
passes with the importer gone, and that the coverage it borrowed from the
importer is kept.

- **Deleted with the importer (not a regression):** `ImportPlanTests`
  and `ImportIntegrationTests` (suite database `prose_swift_import_test`),
  and the Rails `prose_export_test.rb`. They test code that no longer
  exists.
- **Rewired, behaviour identical:** every `…TestDatabase.withApp` still
  drops its collections (indexes included) before each use, now through
  `SiteTestDatabase.drop`. Keep it a *drop*, not a document delete:
  suites rely on `db prepare` recreating indexes on a clean collection,
  and the ODM has no bulk delete. The eleven "no action writes" checks
  compare `SiteTestDatabase.counts` before and after, as before.
- **`FeedsControllerTests`, "the feed, the sitemap and robots.txt, byte
  for byte" (rebuilt):** inside
  `PostsTestDatabase.withApp(database: Self.database, site: …)` insert,
  through `Fixtures`, what the sample export held:
  - site setting `name: "Sample Prose"`, `description: "A sample publication"`;
  - identities "Ada Author" (`ada`) and "Ben Writer" (`ben`);
  - categories Technology (`technology`, position 0) and Design
    (`design`, position 1) — `Fixtures.category` fixes `position: 0`, so
    set `position` on a `var`;
  - tags Swift (`swift`) and Ruby on Rails (`ruby-on-rails`), inserted in
    that order, and the post's `tagIDs` in that order;
  - page About (`about`, published, `publishedAt` and `updatedAt`
    2025-01-10T12:00:00Z);
  - posts: `hello-swift` ("Hello, Swift", subtitle "A first post",
    published, public, `publishedAt` 2025-03-14T15:09:26.535Z,
    `updatedAt` 2025-03-14T15:09:26Z, category Technology, both tags,
    author Ada, a body with an `<h2 id>` and an `<img>`);
    `members-only` (scheduled, `membersOnly`, 2030-01-01, author Ben);
    `draft` (draft).
  Keep the expected feed, sitemap and robots strings **exactly as they
  are today** (the `<pubDate>Fri, 14 Mar 2025 15:09:26 +0000</pubDate>`,
  the `<lastmod>` values, the URL order). If a byte differs, the fixture
  data is wrong, not the expectation: read the deleted
  `Fixtures/prose-export/*.jsonl` from git (`git show
  origin/master:Tests/AppTests/Fixtures/prose-export/posts.jsonl`) for
  the exact values. The test no longer needs a temp directory.
- **`AuthTests`, "an anonymous visit to an empty database writes no
  content document" (renamed):** same assertions; `counts.count ==
  SiteTestDatabase.contentModels.count` and all zero.
- **Seeds:** `SeedsTests` unchanged apart from the rename; it is the
  proof for "seeds still produce the development data set", with the
  manual `App db seed` line and `bin/demo-m1` in step 8.
- **`App --help`:** checked by hand in step 8, not by a new test (a test
  for the absence of a deleted command is not worth a suite).
- **Reference grep (step 7):** the proof for "no comment points at a
  deleted file".
- **Planner's scratch run (2026-12-16, macOS, Swift 6.4.4):** the change
  as planned, minus the comment edits and with the feeds test removed
  instead of rebuilt, built clean; `swift test` against a throwaway
  `mongo:8` passed (520 tests in 47 suites, 55 s), and `App --help`
  listed `assets`, `db`, `routes` and `serve` only. That run shows the
  rewiring is sound; the implementer's `bin/check` is the result of
  record.
- cumulus PR: docs only; `bin/check` as the gate. No golden changes.

## Non-Goals

- **No behaviour change to `SiteSetting`.** `single(on:)` still throws on
  an empty collection and `LoadAdminSite` still writes only once a user
  exists. Making a fresh database answer 200 is #388.
- **No importer "kept but disabled", no archive directory, no feature
  flag.** Git history is the archive (last commit with it: `deb6eb8`);
  the issue says a new issue restores it if data ever appears.
- **Do not fix the exporter's schema bug** (`show_in_navigation`,
  `position`) on the way out.
- **Do not remove `Page.showInNavigation` / `Page.position`** even though
  Prose dropped the columns; that is the navigation-items port (#446).
- **No seeds changes** beyond the one comment in `DevPosts.swift:158`.
- **No sanitizing of `Identity.bioHTML` now.** The comment says who must
  do it; the profile form's issue does it.
- **Do not refactor the ten copies of the in-process `db prepare` block**
  into a helper. A one-token rename per site keeps the diff mergeable
  with six parallel sessions. Worth a follow-up chore once they land.
- **Do not add a framework API** (`Database.drop`, a bulk delete, a
  `CumulusTesting` collection reset) to avoid the test-side `db.mongo`
  call. That needs `/design-api` and has no Prose need beyond tests.
- **Do not edit accepted ADRs** (0013, 0025, 0026, 0031, 0069) or the
  dated demo records (`docs/demos/m1`, `m2`, `m3`) that mention the
  importer.
- **Do not delete or change cumulus's `ProseExportRoundTripTests`.** It
  skips unless `CUMULUS_PROSE_EXPORT_DIR` is set. Whether a test that can
  never run again should stay is a separate chore; suggest filing it.
- **Do not touch `script/rails-oracle/`**, `Fixtures/editor-features/` or
  `Fixtures/post-derivations/`.
- **Do not hand-edit `Package.resolved`.**

## Risks

- **Merge collisions with the parallel sessions** (#388, #445, #454,
  #462, #475, #483; all six worktrees were at `origin/master` with no
  changes when this was planned, so this is a forecast):
  - `app/config/configure.swift` — #454 and #462 add models to the list
    at `:22–26`, four lines above the deleted line 30; #475 may add a job
    at `:42`. Textual conflicts are likely and trivial.
  - `README.md` — every port issue adds to "Admin" or adds a section.
    The `:330–451` deletion conflicts with anyone who appends after
    "Test"; the `:117–123` edit conflicts with #388 if it documents the
    fresh-database behaviour there.
  - `app/models/SiteSetting.swift` and `Tests/AppTests/AuthTests.swift` —
    #388 edits `single(on:)`, `SiteSettingMissing` and the
    empty-database tests. **Highest semantic risk:** agree with #388's
    session on who lands first; the second one re-reads the other's
    wording rather than resolving line by line.
  - `app/models/Page.swift:18`, `Tests/AppTests/PagesControllerTests.swift`,
    `Fixtures.page` — #445.
  - `Tests/AppTests/Support/CommentsTestDatabase.swift` — #475;
    `AdminPostsTestDatabase.swift` — #483.
  - **Any session that lands first and copied the existing pattern**
    (`ProseImporter.models + […]`, `throw ImportError.notConnected`) into
    a new `…TestDatabase.swift` breaks this branch's build after rebase,
    and any session that lands *after* this PR with that pattern breaks
    its own. Landing PR 1 early is the cheapest fix; tell the other
    sessions the new names (`SiteTestDatabase.contentModels`,
    `.counts(on:)`, `.NoDBCommand()`).
  - `Package.swift` — only if another session adds a dependency
    (#462/#454 should not need one).
- **Linux is unprobed for the import-free driver call.** macOS 6.4.4
  compiles `db.mongo[name].drop()` with only `import CumulusData` and no
  MongoKitten dependency. If 6.2.4 on Linux refuses it, fall back to
  keeping MongoKitten as a dependency of the **test target only**
  (`.product(name: "MongoKitten", package: "MongoKitten")` on `AppTests`,
  `import MongoKitten` in `SiteTestDatabase.swift`), remove it from the
  `App` target, and say in the PR that the criterion's "if nothing else
  imports it" condition was not met on Linux. CI is disabled, so nobody
  finds this unless step 4's container build is run.
- **`App --help` and `App db seed` need a reachable MongoDB** (boot
  connects before command dispatch); on this machine nothing listens on
  27017 by default. `docker run --rm -p 27017:27017 mongo:8` or a spare
  port with `MONGO_URL`/`CUMULUS_TEST_MONGO_URL`.
- **`bin/demo-m1` is slow and shared-machine sensitive** (image build,
  port, Docker's stop timeout). It does not copy `script/` or anything
  deleted (`Dockerfile` and `.dockerignore` name none of it), so a
  failure there is unlikely to be this change; check the port first.
- **Stale test databases.** `prose_swift_import_test` stays on developer
  Mongo servers after its suite is deleted. Harmless; mention
  `mongosh prose_swift_import_test --eval 'db.dropDatabase()'` in the PR.
- **The feeds test rebuild can drift from the old fixture.** The guard is
  the rule in Test Strategy: the expected strings do not change.

## Complexity Assessment

**medium** — the deletion itself is low, but the surviving test suite
depends on four importer symbols across 19 files and one whole-document
test must be rebuilt on fixtures; with six sessions editing the same
README, `configure.swift`, `SiteSetting.swift` and test-support files,
the rebase is the real cost. The label says `complexity:low`.

## Amendment 1 (2026-12-16): review fixes

The review of prose-swift#41 and cumulus#501 found one blocking item and five should-fix items, plus nits. The owner approved fixing all of them. These are comment, text and test-fixture edits only; app behaviour does not change.

### prose-swift (`../prose-swift-476`, branch `issue-476-retire-importer`)
1. **Blocking: `app/models/Page.swift:18`.** The `bodyPlain` comment says only the seeds build pages. #39's `app/models/Page+Write.swift` computes it on create and save (around line 94). Say so: `Page+Write` computes it from the body on every save, and seeded pages keep the value they were written with. Wrap the comment to 110 columns.
2. **`app/models/Post+Write.swift:135`.** "as the M1 export's `toc` does": reword to describe the behaviour without the export (for example "as Prose's `toc` does"; check what the sentence compares against first).
3. **Seed strings that promise an import.** The issue's scope allows removing importer references from seeds.
   - `app/seeds/DevData.swift:6`: the comment saying the real import is M5.
   - `app/seeds/DevPosts.swift:43`: the post text saying real content arrives with the import at cutover. Reword it so it promises nothing.
   - `app/seeds/DevVersions.swift:20`: the same.
   Before editing, grep `Tests`, `bin` and `script` for the exact strings and update any test that pins them. Keep slugs, titles and counts unchanged; `SeedsTests` and `bin/demo-m1` depend on them.
4. **`app/models/Identity.swift:9–10`.** "when setup or an admin creates a user": only `Admin.SetupController` calls `Identity(staffNamed:)`. Say "when setup creates the first admin".
5. **Feed/sitemap test: restore the `<lastmod>` truncation pin.** In the rebuilt byte-for-byte test in `Tests/AppTests/FeedsControllerTests.swift`, give the fixture post an `updatedAt` with sub-second `.999` (for example `…:26.999Z`). The expected `<lastmod>` stays at the whole second, which proves truncation rather than rounding. Change only the fixture date; the expected strings should not need to change. If they do, stop and report.
6. **Nits.**
   - Rewrap `app/filters/LoadAdminSite.swift:13` to 110 columns.
   - `Tests/AppTests/Support/SiteTestDatabase.swift` header: replace "M1 has no delete API" with a true statement (the ODM has no collection drop, so tests use the one `db.mongo` escape hatch).

### cumulus (this worktree, branch `issue-476-retire-prose-importer`)
7. **`docs/security/html-sanitizer-audit.md:426–427`.** Extend the 2026-12-16 addendum by one clause: the earlier sentence about running the test if M5 imports real content no longer applies (#476).
8. **`Tests/CumulusViewTests/Sanitizer/ProseExportRoundTripTests.swift:7–10`.** The doc comment: say the export script was deleted by #476 (prose-swift), so the test runs only against an export produced from git history. No code change.
9. **`docs/issues/m5/README.md:109`.** Put "The importer (#122) carries six models only" in the past tense and note that #476 deleted it.

### Verification (the orchestrator runs these)
- `swift format lint` on changed prose-swift files.
- prose-swift `bin/check` and `bin/demo-m1` (seed text changed).
- cumulus `bin/check` (a test file's doc comment changed).
- Each through `run-gated.sh` on a private Mongo.
