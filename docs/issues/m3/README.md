# M3 expansion — ledger

Produced by `/expand-milestone 3` (draft mode) on 2026-12-09, after epic
#19 (M2) closed on 2026-12-08. Filed 2026-12-09 as #289–#314
(`/expand-milestone 3 file`). This file is not an issue draft. Files in
this directory with a YAML `title:` header are drafts; this file is the ledger that `file` mode updates.

## How the seeds were reconciled with the code and with Prose

Epic #20's coarse checklist was compared against two surveys:
- **What `Sources/` has:** `CumulusQueue/Job.swift` is a 10-line
  protocol (`perform()` with no database, no storage, no worker).
  `CumulusMail/Mail.swift` is `EmailAddress`, `MailMessage` (no headers)
  and an empty `MailDelivery` protocol. There are no `CumulusQueueTests`
  or `CumulusMailTests`. `SignedCookies`, `SecureToken`, `StartFormToken`
  and `Group(formToken: .skip)` exist; signing with an expiry and a
  purpose does not. The ODM writes one loaded document (`create`,
  `save`, `delete`); a query cannot update or be walked in batches.
  `cumulus dev` starts one child (`App serve`); the generated compose
  file has app and Mongo only.
- **What `prose-rails` does:** `app/jobs/`, `config/recurring.yml`,
  `config/queue.yml`, `app/mailers/`, `app/services/email_service*`,
  `models/subscriber*`, `newsletter*`, `segment*`, `mailing_list*`,
  `post/notifiable.rb`, the public `subscriptions`,
  `subscriber_sessions`, `unsubscribes`, `email_preferences`
  controllers and the admin `newsletters`, `subscribers`,
  `subscriber_labels`, `segments`, `mailing_lists` controllers.

| Seed on #20 | What the survey found | Draft |
|---|---|---|
| CumulusQueue: atomic claiming, retries with backoff, delayed jobs | Nothing exists beyond the protocol. ADR 0003 settles only "Mongo, no Redis". Prose declares no retry policy and relies on idempotent jobs. | 01 design; 04 |
| Recurring/cron jobs (`publish_scheduled_posts`, `send_scheduled_newsletters`, `prune_post_versions`) | The first two run "every minute". **`prune_post_versions` is not recurring in Prose** (it is enqueued per post) and is M4 with versions. The digests are the only cron-expression schedules M3 could need. | 01; 06 |
| Worker lifecycle: in-process under `cumulus dev`, `serve --workers` as a container | Nothing exists. Prose: one worker process, three threads. | 01; 05; 16 |
| CumulusMail: mailer classes rendering the same templates, plus text parts | Nothing renders a template into a message. Mail renders in a worker with no `Request`, so `RenderContext` and absolute URLs need an answer. Text parts are `.txt` templates (ADR 0012). | 02 design; 09; 12 |
| `MailDelivery` adapters: SendGrid HTTP, file/log | **Prose's default is SMTP**; SendGrid is an admin option for campaigns only. PRD §4.5 locks SendGrid HTTP and there is no SMTP client in the graph, so the port sends everything over SendGrid. Recorded as a divergence in 02. | 10; 11; 18 (risk) |
| Subscriber signup, magic-link sessions, unsubscribe | ADR 0029 fenced magic links, public-page session resume and the public form token to M3. Unsubscribe needs signed expiring tokens (Rails `MessageVerifier`), which Cumulus lacks, and a POST with no form token. | 03 design; 13; 14; 19; 20 |
| Newsletter composition, segments/labels, scheduled sends | Segments filter on labels, dates and "engagement"; engagement needs SendGrid's event webhook, so that criterion is fenced. `send_newsletter!` can double-enqueue; the port claims with a conditional update. | 07; 21; 22 |
| `cumulus g job\|mailer` | ADR 0033 left both to M3. Their file shapes are question 10 of the ADRs from #289 and #290. | 15 |

The survey turned up things the epic didn't list:
- **Query-level atomic updates and batched iteration.** Prose's
  `update_all … if claimed == 1` and `find_each` have no CumulusData
  spelling. #295 (`needs-adr`).
- **After-write hooks.** ADR 0026 deferred `afterCreate`/`afterSave` to
  "M3's post notification". #296, with a "the explicit line wins"
  exit decided in the ADR from #289.
- **Scheduling a post in the admin.** ADR 0026 fenced the future check
  and ADR 0028 the status select to M3. #311.
- **Mailing lists, email preferences, post notifications, digests.**
  Added to Prose after the PRD; the M2 ledger fenced "mailing lists,
  notification mail" to M3. Not needed for the acceptance line. #312 and #313, each saying how to drop it.
