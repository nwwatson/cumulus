# Issue #474: Port: ActivityPub post federation — Create/Update/Delete fan-out with a 2-minute coalesced Update

Planned 2026-12-17 against prose-swift `origin/master` 85ae266 (after #466 AI chat), cumulus
`origin/master` bfdce6d (this worktree was cut at 0b64cac: rebase first) and prose-rails
c176ff7. Nothing was compiled while planning; every claim below was read from those commits.

## Understanding

Send a post's lifecycle to the site's fediverse followers, as **app code in prose-swift**.
Nothing in Cumulus's `Sources/` changes. The cumulus PR is a ledger PR: this plan plus the
#474 tick in `docs/issues/m5/README.md`.

Three pieces:

1. **Triggers.** Rails hangs them on `after_update_commit` / `after_destroy_commit`
   (`app/models/post/federatable.rb`). Cumulus has no after-write hooks (ADR 0040
   decision 8), so each place that writes a post calls a `Post` method after its write, the
   way `Post+Webhookable.swift` and `Post+Notifiable.swift` already do.
2. **`FederatePostJob`**, new: builds the activity and enqueues one `DeliverActivityJob`
   per distinct follower inbox (`app/jobs/federate_post_job.rb`).
3. **Two documents**, new: `Update` and `Delete` (`app/services/activity_pub/activities.rb`).
   `Create` and `Article` exist.

### What #473 already built (reuse, do not rebuild)

All in prose-swift `origin/master`:

- `app/jobs/DeliverActivityJob.swift`: `maxAttempts` 5, the queue's `attempt⁴ + 2` backoff,
  nothing sent while federation is off, 410 calls `FediverseActor.unfollowInbox`, another
  4xx but 429 is logged and the job **returns** (it does not throw an `UnretryableError`),
  429 / 5xx / no answer rethrow until attempt 5, then log and return.
- `Tests/AppTests/DeliverActivityJobTests.swift` already proves the issue's delivery
  criteria: the signed POST checked with `ActivityPub.HTTPSignature.Verifier` and
  `Content-Type: application/activity+json`; 410 unfollowing by inbox and by shared inbox;
  400/403/404 sent once and dropped; 429/500/503 retried; the fifth failure leaving no job.
  The criterion's "(`UnretryableError`)" names a mechanism the job does not use. What can be
  observed is the same (one POST, no retry, no failed job), so the plan keeps the job as it
  is and does not change it to throw.
- `ActivityPub.Client` (signing, SSRF guard), `ActivityPub.URLs`, `ActivityPub.Article`
  (a members-only or paid post carries only `seoDescription` and a link),
  `ActivityPub.Create`, `ActivityPub.json(_:)`, `FediverseActor.followers`,
  `FediverseActor.unfollowInbox`.
- Test support: `InboxTestSupport.with(database:federation:)` (app with federation on, the
  site key stored encrypted, `app.activityPub` pointed at a `FediverseStub`),
  `FediverseStub` (records every POST, `answer(_:)` sets statuses), `ActivityPubTestKeys`,
  `ActivityPubGolden`.

`JobQueue.enqueue(_:at:)` is public (cumulus #481, ADR 0080).

### Rails behaviour the issue summary flattens

The plan follows the Ruby unless a numbered decision below says otherwise.

- **A post created as published federates nothing in Rails.** Both callbacks are
  `after_update_commit` (`federatable.rb:15-16`). `Post+Webhookable.swift` ported the same
  quirk for webhooks. The port diverges here: the admin's `create` *is* a call site
  (decision D2, owner, 2026-12-17).
- **A save that changes the status never sends an Update**, even when the title changed in
  the same save (`:16`, `!saved_change_to_status?`).
- **Published → scheduled is a Delete** as well as published → draft (`:25`,
  `status_before_last_save == "published"`). Draft → scheduled sends nothing.
- **A scheduled post edited after its time has passed sends no Update**: it is live but not
  `published?`. Its Create goes out when `PublishScheduledPostsJob` flips it.
- `Activities.update` id is `<post url>#update-<updated_at as whole seconds>`;
  `Activities.delete` id is `<post url>#delete-<now as whole seconds>` with
  `object: {"id": <post url>, "type": "Tombstone"}`. Both have `@context`, `actor`, `to`
  (the public collection), `cc` (the followers URL) and no `published` (`.compact`).
- `follower_inboxes` is, per follower, the shared inbox when not blank, else the inbox when
  not blank, then `uniq` (`fediverse_actor.rb:14-16`). "Shared inboxes first" in the issue
  means that preference, not an ordering.
- `FederatePostJob` has no `retry_on`; `DeliverActivityJob` checks the setting again.

### Decisions this plan makes (owner-settled 2026-12-17: D1 digest, D2 Create on admin create, D3 five attempts, D4 defer the Mastodon check and close #474; complexity stays high)

**D1. The coalescing test is a digest of the federated fields, not `updated_at`.**
Rails skips an Update job when `post.updated_at` is more than 1 ms after the stamp the job
carries, on the grounds that a newer job exists. That holds in Rails only loosely (a
`featured` toggle moves `updated_at` and enqueues nothing, so the pending Update is lost),
and in prose-swift it would fail routinely: `save(on:)` stamps `updatedAt` on **every** save
(`Sources/CumulusData/Model+Write.swift`, ADR 0026), and tags live in the post document. An
autosaved title edit followed within two minutes by a click on Save, a tag change or a
featured toggle would move `updatedAt`, enqueue nothing, and the pending Update would skip
itself. The edit would never federate.

So the job carries `digest`, a SHA-256 of the four federated fields as they were when it
was enqueued, and sends only if the stored post still has that digest. This keeps the
rule's purpose (skip exactly when a newer Update job exists) and both of the issue's
coalescing criteria in the sense that matters: three federated edits in two minutes send
one Update, the last; an Update whose post's federated fields changed again sends nothing.
It differs from the criterion's literal text in one case: a later change to a
**non-federated** field (a tag, the featured flag) no longer cancels the pending Update.
The issue's sketch `FederatePostJob(…, updatedAt:)` becomes `digest:`. If the owner wants
the literal Rails rule instead, the change is confined to `Post+Federatable.swift` and the
job, but the lost-Update flow above comes with it.

**D2. The admin's `create` sends a Create when the post is created as published**
(owner decision 2026-12-17, diverging from Rails and from the webhooks port). It calls
`federate(from:)` with no previous state, which yields `.create` when the new post is
`.published` and nothing otherwise (draft, scheduled). Listed in the README's differences.
Webhooks keep their Rails quirk; changing them is out of scope.

**D3. `FederatePostJob` keeps the queue's default five attempts.** Rails does not retry it.
A retry after a partial fan-out re-sends to some inboxes; Create and Update ids are stable,
so receivers drop the duplicate, and a second Delete is harmless.

**D4. The Mastodon manual check is deferred**, exactly as #473's was. Mastodon only
federates with an https origin on a public host, and prose-swift has none until #477
(production deploy, open). The criterion cannot be met now. The PR bodies and the ledger
line say "Mastodon manual check pending a public https host (#477)".

No framework gap was found. One note, not a blocker: there is no projection read
(cumulus #515, open), so the follower inboxes are read as whole `FediverseActor`
documents. Mark it `TODO(cumulus#515)` and add this caller to #515 in a comment.

## Milestone

M5 (PRD §5, "The long tail"; acceptance "Rails Prose can be turned off"), track E, draft
47 in `docs/issues/m5/README.md`. The Prose need: `Post::Federatable`, `FederatePostJob`
and `ActivityPub::Activities.update/delete`, which prose-swift lacks. Its README says so:
"Not federated yet: sending new posts to followers (#474)".

## ADR Coverage

No new framework API. The app uses `JobQueue.enqueue(_:at:)` (ADR 0080, extending ADR 0040
§11), `performEnqueued(at:)` (ADR 0047), `EncryptedString` (ADR 0073) and the ActivityPub
decisions in ADR 0072 decision 9. Everything new is prose-swift app code, which needs no
ADR. No accepted ADR is edited.

## Files to Touch

**prose-swift** (new worktree `../prose-swift-474`, branch `issue-474-ap-post-federation`
off `origin/master` 85ae266):

- `app/models/Post+Federatable.swift` — new. `federatedDigest`, `federationAction(from:)`,
  `federate(from:now:baseURL:on:queue:)`, `federateDeleted(baseURL:on:queue:)`, and the
  `updateDelay` constant (120 s).
- `app/jobs/FederatePostJob.swift` — new. The fan-out job.
- `app/services/activitypub/ActivityPubDocuments.swift` — add `ActivityPub.Update` and
  `ActivityPub.Delete`; fix the header comment that says they are #474's.
- `app/models/FediverseActor.swift` — add `static func followerInboxes(on:)`.
- `app/controllers/admin/AdminPostsController.swift` — `create`, `update` and `destroy` call
  federation (`create` only sends for a post created as published, D2).
- `app/controllers/admin/AdminPostVersionsController.swift` — `restore` calls federation
  (a restore rewrites title, subtitle and body).
- `app/controllers/api/ApiPostsController.swift` — `update`, `destroy` and the shared
  `statusChanged` (publish, schedule, unpublish) call federation.
- `app/jobs/PublishScheduledPostsJob.swift` — calls federation after `publish`.
- `app/config/configure.swift` — add `FederatePostJob.self` to `app.cumulus.queue.jobs`.
  **Shared line**: #466 just appended `AiResponseJob.self` there; append after it. The model
  list, routes, seeds and `bin/demo-m1` are **not** touched (no new model, route or seed).
- `Tests/AppTests/PublishScheduledPostsJobTests.swift` — the exact-list pin of registered
  job names (about line 70) gains `FederatePostJob.name`; update its comment's issue list.
  **Shared line.**
- `Tests/AppTests/PostFederationTests.swift` — new suite: triggers, from each call site.
- `Tests/AppTests/FederatePostJobTests.swift` — new suite: the job, coalescing, delivery.
- `Tests/AppTests/ActivityPubDocumentsTests.swift` — cases for `Update` and `Delete`.
- `Tests/AppTests/Fixtures/activitypub/update.json`, `delete.json` — new goldens, written
  by hand from `activities.rb` (the Rails app cannot be run; see the fixtures' README, and
  add the two files to it).
- `Tests/AppTests/Support/InboxTestSupport.swift` — two database names and a `follower`
  helper lifted from `DeliverActivityJobTests.follower` (that suite then calls the shared
  one).
- `Tests/AppTests/Support/ApiTestSupport.swift` — only if its `withApp` cannot run with
  federation on: add a way to store a federation-on site. Check first; do not touch
  otherwise.
- `README.md` — "Fediverse" section: replace the "Not federated yet" sentence with what is
  sent and when, and add D1 and D2 to "Where this differs from Prose".
- `app/models/Post+Webhookable.swift`, `Post+Notifiable.swift` — no code change. Do not edit.

**cumulus** (this worktree, branch `automated/issue-474-ap-federation-b060b2`):

- `docs/plans/issue-474.md` — this file.
- `docs/issues/m5/README.md` — tick the #474 line (about line 528) and append the
  prose-swift PR and the deferred check, in the form #473's line uses.

## Order of Operations

0. Rebase this cumulus branch on `origin/master`. Pull the main cumulus checkout
   (`../cumulus` is what prose-swift builds against) to `origin/master`. Create
   `../prose-swift-474` from prose-swift `origin/master`; confirm it is at or after 85ae266.
   A fresh worktree lacks the git-ignored `app/assets/builds/tailwind.css`; build it (or
   copy it from the main checkout) or `PagesControllerTests` fails for that reason alone.

1. **Documents.** In `ActivityPubDocuments.swift` add, beside `Create`:
   - `Update`: `@context`, `id` = `urls.post(post) + "#update-" +
     String(Int(post.updatedAt.timeIntervalSince1970))`, `type` "Update", `actor`, `to`
     `[ActivityPub.publicCollection]`, `cc` `[urls.followers]`, `object` = `Article(…,
     withContext: false)`. No `published` member. Same initializer shape as `Create`
     (`post:tags:siteName:urls:`).
   - `Delete`: `init(objectURL: String, urls: URLs, now: Date)`; `id` = `objectURL +
     "#delete-" + String(Int(now.timeIntervalSince1970))`, `type` "Delete", `actor`, `to`,
     `cc`, `object` = a nested `Tombstone { id: objectURL, type: "Tombstone" }`.
   Verify with the two goldens and `ActivityPubDocumentsTests`.

2. **`FediverseActor.followerInboxes(on:) -> [String]`.** Load `followers`, map each to
   its `sharedInboxURL` when not blank, else `inboxURL` when not blank, else drop it; remove
   repeats keeping first-seen order. `TODO(cumulus#515)`.

3. **`Post+Federatable.swift`.** Model it on `Post+Webhookable.swift`, with a header
   comment listing every call site and the D1/D2 differences.
   - `static let federationUpdateDelay: TimeInterval = 120` (Rails `UPDATE_DELAY`).
   - `var federatedDigest: String`: lowercase hex SHA-256 over `title`, `subtitle ?? ""`,
     `bodyPlain` and `visibility.rawValue`, each written as its UTF-8 byte count, `:`, then
     the bytes, so no two field lists collide. `SHA256` comes with `import Vapor`
     (`app/helpers/ViewerHash.swift` uses it).
   - `enum FederationAction: String, Codable, Sendable { case create, update, delete }`.
   - `func federationAction(from previous: Post) -> FederationAction?`, pure:
     - status changed: `.create` when now `.published`; `.delete` when `previous.status`
       was `.published`; else `nil`;
     - status unchanged: `.update` when `.published` and `federatedDigest !=
       previous.federatedDigest`; else `nil`.
   - `func federate(from previous: Post, now: Date = Date(), baseURL: BaseURL, on db:
     Database, queue: JobQueue) async throws`: return when the action is `nil`; then read
     `SiteSetting.first(on: db)` and return unless `activityPubEnabled` (the read happens
     only when something would be sent, so draft saves cost nothing); enqueue
     `FederatePostJob(action:postID:postURL:digest:)` with `postURL =
     ActivityPub.URLs(baseURL).post(self)`. Create and delete use `queue.enqueue(_:)`;
     update uses `queue.enqueue(_:at: now.addingTimeInterval(Self.federationUpdateDelay))`
     with `digest: federatedDigest`.
   - `func federateDeleted(baseURL:on:queue:)`: for a post just destroyed; return unless
     `status == .published` and federation is on; enqueue the delete.
   `previous` is the whole post as loaded, before the caller changed it: a struct copy.

4. **`FederatePostJob`.** `struct FederatePostJob: Job, Equatable { var action:
   Post.FederationAction; var postID: ObjectID; var postURL: String; var digest: String? }`.
   `perform`:
   1. return unless the stored site has `activityPubEnabled`;
   2. `.delete`: `ActivityPub.Delete(objectURL: postURL, urls:, now: job.now)`. The post is
      not read, so it works after the post is gone;
   3. otherwise `Post.live.where(\.id == postID).first(on: job.db)`; `nil` → return (a
      Create or Update for a post no longer live sends nothing);
   4. `.update`: return when `digest` is set and differs from `post.federatedDigest`;
   5. load the post's tags in `tagIDs` order (as `ActivityPub.CollectionsController.outbox`
      does) and build `Create` or `Update` with `siteName: site.name`, with context;
   6. `body = String(decoding: try ActivityPub.json(activity), as: UTF8.self)`; for each of
      `FediverseActor.followerInboxes(on: job.db)`,
      `job.queue.enqueue(DeliverActivityJob(inboxURL:body:))`.
   Use `ActivityPub.URLs(job.application.cumulus.baseURL)`. Register the job in
   `configure.swift` and extend the name pin in `PublishScheduledPostsJobTests`.

5. **Call sites.** In each, take `let before = post` right after the post is loaded and
   before anything is applied, and call federation after the existing webhook call:
   - `Admin.PostsController.update`: `post.federate(from: before, baseURL:
     req.application.cumulus.baseURL, on: req.db, queue: req.queue)`, after `emitWebhooks`
     and before `createVersionIfNeeded`. **Autosaves federate too** (that is what the
     two-minute delay is for); do not copy the webhook's `X-Prose-Autosave` exception.
   - `Admin.PostsController.destroy`: `federateDeleted` after `emitDeletedWebhook`.
   - `Admin.PostVersionsController.restore`: `federate(from: before, …)` after
     `emitWebhooks`.
   - `ApiV1.PostsController.update`: after `emitWebhooks`. `destroy`: `federateDeleted`.
     `statusChanged(_:from:_:)`: change its `from previous: Post.Status` parameter to the
     whole previous post (callers `publish`, `schedule`, `unpublish` pass `before`; the
     existing calls read `before.status`), then federate.
   - `PublishScheduledPostsJob`: `let before = post` inside the loop, then
     `post.federate(from: before, now: job.now, baseURL:
     job.application.cumulus.baseURL, on: job.db, queue: job.queue)` after `emitWebhooks`.
   - `Admin.PostsController.create`: after the insert, `post.federate(from: nil, ...)`
     — `.create` when the new post is `.published`, nothing otherwise (D2). Give
     `federationAction(from:)` an optional previous post for this.
   - `ApiV1.PostsController.create`: no call; one comment line (the API creates drafts
     only).
   Checked at 85ae266: there is no other writer of `status`, `title`, `subtitle`, the body
   or `visibility`. The `updateAll` calls on posts (loves count, category nullify, list
   pull, featured image, tags, the mail claim) touch no federated field, #466's AI chat
   does not write posts, and MCP is not ported (`TODO(#464)` in the header comment, as the
   webhook file has).
   In async actions use plain `catch` with a rethrow, never a typed-throws `catch .case`:
   Swift 6.2 release builds crash on it and `bin/demo-m1` is a release build.

6. **README.** Rewrite the "Not federated yet" sentence into a paragraph: what sends a
   Create, an Update (two minutes after the last change to the title, subtitle, body or
   visibility) and a Delete; one POST per distinct inbox, shared inbox preferred; five
   attempts; gated posts send a teaser only; posts published before federation was turned
   on are not sent. Add D1 and D2 to the differences list.

7. **Gates** (Test Strategy), then the prose-swift PR. Then the cumulus ledger PR: tick
   #474 with the prose-swift PR number and "Mastodon manual check pending a public https
   host (#477)"; `Closes #474`; `bin/check` there takes the docs-only fast path, and the PR
   body says so.

## Test Strategy

Swift Testing, real MongoDB, no remote server: every delivery goes to a `FediverseStub` on
loopback. Each new Mongo suite is `@Suite("…", .serialized, .enabled("MongoDB unreachable
(CUMULUS_TEST_MONGO_URL)") { await TestDatabase.isReachable() }, .testDatabases)` (the pin
`everyMongoSuiteIsScoped` fails without the trait) and has its own database name in
`InboxTestSupport`, via `InboxTestSupport.with(database:federation:)`.

Clock facts the tests rely on (ADR 0047, ADR 0080): `performEnqueued(at:)` runs what is
claimable at the instant, including jobs those jobs enqueue, which are stamped with that
instant; a job enqueued `at:` a later instant is left alone; a throwing job is rethrown
after the drain. `Post.live` compares with the wall clock, not the drain instant, so test
posts are published in the past. Instants are whole milliseconds, as
`DeliverActivityJobTests.start()` makes them.

**`PostFederationTests`** (triggers; read `queue.enqueued(FederatePostJob.self)`):

- admin save that publishes a draft → one job `.create` with the post's id and
  `http://prose.test/posts/<slug>`; a second identical save → still one;
- `PublishScheduledPostsJob` drained for a due scheduled post → the post is published and
  a Create is delivered to the stub (the drain runs the fan-out too);
- admin save that makes a published post a draft, and one that makes it scheduled → `.delete`;
- admin destroy of a published post → `.delete`; of a draft → nothing;
- parameterized over title, subtitle, body and visibility: an admin save of a published
  post changing that field → one `.update` whose `digest` is the saved post's; an autosave
  (JSON `Accept`, `X-Prose-Autosave`) does the same;
- a save changing only a tag, and one changing only `featured` → nothing;
- a draft's title change → nothing; a draft → scheduled → nothing; a save that publishes
  and retitles at once → one `.create`, no `.update`;
- admin `create` as published → one `.create` (D2); `create` as draft or scheduled →
  nothing;
- version restore on a published post → `.update`;
- REST API: `publish` → `.create`, `unpublish` → `.delete`, `update` with a new title →
  `.update`, `destroy` of a published post → `.delete`;
- federation off (`federation: false`): publish, edit, unpublish and destroy enqueue no
  `FederatePostJob`;
- pure cases for `federationAction(from:)` covering the table in step 3, and
  `federatedDigest` (a `nil` and an empty subtitle are equal; moving text between title
  and subtitle changes it).

Use `WebhookEventsTests.save` as the model for driving the edit form (`AdminBrowser`,
`AdminPostsTests.submitted`).

**`FederatePostJobTests`** (the job and the fan-out):

- fan-out: followers A (inbox only), B and C (same shared inbox), D (blank inbox and no
  shared inbox) → a Create enqueues exactly two `DeliverActivityJob`s, for A's inbox and
  the shared inbox; drained, the stub got one POST at each;
- the delivered request verifies with `ActivityPub.HTTPSignature.Verifier` against
  `ActivityPubTestKeys.site`'s public key at the drain instant, has `Content-Type:
  application/activity+json`, and its body parses to `type` "Create" with `object.id` the
  post URL;
- **the two-minute delay, with a clock:** `post.federate(from:now: t0, …)` after a title
  change; drain at `t0 + 119.999 s` → nothing POSTed and the job still enqueued; drain at
  `t0 + 120 s` → one Update;
- **coalescing:** three title changes with `now` `t0`, `t0 + 30`, `t0 + 60`; drain at
  `t0 + 120` → nothing POSTed; drain at `t0 + 180` → exactly one POST, an Update whose
  `object.name` is the third title, and no job left;
- an Update whose post's body changed after it was enqueued (saved without calling
  `federate`) → nothing; an Update followed by a tag-only save → still sent (D1, pinned);
- Create and Update for a post made a draft, or deleted, before the drain → nothing sent;
- Delete for a post already destroyed → one POST, `type` "Delete", `object` exactly
  `{"id": <post url>, "type": "Tombstone"}`, `id` ending `#delete-<drain instant seconds>`;
- a members-only post's Create: `object.content` holds `seoDescription` and the link, and
  does not contain the body text; switching a public post to members-only sends an Update
  whose content has no body text;
- federation turned off after the job was enqueued (save the site with it off, then drain)
  → no `DeliverActivityJob`, nothing POSTed;
- one end-to-end 410: a Create fanned out to an inbox answering 410 unfollows its
  followers. The rest of the delivery matrix (400/403/404, 429/5xx, five attempts) stays
  in `DeliverActivityJobTests`, which already covers it; do not duplicate it.

**`ActivityPubDocumentsTests`**: `Update` and `Delete` equal `update.json` and
`delete.json` through `ActivityPubGolden.expect`; `Update` has no `published` key.

**Existing tests that change, and why that is not a regression:**
`PublishScheduledPostsJobTests.theJobIsScheduled` gains one job name (a new registered
job). `DeliverActivityJobTests` calls the lifted `follower` helper. No other test should
change: suites whose site has federation on (the ActivityPub ones) do not write posts
through the admin or API today, and every other suite's site has it off or absent, where
`federate` enqueues nothing. If a suite does fail on an unexpected `FederatePostJob`, that
is a finding to report, not an assertion to loosen.

**Gates, all stated in the prose-swift PR body:**

- `bin/check` in `../prose-swift-474` on macOS (lint, build with tests, tests, Mongo up);
- Linux: `bin/linux-check --app ../prose-swift-474` from the cumulus checkout
  (`swift:6.2-noble`);
- `bin/demo-m1` (release build).

**Manual check (deferred, D4):** not run. Recorded as pending #477 in both PR bodies and on
the ledger line.

## Non-Goals

- Changing `DeliverActivityJob`, `ActivityPub.Client`, the signer or the verifier,
  including making 4xx throw an `UnretryableError`.
- Federating pages, comments, likes or boosts; backfilling posts published before
  federation was enabled; sending anything when federation is switched on or off.
- A Create for a scheduled post at the moment its time passes rather than when the job
  flips it.
- Changing webhooks to fire for a post created as published (D2 applies to federation only).
- Handling a slug change of a published post (Rails sends the Update or Delete under the
  new URL and never retracts the old one; the port does the same).
- A `federatedAt` field, a stored activity log, an admin view of deliveries, or any new
  model, index, route, seed or setting.
- Framework work: after-write hooks, a projection read (#515), a queue "replace pending
  job" API. If one seems needed, stop and file it; do not work around it in prose-swift.
- Refactoring webhooks, notifications and federation into one "after post write" call.
  Three calls per site is the house pattern; suggest a follow-up issue if it grows.
- Adding federation to `Post+Destroy.swift` itself: the callers do it, as for webhooks.
- MCP write paths (#464 adds its own calls when it lands).
- Editing any accepted ADR.

## Risks

- **D1 changes an acceptance criterion's literal meaning** (owner accepted the digest rule,
  2026-12-17). Name it at the top of the PR.
- **Duplicate activities.** A double-submitted publish, or a retried fan-out, sends the
  same Create twice; the id is stable, so receivers drop it. Not guarded.
- **Republishing.** Unpublish sends a Delete; publishing again sends a Create with the
  same object id, which servers that keep tombstones (Mastodon) may ignore. Rails behaves
  the same. Note it in the README; do not solve it.
- **A failed enqueue after a successful save** answers 500 with the post saved, as the
  webhook call already can.
- **Seeded published posts** keep the `bodyPlain` they were seeded with until first saved,
  so the first save of one can send an Update for an unchanged body. Harmless.
- **Large follower lists**: one insert per inbox, each `DeliverActivityJob` holding the
  whole activity text, as in Rails.
- **Shared lines** with concurrent ports: the `jobs` array in `configure.swift` and the
  job-name pin. Expect a rebase conflict; resolve by keeping both entries.
- **`ApiTestSupport` and `AdminBrowser` on a federation-on database** were not tried.
  If the API helper cannot run there, the API call sites are still covered at the model
  level, but one route-level test per site is the aim.
- **Release build**: typed-throws `catch .case` in async code crashes on Swift 6.2.
- **The manual Mastodon check stays open** past the PR; the issue closes with it pending,
  as #473 did.

## Complexity Assessment

medium — delivery, signing, the Article and the test harness exist from #473, so this is
two small documents, one job, one model extension and seven call sites; the care is in the
coalescing rule (D1) and in clock-driven tests, not in volume.

## Amendment after review (owner, 2026-12-18)

The review of prose-swift#73 (head 1141097) found nothing blocking. The owner chose two fixes:

- **R1. Gated-post teaser, said and tested.** A members-only or paid post's Article carries
  `seoDescription` and a link: the meta description, else the subtitle, else the first 155
  characters of the plain body (Rails `post.rb:30`, `article_serializer.rb:31-40`). The
  criterion "carries no body text" is read as "never the full body". Reword the README's
  Fediverse paragraph (`README.md` ~line 802, "never its body") to say this exactly. In
  `FederatePostJobTests`, add one gated case with no `metaDescription` and no `subtitle`, a
  body longer than 155 characters: assert `object.content` holds at most the 155-character
  truncation and not the text after it. No production code change.
- **R2. Note on cumulus#515.** Comment on cumulus#515 naming
  `FediverseActor.followerInboxes(on:)` (prose-swift#73) as a caller that loads whole
  documents where a projection would do. The comment is posted from the orchestrating session.

Re-gate after R1: macOS `bin/check`, Linux (now `swift:6.4-noble` per cumulus#599), `bin/demo-m1`.

## Amendment: integrate with #464 (MCP) after it merged (2026-12-18)

Owner's merge order: #452, then #464, then #474. #464 (prose-swift#76, 3ec6e68) moved the
REST API's post writes into shared operations in `app/controllers/api/ApiV1+Operations.swift`
(`createPost`, `updatePost`, `destroyPost`, `publishPost`, `schedulePost`, `unpublishPost`,
private `statusChanged`), called by both `ApiPostsController` and the MCP tools in
`app/services/mcp/McpTool+Posts.swift`.

- **I1. Bring master in by merge, not rebase.** Merge `origin/master` (3ec6e68) into
  `issue-474-ap-federation`; force pushes are not allowed here. The one conflict is in
  `ApiPostsController.swift`: keep master's thin controller, which calls `ApiV1.*`.
- **I2. Federation moves into the operations**, beside the existing webhook and mail calls,
  with the same arguments it had in the controller: `updatePost` → `federate(from: before)`,
  `destroyPost` → `federateDeleted`, `statusChanged` → `federate(from: previous post)`. That
  means `statusChanged` takes the whole previous `Post`, as the #474 branch already had it.
  `createPost` federates only if a create can produce a published post. Check master: if
  the MCP `create_post` tool can create a published post, call `federate(from: nil)` as
  the admin does (D2); if both callers create drafts only, add a comment saying so.
  `ApiPostsController` keeps no federation calls of its own. MCP `set_featured_image`
  needs no call, since the featured image is not a federated field (D1).
- **I3. Tests.** The REST federation test from #474 must still pass unchanged. Add one MCP
  test: an MCP `publish_post` call on a draft enqueues exactly one `.create`
  `FederatePostJob`. Follow the MCP test suites' existing harness. The test carries
  `.testDatabases`.
- Re-gate all three on the merged head. cumulus#595 also takes a merge of master, not a
  rebase.
