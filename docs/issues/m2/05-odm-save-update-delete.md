---
title: "ODM: save, update and delete with timestamp maintenance"
labels: [complexity:high, area:odm, kind:feature, needs-adr]
depends_on: [01-design-odm-writes]
---
## Milestone & why now
M2. The admin edit form updates a post, and its delete button removes
one (`admin/posts_controller.rb#update`, `#destroy`). Today CumulusData
can only insert (`Model+Insert.swift`). ADR 0013 §7 assigns
`createdAt`/`updatedAt` maintenance to M2's writes.

`needs-adr` stays until draft 01's ADR is accepted. The exact signatures
below are a placeholder for what that ADR decides.

## App-developer API
```swift
var post = try await Post.find(\.slug, slug, on: req.db)
post.title = "Edited"
try await post.save(on: req.db)            // insert if new, update if persisted (per ADR)
try await post.delete(on: req.db)
try await Post.where(\.status == .draft).deleteAll(on: req.db)   // only if the ADR keeps it
```

## Rails analogue / deliberate divergence
`save`, `update`, `destroy` and `delete_all`, with timestamps
maintained automatically. Divergences come from ADR 01 (value
semantics: `save` is `mutating` or returns the saved value).

## Acceptance Criteria
- [ ] `save` on a new model inserts it. On a persisted model it updates
      by `_id`, with the update shape ADR 01 decides.
- [ ] `createdAt` is set once on insert and never changed by an update.
      `updatedAt` is set on every successful write. A model without
      those fields is untouched (ADR 0013 §7's name convention).
- [ ] Saving a model whose `_id` no longer exists throws a typed error
      (for example `DocumentNotFound`), not a silent no-op.
- [ ] `delete` removes exactly one document. Deleting a missing one has
      the outcome the ADR specifies, and a test pins it.
- [ ] A unique-index violation on update surfaces as the same typed
      error insert uses (`InsertFailed`'s 11000 path, or its ADR 01
      replacement).
- [ ] Public API carries `///` docs with the Rails analogue.

## Tests
Mongo integration (real mongod; skips cleanly when absent):
- insert then update then reload;
- timestamp behaviour, using a clock seam rather than sleeps;
- delete;
- duplicate key on update;
- updating a missing `_id`.

## Out of scope
- Validations (06).
- Callbacks (07).
- Partial `$set` updates (08) — this issue may do a full replace if
  ADR 01 sequences it that way.
- Transactions.
