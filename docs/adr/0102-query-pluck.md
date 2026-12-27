# 0102 — `Query.pluck`: read chosen fields as typed values, and no top-N grouped count

**Status:** accepted · 2026-12-27 · extends 0013 §3 (query terminals)

Issue #515, milestone M5.

## The need

Every ODM read loads whole documents. prose-swift pays for it here:

| Where | Loads whole | Needs |
|---|---|---|
| `Identity.readingListPostIDs` (every public page, signed-in reader) | each live saved post | `id` |
| `FediverseActor.followerInboxes` | every follower | `sharedInboxURL`, `inboxURL` |
| `PostViewsQuery.topPosts`, `SubscriberGrowthQuery.topPosts` | every candidate post | `id`, then five or ten posts |
| `PostViewsQuery.topEngaged` | every viewed live post | `id`, `lovesCount`, then five posts |
| "keep the newest N" prunes (ADR 0100) | every excess document | `id` |

A post carries its body twice (`bodyHTML`, `bodyPlain`). In a local
MongoDB, 200 posts of 40 KB came to 8.0 MB whole and 7.6 KB as `_id` and
`lovesCount`.

## The code an app developer writes

```swift
// Rails: Post.live.pluck(:id)
let ids = try await Post.live.pluck(\.id, on: db)                  // [ObjectID]
// Rails: Post.live.pluck(:id, :loves_count)
let rows = try await Post.live.pluck(\.id, \.lovesCount, on: db)   // [(ObjectID, Int)]
```

## Decision

### 1. `pluck` is a `Query` terminal, in two forms

```swift
public func pluck<V: Decodable & Sendable>(_ field: KeyPath<M, V>, on db: Database) async throws -> [V]
public func pluck<A: Decodable & Sendable, B: Decodable & Sendable, each V: Decodable & Sendable>(
    _ first: KeyPath<M, A>, _ second: KeyPath<M, B>, _ rest: repeat KeyPath<M, each V>, on db: Database
) async throws -> [(A, B, repeat each V)]
```

- It sends one `find` with a projection of those fields. `_id` is excluded
  unless asked for.
- Filter, sort, `skip` and `limit` all apply, as in `all(on:)`. A blank text
  search returns `[]` and sends nothing. Duplicates are kept.
- Embedded paths (`\.seo.title`) work. A KeyPath that names no stored field
  traps, as in `where` (ADR 0013 §2).
- **Two forms, not one parameter pack.** Probed on Swift 6.4.4: with a single
  pack, `Set(try await q.pluck(\.id))` does not compile, because the element
  type is not resolved to the field's type. The one-field form fixes that.

### 2. A missing key reads as it does in a whole read

`@Model` applies a property's declared default when a stored document lacks
the key (ADR 0013). `pluck` must give the same value, or `\.lovesCount`
would fail on documents written before that field existed. The macro
therefore also exposes each field's default to CumulusData. An absent
optional is `nil`; an absent field with neither throws `PluckFailed`, naming
the field, where a whole read throws the driver's error.

### 3. No top-N grouped count

#515 suggested sorting and limiting `count(groupedBy:)` in the database.
Neither top-posts list could use it. Both narrow the counted posts to those
the reader may edit **before** cutting to N, and the counts live in another
collection, so a cut inside the count would drop a writer's own posts.
"Top engaged" ranks by loves over viewers, not by a count. The grouped
count still returns one small row per post, which is accepted.

## Rails analogue and the divergence

`relation.pluck(:id, :title)`. Fields are KeyPaths, so a misspelt one does
not compile and each value has its field's type. Rails also takes SQL
fragments; this does not.

## Alternatives rejected

- **`select`, returning partly loaded models.** A Swift struct cannot leave a
  stored property empty, and saving one would erase the missing fields.
- **A declared type per projection.** Two fields don't justify a new type.
- **A join or `$lookup` for the top-posts lists.** It answers three queries
  with a new query language.

## Consequences

- **CumulusData:** `Query+Pluck.swift`. **CumulusDataMacros:** the defaults
  of decision 2, with macro tests.
- **Tests, against a real MongoDB:** one, two and three fields; order, `skip`
  and `limit`; `id` and an embedded path; nil optionals; a missing key with a
  default; a blank search; only the named fields are sent.
- **prose-swift:** the callers above move to it and lose `TODO(cumulus#515)`.
- **M6:** the Queries guide documents it.
- No new dependency and no migration.
