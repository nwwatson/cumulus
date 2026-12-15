---
title: "ODM: atomic counter increments on a query (`.increment`), for `lovesCount`"
labels: [complexity:medium, area:odm, kind:feature, needs-adr]
depends_on: []
---
## Milestone & why now
M4. Loves carry `belongs_to :post, counter_cache: true`
(`app/models/love.rb`), so `posts.loves_count` moves on every love and
unlove. ADR 0026 decision 7 names the hazard and gives it to M4: an admin
`save` replaces the whole document, so a save that runs after a love has
been counted writes back the stale count. That ADR left two ways out: "a
targeted `$inc` and keep counters out of `save`", or a re-read.

The pieces already exist:
- ADR 0061/0062 added `readonlyFields`. ADR 0061 names
  `static var readonlyFields { [\.lovesCount] }` as M4's pattern.
- ADR 0046 reserved the spelling `.increment(\.lovesCount, by: 1)` as a
  future `FieldUpdate` factory.

`FieldUpdate` today has `set`, `addToSet` and `pull`. There is no
`$inc`.

The ADR 0046 amendment is small, but it is new API, so it runs through
`/design-api`.

## App-developer API
```swift
@Model("posts") struct Post {
    …
    var lovesCount: Int = 0
    static var readonlyFields: [PartialKeyPath<Post>] { [\.lovesCount] }
}

// LovesController.create, after a Love was inserted:
try await Post.where(\.id == post.id).updateAll(.increment(\.lovesCount, by: 1), on: req.db)
// destroy, after a Love was deleted:
try await Post.where(\.id == post.id).updateAll(.increment(\.lovesCount, by: -1), on: req.db)
```

The amendment must decide:
- **The types allowed.** `Int` and the fixed-width integers; `Double`
  only if something needs it. A KeyPath to a non-numeric field is a
  compile error.
- **Optional counters.** `$inc` on a missing field sets it. Decide
  whether `KeyPath<M, Int?>` is allowed.
- **No floor.** Rails' `decrement_counter` does not floor at 0 either.
  Say so in the doc comment.
- **Combining.** `.increment` combines with `set` in one call under ADR
  0046's path-conflict trap.

## Rails analogue / deliberate divergence
`counter_cache: true`, `increment_counter`, `update_counters`. The
divergence is that Cumulus has no association callbacks, so the app
calls the increment explicitly after the insert or delete. The ADR 0040
§8 rule applies: the explicit line wins over a hidden hook.

## Acceptance Criteria
- [ ] ADR 0046 is amended (or a short ADR is accepted) answering the
      four points above.
- [ ] `.increment(\.x, by: n)` sends `$inc`. Two hundred concurrent
      increments of 1 leave the counter at exactly +200. Test
      `concurrentIncrementsAreAtomic`.
- [ ] A negative `by:` decrements. Test `incrementByNegativeDecrements`.
- [ ] Incrementing a non-numeric field does not compile. Add a
      compile-fail test in the existing `CompileFailTests` harness.
- [ ] A `save` of a copy loaded before an increment does not undo the
      increment when the field is in `readonlyFields`. Test
      `saveAfterIncrementKeepsCount`. This pins ADR 0026 decision 7's
      hazard as closed.
- [ ] `.increment` and `.set` on the same path in one call traps, as
      ADR 0046 does for repeated paths.

## Tests
Mongo integration (a real mongod; skips cleanly when absent) and
compile-fail.

## Out of scope
- `counter_cache` as a declaration on a reference field.
- `$mul`, `$min`, `$max`, `$push`.
- Recomputing a drifted counter (`reset_counters`). File it if the demo
  shows drift.
