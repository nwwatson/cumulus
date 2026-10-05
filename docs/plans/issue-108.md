# Issue #108: Text search: text index declaration and `$text` queries sorted by score (home-page search)

## Understanding

Ship ADR 0016 (`docs/adr/0016-text-search.md`, accepted 2026-10-02,
extends 0013 §8): a text form of the existing `Index<M>` —
`.text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5])`
in the same `indexes` array literal — that `db prepare` creates, reads back
and keeps idempotent; and `Query.text(_:)`, a *filter* that adds a top-level
`$text` beside the other predicates without touching the sort, with Prose's
`fts_query` token rule (every whitespace token sent as a quoted phrase, `"`
removed, so tokens AND and `-` is inert), a known-empty short-circuit for a
blank search (no command issued), a trap on a model without a text index,
and a compile-fail fixture for an `or`-nested `$text`.

The issue title still says "sorted by score"; ADR 0016 §4 drops relevance
ordering (Prose's listing is `by_publication_date` then `search`, so results
are newest-first) and the issue body was rewritten to match. **This plan
implements the body and the ADR, not the title.** Nothing in this plan
emits `$meta: "textScore"`.

Prose source read (`~/Projects/full-stack-vapor/prose-rails`):
`app/models/post/searchable.rb` — `scope :search` returns `none` on
`query.blank?`, `fts_query` strips, splits on `/\s+/`, doubles `"` and quotes
each token, suffixes `*` on the last; `app/controllers/posts_controller.rb:7–12`
— `@query = params[:q]&.strip.presence`, `all_posts = Post.live.where.not(…)
.by_publication_date…; all_posts = all_posts.search(@query) if @query`.
The port's controller is #124's; this issue ships the two ODM pieces it chains.

**Where the issue/ADR and the code or server disagree, and what this plan
does about each (every point re-probed 2026-10-05 against MongoDB 8.0.26
via `mongosh`, Swift 6.4, MongoKitten 7.16.3):**

1. **A second text index on a collection is refused by the server with
   code 85 `IndexOptionsConflict` whatever its name, keys or weights** —
   `createIndex({bodyPlain: "text"}, {name: "other_text"})` beside a live
   `title_text_subtitle_text_bodyPlain_text` → 85 "An equivalent index
   already exists with a different name and options"; same spec under
   another name → 85; same name, other weights or `default_language` → 85.
   So on the *live* side, "a live text index under a different name" is
   exactly #106's same-keys-other-name conflict **provided the declared text
   specification carries the key document the server lists,
   `{ _fts: "text", _ftsx: 1 }`** — which is what this plan does (Files to
   Touch, `IndexPlan.swift`). No change to `IndexPlan.diff` is needed. The
   ADR's "existing conflict path" sentence holds under that representation
   only; the ADR does not say which, so this is a plan decision.
2. **The ADR's "declaration conflict naming both models and both index
   names" does not fit the existing `DeclarationConflict` line**, whose
   second half prints the second definition without its name and whose
   summary says "two models declare the same index differently" — false for
   two *differently named* text indexes. Two text declarations with the
   same name are identical (name derives from fields) and already collapse
   in `merge`; the new rule is for two *different* text declarations. The
   conflict type gains a `reason`, the second definition is prefixed by its
   name when it differs (the same rule the live-conflict line already uses:
   `live by_slug { slug: 1 }`), and the summary sentence is generalised.
   Three existing pins move (Test Strategy says why that is not a
   regression).
3. **`weights` is listed alphabetically** (`{ bodyPlain: 1, subtitle: 5,
   title: 10 }` for a declaration in `title, subtitle, bodyPlain` order), so
   the live side cannot recover field order; the *name* carries it
   (`title_text_subtitle_text_bodyPlain_text`), and the comparison is on
   the weights map, `default_language` and `language_override`. Both sides'
   definitions print weights sorted by path so a conflict line is readable.
4. **There is no command counter and no lazily-connecting handle a test
   may build**: `DriverBoundaryTests` "tests connect through the framework
   path" scans `Tests/`, `Sources/CumulusTesting` and
   `Sources/CumulusFixtures` for `MongoDatabase.lazyConnect(`, and
   `CumulusTesting` may not import `MongoKitten`. The handle that "fails if
   touched" is therefore **a `Database` whose pool was closed**: probed with
   a scratch package on MongoKitten 7.16.3 — after `Database.close()`
   (`MongoCluster.disconnect()`), `find(…).drain()`, `count`, `buildAggregate`
   and `find().limit(1).firstResult()` each throw `MongoError`
   (`.cannotConnect`, reason `.connectionClosed`) in **0.000 s**, the
   cluster's `connectionState` stays `.closed` (it never reconnects on its
   own; only `reconnect()` clears `isClosed`), and `disconnect()` is
   idempotent so `withApp`'s shutdown is unaffected. The positive control
   (`Query<M>().all(on: closed)` throws) is what keeps the blank-search case
   from passing vacuously. This needs a reachable Mongo to open the handle
   first, so the case is Mongo-gated like every other integration case; the
   pure half (a blank query has `isKnownEmpty` and its filter carries no
   `$text`) is a no-Mongo unit test.
