---
title: "Port: retire the Prose importer and the Rails export script — there is no production data to move"
labels: [complexity:low, area:port, kind:chore]
depends_on: []
---
## Milestone & why now
M5, track F. #122 built a one-shot SQLite→Mongo importer for "existing
Prose content", and PRD §5 moved "importing the real Prose content" to
M5. **The owner confirmed on 2026-12-15 that Prose never ran in
production and holds no real data.** `docs/security/html-sanitizer-audit.md:14`
says the same, and `prose-rails/config/deploy.yml` holds only
placeholders (server `192.168.0.1`, registry `localhost:5555`, the proxy
commented out). The importer has nothing to import.

prose-swift's README (`origin/master`, :330–337) says the importer "stays
until the M5 cutover runs it against the real data; `script/rails-export/`
and `app/importer/` are deleted after that". With no data, that point is
now.

The importer also no longer works:
- `script/rails-export/lib/prose_export.rb:126–127` reads
  `page.show_in_navigation` and `page.position`;
- Prose's migration `20260918120000_create_navigation_items.rb:17–18`
  removed both columns;
- `ExportRows.swift:112–113` expects the same keys.

Keeping it means fixing it, and nothing needs it.

What it touches in prose-swift (`origin/master`):
- the importer, `app/importer/`: `ProseImporter.swift`, `ExportRows.swift`,
  `ImportCommand.swift` and `ImportDatabase.swift`;
- the `App import` registration at `app/config/configure.swift:29`;
- the Rails half, `script/rails-export/` (the lib, the rake task and the
  test with its fixture);
- the tests: `Tests/AppTests/ImportPlanTests.swift`,
  `ImportIntegrationTests.swift`, `Support/ImportTestDatabase.swift` and
  `Tests/AppTests/Fixtures/prose-export/`;
- the direct `MongoKitten` dependency in `Package.swift:10–11`, which
  exists only for `--replace`'s drop;
- the README: "Importing Prose content" (:330–430) and the import-first
  admin setup text (:117–123);
- comments citing #122, for example
  - `SiteSetting.swift:29,40,66`: the error text "or `App import`";
  - `Identity.swift:9,15–16,24`;
  - `Page.swift:18` and `Post+View.swift:21`.

## App-developer API
None. This is a deletion.

## Rails analogue / deliberate divergence
None.

## Acceptance Criteria
- [ ] `app/importer/`, `script/rails-export/`, the import tests, their
      support and their fixtures are deleted, and `App import` is no
      longer registered. `./App --help` does not list it.
- [ ] `Package.swift` drops the direct `MongoKitten` dependency if nothing
      else imports it. `swift build` proves it.
- [ ] `SiteSetting`'s missing-settings error no longer mentions
      `App import`. If #388 is still open, its options are re-read: option
      1's "import refuses a database with a settings document" rule is
      gone, so the note on #388 says so.
- [ ] Doc comments that cite the importer as the source of a field
      (`Identity`, `Page`, `Post+View`, `SiteSetting`) say instead where
      the value comes from now (the admin form, a draft port, or the seeds).
      No comment points at a deleted file.
- [ ] The README's import sections are removed. The admin setup text no
      longer says "import first". The seeds section stays as the way to
      get development content.
- [ ] Seeds (`App db seed`) still produce the development data set, and
      `bin/demo-m1` passes.
- [ ] `swift test` passes in prose-swift, stated in the PR.
- [ ] PRD §5's M1 and M5 lines and PLAN.md's sanitizer risk no longer
      promise an import of real content. This is recorded in the cumulus
      PR that ticks this box, and the M5 ledger notes it.

## Tests
The existing prose-swift suite, minus the deleted import tests.

## Out of scope
- Importing anything from Rails. If real data ever appears, a new issue
  restores the importer from git history, with the schema fix above.
- Seeds changes beyond removing references to the importer.
