---
title: "Port: cache the post card fragment (Prose `posts/_post.html.erb`)"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [08-view-fragment-cache]
---
## Milestone & why now
M4: the "caching layer". This is conditional on draft 02's verdict. If
fragment caching is not built, close this issue as not planned alongside
draft 08.

Prose caches each post card with the key `[post, post.user&.identity,
post.category, snippet&.body_snippet, heading, featured, show_category,
show_author, show_subtitle, show_reading_time, show_excerpt]`
(`posts/_post.html.erb:2-3`). prose-swift's card is
`app/views/components/post_card.html` (used by the index,
category, tag and author pages).

## App-developer API
App code, in the form draft 02's ADR settled.

## Rails analogue / deliberate divergence
Same key components. The author identity's and the category's versions
come from their `updatedAt` (draft 02, question 3).

## Acceptance Criteria
- [ ] The post card renders through the fragment cache with a key
      covering every input the card shows. Use Prose's list as the
      checklist and adapt it to prose-swift's props.
- [ ] Editing the post, its category or its author's identity
      invalidates the card. One test for each.
- [ ] The card contains no form token or CSRF meta tag. This is covered
      by draft 08's refusal and asserted here on the real component.
- [ ] Record the measured render time of `/` with a cold cache and a
      warm cache, using seeded data, in the PR.

## Tests
prose-swift `AppTests` against a real Mongo.

## Out of scope
- Caching navigation. prose-swift has no `NavigationItem`. Navigation
  items' admin CRUD and `patch :move` moved to M5 (the M4 ledger, owner's decision 4).
