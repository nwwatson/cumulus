# Issue #204: ODM: declarative validations with field-keyed errors and uniqueness against the live database

> **Settled 2026-12-03.** The user accepted `ValidationRule` and the defaults
> for Open Questions 1 to 8. They are recorded in
> `docs/adr/0030-validation-rule-names-and-semantics.md`, which is the
> authority wherever the text below still calls them open or blocking.
> Order of Operations step 0 is done.

## Understanding

`create(on:)` and `save(on:)` (#203) write whatever they are given. M2's
post form needs a 422 re-render with field errors, and the generated User
needs the same for setup. #204 adds the rule set of ADR 0026 decision 4,
the error value of decisions 2 and 3, and the duplicate-key mapping of
decision 6:

- `Model` gains `static var validations`, defaulted to `[]`.
- `create` and `save` run the rules before they write. A failure throws
  `ValidationFailed<M>` carrying `ValidationErrors<M>`; nothing is written
  and the caller's value is left exactly as it was.
- `.unique` queries the live collection, excluding the model's own `_id`.
- A code-11000 refusal on a declared single-field unique index becomes the
  same field error instead of `InsertFailed`/`UpdateFailed`.
- `insert` stays raw: no rule runs.

**ADR 0026 is the authority** where it and the issue body differ (the
issue already says so: no `caseInsensitive:`, no `if:`).

### Blocker found while planning: the type name `Validation` is taken by Vapor

ADR 0026 decision 4 spells the rule type `Validation<Self>`. Vapor declares
a public top-level `struct Validation`
(`.build/checkouts/vapor/Sources/Vapor/Validation/Validation.swift:1`).
ADR 0023 decision 4 forbids a public CumulusData type from reusing a Vapor
top-level name, and `PublicTypeNameTests` (ADR 0024) enforces it.

Probed 2026-12-03 on Swift 6.4.2 macOS against the real modules (a scratch
copy of `master` with this plan's sketch applied):

| File imports | `static var validations: [Validation<NPost>] { [.presence(\.title)] }` |
|---|---|
| CumulusData, Foundation | compiles |
| CumulusData, Foundation, Vapor | `error: cannot specialize non-generic type 'Validation'` — Vapor's type wins silently, there is no ambiguity diagnostic |
| same, spelled `CumulusData.Validation<NPost>` | compiles |

A file importing only Foundation and Vapor resolves `Validation`, and
reports `cannot find type` for `ValidationRule`, `ValidationErrors` and
`ValidationFailed`. So `Validation` would turn `PublicTypeNameTests` red
(the "cannot find" direction), and every file that imports Vapor beside
CumulusData — every Cumulus test file, and any app file that declares a
model next to a controller — would fail with a message that never
mentions Cumulus. ADR 0026's own probe did not import Vapor.

Accepted ADRs are not edited (`docs/adr/README.md`), and ADR 0024 says the
remedy is a rename decided through `/design-api`. **The pipeline stops
here until a short record extending ADR 0026 names the type.** This plan
is written against the recommended name **`ValidationRule<M>`** (ADR 0026
already calls these "rules" throughout; the name is free on the probe
above; the sketch built and passed with it). If the record picks another
name, substitute it mechanically: file name, type name, nothing else
changes.

### Interpretations this plan is written against

Each is a spelling ADR 0026 leaves open or states loosely. They should be
confirmed in the same extending record (see Open Questions); all were
probed.

1. **`.format` takes the regex through an `@autoclosure @Sendable`.**
   `Regex` is not `Sendable` on either toolchain (probed: `type
   'Regex<Substring>' does not conform to the 'Sendable' protocol`), so a
   rule cannot capture one in its `@Sendable` closure, and Swift itself
   refuses `static let format = /…/` (`static property 'format' is not
   concurrency-safe`). The factory therefore takes
   `_ regex: @autoclosure @escaping @Sendable () -> Regex<Output>`. The
   call site is exactly the ADR's — `.format(\.slug, Slug.format, message:
   …)` or `.format(\.slug, /[a-z]+/)` — and the rule builds the regex each
   time it checks. What it costs the app: `Slug.format` must be a computed
   static (`static var format: Regex<Substring> { /…/ }`). Passing a local
   regex variable is a compile error (`implicit capture of 'local'
   requires that 'Regex<Substring>' conforms to 'Sendable'`), which is
   honest. No `@unchecked Sendable` is used.
2. **`.custom` takes three parameters:** `{ model, errors, write in … }`
   with the type `@Sendable (M, inout ValidationErrors<M>, WriteContext)
   async throws -> Void`. The ADR's table shows two and says it "gets the
   `WriteContext`"; a closure cannot receive it implicitly.
3. **"Blank" means nil, empty, or whitespace only,** for `.presence`,
   `.length` and `.format` alike (`allSatisfy(\.isWhitespace)`). The ADR
   says "nil or empty passes (Rails' `allow_blank`)". Run against
   ActiveModel 8.1.4.1: `allow_blank` lets a whitespace-only string
   through both `maximum` and `minimum`. One predicate for all three rules
   also means a whitespace-only slug gets "can't be blank" and nothing
   else.
4. **`.unique` over an optional field skips the pre-check when the value
   is nil.** With a single generic factory the nil is queried as
   `{ field: null }`, which matches every document lacking the field:
   probed, a second document with a nil `handle` was refused "Handle has
   already been taken" although the collection's *sparse* unique index
   allows it. With the optional overload the index decides: a sparse index
   admits many nils, a non-sparse one refuses the second with `dup key: {
   handle: null }` (probed), and that refusal maps to the same field
   error. No Prose model has an optional unique field; the overload exists
   because `V = String?` satisfies the generic factory and would otherwise
   compile into the wrong behaviour.
5. **The duplicate-key mapping does not need a `.unique` rule.** ADR 0026
   decision 6 keys it on `M.indexes` alone. When a `.unique` rule for that
   field exists, its `message` is used, so the backstop and the pre-check
   give the same error (the issue's words); otherwise the default.
6. **`ValidationErrors` is written through `add(_:_:)` and
   `add(base:)`.** The ADR fixes how errors are read and stored, not how a
   `.custom` rule adds one. Both the adder and the subscript resolve the
   KeyPath through `Condition<M>.path(_:)`, so a KeyPath that is not a
   stored field traps like every other path-taking API (ADR 0013 §2; the
   message prints in debug builds only, ADR 0021).
7. **Length counts Swift `Character`s** (`String.count`). Ruby's `length`
   counts code points, so a family emoji is 1 here and 7 there. The ADR
   says "character count".

### Known divergences from Rails Prose that ADR 0026 already owns

Recorded so nobody "fixes" them:

- A blank slug gives one message here ("Slug can't be blank"). Rails
  Prose gives two, because `sluggable.rb`'s `format:` has no
  `allow_blank` (run: `["Slug can't be blank", "Slug must be URL-safe"]`).
  ADR 0026 decision 4: format passes on blank.
- `authorID` humanizes to "Author id"; Rails' `humanize` drops a trailing
  `_id` ("Author"). ADR 0026 decision 3 specifies only the camel-case
  split.

### Facts verified while planning (2026-12-03)

- **Rails wording** (`activemodel-8.1.4.1/lib/active_model/locale/en.yml`,
  `activerecord` for `taken`): `can't be blank`; `is too long (maximum is
  %{count} characters)` with `one:` → `1 character`; `is too short
  (minimum is %{count} characters)`, same plural; `is invalid`; `has
  already been taken`; full message `%{attribute} %{message}`;
  `RecordInvalid` reads `Validation failed: ` + the full messages joined
  by `, `.
- **Server replies** (`mongo:8` = 8.2.6, both `ok: 1`):
  - insert: `E11000 duplicate key error collection: <db>.<coll> index:
    slug_1 dup key: { slug: "a" }`
  - update: the same text behind `Plan executor error during update ::
    caused by :: `
  - embedded field: `index: seo.slug_1 dup key: { seo.slug: "s" }`
  - compound: `index: slug_1_title_1 dup key: { slug: "a", title: "t" }`
  - duplicate `_id`: `index: _id_ dup key: { _id: 1 }`
  - two unique indexes violated at once: one `writeErrors` entry, for one
    of them.
  - The reply also carries `keyPattern`, but MongoKitten's
    `MongoWriteError` exposes only `index`, `code` and `message`
    (`MongoCore/CommandPrimitives.swift`), so the message is parsed.
  - A collection name and a duplicated *value* both appear verbatim in the
    message; the value is user input. The match must therefore be anchored
    (see step 5), never a bare `contains(index.name)`.
- `MongoDatabase.name` is public (`MongoKitten/MongoDatabase.swift:81`);
  `db.mongo.name` gives the `<db>` half of the namespace.
- **Signatures** (the public surface below) typecheck and run under
  `-swift-version 6 -warnings-as-errors` on Swift 6.4.2 macOS and Swift
  6.2.4 `swift:6.2-noble` in a stub-protocol probe, and on 6.4.2 against
  the real modules with an `@Model` struct declaring `validations` in its
  body. Overload picks, run: `String` → the string rule; `String?` → the
  optional-string rule (blank fails); `Date?`/`Int?` → the generic
  optional rule; `[String]` → the array rule.
- Compile-time refusals, same wording on both toolchains:
  `.presence(\Category.name)` in `[ValidationRule<Post>]` → `cannot
  convert value of type 'KeyPath<Category, String>' to expected argument
  type 'KeyPath<Post, String>'`; `.presence(\.titel)` → `value of type
  'Post' has no member 'titel'`. `.presence(\.views)` on an `Int` → `no
  exact matches in call to static method 'presence'` (6.4.2 only).
- The race can be simulated with no test seam: a `.custom` rule listed
  after `.unique` runs between the pre-check and the write and gets
  `write.db`, so it can `insert(on:)` the colliding document. Probed for
  create and save.
- An error thrown inside a `.custom` rule propagates unchanged (seen by
  accident: an `InsertFailed` from the racer).
- `PublicTypeNameTests` and `DriverBoundaryTests` pass unedited with
  `ValidationRule`, `ValidationErrors`, `ValidationFailed`.
- With the sketch applied, exactly two existing tests fail, both in
  `WriteIntegrationTests` (see Test Strategy).
- No mongod listened on `localhost:27017` during planning. The probes
  used `docker run -d --rm --name <unique> -p 127.0.0.1:<port>:27017
  mongo:8`.

## Milestone

M2 — Admin CRUD (PRD §5: "validations + error rendering"). Prose needs:
`post.rb` (`title` presence, `meta_description` ≤ 160 with `allow_blank`),
`concerns/sluggable.rb` (slug presence, uniqueness, `SLUG_FORMAT` with a
custom message; also used by Category and Tag), and
`concerns/identity_backed.rb` (email presence, uniqueness, format). They
are consumed by #218 (admin posts 422 re-render) and #212 (`cumulus g
auth`).

## ADR Coverage

**ADR 0026** (`docs/adr/0026-odm-writes.md`) decisions 1, 2, 3, 4 and 6
cover the surface, with one conflict and several open spellings:

- **Conflict — needs `/design-api`:** decision 4's type name `Validation`
  violates ADR 0023 decision 4 / ADR 0024 (see Understanding). A record
  extending 0026 must name the type before implementation. Take the next
  free number from `ls docs/adr` at that moment; parallel sessions (#215)
  may claim 0030 first.
- **Open spellings the same record should confirm:** interpretations 1 to
  7 above. None contradicts ADR 0026; each fills a gap in it.
- ADR 0013 §2 (KeyPath → `FieldPath`, the unresolvable-path trap) and §8
  (`Index` naming, which the 11000 mapping relies on) are used unchanged.
- ADR 0027 §4 rejects turning `ValidationFailed` into a 422
  automatically. `ValidationFailed` is therefore a plain `Error`, not an
  `AbortError`.
- ADR 0013 §12 / 0015: no public declaration added here names a driver
  type.

New public names: `ValidationRule` (pending the record),
`ValidationErrors`, `ValidationFailed`. Not probed inside the Linux
container; step 9's container run of `PublicTypeNameTests` is the proof.

### The public surface, as probed

```swift
// Model.swift — requirement, default []
static var validations: [ValidationRule<Self>] { get }

