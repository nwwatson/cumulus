# 0066 — `FieldUpdate.increment`: an atomic `$inc` on an `Int` field, for counter caches

**Status:** accepted · 2026-12-15 · extends 0046 §2 (`FieldUpdate`); closes
0026 decision 7's stale-counter hazard together with 0061 (`readonlyFields`)
· amended by 0112 (§2: what traps throws)

Issue #392. Implemented by #392 itself once accepted. Unblocks #400 (the
loves port).

## Pulling need (M4)

M4's acceptance line: the love flow works without a full page load. Prose
counts loves with a counter cache (`app/models/love.rb`):

```ruby
class Love < ApplicationRecord
  belongs_to :post, counter_cache: true
  belongs_to :identity
  validates :identity_id, uniqueness: { scope: :post_id }
end
```

Rails moves `posts.loves_count` with `UPDATE posts SET loves_count =
COALESCE(loves_count, 0) + 1` after the insert, and `- 1` after a destroy
that removed a row. Two things in Cumulus stop a port:

- **No increment.** `FieldUpdate` has `set`, `addToSet` and `pull` (ADR
  0046, 0054). A load, `+= 1`, `save` loses a concurrent love.
- **`save` replaces the document** (ADR 0026 decision 7). An admin edit
  saved after a love was counted writes the stale count back. ADR 0061
  gave the field-side fix, `readonlyFields`, and named `lovesCount` as its
  M4 use. The counter still needs a writer that is not `save`.

ADR 0046 §2 reserved the spelling `.increment(\.lovesCount, by: 1)` as a
further factory on its `package` enum. This ADR fills it in.

## The app developer's code

