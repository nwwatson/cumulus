# 0026 — ODM writes: `create`/`save`/`delete`, array-literal validations, protocol hooks, full replace

**Status:** accepted · 2026-12-01 · extends 0013 §7 and §11 (supersedes neither) · amended by 0067 (§1 `delete`)

Issue #199. M2's acceptance is "write and publish a post through the Swift
admin" (PRD §5), the first time the port changes a document after
creating it. CumulusData can only `insert`. `Model+Insert.swift` says there
are no validations and no callbacks yet ("M2"). ADR 0013 §7 hands
timestamp maintenance to M2's writes, and §11 leaves the dirty-tracking
choice to M2.

This ADR settles the write surface #203–#206 implement. It interlocks with
#200 (how a form's failure becomes a 422) and #201 (how errors reach a
template), and leaves both of those decisions to them.

## What Prose needs

Read from `prose-rails`. This list is the requirement; nothing past it is
designed here.

| Model | Rails | Kind |
|---|---|---|
| Post | `validates :title, presence: true` | validation |
| Post | `validates :meta_description, length: { maximum: 160 }, allow_blank: true` | validation |
| Post | `slugged_from :title` → `slug` presence, uniqueness, `SLUG_FORMAT` with a custom message (`concerns/sluggable.rb`) | validation |
| Post | `before_validation :generate_slug` when blank: `title.parameterize`, then `-1`, `-2`, … until unique | callback |
| Post | `before_save :update_body_plain` (`post/searchable.rb`), then `:calculate_reading_time` (`max(ceil(words / 238), 1)`) | callback |
| User | `normalizes :email` (strip, downcase); email presence, case-insensitive uniqueness, format (`concerns/identity_backed.rb`) | normalization + validation |
| User | password complexity only `if password.present?` (`validators/password_complexity_validator.rb`) | validation |
| User | `before_validation :build_identity_if_needed, on: :create` | callback that writes another collection |
| Session | `before_create`: `token = SecureRandom.urlsafe_base64(32)`, `expires_at ||= 14.days.from_now` | callback |
| Category, Tag | name presence and uniqueness; slug presence, uniqueness and format, **not** uniquified | validation |

No M2 model uses an after-callback. Prose's `after_commit` hooks
(`post/notifiable.rb`, `webhookable.rb`, `federatable.rb`) are M3.

## The canonical example

```swift
@Model("posts")
struct Post: Equatable {
    var id: ObjectID
    var title: String
    var slug: String
    var metaDescription: String?
    var bodyHTML: SafeHTML
    var bodyPlain: String
    var readingTimeMinutes: Int = 0
    var createdAt: Date
    var updatedAt: Date
    // …

    static var validations: [Validation<Post>] {
        [
            .presence(\.title),
            .length(\.metaDescription, max: 160),
            .presence(\.slug),
            .format(\.slug, Slug.format, message: "must be URL-safe (lowercase letters, numbers, hyphens)"),
            .unique(\.slug),
        ]
    }

    mutating func beforeValidation(_ write: WriteContext) async throws {
        if slug.isEmpty, !title.isEmpty {
            slug = try await Slug.unique(from: title, for: self, on: write.db)   // app code
        }
    }

    mutating func beforeSave(_ write: WriteContext) async throws {
        bodyPlain = PlainText.from(bodyHTML)                                   // app code (#218)
        readingTimeMinutes = max(Int((Double(bodyPlain.split(whereSeparator: \.isWhitespace).count) / 238).rounded(.up)), 1)
    }
}

@Model("sessions")
struct Session {
    var id: ObjectID
    var userID: ObjectID
    var token: String = ""
    var expiresAt: Date?
    // …
    mutating func beforeCreate(_ write: WriteContext) async throws {
        token = SecureToken.urlSafe(bytes: 32)                                 // #209
        if expiresAt == nil { expiresAt = write.now.addingTimeInterval(14 * 86_400) }
    }
}
```

Controller code. The response shape (`.invalid`, `.redirect`) is #200's;
this ADR fixes only what is thrown:

```swift
var post = Post(draft: draft, authorID: author.id)
do {
    try await post.create(on: req.db)
} catch let invalid as ValidationFailed<Post> {
    // invalid.errors[\.title]       → ["can't be blank"]
    // invalid.errors.fullMessages   → ["Title can't be blank", "Slug has already been taken"]
}

var post = try await Post.find(\.slug, slug, on: req.db)
post.title = draft.title
try await post.save(on: req.db)      // ValidationFailed, or ModelNotFound if the document is gone
try await post.delete(on: req.db)
```

