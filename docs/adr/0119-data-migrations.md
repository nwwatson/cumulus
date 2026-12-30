# 0119 — Data migrations: Swift types in a list, each finished once per database, run by `db prepare` before the indexes

**Status:** accepted · 2026-12-30 · M6, issue #703 · extends 0013 §8 (`db prepare`)

The owner accepted this the day it was written: migrations run when the app's
container starts, and they are built now, although M6 launched without them. The
owner was also told that a way to refuse `save` would be looked for; decision 2
has it.

## Pulling need

Some changes to a model need the stored documents to change too. Cumulus has
nothing for that, so the guide [Indexes, migrations and
seeds](../../guides/source/indexes-migrations-and-seeds.md) (M6) has the reader
write a console command, register it, run it by hand between two deploys, delete
it, and remember which databases have had it.

Prose needed this six times in 72 Rails migrations:

| Prose migration | What it does to the data |
|---|---|
| `introduce_identity_references` | creates identities from users and subscribers, and points four tables at them |
| `backfill_posts_body_plain` | fills a new field from the post's rich text |
| `generate_handles_for_existing_users` | makes handles from names, and numbers the duplicates |
| `remove_scheduled_at_from_posts` | copies one field to another, then removes it |
| `create_navigation_items` | inserts menu items made from pages |
| `create_mailing_lists` | puts every subscriber and post in one default list |

**How strong the need is:** the owner launched M6 without this, and prose-swift
has no production data yet, so nothing is blocked today. The first app that has
real data and changes a model will need it. PRD §4.1 and §4.6 plan it.

## What an app developer writes

Posts get a slug. The model declares what the app needs *now*, as always:

```swift
// app/models/Post.swift
@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var title: String
    var slug: String
    // …
    static var indexes: [Index<Post>] { [Index(\.slug, unique: true)] }
}
```

`cumulus g migration AddSlugs` writes a file, and the developer fills it in:

```swift
// app/migrations/AddSlugs.swift
import CumulusData

/// Gives a slug to each post that has none.
struct AddSlugs: Migration {
    /// Posts as they were stored when this migration was written.
    @Model("posts")
    struct Post {
        var id: ObjectID
        var title: String
        var slug: String?
    }

    func run(on db: Database) async throws {
        for try await post in Post.where(\.slug == nil).each(on: db) {
            try await Post.where(\.id == post.id, \.slug == nil)
                .updateAll(.set(\.slug, to: slug(for: post)), on: db)
        }
    }

    private func slug(for post: Post) -> String { … }
}
```

```swift
// app/config/configure.swift
app.cumulus.migrations = [AddSlugs.self]
```

`cumulus db prepare`, which a container already runs before its server, does
the rest:

```text
migrating  AddSlugs
migrated   AddSlugs (0.4 s)
ran 1 migration
create     posts.slug_1  { slug: 1 } unique
created 1 index
```

A test calls it directly: `try await AddSlugs().run(on: db)`.

**Rails analogue:** `db/migrate`, `rails g migration`, `rails db:migrate` and the
`schema_migrations` table.

**Divergences:**

- **No schema changes.** MongoDB has no tables to alter, and indexes stay in the
  model (ADR 0013 §8). A migration only changes documents.
- **A list, and not file names.** Swift cannot look for types while it runs, so
  the app lists its migrations, as it lists its models and jobs. The order of
  the list is the order they run in, so there are no timestamps.
- **The old model is a type.** Rails migrations often define a small model class
  inside the migration, so that it survives changes to the real one. Here the
  compiler makes that necessary, and checks it.

## Decisions

### 1. A migration is a type with `run(on:)`

```swift
public protocol Migration: Sendable {
    /// The name it is recorded under. Defaults to the type's name.
    static var name: String { get }
    init()
    func run(on db: Database) async throws
}
```

`name` works like `Job.name`: override it when you rename the type, or the
migration runs again under the new name. Two with the same name in the list stop
the app at boot.

The files are in `app/migrations/`, and not in `db/migrate` as the PRD says. A
generated app compiles only what is under `app/`, so `db/migrate` would mean a
change to every app's `Package.swift`.

### 2. A migration carries its own copy of the model

The type inside the migration declares only the fields the migration touches, as
they are stored in old documents. `Post.where(\.slug == nil)` therefore keeps
compiling after the app's own `Post.slug` stops being optional. This settles the
question in #703, and it is also what lets one deploy hold both the migration and
the model that needs it.

This needs no change to `@Model`. A throwaway test against MongoDB confirmed it:

- a `@Model` inside another type compiles, and changes only its own fields;
- the final model cannot read the old documents before the migration, and can
  after it;
- a renamed field works with both names declared as optionals: set the new one,
  and set the old one to `nil`. So `updateAll` needs no `$rename`.

**`save` throws in a migration.** It replaces the whole document (ADR 0026 §7): in
the same test, saving the small `Post` deleted the post's `body`. So the
`Database` that the runner hands to `run(on:)` is marked, and `save(on:)` throws
`SaveInMigration` on it before it writes anything. Three limits:

- It refuses every model, because a complete one looks the same as a small one.
  A migration uses `updateAll`.
