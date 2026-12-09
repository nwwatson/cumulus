---
title: "ODM: conditional atomic updates on a query, and iterating a large result in batches"
labels: [complexity:high, area:odm, kind:feature, needs-adr]
depends_on: []
---
## Milestone & why now
M3. Three Prose idioms have no CumulusData spelling. `Model+Write.swift`
has `create`, `save` and `delete` on one loaded document (ADR 0026);
`Query` ends only in reads.

1. **Claim by conditional update**, `post/notifiable.rb`:
   `Post.where(id: id, subscribers_notified_at: nil).update_all(subscribers_notified_at: Time.current)`
   and enqueue only `if claimed == 1`. `save` cannot do this: it
   replaces the document and reports no match count.
2. **Bulk update**, `send_digests_job.rb`:
   `Subscriber.where(id: sent_ids).update_all(last_digest_at: now)`.
3. **`find_each` / `in_batches`**: `SendNewsletterJob` and
   `SendPostNotificationsJob` walk every recipient. `all(on:)` loads the
   whole audience into memory.

ADR 0026 mentions a targeted `$inc` for counters and stops there. This
is new app-developer API with no ADR, so `/design-api` runs first.

## App-developer API
To be settled by `/design-api`:
```swift
let claimed = try await Post.where(\.id == id, \.subscribersNotifiedAt == nil)
  .update(set: \.subscribersNotifiedAt, to: now, on: db)        // -> Int matched
if claimed == 1 { try await queue.enqueue(SendPostNotificationsJob(postID: id)) }

try await Subscriber.where(\.id, in: sentIDs).update(set: \.lastDigestAt, to: now, on: db)

for try await batch in Subscriber.confirmed.batches(of: 500, on: db) { … }
```

The ADR must decide:
- whether query-level updates run validations, hooks and `updatedAt`
  (Rails' `update_all` skips all three — say so in the name or the doc);
- how several fields are set in one call, type-checked by KeyPath;
- whether batches are a cursor (`AsyncSequence`) or id-ranged pages, and
  what a document inserted or deleted mid-walk does;
- whether the queue's own claim (draft 04) uses this API or stays inside
  CumulusData's driver boundary (ADR 0015).

## Rails analogue / deliberate divergence
`update_all` (returns the row count), `find_each`, `in_batches`.
Divergence: the set clause is KeyPath-typed, so a wrong field or value
type is a compile error; there is no string SQL fragment form.

## Acceptance Criteria
- [ ] An ADR is accepted (or ADR 0026 is amended) answering the four
      points above.
- [ ] A conditional update returns the number of documents matched; two
      concurrent callers claiming the same document get 1 and 0; test
      `conditionalUpdateClaimsOnce`.
- [ ] Setting a field to `nil` unsets or nulls it as ADR 0013's encoding
      of optionals requires; test names which.
- [ ] A bulk update over N matching documents changes exactly those and
      returns N; test `bulkUpdateTouchesOnlyMatches`.
- [ ] The doc comment states which of validations, hooks and timestamps
      are skipped, and a test pins the timestamp behaviour.
- [ ] Batching over 1,250 documents in batches of 500 yields 500, 500,
      250 with no document twice or missed; test `batchesCoverEveryDocument`.
- [ ] Batching honours the query's conditions and a stated order; the
      behaviour for a document inserted mid-walk is documented and
      tested.
- [ ] An empty result yields no batches and no error.

## Tests
Mongo integration (real mongod, skips cleanly when absent).

## Out of scope
- `$inc`, `$push` and other operators beyond set (M4's counters decide).
- Bulk delete on a query, unless the port's survey shows M3 needs it
  (`dependent: :delete_all` on mailing lists) — then it is a `kind:gap`.
- Transactions.
