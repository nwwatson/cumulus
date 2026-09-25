---
title: "Design: the ODM surface — @Model, typed queries, scopes, relations, indexes, aggregation, database access (ADR 0013)"
labels: [complexity:high, area:odm, area:core, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M1. Every public Prose page is load-then-render, and today `CumulusData` is
one protocol with a collection name (`Sources/CumulusData/Model.swift`).
ADR 0001 settles *that* the ODM is ours on MongoKitten; nothing settles
*what it looks like*. PRD §4.1 sketches the surface, and the epic's first
five seeds (`@Model`, query builder, aggregation, `@Embedded`/`@References`/
`@Timestamps`, index migrations) plus `req.db` from ADR 0006's Prose example
all read from that sketch. Implemented independently they will drift — the
M0 slot lesson (draft m0/02) at five times the size. One record settles the
surface; the implementation issues (02, 04–08) cite it.

The concrete pulls, from `prose-rails` (paths relative to that repo):

- `app/models/post/publishable.rb:5` — `live` is `status IN (published,
  scheduled) AND published_at <= now`, the predicate behind every page.
- `app/controllers/posts_controller.rb:6–23` — offset pagination
  (`offset`, `limit`, `exists?`), `includes(:user, :category)`, a featured
  post excluded by id.
- `app/models/post/discoverable.rb:21–32` — related posts ranked by
  `COUNT(shared tags)`: an aggregation.
- `app/models/post.rb:11–21` — `belongs_to :category`, `has_many :tags,
  through:`, `belongs_to :user` → `identity`: references and their loading.
- `db/structure.sql:228–232` — unique slug indexes on posts, categories,
  tags, pages; unique handle on identities.
- `app/models/identity.rb` `settings` json; `site_settings` typography /
  dark-theme column groups — embedded documents.

## App-developer API
What the port writes. The ADR must settle every line of this, or say why a
line is different:

```swift
@Model("posts")
struct Post {
  @ID var id: ObjectID
  var title: String
  var subtitle: String?
  var slug: String
  var status: Status = .draft
  var visibility: Visibility = .public
  var publishedAt: Date?
  var featured: Bool = false
  var readingTimeMinutes: Int = 0
  var metaDescription: String?
  var bodyHTML: SafeHTML                 // imported, already rendered (22)
  var bodyPlain: String                  // for text search + reading time
  @References(Category.self) var categoryID: ObjectID?
  @References(Tag.self) var tagIDs: [ObjectID]
  @References(Identity.self) var authorID: ObjectID
  @Timestamps var timestamps

  enum Status: String, Codable { case draft, scheduled, published }

  static var indexes: [Index] {
    Index(\.slug, unique: true)
    Index(\.status, \.publishedAt)
  }

  /// Rails: `scope :live` (post/publishable.rb:5)
  static var live: Query<Post> {
    `where`(\.status.in([.published, .scheduled]), \.publishedAt <= .now)
  }
  static var byPublicationDate: Query<Post> { live.sort(\.publishedAt, .descending) }
}

// In a controller (ADR 0006 shape; `req.db` per its Prose example)
let post  = try await Post.live.find(\.slug, slug, on: req.db)       // throws NotFound → 404
let posts = try await Post.byPublicationDate.skip(offset).limit(10).all(on: req.db)
let more  = try await Post.byPublicationDate.skip(offset + 10).exists(on: req.db)
let count = try await Post.live.where(\.authorID == author.id).count(on: req.db)
let tags  = try await post.tags.all(on: req.db)                        // @References loader
```

Decisions the ADR must make, each with the rejected alternative named:

1. **Macro or registry.** `@Model` as a Swift macro needs `swift-syntax` as
   a package dependency — CLAUDE.md: "Adding a dependency requires an ADR",
   and PRD §6 names macro build cost as a risk. The alternative is a
   hand-written field registry (`static let fields = Fields { Field(\.title,
   "title") … }`) with no macro and no new dependency, at the cost of one
   line per field per model. Price both honestly: build time (draft 10
   measures it), what the macro can generate that a registry cannot
   (Codable + KeyPath→path + dirty storage from one declaration), and the
   error experience when they disagree. "More magic than it's worth" is a
   valid verdict for the macro.
2. **KeyPath → BSON path** for nested and embedded fields, arrays, optionals.
3. **Predicate operators** (`==`, `!=`, `<`, `<=`, `>`, `>=`, `.in`,
   `.contains` for arrays, `.exists`), `and`/`or` composition, and what
   `Query<M>` is (a value; composable; `Sendable`).
4. **Terminal operations**: `all`, `first`, `find` (throws a typed not-found
   error a controller maps to 404), `count`, `exists`, plus `skip`/`limit`/
   `sort`. `find(\.slug, value)` vs `find(slug:)` — a KeyPath is the only
   thing the compiler can check.
5. **Relations**: `@References` stores ids; how the loaded side is reached
   (`post.tags.all(on:)`), and whether an eager `including(\.category)` is
   in M1 or the port batches by hand (`Category.where(\.id.in(ids))`).
   Prose has three N+1s the port must not reproduce.
6. **Embedded**: `@Embedded` = nested Codable struct with its own KeyPaths
   reachable from the parent (`\.seo.title`).
7. **Timestamps**: set by the framework on insert/save; readable as
   `post.timestamps.createdAt`.
8. **Indexes**: the declaration type, and that `cumulus db prepare` (06) is
   the only thing that creates them.
9. **Aggregation**: `Post.aggregate(on:) { Match(…); Group(by:) { … } }` —
   stage set for M1 is `$match`, `$group`, `$sort`, `$limit`, `$project`
   (07); decoding into a typed result struct.
10. **Database access**: `req.db` (ADR 0006's example) vs `@Inject var db`
    (PRD §4.3). One of them, and how the app's boot connects (03).
11. **Writes in M1**: the importer (22) inserts whole documents. `save()`
    with dirty-tracked `$set` is M2 (PRD §5); the ADR names `insert(on:)`
    as the M1 write and the dirty-tracking *storage* the macro must reserve.
12. **MongoKitten leakage**: `public typealias Database = MongoDatabase`
    already exports the driver type to apps. The ADR states which
    MongoKitten types may appear in CumulusData's public API (draft 09).

## Rails analogue / deliberate divergence
ActiveRecord: `scope`, `where`, `find_by!`, `includes`, `belongs_to`,
`has_many :through`, `add_index`. Divergences, all compile-time: models are
structs (value semantics; no identity map); queries are KeyPath-typed so a
renamed field breaks every query and template at build time; scopes are
static `Query` values, composable without `merge`; relations store ids and
load explicitly — there is no lazy `post.category` that hides a query;
embedded documents are first-class where Rails would join.

## Acceptance Criteria
- [x] `docs/adr/0013-odm-surface.md` is accepted and settles decisions
      1–12 above, each with its rejected alternative and the reason.
      (Numbered 0013: 0009–0012 were taken by the parallel design issues.)
- [x] The ADR contains the `Post` declaration and controller usage above
      (or its corrected form) as the canonical example, and the generated
      or hand-written Swift it expands to for one model.
- [x] Decision 1 records a measured build-time cost (from a spike, before
      the ADR is accepted) of adding `swift-syntax` to a clean build of the
      generated app on this machine, and the verdict cites it.
- [x] If the verdict is a macro, CLAUDE.md's "The dependency graph
      stays" line is updated in the same PR, and draft 10 (build-cost
      risk) is unblocked. *Amended:* `Package.swift` gains `swift-syntax`
      with the `CumulusDataMacros` target in #102 — a declared package
      dependency no target uses is a SwiftPM manifest warning.
- [x] Drafts 02, 04, 05, 06, 07 have `needs-adr` removed, cite the ADR,
      and their acceptance criteria name the chosen spellings — 05 and 07
      close instead (ADR 0013 §5, §7, §9).
- [x] `.claude/skills/cumulus-conventions` "ODM idioms" is rewritten to
      match the ADR — it currently states `Post.where(\.status ==
      .published)` and `@Model("collection")` as fact.
- [x] `Sources/CumulusFixtures/Models/Note.swift` is rewritten in the
      chosen form as the fixture's live example (README growth rule).
      *Amended:* moved to #102 — a `@Model` `Note` cannot compile before
      the macro exists, and this issue writes no implementation.

## Tests
None — design issue. Its outputs are the ADR, the spike measurement, and
the fixture `Note` in the agreed form; 02–08 carry the tests.

## Out of scope
Implementation. Validations and callbacks (M2, PRD §5). `save()` partial
updates and dirty-tracking *behaviour* (M2). Data migrations (`db/migrate`;
nothing in M1 needs one — the importer replaces it). Transactions (PRD §8
Q4). `cumulus g model` (no M1 pull; the port hand-writes six models).