public struct ValidationRule<M: Model>: Sendable {
    static func presence(_: KeyPath<M, String> & Sendable, message: String = "can't be blank") -> ValidationRule
    static func presence(_: KeyPath<M, String?> & Sendable, message: String = …) -> ValidationRule
    static func presence<V>(_: KeyPath<M, V?> & Sendable, message: String = …) -> ValidationRule
    static func presence<E>(_: KeyPath<M, [E]> & Sendable, message: String = …) -> ValidationRule

    static func length(_: KeyPath<M, String> & Sendable, max: Int, message: String? = nil) -> ValidationRule
    static func length(_: KeyPath<M, String?> & Sendable, max: Int, message: String? = nil) -> ValidationRule
    static func length(_: KeyPath<M, String> & Sendable, min: Int, message: String? = nil) -> ValidationRule
    static func length(_: KeyPath<M, String?> & Sendable, min: Int, message: String? = nil) -> ValidationRule

    static func format<Output>(_: KeyPath<M, String> & Sendable,
        _ regex: @autoclosure @escaping @Sendable () -> Regex<Output>, message: String = "is invalid") -> ValidationRule
    static func format<Output>(_: KeyPath<M, String?> & Sendable, _ regex: …same…, message: String = …) -> ValidationRule

    static func unique<V: Encodable & Sendable>(_: KeyPath<M, V> & Sendable, message: String = "has already been taken") -> ValidationRule
    static func unique<V: Encodable & Sendable>(_: KeyPath<M, V?> & Sendable, message: String = …) -> ValidationRule