The model (prose-swift's `Post` already has `var lovesCount: Int = 0`):

```swift
@Model("posts")
struct Post {
    var id: ObjectID
    // …
    var lovesCount: Int = 0

    /// Moved only by `LovesController` with `.increment`; `save` leaves it as stored.
    static var readonlyFields: [PartialKeyPath<Post>] { [\.lovesCount] }
}
```

The #400 controller, after the `Love` write it counts:

```swift
// LovesController.create — after a Love was inserted
try await Post.where(\.id == post.id)
    .updateAll(.increment(\.lovesCount, by: 1), on: req.db)

// LovesController.destroy — after a Love was deleted
try await Post.where(\.id == post.id)
    .updateAll(.increment(\.lovesCount, by: -1), on: req.db)
```

Combined with another change in one atomic update:

```swift
try await Post.where(\.id == post.id)
    .updateAll(.increment(\.lovesCount, by: 1), .set(\.updatedAt, to: now), on: db)
```

## Decisions

### 1. `FieldUpdate.increment(_:by:)` takes a `KeyPath<M, Int>` and an `Int`

```swift
extension FieldUpdate {
    public static func increment(_ keyPath: KeyPath<M, Int>, by amount: Int) -> FieldUpdate
}
```

- **A new case of ADR 0046 §2's `package` enum,** `increment(Int)`.
  `updateAll` groups every increment under one `$inc`, beside `$set`,
  `$unset`, `$addToSet` and `$pull`. No call site changes.
- **`Int` only.** A KeyPath to a `String`, a `Date`, an `Int32`, a
  `Double` or an `Int?` does not compile: there is exactly one overload,
  and its KeyPath's value type is `Int`. A compile-fail fixture pins the
  non-numeric case. Why not the fixed-width integers or `Double`:
  - Prose's only counter is `loves_count`, an `integer` column ported as
    `Int`. Nothing pulls another type (CLAUDE.md, no speculative
    features).
  - `Int` encodes as BSON `int64`, so the server's `$inc` never changes
    the stored type. An `Int32` field overflowing on the server would be
    silently promoted to `int64`, and the next decode as `Int32` would
    fail. `Double` counters drift. Each type would bring its own rule.
  - Widening later is additive: a generic overload over `FixedWidthInteger`
    can be added when a port pulls one, without changing a call site.
- **`by:` is required and may be any `Int`.** There is no
  `.decrement`: a negative `by:` decrements, as Rails'
  `update_counters(id, loves_count: -1)` does. One factory keeps one
  spelling. `by: 0` is allowed and sends `$inc: {f: 0}`, which matches and
  changes nothing.
- **No floor.** The counter can go below zero if the app decrements more
  than it incremented. Rails' `decrement_counter` and `update_counters`
  do not floor either. The doc comment says so. Floors are the caller's
  business: the counter is right when every increment follows exactly one
  counted write (decision 4).
- **A missing field counts from 0.** `$inc` on a document without the
  field sets it to `by`. That is what the model's `= 0` default already
  means when a stored document lacks the key, so a document written
  before the field existed ends up with the right count.
- **Overflow.** `$inc` past `Int64.max` or `Int64.min` is refused by the server (code
  2, probed on mongod 7) and throws `UpdateAllFailed`; the stored value is
  unchanged. A love counter does not get there; the doc comment says
  what would happen.
- **A field stored as a non-number** (written by hand, outside the model)
  makes the server refuse the update (`TypeMismatch`, code 14, probed), which
  throws `UpdateAllFailed`. Documents updated before it stay updated
  (ADR 0046 §1).

*Rails analogue:* `Post.update_counters(id, loves_count: 1)` and
`increment_counter` / `decrement_counter`, which is what
`counter_cache: true` calls.

### 2. ADR 0046's other rules hold unchanged

- **Repeating or overlapping a path traps.** `.increment(\.lovesCount, by:
  1)` with `.set(\.lovesCount, to: 0)` in one call traps before anything is
  sent, naming both paths, as two `set`s on one path do. The check is the
  existing path check, so it already covers the new kind. Mongo would
  refuse the pair (code 40). Two increments of one path in one call trap
  too; the caller adds the amounts.
- **`\.id` cannot be incremented.** `Int` excludes it at compile time for
  every model whose id is an `ObjectID`; the existing `_id` trap covers a
  model with an `Int` id.
- **Embedded paths work.** `.increment(\.stats.views, by: 1)` resolves to
  `stats.views`, as `set` does. No Prose need; it is not extra code.
- **Validations, hooks and timestamps are skipped,** as for every
  `updateAll`. Rails' counter updates skip them too, and do not touch
  `updated_at` unless asked (`touch: true`). The Cumulus spelling of
  `touch:` is the `.set(\.updatedAt, to: now)` beside it.
- **The return value is the matched count.** For `\.id == post.id` it is
  1, or 0 when the post is gone.

### 3. `save` never undoes an increment when the field is readonly

This is ADR 0061's mechanism, not new code: `save` merges the stored
value of every `readonlyFields` entry over the model it sends. A value
loaded before an increment and saved after it keeps the incremented
count. The test `saveAfterIncrementKeepsCount` pins ADR 0026 decision 7's
hazard as closed.

A counter **not** in `readonlyFields` is still overwritten by `save`. The
doc comment on `increment` says to declare the field readonly. It is not
enforced: a model may legitimately increment a field that an admin form
also sets, and `@Model` cannot see which fields an app increments.

### 4. The counter's correctness belongs to the call site

Cumulus has no association callbacks, so the app calls `.increment`
explicitly after the write it counts. ADR 0040 decision 8 already prefers
the explicit line over a hidden hook.

Rails' counter cache is right because it increments only after an
`INSERT` that happened and decrements only after a `DELETE` that removed
a row (`CounterCache#destroy_row` checks the affected rows). The port
must keep both guards:

- **Create.** Increment only after the `Love` insert succeeded. A
  duplicate, refused by the unique index on `(postID, identityID)`,
  increments nothing.
- **Destroy.** Decrement only after a delete that removed a document.
  Today `Model.delete(on:)` returns nothing and does not throw for a
  missing document (ADR 0026), so two concurrent unloves would both
  decrement. **This is a gap for #400, not for this ADR.** It is recorded
  in Consequences and is filed as #410; #392 does not design it.

## Rails analogue and the divergence

`counter_cache: true`, `increment_counter`, `decrement_counter` and
`update_counters`. The divergences are deliberate:

- **No declaration on the reference.** There is no `counter_cache:` on a
  `belongs_to`, because Cumulus has no association callbacks (ADR 0040
  decision 8). The increment is one explicit line in the controller.
- **The field is a KeyPath to an `Int`,** so a misspelt counter or a
  non-numeric field fails to compile. Rails' `update_counters(id,
  lovez_count: 1)` fails at run time.
- **It is a `FieldUpdate`, not a class method,** so it composes with
  `set` in one atomic `updateAll`, and the query decides which documents
  move (Rails' `update_counters` takes ids only).

## Alternatives rejected

- **`Post.incrementCounter(\.lovesCount, id: post.id, on: db)`**, a Rails
  class-method port. It is a second write path beside `updateAll` with
  less in it: it cannot combine with a `set`, and it only takes ids.
- **A `counterCache:` declaration that `create` and `delete` honour.** It
  is the Rails shape, but it is a hidden hook keyed on a reference that
  Cumulus does not model. It is more magic than it's worth for one
  counter, and ADR 0040 decision 8 settled explicit calls.
- **Generic `increment<V: Numeric & Encodable>`.** It admits `Int32`,
  `UInt` and `Double`, each with its own BSON promotion or encoding
  hazard, for no Prose field.
- **A separate `.decrement(_:by:)`.** It is two spellings of one
  operator, and `decrement(by: -1)` would be a double negative.
- **Re-reading before `save` instead of `readonlyFields`** (ADR 0026
  decision 7's other way out). It leaves a read-then-write window, and
  0061 already closed it in one write.

## Consequences

- **CumulusData:**
  - `FieldUpdate.swift`: the `increment(Int)` case, the
    `increment(_:by:)` factory, and `$inc` in `updateDocument`.
  - No change to `Query+Update.swift`, `Model`, `@Model` or the macros.
- **Tests:**
  - Mongo integration, skipping cleanly without mongod:
    - `concurrentIncrementsAreAtomic`: 200 concurrent increments of 1
      leave the counter at exactly +200.
    - `incrementByNegativeDecrements`.
    - `incrementOfAMissingFieldStartsFromZero`.
    - `incrementCombinesWithSet`.
    - `saveAfterIncrementKeepsCount`: a copy loaded before the increment
      and saved after it keeps the count, with the field readonly.
  - Unit: the update document is `["$inc": [path: Int]]` (BSON int64), grouped with
    `$set`.
  - Trap: `.increment` and `.set` on one path, in `UpdateAllTrapTests`.
  - Compile-fail: `increment-non-numeric-field.swift` (a `String`
    field) in `CompileFailTests`.
- **`DriverBoundaryTests`** stays green. No new public declaration names a
  driver type.
- **#400** declares `readonlyFields { [\.lovesCount] }` and calls
  `.increment` after each counted write. It needs a delete that reports
  whether it removed a document (decision 4). That gap is #410, filed
  against M4 and blocking #400.
- **No new dependencies, no migrations.**
