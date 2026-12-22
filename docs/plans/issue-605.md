# Issue #605: Port: re-fetch X/YouTube embeds whose oEmbed fetch came back empty

Planned 2026-12-18 against cumulus `origin/master` `f3f1e5af`, prose-swift
`origin/master` `37de3cc` (worktree
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-605`, branch
`issue-605-608`) and the Rails source at
`/Users/nwwatson/Projects/full-stack-vapor/prose-rails` (`c176ff7`).
Everything below was read from source. Nothing was built or run; the four
points that still need a probe are listed under Risks and are the first
step of the work.

## Where the work happens

- **The code** is written in the prose-swift worktree above. Paths starting
  `app/`, `Tests/` or `README.md` are in it. It builds against the shared
  cumulus checkout `../cumulus` (on `master`); the implementer never moves
  that checkout.
- **The cumulus side** is this plan and one ledger tick. Nothing changes
  under cumulus `Sources/` or `Tests/`.
- Rails paths are relative to `prose-rails/`.

## Understanding

### The issue's premise is wrong in one place. Read this first.

The issue assumes an embed record is read when a post is rendered, so that
replacing an empty record makes the post show the embed. **In the port no
render path reads an embed record.** Until the rich-text editor (#255)
lands, the embed is HTML inserted into the post body at paste time:

- `Admin.XPostsController.create` and `Admin.YoutubeVideosController.create`
  answer `{html}`, the component's markup
  (`app/controllers/admin/XPostsController.swift`,
  `YoutubeVideosController.swift`).
- `app/javascript/controllers/paste_embed_controller.js` writes that HTML
  into the `<textarea name="bodyHTML">`.
- The only reader of `XPost` and `YouTubeVideo` is `findOrCreate`, called
  by those two actions. `ProseAttachments` expands only `blob` elements
  (`app/views/rich_text/ProseAttachments.swift`).

So for an X post whose lookup failed, the post body itself holds

```html
<div class="x-post-embed"><blockquote><a href="https://x.com/a/status/1">https://x.com/a/status/1</a></blockquote></div>
```

and replacing the `x_posts` record changes nothing a reader sees. Two
consequences:

1. A retry "when the record is read" would, as the code stands, only run
   when an author pastes the same link again.
2. Acceptance criterion 2 ("the post renders the embed") needs a step the
   issue does not name: the post page has to recognise that fallback block
   in the body and print the stored embed in its place.

**YouTube is different.** An empty `YouTubeVideo` (no title, author or
thumbnail) still gives a working iframe; the only trace is
`title="YouTube video"`. A post with a YouTube embed already "renders the
embed" whatever the record holds.

### The interpretation this plan is written against

The owner should confirm this before the build; it is a judgement, not a
reading of the issue.

- **Both models** gain an attempt time and retry an empty record on the
  read that exists today: a paste of the same link, once the interval has
  passed. The fetch is inline, because the author is waiting for the
  answer. This part survives #255 unchanged.
- **The public post page** (`GET /posts/<slug>`) recognises X fallback
  blocks in the body, prints the stored embed for any whose record is now
  filled, and for an empty record that is due it records the attempt and
  enqueues a job that re-fetches it. This is what meets criterion 2 for a
  post already written. It is X only.
- **YouTube bodies are not rewritten.** The baked `title="YouTube video"`
  stays until the link is pasted again or #255 arrives.

If the owner would rather wait for #255 for the render half, strike steps
5 to 7 and the tests named for them; criterion 2's "the post renders the
embed" is then met only for a link pasted again, and the issue should say
so. The body scanner (step 5) is the one piece #255 replaces: after #255
an `x_post` attachment is expanded from its record on every render.

### What "empty" and "due" mean

- `XPost` is empty when `embedHTML == nil` (the fallback link is what the
  component prints then, `app/views/components/x_post_embed.html`).
- `YouTubeVideo` is empty when `title`, `authorName` and `thumbnailURL`
  are all `nil` (what `AdminEmbedsTests.youTubeFailureStoresEmpty` pins).
- A record is due at `now` when it is empty and
  `(fetchAttemptedAt ?? createdAt) + OEmbed.retryInterval <= now`. A record
  stored before this change has no `fetchAttemptedAt`; its creation was
  its one attempt. That is the "normal retry" the issue's Out of scope
  allows for existing records, with no back-fill.
- `OEmbed.retryInterval` is one hour. Reason: a provider outage or a rate
  limit window (X's are 15 minutes) clears inside it, and a dead link that
  is viewed costs at most 24 requests a day. One constant, no backoff.

## Milestone

M5 (#22, Prose parity). The Prose need: authors paste X and YouTube links
into posts as ordinary writing (#452, prose-swift#74), and a provider that
was down for a minute should not leave a plain link in the post for good.

## Rails Analogue

Read from source; Prose does not retry, and does not cache failures as
such: it stores the failed record permanently.

- `app/models/concerns/oembed_attachable.rb:9-17`: `find_or_create_by(url:)`
  with a block. The block (fetch and `apply_oembed`) runs only for a new
  record. A found record, empty or not, is returned as it is.
- `app/services/oembed_fetcher.rb:19-22`: any error is logged and becomes
  `{}`, so the new record is saved with every oEmbed field `nil`.
- `db/structure.sql:116-118`: `x_posts` and `youtube_videos` have no
  attempt or fetched-at column, only `created_at` and `updated_at`.
- `app/jobs/` has no job that touches either model, and
  `config/recurring.yml` and `lib/` name neither.
- Prose renders the embed from the record on every page view
  (`app/views/x_posts/_x_post.html.erb` through Action Text), so a record
  fixed by hand would show at once. Nothing in Prose fixes one.

**Deliberate divergence, pulled by the issue:** the port retries an empty
record after `OEmbed.retryInterval`. Prose's behaviour is the defect the
issue describes (and with `publish.twitter.com` now redirecting, every X
embed Prose makes is stored empty; see `docs/plans/issue-452.md`, item 1).
The README records the difference.

## The API choice: on-read retry, with the page's fetch run by a job

**Recommendation: retry on read, at the two reads. A paste fetches inline;
the post page enqueues a job.**

| Option | Verdict |
|---|---|
| Retry inline wherever the record is read, the post page included | Rejected for the page. A public page view would wait on a third party, up to the 5 s timeout, once per interval per dead link while the provider is down. |
| A recurring job that sweeps every empty record | Rejected. It asks providers about links no post shows any more, forever, so it needs an age cap the issue does not ask for; and criterion 1 says "on a later request". |
| **Read-triggered: inline on paste, a one-off job from the post page** | Chosen. Only links somebody is looking at are fetched; a reader never waits; the author, who is waiting for `{html}` anyway, gets the fresh answer in the same request. |

The attempt time is written **before** the fetch, as a compare-and-set
(the "claim"). That gives three things at once: two requests that see the
same due record make one fetch; a re-fetch that comes back empty has
already recorded its attempt (criterion 3); and a job that is lost costs
one interval, not a retry storm.

App-side code an implementer writes (names are this plan's; the shapes are
what matters):

```swift
// app/services/OEmbed.swift
/// How long an empty record waits before its provider is asked again.
static let retryInterval: TimeInterval = 3600

// app/models/XPost.swift (YouTubeVideo mirrors it)
var fetchAttemptedAt: Date?
var isEmpty: Bool { embedHTML == nil }
func isRetryDue(now: Date) -> Bool
/// Moves `fetchAttemptedAt` from the value this copy holds to `now`;
/// `false` when another request got there first or the record was filled.
func claimRetry(now: Date, on db: Database) async throws -> Bool
/// Asks the provider and stores what it gave; answers the record as it is
/// now. An empty answer changes nothing more: the claim holds the time.
func refetched(client: any Client, logger: Logger, on db: Database) async throws -> XPost
static func findOrCreate(
    from input: String, client: any Client, logger: Logger, now: Date = Date(), on db: Database
) async throws -> XPost?

// app/jobs/RefetchXPostJob.swift
struct RefetchXPostJob: Job, Equatable { var xPostID: ObjectID }

// app/views/rich_text/XPostFallbacks.swift
enum XPostFallbacks {
    static func urls(in body: SafeHTML) -> [String]
    static func resolved(_ body: SafeHTML, now: Date, on db: Database, queue: JobQueue, logger: Logger) async -> SafeHTML
}
```

The injected clock is the house idiom: a `now: Date` parameter
(`FediverseActor.isStale(now:)`, `Webhook.recordDeliveryResult(now:)`), and
`job.now` / `queue.performEnqueued(at:)` for the job. There is no
request-level clock in the app and none is added; the two controllers call
with `Date()`.

## ADR Coverage

No new app-developer-facing API in cumulus and no new dependency. The work
uses, as written:

- ADR 0040 (queue): one job type, registered in `app.cumulus.queue.jobs`.
- ADR 0046 (`updateAll`): the compare-and-set claim.
- ADR 0075 decisions 3 and 6 and ADR 0031: `HTMLSanitizer.oEmbed` cleans a
  provider's HTML once when it is stored; `HTMLSanitizer.post` is the only
  thing that makes a body `SafeHTML`.
- Vapor's `Client` behind `req.client` / `job.application.client`.

**No framework gap was found.** If one of the Risks' probes fails (the
predicate spelling in particular), that is a cumulus issue to file and fix
in cumulus, not to work around in the app; stop and report it.

## Files to Touch

prose-swift:

- `app/services/OEmbed.swift` — add `retryInterval`; correct the doc
  comment.
- `app/models/XPost.swift` — add `fetchAttemptedAt: Date?` (after
  `authorUsername`), `isEmpty`, `isRetryDue(now:)`, `claimRetry`,
  `refetched`; `init(url:answer:now:)` sets `fetchAttemptedAt` to `now`;
  `findOrCreate` gains `now:` and retries a found record that is due and
  claimed; the type's doc comment stops saying "never retried, as in
  Prose".
- `app/models/YouTubeVideo.swift` — the same, with `isEmpty` over `title`,
  `authorName` and `thumbnailURL`.
- `app/jobs/RefetchXPostJob.swift` — new. Loads the post by id, returns if
  it is missing or no longer empty, else calls `refetched` with
  `job.application.client` and `job.logger`. `maxAttempts` is 1: the next
  view after the interval is the retry.
- `app/config/configure.swift` — add `RefetchXPostJob.self` to
  `app.cumulus.queue.jobs`.
- `app/views/rich_text/XPostFallbacks.swift` — new. Finds fallback blocks,
  loads their records, claims and enqueues for the due ones, substitutes
  `XPostEmbed` for the filled ones and re-cleans the result.
- `app/controllers/PostsController.swift` — in `show`, when `canView`,
  resolve the body before `ProseAttachments.load` and render with it.
- `app/controllers/admin/XPostsController.swift`,
  `app/controllers/admin/YoutubeVideosController.swift` — doc comments
  only, if they describe the lookup as once-only (the calls compile
  unchanged, `now:` has a default).
- `Tests/AppTests/Support/EmbedsTestDatabase.swift` — empty the queue
  (`app.cumulus.queue.reset()`), as `CommentsTestDatabase` does.
- `Tests/AppTests/AdminEmbedsTests.swift` — rename the two "no retry"
  tests; nothing they assert changes.
- `Tests/AppTests/EmbedRetryTests.swift` — new, an `extension
  AdminEmbedsTests` (same suite, so the same serialized database).
- `Tests/AppTests/EmbedComponentsTests.swift` — the no-database pins for
  `XPostFallbacks` and `isRetryDue`.
- `README.md` — the "Paste embeds" section.

cumulus:

- `docs/issues/m5/README.md` — tick the `#605` box (line 444 today) with
  the prose-swift PR number.

Checked and **not** touched: no migration (an optional field is an absent
key, ADR 0046, so stored records decode); no new index (the page's lookup
uses the unique `url` index), so `ModelDeclarationTests` is unchanged; no
new collection, so the `seeded:` lines in `SeedsTests` and `bin/demo-m1`
are unchanged; no new route, so the route-table pin in `AdminPostsTests`
is unchanged; `PostsShow`'s signature is unchanged.

## Order of Operations

1. **Probe first (Risks 1 to 4).** In `EmbedComponentsTests`, write the
   pins that the rest depends on and run them before anything else:
   `HTMLSanitizer.post.sanitize(fallback).value == fallback` for the
   component's fallback markup, and that sanitizing an already-stored body
   (a heading with an `id`, a `blob` attachment element, a YouTube iframe,
   the fallback block) returns it byte for byte. If either fails, stop and
   report: step 5's matching and re-cleaning are built on both.
2. **`OEmbed.retryInterval`.**
3. **`XPost`.** Add the field and the four members. `claimRetry` is

   ```swift
   try await XPost.where(\.id == id, \.embedHTML == nil, \.fetchAttemptedAt == fetchAttemptedAt)
       .updateAll(.set(\.fetchAttemptedAt, to: now), on: db) == 1
   ```

   (a `nil` value queries `null`, which matches an absent key).
   `refetched` fetches `endpoint(for: url)` with `OEmbed.fetch`, applies
   the answer exactly as `init(url:answer:now:)` does (pull that mapping
   into one private function both use, so the cleaning by
   `HTMLSanitizer.oEmbed` cannot drift), and saves only when the record is
   no longer empty. In `findOrCreate`, a found record that
   `isRetryDue(now:)` and wins `claimRetry` answers `refetched(...)`; any
   other found record is answered as today, with no request. The URL is
   never re-derived: the endpoint is built from the stored `url`, which
   passed `normalizedURL` when it was stored.
4. **`YouTubeVideo`.** The same four members and the same `findOrCreate`
   change. Verifiable with the paste tests alone.
5. **`XPostFallbacks`.**
   - `urls(in:)`: return at once unless the body contains
     `<div class="x-post-embed"><blockquote><a href="`. Otherwise match the
     whole block the component writes,
     `<div class="x-post-embed"><blockquote><a href="H">T</a></blockquote></div>`,
     capturing `H` and `T` separately (no backreference) and keeping a
     match only when `H == T`, `H` holds no `&`, and
     `XPost.normalizedURL(H) == H`. That last test is #452's host check,
     reused unchanged: `http(s)` only, host exactly `x.com`, and `\`,
     whitespace and control characters refused before parsing.
   - `resolved`: load `XPost.where(.in(\.url, urls))`. It only finds; it
     never creates a record. For each empty record that is due and wins
     `claimRetry`, enqueue `RefetchXPostJob`. Replace each block whose
     record is filled with `XPostEmbed(xPost:).renderedHTML()`. If nothing
     was replaced, return the body value untouched. If something was,
     return `HTMLSanitizer.post.sanitize(replaced)`: the result is
     `SafeHTML` because the post policy made it so, not because the splice
     is trusted. Do not use `SafeHTML(trusted:)` here.
   - Any thrown error is logged as one warning and the stored body is
     returned: the embed is decoration, and the page must still answer
     (the rule `PostView.record` follows).
6. **`RefetchXPostJob`** and its registration.
7. **`PostsController.show`.** After `canView` is known and only when it
   is true, `let body = await XPostFallbacks.resolved(post.bodyHTML, now:
   Date(), on: db, queue: request.queue, logger: request.logger)`; load
   the attachments for `body`; render a copy of `post` whose `bodyHTML` is
   `body`. `PostView.record` and everything else keep the stored post. A
   post the viewer may not read is never scanned.
8. **Tests** (below), then the two renames in `AdminEmbedsTests`.
9. **README**, then `bin/check` in prose-swift. State the result in the PR
   body. No `bin/linux-check` need is foreseen (no new path, no Glibc
   call); run it if the regex is written with anything beyond a plain
   literal.
10. **cumulus**: tick `#605` in `docs/issues/m5/README.md` in a docs-only
    PR (the `bin/check` fast path applies; say so).

## Test Strategy

Swift Testing throughout; Mongo suites keep the
`.enabled("MongoDB unreachable …") { await TestDatabase.isReachable() }`
trait, so they skip cleanly. Every Mongo test runs inside
`EmbedsTestDatabase.withApp` / `withSignedIn`, whose `StubClient` is
installed behind `app.client` and `req.client` with an empty queue: an
unanswered request fails with `StubClient.Unanswered` and is still
recorded, so **no test can reach a provider** (criterion 4), and every
test asserts `stub.requests.count`.

Dates in these tests are whole seconds (BSON keeps milliseconds; the claim
compares the stored value). Records under test are read back from the
database before `claimRetry` is called on them.

**`EmbedRetryTests.swift`, `extension AdminEmbedsTests`** (Mongo):

- `xRetriedAfterInterval` — `findOrCreate` at `t0` with a failing stub
  stores the record empty with `fetchAttemptedAt == t0`. At
  `t0 + interval - 1 s`: no request, record unchanged. At `t0 + interval`
  with the `x_post` fixture queued: one more request, to
  `XPost.endpoint(for:)` on `publish.x.com`; the stored `embedHTML` equals
  `HTMLSanitizer.oEmbed.sanitize(raw)`; `XPost.count == 1`. (Criteria 1
  and 2, first half.)
- `xEmptyAgainRecordsAttempt` — the retry at `t0 + interval` fails again:
  the record is still empty, `fetchAttemptedAt == t0 + interval`, and a
  call one second later makes no request. A call at `t0 + 2 × interval`
  makes one. (Criterion 3.)
- `youTubeRetried…` — the same pair for `YouTubeVideo`, with the title,
  author and thumbnail filled by the retry.
- `recordWithoutAttemptTimeUsesCreatedAt` — a document inserted with no
  `fetchAttemptedAt` key (a record from before this change) is not
  retried before `createdAt + interval` and is retried at it.
- `filledRecordNeverRefetched` — a filled record with an old attempt time:
  no request, whatever `now` is.
- `claimIsWonOnce` — two copies of one due record: the first `claimRetry`
  is `true`, the second `false`; a filled record's claim is `false`.
- `hostileRetryAnswerCleaned` — the retry is answered with
  `EmbedComponentsTests.hostile`: nothing stored or rendered holds
  `<script`, `on*`, `data-conversation`, `style` or `javascript:`.
- `pasteRetriesThroughTheRoute` — a stored empty record whose
  `fetchAttemptedAt` is two hours ago; `POST /admin/x_posts` with the
  fixture queued answers `{html}` holding
  `<blockquote class="twitter-tweet">` and makes one request. The same
  paste again makes none.
- `pageEnqueuesAndThenRenders` — a live post (inserted with
  `Fixtures.post`, so no publish jobs are queued) whose body is the
  fallback block, and its empty record two hours old. `GET /posts/<slug>`
  shows the fallback link, makes **no** request, sets `fetchAttemptedAt`,
  and `queue.enqueued(RefetchXPostJob.self)` holds one job. A second GET
  enqueues nothing more. `queue.performEnqueued(at:)` with the fixture
  queued makes one request. A third GET shows
  `<div class="x-post-embed"><blockquote class="twitter-tweet">` inside
  the `x-post-widget` container, and the stored `post.bodyHTML` is
  unchanged. (Criterion 2, second half.)
- `pageBeforeIntervalDoesNothing` — the record is one minute old: no job,
  no request, the fallback is shown.
- `jobThatComesBackEmpty` — the job runs against a failing stub: the
  record stays empty, the page still shows the link, and the next GET
  inside the interval enqueues nothing.
- `pageNeverCreatesARecord` — a body holding a fallback block for an
  `x.com` URL with no stored record: `XPost.count` stays 0, no job, no
  request.
- `gatedBodyIsNotScanned` — a members-only post viewed signed out: no job
  and no claim.

**`EmbedComponentsTests`** (no database):

- the two step-1 pins;
- `XPostFallbacks.urls(in:)` for: the exact block; two blocks; a block
  whose link text differs from its `href`; a block for
  `https://evil.example/a`, for `javascript:alert(1)` and for
  `https://evil.example\@x.com/a` (all ignored); the block's text escaped
  inside `<pre><code>` (ignored); a filled embed (ignored);
- a body with a filled record's block replaced passes
  `HTMLSanitizer.post.removals(in:)` with nothing removed, and a body with
  no block comes back as the same value;
- `isRetryDue(now:)` at the boundary, for both models.

**Existing tests that change, and why that is not a regression:**
`youTubeFailureStoresEmpty` and `xFailureStoresEmpty` are titled "…; no
retry". They re-paste at once, which stays request-free inside the
interval, so their assertions hold; only the titles change, to "…; no
retry before the interval". No golden and no byte pin moves.

## Overlap with #608

**No shared source file, and no shared body-rendering code.** #608 passes
`ProseAttachments` into three consumers that print a body
(`app/helpers/PostJSON.swift`,
`app/services/activitypub/ActivityPubDocuments.swift`,
`app/views/admin/newsletters/show.html` and their controllers). This plan
does not touch those files, `ProseAttachments`, `RichText` or `BlobFigure`.
Its one render-path edit is `PostsController.show`, which #608 does not
change, and its new scanner is a separate file in `app/views/rich_text/`.

The only file both edit is `README.md`, in different sections ("Paste
embeds" here; the API and ActivityPub sections there).

There is one design contact to keep in mind, not a conflict: this plan
resolves X fallbacks on the public post page only. The API's
`content_html`, ActivityPub and the feed keep printing the stored body, so
after #608 they show images expanded and an X fallback still as a link.
That is a Non-Goal here.

**Verdict: two PRs** (or two commits that can be reviewed apart, if the
shared `issue-605-608` branch is kept). The review concerns differ:
outbound requests and what reaches the page here, storage exposure there.
Either order merges cleanly.

## Non-Goals

- **No rewrite of a stored post body.** A background write to `bodyHTML`
  would be undone by an open editor's next autosave, and it moves
  `updatedAt`, the plain text and whatever a save triggers. The page
  substitutes at render; the stored body is the author's.
- **No YouTube title rewrite** in a rendered body, and no page-triggered
  YouTube re-fetch. The video plays; the title follows on a re-paste.
- **No resolving of X fallbacks in the feed, the API's `content_html`,
  MCP, ActivityPub, the admin preview, exports or mail.** Suggest a
  follow-up issue only if the owner wants it before #255, which makes it
  unnecessary.
- **No recurring sweep, no backoff, no retry cap, no admin "refresh"
  button, no setting for the interval.**
- **No change to `XPost.normalizedURL`, `YouTubeVideo.videoID(from:)`,
  `HTMLSanitizer.oEmbed`, `HTMLSanitizer.post`, the endpoints, the 5 s
  timeout or `OEmbed.fetch`.** The host checks from #452 are reused, never
  loosened.
- **No shared protocol over the two models.** They already duplicate
  `findOrCreate`; a protocol for two conformers is a refactor the issue
  does not need.
- **No back-fill or migration** of stored records, and no new index.
- **No request-level clock** in the app or in cumulus.
- **No re-fetch of a filled record** (a deleted tweet keeps its stored
  blockquote, as in Prose).
- **No `action-text-attachment` kinds for embeds.** That is #255.
- Do not file the X `javascript:` fallback finding anywhere public; it is
  already handled in the port by `normalizedURL`.

## Risks

Unprobed points, in the order step 1 settles them:

1. **The fallback block's bytes after a save.** `answersSurviveASave` pins
   only that the sanitizer removes nothing from it, not that the output is
   byte-identical. The scanner matches the stored form. If the sanitizer
   re-serializes it differently, match that form instead and pin it.
2. **Re-cleaning a stored body.** `resolved` runs `HTMLSanitizer.post` on
   a body that was already cleaned and then given heading `id`s by the
   table of contents (`app/helpers/TocExtractor.swift`). The allowlist
   keeps `id` on `h2` to `h4`
   (`Sources/CumulusView/Sanitizer/SanitizerAllowlist.swift:197-199`), but
   idempotence on a full body is not pinned anywhere I found. If the
   second pass changes anything outside the replaced block, stop and
   report rather than switching to `SafeHTML(trusted:)`.
3. **Predicate spellings.** `\.embedHTML == nil` on a `SafeHTML?` field
   and `\.fetchAttemptedAt == <Date?>` have not been compiled. The
   precedent is `FediverseActor.where(\.id == id, \.followedAt == nil)
   .updateAll(.set(\.followedAt, to: now), …)`. If the optional-value form
   does not compile, branch on `nil` in app code. If no spelling can
   express it, that is a cumulus gap: stop and file it.
4. **Regex.** Swift's default `\b` is not ASCII word-boundary and
   lookbehind is unsupported on 6.4; the pattern above needs neither.
   Check it by running the `urls(in:)` tests, not by eye.

Others:

- **Date precision.** A record created in this process holds a
  sub-millisecond `Date`; the stored one is milliseconds. `claimRetry` on
  an in-memory copy that was never read back would lose its own claim.
  `findOrCreate` only claims records it has just read, and the job loads
  by id, so the code is safe; tests must follow the same rule.
- **A public GET now writes and enqueues.** At most once per link per
  interval, and only for a link a signed-in writer stored. The claim
  happens before the enqueue, so concurrent readers queue one job.
- **A lost job** (worker down, queue reset) costs one interval.
- **`save` in `refetched`** replaces the whole document. The claim makes
  it the only writer for that record in the window; nothing else updates
  these collections.
- **Other suites.** `EmbedsTestDatabase` is the only writer of its
  database; the new tests join the existing suite for that reason. Adding
  `queue.reset()` there must not disturb `publicPage`, which publishes
  through the admin and so queues the publish jobs.
- **#255.** When embeds become attachments, `XPostFallbacks` is deleted
  and `ProseAttachments.load` calls `isRetryDue` / `claimRetry` itself.
  Keep the scanner in its one file so that removal is clean.

## Complexity Assessment

**medium — agreed, at the upper end.** The model half (field, due rule,
claim, inline retry on paste) is small and mirrors existing patterns. What
keeps it from low is the part the issue did not foresee: a body scanner
with a security-relevant match, a job, and a public page that now writes.
If the owner strikes the render half (steps 5 to 7), it is low.

## Owner Decisions (2026-12-18)

- Scope: the full plan (paste re-fetch, public-page fallback swap, `RefetchXPostJob`), not the paste-only fallback.

## Review Amendments (2026-12-21, owner-approved)

From the review of nwwatson/prose-swift#86. Nothing blocked; N1–N6 are fixed before merge.

- **N1:** `claimRetry` on both models stops comparing the attempt time for equality. The filter becomes: still empty, and `fetchAttemptedAt` is absent or at least `OEmbed.retryInterval` before `now`. A test claims with 2038 dates. Dropping any part of the filter must fail a test.
- **N2:** `RefetchXPostJob` carries the attempt time its page claimed. It does nothing when the record holds a later attempt, so jobs that stack while the worker is down make one request. The comparison is an ordering with a tolerance far below the interval, never an equality. README wording follows the behaviour.
- **N3:** a test plants a hostile `embedHTML` on a filled record and checks that the page's second clean strips it. It must fail if that clean is replaced with `SafeHTML(trusted:)`.
- **N4–N6:** tests pin the job's `isEmpty` guard, the YouTube claim's three nil checks and the scanner's `&` guard.
- **N7** (a lookup and a clean per view of a swapped post) stays; #255 removes it.