    static func custom(_ body: @escaping @Sendable (M, inout ValidationErrors<M>, WriteContext) async throws -> Void) -> ValidationRule
}

public struct ValidationErrors<M: Model>: Sendable, Equatable {
    public var isEmpty: Bool { get }
    public subscript(_ keyPath: PartialKeyPath<M>) -> [String] { get }
    public var fullMessages: [String] { get }
    public mutating func add(_ keyPath: PartialKeyPath<M>, _ message: String)
    public mutating func add(base message: String)
}

public struct ValidationFailed<M: Model>: Error, Sendable, CustomStringConvertible {
    public let errors: ValidationErrors<M>
}
```

Every factory is `public`. Nothing else is: the initializers of all three
types are `package` or internal.

## Files to Touch

Nothing under `Sources/CumulusCore` changes (parallel sessions #207 and
#215 work there). Nothing under `Sources/CumulusDataMacros` changes.

- `docs/adr/00NN-….md` — **not the implementer's file**: the extending
  record from `/design-api` must already be merged (step 0).
- `Sources/CumulusData/ValidationRule.swift` — new. The rule type and its
  thirteen factories; the internal rule runner (`validationErrors(_:)`)
  on `Model`.
- `Sources/CumulusData/ValidationErrors.swift` — new. Ordered
  `(field: FieldPath?, message)` entries, KeyPath subscript,
  `fullMessages`, the humanizer, `add`.
- `Sources/CumulusData/ValidationFailed.swift` — new. The thrown error.
- `Sources/CumulusData/Model.swift` — add the `validations` requirement
  with its doc comment (Rails analogue: `validates …`) and the `[]`
  default; extend the protocol's header comment.
- `Sources/CumulusData/Model+Write.swift` — run the rules as step 2 of
  `create` and `save`; map 11000 after the write; add the internal
  `duplicateKeyFailure` helper; update both doc comments' `Throws` lists.
- `Sources/CumulusData/InsertFailed.swift`, `UpdateFailed.swift` — doc
  comments only: say that `create`/`save` turn a duplicate on a declared
  single-field unique index into `ValidationFailed`, and what still
  arrives here.
- `Tests/CumulusDataTests/ValidationRuleTests.swift` — new. Suites
  `Validation rules` and `Validation errors`; no database.
- `Tests/CumulusDataTests/ValidationIntegrationTests.swift` — new. Suite
  `Validation integration`, real MongoDB.
- `Tests/CumulusDataTests/WriteIntegrationTests.swift` — two cases change
  (see Test Strategy).
- `Tests/CumulusDataTests/CompileFail/validation-wrong-root-keypath.swift`
  — new fixture: a rule on another model's KeyPath does not compile.
- `Tests/CumulusDataTests/CompileFailTests.swift` — one new case for that
  fixture; extend the suite's header comment.
- `.claude/skills/cumulus-conventions/SKILL.md` — the "Writes (ADR 0026)"
  bullet: add `validations`, `ValidationFailed`, the computed-static regex
  rule, and that `insert` skips them.
- `docs/issues/m2/README.md` — tick `#204`'s box only. No other line.
- `.claude/agent-memory/issue-planner/*` — already updated by the planner;
  stage it by explicit path with the plan.

