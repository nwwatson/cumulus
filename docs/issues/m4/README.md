# M4 expansion — ledger

Produced by `/expand-milestone 4` (draft mode) on 2026-12-15, after epic
#20 (M3) closed on 2026-12-15 (#314's demo, PR #387). Nothing is filed
yet. This file is not an issue draft. Files in this directory with a
YAML `title:` header are drafts; this file is the ledger that `file`
mode updates.

## How the seeds were reconciled with the code and with Prose

Epic #21's coarse checklist was compared against two surveys.

**What `Sources/` has:**
- There is no Turbo Stream type. `FormOutcome` has `.redirect` (303)
  and `.invalid` (422), and ADR 0027 says "M4's Turbo Stream replies
  will need another outcome, added then".
- There is no cache store and no WebSocket code.
- `FieldUpdate` has `set`, `addToSet` and `pull`, but no `$inc`. ADR
  0046 reserved `.increment(\.lovesCount, by: 1)`, and ADR 0061's
  `readonlyFields` names `lovesCount` as M4's pattern. ADR 0026
  decision 7 handed M4 the stale-counter hazard.
- `HTMLSanitizer` has one preset. ADR 0031 says comments need a second
  one, designed from Prose's `sanitize_markdown`.
- `NestedResources` has `create` and `destroy` only, and ADR 0057 says
  the other actions are added when a port pulls them. `Member` nests
  only under `Resources`. `Resource` (singular) is top-level only.

**What `prose-rails` does:** the comments, loves, comment notifications
and post versions code (models, controllers and views), the admin
comments controller, `autosave_controller.js`, `posts/_post.html.erb`,
`navigation_item/cacheable.rb`, and every `turbo_stream` answer and
`broadcast_*`.

**What `prose-swift` has:**
- The love count renders read-only (`components/love_count.html`).
- `#comments` and `#comment_form` are empty shells with a
  `TODO(M4)`.
- `Current.identity` is fenced to M4 (ADR 0041).
- The subscribe form redirects, with a TODO for the stream answer.
- It has no versions, no autosave, no cache and no reply mail.