## Decisions

### 1. `create`, `save` and `delete`; `insert` stays raw

- **`create(on:)`:** a `mutating … async throws` method that writes a
  new document. It runs the hooks and validations below, stamps both
  timestamps and inserts.
- **`save(on:)`:** a `mutating … async throws` method that writes an
  existing document. It runs the hooks except `beforeCreate`, stamps
  `updatedAt`, and replaces the document by `_id` (decision 5).
  - If no document matched, it throws the existing `ModelNotFound<M>`.
  - It never upserts: a missing document is a programmer error or a
    concurrent delete, not a create.
- **`delete(on:)`:** removes the document by `_id`.
  - It runs no hooks.
  - It does not throw when the document is already gone. Rails'
    `destroy` on a deleted record does not raise either, and a double
    submit of a delete form should not 500.
  - It now returns whether this call removed the document (ADR 0067);
    nothing else here changes.
  - There are no cascades. Prose's `dependent: :destroy` associations
    are deleted by app code where M2 needs them (sessions on sign-out).
- **`insert(on:)` and `insert(_:on:)`** are unchanged (ADR 0013 §11):
  - no validations, no hooks and no stamping;
  - the path for the importer (#122), for seeds (ADR 0025's
    `firstOrInsert`), and for writes that must carry values verbatim.

Create and save are separate methods because a Swift value doesn't know
whether it has been persisted. Rails' `new_record?` reads instance
state, and decision 2 refuses to add instance state. `beforeCreate` (the
session token) must know which case it is *before* the write, so an
upsert that discovers the answer afterwards can't serve.

The write order is Rails':
1. `beforeValidation`;
2. validations — a failure throws `ValidationFailed`, and nothing below
   runs;
3. `beforeSave`;
4. `beforeCreate` (create only);
5. timestamp stamping;
6. the write.

A hook that throws aborts the write and propagates its own error
unchanged.

*Rejected:* a single `save` upserting by `_id`. The hooks would have to
guess the operation before the write, and the server's answer arrives
too late.

### 2. Validation failure is a thrown `ValidationFailed<M>`

`ValidationFailed<M: Model>: Error, Sendable` carries
`errors: ValidationErrors<M>`. The model value is untouched apart from
what its hooks changed (for example a generated slug), so a 422 re-render
shows exactly what the user submitted.

*Rejected:* Rails' `save -> Bool` with `record.errors`. A struct can only
hold errors in a stored property. A member macro adding one changes the
memberwise initializer the importer, seeds and tests construct models
with, and it changes the Codable shape. That is exactly why ADR 0013 §11
rejected a stored `_changes`. A thrown error is also the idiomatic Swift
failure channel, and #200's outcome type turns it into a 422.

### 3. `ValidationErrors<M>` is keyed by `FieldPath`

- **Storage:** an ordered list of `(field: FieldPath?, message: String)`
  entries. A nil field is a base error, Rails' `errors.add(:base, …)`.
- **Reading by KeyPath:** `errors[\.title]` resolves the path through
  `M.fieldPath(_:)` (ADR 0013 §2). Storing the KeyPath itself is
  impossible: `PartialKeyPath` is not `Sendable`, the same constraint
  that shaped ADR 0013 §2.
- **`fullMessages`:** Rails' "Title can't be blank" form. The field
  name is humanized from its path: camel case split, first letter
  capitalized, so `metaDescription` reads "Meta description" and the
  dotted path `seo.title` reads "Seo title".
- **Message wording** follows Rails' English defaults:
  - "can't be blank";
  - "is too long (maximum is 160 characters)";
  - "is invalid";
  - "has already been taken".

  A rule's `message:` replaces its default. There is no i18n (PRD
  non-goal).
