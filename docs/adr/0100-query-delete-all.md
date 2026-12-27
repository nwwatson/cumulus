# 0100 — `Query.deleteAll(force:on:)`: delete every match in one command, and refuse a query with no conditions unless forced

**Status:** accepted · 2026-12-26 · extends 0046 (query writes; replaces its
§5 "no bulk delete") and 0026 §1 (`delete`)
· amended by 0112 (`skip` and `limit` throw)

Issue #506, milestone M5.

## The need

Deleting a post must delete what hangs off it. Prose declares
`has_many :post_views, dependent: :destroy` and the like, and uses
`delete_all` where nothing needs a callback (`post/versionable.rb:50`,
`webhook.rb:46`, `prune_post_versions_job.rb:11`, `mailing_list.rb:8`).

The ODM can only delete one loaded document, so prose-swift's
`app/models/Post+Destroy.swift` loads each view, comment, love, like and
mail record and deletes it in its own round trip, inside the admin's
request. A post with 5,000 views costs 5,000 deletes, and a request that
dies partway leaves the rest behind as orphans.

## The code an app developer writes

```swift
// Rails: PostView.where(post_id: id).delete_all
try await PostView.where(\.postID == id).deleteAll(on: db)

// Expired passkey challenges
let swept = try await PasskeyChallenge.where(\.expiresAt < now).deleteAll(on: db)

// All but the newest `keep`, as Prose does it: collect the ids, then delete
let old = try await deliveries.skip(keep).all(on: db).map(\.id)
try await WebhookDelivery.where(.in(\.id, old)).deleteAll(on: db)

// Every document in the collection, on purpose
try await PostView.where().deleteAll(force: true, on: db)
```

## Decision

### 1. One terminal, returning the number removed

```swift
extension Query {
    @discardableResult
    public func deleteAll(force: Bool = false, on db: Database) async throws -> Int
}
```

It sends one `delete` command with no limit and returns the server's `n`.
The query's sort is ignored, as `count` and `updateAll` ignore it. A blank
text search returns 0 and sends nothing (ADR 0016 §3).

No hook runs, nothing cascades and **no attached file is purged**, as with
`delete(on:)`. A model that holds an `Attachment` keeps its own loop, which
purges each file.

It is not atomic across documents. One command replaces the round trips,
so an app process that dies between them no longer strands the rest, but a
document written after the command passes it survives.

### 2. No conditions is refused, unless `force: true`

A query with no `where` condition and no text search throws
`DeleteAllRefused<M>` and sends nothing. Its description is:

> deleteAll on PostView has no conditions and would delete every document in
> "post_views"; nothing was deleted. Add a condition with where(…), or pass
> force: true to delete them all.

- **It throws; it does not trap.** Conditions are often added at run time
  (`if let since { query = query.where(…) }`), so a missing one can depend
  on a request. A thrown error fails that request. A trap would stop the
  server, and in a release build without its message (ADR 0021).
- **With conditions, `force` changes nothing.** They still apply.
- **It detects the absence of conditions, not their breadth.** A condition
  that happens to match every document is not refused.

### 3. `skip` or `limit` traps, forced or not

MongoDB's `delete` takes a limit of one or none, so `limit(50)` would
delete every match. This is `updateAll`'s rule (ADR 0046 §1), through the
same precondition. The trap comes before the refusal in decision 2.

### 4. A refusal by the server throws `DeleteAllFailed<M>`

It carries `query`, `code` and `message`, as `UpdateAllFailed` does.
`delete(on:)` ignores `writeErrors` because no refusal of a delete by `_id`
could be provoked (ADR 0067). That does not hold for a filter: on MongoDB
8.3.17 a delete whose filter the server cannot run came back as `ok: 1`,
`n: 0` and a `writeErrors` entry (code 27, a `$text` filter with no text
index). Ignoring it would report "0 deleted" for a delete that never ran.

### 5. `updateAll` does not change

It still accepts a query with no conditions (ADR 0046 §1). Setting a field
on every document is a normal thing to do; prose-swift's tests do it in 8
places. The cost is that the two methods differ, and an `updateAll` that
lost its filter can still overwrite a field everywhere. The owner chose
this on 2026-12-26.

## Rails analogue and the divergence

`relation.delete_all`, which returns the affected row count and skips
callbacks. The divergences:

- **Rails empties the table on `PostView.delete_all`.** Cumulus asks for
  `force: true`.
- **There is no `destroy_all`.** It loads each record and runs callbacks,
  and Cumulus deletes have none. A loop over `each(on:)` is the spelling
  when each document needs work of its own.
- Conditions are KeyPath-typed, so a misspelt field does not compile.

## Alternatives rejected

- **Allow a query with no conditions, as Rails does.** One forgotten filter
  empties a collection, and nothing in Prose needs to do that.
- **A second method for emptying a collection.** `force: true` says the same
  thing at the call site with one name to learn.
- **Make a missing condition a compile error**, with a separate type for a
  query that has conditions. Every scope and helper would then carry two
  query types. That is more magic than it's worth.
- **Honour `limit` by collecting ids first.** It hides a read and a race in
  what looks like one command. The app writes those two lines itself.

## Consequences

- **CumulusData:** a new `Query+Delete.swift`, `DeleteAllRefused.swift` and
  `DeleteAllFailed.swift`. No driver type becomes public.
- **Tests, against a real MongoDB:** only the matches go and the count is
  right; no matches returns 0; no conditions throws and deletes nothing;
  `force` empties the collection; `force` with a condition deletes only the
  matches; a blank text search returns 0; a server refusal throws
  `DeleteAllFailed`. `skip` and `limit` trap, with and without `force`.
- **prose-swift:** `Post+Destroy.swift` moves its plain sweeps to
  `deleteAll`. Chats keep a loop for their messages, and AI image
  candidates keep theirs because each purges a file. The other
  `TODO(#506)` sites follow.
- **#515** (field projection) would let "all but the newest" read only ids.
- **M6:** the Queries guide documents it with the attachment warning.
- No new dependency and no migration.
