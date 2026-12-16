# Issue #454: Port: page-view tracking — record each post view with a hashed IP, referrer source and UTM tags

## Understanding

A port issue: the code lands in **prose-swift**, not in cumulus. Work in the
worktree `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-454` (branch
`issue-454-page-views`, cut from prose-swift `origin/master` at `deb6eb8`).
It consumes Cumulus through `path: "../cumulus"`, the main cumulus checkout
on `master` (`e898a5e`). The Rails source is
`/Users/nwwatson/Projects/full-stack-vapor/prose-rails` at `c176ff7`
(read-only).

What gets built: every `GET /posts/:slug` that finds a live post stores one
`PostView` document (post id, keyed hash of the client IP, user agent,
referrer, a classified source, the referrer's domain, three UTM values
(read from the requested URL),
`createdAt`). Nothing else is tracked. A failed insert is logged and the page
still answers 200. Deleting a post deletes its views. The development seeds
gain a fixed set of views so the dashboards (#455, #456) have data.

Read from the Rails files, not the issue summary:

- `concerns/trackable.rb:6-13` passes `request.remote_ip`,
  `request.user_agent`, `request.referrer` (the `Referer` header).
- `jobs/track_post_view_job.rb`: the parser gets the **untruncated**
  referrer; the stored `user_agent` is `truncate(500)`, the stored referrer
  `truncate(2000)`. Rails `truncate(n)` gives at most `n` characters *with*
  the `...` inside the limit (497 + `...`). prose-swift already has it:
  `String.truncated(to:)` in `app/models/Post+View.swift:49`. Use it; do not
  write another.
- `services/referrer_parser.rb`:
  - blank (nil, empty, whitespace only) is `direct` with everything else nil;
  - `URI.parse` failure is `other` with no domain and no UTM;
  - the host is lowercased; the domain is the host without a leading `www.`,
    `truncate(255)`, and nil when the host is empty (a referrer with no
    scheme such as `example.com/page` has no host: source `other`, domain
    nil, but its query is still read);
  - the source is classified on the lowercased host (before `www.` is
    stripped) in this order, by substring: `google`; `twitter` or `x.com`;
    `facebook`; `linkedin`; `reddit`; `hn`, `hacker-news` or
    `news.ycombinator`; else `other`;
  - UTM values come from the referrer's query, decoded as a form (`+` is a
    space, `%XX` decoded), the **last** duplicate key wins
    (`decode_www_form(...).to_h`), each `truncate(255)`; `utm_source=` with
    no value stores `""`, not nil.
- `post_view.rb:4`: `ip_hash` is required. `hash_ip(nil)` still hashes, so
  Rails never drops a view for want of an address.
- `post.rb:21`: `has_many :post_views, dependent: :destroy`.
- Rails' trusted proxies (actionpack 8.1 `remote_ip.rb:40-48`) are
  `127.0.0.0/8`, `::1`, `fc00::/7`, `10.0.0.0/8`, `172.16.0.0/12`,
  `192.168.0.0/16`, `169.254.0.0/16` and `fe80::/10`. The issue says
  "loopback or private"; the port uses this full list.

Interpretations this plan is written against (flagged, each small):

1. **`record` does not throw.** The issue writes
   `try await PostView.record(post:request:)   // never fails the page`. A
   function that never fails the page has nothing to throw, and `try` on it
   is a warning. The plan declares it `async` (not `throws`) and the
   controller writes `await PostView.record(post: post, request: request)`.
2. **No client address still records.** When no address is known (Vapor's
   in-memory test requests have no `remoteAddress`; a Unix-socket peer has
   no IP) the view is stored with the hash of the empty string, as Rails
   hashes `nil`. All such views share one hash.
3. **The index test is not in `SchemaTests`.** The issue names
   `SchemaTests`, but in prose-swift that file tests schema.org JSON-LD and
   search snippets. Index declarations are pinned in
   `ModelDeclarationTests`; to keep the footprint small this plan puts the
   `PostView` pins in the new `PostViewsTests.swift`.