`Package.swift` does not change: `CompileFail/` is already excluded from
the test target, and no dependency is added.

## Order of Operations

0. **Gate.** Confirm the record extending ADR 0026 is merged and read its
   chosen name and its answers to the Open Questions. If it is not there,
   stop. Then `git fetch` and rebase on `origin/master`.
1. **`ValidationErrors.swift`.** Storage is `[Entry]` with `field:
   FieldPath?` and `message: String`, in insertion order; `Entry` is
   internal and `Equatable`.
   - `add(_ keyPath:_:)` and the subscript resolve through
     `Condition<M>.path(_:)` (wrap the result in `FieldPath`).
   - An internal `add(field: FieldPath, _:)` is what the rules and the
     11000 mapping use; the public adders call it.
   - `fullMessages`: base entries are the message alone; field entries are
     `humanized(field) + " " + message`.
   - `humanized(_:)` (internal static): split the path on `.`; in each
     segment drop leading `_`, treat `_` as a word break, break before an
     upper-case letter that follows a lower-case letter or digit, and
     before the last upper-case letter of a run that is followed by a
     lower-case letter; lower-case every word, join with spaces,
     capitalize the first letter. Pinned table: `title` → `Title`,
     `metaDescription` → `Meta description`, `seo.title` → `Seo title`,
     `_id` → `Id`, `bodyHTML` → `Body html`, `HTMLBody` → `Html body`,
     `authorID` → `Author id`, `snake_case` → `Snake case`.
   - Verify: builds; step 6's `Validation errors` suite.
