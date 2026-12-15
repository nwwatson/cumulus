# 0068 — No cache store and no fragment cache in M4: a hit costs more than the render it skips

**Status:** accepted · 2026-12-15 · amends PRD §4.5 (the cache-store
sentence) and records PRD §5's M4 "caching layer" as not pulled

Issue #390. The owner accepted the verdict on 2026-12-15, and #395 (the
store), #396 (fragment caching) and #402 (the post-card port) close as not
planned.

## Pulling need (M4)

PRD §5 lists a "caching layer" in M4. The M4 survey found that Prose
caches in exactly two places:

1. **The post card**, `posts/_post.html.erb:2-3`:

   ```erb
   <% cache_key = [ post, post.user&.identity, post.category, snippet&.body_snippet,
                    heading, featured, show_category, show_author, show_subtitle,
                    show_reading_time, show_excerpt ] %>
   <% cache(cache_key) do %> … <% end %>
   ```

   The key is record-versioned, has no expiry, and is read once per card
   (it is `cache`, not `render collection:, cached: true`, so ten cards
   make ten reads).
2. **`NavigationItem.for_location`** (`navigation_item/cacheable.rb`):
   `Rails.cache.fetch(["navigation_items", 1, location])`, deleted on
   `after_commit`. The layout calls it three times (header, footer,
   social).

Prose has no HTTP caching. Its Solid Cache lives in
`storage/production_cache.sqlite3`, a SQLite file **on the app's own
disk** (`config/database.yml`). A Rails cache hit there is a local file
read, and what it skips is an ERB partial render.

Cumulus flips both sides of that trade:

- PRD §4.5 locks the store to MongoDB. A hit is a **network round trip**.
- Templates are compiled to Swift (ADR 0002). What a hit skips is a
  **function call** that appends strings.
- The key needs `post`, its author and its category loaded, so a hit
  skips **no queries**. prose-swift's `PostsController.index` already
  loads authors and categories for the whole page in two `$in` queries.

Issue #390 therefore asked for a measurement before any design: if a hit
saves less than a database round trip, fragment caching is not built.

## The measurement

### Method

- **Machine:** Apple M4, 24 GB, macOS 27.2.1, Swift 6.4.2.
- **Database:** a throwaway `mongo:7` container (server 7.0.50) under
  Docker 29.8.2, published on `localhost:27099`, stopped afterwards. On
  macOS, Docker runs in a VM, so every round trip crosses the VM's
  network bridge.
- **Code:** prose-swift at `1ec2550` (its `origin/HEAD`), against Cumulus
  at `f3b723b`. Both were cloned into a scratch directory; nothing was
  committed to either. One temporary Swift Testing file was added to
  `Tests/AppTests` (listed under "Reproducing" below).
- **Build:** `swift build --build-tests -c release -Xswiftc
  -enable-testing`. Release mode, because that is what production runs.
- **Data:** `PostsControllerTests.seedListing`. That is one author, one
  category, a featured post and twelve live posts, so the index shows
  ten cards. Each card renders to 686 bytes; the `PostPage` frame is
  7,362 bytes. The real Prose export arrives with #122 in M5, so this is
  the port's own seed, not production content.
- **Timing:** `ContinuousClock` around each iteration, after a warm-up.
  Reported as p50/p90/p99 over n iterations.
- **The cache entries:** one document per fragment in a `bench_cache`
  collection, `{_id: String key, value: String html, expiresAt: Date}`.
  That is the shape #390's sketch and Solid Cache both imply. Reads go
  through MongoKitten (`db.mongo`), the same driver the ODM uses.
- **What was timed:**
  - rendering the ten `PostCard`s from already-loaded props: the work a
    hit would skip;
  - rendering `PostPage` (ten cards plus the next-page frame);
  - a single `findOne` by `_id`: one fragment read;
  - one `find` with `_id: {$in: [10 keys]}`: a multi-get of the page;
  - ten sequential `findOne`s: Rails' one-read-per-partial pattern;
  - `Category.find(\.id, …)`: one ordinary ODM round trip, as a baseline;
  - one upsert: the write a miss adds;
  - `GET /` through `app.testing()`, in process (no socket): the whole
    request, filters and all.

### Raw numbers

Two runs, back to back. The figures are microseconds.

