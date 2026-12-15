# 0067 — `Model.delete(on:)` reports whether it removed the document

**Status:** accepted · 2026-12-15 · amends 0026 §1 (`delete`)

Issue #410, against M4. Its acceptance line is that comment and love
flows work without full page loads (PRD §5). Loves (#400) keep
`Post.lovesCount` with ADR 0066's `.increment`. Rails' counter cache
decrements only after a `DELETE` that removed a row (ADR 0066 §4). Today
`delete(on:)` returns nothing, so two unloves sent at once (a double
click, or two tabs) would both decrement, and the count would drift below
the true number of loves.

## What Prose needs

`prose-rails/app/controllers/loves_controller.rb`:

```ruby
def destroy
  @love = @post.loves.find_by(identity: current_identity)
  @love&.destroy        # counter_cache: true on Love.belongs_to :post
  …
end
```

Rails' `CounterCache#destroy_row` decrements `loves_count` only when the
`DELETE` affected a row. A second, concurrent `destroy` of the same love
affects none and decrements nothing. Nothing else in Prose reads the
result of a delete.

## The code an app developer writes

The #400 port, in `LovesController.destroy`:

```swift
if let love = try await Love.where(\.postID == post.id, \.identityID == identity.id)
    .first(on: req.db),
    try await love.delete(on: req.db)
{
    try await Post.where(\.id == post.id)
        .updateAll(.increment(\.lovesCount, by: -1), on: req.db)
}
```

Every existing call site is unchanged:

```swift
try await session.delete(on: req.db)                              // Authentication.swift
try await Post.find(\.slug, slug, on: req.db).delete(on: req.db)  // scaffolded destroy
```

## Decision

### 1. `delete(on:)` returns `Bool`, marked `@discardableResult`

```swift
@discardableResult
public func delete(on db: Database) async throws -> Bool
```

- It returns `true` when this call removed the stored document, and
  `false` when no document had this `_id` (never created, or already
  deleted, by this process or another).
- The value is `deleteOne`'s `n` (`> 0`). The server deletes by `_id`
  under the document's lock, so of two concurrent deletes of one
  document exactly one sees `true`. That is the guarantee the counter
  needs, and the integration test pins it.
- ADR 0026 §1 is kept as it is: a missing document is not an error and
  does not throw, so a resubmitted delete form stays harmless. Only the
  caller's ability to learn the outcome is new.
- `@discardableResult` keeps every `try await x.delete(on:)` statement
  compiling with no warning. Nothing runs around the delete and nothing
  cascades, as before.

### 2. One known cost: `try?` call sites

Swift warns *"result of 'try?' is unused"* for a `try?` call whose
function returns a value, even with `@discardableResult` (probed with
Swift 6.2). `try? await x.delete(on: db)` therefore starts warning, and
warnings are errors in this repo (#62). The fix is the usual
`_ = try? await x.delete(on: db)`.

- In Cumulus: two sites, in `Tests/CumulusFixturesTests/ReminderFormRequestTests.swift`.
  This change fixes them.
- In prose-swift: one site, `app/models/Subscriber+Authentication.swift:108`.
  Generated apps do not treat warnings as errors, so it still builds. The
  port that next touches prose-swift adds the `_ =`. This ADR records it
  instead of hiding it.

Issue #410's criterion that "existing call sites keep compiling without
warnings" holds for every `try` and `try await` site. It does not hold for
`try?` sites, which need `_ =`. This ADR accepts that cost.

## Rails analogue and the divergence

`record.destroy` with `record.destroyed?`, and the affected-row check in
`counter_cache`'s `destroy_row`. The divergences:

- **The answer is the return value, not instance state.** A Swift value
  cannot learn after the fact that it was destroyed, and ADR 0026 §2
  refuses to add hidden instance state. So there is no `destroyed?`.
- **It reports *this* call's outcome.** Rails' `destroyed?` is `true`
  after any `destroy` call on the object, even one that affected no row.
  The counter needs whether this delete removed the row, which Rails
  checks internally. Cumulus returns that directly.
- **The decrement is the caller's line.** There are no association
  callbacks (ADR 0040 §8, ADR 0066 §4).

## Alternatives rejected

- **Return `Int` (0 or 1), like `updateAll`.** A delete by `_id` can only
  remove one document. `if try await love.delete(on:) == 1` reads worse
  than a `Bool` and invites `> 1` checks that can never be true.
  `updateAll` returns `Int` because it can match many documents.
- **A second method beside a `Void` `delete`, such as
  `deleteIfPresent(on:) -> Bool`.** It would avoid the `try?` warning, but
  it puts two spellings on one operation. A caller using the old one gets
  the double-decrement silently. Three `try?` sites don't justify it.
- **A `Void` overload and a `Bool` overload of `delete(on:)`, picked by
  context.** Overload resolution by return type is more magic than it's
  worth. A plain statement is ambiguous, or worse, quietly picks one.
- **A query-wide delete (`where(…).deleteAll`) returning a count.** It is
  not pulled by Prose here (ADR 0046 §5) and is out of scope.
- **Throwing `ModelNotFound` on a missing document.** It reverses ADR 0026
  §1 and would turn a double-submitted delete into a 500.

## Consequences

- **CumulusData:** `Model+Write.swift` changes the `delete(on:)`
  signature and doc comment. It still ignores `writeErrors`, for 0026's
  reason: no refusal of a delete by `_id` could be provoked. It returns
  `reply.deletes > 0`. No new type, and no driver type in the public API
  (`DriverBoundaryTests` stays green).
- **ADR 0026 §1** gains a note pointing here.
- **Tests (Swift Testing, real Mongo, skipping cleanly without mongod):**
  - `WriteIntegrationTests`: the first delete of a stored document
    returns `true`, the second returns `false` and doesn't throw, and a
    never-created document returns `false`.
  - `WriteIntegrationTests`: many concurrent deletes of one document see
    exactly one `true`, repeated across several documents.
  - `ReminderFormRequestTests`: `_ = try?` on its two sites.
- **Generators:** the scaffolded `destroy` and test cleanup are plain
  `try await` statements. They are unchanged and the goldens don't move.
- **#400** uses the `if … delete(on:)` shape above. Its port also adds the
  `_ =` in `Subscriber+Authentication.swift`.
- **No new dependencies, no migrations.**
