---
title: "Text search: text index declaration and `$text` queries sorted by score (home-page search)"
labels: [complexity:medium, area:odm, kind:feature]
depends_on: [04-query-builder, 06-index-migrations-db-prepare]
---
## Milestone & why now
M1. The Prose home page is also the search page: `/` takes `?q=` and runs
SQLite FTS5 over `title, subtitle, body_plain` with highlighted snippets
(`app/models/post/searchable.rb:7–43`, `posts_controller.rb:10–12`). A
read-only public site without search is a regression a reader notices.
Mongo's equivalent is a text index and `$text` with `$meta: "textScore"`;
Atlas Search is not an option because deployment is app + MongoDB only
(PRD §1 goal 3).

Deliberate divergence, decided here: **no server-side snippets** — Mongo
has no `snippet()`. The port computes a `<mark>`-wrapped excerpt in Swift
from `bodyPlain` around the first query term (app code, draft 24). Prefix
matching on the last token (`fts_query`, `searchable.rb:47–51`) has no
`$text` equivalent and is dropped; the ADR-free rationale is recorded in
this issue.

## App-developer API
```swift
@Model("posts")
struct Post {
  static var indexes: [Index] {
    …
    TextIndex(\.title, \.subtitle, \.bodyPlain, weights: [\.title: 10, \.subtitle: 5])
  }
}

let hits = try await Post.live.text(query).sortByTextScore().limit(10).all(on: db)
```

## Rails analogue / deliberate divergence
`pg_search` / SQLite FTS5 via a scope. Divergence named above (no
snippets, no prefix). One text index per collection is a Mongo rule; a
second `TextIndex` on the same model is a compile-time or `db prepare`
error, whichever the implementation can reach.

## Acceptance Criteria
- [ ] `TextIndex(_ fields: KeyPath..., weights:)` is accepted by 06's
      `indexes` builder and `cumulus db prepare` creates it; declaring two
      on one model is refused with a diagnostic naming both.
- [ ] `Query.text(_:)` adds `$text: { $search: … }`; combined with other
      `where` predicates it stays a single filter document (Mongo requires
      `$text` at the top level — the test pins that an `or`-nested `$text`
      is refused with a typed error at query build time, not by Mongo).
- [ ] `sortByTextScore()` projects and sorts on `{ $meta: "textScore" }`;
      calling it without `text(_:)` is a typed error.
- [ ] Integration: three seeded posts; the query "swift" returns the post
      with "Swift" in its title before the one with it only in the body.
- [ ] An empty or whitespace query returns no results and issues no
      command (asserted by the command counter from 05).

## Tests
Unit: filter/sort/projection documents. Mongo integration (skips cleanly):
index creation via 06, ranking assertion.

## Out of scope
Snippets and highlighting (app code, 24). Stemming/language options beyond
`default_language: "english"`. Atlas Search, fuzzy matching, autocomplete.
Search on any collection other than posts (no pull).
