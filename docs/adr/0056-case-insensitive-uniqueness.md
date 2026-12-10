# 0056 — Case-insensitive uniqueness: a collation-backed unique index and `.unique(_:caseSensitive: false)`

**Status:** accepted · 2026-12-10 · extends 0026 §6 (uniqueness and the
duplicate-key error), 0030 §4 (`.unique`) and 0013 §8 (indexes, `db
prepare`); leaves 0015 unchanged (no driver type crosses the boundary)

Issue #353, a gap found surveying #309. Implemented by #353 itself.
Unblocks #309's label form ("a blank or duplicate name re-renders the
form with a 422 and the error").

## Pulling need (M3)

`prose-rails/app/models/subscriber_label.rb`:

```ruby
validates :name, presence: true, uniqueness: { case_sensitive: false }
```

"VIP" and "vip" are one label, but the label keeps the case it was typed
in: the name is display text. `ValidationRule.unique` compares exactly,
and `Index` has no collation, so neither the check nor the race-closing
index can be case-insensitive. The app-side workarounds are a shadow
`nameKey` field (its error lands on the wrong field) or a `.custom` rule
that loads every label (and leaves the race open).

**#307's email is a different case.** prose-swift `master` stores
`Subscriber.email` trimmed and lowercased in `beforeValidation`, with a
plain `Index(\.email, unique: true)`, because Rails does the same
(`normalizes :email`): the stored case of an email does not matter.
Normalising stays the tool for that. This ADR adds the tool for text that
must keep its case; it does not replace #307's.

## The app developer's code

```swift
@Model("subscriber_labels")
struct SubscriberLabel {
    var id: ObjectID
    var name: String
    var color: String

    static var indexes: [Index<SubscriberLabel>] {
        [Index(\.name, unique: true, caseInsensitive: true)]
    }

    static var validations: [ValidationRule<SubscriberLabel>] {
        [
            .presence(\.name), .unique(\.name, caseSensitive: false),
            .presence(\.color), .format(\.color, hexColor, message: "must be a valid hex color (e.g. #6B7280)"),
        ]
    }
}
```

A create of "vip" beside a stored "VIP" throws `ValidationFailed` with
"has already been taken" on `name`, whether the rule's check or the
index (two writers racing) refuses it. The controller re-renders the
form with a 422, as for any validation error.

## Decisions

### 1. `Index(_:unique:sparse:caseInsensitive:)`

- `caseInsensitive: true` creates the index with the collation
  `{locale: "en", strength: 2}`: ICU's secondary strength, which ignores
  case but not accents ("vip" = "VIP", "cafe" ≠ "café").
- **The locale is fixed.** Prose is English-only and CLAUDE.md rules out
  i18n; a locale parameter would be speculative.
- **The name is Mongo's default** (`name_1`), which ignores collation.
  So `duplicateKeyFailure` (ADR 0026 §6) finds the declared index by
  name and puts the error on `name` with the rule's message.
  *Corrected at implementation (#353):* the server's E11000 message for
  a collation index carries `collation: { … }` between the index name
  and `dup key:` (MongoDB 8.x). `duplicateKeyFailure` accepts that form
  for a case-insensitive index; the name is still matched whole. The
  test `caseInsensitiveIndexRefusesAnotherCase` pins it.
- **`db prepare` compares collation.** The live index's listed collation
  is read back. The server fills in every collation default when it lists
  one; a listing equal to `{locale: "en", strength: 2}` plus those
  defaults reads as case-insensitive. Any other collation stays an
  option the declaration cannot express, as today. A plain `name_1`
  against a case-insensitive declaration (or the reverse) is therefore a
  conflict; `--force` replaces it, and its proof index (#258) carries the
  collation, so the proof refuses data that already collides in another
  case.
- The definition reads `{ name: 1 } unique case-insensitive`.
- Text indexes take no collation (Mongo refuses one on a text index), so
  `.text(…)` has no such parameter.
- It is not restricted to `String` keys: collation only affects string
  comparison, and Mongo accepts it on any index.

### 2. `.unique(_:caseSensitive:message:)` on `String` and `String?` fields

```swift
extension ValidationRule {
    public static func unique(
        _ keyPath: KeyPath<M, String> & Sendable, caseSensitive: Bool, message: String = "has already been taken"
    ) -> ValidationRule
    public static func unique(
        _ keyPath: KeyPath<M, String?> & Sendable, caseSensitive: Bool, message: String = "has already been taken"
    ) -> ValidationRule
}
```

- With `caseSensitive: false` the check is the existing query
  (`{name: value, _id: {$ne: id}}`) sent with the same collation, so it
  uses the case-insensitive index and agrees with it exactly — the rule
  and the index cannot disagree about what "the same" means.
- `caseSensitive: true` is the existing rule; the label is required (no
  default), so `.unique(\.name)` keeps its meaning.
- Only `String` fields: case has no meaning for other types, and a
  generic overload would let `caseSensitive: false` on an `Int` compile.
- The doc comment says to declare the matching
  `Index(…, unique: true, caseInsensitive: true)`; as in ADR 0026 §6, the
  index is what closes the race. Nothing checks that the two agree —
  `.unique(\.slug)` without an index is not checked today either.

*Rails analogue:* `validates :name, uniqueness: { case_sensitive: false }`.

### 3. Queries are unchanged

`where(\.name == "vip")` stays an exact match. `Query` gets no collation
API: Prose's label code never looks a label up by name. If a port needs
a case-insensitive lookup, that is a new gap.

## Rails analogue and the divergence

Rails checks with `LOWER(name) = LOWER(?)` (ASCII-only on SQLite) and has
no index behind it unless the app adds a functional one. Here:
- **The index enforces it**, so two concurrent creates of "VIP" and
  "vip" cannot both succeed.
- **Unicode case folding** (ICU strength 2) is broader than SQLite's
  ASCII `LOWER`; for label names the difference is harmless.

## Alternatives rejected

- **A normalised shadow field (`nameKey`) with the error redirected to
  `name`.** A second stored field kept in step plus an error-redirect API
  to maintain: more magic than it's worth when Mongo has collation.
- **A case-insensitive regex (`^…$`, `i`) in the check.** It cannot use
  the index, and its idea of case differs from the index's, so the check
  and the index could disagree.
- **`.custom` loading every label.** App code doing the framework's job,
  with the race left open.
- **Generalising #307's normalisation.** Lowercasing the stored name
  loses the case the admin typed.

## Consequences

- **CumulusData:** `Index.swift` (`caseInsensitive`), `IndexPlan.swift`
  (`IndexSpecification`/`LiveIndex` carry it; definition text),
  `IndexPreparer.swift` (create and proof send the collation; the
  listing is read back), `ValidationRule.swift` (the two overloads),
  `Model+Write.swift` (`duplicateKeyFailure` reads the collation form of
  the refusal).
- **Tests:** `IndexPlanTests` (matching, conflict and definition);
  integration: a save in another case is refused by the rule
  (`caseInsensitiveUniqueRuleRefusesAnotherCase`) and by the index when
  the rule is absent (`caseInsensitiveIndexRefusesAnotherCase`, mapped
  to the field error); `db prepare` creates the index, is a no-op on a
  second run, and reports a plain `name_1` as a conflict that `--force`
  replaces, and whose proof refuses data already colliding in another
  case (`forceProofRefusesCollidingData`); `LiveIndexTests` decodes the
  collation as the server lists it.
- **`DriverBoundaryTests`** stays green unchanged.
- **No new dependencies, no migrations.**