- It is found when the migration runs, and not when it compiles. The alternative
  is an unavailable `save` that `@Model` writes when it stands inside a
  `Migration`. That adds a case to the macro, and misses a small model declared
  outside the migration.
- A test that calls `run(on:)` itself passes an ordinary `Database`, so `save`
  works there. The mistake then shows at the first `db prepare`.

### 3. Each one is recorded when it finishes

The collection `cumulus_migrations` has one document per migration:
`{ _id: "AddSlugs", startedAt, finishedAt }`. A migration without a `finishedAt`
is pending, and pending ones run in the order of the list.

**When one fails,** the command prints the error, runs no later migration, creates
no index, and exits with status 1. What it wrote stays written, because Cumulus
has no transactions (they need a replica set, and the generated setup has one
server). The next run starts the same migration from its beginning. A failed run
deletes its document, so the next one does not wait.

So a migration **finishes once but can start more than once**, and must be safe
to repeat. Looking only for documents that still need the change, as above, does
that, and `firstOrInsert` does it for new documents. Jobs have the same rule
(ADR 0040).

### 4. Two containers starting together take turns

A runner claims a migration's document for 60 seconds and keeps renewing the
claim while it works, as a worker does with a job. A second runner waits, sees
that it is finished, and goes on to the next one. If a runner dies, its claim
expires and another starts that migration again. A runner that finds its claim
gone cancels its work, and waits for the other.

A claim is an insert, or an update that matches only an expired claim. MongoDB
does each in one step, so of two runners one gets it. The first runner can no
longer mark the migration as finished once another has taken its claim.

### 5. `db prepare` runs them, before the indexes

| Command | Does |
|---|---|
| `cumulus db prepare` | runs pending migrations, then creates missing indexes |
| `cumulus db migrate` | runs pending migrations only |
| either with `--check` | lists what is pending, writes nothing, exits 1 if there is anything |

- **Before the indexes,** because a unique index cannot be built until the
  documents have their values.
- **Before the server,** because the container already runs `db prepare` first
  and does not start if it fails. So a model can require a field in the same
  deploy as the migration that fills it. That closes the gap where nothing
  checked that the change had run. Existing apps need no new startup script.
- **In development,** the warning about missing indexes at start (#663) also names
  pending migrations.

What this asks of the developer depends on the deploy:

- **The old server stops before the new one starts,** as with the generated
  `compose.yaml`. One deploy is enough. The site is down while the migration
  runs.
- **Old and new servers overlap.** Two deploys are needed, as in Rails. An old
  server that does not know a field still creates documents without it, and
  removes it from each document it saves. So first deploy the field as an
  optional, with the code that fills it for new documents. Then deploy the
  migration together with the required field.

**A migration that takes minutes** should not hold up a start; the generated
`compose.yaml` allows 10 minutes. After that first deploy, build the new image
and run `docker compose run --rm app ./App db migrate` while the old server still
runs. The start then finds nothing to do.

### 6. Old migrations are deleted

A new database is empty, so it does not need the old migrations. Once every
database has run one, delete its file and its line. Its record stays and is
ignored. A database that missed it is not noticed, so check first with
`db migrate --check`.

### 7. There is no way back

No `down` and no `db rollback`. A change to data often cannot be undone: `down` in
Prose's `generate_handles_for_existing_users` is empty for that reason. Restore a
backup, or write another migration.

## Rejected

- **Only run them by hand, with `db migrate`.** This is safest for a slow or
  risky migration. But it keeps today's gap: the next deploy can require a field
  that nobody filled. The command exists for those who want it.
- **Two kinds, "before start" and "after deploy", marked in the list.** It covers
  overlapping servers in fewer deploys, but every migration then needs a choice
  that is easy to get wrong. More magic than it's worth.
- **Find the files with the build plugin.** It saves one line per migration and
  hides the order in file names, unlike models and jobs.
- **Migrations that work on raw documents.** They would never stop compiling, but
  every field name would be a string, and the app would import the driver.
- **Run them as background jobs.** The server would start before the data is
  ready, which is the problem to solve.
- **Build nothing, and keep the guide's command.** It costs nothing and works for
  one developer with one database. It stops working with a second database or a
  second developer.

## Consequences

- **CumulusData** gains `Migration`, `SaveInMigration`, `app.cumulus.migrations`,
  the runner and its store, and `App db migrate`. `db prepare` checks for
  conflicting index declarations first, as before, and then runs migrations.
- **The CLI** gains `cumulus db migrate` and `cumulus g migration`. The generator
  prints three steps, and the first is to write the change: an empty migration
  that runs is recorded as finished. It writes no test, because what to check
  depends on the change.
- **`db prepare` changes meaning.** Until now it only added indexes, so it was
  always safe while two versions shared a database. With a migration it is as
  safe as that migration. The generated files no longer promise more.
- **An existing app** needs no change. With an empty list, `db prepare` prints
  what it printed before.
- **`@Model` does not compile inside a `private` type,** so a migration is not
  private. Found while testing this; it was so before.
- The PRD's `db/migrate` is now `app/migrations` (§4.1).
- **No new dependency,** and no change to the `@Model` macro.