5. **`$text` under `$or` is a server error, not a compile error, in Mongo
   itself** (code 291 `NoQueryExecutionPlans`, "Failed to produce a solution
   for TEXT under OR"); Cumulus makes it unspellable. The fixture's natural
   wrong shape is the only way `$text` can be written — a `Query` — handed
   to `Predicate.or`: probed against the built `CumulusData` module (6.4),
   `Post.where(.or(\.title == "x", Post.where(\.title == "y")))` →
   `error: cannot convert value of type 'Query<Post>' to expected argument
   type 'Predicate<Post>'`. Appending `.text("q")` to that inner query once
   it exists returns the same `Query<Post>`, so the wording is unchanged.
   (`.or(…, .text("swift"))` was probed too — `type 'Predicate<Post>' has
   no member 'text'` — but that proves a typo, not the rule.)
6. **The ADR's spelling infers.** Probed on 6.4 with an `extension Index {
   static func text(_: PartialKeyPath<M>..., weights: [PartialKeyPath<M>:
   Int] = [:]) -> Index<M> }` against the real module: a mixed literal of
   `Index(\.title)`, `Index(\.title, \.subtitle)`, `.text(\.title,
   \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5])` and
   `.text(\.title)` typechecks as `[Index<Post>]` warning-free; a weight
   keyed by `\Category.name` fails with `cannot convert value of type
   'Category' to expected dictionary key type 'Post'`.
7. **Server facts the query side relies on** (re-probed, three seeded
   posts): `"swift"` matches "Swift on the server" and "Swifts migrate"
   (case-insensitive substring of the indexed words); `"swift" "vapor"`
   matches only the post holding both, across fields (`vapor` was in the
   subtitle); `"-swift"` matches nothing where unquoted `vapor -swift`
   negates; `$text` works as a top-level key beside `$and: […]` and merged
   into a one-predicate document (`{ title: {$ne: "x"}, $text: … }`); in
   `countDocuments` and as the first `$match` of an aggregation; `$search:
   ""` and `$search: '""'` return `[]` without error (so the short-circuit
   is faithful, not a behaviour change); `"build"` matches "Building".
   Without the index, `$text` fails with 27 `IndexNotFound` — the error the
   `text(_:)` trap pre-empts.
8. **`CreateIndexes.Index` (MongoKittenCore 7.16.3) already has `weights:
   Document?`, `defaultLanguage`, `languageOverride`, `textIndexVersion`**
   (`Commands/CreateIndexes.swift`), encoded as `default_language` /
   `language_override`. No raw command is needed for the create.

Interpretations fixed here where the issue and ADR are silent:

- **Token rule edge cases.** Input is split on Unicode whitespace
  (`Character.isWhitespace`), `"` is removed from each token, tokens that
  become empty (`"` alone) are dropped, and the search is **blank when no
  token remains** — `text("\"")` is `none`, like `text("  ")`. Mongo
  returns `[]` for `'""'` anyway (probed), so this only saves a round trip.
- **The trap precedes the blank check**: `Post.text("")` on a model without
  a text index traps too, so the programmer error surfaces on the first
  request even when `?q=` is empty.
- **`default_language`/`language_override` on the live side** default to
  `"english"`/`"language"` when absent (the server always lists both; the
  default only matters for a hand-made document in `LiveIndexTests`).
- **`textIndexVersion` is neutral** for a decoded text index (ADR §2).
- **A compound text index** (`{ a: 1, _fts: "text", _ftsx: 1 }`) decodes
  its text settings but keeps its full key list, so it conflicts with any
  declaration — no declaration can express it.

## Milestone

**M1 — Public Prose, read-only** (PRD §5). The pull is the home page:
`posts_controller.rb:7–12` narrows the listing with `search(@query)` when
`?q=` is present, and `post/searchable.rb` is the scope. #124 (the port's
`PostsController.index`) chains `.text(q)` onto `Post.byPublicationDate`;
#121 declares the text index on the port's `Post`. Without this, the port's
`/` cannot take `?q=` — "a regression a reader notices" (issue). PRD §1
goal 3 (app + MongoDB only) is why the engine is `$text`, not Atlas Search.

## ADR Coverage

**ADR 0016 (accepted) covers every app-facing API this issue adds**:
`Index.text(_ fields: PartialKeyPath<M>..., weights: [PartialKeyPath<M>:
Int] = [:]) -> Index<M>` (§1, with its four traps and the Mongo-default
name), `Query.text(_ search: String) -> Query` (§3: top-level `$text`, the
quoted-token rule, replace-on-repeat, blank = `none`, the no-text-index
trap), the `or`-nesting compile-fail (§3), the `db prepare` conflict rule
(§2) and the decoded live text index (§2). ADR 0013 §8 (`indexes` as an
array literal on `Index<M>`), §3 (`Query` is a `Sendable` value; `Predicate.
or` takes `Predicate`s) and §4 (the terminal list the short-circuit covers:
`all`, `first`, `find`, `count`, `exists`, `count(groupedBy:)`) are the
settled ground. ADR 0015's inventory is unchanged: the two new public
signatures mention `PartialKeyPath<M>`, `Int`, `String` and `Index`/`Query`
only; `IndexKind`, `TextIndexSettings`, `TextSearch`, `DeclarationConflict.
Reason` and the raw decode are `package`, so `DriverBoundaryTests`'
allowlist does not move. **No `/design-api` needed.**

Not covered by an ADR and not needing one: the `package` representation of
a text index on both sides of the diff (`_fts`/`_ftsx` keys +
`TextIndexSettings`), the report-line wording for the two new conflict
shapes and the generalised summary sentence — output contract, documented
in `docs/cli/db-prepare-output.md` as #106 did.

## Files to Touch