- **A real inbox depends on things outside the repo** (SendGrid
  account, sender verification, DNS). #306 (risk), so it is not
  discovered during the demo.

Fenced out of M3 on purpose:
- **M4:** Turbo-stream responses (the subscribe form's
  `format.turbo_stream`), the comment-notification unsubscribe,
  `PrunePostVersionsJob`, the cache store. **Autosave** is proposed for
  M4 as well: the M2 ledger and ADR 0032 named M3, but nothing in PRD
  §5's M3 pulls it and it is an interactivity feature. Owner's call.
- **M5:** SendGrid's event webhook, open/click analytics and the
  segment engagement criterion; image variants in mail; the Lexxy
  editor (#255); the API's schedule/publish endpoints; handles, reading
  list, memberships. **Outbound webhooks and ActivityPub** are proposed
  for M5: the M2 ledger named M3, but PRD §2 and §5 do not mention
  either. Owner's call; on a yes, `file` mode adds a line to epic #22.
- **Never (recorded in ADR 0042 decision 7):** an SMTP adapter, until something
  needs it and an ADR adds the dependency.

Standing risks pulled in because this is their milestone: PLAN.md lists
none for M3 by name. Epic #20's own risk (claiming under concurrent
workers) is #305. The MongoKitten boundary (ADR 0015) is touched by
the queue's `findAndModify` and is question 4 of #289.

Already filed, so skipped as drafts (no duplicates):
- **#166:** templates can't name Foundation/CumulusData types.
  `needs-adr`, carried from M1 and M2. Mail templates will name `Date`;
  the ADR from #290 says whether it must close first. In the checklist below.
