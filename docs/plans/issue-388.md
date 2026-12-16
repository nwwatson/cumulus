# Issue #388: Gap: prose-swift's public pages answer 500 on a fresh production database until the first admin exists

Planned against prose-swift `deb6eb8` (worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-388`, branch
`issue-388-fresh-db` off `origin/master`), cumulus `e898a5e`, prose-rails
`c176ff7`.

## Owner decision to approve at the gate

**This plan implements Option 1 of the issue: public reads fall back to the
default settings without writing.** Option 2 (keep the 500 and document "run
setup first") is not planned. Approve or overrule this before the build
stage.

Why Option 1:

- #477 (the first production deploy) depends on this issue, and every first
  deploy now starts from an empty volume (draft 51, ledger line 254). A 500
  for the first visitors is the fault to remove.
- It matches what a visitor to Rails Prose sees: `SiteSetting.current`
  (`prose-rails/app/models/site_setting.rb:19-21`) is
  `first_or_create!(site_name: "Prose", site_description: "A thoughtfully
  crafted publication")`, so a fresh Rails deploy serves the home page with
  those defaults.
- Nothing in the code breaks under it. The values already exist as
  `SiteSetting.unsavedDefault(now:)`, and the admin filter already shows
  them unsaved before setup. No public view or controller reads the
  document's `id`, `createdAt` or `updatedAt`, so a default that is rebuilt
  per request is not observable.

One deliberate difference from Rails stays: Rails writes the document on
the first public read; the port does not. The stored document is still
created by the first admin page after setup (`LoadAdminSite`, unchanged).

## Understanding

Every public route sits behind the `LoadSiteContext` before-filter
(`app/config/routes.swift`, two `Group(before: LoadSiteContext() …)`
blocks: the HTML pages, and feed/sitemap/robots). Its first line is
`Current.site.value = try await SiteSetting.single(on: req.db)`, and
`single(on:)` throws `SiteSettingMissing` when `site_settings` is empty.
The error-page middleware turns that into a 500. That is the whole cause:
the M3 demo transcript (`docs/demos/m3/transcript.txt`, step 3) shows `GET /`
at 500 before setup and 200 right after setup, when the only change is that
`LoadAdminSite` has stored a document holding exactly the default values,
with no posts or pages in the database.

The fix is one expression in `LoadSiteContext`: the stored document when
there is one, else `SiteSetting.unsavedDefault(now: Date())`, written
nowhere. Plus a test on a database nothing else writes, and the comments
and README sentence the change makes false.

**Not a Cumulus framework gap.** The ODM's `first(on:)` returns `nil` on an
empty collection, as it should; throwing was prose-swift's own M1 choice.
No cumulus source changes.

**The two rules the issue names, checked against the code:**

- *Reads never write.* Kept. The fallback calls `first(on:)` and builds a
  value in memory. It must not call `SiteSetting.current(on:)`, which
  creates the document. The new test pins `SiteSetting.count == 0` after
  the requests.
- *The import rule* (`App import` refuses a database where any of its
  collections holds a document; `ImportError.notEmpty`,
  `Tests/AppTests/AuthTests.swift` "an anonymous visit to an empty database
  writes nothing the importer counts"). Kept, because nothing is written.
  **#476 retires the importer** (draft 49), in a parallel session, so this
  rule is about to disappear. Option 1 does not depend on it either way.
  The reasons to keep public reads write-free after #476 are that an
  anonymous `GET` (a crawler on a fresh deploy) should not create data, and
  that two first requests at once could each create a document (the race
  `SiteSetting.current(on:)`'s comment already records). Draft 49's
  criterion "if #388 is still open … the note on #388 says so" falls away
  once this closes; nothing here needs #476 to land first or second.

`single(on:)` and `SiteSettingMissing` stay: `SendPostNotificationsJob`
and several tests use them, and both are out of scope.

## Milestone

M5, "the long tail" (PRD §5; epic #22; ledger `docs/issues/m5/README.md`,
wave 6 "production", box `#388 — fresh database answers 500 (blocks 51)`).
The Prose need: the first production deploy of prose-swift (#477, draft 51)
starts from an empty database and must serve its home page to visitors
before the owner has run admin setup, as Rails Prose does.

## ADR Coverage

No new API surface. The change is app code in prose-swift using existing
Cumulus API (`Model.first(on:)`, `RequestLocal`, `BeforeFilter`). No ADR in
`docs/adr/` settles `SiteSetting` lookup or import behaviour (grep for
`SiteSetting`, `single(on`, `unsavedDefault` finds only model-list samples
in 0013 and 0025 and mail branding in 0042), so none is contradicted.

## Files to Touch

All paths below except the last are in prose-swift
(`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-388`).

- `app/filters/LoadSiteContext.swift` — replace the `SiteSetting.single`
  call with `try await SiteSetting.first(on: req.db) ??
  SiteSetting.unsavedDefault(now: Date())`; extend the doc comment: the
  stored document, or the unsaved defaults on a database with none (a fresh
  deploy before setup), never written; name the Rails difference
  (`first_or_create!` writes, this does not) and cumulus#388. Add
  `import Foundation` if `Date` does not resolve (it resolves through Vapor
  in `LoadAdminSite.swift`, which has the same three imports).
- `app/models/SiteSetting.swift` — comments only, three places, because
  the change makes them false or incomplete. (a) `single(on:)`: it is no
  longer what the public pages use; say who still calls it (the post
  notification job). (b) `current(on:)`: replace "the public pages keep
  ``single(on:)``, which never writes" with "the public pages read through
  `LoadSiteContext`, which never writes". (c) `unsavedDefault(now:)`: add
  that `LoadSiteContext` shows it too. Do not touch the `App import`
  wording or `SiteSettingMissing`'s text: #476 owns those lines.
- `Tests/AppTests/FreshDatabaseTests.swift` — new. The suite described in
  Test Strategy, with its database name (`prose_swift_fresh_test`) declared
  in the same file so no shared support file changes.
- `Tests/AppTests/AppTests.swift` — one sentence of the suite's doc comment
  only: "Every route sits behind `LoadSiteContext`, which needs a
  `SiteSetting`" is no longer true; say the tests seed one so they can read
  its values back. No test code changes.
- `Tests/AppTests/SeedsTests.swift` — *(amended during build)* the test
  "GET /up is ok on a database with no SiteSetting" (line ~447) asserts
  `GET /` is `.internalServerError` on an empty database: it pins the bug
  this issue fixes. Change that expectation to `.ok` and extend the doc
  comment above the test to say the public pages answer with the unsaved
  defaults there too (cumulus#388). Nothing else in the file changes. The
  original plan wrongly said no existing test changes behaviour.
- `README.md` — Deploy section only (the paragraph near line 291 that says
  `/up` "sits outside `LoadSiteContext`, so it answers before any
  `SiteSetting` exists"). Reword so it stays true and add the documented
  behaviour: on a fresh database the public pages answer with the default
  site name and description ("Prose", "A thoughtfully crafted publication")
  and write nothing; the settings document is stored by the first admin
  page after `/admin/setup/new`. Do not touch lines 117-123 or the import
  sections (:330 onward): #476 owns them.
- cumulus `docs/issues/m5/README.md` — tick `- [ ] #388 — fresh database
  answers 500 (blocks 51)` (line 491) and append the prose-swift PR
  reference in the form other ticked lines use (`(prose-swift#NN)`).

## Order of Operations

1. In the prose-swift worktree: `git fetch origin && git rebase
   origin/master` (six other sessions merge into prose-swift; start from
   current master). Confirm `../cumulus` (the main checkout, the path
   dependency) is on `master` and current.
2. **Start MongoDB on `localhost:27017` and confirm it is reachable.** It
   was not running when this plan was written. Every suite involved is
   gated on `TestDatabase.isReachable()` and skips silently when Mongo is
   absent, so without it `bin/check` passes and proves nothing.
3. Write `Tests/AppTests/FreshDatabaseTests.swift` first and run
   `swift test --filter FreshDatabaseTests`. Expect the requests to answer
   500 (red). If the suite reports as skipped, go back to step 2.
4. Change `app/filters/LoadSiteContext.swift`. Re-run the filter: green.
   If a route other than `/` still answers 500 on the empty database, read
   Risks before changing anything else.
5. Edit the comments in `app/models/SiteSetting.swift` and
   `Tests/AppTests/AppTests.swift`, and the README paragraph.
6. `swift format --in-place --recursive app Tests`, then `bin/check` in
   prose-swift with Mongo up. Check the test output shows the new suite ran
   (not skipped), and that `ScopeTests` "SiteSetting.single throws when
   empty and never writes" and `AuthTests` "an anonymous visit to an empty
   database writes nothing the importer counts" still pass unchanged.
7. Open the prose-swift PR (branch `issue-388-fresh-db`, base `master`).
   The body states: Option 1 as the owner-approved choice, the Rails
   difference (no write on a public read), the `bin/check` result with
   Mongo up, and "serves cumulus#388, M5".
8. In cumulus, on a branch off `master`: tick the #388 box in
   `docs/issues/m5/README.md` with the prose-swift PR number. Run cumulus's
   `bin/check` and state the result in the PR body. The PR closes #388
   (`Closes #388`) and links the prose-swift PR. Commit messages in both
   repos say the change serves M5.

## Test Strategy

One new Swift Testing suite in prose-swift, against a real MongoDB, never
a mocked driver.

**`FreshDatabaseTests`** — `@Suite("Fresh database", .serialized,
.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() })`.

Database: its own, `prose_swift_fresh_test`, through
`SiteTestDatabase.withApp(database:dropping:)` and then
`try configureServices(app)` in the body, so the real middleware, error
pages and routes are booted (the pattern in
`Tests/AppTests/Support/AuthTestDatabase.swift`). The suite writes nothing
to this database and no other suite uses it, which is what makes "empty"
provable; `prose_swift_test` accumulates documents and
`prose_swift_empty_test` belongs to `ScopeTests`. Pass an explicit model
list to `dropping:` (at least `SiteSetting`, `User`, `Session`, `Identity`,
`Post`, `Page`, `Category`, `Tag`); write `App.Session`, because Vapor has
a `Session` too. Do not use `ProseImporter.models` or `ImportError`, which
#476 deletes. Use `HTTP.get(app, path)` from
`Tests/AppTests/Support/HTTP.swift` for requests.

Cases:

1. *"GET / on an empty database answers 200 with the default settings and
   writes nothing."* Precondition `SiteSetting.count(on: db) == 0` and
   `User.count(on: db) == 0`. Then `GET /`: status `.ok`; body contains
   `<title>Prose</title>`, `A thoughtfully crafted publication` (the
   default description, which `index_meta_tags.html` renders when it is not
   blank) and `<html data-theme-mode="visitorChoice">`. Afterwards
   `SiteSetting.count(on: db) == 0`. This is the issue's acceptance test.
2. *"every public GET answers on an empty database"*, parameterized over
   `/posts`, `/authors`, `/feed`, `/feed.xml`, `/sitemap`, `/sitemap.xml`,
   `/robots`, `/robots.txt`: status `.ok` for each, and
   `SiteSetting.count == 0` afterwards. For `/robots.txt` also assert the
   body contains `Allow: /` (the default `blockCrawlers` is false).
3. *"an unknown page on an empty database is a 404, not a 500"*:
   `GET /no-such-page` satisfies `HTTP.isNotFoundPage`. It goes through
   `LoadSiteContext` before `PagesController.show` misses, so before the
   fix it is a 500.

What kills the plausible wrong implementations:

- Leaving `single(on:)` in place: cases 1-3 fail with 500.
- Calling `SiteSetting.current(on:)` (it writes): the `count == 0`
  assertions in cases 1 and 2 fail, and so does the existing `AuthTests`
  "an anonymous visit…" only if it visited a public page, which it does
  not. So the new count assertions are the pin; keep them.
- Always using the default and ignoring a stored document: existing suites
  fail, for example `FeedsControllerTests`' robots test, which stores
  `Fixtures.siteSetting(blockCrawlers: true)` and expects `Disallow: /`.
  No new test is needed for that direction.

Existing tests: none change behaviour and none should fail. `ScopeTests`
"SiteSetting.single throws when empty and never writes" still holds,
because `single(on:)` is unchanged. Only a doc comment in `AppTests.swift`
is edited. No goldens, no generator tests and no cumulus tests are
involved; the cumulus PR is a ledger tick and needs only `bin/check`.

No Linux container probe is needed: the change adds no path, filename
case or Glibc-sensitive code.

## Non-Goals

- Do not make public reads create the settings document (no
  `SiteSetting.current(on:)` in `LoadSiteContext`). That is Rails'
  behaviour and is deliberately not ported.
- Do not change `app/filters/LoadAdminSite.swift`, any `app/jobs/Send*Job.swift`,
  `app/controllers/RobotsController.swift` or `app/models/Current.swift`.
  `SendPostNotificationsJob` still throws `SiteSettingMissing` on a
  database with no settings document; that is a job on a database with a
  published post and no admin, not the public-request path. If it matters,
  file a follow-up.
- Do not remove `SiteSetting.single(on:)` or `SiteSettingMissing`, and do
  not reword the `App import` mentions in `SiteSetting.swift` or the
  README. #476 (retire the importer) owns those.
- Do not add a shared helper such as `SiteSetting.storedOrDefault(on:)`,
  and do not refactor `LoadAdminSite` to share code with `LoadSiteContext`.
  One expression at one call site does not need an abstraction.
- Do not add files under `Tests/AppTests/Support/` or edit
  `SiteTestDatabase.swift`, `Fixtures.swift` or `AuthTests.swift`; the
  parallel sessions (#483, #445, #462, #454, #475, #476) touch shared
  support.
- Do not run `db prepare` or seed anything in the new suite. Indexes do
  not change what reads on empty collections return, and the point is an
  empty database.
- Do not edit `docs/demos/m3/` in cumulus. The transcript and its README
  record the 500 as it was on that run, and the demo script only records
  the status without asserting it, so it keeps working and will print 200.
- Do not tick the `#388` line in `docs/issues/m3/README.md`. Carried lines
  stay unticked in the ledger they were carried from (as #166 does in the
  M1 and M2 ledgers); only the M5 box is ticked.
- No cumulus source change and no new ADR.

## Risks

- **Not probed end to end.** MongoDB was not running at planning time, so
  the 200 for each route was not observed with the fix applied. The
  evidence for `/` is the M3 transcript: 200 immediately after setup, with
  a stored document equal to the defaults and no content. For `/posts`,
  `/authors`, the feed, the sitemap and robots the claim rests on reading
  the controllers, which only list collections and read `Current.site`
  fields. If case 2 or 3 finds a route that still answers 500 on empty
  collections, that is a separate fault from this issue: report it in the
  PR body and file it rather than widening the fix silently, unless the
  cause is one obvious line in the same request path.
- **Silent skip.** With Mongo down the new suite skips and `bin/check`
  still prints "Gate passed." Step 2 and step 6 exist for this.
- **Merge conflicts with #476** in `app/models/SiteSetting.swift` (it
  rewrites the comments at lines 29, 40 and 66; this plan edits the
  neighbouring sentences) and possibly `README.md`. They are comment and
  prose conflicts. Whoever merges second rebases and keeps both intents:
  no `App import` mention, and "the public pages read through
  `LoadSiteContext`, which never writes".
- **`dropping:` list versus #476.** `SiteTestDatabase.withApp` calls
  `ImportDatabase.drop`, which lives in `app/importer/`. #476 has to move
  or replace it for every suite; the new suite goes through
  `SiteTestDatabase` only, so it follows whatever #476 does there.
- **Path dependency state.** prose-swift builds against the main cumulus
  checkout (`../cumulus`). If another session has it detached on a branch,
  the build may differ from master; check before running `bin/check`.

## Complexity Assessment

low — one expression in one filter, comment and README updates, and one
new test suite on its own database; no framework change, no new API, no
data migration.