| What | n | run 1 p50 | p90 | p99 | run 2 p50 | p90 | p99 |
|---|---|---|---|---|---|---|---|
| Render 10 `PostCard`s (what a hit skips) | 20,000 | 25.6 | 26.1 | 30.2 | 25.2 | 25.6 | 30.3 |
| Render one `PostCard` | 20,000 | 2.6 | 2.6 | 3.0 | 2.5 | 2.6 | 3.0 |
| Render `PostPage` (10 cards + frame) | 20,000 | 26.8 | 27.1 | 31.9 | 26.5 | 27.0 | 31.2 |
| Cache read: `findOne` by `_id` | 3,000 | 152.1 | 168.7 | 186.0 | 152.6 | 168.0 | 186.4 |
| Cache read: `_id $in` 10 keys | 3,000 | 166.2 | 184.6 | 204.0 | 171.1 | 187.8 | 205.4 |
| Cache read: 10 sequential `findOne` | 1,000 | 1,540.3 | 1,604.3 | 1,733.6 | 1,538.9 | 1,610.5 | 1,956.1 |
| ODM `Category.find` by id | 3,000 | 153.8 | 168.2 | 185.7 | — | — | — |
| Cache write: upsert one fragment | 3,000 | 156.0 | 171.8 | 268.3 | 153.8 | 166.0 | 188.0 |
| `GET /`, whole request in process | 2,000 | 2,726.5 | 3,858.0 | 5,546.3 | 2,724.9 | 3,946.6 | 5,563.5 |

(Run 2's grep dropped the `Category.find` line; run 1 shows that a cache
read and an ordinary ODM read cost the same, as expected.)

### What the numbers show

- **A hit costs about six times what it saves.** The best hit, one
  `$in` read for the whole page, costs ~166 µs at p50. It skips ~26 µs of
  rendering. Each page served from the cache is ~140 µs *slower*.
- **Rails' per-partial shape is worse.** Ten reads cost ~1.5 ms to skip
  ~26 µs, about sixty times the saving.
- **A miss costs more still:** the read, the render, and a write
  (~155 µs per upsert, or one bulk write).
- **Even a free cache wouldn't matter.** Rendering the ten cards is
  ~1% of the ~2.7 ms request. An in-process cache with zero cost would
  save that 1% and buy invalidation across processes.
- **The break-even point is far away.** One card would have to cost
  ~60× more to render (~150 µs) before a single-key hit paid for itself.
  For the whole page in one `$in` read, the cards would need ~170 µs
  together.

### What they don't show

- **Production latency.** The ~150 µs round trip here includes Docker
  Desktop's VM bridge. A native Linux `mongod` on the same host would be
  faster. No native `mongod` is installed here, and none was installed for
  this. The minimum observed round trip was ~105 µs. Even at a third of
  the p50 (~50 µs), a hit still costs twice what it saves. A MongoDB on
  another host (Atlas, a separate box) is slower, which makes caching
  worse, not better.
- **Load.** Single client, no concurrency. Under load, a cache read also
  holds a pool connection, which counts against caching.
- **Real content.** The fixture cards are 686 bytes. Render time grows
  with output size. A card with a long subtitle might render 2–3× slower.
  That is still far short of the ~60× break-even.
- **Prose itself.** Rails/ERB render time was not measured. The verdict
  doesn't depend on it: the question is whether *Cumulus* should build
  the cache, and Cumulus's render is what a hit would skip.
- **Search excerpts and the hero card.** Not timed separately. They are
  the same component with one more `<p>`.

## Decisions

### 1. Fragment caching is not built (question 4)

A hit saves less than a round trip, by a wide margin. This is #390's
stated threshold. #396 and #402 close as not planned.

**What replaces `_post`'s cache in the port:** nothing. `PostCard`
renders uncached from props that `PostsController.index` already loads
in batches (`Identity` and `Category` by `$in`), as Prose's own
`for_listing` scope preloads them (`with_author.includes(:category)`). In
both apps the key's records are loaded before the cache is consulted, so
the cache could only ever have skipped the render.

### 2. The store is not built in M4 either

Nothing in M4 reads it:

- `NavigationItem` and its admin moved to M5 (owner's decision 4,
  2026-12-15).
- prose-swift's masthead reads `Page.navigation` once per request
  (`LoadSiteContext`). A Mongo-backed cache in front of that would swap
  one round trip for one round trip. It would save nothing and add an
  invalidation hook.
- No other `Rails.cache` call exists in Prose (`grep` over `app`, `lib`
  and `config`).

#395 closes as not planned. M4's "caching layer" was **not pulled**: the
port's two caching sites don't pay for themselves in this architecture.
PRD §4.5's sentence is amended to say that the store is built when
something reads it, per this ADR. The "Mongo-backed, no Redis" lock is
unchanged.

**When the store comes back:** when a port needs to cache a value that
costs more than one round trip to compute. Examples are an external HTTP
answer or an aggregation over many documents. That port files a `kind:gap`
issue with `needs-adr`. Its ADR starts from the notes in decision 4, not
from a blank page.

### 3. ADR 0041's form-token rule stays a precondition (question 6)

