# 0046 — Query writes and batches: `updateAll` returns the match count, `batches(of:)` walks by `_id`

**Status:** accepted · 2026-12-09 · extends 0026 (writes) and 0013 §3 (queries);
leaves 0015 unchanged (no driver type crosses the boundary); extended by
0054 (`addToSet`/`pull` on array fields), 0066 (`increment`)
· amended by 0112 (what traps in §1–§3 throws)

Issue #295. Implemented by #295 itself once accepted. Unblocks #310
(newsletter send), #312 (post notifications) and #313 (digests).

## Pulling need (M3)

ADR 0026 gives CumulusData `create`, `save` and `delete` on one loaded
value. `Query` ends only in reads. Prose's M3 jobs use three idioms that
have no CumulusData spelling. Read from `prose-rails`:

| Prose file | Ruby | Idiom |
|---|---|---|
| `app/models/post/notifiable.rb` | `claimed = Post.where(id: id, subscribers_notified_at: nil).update_all(subscribers_notified_at: Time.current)`, then enqueue `if claimed == 1` | claim by conditional update |
| `app/jobs/send_digests_job.rb` | `Subscriber.where(id: sent_ids).update_all(last_digest_at: now)` | bulk update |
| `app/jobs/send_digests_job.rb` | `Subscriber.confirmed.where(email_frequency: frequency).in_batches do \|batch\|` | batches |
| `app/jobs/send_newsletter_job.rb`, `send_post_notifications_job.rb`, `publish_scheduled_posts_job.rb` | `….find_each do \|subscriber\|` | one record at a time, loaded in batches |

`save` cannot serve the claim. It replaces the whole document and
reports no match count, so two processes that both read
`subscribersNotifiedAt == nil` would both enqueue. `all(on:)` loads the
whole audience into memory.

Also in Prose but not pulling anything now: `FediverseActor.unfollow_inbox!`
sets `followed_at: nil` with `update_all` (federation is not M3), and the
two rake backfills use `find_each` (no port planned).

## The app developer's code

