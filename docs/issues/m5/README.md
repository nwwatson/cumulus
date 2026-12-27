# M5 expansion — ledger

Produced by `/expand-milestone 5` (draft mode) on 2026-12-15. Epic #21 (M4)
closed on 2026-12-16 after #404's demo. Filed 2026-12-15 as #428–#483 (see
the filing record). Files in this
directory with a YAML `title:` header are drafts; this file is the ledger
that `file` mode updates.

M5's acceptance line is "Rails Prose can be turned off". That makes it
unlike M0–M4: its scope is everything Prose does that prose-swift does
not, plus a first production deploy. The survey below counts about 12k
lines of Ruby and JS in `prose-rails/app` and `config/initializers` (plus
views), so the expansion is large (56 drafts). Owner decision 1
(2026-12-15) kept all of it.

**Settled 2026-12-15 (owner): Prose never ran in production, and there is
no real data.** The sanitizer audit (`docs/security/html-sanitizer-audit.md:14`)
and the placeholder `deploy.yml` agree. Consequences, applied to the
drafts:
- **Nothing is imported.** Draft 49 retires the #122 importer, which is
  broken against Prose's current schema in any case: `prose_export.rb:126–127`
  reads page columns that migration `20260918120000` removed.
- **The old "sanitizer against a real export" draft 50 is deleted**
  (numbers are not reused). It is not applicable, as #236 was.
- **No continuity with Rails** for passkeys (RP ID), API-token digests,
  the ActivityPub key pair, page-view IP salts, encrypted secrets or
  Stripe subscriptions. Everything is configured fresh.
- **The switch-off becomes prose-swift's first production deploy** (53).
  The parity check becomes a feature inventory (52), because there is no
  live Rails site to crawl.
- **Owner decision 2 now leans firmly to "fix".** No user depends on
  Prose's defective behaviour.

## How the seeds were reconciled with the code and with Prose

