# 0059 — `Condition.contains(_:_:caseSensitive:)`: a substring match on a `String` field

**Status:** accepted · 2026-12-10 · extends 0013 §3 (conditions are
KeyPath-typed factories) and 0054 §2 (the array `contains` family); leaves
0016 (text search) and 0015 (no driver type crosses the boundary) unchanged

Issue #364, a gap found porting #310. Implemented by #364 itself.
Unblocks #310's "the newsletter list … searches by title as Prose's index
does".

## Pulling need (M3)

`prose-rails/app/models/newsletter.rb`:

```ruby
scope :search, ->(query) {
  where("title LIKE :q", q: "%#{sanitize_sql_like(query)}%")
}
```

`Admin::NewslettersController#index` chains it when `params[:search]` is
present. `Admin::SubscribersController#index` does the same over two
fields (`subscribers.email LIKE ? OR identities.handle LIKE ?`); #309 left
that search out for want of this condition.

`Query.text` (ADR 0016) is not the same search. It needs a text index and
selects candidates by stemmed word, so `news` does not find "Newsletter
#3", and `#3` finds nothing at all. SQLite's `LIKE` is a substring match,
case-insensitive for ASCII, with `%` and `_` in the input escaped by
`sanitize_sql_like`.

## The app developer's code

```swift
// app/controllers/admin/NewslettersController.swift
func index(_ req: Request) async throws -> some AsyncResponseEncodable {
    let search = req.query[String.self, at: "search"]
    var newsletters = Newsletter.where()
    if let search, !search.isBlank {
        newsletters = newsletters.where(.contains(\.title, search, caseSensitive: false))
    }
    let found = try await newsletters.sort(\.updatedAt, .descending).all(on: req.db)
    …
}
```

The subscriber search, when it is ported, matches the email here and the
handle on `identities` (a second query for the identity ids, then
`.or(.contains(\.email, q, caseSensitive: false), .in(\.identityID, ids))`).

## Decisions

1. **Spelled `contains`, as Swift spells it.** `Condition.contains(_
   keyPath: KeyPath<M, String>, _ substring: String, caseSensitive: Bool =
   true)`, plus the same for `KeyPath<M, String?>`. Swift's
   `String.contains(_:)` is a substring test and `Array.contains(_:)` an
   element test; Cumulus already has the array one (`.contains(\.labelIDs,
   id)`), so the pair reads the way Swift does. The overloads cannot
   collide: a `String` field is not an `[E]` field, and an array of
   strings (`[String]`) only fits the element form.
2. **`caseSensitive` defaults to `true`, as Swift's does.** Prose's
   SQLite `LIKE` is case-insensitive, so a port passes `caseSensitive:
   false` explicitly, as ADR 0056 spells `.unique(\.name, caseSensitive:
   false)`. The default follows Swift, not SQLite, because the call reads
   as Swift.
3. **The substring is literal.** Every regular-expression metacharacter
   in it is escaped, so `%`, `_`, `.`, `*`, `(` and `\` match themselves.
   This is what `sanitize_sql_like` does for `LIKE`. There is no wildcard
   syntax. A NUL byte, which the server refuses inside a pattern,
   is sent as the escape `\x00`. A pattern over the server's 32,764-byte limit is
   refused; capping the input is the caller's job.
4. **Case-insensitive means Mongo's `i` option.** It folds ASCII, as
   SQLite's `LIKE` does, and also the Unicode letters Mongo's PCRE folds
   (`É`/`é`). That is a superset of Prose's behaviour, and a search for a
   word with an accent is no worse for it. The implementation's tests pin
   both.
5. **An empty substring matches every document whose field is a
   string**, and a document whose optional field is `nil` or missing
   never matches, whatever the substring. Prose only searches a present
   (non-blank) query, and so does the port; the condition does not mark
   itself empty the way a blank `text` search does (ADR 0016 §3), because
   an empty `LIKE '%%'` matches everything too.
6. **No index is used for the match.** An unanchored regular expression
   scans every document (or every index key). This is for admin lists of
   hundreds or thousands of rows, as Prose uses it; a public search uses
   `text` (ADR 0016).

## Rails analogue and the divergence

`where("title LIKE ?", "%#{sanitize_sql_like(q)}%")`, or Arel's
`arel_table[:title].matches("%#{q}%")`. The divergence: the field is a
KeyPath, so a misspelt or non-`String` field does not compile (ADR 0013
§3), and the input is escaped by the framework rather than by remembering
`sanitize_sql_like`, so a `%` typed into the search box cannot widen the
match.

## Alternatives rejected

- **`.like(\.title, "%\(q)%")` with SQL wildcards.** It keeps the SQL
  spelling and with it the escaping burden: forget to escape and a typed
  `%` matches everything. More SQL than Swift.
- **`.matches(\.title, regex)` taking a pattern.** Swift's `Regex` cannot
  be turned into Mongo's PCRE reliably, a `String` pattern invites
  injection from a search box, and Prose has no use for a pattern. Added
  when a port pulls one.
- **Using `Query.text` with a text index on the title.** No new API, but
  it is word search, not substring search: it would change what Prose's
  admin finds (`news` would not find "Newsletters").
- **A separate name (`includes`, `substring`).** A second word for what
  Swift calls `contains`, chosen only to avoid an overload that does not
  in fact collide.

## Consequences

- **CumulusData:** two factories in `Condition.swift`, building
  `{path: {$regex: <escaped>, $options: "i"}}` (no `$options` when case
  sensitive). The escaping is an internal helper that walks Unicode scalars, so a
  metacharacter with a combining mark attached is still escaped. No public type is added,
  and no driver type is public.
- **Tests:** `QueryTests` pins the filter document and, per
  metacharacter, the escaping; an integration test against MongoDB pins the matches
  (substring, case, metacharacters, `nil` and missing optionals, accents).
- **Docs:** the conventions skill lists `.contains` beside the array
  conditions.
- **prose-swift:** #310's newsletter index uses it. The subscriber search
  #309 omitted can be ported later with this condition on each collection.