2. **`ValidationFailed.swift`.** `errors`, a `package init`, and
   `description` = `"Validation failed: " + fullMessages.joined(separator:
   ", ")` (Rails' `RecordInvalid` text). Doc comment names the Rails
   analogue and says it is not an `AbortError` (ADR 0027 §4).
3. **`ValidationRule.swift`.**
   - Stored, all internal: `kind` (`presence`, `length`, `format`,
     `unique`, `custom`), `field: FieldPath?`, `message: String?`,
     `passes: (@Sendable (M) -> Bool)?` (set for presence, length and
     format only, so those can be tested without a database), and `check:
     @Sendable (M, inout ValidationErrors<M>, WriteContext) async throws
     -> Void`. For the three pure kinds `check` is "if `passes` is false,
     add `message` on `field`".
   - Every factory resolves its `FieldPath` once, at construction, through
     `Condition<M>.path(_:)` (ADR 0026 decision 4's probe).
   - One blank predicate: `string?.allSatisfy(\.isWhitespace) ?? true`.
   - `length` default messages use `character` when the bound is 1.
   - `format`: blank passes; otherwise `string.wholeMatch(of: regex()) !=
     nil`.
   - `unique`: build `Query<M>()`, append `[field.string:
     Condition<M>.bson(value, at: field.string)]` and `["_id": ["$ne":
     model.id]]` to `conditions`, and add the message when `exists(on:
     write.db)`. The `_id` fragment is raw because nothing resolves `\.id`
     through the `Model.id` requirement (`ModelNotFound.init(id:)` and
     `firstOrInsert` are the precedents). The optional overload returns
     before querying when the value is nil.
   - `extension Model { func validationErrors(_ write: WriteContext) async
     throws -> ValidationErrors<Self> }` runs every rule of
     `Self.validations` in declaration order and collects everything; it
     never stops at the first failure (Rails collects all).
   - Doc comments on every public member, with the Rails analogue
     (`validates :title, presence: true`, …) and, on `format`, the
     computed-static requirement and why.
4. **`Model.swift`.** Add the requirement and the default. Verify: the
   whole package builds with no other source change (every existing model
   compiles unchanged), `swift test --filter "ModelMacro"` stays green.
5. **`Model+Write.swift`.**
   - In `create` and `save`, immediately after `WriteContext` is built and
     before the `stamped` copy: `let errors = try await
     validationErrors(write); guard errors.isEmpty else { throw
     ValidationFailed(errors: errors) }`. Mark it `// ADR 0026 §1 step 2`.
   - Add `static func duplicateKeyFailure(code: Int, message: String,
     databaseName: String) -> ValidationFailed<Self>?` (internal, pure):
     nil unless `code == 11000`; find the **first** occurrence of
     `"E11000 duplicate key error collection: "`; for each index in
     `indexes` with `unique` and exactly one field (a text index is never
     unique), test whether the text after that occurrence **starts with**
     `"\(databaseName).\(collection) index: \(index.name) dup key: "`; on a
     match return one error on `index.fields[0]`, using the `message` of
     the first `.unique` rule in `validations` whose `field` equals it,
     else `"has already been taken"`. The prefix before the first
     occurrence holds no user data, and the anchored `starts with` cannot
     be forged by a duplicated value or a longer index name (`slug_1` vs
     `slug_1_title_1`).
   - `create`: before `throwIfRefused(reply)`, if
     `reply.writeErrors?.first` maps, throw the mapped error.
   - `save`: inside the existing `if let refusal`, throw the mapped error
     when there is one, else `UpdateFailed` as today. Keep `writeErrors`
     read before the matched count.
   - `self` stays untouched on every throwing path (it already is: the
     write works on the `stamped` copy).
   - `delete` and `Model+Insert.swift` do not change.
6. **Unit suites** (`ValidationRuleTests.swift`), then run them.
7. **Integration suite** (`ValidationIntegrationTests.swift`) and the two
   edits in `WriteIntegrationTests.swift`; run with
   `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_204`,
   ten times in a loop for the two integration suites.
8. **Compile-fail fixture and its case.** Model it on
   `wrong-root-keypath.swift`: hand-written `Post` and `Category`
   conformances (the harness loads no macro plugin), a function returning
   `[ValidationRule<Post>]` whose marked line is `.presence(\Category.name),
   // COMPILE-FAIL`, `naming: ["KeyPath<Category, String>", "KeyPath<Post,
   String>"]`. Keep it format-clean (110 columns; `bin/check` lints it).
9. **Docs and gate.** Update the SKILL bullet; tick `#204` in
   `docs/issues/m2/README.md`; run the mutant probes; `bin/check`; then
   the Linux proof: pipe `git archive "$(git write-tree)"` into a
   `swift:6.2-noble` container on its native filesystem and run `swift
   test --filter CumulusDataTests` there with a `mongo:8` sidecar. State
   all results in the PR body, including the two changed #203 tests and
   why.

### Where this leaves room for #205 (hooks)

`create` and `save` end up with step 2 standing alone above the stamped
copy, with steps 5 and 6 unchanged below it. #205 adds `beforeValidation`
above step 2 and `beforeSave`/`beforeCreate` between step 2 and the copy.
Two things #205 must decide and #204 must not pre-empt:

- ADR 0026 decision 2 says a hook's change (a generated slug) stays on the
  caller's value when validation fails. #204 validates `self` and never
  mutates it; #205 chooses whether hooks run on `self` or on a copy that
  is assigned back.
- The rule runner takes the model as a value, so #205 passes whatever its
  hooks produced. `duplicateKeyFailure` needs nothing from hooks.

## Test Strategy

Swift Testing throughout. Test files `@testable import CumulusData`.

### `Validation rules` (new, no database, runs on Linux)

A hand-written or `@Model` struct with `title: String`, `subtitle:
String?`, `tags: [String]`, `publishedAt: Date?`. Each case builds one
rule and asserts `rule.passes` against values, plus `rule.message` and
`rule.field`:

- presence over `String`: `"x"` passes; `""`, `" \n\t"` fail.
- presence over `String?`: `"x"` passes; `nil`, `""`, `"  "` fail.
- presence over `Date?`: a value passes; `nil` fails.
- presence over `[String]`: one element passes; `[]` fails.
- length max: at the bound passes, one over fails; `nil`, `""` and a
  whitespace-only string longer than the bound pass; message `is too long
  (maximum is 160 characters)`, and `1 character` for `max: 1`.
- length min: at the bound passes, one under fails; `nil`, `""`, `" "`
  pass; message `is too short (minimum is 12 characters)`.
- format: the Prose slug pattern accepts `a`, `hello-world-2`; refuses
  `Hello`, `a--b`, `-a`, `a-`, `a\n` (whole match); `nil`, `""`, `"  "`
  pass; default message `is invalid`.
- `message:` replaces the default for presence, length, format and unique
  (unique via `rule.message` only).
- unique and custom rules have `passes == nil`; unique records its field.

### `Validation errors` (same file, no database)

- the humanizer table from step 1;
- `add(\.title, …)` then `errors[\.title]`; an untouched field reads `[]`;
  two messages on one field keep their order;
- `add(base:)` shows in `fullMessages` without a prefix and under no
  field;
- `fullMessages` keeps insertion order: `["Title can't be blank", "Slug
  has already been taken"]`;
- an embedded path (`\.seo.title` on a model with an `@Embedded` struct)
  reads back and humanizes to `Seo title`;
- `ValidationFailed.description` is `Validation failed: Title can't be
  blank, Slug has already been taken`.
- `duplicateKeyFailure` on literal messages, for a model with
  `Index(\.slug, unique: true)`, an embedded unique index and
  `Index(\.title, \.slug, unique: true)`: the insert form and the
  `Plan executor error during update :: caused by ::` form both map to
  `slug`; the embedded form maps to its dotted field; `slug_1_title_1`,
  `_id_`, another database name, another collection name and a non-unique
  index name all return nil; code 121 with a matching message returns nil;
  a compound-index message whose duplicated value contains `E11000
  duplicate key error collection: db.coll index: slug_1 dup key: ` returns
  nil (the forgery case); a rule's custom `message` is used when present.

### `Validation integration` (new, real MongoDB)

`.serialized`, `.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL")
{ await TestDatabase.isReachable() }`, `withApp` +
`app.cumulus.database.connect(to: TestDatabase.url)`, exactly as
`WriteIntegrationTests`. The suite is the sole writer of its own
collections (for example `validation_probe`, `validation_bare_probe`),
drops them at the start and end of every case, and creates indexes with
`IndexPreparer.prepare(models:on:options:)`. The main model declares
unique indexes on `slug`, on an optional `handle` (sparse) and on
`(title, note)`, and the rules presence(title), length(max),
presence(slug), format(slug, custom message), unique(slug),
unique(handle, custom message) and one `.custom` rule. Cases:

1. An invalid `create` throws `ValidationFailed`; `count(on:)` is 0; the
   value equals its copy from before (unstamped).
2. An invalid edit on `save` throws; the stored document re-read equals
   the original.
3. `errors[\.title] == ["can't be blank"]`, a valid field reads `[]`, and
   `fullMessages` lists every failure in declaration order.
4. A second `create` with a taken slug: `["Slug has already been taken"]`,
   count stays 1.
5. Saving an unchanged document passes; saving it with another document's
   slug fails on `slug`.
6. **Race on create:** the `.custom` rule inserts a document with the same
   slug (trigger on a sentinel title). `create` throws `ValidationFailed`
   with the same `fullMessages` as case 4, not `InsertFailed`; only the
   racer is stored; the value is unstamped.
7. **Race on save:** same trick on an edit; `ValidationFailed`; the stored
   document keeps its old slug.
8. A duplicate on `handle` reports the rule's custom message both from the
   pre-check and from the backstop (race).
9. A second model with a unique index and **no** `.unique` rule: the
   duplicate arrives as `ValidationFailed` with the default message.
10. Not mapped: a `(title, note)` duplicate throws `InsertFailed` on
    create and `UpdateFailed` on save (assert `code == 11000`, `id`,
    `message.contains("E11000")`, `message.contains("title_1_note_1")`,
    `description.contains(<type name>)` — the assertions the #203 case
    carried); a duplicate `_id` on create throws `InsertFailed`.
11. Two documents with a nil `handle` both create; an equal non-nil
    `handle` fails.
12. **`insert` never validates:** `insert(on:)` and `insert(_:on:)` store
    a model that breaks every rule; a duplicate slug through `insert`
    still throws `InsertFailed`.
13. `.custom` with `WriteContext`: a rule comparing a date field with
    `write.now` under `db.withClock` passes and fails; `write.operation`
    is `.create` in `create` and `.update` in `save`; a base error and a
    field error added by the rule both come back.
14. A `.custom` rule that throws: the error propagates unchanged and
    nothing is written.
15. `delete(on:)` of a model whose in-memory value is invalid succeeds.

### Existing tests that change, and why that is not a regression

`WriteIntegrationTests`' model `Probe` declares `Index(\.slug, unique:
true)`. Two cases assert the raw error for a duplicate slug:

- "a duplicate unique key on save throws UpdateFailed with code 11000"
- "a duplicate unique key on create throws InsertFailed, timestamps
  untouched"

ADR 0026 decision 6 makes exactly that duplicate a `ValidationFailed`
(confirmed by running them against the sketch: both fail, nothing else
does). Rewrite both to expect `ValidationFailed<Probe>` with
`fullMessages == ["Slug has already been taken"]`, keeping their
assertions that the value is unchanged and unstamped and the stored
document untouched. The raw-error assertions move to case 10 above, so
`InsertFailed` and `UpdateFailed` keep their coverage.

### Compile-fail

`validation-wrong-root-keypath.swift` through
`CompileFailTests.expectCompileFailure` — the issue's "a misspelt field is
a compile error" claim, pinned on the wrong-root shape whose wording is
identical on both toolchains.

### Mutant probes (by hand, results in the PR body, each reverted)

| Mutant | Must turn red |
|---|---|
| drop the `_id` `$ne` fragment | integration 5 |
| skip `duplicateKeyFailure` in `create` / in `save` | integration 6 / 7 |
| `message.contains(index.name)` instead of the anchored match | the forgery and `slug_1_title_1` unit cases |
| run the rules inside `insert(on:)` | integration 12 |
| delete the optional `unique` overload | integration 11 |
| stop at the first failing rule | integration 3 |
| blank predicate `isEmpty` instead of whitespace | the `"  "` unit cases |

### Suites that must stay green without edits

`PublicTypeNameTests`, `DriverBoundaryTests`, `ModelMacroTests`,
`ModelMacroDefaultTests`, `TimestampStampingTests`,
`InsertIntegrationTests`, `SeedIntegrationTests`, and every other
`WriteIntegrationTests` case.

## Non-Goals

- **Hooks** (`beforeValidation`, `beforeSave`, `beforeCreate`): #205. Do
  not add the requirements, even defaulted.
- **Prose's rules themselves.** `Slug.format`, `Email.format`, the Post
  and User `validations` arrays, slug generation and the password
  complexity rule belong to #218 and #212 in prose-swift and the
  generator. No app code enters a framework target.
- **Errors on a non-stored field** (User's plaintext `password`). ADR 0026
  leaves the non-persisted property to #212. Do not publish
  `add(field: FieldPath, …)` or a string-keyed subscript here; the
  internal adder is there for #212 to promote if its design wants it.
- **Turning `ValidationFailed` into a 422**, any `AbortError`
  conformance, any CumulusCore change (ADR 0027 §4; #208 owns outcomes).
- **A CumulusView projection of `ValidationErrors`** or closing #166
  (ADR 0028: pages take `fullMessages` as `[String]`).
- `caseInsensitive:`, `if:`/`unless:`, `on: :create`, `allow_nil`,
  numericality, inclusion, confirmation, `validates_associated`,
  compound-field uniqueness, scoped uniqueness, i18n, client-side
  validation.
- A combined `length(min:max:)`; list two rules.
- Running rules on `insert`, `firstOrInsert` or `delete`.
- A macro change, a `valid?`-style public method, or a public
  `validate(on:)`. Nothing in M2 validates without writing; file an issue
  if #218 finds it needs one.
- Mapping a duplicate on a compound or undeclared index, or reading
  `keyPattern` by bypassing MongoKitten's reply type.
- Renaming or editing ADR 0026, the PRD §4.1 placeholder, or the issue
  ledger file `docs/issues/m2/06-odm-validations.md`.
- Rails' `humanize` rule for a trailing `_id`.

## Risks

- **The name gate.** Everything below it is ready, but nothing may merge
  as `Validation`. If the record chooses to keep the ADR's name with an
  exemption instead, `PublicTypeNameTests` must change too and every
  Cumulus test file that imports Vapor must qualify the type; this plan
  does not cover that route.
- **Message parsing is a contract with mongod's wording.** It is pinned
  by integration cases 6 to 9 against the live server, so a server that
  rewords the message fails loudly in tests, and in production degrades
  to the raw `InsertFailed`/`UpdateFailed` (a 500), never to a wrong
  field. Verified on 8.2.6 only.
- **`validations` is a computed static**, rebuilt on every write and once
  more on a mapped duplicate. Each build re-resolves the field paths and,
  per check, rebuilds the regex. Negligible for M2; do not cache in a
  stored static (`Regex` is not `Sendable`).
- **A rule on an unresolvable KeyPath traps at the first write**, not at
  boot, and the message prints in debug builds only (ADR 0021). Do not
  write "traps naming the model" without "in debug builds" in a doc
  comment.
- **The pre-check is one extra query per `.unique` rule per write**, and
  it runs even when earlier rules failed (Rails does the same).
- **Two unique indexes violated at once** report one field; the user
  fixes it and meets the second. Same as Rails with a database constraint.
- **Linux.** The stub probe ran on 6.2.4; the real-module build with
  these files did not. Step 9's container run is the first proof,
  including `PublicTypeNameTests` for the three names.
- **Shared test database.** Use the issue's own database
  (`cumulus_test_204`) and suite-owned collections; other sessions run
  suites against the same mongod.
- **`#expect` closures in `withApp` helpers** need `{ db async throws in`
  spelled out, as `WriteIntegrationTests` does; without it the macro
  expansion reports "errors thrown from here are not handled".

## Open Questions (need the user's decision)

1. **Blocking — the rule type's name.** `Validation` clashes with Vapor
   (ADR 0023 §4). Recommended: `ValidationRule<M>`, recorded in a short
   record extending ADR 0026. Alternatives: another free name; or keep
   `Validation` with a written exemption and qualified spellings beside
   Vapor (not recommended: the failure is silent and names Vapor's type).
2. **`.format`'s regex parameter.** Recommended: the `@autoclosure
   @Sendable` shape, which keeps the ADR's call site and requires
   `Slug.format` to be a computed static. Alternatives: a `String`
   pattern (stringly typed, loses the compile-time regex check) or an
   `@unchecked Sendable` box (no proof available).
3. **`.unique` on a nil optional.** Recommended: skip the pre-check and
   let the index decide. Alternative: Rails' behaviour, where nil
   collides with nil, which contradicts a sparse unique index.
4. **"Blank" for `.length` and `.format`.** Recommended: whitespace-only
   counts as blank (Rails' `allow_blank`, verified). Alternative: the
   ADR's literal "empty".
5. **`.custom`'s closure shape:** `(model, inout errors, write)`.
6. **`ValidationErrors.add(_:_:)` / `add(base:)`** as the writing API, and
   a trap for an unresolvable KeyPath on both add and read.
7. **Length counts `Character`s**, not Ruby's code points.
8. **The 11000 mapping applies without a `.unique` rule** and borrows the
   rule's `message` when one exists.

Questions 2 to 8 have a default this plan already follows; only question
1 stops the pipeline.

## Complexity Assessment

high — three new public types with thirteen overloaded factories whose
resolution and `Sendable` rules had to be probed, a database-backed rule,
a parsed server message that must not be forgeable, two existing tests
that change meaning, and an ADR naming conflict that must be settled
first.
