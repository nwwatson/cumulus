# M1 expansion — ledger

Produced by `/expand-milestone M1 draft` on 2026-09-24, after epic #17 (M0)
closed. Not an issue draft: files with a YAML `title:` header in this
directory are drafts; this file is the ledger `file` mode updates.

## How the seeds were reconciled with the code and with Prose

Epic #18's coarse checklist was written before anyone read
`prose-rails` closely. A survey of its public surface (`config/routes.rb`,
`app/models/post/*.rb`, `app/controllers/{posts,authors,categories,tags,
feeds,sitemaps,robots,pages}_controller.rb`, `app/views/layouts/
application.html.erb`, `db/structure.sql`) changed five things:

| Seed on #18 | What the survey found | Draft |
|---|---|---|
| "Aggregation pipeline builder (the archive needs it)" | Prose has **no archive page**. The real `$group` pulls are related-posts ranking (`post/discoverable.rb:21`) and per-author post counts (`authors/index.html.erb`). | 07 — with an explicit "close as more magic than it's worth" exit |
| "Controllers, request context via TaskLocals, `req.identity`" | M1 is read-only with no sessions; `req.identity` is M2/M3. What every page *does* need per request is `SiteSetting` + `Page.navigation` for the layout. | 13 |
| "Public layouts and components" | The layout needs `yield :head` — already filed as **#29** (named slots, needs-adr). Search is on the home page (SQLite FTS5) and is a public read. | 23 blocked on #29; 08 adds text search |
| "SQLite→Mongo importer" | Action Text bodies carry signed `sgid` attachment tags that resolve only inside Rails, so rendering (and sanitizing) happens Rails-side at export. `db/schema.rb` is stale — `structure.sql` is the truth. | 22, 21 |
| "Dockerfile and a production-shaped deploy" | `cumulus new` already ships a Dockerfile; what's missing is Tailwind + asset build, `db prepare` at start, `MONGO_URL`, `/up`, compose. | 19 |

Fenced out of M1 on purpose (Prose GETs that **write**): post-view
tracking (`concerns/trackable.rb`), `SiteSetting.first_or_create!`,
the `cache(post)` fragment, lazy image variants. Each is named in the
draft whose page would otherwise reproduce it.

Standing risks pulled in because this is their milestone (PLAN.md):
macro build cost (10) and MongoKitten bus factor (09). Image processing
(M5) and WebSocket streams (M4) stay coarse.

Already filed — skipped, no duplicates: **#29** named slots (M1 gap,
needs-adr → `/design-api`). **#16** sanitizer is M5 and not pulled here
(22 explains why the import crosses the boundary once, in Rails).

## Drafts