4. **The gated-post criterion is met today.** #453 (the paywall rewrite) is
   held, but prose-swift already gates: `PostsController.show` computes
   `canView = post.visibility == .public` and `posts/show.html` renders the
   teaser and the paywall for `membersOnly` and `paidOnly` posts
   (`PostsControllerTests` "a members-only post renders the teaser and the
   paywall, never the body"). `record` runs whatever `canView` is, so the
   test uses a `membersOnly` post now and needs no change when #453 lands.
5. **Reading the secret.** Cumulus has no app-facing way to get a key
   derived from `SECRET_KEY_BASE` (`Secrets` exposes only `configure`,
   signing and verifying; `MessageKeys` and `publicDevelopmentKey` are
   internal). The issue says "a key derived from the app's own
   `SECRET_KEY_BASE`", so the app reads the variable itself with Vapor's
   `Environment.get` and derives with HKDF, mirroring the framework's rule:
   development and testing use a fixed public key and never read the
   variable; every other environment reads it (boot has already refused a
   missing or short value in `app.cumulus.secrets.configure()`). This is
   app code on public Vapor API, not a workaround, but it is reported as a
   possible framework gap (see Risks).

**Three Prose defects are fixed, not ported** (owner decision 2 in
docs/issues/m5/README.md: "Fix Prose's defects"; no user depends on the old
behaviour). The Rails lines above describe Prose; the port differs here:

1. **UTM tags come from the requested post URL**, not the referrer. Prose
   reads `utm_*` from the referrer's own query string
   (`referrer_parser.rb:21-26`). Campaign links put the tags on the landing
   URL (`/posts/hello?utm_source=newsletter`) and browsers send origin-only
   referrers by default, so Prose's three fields are almost always nil.
   `PostView.record` reads them from the request's query string. The
   referrer's query is not read at all. **This replaces the acceptance row
   "UTM from the referrer's query"**: the table test for UTM now runs
   against the request query (`UTMTags`, below), and `ReferrerParser`
   returns only a source and a domain.
2. **Sources match whole hosts**, not substrings. Prose's `/hn/` matches
   `technologyreview.com` and `john.example`, and `/x\.com/` matches
   `netflix.com` and `linux.com`. The port matches a host exactly or as a
   subdomain (`host == d` or `host` ends with `"." + d`) against the list
   in step 1. Hosts outside the list are `other`.
3. **A blank `utm_*` value is stored as nil.** Prose stores `""` for
   `?utm_source=`, which its `with_utm` scope (`where.not(utm_source: nil)`)
   then counts as tagged. The port stores nil for a value that is empty or
   only whitespace.

A fourth fix comes with the first: in Rails an error inside the job loses
the whole view; in the port a query pair that does not percent-decode is
skipped and the view is stored.

## Milestone

M5, track C (analytics). The Prose need: every number on Prose's admin
dashboard, traffic page and per-post dashboard is counted from `post_views`
(#455 and #456 are blocked on this issue in the M5 ledger), and prose-swift
stores none today (`app/controllers/PostsController.swift:8-9`).

## ADR Coverage

No new app-developer-facing framework API. Everything is app code on what
exists: `@Model`, `Index`, `create(on:)`, `Query.each`, `delete(on:)`,
`firstOrInsert`, Vapor's `Request`, `Environment` and the Crypto module
Vapor re-exports. No ADR is missing.

ADRs that constrain the shape:

- **ADR 0070** (`req.clientIP`, `TrustedProxies`; not built, cumulus #439).
  The app's `ClientIP` helper is a stand-in and carries `TODO(#439)`. Note
  that ADR 0070's default is "trust no proxy" with an explicit
  `TRUSTED_PROXIES` list, while this issue asks for Rails' default (private
  peers trusted). The switch to `req.clientIP` changes that default; #477
  sets `TRUSTED_PROXIES` for the deploy.
- **ADR 0076** (`count(groupedBy:per:)`, `countDistinct(\.ipHash)`).
  `ipHash: String` (non-optional) and `createdAt: Date` must be plain
  top-level stored fields, and `postID: ObjectID` too
  (`countDistinct(\.ipHash, groupedBy: \.postID)`). No `@Embedded`, no
  optional `ipHash`.
- **ADR 0026 / 0067**: deletes cascade nothing; the cascade is written out
  in `Post+Destroy.swift`.
- **ADR 0040**: why there is no job (an enqueue costs an insert plus a
  claim plus the insert).
- **ADR 0025**: seeds are find-or-insert and idempotent.

## Files to Touch

All paths are in `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-454`
unless marked cumulus.

New:

- `app/models/PostView.swift` — the `@Model("post_views")` struct, `Source`
  enum, the two indexes, `init(post:request:now:)` and `record(post:request:)`.
- `app/helpers/ReferrerParser.swift` — the port of `referrer_parser.rb`
  (source and domain only, whole-host matching); pure.
- `app/helpers/UTMTags.swift` — the three UTM values from a request's query
  string; pure.
- `app/helpers/ClientIP.swift` — the proxy-aware client address, pure core
  plus a `Request` wrapper; `TODO(#439)`.
- `app/helpers/ViewerHash.swift` — the HKDF key from `SECRET_KEY_BASE` and
  the HMAC-SHA256 hex of an address.
- `app/seeds/DevViews.swift` — the seeded views.
- `Tests/AppTests/PostViewsTests.swift` — every Mongo-backed test of this
  issue, on its own database `prose_swift_post_views_test`.
- `Tests/AppTests/ReferrerParserTests.swift` — the source and domain table
  test; no database.
- `Tests/AppTests/UTMTagsTests.swift` — the UTM table test; no database.
- `Tests/AppTests/ClientIPTests.swift` — unit tests; no database.

Edited (each is a likely merge-conflict file; see Risks):

- `app/config/configure.swift` — append `PostView.self` to
  `app.cumulus.models` (one token, at the end of the list).
- `app/controllers/PostsController.swift` — one `await PostView.record(...)`
  line in `show`, and the type's doc comment (lines 8-9 say neither action
  writes).
- `app/models/Post+Destroy.swift` — one sweep loop for views, and the doc
  comment that lists `post_views` as not ported.
- `app/config/seeds.swift` — one call to `DevViews.seed`.
- `Tests/AppTests/SeedsTests.swift` — `seededLine` and
  `productionSeededLine` gain `, post_views <N>`; `PostView.self` joins the
  `dropping:` list; one new test for the seeded views.
- `Tests/AppTests/PostsControllerTests.swift` — only the test "neither
  action writes to the database": rename and re-document it (it still
  passes, because it counts the six imported collections, but its name is
  now false). Add `PostView` to what it asserts: the index requests store
  no view, `/posts/a` stores exactly one.
- `Tests/AppTests/Support/PostsTestDatabase.swift` — drop `PostView.self`
  too (`ProseImporter.models + [PostView.self]`), so that assertion starts
  from zero.
- `bin/demo-m1` — `EXPECTED` gains `, post_views <N>` (it equals
  `SeedsTests.productionSeededLine`).
- `README.md` — the seeded-counts sentence near line 209, and one sentence
  on what a post view stores (hashed address, never the raw one).

cumulus (second PR, after the prose-swift PR merges):

- `docs/issues/m5/README.md` — tick `- [ ] #454 (27-port-page-view-tracking)`.
- `docs/plans/issue-454.md` — this file, in the same commit.

Not touched: `Package.swift` (no new dependency), `app/views/**`,
`app/models/Session.swift`, `Tests/AppTests/AdminPostsTests.swift`,
`Tests/AppTests/Support/AdminPostsTestDatabase.swift`,
`app/seeds/DevData.swift`.

## Order of Operations

0. In the prose-swift worktree: `git fetch && git rebase origin/master`
   (five other sessions are editing the repo). Confirm the main cumulus
   checkout is on `master`. Run `bin/check` once to get a green baseline
   with MongoDB up.

