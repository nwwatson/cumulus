---
title: "Design: the Mongo cache store and fragment caching (or the verdict against them)"
labels: [complexity:high, area:queue, area:view, kind:api-design, needs-adr]
depends_on: []
---
## Milestone & why now
M4. PRD §5 lists a "caching layer". PRD §4.5 locks the store: a
TTL-indexed collection behind `cache.fetch(key, expiresIn:)`, with no
Redis. ADR 0041 decision 3 sets one rule for M4's cache: a cached fragment
must never contain `context.csrfTokenField` or `csrfMetaTags`.

The survey found that Prose caches in exactly two places:
1. **A fragment cache** of the post card, `posts/_post.html.erb:2-3`. Its
   key is `[post, post.user&.identity, post.category, snippet&.body_snippet,
   heading, featured, show_category, show_author, show_subtitle,
   show_reading_time, show_excerpt]`. The key is record-versioned and has
   no expiry.
2. **`Rails.cache.fetch(["navigation_items", 1, location])`**
   (`navigation_item/cacheable.rb:15,25`). It is deleted on `after_commit`.
   prose-swift has no `NavigationItem` yet. Its masthead reads
   `Page.navigation` once per request (`LoadSiteContext.swift:11`).

Prose has no HTTP caching (`fresh_when`, `expires_in`). Solid Cache is
capped at 256 MB with `max_age` unset.

Fragment caching a compiled template is not the same as fragment caching
ERB. A compiled card costs a function call, not a template parse, so the
cache saves only the queries the card's props needed. The props are
already loaded. **"More magic than it's worth" is a live verdict.** The
ADR must measure before deciding.

This is new app-developer API with no ADR, so `/design-api` runs first.

## App-developer API
To be settled by `/design-api`. Starting sketch:
```swift
// store
let nav = try await req.cache.fetch(["navigation", location], expiresIn: .hours(1)) {
    try await Page.navigation.all(on: req.db)
}
try await req.cache.delete(["navigation", location])

// fragment, if the ADR keeps it
@cache(post.cacheKey, showExcerpt)
  <article>…</article>
@end
```

The ADR must decide:
1. **The store.** It is a collection with a TTL index on `expiresAt`. The
   values are Codable, stored as BSON. Decide whether a key is a typed
   array or a `String`. Decide what `fetch` does on a decode failure
   after a type changes: treat it as a miss and overwrite it.
2. **Where it lives.** PRD §3 places the cache in `CumulusQueue`, and the
   `area:queue` label says "jobs and cache". Decide whether it stays
   there or moves to CumulusData. It needs a database, not a worker.
3. **The record version.** Decide on Rails' `cache_key_with_version`
   spelled from `updatedAt` (ADR 0013 §7). Decide what a model without
   timestamps does.
4. **Fragment caching: build it or not.** Measure the post index
   (10 cards) rendered with and without a cache hit on prose-swift's
   seeded data. Record the numbers. If a hit saves less than a database
   round trip, the verdict is "not built", and draft 08 closes with this
   ADR.
5. **If it is built:** decide whether it is a template directive (a
   compiler change, golden blast radius, ADR 0002 amendment) or a Swift
   call in a component (`context.cached(key) { … }`).
6. **ADR 0041's rule, enforced.** A fragment that renders
   `csrfTokenField` or `csrfMetaTags` inside a cached region is refused at
   compile time, at render, or by a debug assertion. Decide which, and
   test it.
7. **Development and test.** Rails uses a memory store in development
   and a null store in test. Decide the defaults.
8. **The size cap.** Decide whether the collection is capped or whether
   TTL alone bounds it.

## Rails analogue / deliberate divergence
`Rails.cache.fetch`, `cache(record) do … end`, and Solid Cache. The
divergence is that the cache is keyed by typed values, not
`to_param`/`cache_key` duck typing, and that fragment caching must earn
its place against compiled templates.

## Acceptance Criteria
- [ ] An ADR is accepted. It answers questions 1–8 and records the
      measurement from question 4 with its method.
- [ ] If the verdict on fragment caching is "not built", the ADR says
      what replaces the `_post` cache in the port, if anything. Draft 08
      and draft 15 are then closed as "not planned", with the ADR linked.
- [ ] The ADR names the tests that drafts 07 and 08 must add, including
      ADR 0041's token-leak test.

## Tests
None. This is a design issue.

## Out of scope
- HTTP caching (`ETag`, `Last-Modified`, `Cache-Control` on HTML).
  Prose has none.
- Russian-doll touch propagation (`touch: true`).
- A distributed or in-memory LRU layer in front of Mongo.
