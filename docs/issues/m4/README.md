# M4 expansion — ledger

Produced by `/expand-milestone 4` (draft mode) on 2026-12-15, after epic
#20 (M3) closed on 2026-12-15 (#314's demo, PR #387). The owner's
decisions were recorded the same day, and draft 14 was deleted (numbers
are not reused). Filed 2026-12-15 as #389–#404 (see the filing record). This file is not an issue draft. Files in this directory with a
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
| Comment-reply notification mail | Mailer, job, a 30-day signed token. It only fires for fediverse replies today (no reply UI). **The unsubscribe link is a GET to a DELETE-only route, so it is broken in Prose.** | none: moved to M5 (decision 1) |
| Cache store `cache.fetch(key, expiresIn:)` | Prose caches in two places: the post-card fragment and `NavigationItem.for_location`. prose-swift has no `NavigationItem`. There is no HTTP caching. Compiled templates make fragment caching's value an open question, so the ADR measures first. | 02 design; 07; 08; 15 |
| Post versioning with restore | Snapshot after update with a 5-minute cooldown, a manual "Save version", restore, a Diffy diff, and a cap of 50. **`PrunePostVersionsJob` is never enqueued**: pruning is inline. ADR 0040 and PRD §4.5 said it was enqueued per post; #397 corrected both. Needs nested `index`/`show` and a member under a nested resource. | 03; 09 |
| Turbo Streams over WebSocket | **No M4 need.** Every `broadcast_*_to` in Prose is admin-only and M5: AI chat (`ai_response_job.rb`), AI images, exports, membership-tier sync. No public page subscribes, and comments and loves are not broadcast. | none: moved to M5 (decision 3) |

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

**Owner's decisions (2026-12-15, before `file`):**
1. **Comment replies: option (b).** Replies from the public UI, the
   `notify_on_reply` checkbox, the reply-notification mail and its
   unsubscribe link move to M5 with ActivityPub, their only source in
   Prose. Building a local reply UI would be speculative. Draft 14 was
   deleted. Two facts carry to M5's expansion:
   - Prose's reply-mail unsubscribe link is broken (a GET link to a
     DELETE-only route, `routes.rb:53`, `en.yml:970`);
   - ADR 0041's signed tokens and ADR 0042's mailers already cover it.
   `file` mode adds a line to epic #22.
2. **Autosave (draft 16) stays in M4** as its last item. The demo
   (draft 17) gains an autosave step.
3. **WebSocket Turbo Streams move to epic #22 (M5)**, beside AI chat,
   their first consumer. `file` mode adds the line to #22 and strikes it
   on #21 with a link here.
4. **These move to epic #22 (M5):**
   - the tags picker and the categories admin;
   - admin post preview;
   - navigation items' admin and `patch :move`;
   - the full-screen `admin_editor` layout beyond what autosave needs.

   The M2 ledger had fenced them to M4, but PRD §5's M4 line doesn't
   name them.

**Left to an ADR, not the owner:** fragment caching may end in a "not
built" verdict (draft 02, question 4). If it does, drafts 08 and 15
close as not planned, and the caching layer is the store alone (draft
07). If nothing in the port reads the store either, draft 07 closes too,
and the ADR records that M4's "caching layer" was not pulled.