1. **`ReferrerParser` and `UTMTags`**, with `ReferrerParserTests` and
   `UTMTagsTests`. Shapes:

   ```swift
   /// Rails: app/services/referrer_parser.rb, with whole-host matching and
   /// without the UTM half (see UTMTags).
   struct ReferrerParser {
       struct Result: Equatable, Sendable {
           var source: PostView.Source
           var domain: String?
       }
       static func parse(_ referrer: String?) -> Result
   }

   /// The campaign tags on the requested URL.
   struct UTMTags: Equatable, Sendable {
       var source: String?; var medium: String?; var campaign: String?
       /// `query` is the raw, still percent-encoded query string
       /// (`request.url.query`), nil when there is none.
       static func parse(query: String?) -> UTMTags
   }
   ```

   `ReferrerParser.parse`:

   - Blank (nil, or empty after trimming whitespace and newlines): `.direct`,
     nil domain.
   - Parse with `URLComponents(string: referrer, encodingInvalidCharacters:
     false)`. The plain `URLComponents(string:)` percent-encodes bad
     characters and would accept what Ruby refuses. Probed on macOS (Swift
     6.4): `"not a valid uri %%"`, `"https://a.com?x=%zz"`,
     `"https://exa mple.com/"` and a non-ASCII host all give nil, as Ruby's
     `URI.parse` raises; `"example.com/page"` gives a nil host. nil is
     `.other` with a nil domain.
   - Host: `components.host ?? ""`, lowercased, one trailing `.` dropped.
     Domain: nil when the host is empty, else drop one leading `www.` and
     `truncated(to: 255)` (as Rails).
   - Source: the first row whose rule the host satisfies, else `.other`.
     "Matches `d`" means `host == d || host.hasSuffix("." + d)`.

     | Source | Hosts (each also matches its subdomains) |
     |---|---|
     | `google` | `google.com`; any Google country domain (rule below); `com.google.android.googlequicksearchbox` (the Google app's `android-app://` referrer) |
     | `twitter` | `twitter.com`, `x.com`, `t.co` |
     | `facebook` | `facebook.com`, `fb.com` |
     | `linkedin` | `linkedin.com`, `lnkd.in` |
     | `reddit` | `reddit.com`, `redd.it` |
     | `hackernews` | `news.ycombinator.com`, `hn.algolia.com` |

     **Google country domains** (decision): split the host into labels;
     it is Google when some label is exactly `google` and the labels after
     it are one of `[cc]`, `["co", cc]` or `["com", cc]`, where `cc` is
     two ASCII letters. So `google.co.uk`, `www.google.de`,
     `news.google.com.au` and `google.fr` are `google`; `google.evil.com`,
     `notgoogle.com`, `google.example` and `googleusercontent.com` are
     `other`. No list of country codes is kept: Google holds its name
     under the country suffixes, and a wrong guess here mislabels one
     referrer, nothing more. Write it with `split(separator: ".")`, not a
     regular expression.

     The lists keep Prose's intent (the six networks it names) and add the
     hosts those networks really send as referrers (`t.co`, `lnkd.in`,
     `redd.it`, `fb.com`, `hn.algolia.com`). Prose's `hacker-news`
     alternative names no real referrer host and is dropped. The rows are
     disjoint, so order no longer matters. Keep the lists as one
     `static let` table in the file, so adding a host is a one-line edit.
   - The referrer's query is never read.

   `UTMTags.parse(query:)`:

   - nil or empty query: all nil.
   - Split on `&`, each pair on its first `=`; replace `+` with a space,
     then `removingPercentEncoding` on key and value; skip a pair whose key
     or value does not decode (`%zz`); a key with no `=` has value `""`;
     a later pair overwrites an earlier one (Rails `params` keeps the last).
   - Take `utm_source`, `utm_medium`, `utm_campaign` (exact, lowercase
     keys). A value that is empty or only whitespace is nil; otherwise it
     is stored as sent (not trimmed) and `truncated(to: 255)`.
   - Do not use `request.query[String.self, at:]`: a repeated key is not
     guaranteed to decode as the last value there, and the pure function
     is what the table test exercises.

   `PostView.Source` does not exist yet at this step; either do step 2's
   enum first or land steps 1 and 2 in one commit.

2. **`PostView`** (`app/models/PostView.swift`), fields exactly as the
   issue's sketch plus what the repo's models carry:

   ```swift
   @Model("post_views")
   struct PostView: Equatable {
       var id: ObjectID
       var postID: ObjectID
       var ipHash: String
       var userAgent: String?
       var referrer: String?
       var source: Source
       var referrerDomain: String?
       var utmSource: String?
       var utmMedium: String?
       var utmCampaign: String?
       var createdAt: Date

       enum Source: String, Codable, Sendable, CaseIterable {
           case direct, google, twitter, facebook, linkedin, reddit, hackernews, other
       }
       static var indexes: [Index<PostView>] { [Index(\.createdAt), Index(\.postID, \.createdAt)] }
   }
   ```

   No `updatedAt`: a view is never updated, and Rails' `updated_at` always
   equals `created_at` here. If `@Model` or `create(on:)` requires
   `updatedAt` (check how `Love` and `PostVersion` are declared and what
   `create` stamps), add it and say so in the PR; do not invent a way
   around the macro. Doc comment names the Rails analogue (`post_view.rb`,
   `db/structure.sql:38`), states that the raw address is never stored, and
   explains why Prose's three single-field indexes and the lone `post_id`
   index are not declared (the compound index serves the delete by post and
   every per-post query; the others are grouped after a date match).

3. **`ViewerHash`** (`app/helpers/ViewerHash.swift`). `import Vapor` brings
   `HMAC`, `SHA256`, `HKDF` and `SymmetricKey`
   (`app/models/Subscriber+Authentication.swift:21` already uses `SHA256`
   that way; cumulus `Secrets.cookieKey` uses `HKDF` the same way). No new
   dependency.

   ```swift
   enum ViewerHash {
       /// HKDF-SHA256 of the secret, info "prose post view ip hash", 32 bytes.
       static func key(from secretKeyBase: String) -> SymmetricKey
       /// The key for this app: the public development key in development
       /// and testing, else SECRET_KEY_BASE; nil when it is unset.
       static func key(for app: Application, environment: (String) -> String? = { Environment.get($0) }) -> SymmetricKey?
       /// Lowercase hex HMAC-SHA256 of the address (64 characters).
       static func hash(ip: String, key: SymmetricKey) -> String
   }
   ```

   The development key is a constant in this file, documented as public on
   purpose. The `environment:` closure follows `configureMail`'s pattern in
   `app/config/configure.swift`, so a test passes its own value instead of
   setting a process variable every suite would see. Deriving per request
   is one HKDF over a short string; do not cache in `Application.storage`.

4. **`ClientIP`** (`app/helpers/ClientIP.swift`), with `ClientIPTests`:

   ```swift
   /// TODO(#439): replace with `req.clientIP` (cumulus ADR 0070).
   enum ClientIP {
       /// `peer` is the socket's address; `forwardedFor` every
       /// X-Forwarded-For header line.
       static func resolve(peer: String?, forwardedFor: [String]) -> String?
       static func isTrustedProxy(_ address: String) -> Bool
       static func of(_ request: Request) -> String?   // remoteAddress?.ipAddress + headers[canonicalForm:]
   }
   ```

   - Peer nil or not trusted: return the peer; ignore the header.
   - Peer trusted: join the header lines, split on `,`, trim; take the
     **last** entry; return it when it parses as an IP address
     (`try? SocketAddress(ipAddress: entry, port: 0)` from NIOCore, which
     Vapor re-exports), otherwise return the peer. No header: the peer.
   - `isTrustedProxy`: the eight Rails ranges listed in Understanding.
     Parse dotted quads by hand for IPv4; for IPv6 compare the lowercased
     text: `::1`, a first group of four hex digits starting `fc` or `fd`,
     or `fe8`/`fe9`/`fea`/`feb`; strip a `::ffff:` prefix and test the
     IPv4 remainder. No `inet_pton` (it needs per-platform imports).
   - Do not use Vapor's `req.peerAddress`: it returns forwarding headers
     from any peer with no trust check (ADR 0070).
   - Leave `Session.swift:40` alone; it switches with #439.

5. **`PostView.init(post:request:now:)` and `record`**, in
   `app/models/PostView.swift`:

   - `ipHash = ViewerHash.hash(ip: ClientIP.of(request) ?? "", key:)`;
   - `userAgent = request.headers.first(name: .userAgent)?.truncated(to: 500)`;
   - `referrer` = the `Referer` header (`.referer`), stored
     `truncated(to: 2000)`, parsed untruncated; `source` and
     `referrerDomain` from `ReferrerParser.parse`;
   - `utmSource`, `utmMedium`, `utmCampaign` from
     `UTMTags.parse(query: request.url.query)` — the requested post URL,
     never the referrer;
   - `createdAt = now` (default `Date()`).

   ```swift
   /// Stores one view of `post`. Never fails the page: any error is logged.
   static func record(post: Post, request: Request) async {
       do {
           guard let key = ViewerHash.key(for: request.application) else { throw ViewerHash.MissingSecret() }
           var view = PostView(post: post, request: request, key: key)
           try await view.create(on: request.db)
       } catch {
           request.logger.error("post view not recorded for post \(post.id): \(error)")
       }
   }
   ```

   Use `error`, not `info` or `warning` at a level production hides
   (`HealthController.swift:16` is the logging precedent; production hides
   `info`). The log line must not contain the address. Use whichever of
   `create(on:)` / `insert(on:)` the repo's request-path writes use
   (`Love.love` uses `create`).

6. **Controller**: in `PostsController.show`, after the page's reads have
   been awaited and before `return render(...)`, add
   `await PostView.record(post: post, request: request)`. The `async let`
   values are awaited inside the `render(...)` argument list today; either
   record just before the `return` (the reads then finish during it) or
   hoist the awaits into `let`s first. The requirement is only: a 404
   (thrown by `Post.live.find`) records nothing, and a read that throws
   records nothing. Rewrite the type's doc comment: `index` writes nothing;
   `show` stores one `PostView`.

7. **Destroy**: in `Post.destroy(on:)`, after the loves sweep and before
   the subscriber update, add

   ```swift
   for try await view in PostView.where(\.postID == id).each(on: db) {
       try await view.delete(on: db)
   }
   ```

   matching the comment and love loops in the same function (there is no
   bulk delete in the ODM). Update both doc comments (`post_views` is now
   ported; views are deleted). A view written by a request that loaded the
   post just before the delete can survive as an orphan; the existing
   comment in that function already describes this window, extend it by
   one clause.

8. **Register** `PostView.self` in `app.cumulus.models`
   (`configure.swift`). From here `db prepare` creates the indexes and
   `db seed` prints `post_views <count>` last.

9. **Seeds** (`app/seeds/DevViews.swift`, called from `seeds.swift` after
   `DevData.seed`, in every environment; views carry no credentials):

   - Posts: `Post.live` sorted by slug (drafts and the scheduled post get
     none, as no view of them can exist).
   - Deterministic, no random generator: counts, day offsets, visitors and
     referrers come from arithmetic on the post index and view index.
   - **Idempotent by fixed id**: view `i` has `id = ObjectID("5eed" + 16
     zeros + 4 hex digits of i)!` (`ObjectID(String)` is failable;
     `PostsViewTests.swift:184` uses it) and is written with
     `PostView.where(\.id == id).firstOrInsert(on:)`. A second run on any
     later day inserts nothing, a partly seeded database is completed, and
     real views a developer made by browsing are untouched.
   - `createdAt = now - offset`, whole seconds, offsets spread over 0...89
     days, with more views in recent days and at least one day with none.
   - `ipHash = ViewerHash.hash(ip: "203.0.113.<v>", key:)` (TEST-NET-3),
     about a third as many visitors as views, so unique viewers are fewer
     than views both site-wide and on the featured post.
   - `referrer` from a fixed list covering every `Source`: nil,
     `https://www.google.com/`, `https://www.google.co.uk/`,
     `https://t.co/abc`, `https://x.com/someone/status/1`,
     `https://www.facebook.com/`, `https://www.linkedin.com/`,
     `https://www.reddit.com/r/swift`, `https://news.ycombinator.com/`,
     `https://blog.example.com/links`. `source` and `referrerDomain` are
     **computed with `ReferrerParser.parse`**, never written by hand.
   - UTM tags on roughly one view in five, from a fixed list of landing
     queries (`utm_source=newsletter&utm_medium=email&utm_campaign=launch`,
     `utm_source=mastodon&utm_medium=social&utm_campaign=autumn`, and one
     with a source only), **computed with `UTMTags.parse(query:)`**. Tagged
     views mostly have a nil referrer, as real campaign clicks from mail
     do. So seeds cannot disagree with tracking. (Prose's own seeds write
     `rss` and `email` sources the parser can never produce; not copied.)
   - Expose `DevViews.count` (the fixed total, a few hundred; the featured
     post gets the most) for the pins.

10. **Pins**: update `SeedsTests.seededLine`, `productionSeededLine`,
    `bin/demo-m1`'s `EXPECTED` and the README sentence with
    `, post_views <DevViews.count>`; add `PostView.self` to
    `SeedsTests.withSeededApp`'s `dropping:` list.

11. Tests of steps 5-9 (`PostViewsTests.swift`; see Test Strategy), then
    the edit to the one `PostsControllerTests` test and
    `PostsTestDatabase`.

12. `swift format` the touched files, `bin/check` with MongoDB up. Linux
    probe in a `swift:6.2-noble` container on its native filesystem: build
    and run `ReferrerParserTests`, `UTMTagsTests` and `ClientIPTests` (they
    need no Mongo).
    The facts at stake: `URLComponents(string:encodingInvalidCharacters:)`
    exists and refuses the same strings on Linux Foundation, and
    `removingPercentEncoding` returns nil for `%zz`. If the strict
    initialiser is missing or lenient on Linux, stop and report; do not
    hand-write a URL parser without saying so in the PR.

13. Open the prose-swift PR (state the `bin/check` result and the Linux
    probe). After it merges: the cumulus PR with the ledger tick and this
    plan.

## Test Strategy

Swift Testing throughout; Mongo suites gated with
`.enabled("MongoDB unreachable (CUMULUS_TEST_MONGO_URL)") { await
TestDatabase.isReachable() }` and `.serialized`; never a mocked driver.

**`ReferrerParserTests`** (no database), one parameterised table over
`(referrer, expected source, expected domain)`:

- nil, `""`, `"   "` → direct, nil domain;
- every host in step 1's table, bare and with a subdomain:
  `google.com`, `www.google.com`, `news.google.com`,
  `com.google.android.googlequicksearchbox` (as
  `android-app://com.google.android.googlequicksearchbox`);
  `twitter.com`, `mobile.twitter.com`, `x.com`, `t.co`;
  `facebook.com`, `m.facebook.com`, `l.facebook.com`, `fb.com`;
  `linkedin.com`, `www.linkedin.com`, `lnkd.in`;
  `reddit.com`, `old.reddit.com`, `redd.it`;
  `news.ycombinator.com`, `hn.algolia.com`;
- Google country domains: `google.co.uk`, `www.google.de`,
  `news.google.com.au`, `google.fr` → google;
- **the defect-2 rows, all `other`:** `netflix.com`, `linux.com`,
  `technologyreview.com`, `john.example`, `notgoogle.com`,
  `google.evil.com`, `google.example`, `googleusercontent.com`,
  `myfacebook.com`, `ycombinator.com`, `hacker-news.example.com`,
  `xx.com`, `at.co`;
- `www.` stripped once and only at the start (`www.example.com` →
  `example.com`; `awww.example.com` unchanged); host lowercased
  (`WWW.Google.COM` → google, `google.com`); a trailing dot
  (`google.com.`) → google;
- `"not a valid uri %%"` → other, nil domain (Rails' own test);
- no scheme (`example.com/page`) → other, nil domain;
- a referrer carrying `?utm_source=x` yields exactly the same result as
  without it (the referrer's query is not read);
- a 300-character host → domain of 255 characters ending `...`.

**`UTMTagsTests`** (no database), one parameterised table over
`(query, expected UTMTags)`. This is the acceptance row that replaces "UTM
from the referrer's query":

- nil and `""` → all nil;
- `utm_source=newsletter&utm_medium=email&utm_campaign=launch` → all three;
- other keys ignored (`q=swift&page=2`); keys are exact (`UTM_SOURCE=a`
  and `utm_sources=a` → nil);
- `+` and `%20` decoded (`utm_campaign=spring+sale%202026`);
- the last duplicate wins (`utm_source=a&utm_source=b` → `b`);
- **defect 3:** `utm_source=`, `utm_source` (no `=`), `utm_source=+` and
  `utm_source=%20` → nil, with the other two keys in the same query still
  read;
- a pair that does not decode is skipped and the rest are kept
  (`utm_source=%zz&utm_medium=email` → source nil, medium `email`);
- a 300-character `utm_campaign` → 255 characters ending `...`
  (252 + `...`); one of exactly 255 unchanged.

**`ClientIPTests`** (no database):

- private peer (`10.0.0.2`, `172.16.0.1`, `172.31.255.255`, `192.168.1.1`,
  `127.0.0.1`, `::1`, `fd00::1`, `169.254.1.1`, `fe80::1`,
  `::ffff:10.0.0.2`) with `X-Forwarded-For: 198.51.100.7, 203.0.113.9` →
  `203.0.113.9` (the last hop);
- public peer (`203.0.113.50`, and the boundaries `172.15.0.1`,
  `172.32.0.1`, `11.0.0.1`) with the same header → the peer;
- trusted peer, no header → the peer; trusted peer, last hop not an
  address (`unknown`, empty) → the peer; two header lines are joined;
- nil peer with a header → nil.

**`PostViewsTests`** (real Mongo, database `prose_swift_post_views_test`
via `SiteTestDatabase.withApp(database:dropping:)` dropping
`ProseImporter.models + [PostView.self]`, then `configureServices`, the
in-process `App db prepare` exactly as `PostsTestDatabase.withApp` runs it,
and a `Fixtures.siteSetting()`; requests send `Host: prose.test`):

- *one view per live post view*: GET a published post with `User-Agent`
  and `Referer` headers → exactly one `PostView`; `postID`, `userAgent`,
  `referrer`, `source`, `referrerDomain` and a 64-hex `ipHash` as
  expected, and all three UTM fields nil; `createdAt` within the test's start and end.
  A 600-character user agent is stored as 500 ending `...`; a
  2,100-character referrer as 2,000. A second GET makes two.
- *UTM from the requested URL*: GET
  `/posts/a?utm_source=newsletter&utm_medium=email&utm_campaign=launch`
  with `Referer: https://www.google.com/search?utm_source=wrong` → 200,
  and the stored view has `newsletter` / `email` / `launch`, source
  `google`, domain `google.com`; nothing of `wrong` is in a UTM field.
  GET `/posts/a?utm_source=` → `utmSource == nil`.
- *nothing else records*: a draft, a scheduled future post and an unknown
  slug (all 404), then `/`, `/posts`, `/?q=x`, the live page (`/about`
  fixture), `/feed` (use the feed route the table really has; read
  `app/config/routes.swift`), a category and a tag page →
  `PostView.count == 0`.
- *gated*: a `membersOnly` and a `paidOnly` post each answer 200 with
  `paywall__heading` in the body and each store one view.
- *the address* (needs a real peer, so
  `app.testing(method: .running(port: 0))`; the peer is loopback and
  therefore trusted, so the test chooses the client with
  `X-Forwarded-For`): two views with `203.0.113.9` share an `ipHash`; one
  with `198.51.100.7` differs; no stored string field of any view contains
  either address (check every `String` field). Assert the hash equals
  `ViewerHash.hash(ip: "203.0.113.9", key: ViewerHash.key(for: app)!)` so
  the header value, not the loopback peer, is what was hashed.
- *the secret* (pure, no request): `ViewerHash.hash` with
  `key(from: "a…")` and `key(from: "b…")` differ for one address; one key
  twice agrees; the output is 64 lowercase hex characters;
  `key(for:environment:)` in a production-environment app returns nil when
  the closure returns nil and a key that differs from the development one
  when it returns a secret.
- *a failing insert*: no mock. The test file declares a second model on
  the same collection with a unique index,
  `@Model("post_views") struct OneViewPerPost { var id: ObjectID; var
  postID: ObjectID; static var indexes: … [Index(\.postID, unique: true)] }`,
  sets `app.cumulus.models = [OneViewPerPost.self]` and runs `App db
  prepare` again (prepare drops nothing without `--prune`). The first GET
  stores a view; the second GET's insert is refused by the server
  (E11000). Expect: status 200, the post's title in the body,
  `PostView.count == 1`, and one captured log line at `.error` containing
  `post view not recorded`. Capture by assigning `app.logger = Logger(label:
  …) { _ in CapturingLogHandler(…) }` before the requests (Vapor's
  `Application.logger` is settable and a request's logger is copied from
  it; cumulus `Tests/CumulusCoreTests/SignedCookiesTests.swift:51-54`
  shows a capturing handler). If the twin model cannot be declared in the
  test target, the fallback is a test-only unique index created through
  `db.mongo` in a small `Tests/AppTests/Support` helper; say which was
  used in the PR.
- *destroy*: two posts with views (inserted directly); `doomed.destroy(on:)`
  → no view of `doomed`, every view of `kept` remains.
- *schema*: `PostView.indexes.map(\.name) == ["createdAt_1",
  "postID_1_createdAt_1"]` and neither is unique; `PostView.collection ==
  "post_views"`; and created by prepare: on the freshly dropped database,
  capture the in-process `App db prepare` output (the `CapturingConsole`
  pattern in `SeedsTests`) and expect a created line for each of the two
  names on `post_views`, then `App db prepare --check` reports nothing to
  change. Read the exact line wording from cumulus
  `Sources/CumulusData/IndexPlan.swift` before pinning it.
- *round trip*: a `PostView` with every optional nil and one with every
  field set are inserted and read back equal (BSON keeps milliseconds; use
  whole-second dates).

**`SeedsTests`** (existing suite):

- the two pinned lines gain `post_views <N>`; "seeding again changes none"
  then covers idempotence, since it compares the printed line;
- new test "the seeded views span 90 days with every source and UTM tags":
  `PostView.count == DevViews.count`; every `createdAt` within the last 90
  days of the seeding time and at least 30 distinct days; every
  `PostView.Source` case present; some views with `utmSource`, some
  without; no stored UTM value is empty; distinct `ipHash` values fewer
  than views; every `postID` is a
  live post; every stored `source`/`referrerDomain` equals
  `ReferrerParser.parse(view.referrer)`.

**Existing tests that change, and why it is not a regression:**

- `PostsControllerTests` "neither action writes to the database" becomes
  "the index writes nothing; a post page stores one view and changes
  nothing else". Its six-collection count and `Equatable` re-read stay; it
  adds `PostView.count` 0 after the index requests and 1 after
  `/posts/a`. The behaviour it pinned (no write per GET) is exactly what
  this issue ends, by design.
- `SeedsTests` pins and `bin/demo-m1`'s `EXPECTED` gain a collection.
- Other suites that GET post pages (seeds routes, comments, loves, admin
  posts) now leave `post_views` documents in their own databases. None of
  them counts that collection and none drops it; that is harmless, and
  their `dropping:` lists are deliberately left alone to avoid conflicts.

`bin/demo-m1` needs Docker and is not part of `bin/check`; run it if
Docker is available, otherwise say in the PR that only its `EXPECTED`
string was updated and that it equals `SeedsTests.productionSeededLine`.

## Non-Goals

- No CumulusQueue job (the issue's stated divergence).
- No bot filtering, de-duplication, sampling, retention or roll-ups.
- No dashboards, queries or scopes for reading views (`since`, `for_post`,
  `with_utm`, `from_domain`, `with_campaign` belong to #455/#456 with ADR
  0076's API).
- No indexes beyond `createdAt` and `(postID, createdAt)`.
- No change to `Session`'s recorded address, and no `TRUSTED_PROXIES`
  setting: both arrive with cumulus #439 and #477.
- No Prose-defect fixes beyond the three in Understanding (owner decision
  2). In particular: no public-suffix list or country-code table for
  Google, no source rows for networks Prose does not name (Bing,
  DuckDuckGo, Mastodon, mail clients), no `utm_term`/`utm_content`, no
  trimming or case-folding of stored UTM values, and no reading of the
  referrer's query.
- No paywall change (#453); `canView` is not touched.
- No tracking of the index, pages, feeds, author, category or tag pages.
- No framework change, no new package dependency, no `import MongoKitten`
  in a second app file.
- No updates to other suites' `dropping:` lists, to `AdminPostsTests`, or
  to `DevData.swift`.
- No importer support for `post_views` (#476 retires the importer; Prose
  has no production data).

## Risks

- **Merge conflicts with concurrent sessions** (#483, #445, #462, #475,
  #476, #388). Likely files: `app/config/configure.swift` (the models
  list; #462 adds a model; append at the end and keep it a one-token
  change), `app/models/Post+Destroy.swift` (#475 touches the reply sweep
  and its comment), `app/controllers/PostsController.swift` (#388, #483),
  `app/config/seeds.swift`, `Tests/AppTests/SeedsTests.swift`,
  `bin/demo-m1` and `README.md` (the seeded line changes whenever any
  session adds a model or a seed; `post_views` must stay in
  `app.cumulus.models` order, so re-derive the line after every rebase
  rather than resolving it by hand), and `PostsTestDatabase.swift` /
  `ProseImporter.models` (#476 removes the importer that the test helpers
  borrow `models`, `counts` and `ImportDatabase.drop` from; if it lands
  first, use whatever replaced them). Rebase immediately before `bin/check`
  and before opening the PR.
- **Every post page now does a write.** Suites that assert "no write" on a
  collection they count would break; a grep found only the one
  `PostsControllerTests` test, and it counts six other collections. Run
  the whole suite, not a filter, before the PR.
- **In-memory test requests have no peer address**, so most tests store
  the empty-address hash; only the `.running(port: 0)` test exercises a
  real address. Do not "fix" this by trusting the header when the peer is
  nil: that is the spoofing hole the criterion forbids.
- **Trusting private peers.** With no proxy in front (compose publishing
  the port, Docker's gateway as the peer) a client can choose its hashed
  address with a forged header. This is Rails' default and what the issue
  asks for; the cost is polluted analytics only. It ends with #439/#477.
- **Linux Foundation** may differ in `URLComponents` strictness; step 12
  probes it. Unprobed here.
- **The twin-model failure injection** is unprobed: it relies on `@Model`
  expanding in the test target and on `db prepare` accepting a model list
  swapped after boot. The fallback is in Test Strategy.
- **`@Model` without `updatedAt`** is assumed to work (check an existing
  model without it, or the macro's requirements) — see step 2.
- **Possible framework gap, not blocking:** apps cannot ask Cumulus for a
  purpose key derived from `SECRET_KEY_BASE`, so `ViewerHash` reads the
  variable and repeats the framework's development/testing rule. If a
  second app-side consumer appears, file a `kind:gap`, `needs-adr` issue
  for something like `app.cumulus.secrets.key(purpose:)`; ADR 0073
  (encrypted fields) derives its own key inside the framework and does not
  expose one.
- **Rotating `SECRET_KEY_BASE`** changes every hash, so a returning reader
  counts as a new unique viewer from then on. Inherent in the design
  (Prose has the same property); say so in the model's doc comment.
- **Unbounded growth**: one document per view, forever, as Prose. Out of
  scope by the issue; noted for the M5 demo.

## Complexity Assessment

medium — about five small new app files and eight light edits with no
framework work and no new API, but it touches the hottest public route,
needs three kinds of test setup (pure, in-memory, live-server) plus a
real-database failure injection, and changes seed pins that several
concurrent sessions also move.

## Amendment: review fixes (2026-12-16)

The review of prose-swift#43 (branch `issue-454-page-views` at `62087b5`,
worktree `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-454`, which
now includes prose-swift master through #39) found nothing blocking. The
owner wants the non-blocking findings fixed on the same branch and PR. This
section is appended; nothing above is rewritten. Where it disagrees with
the text above, this section wins. Line numbers are from `62087b5`; find
each site by its content before editing.

### Files

- `app/controllers/PostsController.swift` — fix 1.
- `app/models/Post+Destroy.swift` — fix 2 (comment only).
- `app/helpers/ViewerHash.swift` — fix 3 (comment only).
- `app/helpers/ClientIP.swift` — fix 4.
- `app/models/PostView.swift` — nit A (blank referrer).
- `Tests/AppTests/PostViewsTests.swift` — tests for fix 1, fix 4 and nit A.
- `Tests/AppTests/ClientIPTests.swift` — tests for fix 4.

No other file. No test database helper changes (nit B, below).

### Order

**Fix 1: a page that fails must store no view.** In `show`
(`PostsController.swift`, about lines 98-107) `PostView.record` runs
before the six `async let` reads are awaited: `author`, `category`,
`related`, `previous` and `next` are awaited inside the `render(...)`
argument list, after the insert. A read that throws there (a live post
whose author document is missing: `Identity.find` throws `ModelNotFound`,
a 404) has already stored a view, and the comment above the call says the
opposite.

- Await every `async let` into a `let` first, in the order the arguments
  use them (`author`, `category`, `related`, `previous`, `next`; `tags` is
  already awaited as `tagsByID`), then call
  `await PostView.record(post: post, request: request)`, then
  `return render(PostsShow(...))` with the plain values. `render` does not
  throw and does no I/O, so nothing after the insert can fail the page.
- Rewrite the comment: the view is recorded only after every read of the
  page has succeeded; a 404 or any read that throws records nothing; a
  failed write is logged and the page still answers.
- No change to what is rendered. Do not move the reads out of `async let`
  (they stay concurrent).
- Test, in `PostViewsTests`: "a post page that fails stores no view" — a
  live post whose `authorID` is a fresh `ObjectID()` with no `Identity`
  stored; GET `/posts/<slug>` answers 404 and `PostView.count == 0`. Run
  it against the unfixed controller first and see it fail (count 1); say
  so in the PR.

**Fix 2: the view sweep, comment only.** `Post.destroy(on:)`
(`Post+Destroy.swift`, about lines 45-47) deletes views one round trip
each. Cumulus has no query-wide delete; that is filed as cumulus #506
(`needs-adr`). Put `// TODO(#506): one query-wide delete.` directly above
the `PostView` loop, and add one sentence to the function's doc comment: a
popular post has many views, each deleted in its own round trip until
cumulus #506 lands. No behaviour change, no new test. Leave the comment
and love loops as they are (same pattern, but not this review's finding;
#506 will sweep them together).

**Fix 3: the secret, comment only.** `ViewerHash.key(for:environment:)`
(`ViewerHash.swift`, about lines 42-50) reads `SECRET_KEY_BASE` itself.
The framework API is filed as cumulus #507 (`needs-adr`). Add
`TODO(#507): take the key from Cumulus once it can derive one for an app.`
to the type's doc comment paragraph that begins "Cumulus gives an app no
key", and name #507 there. No behaviour change, no new test. Note in the
doc comment that the switch will change the derived key, and so every
hash, unless #507's derivation is given this file's `info` string; that is
#507's decision.

**Fix 4: one reader, one address text.** `ClientIP.resolve`
(`ClientIP.swift`, about lines 28-30) returns the forwarded hop exactly as
the header spelled it, so `2001:DB8::1` and `2001:db8:0:0:0:0:0:1`, or
`::ffff:203.0.113.7` and `203.0.113.7`, are one reader with two hashes.

- Add `static func canonical(_ address: String) -> String?`:
  1. `guard let text = (try? SocketAddress(ipAddress: address, port:
     0))?.ipAddress else { return nil }`. NIOCore parses with `inet_pton`
     and prints with `inet_ntop` (`NIOCore/SocketAddresses.swift`, the
     `ipAddress` property), so no new dependency and no per-platform
     import; the file already imports NIOCore.
  2. If `text` starts with `::ffff:` and the remainder is a dotted quad
     (the file's private `ipv4(_:)`), return the remainder.
  3. Else return `text`.

  Probed on macOS through `inet_pton`/`inet_ntop` directly, which is what
  NIO calls: `2001:DB8::1` and `2001:db8:0:0:0:0:0:1` both print
  `2001:db8::1`; `0:0:0:0:0:0:0:1` prints `::1`; `::ffff:203.0.113.7` and
  `::FFFF:CB00:7107` both print `::ffff:203.0.113.7`; `010.0.0.1` prints
  `10.0.0.1` on macOS. Linux is unprobed: glibc prints the same IPv6
  forms, but its `inet_pton` refuses `010.0.0.1`. Do not pin a
  leading-zero IPv4 case in a test.
- In `resolve`: the hop is accepted when `canonical(last)` is non-nil and
  that canonical text is returned. Every return of the peer becomes
  `canonical(peer) ?? peer`: the peer text already comes from `inet_ntop`,
  but an IPv4 client on a dual-stack listener arrives as
  `::ffff:a.b.c.d`, which must hash as `a.b.c.d`. Decide trust on the peer
  as today (`isTrustedProxy` already handles the mapped form); only the
  returned text changes. A nil peer still returns nil.
- Update the doc comments: what `resolve` returns is canonical text
  (IPv4 dotted; IPv6 lowercase and compressed; IPv4-mapped IPv6 as IPv4).
  The `TODO(#439)` stays; ADR 0070 normalises the mapped form too.
- Tests, in `ClientIPTests` (pure):
  - trusted peer `10.0.0.2`, hop `2001:DB8::1` and hop
    `2001:db8:0:0:0:0:0:1` → both `2001:db8::1`;
  - hop `::ffff:203.0.113.7` and hop `::FFFF:CB00:7107` → `203.0.113.7`,
    equal to hop `203.0.113.7`;
  - peer path: public peer `::ffff:203.0.113.50` → `203.0.113.50`; trusted
    peer `::ffff:10.0.0.2` with no header → `10.0.0.2`; trusted peer
    `::ffff:10.0.0.2` with hop `198.51.100.7` → `198.51.100.7`;
  - `canonical("unknown")`, `canonical("")` and `canonical("1.2.3")` are
    nil; an unusable hop still falls back to the (canonical) peer.
  - Existing rows that expect an IPv6 hop or peer back verbatim: check
    each still holds (lowercase compressed inputs are already canonical);
    change an expectation only where the input was not canonical, and say
    which in the PR.
- Test, in `PostViewsTests`, extending the live-server address test
  ("the client address is hashed, never stored…"): views sent with
  `X-Forwarded-For: 2001:DB8::1` and `2001:db8:0:0:0:0:0:1` share an
  `ipHash`; views sent with `::ffff:203.0.113.9` and `203.0.113.9` share
  one. Keep the existing "no stored field contains the address" check and
  add the canonical forms to the strings it looks for.
- Existing hashes: nothing is in production, and the seeds hash dotted
  IPv4 text that is already canonical, so `DevViews` and the seed pins do
  not move. Confirm with `SeedsTests`.

**Nit A: a whitespace-only referrer.** `PostView.init(post:request:…)`
(`PostView.swift`, about lines 64-71) stores the `Referer` header as sent,
so a header of spaces is stored as spaces while `ReferrerParser` already
calls it `direct`. Store nil when the header is blank (empty after
trimming whitespace and newlines); a non-blank referrer is still stored
as sent, cut to 2,000. Rails stores the blanks; this is a fourth small fix
under owner decision 2, noted in the property's doc comment. Test in
`PostViewsTests`: GET with `Referer: "   "` → `referrer == nil`,
`source == .direct`, `referrerDomain == nil`. If Vapor or the HTTP parser
strips a whitespace-only header value before the app sees it, the request
test cannot tell the difference: then build the `PostView` from a
hand-made `Request` in the test, or drop the request test and say why.

**Nit B: `post_views` rows left in other suites' databases: left as is.**
Only three places read `PostView` in tests, and each already drops it:
`PostViewsTests` (its own database), `SeedsTests.withSeededApp`, and
`PostsTestDatabase.withApp` (for `PostsControllerTests`). Every other
suite that requests a post page (comments, loves, admin posts, taxonomy,
feeds) leaves a few small documents per run in its own database and
asserts nothing about that collection, so no count can be affected. Adding
`PostView.self` to their `dropping:` lists would touch five or more
support files that the concurrent port sessions also edit, for no test's
benefit. Rule for later: a suite that starts asserting on `post_views`
adds `PostView.self` to its own drop list in the same change. State this
in the PR body.

### Verification

1. `git fetch && git merge origin/master` (or rebase, as the branch has
   been doing) before starting; #476 (retire the importer, prose-swift
   PR #41) is open and removes `ProseImporter`, which `PostViewsTests` and
   `PostsTestDatabase` borrow `models` from. If it has merged, use what
   replaced it.
2. `swift format` the touched files; `bin/check` with MongoDB up, the
   whole suite.
3. `ClientIPTests` in a `swift:6.2-noble` container on its native
   filesystem: this is the proof that glibc prints the same canonical
   IPv6 and mapped forms. If a row differs on Linux, stop and report the
   difference; do not weaken the test to pass.
4. Push to the same PR; add a "Review fixes" paragraph to its body: the
   four fixes, the two nits (one fixed, one left with its reason),
   cumulus #506 and #507, and both gate results.

### Not in this amendment

- No query-wide delete and no framework key API: those are cumulus #506
  and #507, each behind an ADR.
- No change to which peers are trusted, and no walk past the last
  forwarded hop (that is `req.clientIP`, #439).
- No rehash or migration of stored views.
- No change to `Session`'s recorded address.

Complexity of the amendment: low — two comment-only edits, one reorder,
one small pure function, and tests.