Epic #22's checklist was compared against three surveys on 2026-12-15.
- prose-rails at `c176ff7`.
- prose-swift at `origin/master` (`47ead56`, M4's last merge; `deb6eb8` after the post-delete cleanup). The local
  checkout sits on an M3 branch, so read the port with
  `git -C ../prose-swift show origin/master:<path>`.
- This repo's `Sources/` and `docs/adr/`.

**What `Sources/` has for M5:**
- **Webhooks:** `PostRoute` inside `Group(formToken: .skip)` already
  serves webhook routes (ADR 0044/0048), and bodies are collected, so
  `req.body` is the raw payload. There is no helper to verify an external
  HMAC/timestamp signature (Stripe) or an ECDSA signature (SendGrid).
- **JSON:** JSON exists only as `FormOutcome`'s `json:` branches. There
  is no JSON render, `req.form` refuses non-URL-encoded bodies (415), and
  there is no bearer-token filter or rate limiting. `BeforeFilter` and
  `RequestLocal` are the hooks.
- **Uploads:** there is no multipart decoding (ADR 0027 deferred it to
  M5; #230 is `_method` in multipart), no storage service, no attachment
  type and no image processing. The body cap is 1 MiB
  (`Cumulus+Routes.swift:109`).
- **Turbo Streams:** `TurboStream` (ADR 0063) is `Sendable`, but its
  render is `package` and needs a request-built `RenderContext`. There is
  no WebSocket code (ADR 0063 §8).
- **Queue:** `Recurring` has `everyMinute`, `daily`, `weekly` and
  `monthly`; `.daily` landed with #435 (ADR 0040 :299 reserved it for
  "M5's Stripe sync"). Delayed enqueue is `package` only. ActivityPub's
  2-minute coalescing delay is its only consumer (ADR 0040 :39), so it
  becomes public (55).
- **Signing:** `SignedMessage` and `Secrets` (HKDF per purpose) exist.
  There are no encrypted fields. Prose encrypts with Active Record
  encryption:
  - the Stripe keys (secret, publishable, webhook);
  - the AI keys and the SendGrid key in `site_settings`;
  - the ActivityPub private key;
  - each outgoing webhook's `signing_secret` (`webhook.rb:13`).
- **Sanitizer:** `HTMLSanitizer` has the `post` and `comment` presets.
  - Already kept: `figure` and `figcaption`
    (`SanitizerAllowlist.swift:30-35`), and an `iframe` whose `src`
    matches a configured `Embed`. prose-swift's `post` preset admits
    `.youTube`.
  - Stripped: `<action-text-attachment>` (and its `content` attribute,
    which is HTML inside an attribute), every `data-*`, and
    `img srcset`/`sizes`.
  - Lexxy needs the stripped ones (07, 16).
  - ADR 0031 :369 asks for a re-audit before API tokens, MCP, AI writers
    or attachments write HTML.
- **HTTP client:** only `CumulusMail` uses Vapor's `Client`, and never as
  a stream.
- **Dependencies:** Vapor, MongoKitten, swift-argument-parser and
  swift-syntax.
  - Vapor's graph already resolves MultipartKit, websocket-kit,
    swift-crypto 4.5.2 (P-256 ECDSA, AES-GCM) and AsyncHTTPClient.
  - Using `_CryptoExtras` (RSA, for ActivityPub) or AHC directly means
    the consuming manifest names the package. That is a prose-swift
    `Package.swift` line, not a Cumulus change.
- **Host authorisation is not built.** #195 closed on ADR 0042 d4 and ADR
  0050: absolute URLs come from `baseURL`, so a spoofed `Host` can't
  poison them. Requests with any `Host` are still served. Draft 51 puts
  the refusal at the proxy.
- **Aggregation:** only `count(groupedBy:)` (ADR 0013 §9). Per-day and
  per-month buckets and distinct counts are a second shape (54).
- **Redirects:** `FormOutcome.redirect` takes an internal `RoutePath`
  only, so Stripe Checkout's off-site 303 needs a new outcome (56).

**What prose-swift has (origin/master):**
- Public: posts, authors, categories, tags, pages, feeds, sitemap, robots,
  subscriptions, subscriber sessions, unsubscribes, email preferences,
  comments and loves.
- Admin: dashboard (welcome plus recent posts), posts with versions and
  autosave, comments, newsletters, mailing lists, segments, subscribers,
  labels, setup and sessions.
- Jobs: publish scheduled posts, newsletters (send and scheduled), post
  notifications and digests.
- The importer (#122) carried six models only: identities, categories,
  tags, site setting, pages and posts, with original blobs copied to
  `public/uploads/`. #476 deleted it.
- Post bodies are a `<textarea>` of sanitized HTML. Images are
  `/uploads/…` paths with no upload path and no variants.
- `compose.yaml` is the deploy, with no TLS proxy or backups.
- The `TODO(M5)` markers in the port all map to drafts below.

**What prose-rails still does that the port does not**, with the drafts
that cover each area:

| Area | Prose (key facts) | Drafts |
|---|---|---|
| Attachments | `featured_image`, `avatar`, `default_og_image`, `email_header_logo`, export `file`, rich-text blobs. WebP variants at 400/768/1536 plus OG 1200 (`image_optimization_helper.rb`), via libvips. Storage is Disk, or S3 when `AWS_*` is set (`storage.yml`). | 01, 09, 10, 11, 22, 23 |
| Rich text | Lexxy on Post, Page and Newsletter bodies. Paste embeds for X and YouTube through oEmbed models (`x_posts`, `youtube_videos`). The sanitizer allows `action-text-attachment`, `figure` and `iframe`. | 07, 16, 25, #255 |
| Admin leftovers | categories CRUD and the tag picker (276-LOC `tag_select_controller.js`), pages admin, navigation items (header/footer/social, `move`, `reorder`), settings (50+ columns: appearance, typography, dark theme, secrets), newsletter settings and email branding, profile, the editor layouts (`admin_editor`, drawer, preview), mobile sidebar | 17–24, #251 |
| Visibility | `posts.visibility` (public, members_only, paid_only), paywall, staff bypass | 26 |
| Analytics | `TrackPostViewJob` on every show writes `post_views` (ip hash, referrer source, UTM). Growth, traffic, dashboard and post-dashboard queries are computed live. A hand-rolled SVG chart in JS. | 27–29 |
| Stripe | tiers (synced to Stripe Product/Price by a job that broadcasts), checkout, portal, webhook into `StripeWebhookJob` (4 events), daily `SyncStripeSubscriptionJob`, comps, revenue dashboard | 30–34 |
| API | `prose_` tokens (SHA-256 digest plus prefix, shown once, soft revoke), `api/v1` posts (with publish, schedule, unpublish), categories, tags, site and assets. Rate limit 60/min, pagination headers. | 35, 36 |
| MCP | `mcp` gem, stateless streamable HTTP, 14 tools, the same bearer tokens | 37 |
| Passkeys | `webauthn` gem, discoverable-credential sign-in, the `passkeys` table, `passkey_controller.js` | 38 |
| AI | ruby_llm with Claude, Gemini and OpenAI keys. Chat per post with 7 conversation types, streamed by `AiResponseJob` broadcasting chunks on `chat_<id>`. Featured images (Imagen or gpt-image) by `GenerateFeaturedImageJob` broadcasting on `post_<id>_ai_image`. | 06, 39, 40 |
| SendGrid events | the event webhook (ECDSA when configured) fills `newsletter_deliveries` opened/clicked/bounced, which newsletter analytics and segments read | #370, 41 |
| Outgoing webhooks | 9 events, HMAC-signed `X-Prose-Signature`, SSRF guard (`UrlGuard`), auto-disable after 5 failures | 42 |
| Exports | Markdown ZIP (rubyzip) and JSON; `ExportJob` broadcasts on `exports` | 43 |
| Reader identity | handles (`handles_controller`, an availability check) | 44 |
| Reading list | `reading_list_items` (500 cap), with localStorage for anonymous readers and an import on sign-in | 45 |
| ActivityPub | webfinger, actor, inbox (HTTP signatures, RSA-2048 site key), outbox, `FederatePostJob` and `DeliverActivityJob`, fediverse likes, fediverse replies becoming pending comments | 46, 47 |
| Comment replies | `notify_on_reply` and `CommentMailer.reply_notification` (M4 decision 1). Prose's unsubscribe link is broken: a GET link to a DELETE-only route (`routes.rb:53`, `en.yml:970`). | 48 |
| Cutover | no data to import (49 retires the importer); deploy (Kamal: TLS proxy, secrets, storage, backups), a parity inventory, the first production deploy | 49, 51–53, #388 |

**Broadcasts.** Prose has exactly four, all admin-only:
- `membership_tiers` (31);
- `chat_<id>` (39);
- `post_<id>_ai_image` (40);
- `exports` (43).

These are what draft 03 designs WebSocket Turbo Streams against.

**Prose defects found by the survey.** They are listed for owner decision
2 and are not filed as bugs here:
- Paywalled post bodies leak through the RSS `content:encoded`, the REST
  API, MCP `get_post` and exports. Only ActivityPub checks visibility.
- Writers (non-admin users) can reach settings, including the Stripe and
  AI keys, plus categories, membership tiers, revenue and every API
  token's post writes. The API and MCP have no role or ownership checks.
- With stripe 19.x, `current_period_start` and `current_period_end` are
  no longer on Subscription, and `invoice.subscription` moved. Both
  `stripe_syncable.rb:52` and `stripe_webhook_job.rb:41` likely raise.
  Verify against Stripe before porting.
- Monthly recurring revenue counts comped memberships, and revenue by
  month does not normalise yearly tiers (`revenue_query.rb:8,33`).
- AI "Clear conversation" keeps using the old chat (`find_or_create_by!`
  with no ordering). Streamed chunks are appended as raw HTML.
- `post.updated` webhooks fire on every autosave of a published post.
  `comment.created` fires for unapproved fediverse comments.
- Reply notifications skip moderation, and their unsubscribe link 404s.
- `.kamal/secrets` lacks the four `AWS_*` secrets that `deploy.yml`
  lists.
- `OembedFetcher` resets the certificate-store flags.

**Not ported, by default (owner decision 3):**
- the PWA manifest and service worker (no route or link references
  them);
- ruby_llm's `tool_calls` and `models` tables;
- `Message` attachments (unused);
- `campaign_detail` (unused).

## Owner's decisions (recorded 2026-12-15)

The ledger asked these before `file`. The owner answered on 2026-12-15:
"Keep all features; fix the defects; use disk storage and env keys".

1. **Keep every feature.** No draft is dropped. ActivityPub (46, 47),
   comment replies and the reply mail (48), reader handles (44), the
   reading list (45), exports (43), outgoing webhooks (42), AI (39, 40,
   06), MCP (37) and the REST API (36) are all in M5.
   - 48 ports a feature that never fires in Prose: fediverse parents have
     no subscriber, and no view sets `parent_comment_id`. So the M4
     ledger's "only fires for fediverse replies" is wrong. The port makes
     it work.
   - **English only** (owner, 2026-12-15). Prose's `es` translation and
     the `locale` setting are not ported, which matches PRD §8 Q3 and
     CLAUDE.md's "no i18n".
2. **Fix Prose's defects.** No user depends on the old behaviour. Each
   draft cites this decision:
   - Security:
     - the paywall in RSS and search snippets (26);
     - admin-only categories, tiers, comps and API-token management (17,
       31, 34, 35);
     - SendGrid verification failing closed (14, 41);
     - reply-mail moderation (48);
     - raster-only uploads, so an uploaded SVG is not stored XSS (20–23).
   - Billing: Stripe on the current API (30); comps excluded from monthly
     and yearly recurring revenue (34); a synced tier's price can no
     longer be edited (31).
   - Behaviour: pages go live when published (18); AI "Clear
     conversation" and escaped stream chunks (39); no `post.updated` on
     autosave (42); availability rejects malformed handles (44).
   - The API and MCP share the admin's post rule (36, 37). Writers can
     edit any post in Prose's admin (`admin/posts_controller.rb:63-64`),
     so whatever the admin enforces applies to all three.
   - **Writers edit only their own posts** (owner, 2026-12-15). Admins
     edit every post. One query scope, `Post.editable(by:)` (new draft 57),
     covers the admin, every page nested under a post, the API and MCP.
3. **Default drops stand:** the PWA files, ruby_llm's `tool_calls` and
   `models` tables, `Message` attachments, and `campaign_detail`. These
   are dead code, not features. Decision 1 does not revive them.
4. **Storage is Disk** on a volume that draft 51 backs up. S3 and object
   storage are not built (01, 10, 51).
5. **Stripe and AI keys come from environment variables**, not the
   settings page. This deliberately diverges from Prose, which stores
   them encrypted in `site_settings`. The keys are optional: without
   them, the app boots with payments or AI off.
   - Draft 20 no longer edits keys and no longer depends on 15.
   - SendGrid was already in the environment (21).
   - **05 and 15 stay**, because each outgoing webhook's signing secret
     (42) and the generated ActivityPub private key (46) are stored per
     record. 42 is 15's first consumer.

**Left to an ADR, not the owner:**
- the image-processing route: vips CLI shelled out in the container, or
  a C shim (01, risk 11);
- the broadcast transport and broker (03):
  - **Transport.** The vendored Turbo 8.0.23's `<turbo-stream-source>`
    opens an EventSource (SSE) unless `src` is `ws:`/`wss:`, and it never
    reconnects a WebSocket. All four Prose streams are one-way, so SSE
    may win and the title may change.
  - **Broker.** Jobs run inside `serve` and a second server is fenced
    out, so an in-process broker is a real option. Change streams need a
    replica set; MongoKitten has no tailable find;
- whether streaming HTTP is a framework seam or app code (06).

Fenced out of M5 on purpose:
- SQL anything;
- a second server or a dedicated worker container (ADR 0040);
- i18n: the port is English only (decision 1);
- rate limiting beyond Prose's three call sites (API and MCP at 60/min, the AP inbox at 300/min). Draft 12 builds the Mongo-backed limiter they share;
- Ruby-side bug fixes in prose-rails itself.

Already filed, so skipped as drafts (no duplicates). Each has a box below:
- **#370:** Mail custom metadata, pulled by 41.
- **#230:** `_method` in multipart, done with 09.
- **#255:** Lexxy, after 10, 16 and 25.
- **#251:** the mobile admin sidebar, with 24.
- **#388:** a fresh database answers 500. Every first deploy starts
  empty, so it blocks 51.
- **#254:** `parameterize` transliteration. No import pulls it any more;
  triage it into or out of M5.
- **#346:** the MongoKitten upstream report.

**#156** (asset namespace) and **#141** (fill diagnostics) are not M5 and
stay unmilestoned.

Standing risks pulled in because this is their milestone (PLAN.md, PRD §6):
- image processing (11);
- WebSocket Turbo Streams (03 and 13; ADR 0063 §8);
- the sanitizer against real Prose content: not applicable, because
  there is none (settled 2026-12-15). Draft 16's corpus lines are the
  regression suite. PLAN.md's sentence is updated by 49;
- MongoKitten's bus factor (#346).

### Design decisions (recorded 2026-12-15, ADRs 0069–0077)

`/design-api` ran for the nine `needs-adr` issues; the owner accepted every
recommendation:

- Encrypted fields use a separate `ENCRYPTION_KEY`, not one derived from
  `SECRET_KEY_BASE` (ADR 0073).
- Date-bucketed charts fill empty days with zero; Prose's gaps are a defect
  (ADR 0076).
- The SendGrid webhook does not deduplicate on `sg_event_id`; the replay
  exposure is accepted (ADR 0072).
- The `uploads` volume moves to `/app/storage`; uploads cap at 10 MiB and
  images at 40 megapixels (ADR 0069).
- The admin avatar is the WebP variant; the digest mails WebP originals as
  PNG (ADR 0069).
- Post bodies keep tables and `class`; the body container gets
  `contain: paint` (ADR 0075).
- Broadcasts go over server-sent events, not WebSocket (ADR 0071), and
  streaming HTTP is app code (ADR 0074).

## Phasing

Six tracks, each closing on something demonstrable. Tracks B–E run in
parallel once the track-A designs they depend on land.

| Track | Drafts | Closes with |
|---|---|---|
| A — Framework | 01–16, 54, 55, 56 | uploads and variants, JSON plus bearer auth plus rate limiting, broadcasts, webhook verification, encrypted fields, daily and delayed jobs, sanitizer v2, date-bucket counts, off-site redirects |
| B — Admin parity | 17–26, 57, #251, #255 | the Swift admin covers every content screen Prose's admin has |
| C — Analytics | 27–29 | the dashboard shows real traffic and growth |
| D — Money | 30–34 | a test-mode Stripe checkout grants a membership that unlocks a paid post |
| E — Integrations | 35–48 | API, MCP, passkeys, AI, webhooks, exports, reading list and ActivityPub (all kept, decision 1) |
| F — Production | 49, 51–53, #388 | importer retired, prose-swift deployed, parity inventory clean, Rails retired |

**Critical path:**
- 01 → 09 → 10 → 23 → 37 / 40;
- 07 → 16 → #255 (rich text);
- 03 → 13 → 31 → 32 → 33 (money), with 56 for checkout;
- 02 → 12 → 36 → 37;
- everything kept → 51 → 52 → 53.

## Drafts

Generated from the drafts' YAML headers. Draft 50 was deleted (numbers
are not reused).

| Draft | Title | complexity | area | kind | needs-adr | depends on |
|---|---|---|---|---|---|---|
| #428 (01) | Design: attachments, storage and image variants | high | core, view, odm | api-design | **yes** | — |
| #429 (02) | Design: JSON responses, JSON bodies and bearer-token auth | high | core | api-design | **yes** | — |
| #430 (03) | Design: Turbo Streams over WebSocket (broadcasts) | high | core, view | api-design | **yes** | — |
| #431 (04) | Design: inbound webhook signature verification | high | core | api-design | **yes** | — |
| #432 (05) | Design: encrypted fields | high | odm | api-design | **yes** | — |
| #433 (06) | Design: streaming outbound HTTP (SSE) | high | core | api-design | **yes** | — |
| #434 (07) | Design: sanitizer for attachments and embeds | high | view | api-design | **yes** | — |
| #435 (08) | Queue: `.daily` recurring cadence | low | queue | feature |  | — |
| #436 (09) | Core: multipart form decoding and file fields (per the ADR from draft 01; closes #230) | high | core | feature |  | 01 |
| #437 (10) | Core/ODM: attachments and the storage service (per the ADR from draft 01) | high | core, odm | feature |  | 01, 09 |
| #438 (11) | Risk: image variants with libvips in the container (Linux, timing, memory, WebP, failure modes) | high | view | risk |  | 01, 10 |
| #439 (12) | Core: JSON responses, JSON bodies, bearer-token auth and rate limiting (per the ADR from draft 02) | high | core | feature |  | 02 |
| #440 (13) | Core/View: Turbo Stream broadcasts over server-sent events (per the ADR from draft 03) | high | core, view | feature |  | 03 |
| #441 (14) | Core: inbound webhook signature verification — Stripe HMAC and SendGrid ECDSA (per the ADR from draft 04) | high | core | feature |  | 04 |
| #442 (15) | ODM: encrypted fields for stored secrets (per the ADR from draft 05) | high | odm | feature |  | 05 |
| #443 (16) | View: sanitizer preset for attachments and embeds, plus the M5 writer re-audit (per the ADR from draft 07) | high | view | feature |  | 07 |
| #444 (17) | Port: categories admin and the post form's tag picker | medium | port | feature |  | — |
| #445 (18) | Port: pages admin — list, write, autosave, publish and delete static pages | medium | port | feature |  | — |
| #446 (19) | Port: navigation items — header, footer and social links, with their admin (move and reorder) | medium | port | feature |  | — |
| #447 (20) | Port: site settings admin — name, appearance, typography, crawlers, OG image, currency and AI models | high | port | feature |  | 10 |
| #448 (21) | Port: newsletter settings — email branding, header logo, preheader, footer and social links | medium | port | feature |  | 10 |
| #449 (22) | Port: admin profile — name, handle, Markdown bio, links and an avatar with square variants | medium | port | feature |  | 10, 11 |
| #450 (23) | Port: featured image upload and its responsive WebP variants (post page, OG, related posts, digest) | high | port | feature |  | 10, 11 |
| #451 (24) | Port: the full-screen editor layout — top bar, settings drawer (pin, tabs), post preview — and the mobile admin sidebar (#251) | medium | port | feature |  | — |
| #452 (25) | Port: X and YouTube paste embeds — oEmbed lookup, stored embeds, and inserting them into a post body | medium | port | feature |  | — |
| #453 (26) | Port: post visibility and the paywall — choose it in the admin, gate the page for members and staff, and stop the RSS and search leaks | high | port | feature |  | — |
| #454 (27) | Port: page-view tracking — record each post view with a hashed IP, referrer source and UTM tags | medium | port | feature |  | — |
| #455 (28) | Port: traffic and growth dashboards — views by day, sources, referrers, UTM, subscriber growth by month | medium | port | feature |  | 27, 54 |
| #456 (29) | Port: admin dashboard (stat cards, sparklines, top posts) and the per-post dashboard | medium | port | feature |  | 27, 28, 54 |
| #457 (30) | Design: Stripe integration — raw HTTP through Vapor's Client or a Swift Stripe library, with a pinned API version | high | port | api-design |  | 14 |
| #458 (31) | Port: membership tiers admin, the Stripe product/price sync job, and its `membership_tiers` broadcast | high | port | feature |  | 30, 13, 20 |
| #459 (32) | Port: public memberships — pricing page, Stripe Checkout, success page and the billing portal | high | port | feature |  | 31, 26, 56 |
| #460 (33) | Port: the Stripe webhook, `StripeWebhookJob`'s four events, and the daily `SyncStripeSubscriptionJob` | high | port | feature |  | 14, 08, 32 |
| #461 (34) | Port: memberships admin (list, show, cancel), complimentary memberships, and the revenue dashboard | medium | port | feature |  | 31, 28 |
| #462 (35) | Port: API tokens — the `ApiToken` model and its admin page, with the raw token shown once and never stored or put in a cookie | high | port | feature |  | — |
| #463 (36) | Port: REST API v1 — posts (with publish, schedule, unpublish), categories, tags, site and assets, with bearer tokens, pagination headers, a 60/min rate limit and JSON errors | high | port | feature |  | 12, 35, 10, 57 |
| #464 (37) | Port: the MCP endpoint — stateless Streamable HTTP at /mcp with Prose's 14 tools, on the API's bearer tokens | high | port | feature |  | 35, 36, 23, 57 |
| #465 (38) | Port: passkeys — register and remove in the admin, and discoverable-credential sign-in on the admin sign-in page | high | port | feature |  | 12 |
| #466 (39) | Port: AI chat per post — Anthropic Messages API streamed over the `chat_<id>` broadcast | high | port | feature |  | 06, 13, 20 |
| #467 (40) | Port: AI featured images — suggest a prompt, generate with Gemini or gpt-image, broadcast on `post_<id>_ai_image` | high | port | feature |  | 39, 23 |
| #468 (41) | Port: SendGrid event webhook (ECDSA-verified) and newsletter open/click/bounce analytics | high | port | feature |  | 14, #370 |
| #469 (42) | Port: outgoing webhooks — 9 events, HMAC-signed deliveries, SSRF guard with IP pinning, auto-disable | high | port | feature |  | 15 |
| #470 (43) | Port: exports — Markdown ZIP and JSON backups built by ExportJob, broadcast on `exports`, streamed to admins | high | port | feature |  | 10, 13 |
| #471 (44) | Port: reader handles — handle rules, PATCH /handle and the availability check | low | port | feature |  | 12 |
| #472 (45) | Port: reading list — bookmarks in localStorage or the account, JSON endpoints and the import on sign-in | medium | port | feature |  | 12 |
| #473 (46) | Port: ActivityPub actor, webfinger, collections and the HTTP-signed inbox (follows, likes, replies) | high | port | feature |  | 12, 15, 20, 42 |
| #474 (47) | Port: ActivityPub post federation — Create/Update/Delete fan-out with a 2-minute coalesced Update | high | port | feature |  | 46, 55 |
| #475 (48) | Port: comment replies, `notify_on_reply` and the reply mail, with a working, moderated unsubscribe | medium | port | feature |  | — |
| #476 (49) | Port: retire the Prose importer and the Rails export script — there is no production data to move | medium | port | chore |  | — |
| #477 (51) | Port: production deploy for prose-swift — TLS proxy, host allow-list, secrets, storage, Mongo backups and a restore drill | high | port | feature |  | 10, 03, #388 |
| #478 (52) | Port: a parity inventory — every Prose route, job, mailer and screen mapped to prose-swift or a recorded drop | medium | port | chore |  | 51 |
| #479 (53) | M5 demo: prose-swift's first production deploy, with every kept integration live — Rails Prose retired | high | port | chore |  | 51, 52 |
| #480 (54) | ODM: count per UTC day or month, and distinct counts per group — the second aggregation shape ADR 0013 §9 deferred | medium | odm | feature | **yes** | — |
| #481 (55) | Queue: public delayed enqueue — `enqueue(_:at:)` for ActivityPub's coalesced Update | medium | queue | gap |  | — |
| #482 (56) | Core: an off-site 303 from a form action — `FormOutcome.redirect(toExternal:)` for Stripe Checkout | medium | core | gap | **yes** | — |
| #483 (57) | Port: writers edit only their own posts — one post rule for the admin, the REST API and MCP | medium | port | feature |  | — |

**Counts:**
- 56 drafts: 35 high, 18 medium, 3 low.
- Nine carry `needs-adr` (01–07, 54, 56), so `/design-api` runs nine
  times. Draft 30 is a port-level design recorded in prose-swift.
- Decision 1 kept every draft (2026-12-15).

## Corrections found while drafting

Already folded into the facts above and into the drafts:
- **prose-swift drift.** prose-swift still has `Page.navigation` and the
  exporter's page navigation fields, which Prose dropped. 19 removes them,
  and 49 removes the exporter.
- **Stripe 19.x.** `stripe_webhook_job.rb:41` doesn't raise. It gets
  `nil` and marks a comped membership `past_due`. `stripe_syncable.rb:52`
  raises only on subscriptions fetched from Stripe.
- **Paywall leaks.** The API and MCP were not leaks: their tokens belong
  to staff, who bypass the paywall. The real extra leak is search
  snippets (26). Exports are admin-only backups, kept whole (43).
- **Revenue.** `revenue_by_month` is never rendered, so 34 doesn't port it.
- **Packages, checked with `gh` on 2026-12-15:**
  - **stripe-kit:** maintained, but it pins `Stripe-Version 2022-11-15`.
    30 chose raw HTTP pinned to `2026-11-18.endive` (ADR 0083).
  - **The official MCP swift-sdk:** 1.0.0-rc.2, with a stateless HTTP
    transport. 37 starts with a spike.
  - **swift-webauthn:** beta. 1.0.0-beta.3+ needs Swift tools 6.3, and
    beta.4 lacks `excludeCredentials`. 38 chooses between pinning beta.2
    and moving the image to 6.3.
  - **ZIP:** no ZIP library in either graph. ZIPFoundation exists, but
    43 recommends a small stored-only writer.
- **AI.** Only the `chat` conversation type is reachable in Prose's UI,
  with four quick actions. `ai_max_tokens` is never sent; 39 sends it.
- **Secrets.** The raw webhook secret is flashed in Prose. A signed
  cookie hides nothing (ADR 0029), so 35 and 42 reveal secrets in a
  single response instead.
- **Routing.** `Member` is POST-only and there is no collection PATCH:
  19 maps `move`/`reorder` accordingly. 45's
  `/reading-list/items/:post_id` under a singular resource may be a
  routing gap; file it if the port hits it.
- **Split candidates.** 46 (public documents vs signed inbox), if it
  outgrows one PR.

## Progress — suggested order of work

- [x] Owner decisions 1–5 recorded in this ledger (2026-12-15; nothing dropped)
- [x] The `es` locale: out; English only (2026-12-15)
**Wave 1: no dependencies; start together.** These are the designs, the two small gaps and the ports that need no new framework.
- [x] #428 (01-design-attachments-storage-and-variants) — `/design-api` → ADR 0069 accepted
- [x] #429 (02-design-json-and-bearer-auth) — `/design-api` (includes the shared rate limiter) → ADR 0070 accepted
- [x] #430 (03-design-turbo-streams-over-websocket) — `/design-api` (SSE or WebSocket; broker) → ADR 0071 accepted
- [x] #431 (04-design-webhook-signature-verification) — `/design-api` → ADR 0072 accepted
- [x] #432 (05-design-encrypted-fields) — `/design-api` (per-record secrets for 42 and 46; not settings keys, decision 5) → ADR 0073 accepted
- [x] #433 (06-design-streaming-http) — `/design-api` (may end "app code, not framework") → ADR 0074 accepted
- [x] #434 (07-design-sanitizer-attachments-and-embeds) — `/design-api` → ADR 0075 accepted
- [x] #480 (54-odm-date-bucketed-and-distinct-counts) — ADR 0076 accepted; built
- [x] #482 (56-core-off-site-redirect-outcome) — ADR 0077 accepted; built
- [x] #435 (08-queue-daily-recurring)
- [x] #481 (55-queue-public-delayed-enqueue) — addendum to ADR 0040 §11; ADR 0080
- [x] Follow-up to #435, fold into #481 (same paragraph): `.claude/skills/cumulus-conventions/SKILL.md`'s cadence list should name `.daily`
- [x] #476 (49-port-retire-the-importer) — any time (prose-swift#41; app-only, no framework gap. PRD §5 M1/M5, PRD §6 rich text and open question 5, PLAN.md's sanitizer risk and the sanitizer audit no longer promise an import of real content)
- [x] #444 (17-port-categories-admin-and-tag-picker) — nwwatson/prose-swift#52
- [x] #445 (18-port-pages-admin) — nwwatson/prose-swift#39
- [x] #446 (19-port-navigation-items) — nwwatson/prose-swift#53
- [x] #522 — Chore: `Request.form` doc comment still says Drafts cannot hold arrays (found in #446)
- [x] #575 — Gap: `req.form` splits a `key[]` value on a raw `,` or `|` (Vapor's default `arraySeparators`; found reviewing #522)
- [x] #451 (24-port-editor-layout-preview-and-drawer) — nwwatson/prose-swift#48
- [x] #251 — mobile admin sidebar (closed by 24's PR) — nwwatson/prose-swift#48
- [x] #452 (25-port-x-and-youtube-embeds) — nwwatson/prose-swift#74
- [x] #605 — Port: re-fetch X/YouTube embeds whose oEmbed fetch came back empty (follow-up from #452's review) — nwwatson/prose-swift#86
- [x] #453 (26-port-post-visibility-and-paywall) — nwwatson/prose-swift#47
- [x] #454 (27-port-page-view-tracking) — nwwatson/prose-swift#43
- [x] #462 (35-port-api-tokens-admin) — nwwatson/prose-swift#38; `Cache-Control: no-store` waived by the owner, moved to #487
- [x] #487 — Gap: a write action's Turbo Stream answer cannot carry `Cache-Control: no-store` (found in #462) — every `.stream` 200 answers `no-store`; the prose-swift assertions (its second criterion, nwwatson/prose-swift#68) are in nwwatson/prose-swift#92
- [x] #483 (57-port-writers-edit-only-their-own-posts) (before 36, 37) — nwwatson/prose-swift#42; #456, #450, #466, #467 now cite it
- [x] #475 (48-port-comment-replies-and-reply-mail) — nwwatson/prose-swift#40

**Wave 2: framework builds, as each ADR lands.**
- [x] #436 (09-core-multipart-forms)
- [x] #230 — `_method` from multipart bodies (closed by 09)
- [x] #502 — multipart reader follow-ups from the #490 review (after 09)
- [x] #437 (10-core-attachments-and-storage)
- [x] prose-swift: the `uploads` volume moves to `/app/storage` (#437's criterion). #448 turned storage on after `FileMiddleware`, and the `Dockerfile` creates `/app/storage` with no volume yet; #450 remounts the `uploads` volume at `/app/storage` and moves `configure` above `FileMiddleware` (backup in #477) — nwwatson/prose-swift#59
- [x] #438 (11-risk-image-variants-with-vips) — the `vips` variant builder; probe and numbers in `docs/demos/m5/image-variants/`; spellings and results in ADR 0084
- [x] prose-swift: the runtime image adds `libvips-tools` and the README documents `brew install vips` (#438's finding; carried by #450) — nwwatson/prose-swift#59
- [x] #529 — Gap: a generated app logs every boot refusal twice (Vapor's `execute()` already reports it; found by #438's probe)
- [x] prose-swift: drop the second `report` in `app/Entrypoint.swift`'s `execute()` catch, as #529 did in the template (#529's follow-up) — nwwatson/prose-swift#67, in nwwatson/prose-swift#92
- [x] #530 — Chore: MultipartRequestTests' `nameFree` check fails by chance (the stem "ada" is hex; found running #438's suite)
- [x] #531 — Chore: Linux test runs can fail with ETXTBSY when a test runs a script it just wrote (DevRunnerTests, FakeVips; found running #438's suite in noble)
- [x] #535 — Gap: a slow-failing variant build holds build slots and the slot wait has no deadline (found reviewing #532; ADR 0084 amended 2026-12-16)
- [x] #536 — Gap: a purge racing a variant's first build leaves the variant served without its original (found reviewing #532; ADR 0084 amended 2026-12-17)
- [x] #556 — Chore: theSlotQueueDeadlineFires reads the fake's count line before a loaded child writes it (found building #536)
- [x] #557 — Chore: bootRefusesWithoutVips gives every row a 0.3 s version timeout, which load trips (found building #536)
- [x] #558 — Gap: a request racing a purge answers 500 instead of 404 (found reviewing #536)
- [x] #603 — Queue: a shutdown mid-pass may leave a scheduled job both run and still recorded (QueueSchedulerTests, seen once on master by cumulus#601's stress runs)
- [x] #621 — Queue: narrow the shutdown replay window for a job that finishes after its release (follow-up from #603; needs-adr, amends ADR 0040 §7)
- [x] #604 — Chore: VariantBuilderTests' `.empty` failed-build case failed once on swift:6.4-noble (found re-gating #594)
- [x] #614 — Chore: the gate passes when MongoDB is unreachable (every Mongo suite skips; found re-gating #470)
- [x] #580 — Gap: a private download racing a purge answers 500 (`AttachmentStore.download`; found fixing #558)
- [x] #582 — Chore: `hungVipsIsKilled`'s 5 s wall-clock bound trips under gate load (found re-gating #569/#574/#581)
- [x] #583 — Chore: QueueWorkerTests' "stop gives up on a job that ignores cancellation" fails under load, claim not released when read (found re-gating #569 and in #570's noble runs)
- [x] #588 — Chore: TestScriptTests' opt-in spawn stress test passes against the old writer too (found in #570's noble runs)
- [x] #589 — Chore: `keepaliveIntervalReachesStream` expects a keepalive inside a fixed 100 ms sleep, which load misses (found re-gating #570)
- [x] #592 — Chore: QueueSchedulerTests' "a failed pass is logged and tried again" times out under load, then `collMod` hits NamespaceNotFound (found gating #591)
- [x] #527 — Gap: `RenderedForm` reads an upload form (found planning #450; blocks the forms of #450, #447, #448, #449; #526 is a duplicate) — ADR 0085 accepted
- [x] #537 — Gap: a template cannot name `Attachment` in its header (found building #450) — ADR 0086
- [x] #548 — Gap: `FormOutcome` cannot redirect back to the `Referer` (found planning #471; blocks the "back" half of #471) — ADR 0089
- [x] #568 — Gap: `TurboStream.remove` (ADR 0063 decision 1; found planning #466; blocks #466)
- [x] #439 (12-core-json-and-bearer-auth) — ADR 0070 built; spellings in ADR 0081
- [x] prose-swift: `app/models/Session.swift:40` records `req.clientIP` instead of `req.remoteAddress?.ipAddress`, as `cumulus g auth` now does (follow-up from #439) — nwwatson/prose-swift#51 (fixed in nwwatson/prose-swift#81, #477)
- [x] #440 (13-core-websocket-turbo-streams)
- [x] #441 (14-core-webhook-signature-verification)
- [x] #442 (15-odm-encrypted-fields) — `EncryptedString` + `configureEncryption()` (ADR 0073)
- [x] #443 (16-view-sanitizer-attachments-and-embeds)
- [x] #496 — prose-swift: PostSanitizerTests and README keep tables; `.post` names its attachment kinds (follow-up from #443)
- [x] #455 (28-port-traffic-and-growth-dashboards) — nwwatson/prose-swift#45
- [x] #506 — Gap: `Query.deleteAll(force:on:)` deletes every match in one command (found planning #454) — ADR 0100
- [x] #514 — Gap: `NestedResource` gains `show` (ADR 0064 decision 2), found planning #456 (before 29)
- [x] #456 (29-port-admin-dashboard-and-post-dashboard) — nwwatson/prose-swift#50
- [x] #515 — Gap: ODM field projection; the top-post lists of #455 and #456 load whole documents (not blocking; found planning #456) — `Query.pluck`, no top-N grouped count, ADR 0102

**Wave 3: ports pulled by wave 2.**
- [x] #447 (20-port-site-settings-admin) — nwwatson/prose-swift#56
- [x] #539 — prose-swift: the admin toggle switch never updates `aria-checked` and has no accessible name (inherited from Prose; found reviewing #447) — nwwatson/prose-swift#92
- [x] #543 — prose-swift builds on Swift 6.2 (nwwatson/prose-swift#58); `bin/demo-m1` runs again (found in #447)
- [x] prose-swift: `bin/demo-m1` with `PROSE_DEMO_PORT` other than 8080 failed its `/robots` check, because `compose.yaml` pins `APP_URL: http://localhost:8080` (found in #543) — fixed in nwwatson/prose-swift#58
- [x] prose-swift: the seeded inline image `/uploads/inline-diagram.png` has no owning issue; it stops serving once #450 moves storage above `FileMiddleware` (found in #447) — stored and rendered as a body attachment by #450, nwwatson/prose-swift#59
- [x] #448 (21-port-newsletter-settings-and-email-branding)
- [x] #449 (22-port-admin-profile-and-avatar) — nwwatson/prose-swift#62
- [ ] nwwatson/prose#350 — Prose: the profile `website_url` check is unanchored and accepts `javascript:` URLs (upstream; found planning #449; the port matches the whole URL)
- [x] #562 — Linux: SIGSEGV in `Process.run()` from `ChildCommand` when `VariantBuilder` spawns vips under parallel load (intermittent; found gating #449 on noble)
- [x] #450 (23-port-featured-image-upload-and-variants) — nwwatson/prose-swift#59
- [x] prose-swift: the seeds store `og-default.png` as `SiteSetting.defaultOGImage` (#447 dropped the path field and left it nil; carried by #450) — nwwatson/prose-swift#59
- [x] #546 — Port: expand body attachments in pages, the feed and newsletter mail (follow-up from #450) — nwwatson/prose-swift#79
- [x] #608 — Port: expand body attachments in the admin newsletter preview, API `content_html` and ActivityPub (follow-up from #546) — nwwatson/prose-swift#84
- [x] #623 — Port: federate an ActivityPub Update when only a body attachment changes (follow-up from #608's plan) — nwwatson/prose-swift#90
- [x] #629 — Port: write Action Text's `[caption or filename]` marker for body attachments in `PlainText` (follow-up from #623's plan) — nwwatson/prose-swift#100
- [x] #554 — Attachments: a stale whole-document save can write back an image an upload just purged (the ADR 0069 sample; found in #450's review; `defaultOGImage`, `email.headerLogo`, `Identity.avatar`) — ADR 0094; nwwatson/prose-swift#104
- [x] #255 — the Lexxy editor (after 10, 16, 25) — ADRs 0092, 0093; nwwatson/prose-swift#91, nwwatson/prose-swift#93, nwwatson/prose-swift#97
- [x] #507 — Gap: `app.cumulus.secrets.key(for:)` derives a key for one named purpose from `SECRET_KEY_BASE` (found planning #454) — ADR 0101
- [x] #567 — Gap: CumulusTesting clears `RateLimit` windows and sets its clock (`app.cumulus.rateLimits`; found planning #463; blocks #463 and #464) — ADR 0090
- [x] #591 — Gap: `AttachmentStore.read(_:)` reads a public attachment's bytes (found planning #470; blocks #470) — ADR 0091
- [x] #463 (36-port-rest-api-v1) — nwwatson/prose-swift#71; rate-limit tests on #567 (ADR 0090)
- [x] #465 (38-port-passkeys) — nwwatson/prose-swift#75
- [x] #471 (44-port-reader-handles) — nwwatson/prose-swift#65
- [x] #472 (45-port-reading-list) — nwwatson/prose-swift#69

**Wave 4: money.**
- [x] #457 (30-design-stripe-integration) — ADR 0083; nwwatson/prose-swift#55
- [x] #458 (31-port-membership-tiers-and-stripe-sync) — nwwatson/prose-swift#60
- [x] #549 — prose-swift: Stripe create calls send no `Idempotency-Key`; a retried tier sync after a lost answer can leave an orphan product or price (found planning #458) — nwwatson/prose-swift#78
- [x] #459 (32-port-public-memberships-checkout-and-portal) — nwwatson/prose-swift#83
- [x] #619 — prose-swift: `/memberships` offers Subscribe to `past_due`/`canceled` readers, and checkout can open a second subscription; decide before #460 (found in #459's review)
- [x] #620 — prose-swift: rate-limit the membership routes that call Stripe (checkout, portal) with ADR 0070's `RateLimit` (found in #459's review) — nwwatson/prose-swift#92
- [x] #460 (33-port-stripe-webhook-and-daily-sync) — nwwatson/prose-swift#88
- [x] #461 (34-port-memberships-admin-comps-and-revenue) — nwwatson/prose-swift#95

**Wave 5: integrations.**
- [x] #464 (37-port-mcp-endpoint) — nwwatson/prose-swift#76
- [x] #466 (39-port-ai-chat) — nwwatson/prose-swift#72
- [x] #467 (40-port-ai-featured-images) — nwwatson/prose-swift#87
- [x] #370 — Mail custom metadata (before 41)
- [x] #468 (41-port-sendgrid-event-webhook-and-newsletter-analytics) — nwwatson/prose-swift#46; SendGrid console check pending the owner
- [x] #469 (42-port-outgoing-webhooks) — nwwatson/prose-swift#54; request-bin check of a signed `ping` pending the owner
- [x] #470 (43-port-exports) — nwwatson/prose-swift#77; manual check (live row update, ZIP opens in Finder) passed, recorded on prose-swift#77
- [x] #473 (46-port-activitypub-actor-and-inbox) — nwwatson/prose-swift#61 (phase A, merged), #63 (phase B, merged), #64 (phase C, merged); Mastodon manual check pending a public https host (#618)
- [x] #550 — Gap: routing cannot choose a route by request header (found by #473; interim app filter in prose-swift) — `Get(…, accepts:)`, ADR 0103
- [x] #474 (47-port-activitypub-post-federation) — nwwatson/prose-swift#73; Mastodon manual check pending a public https host (#618)
- [x] #563 — shrink the prose-swift test suite's Mongo footprint — nwwatson/prose-swift#66

**Wave 6: production.**
- [ ] #346 — MongoKitten upstream report (any time)
- [x] #564 — persistent Linux build cache (bin/linux-check)
- [x] #593 — move the Linux toolchain to swift:6.4-noble (swift-webauthn 1.0.0-beta.4 for GHSA-6hhq-f689-wcc5 needs swift-tools 6.3; lands before #465)
- [x] #254 — `parameterized` spells accented letters in ASCII (into M5: changing it after launch could change live addresses; ADR 0096)
- [x] #388 — fresh database answers 500 (blocks 51) (prose-swift#37; app-only, no framework gap: public pages fall back to the unsaved default settings)
- [x] #477 (51-port-production-deploy) — nwwatson/prose-swift#81 (Kamal 2.12 + kamal-proxy v0.9.2, backups, restore drill, local rehearsal); the checks on the real host moved to #618 (owner, 2026-12-18)
- [x] prose-swift: send HSTS in production (follow-up from #477, owner decision 7) — nwwatson/prose-swift#80, in nwwatson/prose-swift#101
- [x] prose-swift: replace the app's `ClientIP` helper with `req.clientIP` (follow-up from #477, review item 7) — nwwatson/prose-swift#82, in nwwatson/prose-swift#92
- [x] prose-swift: its macOS `bin/check` fails when MongoDB is unreachable (follow-up from #614) — nwwatson/prose-swift#85, in nwwatson/prose-swift#92
- [x] #478 (52-port-parity-inventory) — table, test and smoke run in nwwatson/prose-swift#94 (`docs/parity.md` there); #461's rows in nwwatson/prose-swift#95, its pages in the smoke run in nwwatson/prose-swift#98
- [x] #634 — Port: one failing scheduled post or newsletter must not stop the others in a run (found by #478; owner, 2026-12-23: fix in M5) — nwwatson/prose-swift#94
- [x] #635 — Port: the comment form's Preview tab leaves the text box on screen (found by #478; owner, 2026-12-23: fix in M5) — nwwatson/prose-swift#94
- [x] #636 — Port: autosave newsletters in the editor (found by #478; owner, 2026-12-23: fix in M5) — nwwatson/prose-swift#94
- [x] #637 — Port: paginate the admin lists, category and tag pages, and the reading list (found by #478; owner, 2026-12-23: fix in M5) — nwwatson/prose-swift#94
- [x] #638 — Port: outgoing post events: coalesce `post.updated`, fire on create and on every status change, federate slug, date and meta description edits (found by #478; owner, 2026-12-23: fix in M5) — nwwatson/prose-swift#94
- [x] #639 — Port: record a newsletter delivery only once the mail provider accepts it (found by #478; owner, 2026-12-23: fix in M5) — nwwatson/prose-swift#94
- [x] #640 — Port: small parity gaps: reserved page slugs, MCP `list_posts` filters, API token usage writes, `allow_browser` (found by #478; owner, 2026-12-23: fix in M5) — nwwatson/prose-swift#94
- [ ] #479 (53-m5-demo-first-production-deploy) — run the milestone demo
- [ ] #618 — first production deploy checks on the real host (follow-up from #477): the 13 README checks, including the Mastodon checks owed by #473 and #474; run with #479
- [x] #565 — docs-only fast path for bin/check
- [ ] Tick epic #22 and close it
- [ ] Next: PRD §5 has no M6. After the first production deploy, decide what the ladder becomes (a PLAN.md update)

## Filing record

Filed 2026-12-15 by `/expand-milestone 5 file`, from the drafts at
`2bdfbe9` (PR #427). Each body is the draft's body unchanged, with the
frontmatter labels and the `M5 — The long tail` milestone applied. Each
draft with `depends_on` got a `## Blocked By` section. Bodies say
"draft NN"; this table maps those numbers to issues.

| Draft | Issue | Blocked by |
|---|---|---|
| 01 | #428 | — |
| 02 | #429 | — |
| 03 | #430 | — |
| 04 | #431 | — |
| 05 | #432 | — |
| 06 | #433 | — |
| 07 | #434 | — |
| 08 | #435 | — |
| 09 | #436 | #428 |
| 10 | #437 | #428, #436 |
| 11 | #438 | #428, #437 |
| 12 | #439 | #429 |
| 13 | #440 | #430 |
| 14 | #441 | #431 |
| 15 | #442 | #432 |
| 16 | #443 | #434 |
| 17 | #444 | #439 (ADR 0070/0076) |
| 18 | #445 | — |
| 19 | #446 | #439 (ADR 0070/0076) |
| 20 | #447 | #437 |
| 21 | #448 | #437 |
| 22 | #449 | #437, #438 |
| 23 | #450 | #437, #438 |
| 24 | #451 | — |
| 25 | #452 | #439 (ADR 0070/0076) |
| 26 | #453 | — |
| 27 | #454 | — |
| 28 | #455 | #454, #480 |
| 29 | #456 | #454, #455, #480, #514 |
| 30 | #457 | #441 |
| 31 | #458 | #457, #440, #447 |
| 32 | #459 | #458, #453, #482 |
| 33 | #460 | #441, #435, #459 |
| 34 | #461 | #458, #455, #480 (ADR 0070/0076) |
| 35 | #462 | — |
| 36 | #463 | #439, #462, #437, #483 |
| 37 | #464 | #462, #463, #450, #483 |
| 38 | #465 | #439 |
| 39 | #466 | #433, #440, #447, #568 |
| 40 | #467 | #466, #450 |
| 41 | #468 | #441, #370 |
| 42 | #469 | #442 |
| 43 | #470 | #437, #440 |
| 44 | #471 | #439 |
| 45 | #472 | #439 |
| 46 | #473 | #439, #442, #447, #469 |
| 47 | #474 | #473, #481 |
| 48 | #475 | — |
| 49 | #476 | — |
| 51 | #477 | #437, #430, #388 |
| 52 | #478 | #477 |
| 53 | #479 | #477, #478 |
| 54 | #480 | — |
| 55 | #481 | — |
| 56 | #482 | — |
| 57 | #483 | — |

Draft 50 was deleted before filing (no real Prose content exists), so it
has no issue.

**Epic #22** was rewritten: its Tasks section groups every seed line with
the issues that cover it (#428–#483 and the carried-in #230, #251, #255,
#254, #346, #370, #388).

Re-running `file` must not re-create these.
