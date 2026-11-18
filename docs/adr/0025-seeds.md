# 0025 — Seeds: a compiled `app.cumulus.seeds` function, `Query.firstOrInsert`, and `db seed` that refuses production

**Status:** accepted · 2026-11-18 · extends 0013 §3 and §11 (supersedes neither)

Issue #127. M1's acceptance is that prose-swift serves *seeded development
content* read-only in its production-shaped deployment (PRD §5, rescoped in
#193). The Rails Prose database has no content to export, so the importer
(#122) has nothing to load, and without seeds the M1 demo and `cumulus dev`
both serve empty pages. The data set lives in Swift rather than in the
importer's JSONL format because the importer is deleted at cutover and the
development data must outlive it.

## The canonical example

```swift
// prose-swift: app/config/seeds.swift
import CumulusData
import Foundation
import Vapor

/// The development data set. Rails analogue: `db/seeds.rb`.
@Sendable func seeds(_ app: Application, _ db: Database) async throws {
    let ada = try await Identity.where(\.handle == "ada").firstOrInsert(on: db) {
        Identity(handle: "ada", name: "Ada Example", isAuthor: true, bioHTML: "<p>…</p>")
    }
    let swift = try await Category.where(\.slug == "swift").firstOrInsert(on: db) {
        Category(name: "Swift", slug: "swift")
    }
    for post in DevPosts.all(author: ada, category: swift, now: Date()) {
        _ = try await Post.where(\.slug == post.slug).firstOrInsert(on: db) { post }
    }
    try DevUploads.copy(into: app.directory.publicDirectory + "uploads/")
}
```

```swift
// app/config/configure.swift
app.cumulus.models = [Post.self, Category.self, Tag.self, Identity.self, Page.self, SiteSetting.self]
app.cumulus.seeds = seeds
```

```bash
cumulus db seed                  # builds the app, runs `App db seed` (same shape as `cumulus db prepare`)
App db seed                      # exit 1, SeedRefused.production, when the environment is production
App db seed --allow-production   # the M1 demo container only
```

```
seeded: posts 14, categories 4, tags 9, identities 4, pages 2, site_settings 1
```

`DevPosts` and `DevUploads` are app code (the data set itself), not framework.

## Decisions

### 1. Seeds are one compiled function, registered at configure time

`app.cumulus.seeds: (@Sendable (Application, Database) async throws -> Void)?`,
set once in `configure(_:)`, beside `app.cumulus.models`. One function, not
an appendable list: Rails has one `db/seeds.rb`, and an app that wants
several files calls them from it.

The function receives the `Database` for its writes and the `Application`
because Prose's data set copies placeholder images into `public/uploads/`,
which needs `app.directory`. Nothing else in `Application` is promised to
seeds.

*Rejected:* `(Database)` only — image copying would rediscover the working
directory with `DirectoryConfiguration.detect()`, a second source of truth
for the app root.

### 2. Idempotence is `Query.firstOrInsert(on:_:)`: find, or insert; never update

```swift
extension Query {
    public func firstOrInsert(on db: Database, _ make: () throws -> M) async throws -> M
}
```

A `Query` terminal (ADR 0013 §4), the port of Rails' `where(...).first_or_create!`.
It runs `first(on:)`; if a document matches it is returned **untouched**,
otherwise `make()` builds one, it is inserted (`insert(on:)`, ADR 0013 §11)
and returned. Running the seeds twice therefore changes no collection's
count. It is general ODM surface, not seeds-only: it reuses every existing
predicate, and M2 code may call it.

It never updates an existing document. Editing a seed and re-running does
not rewrite the stored one; drop the database (or the document) to pick up
the change. Updates are M2's `save`, and M1 stays insert-only (ADR 0013 §11).

**The predicate check.** Rails copies the `where` attributes into the new
record; a Swift closure builds its own value, so the inserted document may
not match the query that guarded it — and then every re-run inserts a
duplicate. After the insert, `firstOrInsert` re-runs the query restricted to
the new `_id`; when nothing matches it throws `SeedMismatch<M>`, naming the
model and the conditions. The document is already written when this throws;
the error says so. Not transactional: seeds are single-process and run by
hand, so the find/insert race is accepted. A unique index (`db prepare`,
ADR 0013 §8) on the natural key is the backstop, surfacing as `InsertFailed`.

*Rejected:* `Model.seed(on:where:_:)` (the issue's sketch) — a second
spelling of `where(...)` that exists for one feature.

### 3. `App db seed` refuses production unless `--allow-production`

`DatabaseSeedCommand`, a second entry in the existing `db` command group
(`DatabaseCommands.swift`). When `app.environment` is `.production` and the
flag is absent it prints `SeedRefused.production` and exits 1, writing
nothing. Rails has no such guard; here the data is fake by definition, so
seeding a production database is almost certainly a mistake. The M1 demo
container — production-shaped, demo data — is the one place the flag belongs.

Every non-zero outcome prints and calls `exit(1)` after closing the pool, as
`db prepare` does, because an error escaping the generated `Entrypoint.main`
traps (DatabaseCommands.swift). A throwing seed function is reported as
`SeedRefused.failed(underlying)`, naming the error. Whatever the function
wrote before throwing stays written; re-running continues from there, which
`firstOrInsert` makes safe.

No seeds registered is not an error: the command prints `no seeds registered
in app.cumulus.seeds` and exits 0, as `db prepare` does with no models, so
`bin/setup` never fails on a hand-wired app.

`SeedRefused` and `SeedMismatch` are new public top-level names; neither
clashes with Foundation, Vapor or the standard library (ADR 0024's probe
covers them when they land).

### 4. Seeds find models by naming them; the registry only reports

Seeds reference model types directly, so a typo is a compile error and no
lookup exists. `app.cumulus.models` is read only after the function returns,
to print one count per registered collection — the visible proof that a
second run changed nothing. `db seed` creates no indexes; that stays
`db prepare`'s job, and `bin/setup` runs `db prepare` first.

### 5. CLI and generator

`cumulus db seed [directory] [--allow-production]` is `Db.Prepare`'s shape:
build the app, run `App db seed` with exactly the flags given. `cumulus new`
generates `app/config/seeds.swift` with an empty `seeds(_:_:)`, registers it
in `configure.swift`, and the generated `bin/setup` runs `swift run App db
seed` after `db prepare` — Rails' `bin/setup` runs `db:prepare`, which seeds
a new database. The generated Dockerfile and entrypoint never run seeds.

## Rails analogue and the divergence

`db/seeds.rb`, `bin/rails db:seed`, `first_or_create!`. Cumulus diverges in
three places, each forced or deliberate:

- **Compiled, not loaded.** Swift cannot evaluate a file at runtime, so seeds
  are a function the app registers (like `models` and `importmap`).
- **Verify, don't assign.** A KeyPath predicate can be evaluated but not
  applied to a new value, so `firstOrInsert` checks the inserted document
  against it instead of copying attributes into it (§2).
- **Guarded.** Production is refused by default (§3); Rails does not guard.

## Alternatives rejected

- **The app writes its own `AsyncCommand`, as prose-swift's `ImportCommand`
  does.** Zero framework code, and a real contender; rejected because every
  app would hand-roll the production guard, and there would be no `cumulus
  db seed`, generator stub or `bin/setup` convention.
- **JSONL/YAML fixtures.** Reuses the importer's format, but the importer is
  deleted at cutover; fixtures also lose type checking and relative
  timestamps (scheduled posts must stay in the future).
- **A `@Seeds` result builder that diffs declared records against the
  database.** More magic than it's worth: records reference each other's ids
  (author → post), which a declarative list cannot express without a lookup
  DSL.
- **Upsert-and-replace (make the stored document match the seed).** Needs the
  update path M2 owns; find-or-insert already meets "running twice changes
  nothing".

## Consequences

- CumulusData gains `Query.firstOrInsert`, `SeedMismatch<M>`, `SeedRefused`,
  `app.cumulus.seeds` and `App db seed`; the CLI gains `cumulus db seed`; the
  app template gains `app/config/seeds.swift` and a `bin/setup` step. No new
  dependency.
- Editing seed data does not update stored documents (§2); the README of a
  generated app says to drop the development database to reseed.
- The M1 demo runs `App db seed --allow-production` in its container; no
  other production path runs seeds.
