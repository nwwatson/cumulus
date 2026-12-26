# 0061 — `readonlyFields`: fields `save` never writes, so a conditional `updateAll` owns them

**Status:** accepted · 2026-12-12 · amends 0026 decision 7 · amended by 0062
and 0094 (a field inside an embedded value can be listed)

Issue #366. Found reviewing the #312 port (prose-swift#23).

## Pulling need (M3)

Prose emails a post to its mailing lists the first time it goes live. The
mail goes out only to whoever wins a claim on `subscribers_notified_at`
(`app/models/post/notifiable.rb`):

```ruby
claimed = Post.where(id: id, subscribers_notified_at: nil).update_all(subscribers_notified_at: Time.current)
SendPostNotificationsJob.perform_later(id) if claimed == 1
```

The port claims the same way with `updateAll` (ADR 0046). The claim holds in
Rails because every other `UPDATE` writes only the columns that changed, so
`subscribers_notified_at` is never put back.

In Cumulus, `save` replaces the whole document (ADR 0026 decision 7). Two
ways a claim gets undone:

- An admin edit loads a post just before `PublishScheduledPostsJob` claims
  it, then saves just after.
- A double-submitted publish form, where both requests load the draft before
  either saves.

Either way the save writes `subscribersNotifiedAt: nil` back over the claim.
The next publish claims again, and every subscriber on the list gets a
second copy of the mail. ADR 0026 decision 7 named this hazard and gave it to
M4's `lovesCount`. #312 hits it first, in M3, and here the cost is a
duplicate mass mail rather than a stale counter.

## The app developer's code

The model declares which fields `save` leaves alone. No call site changes:

```swift
@Model("posts")
struct Post {
    var id: ObjectID
    var title: String
    var status: Status
    var mailingListIDs: [ObjectID] = []
    var subscribersNotifiedAt: Date?
    // …

    /// Written only by the claim in `notifySubscribersIfNewlyPublished`.
    static var readonlyFields: [PartialKeyPath<Post>] { [\.subscribersNotifiedAt] }
}
```

```swift
// AdminPostsController.update — unchanged
var post = try await Post.find(id, on: req.db)
let previous = post.status
draft.apply(to: &post)
try await post.save(on: req.db)  // leaves subscribersNotifiedAt as stored
try await post.notifySubscribersIfNewlyPublished(from: previous, on: req.db, queue: req.queue)
```

```swift
// Post+Notifiable — unchanged: the claim is the only writer
let claimed = try await Post.where(\.id == id, \.status == .published, \.subscribersNotifiedAt == nil)
    .updateAll(.set(\.subscribersNotifiedAt, to: now), on: db)
```

M4's counter follows the same pattern: `static var readonlyFields { [\.lovesCount] }`,
with the count changed only by `updateAll(.inc(…))`.

## Rails analogue

`attr_readonly :subscribers_notified_at`. Rails writes the attribute on
`create` and leaves it out of every later `update`. Cumulus keeps that
contract and diverges in two ways:

- **Assigning the field is not an error.** Rails 7.1 can raise when a
  persisted record's readonly attribute is assigned
  (`raise_on_assign_to_attr_readonly`). A Swift struct property has no
  per-instance setter hook, so a `save` simply leaves the field out. The
  value on `self` is not refreshed either: after `save` it holds whatever
  the value carried, as Rails' in-memory attribute does.
- **It is declared with KeyPaths, not symbols.** Like `indexes` and
  `validations` (ADR 0013 §2), a renamed property is a compile error, not
  a silently ignored name.

## Decisions

### 1. `static var readonlyFields: [PartialKeyPath<Self>]` on `Model`

- It defaults to `[]`. A model that declares nothing keeps `replaceOne`,
  byte for byte.
- `create` writes every field, readonly ones included, as Rails does.
- `insert` stays verbatim (ADR 0013 §11).
- `updateAll` writes whatever it names. It is the intended writer.
- Each KeyPath must name a top-level stored field. Anything else traps when
  `save` resolves it: a computed property, a path into an embedded value
  (`\.typography.headingFont`), or `\.id`. A debug build first prints a
  message naming the model (ADR 0021), as `Index` does.
  *Amended by ADR 0062:* `@Model` now emits the `[]` default and refuses a
  body declaration that isn't typed `[PartialKeyPath<Self>]`, the protocol
  default is gone, and a bad KeyPath stops the app when `app.cumulus.models`
  is set (and `db prepare` throws), not at the first `save`.

### 2. `save` keeps replace semantics and preserves readonly fields atomically

With readonly fields declared, `save` sends one pipeline update instead of
`replaceOne`:

```js
updateOne({ _id }, [{ $replaceWith: { $mergeObjects: [
    { $literal: <the encoded model, without its readonly fields> },
    { subscribersNotifiedAt: "$subscribersNotifiedAt" }
] } }])
```

The order, validations, hooks, stamping, errors and the `ModelNotFound`
rule of ADR 0026 decisions 1 and 2 are unchanged. Probed on mongod 8:

- The stored value of each readonly field survives, whatever the model
  carries. A field that was never stored stays absent: the model's own
  value is removed before the merge, and a `"$f"` that resolves to
  nothing is dropped from the object.
- `$literal` stops a user string that starts with `$` from being read as a
  field path.
- A key the model no longer encodes is still removed, exactly as with
  `replaceOne`, because the result *is* a replacement.
- It is one write, so the server applies it atomically against concurrent
  updates. There is no read-then-write window.

Pipeline updates need MongoDB 4.2 or later. Cumulus is developed and
tested against MongoDB 8 (PRD §7).

## What it touches

- **CumulusData:**
  - the `Model` requirement and its default;
  - `save` in `Model+Write.swift`;
  - a resolver that traps on bad paths.
- **Tests:** CumulusDataTests, against a real Mongo.
- No macro change, no migration and no dependency. *(Amended by ADR 0062:
  `@Model` checks and defaults `readonlyFields`.)*
- **prose-swift:** `Post.readonlyFields`. Then the "Known race" paragraph in
  `Post+Notifiable.swift` goes.

## Rejected

- **`save(only:)` or `update(_ keyPaths:)`.** Every caller would have to
  list the fields, and miss the ones hooks set (ADR 0026 decision 7's
  objection to a `Draft`-derived `$set`). The safety belongs to the field,
  not to each call site.
- **A snapshot-and-diff `save`.** It is closer to Rails, but it needs
  instance state the value type doesn't have (ADR 0026 decision 2). It is
  more machinery than one field's needs justify.
- **`$set` of every field but the readonly ones, plus a `$unset`.** The
  `$unset` list would need the stored keys, which means a read and a race.
  The pipeline keeps replace semantics in one write.
- **Keeping the claim in a separate collection.** That is an app
  workaround for a framework gap, and #312's rules forbid it.
- **Optimistic locking on `updatedAt`.** It turns a lost claim into a
  failed admin save. It still isn't the Prose behaviour, and still nobody
  needs it (ADR 0026 decision 7).