Fenced out of M4 on purpose:
- **M5 (owner's decisions 1, 3 and 4):** comment replies and the reply
  mail; WebSocket streams; the tags picker and categories admin; admin
  post preview; navigation items' admin and `patch :move`; the
  full-screen editor layout.
- **M5:** ActivityPub (fediverse replies, which feed the moderation
  queue), comment webhooks (`comment.created`/`approved`), handles and
  their streams, the reading list, infinite-scroll changes, and
  importing Rails comments and loves (#122's importer).
- **Not built:** a `PrunePostVersionsJob`, because Prose prunes
  inline. Rate limiting or spam checks on comments, because Prose has
  none.

Standing risks pulled in because this is their milestone: PLAN.md's
"WebSocket Turbo streams" (PRD §6). The survey shows no M4 consumer, so
it moved to M5 (decision 3) rather than being filed as a risk now.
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
| #389 (01) | Design: Turbo Stream responses | high | core, view | api-design | **yes** | — |
| #390 (02) | Design: cache store and fragment caching (or the verdict against) | high | queue, view | api-design | **yes** | — |
| #391 (03) | Routes: nested update/index/show, nested singular resource, member under nested | high | core | gap | **yes** | — |
| #392 (04) | ODM: `.increment` counters | medium | odm | feature | **yes** | — |
| #393 (05) | View: comment sanitizer preset | high | view | feature | **yes** | — |
| #394 (06) | Core/View: Turbo Stream responses | high | core, view | feature | no (01) | 01 |
| #395 (07) | Cache store | high | queue | feature | no (02) | 02 |
| #396 (08) | View: fragment cache (conditional) | high | view, templates | feature | no (02) | 02, 07 |
| #397 (09) | Port: post versions and restore | medium | port | feature | | 03 |
| #398 (10) | Port: subscribe form stream answer | low | port | feature | | 06 |
| #399 (11) | Port: comments | high | port | feature | | 03, 05, 06 |
| #400 (12) | Port: loves | medium | port | feature | | 03, 04, 06, 11 |
| #401 (13) | Port: admin comment moderation | medium | port | feature | | 11 |
| #402 (15) | Port: post-card fragment cache (conditional) | medium | port | feature | | 08 |
| #403 (16) | Port: autosave | high | port | feature | | 06, 09 |
| #404 (17) | M4 demo | medium | port | chore | | 09–13, 15, 16 |

**Counts:**
- 16 drafts: 9 high, 6 medium, 1 low.
- Five drafts carry `needs-adr` (01–05), so `/design-api` runs five
  times. 06–08 wait on 01 or 02.
- Two drafts are conditional on an ADR verdict (08, 15).

**Blocked by** (from `depends_on`; filed as `## Blocked By` sections):
- #389, #390, #391, #392, #393: nothing.
- #394: #389.
- #395: #390.
- #396: #390, #395.
- #397: #391.
- #398: #394.
- #399: #391, #393, #394.
- #400: #391, #392, #394, #399 (`Current.identity` lands with #399), #410.
- #401: #399.
- #402: #396.
- #403: #394, #397.
- #404: #397, #398, #399, #400, #401, #402, #403.

## Progress — suggested order of work

The three designs on the critical path come first: streams, routes and
the sanitizer. Versions (09) need only the routes and can then run in
parallel with the stream work. Caching goes last, because its ADR may
remove it.

- [x] #389 (01-design-turbo-streams) — `/design-api`
- [x] #391 (03-routes-nested-singular-and-member-under-nested) — `/design-api`, then build
- [x] #393 (05-view-comment-sanitizer-preset) — `/design-api`, then build
- [x] #409 — Review: extend the html5lib sanitizer oracle to the comment preset (follow-up from #393)
- [x] #392 (04-odm-counter-increment) — `/design-api` (ADR 0046 amendment), then build
- [x] #394 (06-core-turbo-stream-responses)
- [x] #397 (09-port-post-versions-and-restore) (after 03; independent of 06)
- [x] #398 (10-port-subscribe-form-turbo-stream)
- [x] Browser check: the vendored Turbo 8.0.23 applies a stream answer to a form submit (follow-up from #394; run with the first stream port, #398). Passed 2026-12-15 in prose-swift: on the home page and a post page, the subscribe form inside `<turbo-frame id="subscription_form">` was replaced in place by the error stream, then by the success stream, with no page load
- [x] #399 (11-port-comments) — prose-swift PR #32
- [x] #410 — Gap: `Model.delete(on:)` doesn't report whether it removed a document (found designing #392; blocks #400)
- [x] #400 (12-port-loves) — prose-swift PR #34
- [x] #401 (13-port-admin-comment-moderation) — prose-swift PR #35 (sidebar link without the pending count, by decision: Prose has no link and Pending stays empty until M5)
- [x] #422 — Port: delete a post's comments and loves with it (follow-up from #400/#401) — prose-swift PR #36
- [x] #390 (02-design-cache-store-and-fragment-caching) — `/design-api`, with the measurement (ADR 0068: a cache hit costs ~6× the render it skips, so neither the store nor fragment caching is built; M4's "caching layer" was not pulled)
- [x] #395 (07-cache-store) (closed as not planned 2026-12-15 by ADR 0068: nothing in M4 reads a store)
- [x] #396 (08-view-fragment-cache) (closed as not planned 2026-12-15 by ADR 0068: a hit costs more than the render it skips)
- [x] #402 (15-port-fragment-caching) (closed as not planned 2026-12-15 with #396, ADR 0068: `PostCard` renders uncached)
- [x] #403 (16-port-autosave)
- [x] #404 (17-m4-demo) — run the milestone demo (`docs/demos/m4/`). Passed 2026-12-16 from the built image under `docker compose`: every criterion passed, fragment caching was not run (not built, ADR 0068), and no fault was found, so no `kind:gap` was filed
- [x] Tick epic #21 and close it (closed 2026-12-15 with the M4 milestone)
- [x] Expand M5 (`/expand-milestone 5`): drafted 2026-12-15 in `docs/issues/m5/` (not filed yet)

## Filing record

Filed 2026-12-15. The orchestrator session (`local_8a2a08cc…`) filed
them from the drafts at `3dd4cd1` on the owner's direct approval ("Make
the GitHub edits from here"). Each body is the draft's body unchanged,
with the frontmatter labels applied and a `## Blocked By` section
appended from `depends_on`.

| Draft | Issue |
|---|---|
| 01 | #389 |
| 02 | #390 |
| 03 | #391 |
| 04 | #392 |
| 05 | #393 |
| 06 | #394 |
| 07 | #395 |
| 08 | #396 |
| 09 | #397 |
| 10 | #398 |
| 11 | #399 |
| 12 | #400 |
| 13 | #401 |
| 15 | #402 |
| 16 | #403 |
| 17 | #404 |

Draft 14 (comment replies and reply mail) was deleted before filing
(decision 1), so it has no issue.

The two epics were edited:
- **Epic #21's Tasks section** links all 16 issues. "Comment-reply
  notification mail" and "Turbo Streams over WebSocket" are struck
  through as moved to M5 (#22).
- **Epic #22** gained six lines:
  1. WebSocket Turbo Streams;
  2. comment replies and the reply mail, with the broken-unsubscribe
     note;
  3. the tags picker and the categories admin;
  4. post preview;
  5. navigation items' CRUD and `patch :move`;
  6. the full-screen editor layout.

Re-running `file` must not re-create these.