No fragment is cached, so no form token can leak through one. The rule
(a cached fragment never contains `csrfTokenField` or `csrfMetaTags`)
carries forward unchanged to any future fragment cache. That cache's ADR
must enforce it and test it: a component that renders either one inside a
cached region fails a test, as #390 asked.

### 4. Questions 1–3, 5, 7 and 8: left open, with notes for whoever reopens them

These are not decided here. Deciding them without a reader would be the
speculative API CLAUDE.md forbids. These notes are for the future ADR:

1. **Key and value.** #390's sketch already leaned toward a typed array
   key (`["navigation", location]`) and a `Codable` value stored as
   BSON. A decode failure after a type change reads as a miss and is
   overwritten.
2. **Target.** The store needs a database, not a worker. That points to
   CumulusData rather than CumulusQueue (PRD §3's placement).
3. **Record version.** Spell it from `updatedAt` (ADR 0013 §7). A model
   without timestamps can't be a key part.
5. **Directive or call.** This is moot without fragment caching. If it is
   ever built, a component-level Swift call is the smaller blast radius
   than a template directive (no ADR 0002 amendment, no golden churn).
7. **Development and test defaults.** Rails uses a memory store and a
   null store.
8. **Size.** A TTL index alone versus a cap.

## Rails analogue and the divergence

`Rails.cache.fetch`, `cache(record) do … end` and Solid Cache. The
divergence is that Cumulus doesn't ship them. Prose's Solid Cache sits on
local SQLite in front of ERB. That pays because ERB is slow and the
store is on local disk. In Cumulus, templates are compiled and the store
would be a MongoDB round trip, so the same pattern costs more than it
saves. This is ADR 0002's dividend: compiled templates removed the cost
that fragment caching exists to hide.

## Alternatives rejected

- **Build the store and fragment caching as #390 sketched.** Each hit
  makes the index ~140 µs slower, and the cost is an invalidation
  surface, a template directive or helper, and a token-leak guard. This
  is more magic than it's worth, measured.
- **Build only the store "for later".** There is no M4 reader, and the
  one Prose reader (navigation) would save nothing against Mongo. That
  makes it a speculative feature (CLAUDE.md prime directive 2).
- **An in-process memory cache in front of Mongo.** It is out of scope
  on #390. Even at zero cost it saves ~1% of the request, and it brings
  cross-process invalidation once a second server exists (ADR 0040).
- **Cache the whole page or use HTTP caching.** Prose has neither (#390
  puts them out of scope). Public pages carry a per-visitor form token
  (ADR 0041 decision 3), so a shared page cache would have to keep the
  token out first.

## Consequences

- **No code.** No target, type, migration or dependency changes.
- **PRD §4.5:** the cache-store sentence now points here. The store is
  built when a port reads it.
- **M4 ledger** (`docs/issues/m4/README.md`): #390 is ticked. #395,
  #396 and #402 are marked closed as not planned by ADR 0068. #404's demo has no caching step.
- **Tests that #395 and #396 would have added** move to the future ADR
  with the work. That ADR must at least have:
  - a Mongo integration test for TTL expiry, and one for a decode
    failure read as a miss;
  - ADR 0041's token-leak test: a cached region that renders
    `csrfTokenField` or `csrfMetaTags` fails.
- **prose-swift:** `PostCard` stays as it is. No cache key, no
  invalidation.

## Reproducing

1. Clone prose-swift (`1ec2550`) and Cumulus (`f3b723b`) side by side.
   prose-swift's `Package.swift` points at `../cumulus`.
2. Start the database:
   `docker run -d --rm --name cumulus-390-bench -p 27099:27017 mongo:7`.
3. Add the benchmark to `Tests/AppTests/CacheBench390Tests.swift`. It
   uses `PostsTestDatabase.withApp` and `PostsControllerTests.seedListing`,
   and does the following:
   - Loads the first ten non-featured posts, their authors (`$in`) and
     their categories (`$in`), then builds `PostPageCard.cards`.
   - Times `PostCard(…).renderedHTML()` for the ten cards (20,000
     iterations after a 2,000 warm-up), and `PostPage(…)` the same way.
   - Inserts one `bench_cache` document per rendered card, keyed by
     `"views/posts/_post/<id>-<updatedAt>"`.
   - Times `findOne("_id" == key)`, `find(["_id": ["$in": keys]]).drain()`,
     ten sequential `findOne`s, `Category.find(\.id, id, on: db)`, and
     `upsert(_:where:)` (3,000 iterations each after a 300 warm-up; the
     ten-read loop 1,000 after 100).
   - Times `app.testing().test(.GET, "/")` with `Host: prose.test`
     (2,000 iterations after 200).
4. Run it:
   `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27099/prose_swift_test swift test -c release -Xswiftc -enable-testing --filter CacheBench390`,
   then `docker stop cumulus-390-bench`.