### CumulusData — the declaration, the diff, the create, the query
- `Sources/CumulusData/Index.swift` — add `package enum IndexKind:
  Hashable, Sendable { case ascending; case text(weights: [FieldPath: Int]) }`
  (top level, same file) and a stored `package let kind: IndexKind` on
  `Index<M>` (the existing `init` sets `.ascending`; `Equatable` stays
  synthesised). Add `public static func text(_ fields: PartialKeyPath<M>...,
  weights: [PartialKeyPath<M>: Int] = [:]) -> Index<M>` with `///` (Rails
  analogue: FTS5's `posts_fts` virtual table / `pg_search`'s
  `pg_search_scope … against:`; divergence: declared beside the other
  indexes, created only by `db prepare`, one per collection, English
  stemmer). Resolution: each field through `Predicate<M>.path` (the
  existing ADR 0013 §2 trap); then `preconditionFailure` naming the model
  for: an empty field list (`"\(M.self).indexes: a text index needs at
  least one field"`), a field named twice (reuse the existing message
  shape), a weight on a field not listed (`"… weights a field it does not
  index (<path>)"`), a weight below 1 (`"… a text weight must be at least 1
  (<path>: <n>)"`). Weights resolve to `[FieldPath: Int]`; unweighted
  fields are **not** stored in `kind` — `specification` fills them with 1.
  A private `init(fields:kind:)` keeps `unique`/`sparse` `false` for text.
  `name`: `.text` → `fields.map { "\($0.string)_text" }.joined(separator:
  "_")` (`title_text_subtitle_text_bodyPlain_text`). `specification`:
  `.text` → `IndexSpecification(collection:, name:, keys:
  TextIndexSettings.keys, unique: false, sparse: false, text:
  TextIndexSettings(fields: fields.map(\.string), weights: <every field,
  declared weight or 1>, defaultLanguage: "english", languageOverride:
  "language"))`. Update the type's `///` (first line "ascending keys … or a
  text index over string fields") and the example to show `.text`.
- `Sources/CumulusData/IndexPlan.swift` — new `package struct
  TextIndexSettings: Hashable, Sendable { fields: [String]; weights:
  [String: Int]; defaultLanguage: String; languageOverride: String }` with
  `package static let keys: [IndexKey] = [IndexKey(path: "_fts", order: 0),
  IndexKey(path: "_ftsx", order: 1)]` (comment: the key document the server
  lists for every text index, probed; both the declared and the live side
  carry it so #106's same-keys-other-name branch of `diff` reports a live
  text index under another name — which the server refuses with 85 for any
  second text index), `package func matches(_ other: TextIndexSettings) ->
  Bool` (weights, `defaultLanguage`, `languageOverride`; **not** `fields` —
  order lives in the name and the live side lists weights alphabetically),
  and `package var definition: String` = `text { bodyPlain: 1, subtitle: 5,
  title: 10 } in english` (weights sorted by path; append ` overridden by
  <field>` when `languageOverride != "language"`). `IndexSpecification` and
  `LiveIndex` gain `package var text: TextIndexSettings?` with `init`
  default `nil` (every existing caller compiles). `LiveIndex.matches` adds
  the text clause: both `nil`, or both non-`nil` and `text!.matches(declared.
  text!)`. `indexDefinition(keys:unique:sparse:options:)` gains `text:
  TextIndexSettings?` and prints `text.definition` in place of the `{ … }`
  key braces when present (then `unique`/`sparse`/`with …` as before — a
  live text index with, say, `partialFilterExpression` still shows it).
  `IndexPlan.DeclarationConflict` gains `package var reason: Reason` with
  `package enum Reason: Hashable, Sendable { case differentSpec, secondText
  Index }` and `init(first:second:reason: = .differentSpec)`. `IndexPlan.
  merge`: after the existing walk, a declaration whose `index.text != nil`
  when a *kept* declaration on the same collection already has `text !=
  nil` and a different name → `DeclarationConflict(first: <that kept one>,
  second: <this>, reason: .secondTextIndex)` and it is not kept (same-name
  text pairs are either identical — collapsed — or impossible, since the
  name derives from the fields). Doc comment: "Mongo allows one text index
  per collection (ADR 0016 §2)".
- `Sources/CumulusData/IndexPreparer.swift` — `createCommand(for:)`: when
  `index.text` is non-`nil`, `keys` = `[field: "text"]` for each of
  `text.fields` in order, `command.weights` = `Document` of every field's
  weight in field order, `command.defaultLanguage = text.defaultLanguage`;
  no `languageOverride`, no `textIndexVersion` (server defaults; ADR §1).
  `LiveIndex(listed:collection:)`: when `key` holds an `_fts` entry, build
  `text` from `weights` (a `Document`; values read with the existing
  `order(_:)`-style numeric widening into `Int`, absent → `[:]`; `fields` =
  the weights' keys in listed order), `default_language` (`String`, absent →
  `"english"`), `language_override` (absent → `"language"`), and exclude
  `weights`, `default_language`, `language_override`, `textIndexVersion`
  from `options` — **only** in that branch; a non-text index carrying one
  of those keys still reports it. `IndexReport.lines(check:)`: the
  declaration-conflict line prefixes the second definition with its name
  when `second.index.name != first.index.name` (`declared body_text text {
  body: 1 } in english by Draft`) and, for `.secondTextIndex`, appends
  ` (a collection has one text index)`; the summary becomes
  `N declaration conflict(s); fix the models (no flag resolves it); nothing
  was written`. `prepare`'s doc comment gains the one-text-index sentence.
