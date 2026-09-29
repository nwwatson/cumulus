---
title: "Index migrations: declarative `static var indexes` diffed against the live database by `cumulus db prepare`"
labels: [complexity:high, area:odm, area:cli, kind:feature]
depends_on: [01-design-odm-surface, 02-model-macro, 03-database-boot-and-request-access]
---
## Milestone & why now
M1. `db/structure.sql:228–232` and friends: unique `slug` on posts,
categories, tags, pages; unique `handle` on identities; `status`,
`published_at`, `category_id`, `user_id` on posts. Without the unique
indexes the importer (22) can silently write duplicate slugs and
`find(\.slug, …)` becomes ambiguous; without `status`+`publishedAt` every
listing is a collection scan. Rails' Dockerfile runs `db:prepare` at
container start (`bin/docker-entrypoint`); the production-shaped deploy
(19) needs the same one-command idempotent step. `cumulus db prepare` is
on the epic and `CLI.swift` has no `db` subcommand today.

## App-developer API
```swift
@Model("posts")
struct Post {
  …
  static var indexes: [Index<Post>] {
    [Index(\.slug, unique: true), Index(\.status, \.publishedAt), Index(\.categoryID), Index(\.authorID)]
  }
}
```

```bash
cumulus db prepare            # creates missing indexes on every model; reports extras; exit 0
cumulus db prepare --check    # exit 1 if anything would change (CI / deploy gate)
```

Model discovery: the app registers its models in one place —
`app.cumulus.models = [Post.self, Category.self, …]` in `configure.swift`
(there is no runtime class enumeration in Swift; ADR 0013 §8 confirms
this spelling). `cumulus db prepare` runs the app binary with a `db prepare`
subcommand the framework registers, the way `cumulus dev` runs `App serve`.

## Rails analogue / deliberate divergence
`add_index` in a migration + `db:prepare`. Divergence: indexes are
declared *on the model* and diffed against `listIndexes` — there is no
migration file per index and no `schema_migrations` bookkeeping, because
Mongo index creation is idempotent by name. Data migrations (ordered files)
stay a separate, later mechanism (PRD §4.1); M1 has none.

## Acceptance Criteria
- [ ] `Model.indexes` is `static var indexes: [Index<Self>]` (default
      `[]`), an array literal — not a result builder (ADR 0013 §8: builder
      inference through a macro-added conformance is unreliable).
      `Index(_ keys: PartialKeyPath<M>..., unique: Bool = false, sparse:
      Bool = false)` compiles only with KeyPaths rooted at the declaring
      model and resolves them through 02's `fieldPath`; a
      compound index preserves key order; the generated index name is
      deterministic (`slug_1`, `status_1_publishedAt_1`) and stable across
      runs.
- [ ] `cumulus db prepare` on an empty database creates every declared
      index and prints one line per creation; running it again prints
      "nothing to do" and creates nothing (asserted via `listIndexes`
      before/after).
- [ ] A declared index whose options differ from the live one (e.g.
      `unique` flipped) is reported as a conflict with both definitions
      and the command exits non-zero — it never drops-and-recreates
      silently; `--force` does the drop and is documented as data-affecting.
- [ ] Indexes present on the collection but not declared are *reported*,
      never dropped, without `--prune`.
- [ ] `--prune` and `--force` are never used in generated startup paths:
      the `cumulus new` Dockerfile entrypoint and `bin/setup` run plain
      `db prepare` only, so two app versions can share a database during
      a deploy (#119 runs it at container start). `db prepare --help`
      notes that `--prune` belongs after the old version is fully drained.
      Generator test asserts neither flag appears in generated files.
- [ ] `--check` exits 1 with the plan when anything would change, 0
      otherwise, and performs no writes.
- [ ] A unique index that cannot be built because duplicates exist
      surfaces Mongo's error with the collection and index name, exit
      non-zero.
- [ ] `cumulus new` generates the `models` registration and a
      `db prepare` line in `bin/setup` and the Dockerfile's entrypoint
      (19 wires the container; this issue ships the command). Generator
      build test passes.

## Tests
Mongo integration (skips cleanly): the create / idempotent / conflict /
undeclared / `--check` matrix against a throwaway database named per
test. Unit: index name derivation, option encoding. CLI test: `cumulus db
prepare` on the generated app (`CUMULUS_GENERATOR_BUILD=1`).

## Out of scope
Data migrations and `db/migrate` (no M1 pull). `cumulus db seed`
(SiteSetting arrives via the importer). TTL indexes (M3 cache). Text
indexes' *declaration* is here if 08 needs it; text *querying* is 08.