| Seed on #21 | What the survey found | Draft |
|---|---|---|
| `TurboStream` builders and `Accept` negotiation | Nothing exists. Comments (5 actions), loves (2) and subscribe (2) answer `format.turbo_stream` with an HTML fallback. | 01 design; 06 |
| Threaded comments with moderation | One level of nesting. Local comments start **approved**; only fediverse replies start pending. 15-minute owner edit and soft delete. Markdown via commonmarker, then a smaller sanitizer list. **There is no public reply UI**: `parent_comment_id` is permitted but no view sends it. Routes need nested `update`. | 03, 05 design; 11; 13 |
| Loves | Unique per `(post, identity)`, `counter_cache`. The route is a singular nested resource (`resource :love`), which Cumulus can't declare. | 03; 04; 12 |
| Comment-reply notification mail | Mailer, job, a 30-day signed token. It only fires for fediverse replies today (no reply UI). **The unsubscribe link is a GET to a DELETE-only route, so it is broken in Prose.** | 14 (owner's call (a)/(b)) |
| Cache store `cache.fetch(key, expiresIn:)` | Prose caches in two places: the post-card fragment and `NavigationItem.for_location`. prose-swift has no `NavigationItem`. There is no HTTP caching. Compiled templates make fragment caching's value an open question, so the ADR measures first. | 02 design; 07; 08; 15 |
| Post versioning with restore | Snapshot after update with a 5-minute cooldown, a manual "Save version", restore, a Diffy diff, and a cap of 50. **`PrunePostVersionsJob` is never enqueued**: pruning is inline, and ADR 0040 / PRD §4.5 are wrong to say it is enqueued per post. Needs nested `index`/`show` and a member under a nested resource. | 03; 09 |
| Turbo Streams over WebSocket | **No M4 need.** Every `broadcast_*_to` in Prose is admin-only and M5: AI chat (`ai_response_job.rb`), AI images, exports, membership-tier sync. No public page subscribes, and comments and loves are not broadcast. | none: proposed for M5 |

The survey turned up things the epic didn't list:
- **Routing gaps.**
  - `NestedResources` lacks `update` (comment edits) and `index`/`show`
    (versions).
  - A singular resource can't nest (`resource :love`).
  - A `Member` can't sit under a nested resource
    (`post_versions/:id/restore`).
  - Draft 03, `kind:gap`, `needs-adr`.
- **The counter.** `$inc` on a query, closing ADR 0026 decision 7's
  hazard. Draft 04, `needs-adr` (an ADR 0046 amendment).
- **The comment sanitizer preset** (ADR 0031's deferral). Draft 05,
  `needs-adr`.
- **Markdown rendering** of comments. There is no renderer in either
  graph. `swiftlang/swift-markdown` exists and would be **a prose-swift
  dependency, not a Cumulus one**. Recorded in draft 11 for the owner.
- **The line diff** for versions uses the standard library's
  `CollectionDifference`. There is no Diffy equivalent, and none is
  needed. Draft 09.
- **`Current.identity`** (admin identity or subscriber identity), which
  ADR 0041 fenced to M4. App code, in draft 11.

**Owner's calls (decide before `file`):**
1. **Comment replies (draft 14).**
   - (a) **Recommended.** Add a public Reply link, which deliberately
     fixes a Prose gap (as #218 did for `publishedAt`), and port the
     reply mail.
   - (b) Move replies and the reply mail to M5 with ActivityPub, and
     delete draft 14.
2. **Autosave (draft 16).** The M2 and M3 ledgers both proposed M4. PRD
   §5's M4 line does not name it, and the acceptance line doesn't need
   it.
   - Keep it last in M4, or
   - delete the draft and move it to M5.
3. **WebSocket Turbo Streams.** Proposed to move from epic #21 to epic
   #22 (M5) beside AI chat, its first consumer. On a yes, `file` mode
   adds the line to #22 and strikes it on #21 with a link here.
4. **Fragment caching** may end in a "not built" verdict (draft 02
   question 4). If it does, drafts 08 and 15 close as not planned and
   the caching layer is the store alone (draft 07). If nothing in the
   port reads the store either, draft 07 closes too, and the ADR records
   that M4's "caching layer" was not pulled. The ADR makes this call
   from a measurement. It does not need the owner's call now.

Fenced out of M4 on purpose:
- **M5 (proposed, owner's call):**
  - the tags picker and the categories CRUD (the M2 ledger fenced both
    to M4, but PRD §5's M4 line doesn't name them);
  - admin post **preview** (fenced to M4 by the M2 ledger; same
    reasoning);
  - navigation items' admin CRUD and `patch :move` (ADR 0057 named it
    M4);
  - the full-screen `admin_editor` layout beyond what autosave needs.

  On a yes, `file` mode adds them to epic #22. If the owner wants any
  of them in M4, it gets a draft before filing.
- **M5:** ActivityPub (fediverse replies, which feed the moderation
  queue), comment webhooks (`comment.created`/`approved`), handles and
  their streams, the reading list, infinite-scroll changes, and
  importing Rails comments and loves (#122's importer).
- **Not built:** a `PrunePostVersionsJob`, because Prose prunes
  inline. Rate limiting or spam checks on comments, because Prose has
  none.

Standing risks pulled in because this is their milestone: PLAN.md's
"WebSocket Turbo streams" (PRD §6). The survey shows no M4 consumer, so
it is proposed for M5 (owner's call 3) rather than filed as a risk now.
The HTML sanitizer risk (#16, ADR 0031) is touched by draft 05, whose
corpus additions are the standing regression suite.

Already filed, so skipped as drafts (no duplicates): none of the open
issues is M4 work.
- **#346, #370, #388** were carried to M5 on 2026-12-15 and are not
  pulled. Nothing in M4 needs them: comment mail needs no SendGrid
  `custom_args`, and the demo seeds an admin first.
- **#254** (`parameterized`), **#255** (Lexxy), **#251** (mobile admin
  sidebar), **#230** (multipart `_method`), **#156** and **#141** are
  not M4.

## Drafts

| File | Title (short) | complexity | area | kind | needs-adr | depends on |
|---|---|---|---|---|---|---|
| 01 | Design: Turbo Stream responses | high | core, view | api-design | **yes** | — |
| 02 | Design: cache store and fragment caching (or the verdict against) | high | queue, view | api-design | **yes** | — |
| 03 | Routes: nested update/index/show, nested singular resource, member under nested | high | core | gap | **yes** | — |
| 04 | ODM: `.increment` counters | medium | odm | feature | **yes** | — |
| 05 | View: comment sanitizer preset | high | view | feature | **yes** | — |
| 06 | Core/View: Turbo Stream responses | high | core, view | feature | no (01) | 01 |
| 07 | Cache store | high | queue | feature | no (02) | 02 |
| 08 | View: fragment cache (conditional) | high | view, templates | feature | no (02) | 02, 07 |
| 09 | Port: post versions and restore | medium | port | feature | | 03 |
| 10 | Port: subscribe form stream answer | low | port | feature | | 06 |
| 11 | Port: comments | high | port | feature | | 03, 05, 06 |
| 12 | Port: loves | medium | port | feature | | 03, 04, 06, 11 |
| 13 | Port: admin comment moderation | medium | port | feature | | 11 |
| 14 | Port: replies, reply mail, unsubscribe (owner's call) | high | port | feature | | 11 |
| 15 | Port: post-card fragment cache (conditional) | medium | port | feature | | 08 |
| 16 | Port: autosave (owner's call) | high | port | feature | | 06, 09 |
| 17 | M4 demo | medium | port | chore | | 09–15 |

**Counts:**
- 10 high, 6 medium, 1 low.
- Five drafts carry `needs-adr` (01–05), so `/design-api` runs five
  times. 06–08 wait on 01 or 02.
- Two drafts are conditional on an ADR verdict (08, 15).
- Two are owner's calls (14, 16).

**Blocked by** (from `depends_on`; filed as `## Blocked By` sections):
- 01, 02, 03, 04, 05: nothing.
- 06: 01.
- 07: 02.
- 08: 02, 07.
- 09: 03.
- 10: 06.
- 11: 03, 05, 06.
- 12: 03, 04, 06, 11 (`Current.identity` lands with 11).
- 13: 11.
- 14: 11.
- 15: 08.
- 16: 06, 09.
- 17: 09, 10, 11, 12, 13, 14, 15. Add 16 if it is kept.

## Progress — suggested order of work

The three designs on the critical path come first: streams, routes and
the sanitizer. Versions (09) need only the routes and can then run in
parallel with the stream work. Caching goes last, because its ADR may
remove it.

- [ ] 01-design-turbo-streams — `/design-api`
- [ ] 03-routes-nested-singular-and-member-under-nested — `/design-api`, then build
- [ ] 05-view-comment-sanitizer-preset — `/design-api`, then build
- [ ] 04-odm-counter-increment — `/design-api` (ADR 0046 amendment), then build
- [ ] 06-core-turbo-stream-responses
- [ ] 09-port-post-versions-and-restore (after 03; independent of 06)
- [ ] 10-port-subscribe-form-turbo-stream
- [ ] 11-port-comments
- [ ] 12-port-loves
- [ ] 13-port-admin-comment-moderation
- [ ] 14-port-comment-replies-and-reply-mail (owner's call 1)
- [ ] 02-design-cache-store-and-fragment-caching — `/design-api`, with the measurement
- [ ] 07-cache-store (or closed as not planned by 02's ADR)
- [ ] 08-view-fragment-cache (or closed as not planned by 02's ADR)
- [ ] 15-port-fragment-caching (or closed with 08)
- [ ] 16-port-autosave (owner's call 2; deleted here if moved to M5)
- [ ] 17-m4-demo — run the milestone demo (`docs/demos/m4/`)
- [ ] Tick epic #21 and close it
- [ ] Expand M5 (`/expand-milestone 5`)

## Filing record

Not filed yet. Filing waits for the owner's review of these drafts and
the owner's calls above.