| File | Title (short) | complexity | area | kind | needs-adr | depends on |
|---|---|---|---|---|---|---|
| 01-design-odm-surface | Design: the ODM surface (ADR 0013) | high | odm, core | api-design | **yes** | — |
| 02-model-macro | `@Model` + `@Embedded` macros: default-aware Codable, KeyPath→BSON | high | odm | feature | ~~yes~~ (ADR 0013) | 01 |
| 03-database-boot-and-request-access | `MONGO_URL`, connection lifecycle, `req.db` | medium | core, odm | feature | | 01 |
| 04-query-builder | KeyPath predicates, sort/skip/limit, find/first/all/count/exists, scopes | high | odm | feature | ~~yes~~ (ADR 0013) | 01, 02 |
| 05-embedded-references-timestamps | ~~`@Embedded`, `@References`, `@Timestamps`~~ closed by ADR 0013 | high | odm | feature | — | 01, 02, 04 |
| 06-index-migrations-db-prepare | `static var indexes` + `cumulus db prepare` | high | odm, cli | feature | ~~yes~~ (ADR 0013) | 01, 02, 03 |
| 07-aggregation-pipeline | ~~`$match/$group/$sort/$limit/$project` → typed results~~ closed for M1 by ADR 0013 §9 | high | odm | feature | — | 01, 04 |
| 08-text-search | Text index + `$text` + score sort | medium | odm | feature | | 04, 06 |
| 09-risk-mongokitten-isolation | Risk: what driver types leak | low | odm | risk | | 01 |
| 10-risk-macro-build-cost | Risk: measure swift-syntax / macro cost vs #26 baseline | low | ci | risk | | 01, 02 |
| 11-design-routes-dsl | Design: routes result builder (ADR 0010) | high | core | api-design | **yes** | — |
| 12-routes-dsl | `RouteDefinition`, `Resources`/`Root`/`Get`, catch-all, typed params, path helpers | high | core | feature | yes (until 11) | 11 |
| 13-request-context | `@RequestLocal` + before filter (site settings, navigation) | high | core | feature | yes (until 11) | 11, 12 |
| 14-cumulus-routes | `cumulus routes` | medium | cli | feature | | 12 |
| 15-design-assets | Design: CumulusAssets + RenderContext members (ADR 0011) | high | assets, view | api-design | **yes** | — |
| 16-asset-digest-and-path-helper | `App assets build`, manifest, cache headers, `context.assetPath` | high | assets, view, core | feature | | 15 |
| 17-importmap-and-hotwire | Importmap, vendored Turbo/Stimulus, Tailwind release | medium | assets, cli | feature | | 15, 16 |
| 18-render-non-html | Gap: XML/text responses (feed, sitemap, robots) | high | core, templates, view | gap | **yes** | — |
| 19-production-deploy-template | Dockerfile + compose + `db prepare` + `/up` | medium | cli, assets | feature | | 03, 06, 16, 17 |
| 20-port-bootstrap-prose-swift | Port: `cumulus new prose-swift --path` | low | port | chore | | — |
| 21-port-public-models | Port: six public models, scopes, indexes | medium | port | feature | | 02, 04, 05, 06, 20 |
| 22-port-sqlite-importer | Port: `prose:export` + `prose import` | high | port | feature | | 21, 06 |
| 23-port-public-layout-and-components | Port: layout, masthead, theme, SEO slot, post card | high | port | feature | | **#29**, 13, 16, 17, 21 |
| 24-port-posts-index-and-show | Port: `/` and `/posts/:slug` | high | port | feature | | 23, 07, 08, 12 |
| 25-port-authors-categories-tags-pages | Port: authors, categories, tags, pages catch-all | medium | port | feature | | 23, 12, 07 |
| 26-port-feed-sitemap-robots | Port: feed, sitemap, robots | medium | port | feature | | 18, 21, 12 |
| 27-m1-demo-production-deploy | ~~M1 demo + parity check~~ reworked 2026-11-17: `cumulus db seed` + dev data set + M1 demo on it; parity → M5 | high | odm, cli, port, docs | feature | **yes** | 19, 24, 25, 26 |

Counts: high 15 · medium 9 · low 3. `needs-adr` on implementation drafts
(02, 04–07, 12–13, 16–17) comes off when the design issue ahead of them
lands; `/implement-issue` refuses them until then, which is the intent.
Four fresh ADRs are expected: 0009 ODM, 0010 routes, 0011 assets, 0012
non-HTML responses — plus #29's. (As landed: #29 took 0009, so the ODM
is ADR 0013.) Run the three `api-design` drafts and
#29 through `/design-api` first; nothing else can start.

