# 0054 — Array fields: `addToSet`/`pull` updates, `containsNone`, a count per element

**Status:** accepted · 2026-12-10 · extends 0046 §2 (`FieldUpdate`) and
0013 §3, §9 (conditions, grouped counts); leaves 0015 unchanged (no
driver type crosses the boundary)

Issue #350, a gap found surveying #309. Implemented by #350 itself.
Unblocks #309 (admin subscriber labels and segments); #312 (mailing-list
ids on subscribers and posts) will likely use the same operators.

## Pulling need (M3)

#309 decision 1 stores labelings as an id array on the subscriber
(`Subscriber.labelIDs: [ObjectID]`, PRD §4.1), not as a join collection.
Four Prose idioms then have no CumulusData spelling. Read from
`prose-rails`:

| Prose file | Ruby | Idiom |
|---|---|---|
| `admin/subscriber_labelings_controller.rb`, `subscriber_labeling.rb` | `subscriber_labelings.build(subscriber_label: label)` with `validates :subscriber_label_id, uniqueness: { scope: :subscriber_id }`; `destroy` | add an element once; remove it |
| `subscriber_label.rb` | `has_many :subscriber_labelings, dependent: :destroy` (and #309 also cleans `segment.criteria`) | remove an element from every document, including an embedded array |
| `queries/segment_subscribers_query.rb` | `none_of`: `scope.where.not(id: SubscriberLabeling.where(subscriber_label_id: ids).select(:subscriber_id))` | "has none of these" |
| `subscriber_label.rb` | `SubscriberLabeling.group(:subscriber_label_id).count` | a count per element, one query |

ADR 0046's `FieldUpdate` has only `set` (and `nil` → unset). Loading,
mutating and `save`-ing the array loses a concurrent admin's change and,
for a deleted label, loads every subscriber. `Condition.notIn(\.labelIDs,
…)` takes `[[ObjectID]]` and compares the whole array.
`count(groupedBy: \.labelIDs)` groups by the whole array. `any_of`
(`containsAny`) and `all_of` (repeated `.contains`, which `where` ANDs)
already work.

## The app developer's code

The #309 port:

```swift
// admin/subscriber_labelings_controller.rb — create and destroy
try await Subscriber.where(\.id == subscriber.id)
    .updateAll(.addToSet(\.labelIDs, label.id), on: req.db)
try await Subscriber.where(\.id == subscriber.id)
    .updateAll(.pull(\.labelIDs, label.id), on: req.db)

// subscriber_label.rb — dependent: :destroy, plus the segments' criteria
extension SubscriberLabel {
    func destroyCleaningReferences(on db: Database) async throws {
        try await Subscriber.where(.contains(\.labelIDs, id))
            .updateAll(.pull(\.labelIDs, id), on: db)
        try await Segment.where(.contains(\.criteria.labelIDs, id))
            .updateAll(.pull(\.criteria.labelIDs, id), on: db)
        try await delete(on: db)
    }

    /// Rails: `SubscriberLabeling.group(:subscriber_label_id).count`.
    static func subscriberCounts(on db: Database) async throws -> [ObjectID: Int] {
        try await Subscriber.where().count(groupedByElementOf: \.labelIDs, on: db)
    }
}

// queries/segment_subscribers_query.rb
switch criteria.labelMode {
case .anyOf: audience = audience.where(.containsAny(\.labelIDs, ids))
case .allOf: for id in ids { audience = audience.where(.contains(\.labelIDs, id)) }
case .noneOf: audience = audience.where(.containsNone(\.labelIDs, ids))
}
```

## Decisions

### 1. `FieldUpdate.addToSet` and `FieldUpdate.pull`

```swift
extension FieldUpdate {
    public static func addToSet<E: Encodable>(_ keyPath: KeyPath<M, [E]>, _ element: E) -> FieldUpdate
    public static func pull<E: Encodable>(_ keyPath: KeyPath<M, [E]>, _ element: E) -> FieldUpdate
}
```

- **New cases of 0046 §2's `package` enum,** as that ADR left room for.
  `updateAll`'s single `updateMany` groups them under `$addToSet` and
  `$pull` beside `$set`/`$unset`. No call site of `set` changes.
- **The element is encoded when the change is built,** as `set` encodes
  its value; the path resolves through `fieldPath(_:)`, so embedded
  arrays (`\.criteria.labelIDs`) work and a non-field KeyPath traps.
- **0046's checks apply unchanged.** `_id` traps. Two changes to the
  same or overlapping paths trap, because Mongo refuses the conflict
  (code 40). So adding two labels in one call traps; Prose never does.
- **The count stays the matched count.** Adding an element already
  present, or pulling one that is absent, still counts the document.
- **A missing field.** `addToSet` on a document lacking the array
  creates it with the one element; `pull` on one lacking it is a no-op.
- **One element per change.** No Prose call adds or removes several
  at once, so there is no `$each` or `$pullAll` form.
- **Non-optional arrays only,** which is all Prose declares.
- **Scalar elements** (ids, strings, numbers) are what this ADR pins.
  An element that encodes as a sub-document follows Mongo's own
  `$addToSet` (field-order-sensitive equality) and `$pull` (query
  matching) rules, which no test here pins; the doc comment says so.

*Rails analogue:* creating a join row under `uniqueness: { scope: }`,
`destroy` on the join row, and `dependent: :destroy`.

### 2. `Condition.containsNone`

```swift
extension Condition {
    public static func containsNone<E: Encodable>(_ keyPath: KeyPath<M, [E]>, _ values: [E]) -> Condition
}
```

- Sends `{path: {$nin: values}}`, beside `contains` (`{path: e}`) and
  `containsAny` (`$in`).
- A document whose array is empty or missing matches, as Rails'
  `where.not(id: subselect)` keeps a subscriber with no labelings.
- An empty `values` matches every document (`NOT IN ()` of nothing).
- No `containsAll`: repeated `.contains` already spells `all_of`.

*Rails analogue:* `where.not(id: Join.where(fk: ids).select(:owner_id))`.

### 3. `Query.count(groupedByElementOf:on:)`

```swift
extension Query {
    public func count<E: Hashable & Decodable>(groupedByElementOf keyPath: KeyPath<M, [E]>, on db: Database)
        async throws -> [E: Int]
}
```

- One aggregation: `$match` (the filter) → `$unwind: "$path"` →
  `$group: {_id: "$path", count: {$sum: 1}}`. Sort, skip and limit are
  ignored, as `count(groupedBy:)` ignores them. A blank text search
  returns `[:]` and sends nothing (ADR 0016 §3).
- Documents with a missing or empty array contribute nothing, and an
  element no document holds is absent from the result — as in Rails,
  where a label without labelings has no key.
- An element repeated inside one array counts each time; `addToSet`
  keeps that from happening.
- **Its own argument label.** A `count(groupedBy:)` overload on
  `KeyPath<M, [E]>` would silently change what an existing call that
  groups by a whole array means.
- No static form: a whole-collection count is `Subscriber.where()`, as
  for `count(groupedBy:)` today.

*Rails analogue:* `Join.group(:fk).count`.

## Rails analogue and the divergence

The join table, its scoped uniqueness rule, the subselect and the
grouped count all collapse onto one array field. The divergences are
deliberate:
- **Each change is one server operator,** atomic per document: no join
  rows, no uniqueness race between two "add label" clicks, no subselect.
- **KeyPath-typed throughout,** as in 0046: an element of the wrong type
  or a non-array field does not compile.

## Alternatives rejected

- **A closure on the instance, `subscriber.update { $0.labelIDs.insert(id) }`.**
  Needs a diffing proxy or macro-generated shadow type per model; more
  magic than it's worth (0046's verdict on the same idea).
- **Load, mutate, `save`.** Loses a concurrent change and loads every
  subscriber to delete one label.
- **Overloading `notIn` for `[E]` values on an array field.** It would sit
  beside the existing `notIn` (whole-array comparison) and mean
  something else under the same name.
- **A general aggregation builder.** Speculative: Prose needs one fixed
  pipeline shape.

## Consequences

- **CumulusData:** `FieldUpdate.swift` (two factories, two `Kind` cases),
  `Condition.swift` (`containsNone`), `Query+Terminals.swift`
  (`count(groupedByElementOf:on:)`). No change to `Model` or the macros.
- **Tests** (Mongo integration, skipping cleanly without mongod):
  `addToSetIsIdempotent`, `pullRemovesAcrossDocuments`,
  `pullFromEmbeddedArray`, `containsNoneExcludesAnyOverlap`,
  `countGroupedByElement`; `FieldUpdateTests` pins the update documents;
  `UpdateAllTrapTests` pins that two changes to one array trap.
- **`DriverBoundaryTests`** stays green unchanged.
- **No new dependencies, no migrations.**