- `Sources/CumulusData/Query.swift` — `package enum TextSearch: Hashable,
  Sendable { case phrases(String); case blank }`; `package var textSearch:
  TextSearch?`; `package var isKnownEmpty: Bool { textSearch == .blank }`;
  `package static func searchString(_ input: String) -> String?` (pure: split
  on `Character.isWhitespace`, remove `"`, drop empty tokens, wrap each in
  `"`, join with one space; `nil` when none remain); `public func text(_
  search: String) -> Query` with `///` (Rails analogue: `scope :search` /
  `search(@query)` chained after `by_publication_date`; divergences per ADR
  0016 §4: no relevance order, no prefix match, Mongo's stemmer) — first
  `precondition(M.indexes.contains { if case .text = $0.kind { true } else {
  false } }, "\(M.self) declares no text index: add .text(\\.field, …) to
  its indexes before calling text(_:) (ADR 0016)")`, then `copy.textSearch
  = searchString(search).map(TextSearch.phrases) ?? .blank` (a second call
  replaces). `filter`: compute the existing document, then if
  `case .phrases(let s)`, set `filter["$text"] = ["$search": s] as Document`
  (top-level key beside `$and`, or beside the one predicate's key, or alone).
  `description`: the filter segment reads `filter: <blank text search>` when
  `isKnownEmpty` (the `$text`-carrying case needs no change — it is in the
  filter). Update the type's `///` to list `text` among the refinements.
- `Sources/CumulusData/Query+Terminals.swift` — a `guard !isKnownEmpty`
  at the top of `all` (→ `[]`), `first` (→ `nil`; both `find` overloads go
  through `first` and then throw `ModelNotFound(query: narrowed)` — no
  change there), `count` (→ `0`), `exists` (→ `false`) and `count(groupedBy:)`
  (→ `[:]`), before `cursor(in:)`/`db.mongo[…]` is touched. One comment on
  the first guard: "a blank text search is known-empty (ADR 0016 §3); no
  command is sent — `QueryIntegrationTests` proves it with a closed handle".
  `///` on `first`/`find`: a blank search is `nil`/`ModelNotFound`.
- `Sources/CumulusData/ModelNotFound.swift` — no change: `filter` renders
  `query.filter.debugDescription`, which for a blank search is the
  predicates without `$text` — acceptable (the 404 reason stays a filter);
  document that in the `///` of `Query.text` ("a blank search's `find`
  throws `ModelNotFound` whose filter omits the search").

### Tests
- `Tests/CumulusDataTests/IndexTests.swift` — the text declaration's name,
  specification, description, equality; the four traps documented, not
  pinned.
- `Tests/CumulusDataTests/IndexPlanTests.swift` — `declared(…)`/`live(…)`
  builders gain `text: TextIndexSettings? = nil`; text diff cases, the merge
  rule, two report cases; the three summary pins move.
- `Tests/CumulusDataTests/LiveIndexTests.swift` — the existing `text` case's
  expectation moves from `options` to `text`; new text shapes.
- `Tests/CumulusDataTests/QueryTests.swift` — token rule, filter shapes,
  replace-on-repeat, blank state, description.
- `Tests/CumulusDataTests/QueryIntegrationTests.swift` — **unchanged**
  (`articles` has no text index; the trap would fire). New suite below.
- `Tests/CumulusDataTests/TextSearchIntegrationTests.swift` (new) — the
  seeded-posts matrix, the closed-handle proof, `db prepare` creation and
  idempotence, the live-under-another-name conflict.
- `Tests/CumulusDataTests/IndexIntegrationTests.swift` — one new case: two
  models, one collection, two text declarations → nothing written; the
  existing summary pin on line 429 moves.
- `Tests/CumulusDataTests/CompileFail/or-nested-text.swift` (new) and a
  case in `CompileFailTests.swift`. `Package.swift` is unchanged (the
  `CompileFail` directory is already excluded).

### Docs
- `docs/cli/db-prepare-output.md` — the definition paragraph gains the text
  form; the per-index table gains the second-text-index row and the named
  second definition; the summary row's sentence changes.
- `docs/issues/m1/README.md` — tick line 103 (`#108`).
- `.claude/skills/cumulus-conventions/SKILL.md` — the "Indexes:" bullet
  (line 258) gains `.text(\.title, …, weights: [\.title: 10])` (one per
  collection) and a "Text search:" sentence: `query.text(q)` is a filter
  that keeps the query's sort; blank is `none`; tokens AND; no relevance
  sort in M1 (ADR 0016).

**Untouched on purpose:** `Model.swift`, `Predicate.swift`, `Model+Query.swift`
(static `text` is not offered — `Post.text(q)` without a scope has no Prose
pull; `Post.byPublicationDate.text(q)` is the shape), the macros, the
`cumulus new` template and `CumulusFixtures` (`Note` has no search pull),
`Package.swift`, ADRs.

## Order of Operations

0. `git fetch origin` and confirm `issue-108-text-search` is `origin/master`
   + `0a0d7f5` only; `swift build` once so `.build/debug` holds the current
   `CumulusData` (the compile-fail harness and step 10's probe read it).
1. **`IndexKind` + `Index.text` + name/specification** (`Index.swift`), with
   `TextIndexSettings` and the `text` fields on `IndexSpecification`/
   `LiveIndex` (`IndexPlan.swift`, builders' default `nil`). `IndexTests`
   new cases. Build; the four traps are `preconditionFailure`s, documented
   on `text`, not pinned (Swift Testing has no death tests — the repo
   stance).
2. **Diff and definition** — `LiveIndex.matches` text clause,
   `indexDefinition` text form; `IndexPlanTests` text diff cases. Pure.
3. **Merge rule** — `DeclarationConflict.reason`, the second-text pass in
   `merge`; `IndexPlanTests` merge cases.
4. **Report lines** — the named second definition, the `(a collection has
   one text index)` suffix, the generalised summary; move the three summary
   pins (`IndexPlanTests` ×2, `IndexIntegrationTests:429`) and the two new
   report cases. Run `swift test --filter 'IndexPlanTests|IndexTests'`.
5. **Live decode + create encoding** (`IndexPreparer.swift`); `LiveIndexTests`
   (the existing `text` case changes expectation; new shapes). Build must
   stay warning-free (`Document` values are `Primitive?`; the numeric
   widening mirrors `order(_:)`).
6. **Red first for the query side.** Add `TextSearchIntegrationTests` with
   the `db prepare` cases (creation, idempotence, live-under-another-name)
   and run with Mongo up — they pass on steps 1–5 alone and pin the server
   contract (85 for the second text index is the server's; the planner
   reports it before sending). Then add the search cases; they must fail to
   compile until step 7 (no `text(_:)` yet) — that is the red.
7. **`Query.text` / `searchString` / `filter` / `description`** (`Query.swift`);
   `QueryTests` cases. Pure.
8. **Terminal short-circuit** (`Query+Terminals.swift`); the closed-handle
   case in `TextSearchIntegrationTests`. Run `swift test --filter
   TextSearchIntegrationTests` with Mongo up, then with
   `CUMULUS_TEST_MONGO_URL=mongodb://localhost:1/x` (skip path, must be
   clean), then a ≥10-run `--skip-build` loop (own collections, sole
   writer).
9. **`IndexIntegrationTests`** new two-text-models case; loop it too.
10. **Compile-fail fixture** `or-nested-text.swift` + `CompileFailTests`
    case `orNestedTextDoesNotCompile` (`naming: ["Query<Post>",
    "Predicate<Post>"]`). Re-probe the wording with the harness's own
    arguments against the rebuilt module (step 0's build is stale by now —
    `swift build` first); the control (line removed) must typecheck
    warning-free.
11. **Docs**: `docs/cli/db-prepare-output.md` (diff every quoted line
    against a test pin), SKILL bullet, ledger tick.
12. `swift format --in-place --recursive Sources Tests`, `/preflight`,
    `bin/check`; Linux proof in `swift:6.2-noble` (`git archive "$(git
    write-tree)"` piped in): `swift build` + `swift test --filter
    'CumulusDataTests'` on the skip path, and re-pin the fixture wording on
    6.2 (the two type names are what the test checks; the sentence is the
    same on both toolchains so far, but it is a checked fact). PR body:
    `bin/check` result, container result, loop result, the step-6 red
    output.

## Test Strategy

Swift Testing throughout; no golden files change (nothing touches the
template compiler); no driver mocks — every Mongo case runs against
`TestDatabase.url` inside `withApp`, gated by `.enabled("MongoDB unreachable
at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }`. Every new
Mongo case owns a `text_*` collection (none exists today — the current set
is `articles`, `database_registered`, `index_*`, `kitchens`, `notes`), is its
sole writer, and drops it at start and end (`withCollection` idiom from
`IndexIntegrationTests`, copied privately — it is `private` there).

**`@Suite("Index declarations")` — `IndexTests.swift`, plus** (private
`@Model("index_articles") Article` gains `subtitle: String?`, `bodyPlain:
String`)
- `textDeclarationDerivesMongoName`: `Index<Article>.text(\.slug, \.subtitle,
  \.bodyPlain).name == "slug_text_subtitle_text_bodyPlain_text"`; a
  single field → `slug_text`; `fields` keep declaration order.
- `textSpecificationCarriesTheServerKeysAndWeights`: `.text(\.slug,
  \.bodyPlain, weights: [\.slug: 10]).specification` has `keys ==
  TextIndexSettings.keys`, `unique == false`, `sparse == false`, `text ==
  TextIndexSettings(fields: ["slug", "bodyPlain"], weights: ["slug": 10,
  "bodyPlain": 1], defaultLanguage: "english", languageOverride:
  "language")`; `kind == .text(weights: ["slug": 10])` (unweighted fields
  absent from `kind`, present in the specification).
- `textDescription`: `.text(\.slug, \.bodyPlain, weights: [\.slug: 10])
  .description == "text { bodyPlain: 1, slug: 10 } in english"` (sorted by
  path).
- `textAndAscendingAreNotEqual`: `.text(\.slug) != Index(\.slug)`; two
  identical `.text` declarations are equal; different weights are not.
- `mixedLiteralInfers`: a private model whose `indexes` is the ADR's
  literal (`Index(\.slug, unique: true)`, `Index(\.status, \.publishedAt)`,
  `.text(…, weights: …)`) yields names `["slug_1",
  "status_1_publishedAt_1", "slug_text_subtitle_text_bodyPlain_text"]`.
- The four traps (empty fields, repeated field, weight on an unlisted
  field, weight < 1) are documented on `text`, not pinned (repo stance).

**`@Suite("Index plan")` — `IndexPlanTests.swift`, plus** (helpers:
`private let textSettings = TextIndexSettings(fields: ["title", "body"],
weights: ["title": 10, "body": 1], …)`, `private let titleBodyText =
declared("title_text_body_text", TextIndexSettings.keys, text: textSettings)`,
`liveText(name:weights:language:override:)` → `live(name,
TextIndexSettings.keys, text: …)` with `fields` alphabetical as the server
lists them)
- `textIndexMatchesByWeightsNotFieldOrder`: live `title_text_body_text`
  with `fields: ["body", "title"]`, same weights → `isEmpty`.
- `textIndexWithOtherWeightsIsAConflict`: live weights `["title": 1,
  "body": 1]` → one `Conflict`, no create; `force` → drop + create.
- `textIndexWithOtherLanguageIsAConflict`: `defaultLanguage: "spanish"` →
  conflict; `languageOverride: "lang"` → conflict (two arms).
- `liveTextIndexUnderAnotherNameIsAConflict`: live `body_text` (keys ==
  `TextIndexSettings.keys`) vs declared `title_text_body_text` → one
  `Conflict` whose `live.name == "body_text"`, nothing created, and
  `body_text` is **not** in `undeclared` (the existing `conflicted` set);
  `force` → drop `body_text`, create the declared.
- `anAscendingIndexNeverMatchesATextIndex`: declared `Index(\.title)`-shaped
  `title_1` vs live text → no false match (keys differ); declared text vs
  live `title_1` → no match either.
- `definitionPrintsTheTextForm`: `titleBodyText.definition == "text { body:
  1, title: 10 } in english"`; live with `languageOverride: "lang"` →
  `"… in english overridden by lang"`; live text with `options:
  ["partialFilterExpression"]` → `"text { … } in english with
  partialFilterExpression"`.
- `secondTextDeclarationOnACollectionIsAConflict`: `merge([Post
  title_text_body_text, Draft body_text])` → `specifications == [first]`,
  `conflicts == [DeclarationConflict(first: Post…, second: Draft…, reason:
  .secondTextIndex)]`; same two declarations on *different* collections →
  both kept; the same text declaration twice (one model) → kept once, no
  conflict (the dedupe rule); an ascending index beside a text index →
  both kept.
- `reportCases` additions: **"second text index"** (`check: false` and
  `true`): `IndexReport(collections: [], declarationConflicts: [<the
  above>])` → contains `conflict   posts.title_text_body_text  declared
  text { body: 1, title: 10 } in english by Post, declared body_text text
  { body: 1 } in english by Draft (a collection has one text index)` and
  `1 declaration conflict; fix the models (no flag resolves it); nothing
  was written`; excludes `nothing to do`, `no models registered`, `would`;
  exit 1. **"text conflict under another name"** (`check: true`): plan from
  `liveTextIndexUnderAnotherNameIsAConflict` → contains `conflict
  posts.title_text_body_text  declared text { body: 1, title: 10 } in
  english, live body_text text { body: 1 } in english` and the existing
  `1 conflict; rerun with --force…`; exit 1. **"would create a text index"**
  (`check: true`): `would create  posts.title_text_body_text  text { body:
  1, title: 10 } in english`, `--check: 1 change pending`, exit 1.
- **Moved pins**: the two existing "declaration conflict" cases' summary
  string becomes `1 declaration conflict; fix the models (no flag resolves
  it); nothing was written`; the per-index line is unchanged (same name →
  no prefix, `.differentSpec` → no suffix). Not a regression: the sentence
  "two models declare the same index differently" was the *only* reason a
  declaration conflict could exist; with a second reason it would be false
  on one of them, and the per-index line already states the specifics. The
  contract document moves in the same step.

**`@Suite("Live index decoding")` — `LiveIndexTests.swift`**: `Case` gains
`text: TextIndexSettings?`. The existing `text` case's expectation changes
to `options: []`, `text: TextIndexSettings(fields: ["body"], weights:
["body": 1], defaultLanguage: "english", languageOverride: "language")`,
keys unchanged — **not a regression**: #106 decoded a text index as "an
index with four options it cannot express" because no declaration could
express one; ADR 0016 §2 says this is a false conflict and the decode must
read it. New cases: the probe's three-field index (`weights: { bodyPlain:
1, subtitle: 5, title: 10 }` as listed, `Int32` values) → `fields ==
["bodyPlain", "subtitle", "title"]`, weights as `Int`; weights as `Int` and
as `Double`; `default_language: "spanish"` and `language_override: "lang"`
read through; a text index with an extra `partialFilterExpression` →
`text` set **and** `options == ["partialFilterExpression"]`; a non-text
index carrying a stray `weights` key → `text == nil`, `options ==
["weights"]` (the exclusion is branch-local); a compound `{ a: 1, _fts:
"text", _ftsx: 1 }` → keys `[a: 1, _fts: 0, _ftsx: 1]`, `text` set.

**`@Suite("Query composition")` — `QueryTests.swift`, plus** (the private
`@Model("articles") Article` in this file gains `static var indexes` with
`.text(\.title, \.seo.title)` — unit-only, never prepared; a second private
`@Model("unsearchable") Plain` without one is declared for the trap's
documentation)
- `searchStringQuotesEveryToken` (table): `"swift"` → `"\"swift\""`;
  `"swift vapor"` → `"\"swift\" \"vapor\""`; `"  swift\t\nvapor  "` → same;
  `"\"swift\" -vapor"` → `"\"swift\" \"-vapor\""`; `"a\"b"` → `"\"ab\""`;
  `""`, `"   "`, `"\""`, `"\" \""` → `nil`.
- `textAddsATopLevelTextKey`: `Query<Article>().text("swift").filter ==
  ["$text": ["$search": "\"swift\""]]`; one predicate → `["title": "a",
  "$text": …]` (two keys, no `$and`); two predicates → `["$and": [...],
  "$text": …]`; the `$text` key is last in every shape (`filter.keys.last ==
  "$text"`).
- `textDoesNotChangeTheSort`: `Article.sort(\.publishedAt, .descending)
  .text("x").sortDocument == ["publishedAt": Int32(-1)]`; `skip`/`limit`
  survive; `text` before `sort` gives the same documents.
- `aSecondTextCallReplacesTheFirst`: `.text("a").text("b").filter["$text"]`
  is `"\"b\""`; `.text("a").text("")` is blank; `.text("").text("a")` is
  not.
- `blankSearchIsKnownEmpty`: `.text("")`, `.text("  ")`, `.text("\"")` →
  `isKnownEmpty`, `filter` has no `$text` key, `description` contains
  `filter: <blank text search>`; `.text("a")` → `!isKnownEmpty`; an
  untouched query → `!isKnownEmpty`.
- `textQueryIsSendable`: the existing `@Sendable` capture pin, on a `text`
  query.
- The no-text-index trap is a `precondition` naming the model, documented
  on `text`, not pinned.

**`@Suite("Text search against MongoDB", .serialized)` —
`TextSearchIntegrationTests.swift`** (Mongo-gated; private `@Model(
"text_posts") Post { id, title: String, subtitle: String?, bodyPlain: String,
publishedAt: Date; indexes: [Index(\.publishedAt), .text(\.title, \.subtitle,
\.bodyPlain, weights: [\.title: 10, \.subtitle: 5])] }`; a `Seed` of
exactly the three probe documents with whole-second dates three, two and
one days back — "Swift on the server"/"vapor"/"Building with Vapor and
MongoDB", "Swifts migrate"/nil/"Birds, not code", "Mongo notes"/"indexes"/
"Text indexes and $text with vapor"; `withPosts` = connect, drop
`text_posts`, `IndexPreparer.prepare(models: [Post.self])` (exit 0),
`insertManyEncoded`, body, drop)
- `oneWordSearchIsNewestFirst`: `Post.sort(\.publishedAt, .descending)
  .text("swift").all(on:)` → titles `["Swift on the server", "Swifts
  migrate"]` (exactly, in that order — the issue's "exactly the matching
  posts, newest first"); the ascending sort reverses them (the query's
  sort, not a score, orders).
- `twoWordSearchRequiresBothWords`: `.text("swift vapor")` → `["Swift on
  the server"]` only (`vapor` matched through the subtitle); `.text("vapor
  swift")` → the same; `.text("swift mongo")` → `[]`.
- `operatorsAreInert`: `.text("-swift")` → `[]` (literal, not negation);
  `.text("\"swift\"")` → the one-word result (the `"` is removed, not
  doubled).
- `terminalsHonourTheFilter`: `.text("vapor").count(on:) == 2`; `.exists(on:)`;
  `.first(on:)` with the descending sort is "Swift on the server";
  `.find(\.title, "Mongo notes", on:)` succeeds and `.find(\.title, "Swifts
  migrate", on:)` throws `ModelNotFound` (it holds no "vapor");
  `.count(groupedBy: \.subtitle, on:)` == `["vapor": 1, "indexes": 1]`
  (the probe's aggregation result).
- `pagingComposes`: `.text("vapor").sort(\.publishedAt, .descending)
  .skip(1).limit(1).all(on:)` → `["Mongo notes"]`; `.skip(2).exists(on:)
  == false`.
- `blankSearchIssuesNoCommand` — the issue's criterion 5, in two halves.
  Half one: `withApp`, connect, `await db.close()`; positive control
  `await #expect(throws: (any Error).self) { try await Post.all(on: db) }`
  (the closed pool throws `MongoError` `.connectionClosed` in 0.000 s —
  Understanding item 4 — so the handle demonstrably fails when touched);
  then on the same handle, for each of `""`, `"   "`, `"\""`:
  `Post.sort(\.publishedAt, .descending).text(q).all(on: db) == []`,
  `.first(on:) == nil`, `.count(on:) == 0`, `.exists(on:) == false`,
  `.skip(5).exists(on:) == false`, `.count(groupedBy: \.subtitle, on:) ==
  [:]`, and `find(\.title, "x", on:)` throws `ModelNotFound<Post>` — none
  may throw anything else. Half two (sanity, live handle inside
  `withPosts`): `.text("").all(on:) == []` while `.text("swift")` on the
  same seed is non-empty, so a blank search is `none` and not "everything".
- `dbPrepareCreatesTheTextIndexOnce` (`text_prepare` collection, own
  private model): before, `listIndexes` → `nil`; `prepare` → exit 0, lines
  contain `create     text_prepare.title_text_subtitle_text_bodyPlain_text
  text { bodyPlain: 1, subtitle: 5, title: 10 } in english`; the raw
  `listIndexes` document (via `IndexPreparer.liveIndexes(of:on:)` **and**
  the independent `db.mongo[…].listIndexes().drain()` oracle for name/key)
  shows `key == {_fts: "text", _ftsx: 1}`, `weights == {bodyPlain: 1,
  subtitle: 5, title: 10}`, `default_language == "english"`,
  `language_override == "language"`, `textIndexVersion == 3`; a second
  `prepare` → `nothing to do`, exit 0; `prepare(check: true)` → exit 0.
- `aLiveTextIndexUnderAnotherNameIsAConflict` (`text_other_name`): hand-run
  `createIndexes([CreateIndexes.Index(named: "body_text", keys:
  ["bodyPlain": "text"])])`; `prepare(check: true)` → exit 1, line
  `conflict   text_other_name.title_text_subtitle_text_bodyPlain_text
  declared text { bodyPlain: 1, subtitle: 5, title: 10 } in english, live
  body_text text { bodyPlain: 1 } in english`; `listIndexes` unchanged;
  `prepare(force: true)` → `drop … body_text`, `create …`, exit 0; the
  declared index is now live and a further run is `nothing to do`.
- `aTextIndexWithOtherWeightsIsAConflict` (`text_weights`): hand-create the
  declared name with `weights: ["title": 1]` only → `prepare(check: true)`
  exit 1, the conflict line shows both definitions; nothing dropped without
  `--force`.

**`@Suite("Index integration")` — `IndexIntegrationTests.swift`, plus**
- `twoTextDeclarationsOnOneCollectionWriteNothing` (`@Model("index_two_text")
  TextA { title; .text(\.title) }` and `TextB { body; .text(\.body) }`):
  for plain/`force`/`check` options, `prepare(models: [TextA.self,
  TextB.self])` → exit 1, line `conflict   index_two_text.title_text
  declared text { title: 1 } in english by TextA, declared body_text text {
  body: 1 } in english by TextB (a collection has one text index)`, the
  generalised summary, `listed(…) == nil` (collection never created).
- The existing `twoModelsDeclaringOneNameDifferentlyWriteNothing` summary
  pin (line 429) moves to the generalised sentence — same justification as
  above.

**`@Suite("Compile-fail fixtures")` — plus**
- `orNestedTextDoesNotCompile`: fixture `or-nested-text.swift` (two
  hand-conformed models as the siblings; `Post` declares `indexes`
  `[.text(\.title)]` so the control is a complete, realistic declaration)
  with `Post.where(.or(\.title == "x", Post.where(\.title == "y")
  .text("swift"))),  // COMPILE-FAIL` — `naming: ["Query<Post>",
  "Predicate<Post>"]`. Probed wording on 6.4 (Understanding item 5). The
  control (line removed) typechecks warning-free. Re-pin on 6.2 in the
  container (step 12).

**Existing tests that change and why it is not a regression:** the three
summary-sentence pins and `LiveIndexTests`' `text` case, both argued above;
`IndexPlanTests`' builders and `LiveIndex`/`IndexSpecification` inits gain
a defaulted `text:` parameter, so every other call compiles unchanged;
`QueryTests`' `Article` gains an `indexes` declaration, which no existing
case reads; `QueryIntegrationTests` is untouched. `DriverBoundaryTests` must
pass unmodified — nothing new is `public` with a driver type; if the
public-surface scan reports a hit, lower the declaration, never widen the
allowlist. No golden changes.

## Non-Goals

- **No relevance ordering** — no `$meta: "textScore"` projection, no
  `sortByTextScore()`, no `rankedByRelevance:` argument yet (ADR 0016 §4:
  "arrives only with a Prose pull"). Do not add the argument "for later".
- **No snippets/highlighting** (#124's app code), **no prefix match**, **no
  language option** beyond `"english"`, **no `language_override`
  declaration**, no case/diacritic sensitivity flags, no Atlas Search.
- **No `$text` predicate** (`Predicate.text(_:)`) — it would make the
  `or`-nesting spellable; the fixture exists to keep it unspellable.
- **No static `Model.text(_:)` forwarder** in `Model+Query.swift`: the
  Prose shape is `scope.text(q)`; a bare `Post.text(q)` has no pull.
- **No `Index.Kind` made `public`**, no `isText` read, no public
  `TextIndexSettings` — an app declares and never inspects.
- **No lazy-connect test seam** (`Database.lazy(to:)` or a `package`
  `MongoDatabase.lazyConnect` wrapper) to make the blank-search proof run
  without Mongo. The closed handle is the real driver refusing a real
  command; a seam would be production code for one test and a third connect
  path for `DriverBoundaryTests` to police.
- **No change to `IndexPlan.diff`** — the `_fts`/`_ftsx` representation
  makes the existing branches do the work. Do not add a text special case
  to the diff "for clarity".
- **No `Document`-level dedupe of `$text` in `filter`**, no `$text` key
  guard in `where` — `Predicate` cannot produce one.
- **No `cumulus new` template or `CumulusFixtures` text index** — `Note`
  has no search pull; the fixture README's "kept in step with the template"
  rule is about the template's content, which does not change.
- **No `textIndexVersion`/`language_override` sent on create** — server
  defaults; sending them would only add keys the comparison then has to
  treat as neutral anyway.
- **No per-token stop-word or stemmer handling in Swift** (a stop-word-only
  search returns `[]` from the server, probed — that is Mongo's behaviour
  and Prose's FTS5 differs; recorded, not papered over).
- **Do not edit ADR 0013, 0015 or 0016.**
- **Do not touch `QueryIntegrationTests`' `articles` model** to add a text
  index — the suite is `.serialized` on a shared seed; text search gets its
  own suite and collection.

## Risks

- **The trap on `text(_:)` evaluates `M.indexes` per call** — a computed
  static that resolves every KeyPath through `fieldPath` `==` comparisons.
  Trivial for Prose's five indexes; note it in the `///` so nobody caches
  it in a `static let` (ADR 0013 §3's `.now` rule applies to scopes, not
  here, but the same reflex would freeze nothing useful).
- **`[PartialKeyPath<M>: Int]` as a dictionary key type under strict
  concurrency**: the dictionary is consumed inside `text(_:)` and never
  stored (the stored form is `[FieldPath: Int]`), so `Sendable` is not at
  issue — the same reason `Index.init` stores `[FieldPath]`. Probed to
  infer on 6.4; the container build is the 6.2 proof.
- **Document key order.** `filter` sets `$text` last by construction
  (BSON `Document` subscript appends); `filter.keys.last == "$text"` is
  pinned so a later refactor that builds the document differently is
  caught — Mongo does not care about the position, the pin is for the
  contract text.
- **Weight values from the server** arrive as `Int32` (probed) but a
  hand-made index may list `Int`/`Double`; widen as `order(_:)` does, and
  a non-numeric weight reads as 0 → mismatch → conflict (never matched).
- **The `_fts` key's `order` is `0`** (non-numeric reads as 0 in
  `order(_:)`); the declared side must use the same `0` or no live text
  index ever matches — hence `TextIndexSettings.keys` is the single source
  for both sides. Never print those keys: `indexDefinition` prints the text
  form whenever `text != nil`.
- **`disconnect()` in a test leaves `withApp`'s `asyncShutdown` to close
  an already-closed cluster** — idempotent (sets flags, empties an empty
  pool); `DatabaseTests` already asserts `.closed` after shutdown.
- **Two models on one collection where only one declares the text index**
  is fine (one kept); the planner only refuses two *text* declarations.
  `#121` must declare the port's text index on `Post` alone.
- **Mongo's `$search` has a length limit** and stop-word-only searches
  return nothing; neither is pinned and neither is Cumulus's to fix.
- **Linux**: nothing platform-sensitive beyond `Character.isWhitespace` (same
  on Glibc Foundation) and the fixture wording; the container run is the
  proof.

## Complexity Assessment

**medium — agree with the label.** Each piece is small and pure: a
second `Index` kind over the existing `[FieldPath]` storage, a settings
struct on both sides of a diff that already handles the conflict shapes,
one extra merge rule, a filter key and a five-line guard in the terminals.
What keeps it above `low` is that it sits on #106's three-oracle discipline
(`listed`, `liveIndexes`, the server's own 85) and must not regress the
idempotence contract — a text index decoded wrongly is a phantom conflict
on every deploy — plus the moved output-contract pins and the
compile-fail re-probe on both toolchains. The Mongo matrix is about ten
cases over four fresh collections; the closed-handle proof is a probed,
no-seam technique.