Sizing notes: 03, 14, 17, 19 are medium because `cumulus dev` (#13) and
`cumulus new` (#12) already established the subprocess and generator
patterns they follow. 08 is medium because 06 owns the index and 04 owns
the query shape — it adds one operator and one index kind. 13 is high
for the concurrency criterion (TaskLocal scope around render), not its
size.

## Progress — suggested order of work

Tick a box in the same PR that closes the issue (CLAUDE.md → Workflow).
Order is the dependency order; the three design issues and #29 are
parallel and unblock everything. Drafts appear by slug until filed.

- [x] #101 — design-odm-surface — via `/design-api` → ADR 0013
- [x] #111 — design-routes-dsl — via `/design-api` → ADR 0010
- [x] #115 — design-assets — via `/design-api` → ADR 0011
- [x] #29 — Gap: named slots (`yield :head`) — via `/design-api` → ADR 0009 (+ ADR 0014)
- [x] #118 — render-non-html — via `/design-api` → ADR 0012
- [x] #120 — port-bootstrap-prose-swift
- [x] #102 — model-macro
- [x] #109 — risk-mongokitten-isolation
- [x] #110 — risk-macro-build-cost
- [x] #103 — database-boot-and-request-access
- [x] #104 — query-builder
- [x] #105 — embedded-references-timestamps — closed by ADR 0013 (folded into #102/#104)
- [x] #106 — index-migrations-db-prepare
- [x] #107 — aggregation-pipeline — closed for M1 by ADR 0013 §9
- [x] #108 — text-search
- [x] #112 — routes-dsl
- [x] #113 — request-context
- [x] #114 — cumulus-routes
- [x] #116 — asset-digest-and-path-helper
- [x] #117 — importmap-and-hotwire
- [x] #119 — production-deploy-template
- [x] #121 — port-public-models
- [x] #122 — port-sqlite-importer
- [x] #123 — port-public-layout-and-components
- [x] #124 — port-posts-index-and-show
- [x] #125 — port-authors-categories-tags-pages
- [x] #126 — port-feed-sitemap-robots
- [x] #127 — m1-demo-seed-data (reworked: no real Prose content to import yet → `cumulus db seed` + dev data set)
- [x] Run the demo end to end (`bin/demo-m1` on the seeded data set)
- [x] Tick epic #18
- [x] Expand M2 (`/expand-milestone M2`)

### Follow-ups filed during M1

Add a box here for every `kind:gap` the port files, so the milestone's
real cost is visible.

- [x] #134 — Gap: optional `@Embedded` diagnostic (follow-up from #102) → ADR 0021
- [x] #136 — Chore: macro diagnostics from the #102 review (conformance, `id` forms, `let` defaults, multi-binding, container name)
- [x] #139 — Gap: `Predicate`/`SortOrder` ambiguous with Foundation in Vapor-importing files — via `/design-api` (follow-up from #104) → ADR 0023
- [ ] #141 — Chore: an open component inside a nested `@fill` blames the enclosing directive (follow-up from #29)
- [x] #142 — Bug: `cumulus new` copies untracked `.build/` from `AppTemplate` into generated apps (follow-up from #120)
- [x] #149 — Chore: document the harmless swift-syntax 602.0.0 "Internal Error … Corrupted JSON" build line; keep the prebuilt pin → ADR 0017
- [x] #156 — ADR: decide the asset subsystem namespace, `app.assets` vs `app.cumulus.assets` (follow-up from #116) → ADR 0097
- [x] #158 — Chore: importmap/vendoring review nits (follow-up from #117)
- [x] #161 — Gap: insert(on:) per ADR 0013 §11 (follow-up from #121)
- [x] #165 — Gap: `{ expr }` inside `<style>` is HTML-escaped but RAWTEXT is never entity-decoded — via `/design-api` (follow-up from #123)
- [ ] #166 — Gap: compiled templates can't name Foundation/CumulusData types (`ObjectID`, `Calendar`, `Date`) — via `/design-api`; prose-swift works around it with `PostPageCard` and `Today` (follow-up from #123) — carried to M3 (2026-12-08)
- [x] #168 — Gap: `Root`/`Get` refuse an action returning `any AsyncResponseEncodable` that `Resources` accepts — via `/design-api`; prose-swift works around it with `PostsIndexResponse` (follow-up from #124) — closed by #208 in M2
- [x] #170 — Gap: template plugin output names collide for same-basename views (`authors/show.html` vs `categories/show.html`) — blocks #125 (found building #125)
- [x] #173 — Implement ADR 0012: `.xml`/`.rss`/`.txt` templates, `XMLTemplate`/`TextTemplate`, `RenderedXML`/`RenderedText` — blocks #126 (the implementation #118 never had)
- [x] #179 — Gap: `XMLBuffer` passes XML-forbidden control characters through, so one bad title makes the feed ill-formed (Builder substitutes U+FFFD) — found reviewing #126
- [x] #180 — Chore: pin the unresolvable-KeyPath trap with an exit test (follow-up from #134)
- [x] #186 — Chore: macro diagnostics for defaults naming a static member or a generated local, and a backticked `id` (follow-up from #136)
- [x] #187 — Chore: qualify the remaining "traps naming the model" doc comments as debug-only (follow-up from #180, found reviewing #185)
- [x] #190 — Chore: audit public type names against Foundation and Vapor (ADR 0023 Decision 4; follow-up from #139)
- [x] #191 — Gap: a nested `@Model`/`@Embedded` struct can't name its enclosing type's members bare, in property types or defaults (found planning #186, confirmed reviewing #188)
- [x] #194 — Bug: release build of a some-returning Resources route hangs swift-frontend on swift:6.2-noble (WMO; blocks #127)
- [ ] #195 — Gap: host authorisation — the port has no `config.hosts` equivalent; absolute URLs come from the request's `Host` (M5, needs-adr; carried out of #127)

## Filed — 2026-09-24 (`/expand-milestone M1 file`)

Every draft `NN` filed as issue `#1NN` (#101–#127), in the order above.
`## Blocked By` sections were appended with the real numbers (#123 also
lists #29). Epic #18's Tasks section now links each seed to its issues.
Re-running `file` must not re-create these.
