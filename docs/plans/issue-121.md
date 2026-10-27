# Issue #121: Port: public models — Post, Category, Tag, Identity, Page, SiteSetting with `live` scopes and indexes

## Understanding

Write the six Cumulus models the public Prose pages read into the port
repository (`/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`,
created by #120), spelled per ADR 0013 and ADR 0016: fields from
`db/structure.sql` (not the stale `db/schema.rb`), the `live` /
`byPublicationDate` / `navigation` / `authors` scopes as computed statics,
the hand-written reference accessors, `static var indexes`, and
`SiteSetting.single(on:)`. Register them in `app.cumulus.models` so
`cumulus db prepare` creates the indexes, and prove the scopes against a
real MongoDB from the port's `AppTests`. The framework itself changes only
where the port reveals a gap — and it reveals exactly one (below).

**Status of the blockers (all verified 2026-10-27):** #102, #104, #106 and
#120 are `CLOSED`. `prose-swift` exists at
`/Users/nicholaswatson/Projects/full-stack-vapor/prose-swift`, on `master`,
two commits (`168a44a` generated tree, `eb3645b` CLAUDE.md + lockfile),
generated from cumulus `81374178`. The main cumulus checkout is on `master`
at `e45b5af` = `origin/master`; this worktree is 0/0 against
`origin/master`. `prose-rails` is a plain copy (not a git repo) at
`/Users/nicholaswatson/Projects/full-stack-vapor/prose-rails`.

**The port repo is thirteen template commits behind** (`git log
81374178..master -- Sources/cumulus/AppTemplate`: routes DSL, assets,
importmap, `db prepare`, Dockerfile/compose, `HealthController`,
`Entrypoint` exit-not-rethrow). Per its CLAUDE.md the tree is never
regenerated; template changes are applied by hand when they matter. The
only one that matters here is the `app.cumulus.models = [...]` line in
`app/config/configure.swift` — without it `db prepare` creates nothing
(acceptance criterion 1). Everything else in that drift belongs to the
issues whose pages need it (#123 layout/assets/routes, #127 deploy). Note:
the port's `configure.swift` still calls `app.cumulus.database.connect()`
first, so `App db prepare` is registered; nothing else is needed.

**What the Rails source actually says** (read, not summarised):

- `post/publishable.rb:5` — `live` is
  `published.where(published_at: ..now).or(scheduled.where(published_at: ..now))`,
  i.e. `status ∈ {published, scheduled} AND published_at <= now`. The
  issue's `Post.where(.in(\.status, [.published, .scheduled]), \.publishedAt <= .now)`
  is exactly that (two `where` predicates AND; a `nil` `publishedAt` never
  satisfies `$lte`, as SQL `NULL` never satisfies `<=`).
- `post.rb:34` `by_publication_date` is `order(published_at: :desc)`;
  `post.rb:30` `seo_description` is
  `meta_description.presence || subtitle.presence || plain.truncate(155)`.
  Note `.presence`: an **empty** `metaDescription`/`subtitle` falls
  through, so the Swift is not `metaDescription ?? subtitle ?? …` but a
  non-empty check per step (see the sketch below). The issue's one-liner
  would return `""` for an empty-string meta description; Rails would not.
- `page/publishable.rb:5` — `live` is `published.where("published_at <= ?", now)`.
  `page/navigable.rb:5` — `navigation` is
  `live.where(show_in_navigation: true).order(:position, :title)`.
  `page.rb:24` has its own `seo_description` (no subtitle step).
- `identity/profileable.rb:14–15` — `authors` is
  `where(id: User.select(:identity_id))` and `with_handle` is
  `where.not(handle: [nil, ""])`. `authors_controller.rb:5,9` always
  chains `Identity.authors.with_handle`, which is why the issue folds the
  two into one `authors` scope. **The issue's `.exists(\.handle)` is not
  that predicate**: `$exists: true` matches a stored `""` (possible — the
  importer carries values verbatim and `normalizes :handle` only strips
  and downcases). The framework already documents the faithful spelling
  for this exact Rails predicate (`Sources/CumulusData/Predicate.swift`,
  doc on `!=`): `\.handle != nil, \.handle != ""`. Plan against that.
- `site_setting.rb:17` — `SiteSetting.current` is `first_or_create!` (a
  write on read); the port's `single(on:)` is `first(on:)` or a typed
  throw. The public views read (grep of `app/views/{layouts,shared,posts,
  pages,authors,categories,tags,feeds,sitemaps,robots}` + helpers +
  `application_controller.rb`): `site_name`, `site_description`,
  `theme_mode`, `block_crawlers`, `default_og_image`, the three fonts and
  three font sizes, `background_color`, `dark_theme` and the three custom
  dark colours, and `locale`. Everything else in the 40-column table (AI,
  email, Stripe keys, `ai_configured`) is admin/M3+ and is not ported.
  `locale` is dropped too — CLAUDE.md's "no i18n" is a prime directive,
  not a milestone deferral. The theme *helpers* (`background_hex`,
  `dark_*_hex`, `google_fonts_url`, `font_family_value`) are view
  concerns for #123.
- `app/services/toc_extractor.rb` — a TOC entry is
  `HeadingItem(level:, text:, id:)` over `h2, h3, h4`; `has_toc?` is
  `>= 3` headings (the `count >= 3` in #24's sketch). The port stores
  `@Embedded struct TOCEntry { level: Int; text: String; anchor: String }`
  — `anchor`, not `id`, so a sub-document key never reads like a document
  id (the embedded macro would not rename it, but the importer and #24
  are the only readers and `anchor` is what it is). Record this in the PR
  body for #122, which writes it.
- `category.rb` / `tag.rb` — `name`, `slug` (both unique; the port
  indexes `slug` only, as the issue says; `name` uniqueness is a
  validation and M2's), `description`, `position` (categories),
  timestamps. `scope :ordered` (`order(:position)`) is one line; port it.
- Enum raw values: ADR 0013 spells `case draft, scheduled, published` and
  `case \`public\`, membersOnly, paidOnly` with no raw values; the store
  holds the Swift case name and #122 "maps enums by name". Keep the ADR
  spelling; add `ThemeMode { case light, dark, visitorChoice }` the same
  way (`theme_mode` values `light|dark|visitor_choice`, `appearance.rb:15`).

**The gap this port reveals — and it blocks the test criteria.** The
scope-matrix tests must *seed* documents, and the port has no way to:

- `CumulusData` has **no `insert(on:)`** (`grep -rn insert
  Sources/CumulusData` hits only `IndexPlan`). ADR 0013 §11 decided it
  ("`model.insert(on:)` and `M.insert(_:on:)` — the importer's needs");
  #104's plan line 276–277 deferred it to "the importer's issue"; #122 has
  not landed and this issue is ordered before it. No open issue tracks it.
- The app may not reach `db.mongo` (ADR 0013 §12: that requires `import
  MongoKitten`, which prose-swift's CLAUDE.md forbids as a workaround and
  its manifest cannot even express — MongoKitten is not a product of
  cumulus; nothing is `@_exported`).
- `CumulusTesting` is a target, not a product, so the port's tests cannot
  borrow `TestDatabase` either.

Per CLAUDE.md → Porting Prose and the port's own "one rule", the port
**stops, files the gap in cumulus, fixes the framework, then continues**.
The gap is already designed (ADR 0013 §11), so it needs no `/design-api`.
This plan therefore has three phases: **A** the gap (a small cumulus PR
of its own), **B** the port (prose-swift commits), **C** the cumulus
bookkeeping PR for #121. Phase A is a hard prerequisite for Phase B's
tests; the implementer must not start B until A is merged to `master` in
the *main* checkout (the port's path dependency).

Two further facts the gap's implementer needs, verified in the MongoKitten
7.16.3 checkout (`Sources/MongoKitten/CollectionHelpers/Collection+Insert.swift`):
`insertEncoded`/`insertManyEncoded` call `insertMany`, which throws the
`InsertReply` only when `ok != 1`. A duplicate key comes back as `ok: 1`
with `writeErrors: [{ code: 11000, … }]` and **does not throw** — the
framework must inspect `writeErrors` and throw its own typed error, or a
unique-slug collision would be silent. `InsertReply`, `MongoWriteError`
are driver types and must not appear in the thrown error (#109's
`DriverBoundaryTests` scans the public API).

**Deliberate reading of "Tests: … `db prepare` index list":** the index
*declarations* are asserted by name and description in a database-free
test (`Index.name`/`Index.description` are public); that `db prepare`
creates whatever is declared is proven by cumulus's own
`IndexIntegrationTests` ("creates every declared index on an empty
collection", "prepares models in registration order"). `IndexPreparer`
and `liveIndexes` are `package`, so the port cannot call them; instead
the implementer runs `cumulus db prepare` against the port by hand and
pastes the ten `create` lines (exact text in step B9) into the PR body.

## Milestone

**M1 — Public Prose, read-only** (PRD §5 line 185: "ODM reads (models,
scopes, finds …)"; epic #18). The pulling need is named in ADR 0013 "The
Prose need (M1)": every public page is load-then-render over `Post.live`
(`post/publishable.rb:5`); the layout reads `Page.navigation` and
`SiteSetting` on every request (ledger row 13); authors pages read
`Identity.authors` (`authors_controller.rb`). It is the next unticked box
in `docs/issues/m1/README.md` (line 110, `- [ ] #121 — port-public-models`)
and the dependency of #122–#126.

## ADR Coverage

- **ADR 0013** (accepted 2026-09-25) covers the whole model surface the
  port writes: §1 `@Model`/`@Embedded`, §3 predicates and scopes as
  computed statics, §4 terminals (`first`, `find`, `all`), §5 plain-id
  relations with hand-written accessors, §6 embedded documents held
  non-optionally (`typography`, `colors`) and arrays of embedded values
  "stored but not path-queryable" (`tableOfContents`), §7 timestamps by
  name, §8 `static var indexes` + `app.cumulus.models`, **§11
  `insert(on:)` / `insert(_:on:)`** (Phase A's gap — covered, no
  `/design-api`), §12 `ObjectID` as the one driver type apps see.
- **ADR 0016** covers the text index: `.text(\.title, \.subtitle,
  \.bodyPlain, weights: [\.title: 10, \.subtitle: 5])` is its §1 example
  (`docs/adr/0016-text-search.md:43`).
- **No new app-developer-facing API** is introduced by the port itself:
  `SiteSettingMissing` is an app-side error struct in prose-swift, not a
  framework type. The gap's typed insert error is framework API, but it is
  the error ADR 0013 §11's write implies and CLAUDE.md's "errors are
  typed structs" requires — covered.
- **#139** (open, `needs-adr`: `Predicate`/`SortOrder` ambiguous with
  Foundation in Vapor-importing files) does **not** bite: model files
  import `CumulusData` and `CumulusView` only, never `Vapor`; the test
  files import `Vapor` but spell neither type (leading-dot factories and
  `.descending` resolve). Do not write a helper taking `Predicate<Post>`
  in a Vapor-importing file until #139 lands.

Nothing here is missing ADR coverage. ADR 0013 was written for this
issue; the only surprise is that one of its decisions (§11) was never
implemented.

## Files to Touch

### Phase A — cumulus, the gap PR (its own branch, issue, and PR)

- `Sources/CumulusData/Model+Insert.swift` — new: `extension Model {
  public func insert(on db: Database) async throws; public static func
  insert(_ models: [Self], on db: Database) async throws }` via
  `db.mongo[Self.collection].insertEncoded` / `insertManyEncoded`,
  inspecting `writeErrors` on the reply; `///` docs with the Rails
  analogue (`create!` / `insert_all`) and the ADR 0013 §11 divergence
  (no validations, no callbacks, timestamps carried as given — M1).
- `Sources/CumulusData/InsertFailed.swift` (or inside `ModelNotFound.swift`'s
  sibling style) — new typed error `InsertFailed<M>` (model name, the
  server's `code` and `errmsg` per failed document as plain `Int`/`String`,
  no driver types), `Error & Sendable & CustomStringConvertible`.
- `Tests/CumulusDataTests/InsertIntegrationTests.swift` — new,
  Mongo-gated, private model in a `.serialized` suite on its own
  collection (sole-writer rule): round trip one and many; duplicate `_id`
  surfaces `InsertFailed` carrying code 11000; an empty array is a no-op
  (`insertMany([])` would be a server error — guard it).
- `Tests/CumulusDataTests/DriverBoundaryTests.swift` — no change expected;
  run it to prove the new error leaks no driver type.
- `docs/issues/m1/README.md` — add a follow-up box under "Follow-ups
  filed during M1" for the gap issue (`- [ ] #<gap> — Gap: insert(on:)
  per ADR 0013 §11 (follow-up from #121)`), ticked in the gap's own PR.
- `.claude/skills/cumulus-conventions/SKILL.md` — already says "M1 writes
  are `insert(on:)` only" (line 272); verify, no edit expected.

### Phase B — prose-swift (commits on a branch there, PR there)

- `Package.swift` — `AppTests` gains `.product(name: "Cumulus", package:
  "cumulus")` so test files can `import CumulusData` (the template's test
  target lists only `App` and `VaporTesting`).
- `app/models/Post.swift` — new: `Post` (+ nested `Status`, `Visibility`),
  `@Embedded TOCEntry`, indexes, `live`, `byPublicationDate`, `category`,
  `tags`, `seoDescription`.
- `app/models/Category.swift` — new: `Category`, `Index(\.slug, unique:
  true)`, `ordered`.
- `app/models/Tag.swift` — new: `Tag`, `Index(\.slug, unique: true)`.
- `app/models/Identity.swift` — new: `Identity`, `Index(\.handle, unique:
  true, sparse: true)`, `authors`.
- `app/models/Page.swift` — new: `Page` (+ nested `Status`), indexes,
  `live`, `navigation`, `seoDescription`.
- `app/models/SiteSetting.swift` — new: `SiteSetting` (+ nested
  `ThemeMode`), `@Embedded Typography`, `@Embedded Colors`,
  `single(on:)`, `SiteSettingMissing`.
- `app/models/Note.swift` — delete (the template's example; nothing
  references it — `grep -rn Note app Tests` shows only the file itself
  and `configure.swift` once the models line is rewritten).
- `app/config/configure.swift` — add the template's `app.cumulus.models`
  line listing the six models, after `connect()`; keep everything else.
- `Tests/AppTests/Support/TestDatabase.swift` — new: the Mongo
  reachability gate (`Application.make(.testing)` →
  `app.cumulus.database.connect()` → shutdown → `Bool`), used as
  `.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
  TestDatabase.isReachable() }`.
- `Tests/AppTests/ModelDeclarationTests.swift` — new, database-free:
  index names/descriptions, scope filter/sort shapes via `description`,
  `seoDescription` branches, enum spellings.
- `Tests/AppTests/ScopeTests.swift` — new, Mongo-gated: the four scope
  matrices and `single(on:)`.

### Phase C — cumulus, this issue's PR

- `docs/issues/m1/README.md` — tick line 110 (`#121`). Tick only.
- `docs/plans/issue-121.md` — this file.

Nothing under `Sources/cumulus/AppTemplate` changes (the template already
has the models line); nothing in `CumulusFixtures`; no goldens.

## Order of Operations

Absolute paths. `FSV=/Users/nicholaswatson/Projects/full-stack-vapor`.

### Phase A — the `insert(on:)` gap (cumulus)

A1. `git fetch origin` in this worktree; confirm 0/0 against
    `origin/master` (rebase if not).

A2. File the gap: `gh issue create --title "Gap: Model.insert(on:) and
    insert(_:on:) per ADR 0013 §11 — the port's tests and the importer
    cannot write" --label kind:gap,area:odm` with a body that names
    `app/models/post/publishable.rb:5` + this issue's scope-matrix
    criterion as the pulling need, quotes ADR 0013 §11, states #104's
    deferral (plan line 276), and records the MongoKitten `ok: 1 +
    writeErrors` fact above as a requirement (typed error on duplicate
    key, no driver types in it). No `needs-adr`.

A3. Implement on a branch for that issue:
    `Model+Insert.swift` — `insert(on:)` encodes `self` with the macro's
    `encode(to:)` (so `id` lands as `_id` and `nil` optionals are absent);
    `insert(_:on:)` returns early on `[]`; both read
    `reply.writeErrors`, and when non-empty throw `InsertFailed<Self>`
    with each error's `index`, `code`, `errmsg` (MongoKitten's
    `MongoWriteError` fields — copy the values, drop the type).
    Document: inserts nothing twice (a second insert of the same `id` is
    a duplicate key), no timestamps written (ADR 0013 §7), no validation
    (M2).

A4. `InsertIntegrationTests` per Files to Touch; gate with
    `TestDatabase.isReachable()`; sole writer on a private collection.

A5. `bin/check`; run `swift test --filter DriverBoundaryTests` and
    `--filter InsertIntegrationTests` ≥ 10 times in a loop (parallel
    suites); container probe not needed (no platform-sensitive code).
    Tick the gap's follow-up box in the ledger in the same PR. Open the
    PR; merge; then `git -C $FSV/cumulus pull --ff-only` so the **main
    checkout** (the port's `../cumulus`) carries it.

### Phase B — the port (prose-swift)

B1. In `$FSV/prose-swift`: `git status --porcelain` empty, on `master`;
    `git -C $FSV/cumulus rev-parse HEAD` = `origin/master` and includes
    Phase A's merge (grep `func insert(on` in
    `$FSV/cumulus/Sources/CumulusData/Model+Insert.swift`). Branch
    `port/public-models`.

B2. `Package.swift`: add `.product(name: "Cumulus", package: "cumulus")`
    to `AppTests`' dependencies. `swift build --build-tests` still passes
    (lockfile unchanged — same package).

B3. Port in dependency order, one file per model, each followed by
    `swift build`; the gap census for all six was done in this plan
    (`/port <file> survey` would report CLEAR once Phase A is merged;
    running it again is optional). Every model file begins
    `import CumulusData` (+ `import CumulusView` where `SafeHTML` appears
    — nothing re-exports it; `ModelMacroTests.swift` does the same) and
    `import Foundation` for `Date`. Conform each struct to `Equatable`
    (ADR's example does; the round-trip test compares). Spellings:

    ```swift
    // Category.swift — category.rb, structure.sql:24
    @Model("categories")
    struct Category: Equatable {
        var id: ObjectID
        var name: String
        var slug: String
        var description: String?
        var position: Int = 0
        var createdAt: Date
        var updatedAt: Date
        static var indexes: [Index<Category>] { [Index(\.slug, unique: true)] }
        /// Rails: `scope :ordered` (category.rb:10).
        static var ordered: Query<Category> { Category.sort(\.position) }
    }
    // Tag.swift — tag.rb, structure.sql:26: id, name, slug, createdAt, updatedAt; slug unique.

    // Identity.swift — identity.rb + identity/{handleable,profileable}.rb, structure.sql:45
    @Model("identities")
    struct Identity: Equatable {
        var id: ObjectID
        var name: String
        var handle: String?
        var bioHTML: SafeHTML?          // `bio` markdown, rendered at export (#122)
        var websiteURL: String?
        var twitterHandle: String?
        var githubHandle: String?
        var avatarPath: String?         // has_one_attached :avatar → /uploads/… (#122)
        var isAuthor: Bool = false      // `users` collapsed: true iff a User row pointed here
        var createdAt: Date
        var updatedAt: Date
        static var indexes: [Index<Identity>] { [Index(\.handle, unique: true, sparse: true)] }
        /// Rails: `Identity.authors.with_handle` as every public caller chains it
        /// (profileable.rb:14–15, authors_controller.rb:5,9): `where.not(handle: [nil, ""])`.
        static var authors: Query<Identity> {
            Identity.where(\.isAuthor == true, \.handle != nil, \.handle != "")
        }
    }

    // Page.swift — page.rb + page/{publishable,navigable}.rb, structure.sql:155
    @Model("pages")
    struct Page: Equatable {
        var id: ObjectID
        var title: String
        var slug: String
        var status: Status = .draft
        var metaDescription: String?
        var showInNavigation: Bool = false
        var position: Int = 0
        var publishedAt: Date?
        var bodyHTML: SafeHTML
        var bodyPlain: String           // for seoDescription (page.rb:24); exported with content_html (#122)
        var authorID: ObjectID
        var createdAt: Date
        var updatedAt: Date
        enum Status: String, Codable, Sendable { case draft, published }
        static var indexes: [Index<Page>] {
            [Index(\.slug, unique: true), Index(\.status, \.publishedAt)]   // mirrors index_pages_on_slug/status
        }
        /// Rails: page/publishable.rb:5.
        static var live: Query<Page> { Page.where(\.status == .published, \.publishedAt <= .now) }
        /// Rails: page/navigable.rb:5.
        static var navigation: Query<Page> {
            live.where(\.showInNavigation == true).sort(\.position).sort(\.title)
        }
        var seoDescription: String { … metaDescription (non-empty) else String(bodyPlain.prefix(155)) }
    }

    // Post.swift — post.rb + post/{publishable,accessible,searchable}.rb, structure.sql:221
    // Fields exactly as the issue's sketch (title, subtitle, slug, status, visibility, publishedAt,
    // featured, readingTimeMinutes, lovesCount, metaDescription, showTOC, bodyHTML, bodyPlain,
    // tableOfContents: [TOCEntry] = [], featuredImagePath, categoryID, tagIDs, authorID,
    // createdAt, updatedAt), plus:
    static var indexes: [Index<Post>] {
        [
            Index(\.slug, unique: true), Index(\.status, \.publishedAt),
            Index(\.categoryID), Index(\.authorID),
            .text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5]),   // ADR 0016 §1
        ]
    }
    static var live: Query<Post> { Post.where(.in(\.status, [.published, .scheduled]), \.publishedAt <= .now) }
    static var byPublicationDate: Query<Post> { live.sort(\.publishedAt, .descending) }
    var category: Query<Category> { Category.where(\.id == categoryID) }
    var tags: Query<Tag> { Tag.where(.in(\.id, tagIDs)) }
    /// Rails: post.rb:30 — `.presence` at each step, so an empty string falls through.
    var seoDescription: String {
        if let metaDescription, !metaDescription.isEmpty { return metaDescription }
        if let subtitle, !subtitle.isEmpty { return subtitle }
        return String(bodyPlain.prefix(155))
    }
    @Embedded struct TOCEntry: Equatable { var level: Int; var text: String; var anchor: String }

    // SiteSetting.swift — site_setting.rb + site_setting/{typography,appearance,dark_theme}.rb, structure.sql:76
    @Model("site_settings")
    struct SiteSetting: Equatable {
        var id: ObjectID
        var name: String = "Prose"                 // site_name
        var description: String = ""               // site_description
        var themeMode: ThemeMode = .visitorChoice
        var typography: Typography = Typography()
        var colors: Colors = Colors()
        var blockCrawlers: Bool = false
        var defaultOGImagePath: String?            // has_one_attached :default_og_image (#122)
        var createdAt: Date
        var updatedAt: Date
        enum ThemeMode: String, Codable, Sendable { case light, dark, visitorChoice }
        /// Rails: `SiteSetting.current` (site_setting.rb:17) without its `first_or_create!` —
        /// M1 never writes on a read; the importer seeds the one document.
        static func single(on db: Database) async throws -> SiteSetting {
            guard let settings = try await first(on: db) else { throw SiteSettingMissing() }
            return settings
        }
    }
    struct SiteSettingMissing: Error, CustomStringConvertible { … "site_settings is empty: run `prose import` (#122)" }
    @Embedded struct Typography: Equatable {       // structure.sql:76 defaults
        var headingFont = "Playfair Display"; var subtitleFont = "Source Serif 4"; var bodyFont = "Source Serif 4"
        var headingFontSize = 2.25; var subtitleFontSize = 1.25; var bodyFontSize = 1.13
    }
    @Embedded struct Colors: Equatable {
        var background = "cream"; var darkTheme = "midnight"
        var darkBackground = "#1a1a2e"; var darkText = "#e0def4"; var darkAccent = "#7ba4cc"
    }
    ```

    Macro constraints to respect (`StoredProperties.swift`): every stored
    property has a type annotation **or** a string/integer/float/Boolean
    literal initializer — `var status: Status = .draft` and
    `var tableOfContents: [TOCEntry] = []` are annotated, fine; `var x =
    .draft` or `var x = []` is refused. `var typography: Typography =
    Typography()` needs the annotation (not a literal). No `let`, no
    multi-binding `var a, b: Int`. The `@Embedded` structs need no
    explicit memberwise defaults beyond the literals.

B4. `app/config/configure.swift`: after `connect()`, add
    ```swift
    // Every model with indexes goes here; `cumulus db prepare` creates
    // them.
    app.cumulus.models = [Post.self, Category.self, Tag.self, Identity.self, Page.self, SiteSetting.self]
    ```
    (the template's comment verbatim; registration order is the
    `db prepare` output order). Delete `app/models/Note.swift`.
    `swift build` — the three existing tests must still pass.

B5. `Tests/AppTests/Support/TestDatabase.swift` — the gate (≈15 lines):
    make `Application(.testing)` via `Application.make(.testing)`, `try?
    await app.cumulus.database.connect()` (in `.testing` this resolves
    `CUMULUS_TEST_MONGO_URL`, else `mongodb://localhost:27017/prose_swift_test`
    from the cwd name — `swift test` runs from the package root), `try?
    await app.asyncShutdown()`, return whether connect succeeded. Document
    that it mirrors cumulus's `CumulusTesting.TestDatabase`, which is not
    a product (see Non-Goals for the follow-up).

B6. `ModelDeclarationTests.swift` and `ScopeTests.swift` per Test
    Strategy. Seeding uses Phase A's `insert(on:)` on
    `app.cumulus.database.current!` inside `withApp(configure:
    configure)`; every seeded document has a fresh `ObjectID()` and a
    per-run slug/handle (`"live-\(UUID().uuidString.lowercased())"`), and
    every assertion is scoped with `.where(.in(\.id, seededIDs))` so
    documents left by earlier runs (there is no delete API in M1) cannot
    change a verdict.

B7. `bin/check` (lint, build with tests, test) with MongoDB running
    (`mongosh --quiet --eval 'db.runCommand({ping:1}).ok'` → `1`), then
    once more with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/prose_swift_test`
    to see the new suites **skip** while the three template tests fail as
    they always did (they boot through `configure`; not this issue's to
    gate). Loop `swift test --skip-build --filter ScopeTests` ≥ 10 times.

B8. Commit on the branch; body names the cumulus SHA the port now builds
    against and the gap issue number; message "Port the six public
    models with live scopes and indexes (cumulus #121)".

B9. Hand-run the index creation and capture the output for the PR:
    ```bash
    CUMULUS_BIN="$(swift build --package-path $FSV/cumulus --product cumulus --show-bin-path)/cumulus"
    swift build --package-path $FSV/cumulus --product cumulus
    "$CUMULUS_BIN" db prepare $FSV/prose-swift
    "$CUMULUS_BIN" db prepare $FSV/prose-swift --check; echo "exit $?"   # second run: nothing to do, exit 0
    ```
    (`cumulus db prepare` builds the app — a cold build is a few minutes —
    then runs `App db prepare` in the app directory, against
    `prose_swift_development`.) Expected `create` lines, in registration
    order, per `docs/cli/db-prepare-output.md` (verb padded to eleven
    columns, two spaces before the definition):
    ```
    create     posts.slug_1  { slug: 1 } unique
    create     posts.status_1_publishedAt_1  { status: 1, publishedAt: 1 }
    create     posts.categoryID_1  { categoryID: 1 }
    create     posts.authorID_1  { authorID: 1 }
    create     posts.title_text_subtitle_text_bodyPlain_text  text { bodyPlain: 1, subtitle: 5, title: 10 } in english
    create     categories.slug_1  { slug: 1 } unique
    create     tags.slug_1  { slug: 1 } unique
    create     identities.handle_1  { handle: 1 } unique sparse
    create     pages.slug_1  { slug: 1 } unique
    create     pages.status_1_publishedAt_1  { status: 1, publishedAt: 1 }
    ```
    followed by the summary line; `site_settings` prints nothing (no
    indexes). Ten indexes, matching criterion 1's list (unique slug ×4,
    unique sparse handle, `status+publishedAt`, the text index). Paste
    both runs' output into the prose-swift PR body. If a line differs,
    the declaration is wrong, not the tool — fix the model.

B10. Open the prose-swift PR (default branch `master`); merge.

### Phase C — cumulus bookkeeping

C1. On this issue's automation branch: tick ledger line 110; commit this
    plan if not already committed; PR body links the gap issue (A2), the
    prose-swift PR, and the `db prepare` output; `bin/check` result
    stated. No source changes in this PR.

## Test Strategy

**Phase A (cumulus, Swift Testing, real Mongo, skips cleanly):**

- `@Suite("Insert integration", .serialized) struct InsertIntegrationTests`
  on a private `@Model("insert_probe")` — `insertsOneAndReadsItBack`
  (`insert(on:)` then `find(\.id, …)` equals the value; `nil` optional
  absent on the wire is #102's, not re-pinned), `insertsManyInOrder`,
  `emptyArrayIsANoOp` (no round trip; a closed handle is not required —
  just assert no throw), `duplicateIDThrowsInsertFailed` (`#expect(throws:
  InsertFailed<Probe>.self)`, and the error's description contains
  `E11000` and the model name). Gate:
  `.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await
  TestDatabase.isReachable() }`.
- `DriverBoundaryTests` unchanged and green — proves `InsertFailed` and
  the new methods leak no driver type.
- No goldens, no generator tests, no existing test changes.

**Phase B (prose-swift `AppTests`, Swift Testing):**

- `@Suite("Model declarations") struct ModelDeclarationTests` — no
  database, no gate:
  - `indexesMatchTheRailsSchema`: `Post.indexes.map(\.name)` ==
    `["slug_1", "status_1_publishedAt_1", "categoryID_1", "authorID_1",
    "title_text_subtitle_text_bodyPlain_text"]`; `Post.indexes[0].unique`;
    `Identity.indexes.map(\.description)` == `["{ handle: 1 } unique sparse"]`;
    `Category`/`Tag`/`Page` slug indexes unique; `SiteSetting.indexes`
    empty. (This is the "`db prepare` index list" test; creation is
    cumulus's `IndexIntegrationTests`' and step B9's.)
  - `liveFiltersStatusAndDate`: `Post.live.description` contains
    `"$in"`, `"published"`, `"scheduled"`, `"$lte"`; `Page.live.description`
    contains `"published"` and `"$lte"`.
  - `navigationSortsByPositionThenTitle`: `Page.navigation.description`
    contains `sort: ["position": 1, "title": 1]`-shaped text (pin the
    substring `"position": 1, "title": 1` as `Query.description` prints
    it; run once to copy the exact rendering).
  - `authorsExcludesMissingAndEmptyHandles` (shape): description contains
    `"$ne"` twice and `"isAuthor": true`.
  - `seoDescriptionFallsThroughBlankValues`: four `Post` values — meta
    set; meta `""` + subtitle set; both `nil`; both `""` with a 200-char
    body → 155 chars.
  - `categoryAccessorMatchesNothingForNil`: `Post(categoryID: nil).category.description`
    contains `"$in": []`.
- `@Suite("Scopes against MongoDB") struct ScopeTests` — each test gated
  by the B5 trait, each inside `withApp(configure: configure)`, seeding
  via `insert(_:on:)` on `app.cumulus.database.current!`:
  - `postLiveMatchesTheRailsPredicate` (criterion 2): five posts —
    published/−1 h, published/+1 h, scheduled/−1 h, scheduled/+1 h,
    draft/−1 h — `Post.live.where(.in(\.id, ids)).all(on:)` returns
    exactly the published-past and scheduled-past ids (compare `Set`);
    `Post.byPublicationDate.where(.in(\.id, ids)).all(on:)` returns them
    newest first (give the two live posts distinct past dates).
  - `pageNavigationIsLiveNavOrderedByPositionThenTitle` (criterion 3):
    six pages — (pos 2, "B", live, nav), (pos 1, "Z", live, nav), (pos 1,
    "A", live, nav), (pos 0, live, no nav), (pos 0, draft, nav), (pos 0,
    published/+1 h, nav) → ids in order `[A, Z, B]`.
  - `identityAuthorsRequiresANonEmptyHandle` (criterion 4): four
    identities — author+handle, author+nil, author+`""`, non-author+handle
    → exactly the first.
  - `siteSettingSingleThrowsWhenEmpty` (criterion 5): `#expect(throws:
    SiteSettingMissing.self) { try await SiteSetting.single(on: db) }`
    and `SiteSetting.count(on: db) == 0` afterwards (no write-on-read).
    Precondition documented in the test: nothing in `AppTests` seeds
    `site_settings`; the test database is `prose_swift_test`.
  - `postRoundTripsEveryField`: a fully populated `Post` (three
    `TOCEntry`s, tags, `SafeHTML` body, whole-second dates — BSON is
    ms-precision) inserted then `find(\.id, …)` `==` the original.
- Existing tests: the three template `AppTests` cases are untouched and
  must stay green with Mongo present. No cumulus test or golden changes
  in Phase B or C.
- Verification runs: B7's loop (parallel suites, shared `posts` etc. —
  every test scopes by its own ids so parallelism is safe), the
  refused-port skip run, and B9's `db prepare` transcript.

## Non-Goals

- **Anything M2+ in the Rails files:** validations (`validates`,
  `RESERVED_SLUGS`, handle format/length), `before_validation
  generate_slug`, `before_save calculate_reading_time` /
  `update_body_plain`, `publish!`/`schedule!`/`revert_to_draft!`,
  `ready_to_publish`, `normalizes`, `has_rich_text`, `has_one_attached`,
  `encrypts`. `readingTimeMinutes`, `bodyPlain`, `tableOfContents` and
  `bioHTML` are imported values (#122) until M2 recomputes on save.
- **Queries that belong to the page that uses them:** `related_posts`,
  `previous_post`, `next_post` (`post/discoverable.rb`) → #124;
  `search` → #124 via `Query.text`; per-author counts → #125.
- **Model helpers the views read:** `Identity.twitter_url`/`github_url`/
  `has_social_links?`/`has_profile?` → #125; `SiteSetting.background_hex`,
  `dark_*_hex`, `google_fonts_url`, `font_family_value` → #123. They are
  one-liners; add them where the page lands, not speculatively here.
- **Dropped, not deferred:** `locale` and every AI/email/Stripe/payments
  column of `site_settings` (CLAUDE.md: no i18n; admin/M3+), `settings`
  JSON on identities, `users`/sessions/passkeys, `post_tags` as a
  collection (it is `tagIDs`), comments/loves/views/versions/chats.
- **No delete/update/save API** — ADR 0013 §11 says writes in M1 are
  insert only; the test strategy works within that. Do not add `delete`
  "for cleanup".
- **Do not catch prose-swift up with the rest of the template** (routes
  DSL, `app.assets.configure`, importmap, Dockerfile/compose,
  `HealthController`, `Entrypoint` exit path, `bin/docker-entrypoint`,
  `vendor/`). #123 pulls the view/asset half, #127 the deploy half. Only
  the `app.cumulus.models` line is this issue's.
- **Do not make `CumulusTesting` a product or add a wipe helper** here.
  If the hand-rolled gate in B5 grates, file a `kind:chore` ("expose
  CumulusTesting as a product for generated apps' tests") — separate
  issue, separate ADR question about what test support an app sees.
- **Do not fix #139** or work around it by renaming anything.
- **Do not regenerate prose-swift**, do not `import MongoKitten` anywhere
  in it, do not add MongoKitten to its manifest.
- **Do not seed development data** or run the importer; `db prepare` in
  B9 creates indexes only.
- **Do not index `name` on categories/tags** or add `Index(\.publishedAt)`
  alone; the issue's list plus the Page mirror is the set.
- **Do not add `Equatable`-driven `Hashable`/`Identifiable`** or an
  `ID<M>` phantom type (ADR 0013 §5 rejected it).

## Risks

- **Phase A sequencing.** The port cannot build its tests until the gap
  is merged into the *main* checkout; a stale main checkout (worktree
  only) silently builds against the old framework and the test files fail
  to compile with "no member insert". B1's grep is the guard.
- **Duplicate-key silence.** MongoKitten returns `ok: 1` with
  `writeErrors` on E11000 and does not throw; if Phase A forgets to
  inspect the reply, `duplicateIDThrowsInsertFailed` catches it — do not
  drop that test.
- **No delete API ⇒ test data accumulates** in `prose_swift_test`. Every
  assertion is id-scoped and every slug/handle is per-run unique, so
  correctness holds; the `site_settings`-empty test is the one that
  depends on *absence* and is safe only while no test seeds that
  collection. State that in the test and in the PR body; the importer's
  `--replace` (#122) and a future wipe helper are the real fix.
- **`SafeHTML` needs `import CumulusView`** in model files; the ADR
  example elides it and the template's `Note.swift` has none. Forgetting
  it is a compile error, not a silent one.
- **`seoDescription` divergence from the issue text** (`.presence`
  semantics) and **`authors` divergence** (`!= nil, != ""` instead of
  `.exists`) — both are the Rails behaviour, both spelled by framework
  docs; name them in the PR body so the reviewer does not read them as
  drift.
- **Field names are #122's contract.** `anchor` on `TOCEntry`, `name`/
  `description` on `SiteSetting` (not `siteName`), `isAuthor`, `bioHTML`,
  `avatarPath`, `featuredImagePath`, `defaultOGImagePath`, enum case
  names as stored values. List them in the PR body under "for #122".
- **Macro build cost** on the port: six models + three embedded types in
  one target; #110 measured ≈ +0–3 s clean with prebuilt swift-syntax.
  Linux is not probed here (no platform-sensitive code), but the port's
  own CI (`.github/workflows/ci.yml`) is live on push if a remote exists
  — it does not today.
- **Mongo gate is hand-rolled** in the port; `Application.make(.testing)`
  + `connect()` fails in ≈0.01 s against a refusing port but waits NIO's
  10 s against an unroutable host (`CUMULUS_TEST_MONGO_URL` pointing at a
  dead remote) — same bound as the framework's helper.
- **`Date.now` is evaluated per scope access** (computed static) — a test
  that builds `Post.live` and then seeds "now ± 1 h" has an hour of slack;
  do not seed within seconds of now.

## Complexity Assessment

**medium** — agrees with the label. The port itself is mechanical
transcription of six small Rails files into ADR 0013 spellings plus a
scope matrix; the extra cost is the prerequisite gap PR (`insert(on:)` +
typed error + an integration suite, low on its own) and the three-phase,
two-repository sequencing with no delete API for test hygiene.