The post notification (#312), ported from `notifiable.rb`. ADR 0040
decision 8 replaced `after_commit` with an explicit call after the save:

```swift
extension Post {
    /// Enqueues the subscriber email the first time this post is live.
    /// Safe to call after every save: the claim matches at most once.
    func notifySubscribersIfFirstPublish(on db: Database, queue: JobQueue) async throws {
        guard status == .published, subscribersNotifiedAt == nil else { return }
        let claimed = try await Post.where(\.id == id, \.subscribersNotifiedAt == nil)
            .updateAll(.set(\.subscribersNotifiedAt, to: Date()), on: db)
        if claimed == 1 {
            try await queue.enqueue(SendPostNotificationsJob(postID: id))
        }
    }
}
```

The digest job (#313), ported from `send_digests_job.rb`:

```swift
struct SendDigestsJob: Job {
    var frequency: Subscriber.EmailFrequency

    func perform(_ job: JobContext) async throws {
        let db = job.db
        let now = job.now
        let audience = Subscriber.confirmed.where(\.emailFrequency == frequency)

        for try await batch in audience.batches(of: 500, on: db) {   // batch: [Subscriber]
            let listIDs = try await activeListIDs(for: batch, on: db)
            var sentIDs: [ObjectID] = []
            for subscriber in batch {
                // … build and enqueue the digest, append subscriber.id …
            }
            if !sentIDs.isEmpty {
                try await Subscriber.where(.in(\.id, sentIDs))
                    .updateAll(.set(\.lastDigestAt, to: now), on: db)
            }
        }
    }
}
```

The post notification job (#312), ported from
`send_post_notifications_job.rb`; `find_each` becomes `each`:

```swift
func perform(_ job: JobContext) async throws {
    let post = try await Post.find(\.id, postID, on: job.db)
    let recipients = try await post.notificationRecipients(on: job.db)   // Query<Subscriber>
    for try await subscriber in recipients.where(\.emailFrequency == .immediate).each(on: job.db) {
        try await mailer.newPost(post, to: subscriber, now: job.now).deliverLater(on: job.queue)
    }
}
```

Several fields in one call, and clearing a field:

```swift
try await Subscriber.where(\.id == id)
    .updateAll(.set(\.unsubscribedAt, to: now), .set(\.confirmationToken, to: nil), on: db)
```

## Decisions

### 1. `updateAll` is a `Query` terminal that skips validations, hooks and timestamps

```swift
extension Query {
    @discardableResult
    public func updateAll(_ first: FieldUpdate<M>, _ rest: FieldUpdate<M>..., on db: Database)
        async throws -> Int
}
```

- **One `updateMany`.** It sends the query's filter and one update
  document built from the changes. The server applies it to each
  matching document atomically, one document at a time.
- **It returns the matched count,** Mongo's `n`. Rails' `update_all`
  returns the affected row count. For a claim the two are the same,
  because the filter excludes documents already claimed. For a bulk set
  that writes a value a document already holds, the document still
  counts. Prose's claim compares against 1, so the matched count is the
  one that keeps that comparison true.
- **Two concurrent claimers get 1 and 0.** Mongo re-checks the filter
  under the document's write lock, so only one update matches.
- **Validations, hooks and timestamps are all skipped,** as in Rails'
  `update_all`. In particular `updatedAt` is **not** stamped. The name
  says "all" after Rails to mark it as the bulk path, not `save`. The doc
  comment lists the three skips, and a test pins the timestamp.
  - A caller who wants `updatedAt` moved sets it explicitly:
    `.set(\.updatedAt, to: now)`.
  - Running the hooks would mean loading each document, which is `save`
    in a loop. That is what the caller writes when they need hooks.
- **At least one change is required by the signature.** `first` plus a
  variadic `rest` makes `updateAll(on: db)` a compile error. Mongo would
  refuse an empty update document at run time.
- **The query's filter is used. Its sort is ignored, and its skip and
  limit trap.** `updateMany` has no limit. Silently ignoring a `limit(1)`
  would update every match, so a query carrying `skip` or `limit` is a
  programmer error, caught by a `precondition` that names the model (ADR
  0021's release-build behaviour). A sort is harmless and is ignored, as
  `count` ignores it. Scopes that carry a sort stay usable.
- **A blank text search returns 0 and sends nothing,** as every read
  terminal does (ADR 0016 §3).
- **Failure.** A write error (for example code 11000 when the set
  collides under a unique index) throws a new
  `UpdateAllFailed<M>: Error, Sendable`. It carries `query: Query<M>`
  (its `description` shows the filter), `code: Int` and `message: String`. It
  is not `ValidationFailed`, because no validation ran. It is not
  `UpdateFailed`, whose `id` names one document. The doc comment says
  that `updateMany` is not atomic across documents: documents before the
  failing one may already be updated.

*Rails analogue:* `relation.update_all(attr: value)`.

### 2. `FieldUpdate<M>` holds one KeyPath-typed change

```swift
public struct FieldUpdate<M: Model>: Sendable, CustomStringConvertible {
    public static func set<V: Encodable>(_ keyPath: KeyPath<M, V>, to value: V) -> FieldUpdate
    public static func set<V: Encodable>(_ keyPath: KeyPath<M, V?>, to value: V?) -> FieldUpdate
}
```

- **Type-checked at compile time.** A misspelt field, a field of
  another model, or a value of the wrong type does not compile. There is
  no string or hash form. Rails' `update_all("count = count + 1")` has no
  analogue.
- **The value is encoded at construction,** as `Condition` encodes its
  value (`Condition.bson`), and the path is resolved through
  `M.fieldPath(_:)`. An unresolvable path, such as one through an array
  element, traps as it does in `where` (ADR 0013 §2). Embedded paths
  (`\.seo.title`) resolve to dotted paths and work.
- **`nil` unsets the field.** `.set(\.x, to: nil)` sends
  `$unset: {x: ""}`, not `$set: {x: null}`. ADR 0013 encodes a `nil`
  optional as an absent key, and `save` removes it (ADR 0026, `save`'s
  doc comment). An absent key is therefore what a document written by
  `create` holds. `== nil` matches both absent and `null`, so queries
  are unaffected either way. Unsetting keeps a document written by
  `updateAll` identical to one written by `save`. The test
  `settingNilUnsetsTheField` names this.
- **Repeating a path in one call traps.** Mongo refuses
  `$set: {a}` with `$unset: {a}`, or a path and its own sub-path, as a
  conflict (code 40). Two changes to one field in one call are a
  programmer error. `updateAll` checks the paths before sending and
  traps naming both paths, matching the KeyPath trap.
- **`\.id` cannot be set.** Mongo refuses a change to `_id` (code 66).
  The check is the same precondition, so the mistake fails on its first
  run rather than as a server error.
- **Only `set`.** `$inc`, `$push` and the rest are out of scope (#295;
  M4's counters decide `$inc`, ADR 0026 decision 7). The struct stores
  its kind in a `package` enum, so M4 can add `.increment(\.lovesCount,
  by: 1)` as a further static factory without changing any call site.
- **The `Document` it carries is `package`,** like `Condition`'s and
  `Query`'s (ADR 0015). The public surface names no driver type.

### 3. Batches walk by `_id`, one fresh query per batch

```swift
extension Query {
    public func batches(of size: Int, on db: Database) -> ModelBatches<M>   // AsyncSequence of [M]
    public func each(batchSize: Int = 1000, on db: Database) -> ModelEach<M> // AsyncSequence of M
}
```

- **Keyset pages, not one cursor.** Each batch is a separate `find`:
  the query's filter AND `_id > lastSeenID`, sorted by `_id` ascending,
  limited to `size`. This is what Rails' `in_batches` does with the
  primary key.
  - A server cursor would hold state across the caller's work, and the
    caller's work here is sending mail. An idle cursor dies after Mongo's
    10-minute `cursorTimeoutMillis`, so a slow batch would fail the next
    `getMore` with `CursorNotFound`. A job retry would then send the
    first batches twice.
  - Keyset pages hold nothing between batches. Each batch costs one
    indexed range scan on `_id`.
- **The order is `_id` ascending, always.** The query's own sort is
  replaced, as Rails' `find_each` ignores `order`. The doc comment says
  so. `skip` and `limit` trap, as in decision 1, because a keyset walk
  cannot honour them without the Rails 5.1 machinery that Prose never
  uses.
- **Termination.** A batch shorter than `size` ends the walk without
  another query. A batch of exactly `size` is followed by one more
  query. If that query is empty, the sequence ends without yielding an
  empty batch. An empty result yields no batches and no error. A blank
  text search sends nothing.
- **`size` must be positive;** a precondition traps otherwise.
- **`each(batchSize:on:)`** yields the same documents one at a time. It
  is the port of `find_each`, which Prose uses five times to
  `in_batches`' once. Its default of 1000 is Rails' `find_each` default.
  It is a flattening of `batches`, not a second implementation.
- **The sequences are `Sendable` values** holding the query, the size
  and the database. Nothing is sent until iteration starts, so a
  sequence can be built in one place and iterated in another, like a
  `Query`.

**What a document changed mid-walk does.** This is documented on
`batches` and pinned by a test:
- A document inserted mid-walk is yielded if its `_id` sorts after the
  last one yielded, and missed otherwise. *Corrected at implementation
  (#295):* a fresh `ObjectID` from MongoKitten is a seconds timestamp
  followed by random bytes, with no counter. A document inserted in a
  later second than the last yielded `_id` is always seen; one inserted
  in the same second is seen or missed at random. The test
  `batchesSeeAnInsertPastTheCursor` seeds fixed, earlier ids, so a fresh
  id is deterministically past the cursor, and also inserts an id before
  the cursor that must be missed.
- A document deleted before the walk reaches it is not yielded.
- A document changed so that it no longer matches the filter is not
  yielded, if the walk has not reached it.
- No document is ever yielded twice. `_id` is immutable and the walk
  only moves forward, unlike a cursor over a non-`_id` sort. This is
  what lets the digest job update `lastDigestAt` on a batch while it
  walks.

*Rails analogue:* `in_batches(of:)` (here yielding loaded models, not a
relation) and `find_each(batch_size:)`.

### 4. The queue's claim stays inside CumulusQueue

`JobStore.claim(at:)` (#292) keeps its own `findOneAndUpdate`, behind the
boundary ADR 0015 already permits for CumulusQueue. It needs two things
`updateAll` deliberately lacks: `$inc` on `attempts`, and the updated
document back. Adding a public `findOneAndUpdate` to `Query` for one
internal caller, with no Prose need behind it, would be a speculative
feature. If a Prose port ever needs "claim and return the document",
that is a new ADR.

### 5. No bulk delete, no transactions

Both are out of #295's scope. `dependent: :delete_all` on mailing lists
is a `kind:gap` if the M3 port's survey reaches it.

## Rails analogue and the divergence

`update_all`, `in_batches` and `find_each`. The divergences are
deliberate:
- **Changes are KeyPath-typed `FieldUpdate` values,** not a hash or SQL
  fragment. A wrong field or value type fails to compile.
  `FieldUpdate` is a value, not `(KeyPath, Any)`, because a variadic
  list of differently typed KeyPaths needs one erased, `Sendable` type,
  and `PartialKeyPath` is not `Sendable` (ADR 0013 §2). Encoding at
  construction erases the value type safely.
- **Zero changes is a compile error** (`first` plus `rest...`), not a
  run-time one.
- **`nil` unsets** rather than writing `NULL`, matching how ADR 0013
  stores an absent optional.
- **`in_batches` yields `[M]`, not a relation.** A Swift array of loaded
  values is what the digest job iterates. A relation-per-batch would
  need the relation to carry an `_id` range, for no Prose use.
- **Batches are an `AsyncSequence`** consumed with `for try await`, not
  a block, so `throws` propagates through the loop. *Corrected at
  implementation (#295):* cancellation is not free, because MongoKitten
  does not stop a running command when its task is cancelled. Each batch
  calls `Task.checkCancellation()` before its query, and
  `cancellingStopsTheWalkBeforeTheNextBatch` pins it.
- **`skip`/`limit` on a write or a walk trap** rather than being
  silently dropped.

## Alternatives rejected

- **An operator spelling, `\.lastDigestAt <- now`.** Custom operators
  for a write are more magic than they're worth. `.set(_, to:)` reads
  as what it sends and leaves room for `.increment`.
- **A closure over a mutable draft:
  `updateAll { $0.lastDigestAt = now }`.** Recording which properties a
  closure assigned needs a dynamic-member proxy or a macro-generated
  shadow type per model. That is a second model shape to maintain for
  one call site, which is more magic than it's worth.
- **`update(set:to:on:)` with one KeyPath** (the issue's sketch). It
  needs either an overload per arity or several calls, and several calls
  are not one atomic claim.
- **A server cursor with `batchSize` for `batches`.** It has fewer
  round trips, but the idle-timeout failure in decision 3 lands exactly
  on mail-sending jobs, and the retry sends duplicates.
- **Returning `(matched:, modified:)`.** No Prose call site reads the
  modified count. A plain `Int` keeps the Rails comparison (`== 1`).

## Consequences

- **CumulusData:**
  - new `Query+Update.swift` (`updateAll`), `FieldUpdate.swift`,
    `UpdateAllFailed.swift` and `Query+Batches.swift` (`ModelBatches`,
    `ModelEach`);
  - no change to `Model`, `@Model` or the macros.
- **Tests** (Mongo integration, skipping cleanly without mongod):
  - `conditionalUpdateClaimsOnce` (concurrent claimers get 1 and 0);
  - `settingNilUnsetsTheField`;
  - `bulkUpdateTouchesOnlyMatches`;
  - `updateAllLeavesUpdatedAtAlone`;
  - `batchesCoverEveryDocument` (1,250 documents in batches of 500 →
    500, 500, 250);
  - `batchesHonourConditionsInIDOrder`;
  - `batchesSeeAnInsertPastTheCursor`;
  - `emptyResultYieldsNoBatches`.

  The traps are preconditions. *Corrected at implementation (#295):*
  they are tested, as ADR 0021's KeyPath trap is (`ConditionTrapTests`),
  with `#expect(processExitsWith:)` in `UpdateAllTrapTests`: `skip` and
  `limit` on `updateAll`, `limit` on `batches`, a batch size of 0,
  setting `\.id`, and a repeated or overlapping path.
- **`DriverBoundaryTests`** stays green unchanged. No new public
  declaration names a driver type.
- **#310, #312 and #313** use these APIs as written above. #292's claim
  is unchanged.
- **No new dependencies, no migrations.**
