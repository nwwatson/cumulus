---
name: cumulus-port-page-probes
description: How a prose-swift *page* port (controller action + view + head helpers) is reviewed — settled on #124 / prose-swift PR #5 (clean, 2026-10-30): AC-contradicts-Rails grading rule, the Rails files to diff per page, discriminating-seed check for ranking tests, the bodyHTML≠bodyPlain sentinel for "never the body", where the M1 "no HTML 404" and "no command counter" claims are documented, and the two process gaps that recurred from #123
metadata:
  type: project
---

Second port review (#124, posts index/show; first was #123, see
[[cumulus-port-layout-probes]]). Same two-repo shape; prose-swift
`bin/check` ran in ~2 s cached with Mongo up (116 tests, 11 suites).

**Grading rule settled on #124: an AC that misdescribes Rails is not the
contract for a port.** AC 2 said `?q=` "hides the featured hero"; the
issue's own API sketch even had `query == nil ? … : nil`. But
`posts_controller.rb:8` computes `@featured_posts` unconditionally and
`index.html.erb:12` guards only on `any?`, and the issue's "Rails
analogue / deliberate divergence" section listed no hero divergence —
so "hides" was a misreading, not a design choice. Graded **partly met,
documented deviation, not blocking**, with an ask for a one-line AC
amendment in the closing comment. Test for this before deciding: does
the issue's divergence section *claim* the behaviour as deliberate? If
not, the Rails source wins and the deviation is process, not
correctness. The plan posted as an issue comment counts as "surfaced".

**Rails files to read per page** (all under `prose-rails/app/`):
`controllers/<x>_controller.rb`, `views/<x>/*.html.erb` plus every
partial it renders, `models/post/discoverable.rb` (related/prev/next),
`helpers/meta_tags_helper.rb` (head tags + JSON-LD hashes, conditional
keys), `services/toc_extractor.rb` (`MIN_HEADINGS = 3`),
`config/locales/en.yml` for pinned strings (`grep -n -A2 <key>`).
Compare conditional-key order in `Schema.swift` structs against the Ruby
hash: Rails adds `description`/`image`/`keywords`/author `url` only when
present; the port must encode `nil` → key absent, and the pinned JSON is
`.sortedKeys` so compare by key, not position.

**Checks that paid off:**
- **Discriminating seed for ranking tests.** For "shared tags → category
  → recency" ask whether each rule is *separable* in the seed: B (more
  shared, older) must beat C (fewer, newer) — recency-only would flip; D
  (category, old) must beat F (no category, newest) — recency back-fill
  would pick F; the draft/scheduled posts must carry the *best* tags +
  category + newest date so a missing `live` anywhere ranks them first.
  #124's seed (`PostsControllerTests.seedShow`) had all three.
- **"Never the body" without vacuity:** the teaser is by definition the
  first 300 chars of `bodyPlain`, so a seed with `bodyHTML` text ==
  `bodyPlain` cannot assert absence. The right shape is `bodyHTML:
  "<p>SENTINEL</p>"` with an unrelated `bodyPlain`, then
  `!contains("SENTINEL")`. Accept that `seoDescription` from `bodyPlain`
  still lands in `<meta name="description">` — Rails does the same.
- **Two predicates on one field** (`live`'s `publishedAt <= now` plus
  `previous`'s `publishedAt <`) — proven ANDed by the "scheduled post
  newer than F is not F's next" case; no need to read the builder.
- **Snippet `<mark>` contract** (`PostPageCard.snippet`, the #123 ask):
  producer must escape *each word first* then wrap; tokeniser must equal
  `Query.searchString` (`Sources/CumulusData/Query.swift` ~L108) so
  marks match what Mongo matched.
- **Optional in an attribute renders `content=""`**, not an omitted
  attribute (`HTMLBuffer.swift` ~L125 "nil renders nothing"); Rails
  `tag.meta(content: nil)` omits. Only a nit when unreachable.

**Where the M1 "no X exists" claims are documented** (cite, don't
re-derive): no HTML 404 page → `docs/plans/issue-112.md` L41 ("no HTML
error page in M1"; `{"error":true,…}` is the not-found body); no
"command counter from 05" → ADR 0016 L188 (#105 folded away) —
count-before/after over `ProseImporter.models` + `Equatable` re-read on
a sole-writer database is the accepted substitute.

**Recurred from #123 (both Should Fix, never Blocking):**
- The plan's "Comment on #<next>" step was again not posted (`gh issue
  view 125 --comments` showed only the #123 hand-off).
- Planner memory shipped in the cumulus PR contradicted the code the
  same PR describes (`project_port_page_facts.md` said "`any` return,
  not a framework gap"; #168 filed from this port says `Root`/`Get`
  refuse `any`). Grep the shipped memory for the gap number.
- The ledger tick `[x] #124` lands before merge (convention since #123).

**Why:** a page port is a controller + ~10 templates + two head
helpers; the only real defects are Ruby-conditional misreads and
vacuous "absent" assertions, and both are caught by the seed/sentinel
checks above in minutes.

**How to apply:** #125 (authors/categories/tags/pages), #126
(feed/sitemap/robots), every M2 admin page. Related:
[[cumulus-port-layout-probes]], [[cumulus-review-workflow]],
[[cumulus-query-builder-probes]].