- **#195:** host authorisation. `needs-adr`, no milestone. Answered by ADR 0042
  decision 4: `app.cumulus.baseURL` replaces `Host`-derived URLs (one line of
  prose-swift, made by #307); `config.hosts`-style refusal is not built. Closes
  with ADR 0042's PR.
- **#254:** `parameterized` differs from Rails. Touched by mailing-list
  slugs (#312); not pulled.
- **#255, #251, #230, #156, #141:** not M3.

## Drafts

| File | Title (short) | complexity | area | kind | needs-adr | depends on |
|---|---|---|---|---|---|---|
| #289 (01) | Design: CumulusQueue | high | queue | api-design | **yes** | — |
| #290 (02) | Design: CumulusMail | high | mail | api-design | **yes** | 01 |
| #291 (03) | Design: public sessions, signed tokens, public form tokens | high | core | api-design | **yes** | — |
| #292 (04) | Queue: store, enqueue, claim, retries | high | queue | feature | no (ADR from #289) | 01 |
| #293 (05) | Queue: worker loop, shutdown, stale claims | high | queue | feature | no (01) | 01, 04 |
| #294 (06) | Queue: recurring jobs | high | queue | feature | no (01) | 01, 04, 05 |
| #295 (07) | ODM: conditional atomic updates, batches | high | odm | feature | **yes** | — |
| #296 (08) | ODM: after-write hooks (or verdict) | high | odm | feature | no (01) | 01, 04 |
| #297 (09) | Mail: mailers and rendering | high | mail, view | feature | no (02) | 02 |
| #298 (10) | Mail: file, log and test delivery | medium | mail | feature | no (02) | 02, 09 |
| #299 (11) | Mail: SendGrid HTTP delivery | high | mail | feature | no (02) | 02, 09 |
| #300 (12) | Mail: deliverLater | medium | mail, queue | feature | no (01, 02) | 01, 02, 04, 05, 09 |
| #301 (13) | Core: message verifier | high | core | feature | no (03) | 03 |
| #302 (14) | Core: public form token, session resume | high | core, view | feature | no (03) | 03 |
| #303 (15) | CLI: `g job`, `g mailer` | medium | cli | feature | no (01, 02) | 01, 02, 04, 09, 10 |
| #304 (16) | CLI: jobs under `cumulus dev` and in the generated app (resized low by ADR 0040 §7) | low | cli | feature | no (01) | 01, 05, 06 |
| #305 (17) | Risk: claiming under concurrent workers | high | queue | risk | | 04, 05, 06 |
| #306 (18) | Risk: real-inbox deliverability | medium | mail | risk | | 11 |
| #307 (19) | Port: subscriber signup, magic link, session | high | port | feature | | 03, 10, 12, 14 |
| #308 (20) | Port: unsubscribe | high | port | feature | | 13, 14, 19 |
| #309 (21) | Port: admin subscribers, labels, segments | medium | port | feature | | 19 |
| #310 (22) | Port: newsletters — compose, send, schedule | high | port | feature | | 06, 07, 12, 20, 21 |
| #311 (23) | Port: scheduled post publishing | medium | port | feature | | 06 |
| #312 (24) | Port: mailing lists, preferences, post notifications | high | port | feature | | 07, 08, 12, 20, 22, 23 |
| #313 (25) | Port: digest mail | medium | port | feature | | 06, 07, 24 |
| #314 (26) | M3 demo | medium | port | chore | | 16, 17, 18, 22, 23 |

**Counts:** 17 high, 8 medium, 1 low (#304 resized after ADR 0040). Four drafts carry `needs-adr`
(#289, #290, #291, #295), so `/design-api` runs four times; #292–#294, #296–#304
wait on one of the first three.

## Progress — suggested order of work

- [x] #289 — Design: CumulusQueue — `/design-api` (ADR 0040, 2026-12-09)
- [x] #291 — Design: subscriber sessions, signed tokens, public form tokens — `/design-api` (ADR 0041, 2026-12-09)
- [x] #290 — Design: CumulusMail — `/design-api` (ADR 0042, 2026-12-09; #166 does not block mail, #195 closes on decision 4)
- [x] #166 — Gap: templates can't name Foundation/CumulusData types (carried from M2; `/design-api`; not needed before #297, ADR 0042 decision 11) — ADR 0051 (2026-12-09): every generated file imports Foundation, CumulusData and CumulusView
- [x] #295 — ODM: conditional atomic updates and batches — `/design-api` (ADR 0046, 2026-12-09)
- [x] #292 — Queue: store, enqueue, atomic claim, retries
- [x] #318 — CumulusTesting: `enqueued` and `performEnqueued`, ADR 0040 §9 (follow-up found planning #292; blocks #300 and #303)
- [x] #293 — Queue: worker loop, graceful shutdown, stale-claim recovery
- [x] #294 — Queue: recurring jobs
- [x] #329 — Queue: a dropped Mongo connection mid-claim hangs shutdown and a #293 test forever (follow-up found building #294; `stop()` is bounded, ADR 0040 §7; the upstream report is #346)
- [x] #345 — Gap: the generated app's stop budget misses Vapor's HTTP server stop and the queue's 12 s worst case; covers the CLI pins, `compose.yaml:44` and the ADR's "grace plus a margin" (follow-up found reviewing #344)
- [x] prose-swift#25 — prose-swift's `compose.yaml` takes up #345's 30 s `stop_grace_period` (follow-up from #345) — prose-swift#28
- [x] #346 — Report the MongoKitten defects upstream: a cancelled task loses its query timeout and `MongoCluster.disconnect()` leaves in-flight queries pending (follow-up found reviewing #344) — carried to M5 (2026-12-15); closed as not planned 2026-12-28: the report is not filed upstream, its text is kept in #712
- [x] #331 — Gap: CumulusCore's `Post` route value is ambiguous with an app's `Post` model (ADR 0048: renamed `PostRoute`; found porting #311)
- [x] #305 — Risk: claiming and recurring enqueue under concurrent workers and crashes
- [x] #296 — ODM: after-write hooks, or the verdict against them (verdict: explicit call, ADR 0040 §8; closes with ADR 0040's PR)
- [x] #297 — Mail: mailers, HTML and text parts, headers, absolute URLs
- [x] #298 — Mail: file, log and recording delivery
- [x] #324 — Mail: refuse a production boot while the delivery is `.log` (ADR 0042 decision 7; follow-up found reviewing #297)
- [x] #299 — Mail: SendGrid HTTP delivery
- [x] #306 — Risk: SendGrid account, verified sender, secrets (done by the owner, 2026-12-14; account, domain and sender to be recorded in `docs/demos/m3/README.md` with #314)
- [x] #300 — Mail: deliverLater through the queue
- [x] #301 — Core: signed, expiring, purpose-scoped tokens
- [x] #302 — Core: form tokens on public forms
- [x] #322 — Test: QueueWorker idle-claim test is timing-sensitive under load (follow-up from #301's gate)
- [x] #358 — Test: two tests hard-coded the `cumulus_test` database name, and the refused-host test's 5 s wall-clock bound failed under load (asserts on the refusal reason instead; found on the gates of #341, #343, #356 and #357)
- [x] #365 — Test: `CompileFailTests` and `PublicTypeNameTests` block the cooperative pool while `swiftc` runs, stalling every async test in `CumulusDataTests` (follow-up found planning #358)
- [x] #379 — Test: `SourceLocationTests` and the CLI test helpers block the cooperative pool while a child process runs (follow-up to #365)
- [x] #382 — Test: `TemplateCompilerToolTests` and `TailwindTests` block on a child process or pipe in test bodies (follow-up found planning #379)
- [x] #338 — Gap: an app test cannot empty the queue's collections — `queue.reset()` (ADR 0049; found porting #311; #310 and #313 need it)
- [x] #347 — Gap: `BaseURL` hides its origin, so the port cannot build `Current.baseURL` from `app.cumulus.baseURL` (ADR 0050; found porting #307)
- [x] #350 — Gap: ODM array fields — `addToSet`/`pull` updates, `containsNone`, a count per element (ADR 0054; found surveying #309; #312 likely needs it)
- [x] #353 — Gap: case-insensitive uniqueness, Rails' `uniqueness: { case_sensitive: false }` (ADR 0056; found surveying #309)
- [x] #304 — CLI: jobs under `cumulus dev` and in the generated app (workers run inside `serve`, ADR 0040 §7)
- [x] #335 — Docs: ADR 0040 §7 and `WorkerTimings` assume Docker's default stop timeout is 10 s (follow-up found building #304)
- [x] #336 — Queue: log a line when a job succeeds (follow-up found building #304; pulled into M3 by the owner for #314's demo)
- [x] #307 — Port: subscriber signup, magic link, session (prose-swift#19; needs #348, ADR 0050)
- [x] #303 — CLI: `cumulus g job|mailer` (after 19 has found the shapes by hand; `newsletterID:ObjectID` is spelled `newsletter:references`)
- [x] #308 — Port: unsubscribe and one-click List-Unsubscribe (prose-swift#20)
- [x] #351 — Gap: routes can't declare a form-token-checked member or nested write action — `Member`, `NestedResources` (ADR 0057; found surveying #309; #310 needs it too)
- [x] #352 — Gap: forms can't read an `<input type="date">` value — `yyyy-MM-dd` reads as midnight UTC, `Date.dateValue` (ADR 0058; found surveying #309)
- [x] #309 — Port: admin subscribers, labels, segments (prose-swift#21; needs #350, #351, #352, #353)
- [x] #362 — Gap: a template property of type `[ObjectID: …]` warns that BSON is not imported (ADR 0051, ADR 0060; found porting #309; not blocking, the port passes rows)
- [x] #311 — Port: scheduled post publishing (prose-swift#18)
- [x] #364 — Gap: the ODM has no substring condition, Rails' `LIKE '%q%'` — `.contains(\.title, q, caseSensitive: false)` (ADR 0059; found porting #310)
- [x] #310 — Port: newsletters — compose, preview, send, schedule, target a segment or a mailing list (prose-swift#24; needs #364)
- [ ] #370 — Gap: Mail has no custom metadata (SendGrid `custom_args`) for event webhooks (M5; found porting #310; not blocking) — carried to M5 (2026-12-15)
- [ ] #388 — Gap: prose-swift's public pages answer 500 on a fresh production database until the first admin exists (found by #314's demo; not blocking) — carried to M5 (2026-12-15)
- [x] #312 — Port: mailing lists, email preferences, new-post mail (prose-swift#23; a newsletter campaign targeting a list lands with #310)
- [x] #366 — Gap: a full-document `save` undoes a field another writer just claimed (reopens ADR 0026 decision 7; found reviewing #312; ADR 0061 `readonlyFields`, #374; prose-swift#26)
- [x] #376 — Gap: readonlyFields is silently ignored when its type is inferred, and a bad KeyPath traps at first save (ADR 0062; found reviewing #374)
- [x] #313 — Port: weekly and monthly digests (prose-swift#27; app-only, no framework gap)
- [x] #314 — M3 demo: a scheduled newsletter reaches a real inbox — run the milestone demo (`docs/demos/m3/`, run 31059-1797347466, 2026-12-15)
- [x] Tick epic #20 and close it
- [x] Expand M4 (`/expand-milestone 4`) — filed as #389–#404 (2026-12-15), ledger `docs/issues/m4/README.md`

## Filing record

Every draft `NN` was filed in order as #289 (01) through #314 (26).
In the filed bodies, "draft NN" references were rewritten to issue
numbers and a `## Blocked By` section was appended from `depends_on`.
Epic #20's Tasks section links each seed to its issues. Re-running
`file` must not re-create these.
