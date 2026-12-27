# 0016 — Text search: a text form of `Index`, and `Query.text(_:)` as a date-ordered filter

**Status:** accepted · 2026-10-02 · extends 0013 §8 (does not supersede it)
· amended by 0112 (`text` without a text index throws when the query runs)

ADR 0013 §8 reserved "a text-index form on the same type" for #108. This
record settles that form, the query side, and the divergences from Prose's
SQLite FTS5 search. It also corrects #108's sketch, which predates §8's
settlement (a result builder over an untyped `[Index]` holding a separate
`TextIndex` type — both rejected there).

## The need

M1. Prose's home page is its search page: `/?q=` narrows the post listing
(`posts_controller.rb:7–22`, `post/searchable.rb`). Deployment is app +
MongoDB only (PRD §1 goal 3), so the engine is a Mongo text index and
`$text` — not Atlas Search.

What Prose actually does, read from the source rather than the issue:

- The listing is `Post.live.where.not(featured).by_publication_date` and
  `search(q)` is chained *after* it. Rails' `order` appends, so the sort is
  `published_at DESC, rank`: **results are newest-first**, with relevance
  only breaking ties between identical timestamps. The `ORDER BY rank` in
  `search_with_snippets` serves only the snippet lookup.
- `fts_query` quotes every whitespace token, so `swift vapor` requires both
  words (FTS5's implicit AND) and `-`/`"` in user input are inert; the last
  token gets a `*` prefix match.
- `search` on a blank query is `none`.

## The decision

```swift
@Model("posts")
struct Post {
    var title: String
    var subtitle: String?
    var bodyPlain: String
    …
    static var indexes: [Index<Post>] {
        [
            Index(\.slug, unique: true), Index(\.status, \.publishedAt),
            Index(\.categoryID), Index(\.authorID),
            .text(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5]),
        ]
    }
}

// PostsController.index — Rails: `all_posts = all_posts.search(@query) if @query`
var listing = Post.byPublicationDate.where(.notIn(\.id, featuredIDs))
if let q = req.query[String.self, at: "q"] { listing = listing.text(q) }
let posts = try await listing.skip(offset).limit(10).all(on: req.db)
let more = try await listing.skip(offset + 10).exists(on: req.db)
```

### 1. Declaration: `Index.text(_:weights:)`

`static func text(_ fields: PartialKeyPath<M>..., weights: [PartialKeyPath<M>: Int] = [:]) -> Index<M>`
on the existing `Index<M>`, so §8's array literal is unchanged and a text
index sits beside the ascending ones. Fields resolve through `fieldPath`
like `Index.init`; an empty field list, a field named twice, a weight on a
field not listed, or a weight below 1 traps naming the model (programmer
errors in a declaration, ADR 0013 §2). Unweighted fields weigh 1.

- **Name:** Mongo's default, `title_text_subtitle_text_bodyPlain_text`, so
  `db prepare` and a hand-run `createIndex` agree, as for ascending indexes.
- **Language:** `default_language: "english"` — Mongo's own default, sent
  explicitly so the declaration says what it relies on. No other language
  option is declarable.
- **`language_override`:** left at Mongo's default `"language"`. A model
  field named `language` would silently switch the analyzer per document;
  Prose's posts have none. Recorded, not guarded.

### 2. One text index per collection — a `db prepare` error

Mongo allows one text index per collection. An array literal cannot express
"at most one", so this is refused where it can be reached: #106's
declaration merge gains the rule, and two text declarations on one
collection (one model or two sharing it) are a declaration conflict naming
both models and both index names, reported before any write, under every
flag. A live text index under a different name than the declared one is the
existing conflict path.

`db prepare` must also *read* a text index. `listIndexes` reports it as
(probed, MongoDB 8.0.26):

```
key: { _fts: 'text', _ftsx: 1 }, name: 'title_text_body_text',
weights: { body: 1, title: 10 }, default_language: 'english',
language_override: 'language', textIndexVersion: 3
```

Under #106's rule that every option outside the neutral set is a conflict,
that would be a permanent false conflict. A live index whose key is
`_fts`/`_ftsx` is therefore decoded as a text index — fields and weights
from `weights` — and compared on fields, weights, `default_language` and
`language_override`; `textIndexVersion` is neutral for text indexes.

### 3. Query: `Query.text(_:)` is a filter, ordered by the query's own sort

`func text(_ search: String) -> Query` adds
`$text: { $search: <tokens> }` as a top-level key of the filter, beside
the `$and` of the other predicates — one filter document. It **does not
change the sort**: `Post.byPublicationDate.text(q)` is newest-first, as in
Prose. A second `text` call replaces the first (Mongo allows one `$text`).

- **Tokens AND, operators inert (Prose's `fts_query`).** The input is split
  on whitespace, `"` characters are removed from each token, and each token
  is sent as a quoted phrase: `swift vapor` → `"swift" "vapor"`. Probed on
  8.0.26: quoted phrases AND across fields (`"swift" "vapor"` matched only
  the documents holding both); a quoted token matches case-insensitively as
  a substring of the indexed text, so `"swift"` also matches `swifts`; a
  quoted `"-swift"` is literal, where an unquoted `-swift` is negation.
- **`$text` cannot be nested in `or`.** `text` is a `Query` method and
  `Predicate.or(_:)` takes `Predicate`s, so an `or`-nested `$text` does not
  compile. #108's criterion asked for a typed error at query build time;
  the error case does not exist to be thrown.
- **A blank search is `none`.** `text("")` or a whitespace-only string
  marks the query known-empty: `all`/`first`/`count`/`exists`/`find`
  return `[]`/`nil`/`0`/`false`/`ModelNotFound` without a server round
  trip. Rails analogue: `return none if query.blank?` (`searchable.rb:8`).
- **No text index declared:** `text(_:)` on a model whose `indexes` holds
  no text index traps naming the model — a programmer error, caught on the
  first request instead of as Mongo's code 27 ("text index required").

### 4. Divergences from Prose

- **No relevance ordering in M1.** Prose has none to port (see The need).
  `sortByTextScore()` and #108's title-before-body ranking criterion are
  dropped; a relevance sort arrives only with a Prose pull, and when it
  does it is spelled as an argument of `text` (`text(q, rankedByRelevance:
  true)`) so a score sort without a search cannot be written.
- **No snippets.** Mongo has no `snippet()`; the excerpt around the first
  term is app code (draft 24).
- **No prefix match on the last token.** `$text` has no `term*`. The
  substring behaviour of quoted tokens recovers some of it (`swift` →
  `swifts`), but not across stems (`swift` does not find `swiftui`).
- **Stemming is Mongo's English stemmer**, used to select candidates;
  FTS5's default tokenizer did not stem. A quoted token must still appear
  as a substring, so a search finds no more than the words typed.

## Rails analogue

`scope :search` over SQLite FTS5 (or `pg_search`): a scope that filters by
a full-text match. Cumulus keeps the shape — a query refinement chained onto
a scope — with the divergences in §4. The type system does what Rails'
`none` and SQL quoting do at runtime: the `or`-nesting rule is a compile
error rather than a server error.

## Rejected alternatives

- **A separate `TextIndex` type in a result builder (#108's sketch).**
  §8 already rejected the builder, and `[Index<Post>]` cannot hold a second
  type without an existential protocol over both.
- **Shipping `sortByTextScore()` now.** Prose orders search results by
  date, so relevance is a behaviour change with no pull (prime directive 2).
- **A type-state `TextQuery<M>` so score sorting exists only after
  `text`.** It duplicates every builder and terminal, or turns every
  `Query<Post>` scope into `Query<Post, Mode>`. More magic than it's worth.
- **A parameter-pack `Index.text<each V: TextIndexable>` rejecting
  non-string fields at compile time.** It catches a rare mistake (Mongo
  silently skips non-string values) with the hardest generic in the ODM.
  More magic than it's worth.
- **Mongo's default `$search` (OR, operators live).** Broader results than
  Prose, and a reader's `-` would negate. Rejected for the faithful AND.
- **Approximating snippets with `$regexFind` in an aggregation.** Slow, not
  equivalent to `snippet()`, and app code regardless.

## What this touches

`CumulusData` only — `Index` (an index kind, weights), `IndexPlan` (text keys,
live text-index decoding, the one-text-per-collection merge rule),
`IndexPreparer` (create encoding), `Query` (the search term, filter assembly)
and the terminals (the known-empty short-circuit). No macro change, no
generator change, no new dependency; ADR 0015's inventory is unchanged.

## Consequences for #108

- Its sketch is replaced by the one above.
- Criterion 1: `Index.text` in the `indexes` array literal (not a builder);
  two text declarations are refused by `db prepare`, naming both.
- Criterion 2: `text(_:)` adds a top-level `$text` in one filter document;
  the `or`-nested case is a compile-fail fixture, not a typed error.
- Criterion 3 (`sortByTextScore`) is dropped.
- Criterion 4 becomes: three seeded posts; `text("swift")` on
  `byPublicationDate` returns exactly the matching posts, newest first; a
  two-word search returns only posts holding both words.
- Criterion 5: blank queries return no results and issue no command. There
  is no "command counter from 05" — #105 was folded into #102/#104 — so the
  test proves no I/O with a database handle that fails if touched.