- **Templates (#201):** templates import only CumulusView, and #166 says
  they can't name a CumulusData type. So `ValidationErrors<M>` cannot be
  a `@template` prop as things stand. #201 must close #166 for this type
  or define a CumulusView-side projection. This ADR records the
  constraint and leaves that choice to the forms ADR.

### 4. Validations are an array literal of KeyPath rules

```swift
static var validations: [Validation<Self>] { get }          // Model requirement, default []
```

The rule set has five kinds, each pulled by the table above:

| Rule | Passes when | Default message |
|---|---|---|
| `.presence(\.f)` | `String`: non-empty after trimming whitespace. `Optional`: non-nil, and non-blank if it is a string. `Array`: non-empty. | can't be blank |
| `.length(\.f, max:)`, `.length(\.f, min:)` | nil or empty passes (Rails' `allow_blank`); otherwise the character count is within the bound | is too long (maximum is N characters) / is too short (minimum is N characters) |
| `.format(\.f, regex, message:)` | nil or empty passes; otherwise the whole string matches | is invalid |
| `.unique(\.f)` | no other document in the collection has the same value (decision 6) | has already been taken |
| `.custom { model, errors in … }` | the closure adds nothing; it is `async` and gets the `WriteContext` | — |

Points the table doesn't settle:
- **Rules combine** by listing several rules for the same field. Prose's
  `slug` takes three.
- **Password complexity** is a `.custom` rule in the generated User
  (#212). It needs the plaintext, which never touches a stored field.
  The rule reads a non-stored `password` property, so a model can carry
  input fields that `@Model`'s Codable skips. ADR 0013 already lets
  computed properties exist; a *stored* non-persisted property is
  #212's to design, with this ADR's `.custom` as the hook.
- **No conditional (`if:`) argument.** Prose's two conditional rules
  are expressed without it:
  - password complexity is a `.custom` rule that returns early on nil;
  - the scheduled-post future check is M3, with scheduling.

The array shape follows ADR 0013 §8. A result builder on a protocol
requirement that a macro extension conforms to does not infer reliably;
`indexes` hit this, and commas cost nothing.

**Probe (2026-12-01):** a rule built from a KeyPath literal works under
strict concurrency with `-warnings-as-errors`, on Apple Swift 6.4.2
(macOS) and Swift 6.2.4 (`swift:6.2-noble`). The rule's factory takes
`KeyPath<M, V> & Sendable` and captures it in the rule's `@Sendable`
check closure; SE-0418 infers the literal as `Sendable`. A rule resolves
its `FieldPath` once, at construction.

*Rejected:* the PRD §4.1 builder `Validate(\.title, .presence,
.length(max: 200))`. It has the builder-inference problem above, and
nesting rule kinds inside one `Validate` call needs an extra protocol
layer for no gain over listing rules.

### 5. Hooks are protocol methods, not closure lists

```swift
protocol Model {
    mutating func beforeValidation(_ write: WriteContext) async throws   // default: nothing
    mutating func beforeSave(_ write: WriteContext) async throws         // default: nothing
    mutating func beforeCreate(_ write: WriteContext) async throws       // default: nothing
}

public struct WriteContext: Sendable {
    public enum Operation: Sendable { case create, update }
    public let db: Database
    public let operation: Operation
    public let now: Date            // the instant stamped into timestamps; tests pin it
}
```

- **One hook per phase.** A model with two concerns in one phase
  (Prose's `Searchable` and reading time are both `before_save`) calls
  them explicitly, in the order it writes them. That is the order Rails
  would run them; here it is visible.
- **Hooks are `async` and get the database,** so they can query (slug
  uniqueness) and write other documents (User's Identity).
- **No transactions.** A hook that creates another document (User's
  Identity) is not rolled back if the outer write then fails. PRD §8 Q4
  leans against transactions, and the generated User (#212) has to
  order its work so that an orphaned Identity is harmless.
- **No after-callbacks.** `afterCreate` and `afterSave` arrive with the
  first need an explicit call cannot meet. An app writes the line after
  `create` or `save`. *Amended by ADR 0040 decision 8:* M3's post
  notification, Prose's `after_commit` in `notifiable.rb`, was expected to
  be that need; it is met by an explicit, idempotent call instead.

*Rejected:* PRD §4.1's `static var callbacks: Callbacks<Post> {
BeforeSave { … } }`. It is a builder of closures where plain methods do
the job; it is more magic than it's worth. Stacked callbacks are Rails'
answer to concerns adding hooks by `include`. Swift has no
`included do … end`, so stacking would only make the run order harder
to see.

### 6. Uniqueness: a pre-check plus the unique index as the backstop

- **The pre-check.** `.unique(\.slug)` queries `slug == value,
  _id != self.id`. Excluding the model's own `_id` lets an unchanged
  document save, and on create the fresh id matches nothing.
- **The race.** Two writers can both pass the pre-check, so the declared
  unique index (ADR 0013 §8) is the real guarantee.
- **Mapping the duplicate-key error.** When the write fails with code
  11000, `create`/`save` map it back to a field error:
  - if the message names the generated name of one of `M.indexes`'
    *single-field unique* indexes (`IndexPlan`'s naming), it becomes
    "has already been taken" on that field, thrown as `ValidationFailed`;
  - any other 11000 is rethrown unchanged (`InsertFailed`, or the
    update equivalent).
- **No `caseInsensitive:` option.** Prose's only case-insensitive rule
  is User email, which is normalized to lowercase in `beforeValidation`
  first (Rails' `normalizes`). A case-insensitive rule plus a plain
  unique index would disagree anyway; the index needs a collation, which
  ADR 0013 §8 doesn't model. #204's `caseInsensitive` criterion is
  dropped.

### 7. Partial updates: none — `save` replaces the document

*Amended by ADR 0061:* a model may declare `readonlyFields`. `save` leaves
those fields as stored, which keeps a conditional `updateAll` claim from
being undone (#366). It still replaces every other field.

`save` sends `replaceOne({ _id }, document)` with the whole encoded
model. There is no snapshot, no diff and no `$set`. ADR 0013 §11's open
choice is answered with neither option, and #206 closes on this ADR.

M2 has one admin editing one form, and no field is written by anyone
else while an edit form is open. Partial updates would buy nothing
observable and cost either a stored snapshot (the memberwise and Codable
problem in decision 2) or a coupling of the ODM to form drafts.

**The known cost, owned by M4.** Loves (`lovesCount`) will be written
concurrently with admin edits. An edit form saved after a love has been
recorded would write back the stale count. M4's counter design must
either increment with a targeted `$inc` *and* keep counters out of
`save`, or re-read before replacing. That decision is M4's, and this ADR
names it so it is not discovered in production.

*Rejected:*
- a macro-emitted stored snapshot (decision 2's problem);
- `$set` derived from the `Draft`. It misses fields the hooks set
  (`readingTimeMinutes`, `bodyPlain`), and it makes CumulusData know
  about forms;
- optimistic locking on `updatedAt`. Rails Prose has none, and it is a
  speculative feature until two writers actually exist (M4).

### 8. Timestamps are stamped by a macro-emitted method

ADR 0013 §7 recognizes `createdAt: Date` and `updatedAt: Date` by name,
and M2 maintains them:
- `Model` gains `mutating func stampTimestamps(at: Date, creating:
  Bool)` with a no-op default.
- `@Model` emits the real implementation for whichever of the two
  properties the struct declares with type `Date`, each on its own, as
  Rails stamps each column it finds:
  - `createdAt` is set on create;
  - `updatedAt` is set on create and on save.

  There is no runtime reflection. The macro already reads the stored
  properties (`StoredProperties.swift`).
- `insert` never stamps; imported values stay verbatim (ADR 0013 §7).
- `WriteContext.now` is the instant used. `Database` supplies it from a
  clock that tests replace, so timestamp tests compare exact values
  rather than sleeping.

A struct may declare just one of the two; existing test models declare
only `createdAt`. A property with either name but a type other than
`Date` (for example `Date?`) is not stamped. That case is left alone
rather than diagnosed: no model in Cumulus or prose-swift has one.

*Rejected:* a macro diagnostic for "only one timestamp declared". Rails
accepts either column alone, and Cumulus's own test models do the same.

## Rails analogue and the divergence

The Rails pieces are ActiveModel::Validations, ActiveRecord::Callbacks,
`create`/`save`/`destroy`, `normalizes` and automatic timestamps. The
divergences are deliberate:
- validations are compile-checked KeyPath rules in an array literal,
  not runtime class macros with symbol names;
- callbacks are protocol methods, so composing them is explicit (Swift
  has no `send`);
- failure is a thrown value, because errors can't live on a struct
  without changing its shape;
- create and update are separate calls, because a value has no
  `new_record?`;
- dirty tracking is absent by verdict, not by omission.

## Consequences

- **#203** implements `create`, `save`, `delete`, `WriteContext` and
  stamping. **#204** implements the rules, `ValidationErrors` and the
  11000 mapping; its `caseInsensitive` criterion is dropped.
  **#205** implements the hooks; its `AfterCreate` criteria move to M3.
  **#206** closes, referencing decision 7.
- **#212** (`cumulus g auth`) designs where a model keeps
  non-persisted input such as `password`, using `.custom` and the
  hooks.
- **#201** must make `ValidationErrors` reachable from templates, either
  through #166 or a CumulusView projection (decision 3).
- **M4's counter design** inherits decision 7's stale-count hazard.
- **CumulusData:**
  - `Model` gains `validations`, the three hooks and `stampTimestamps`,
    all defaulted, so every existing model compiles unchanged;
  - new files: `Model+Write.swift`, `Validation.swift`,
    `ValidationErrors.swift`, `ValidationFailed.swift` and
    `WriteContext.swift`.
- **CumulusDataMacros:** emits `stampTimestamps`.
- **No new dependencies, no migrations.**
