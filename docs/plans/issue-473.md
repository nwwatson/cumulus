# Issue #473: Port: ActivityPub actor, webfinger, collections and the HTTP-signed inbox (follows, likes, replies)

Planned 2026-12-17 against cumulus `origin/master` 6b657ae, prose-swift `origin/master` 42164bb
and prose-rails c176ff7. Line numbers below are from those commits.

## Understanding

Port Prose's hand-written ActivityPub receiving side to prose-swift as **app code**. Nothing
in Cumulus's `Sources/` changes.

What is built, all in prose-swift:

1. **Settings.** A toggle and a username on the settings page, and an RSA-2048 key pair
   generated the first time federation is switched on.
2. **Documents.** Webfinger, the actor, outbox, followers, following, and a post as an
   `Article` when `/posts/:slug` is asked for with an ActivityPub `Accept`.
3. **Signatures.** draft-cavage HTTP Signatures, signing and verifying, RSA-SHA256 with
   PKCS#1 v1.5 padding.
4. **Outbound HTTP.** A guarded client (SSRF guard, pinned address, no redirects, 1 MiB
   cap, https only outside development and testing) and the remote-actor cache.
5. **Inbox.** `POST /activitypub/inbox` with the five handlers (Follow, Undo, Like, Create
   Note, Delete).
6. **`DeliverActivityJob`**, needed here for the `Accept`, reused by #474.
7. **The two badges** and the Pending tab, which then has something to show.

The Ruby was read in full: every file under `app/**/activity_pub/`, plus
`site_setting/activity_pub_configuration.rb`, `fediverse_actor.rb`, `fediverse_like.rb`,
`deliver_activity_job.rb`, the migration `20260918010855_add_activity_pub_federation.rb`,
`config/routes.rb:26-36`, `posts/show.html.erb:7-9` and the settings view `:252-278`.

### Where the Ruby differs from the issue's summary

The plan follows the Ruby in each case.

- **There is no followers table.** A follower is a `fediverse_actors` row with `followed_at`
  set. That one table is also the key cache (`fetched_at`, `public_key_pem`, `key_id`). The
  port keeps one collection.
- **The refetch runs after any verification failure**, including a bad date or digest
  (`request_verifier.rb:12-20`). The plan checks everything that needs no key first, so
  those failures never cause a fetch. The status is the same (401). See Risks, "Hardening".
- **Webfinger also accepts the request's own `Host`** as the domain
  (`webfinger_controller.rb:24`). The answer still names only the configured host. Ported
  as is.
- **`posts/show.html.erb` adds `<link rel="alternate" type="application/activity+json">`**
  while federation is on. The issue does not list it. It is in scope.
- **`Post` has `has_many :fediverse_likes, dependent: :destroy`** (`post/federatable.rb:13`).
  Likes are created here, so `Post.destroy` deletes them here.
- **A reply's parent post must be `published?`**, which is the status, not `live`
  (`inbox_processor.rb:110`).
- **`undo_like` with no known post and no `id`** deletes the actor's likes whose
  `activity_uri` is NULL (`:56-61`). That is an accident of `where(activity_uri: nil)`. The
  port does nothing in that case.

### Two points where prose-swift has already decided

- An unapproved comment emits no `comment.created` webhook and no reply mail. Both happen
  when an admin approves it (`Comment+Moderation.swift:56`, `Comment+Notifiable.swift`).
  Prose fires both at create. The inbox therefore calls neither.
- `Post.bodyHTML` is still `SafeHTML` at 42164bb; no `RichText` body exists yet. The
  issue's note "outgoing objects need a `RichText` expansion closure" (ADR 0075) has
  nothing to expand today. See step 13.

### Framework gaps

Each item the caller asked about was checked against the code. **None blocks this issue.**
Two candidates are listed for the orchestrator to decide; neither is filed.

| Need | Verdict | Evidence |
|---|---|---|
| `Accept` negotiation on `/posts/:slug` | Done in the action, as the issue allows. **Candidate gap G1** | The router matches on method and path only. A second route on the same pair is `RouteError.duplicate` (`Routing/RouteError.swift:12`). The only constraint is `ParamConstraint` on a placeholder (ADR 0010 §3). |
| Raw body for the digest | Exists | `req.body.data` after collection. `Routing/DeferredBody.swift:17-18` says the action reads it "as on any route". |
| `RateLimit(300, …)` on the inbox | Exists | `CumulusData/RateLimit.swift:34,43`, public. ADR 0070 decision 6 writes this exact line (`:704`). It registers `cumulus_rate_limits` for `db prepare` itself. |
| 256 KB cap answering 413 | Exists | `PostRoute.acceptingBody(upTo:)` (`Routing/PostRoute.swift:139`). `DeferredBody.collect` refuses a body over the limit and lets the limit itself pass, which is Rails' `bytesize > MAX_BODY_BYTES`. `"256kb"` is 262,144 bytes (Vapor `ByteCount`, `kb` is a shift of 10). |
| JSON with a custom media type, `Cache-Control`, CORS | A GET action returns Vapor's `Response`. **Candidate gap G2** | `JSONResponse.encodeResponse` always encodes `as: .json` (`JSON/JSONResponse.swift`, last method), which overwrites any `Content-Type` in `headers`. |
| Enqueue with retries | Exists | `Job.maxAttempts` defaults to 5 and `retryDelay` to `attempt⁴ + 2` s (`CumulusQueue/Job.swift:99-105`), which is `:polynomially_longer` without jitter. `JobContext.attempt` and `UnretryableError` exist. |
| Unique indexes | Exist | `Index(\.a, \.b, unique: true)`. The duplicate is an `InsertFailed` with code 11000. `Love.isAlreadyLoved` is the pattern (`app/models/Love.swift`). |
| `EncryptedString?` | Exists | Optional overloads of `init(_:for:of:with:)` and `decrypt(_:with:)` (`CumulusData/EncryptedString.swift:97-117, 217-224`). |

**G1: a header-negotiated answer runs the HTML group's filters.** `/posts/:slug` sits in
the group with `StartFormToken()` (`app/config/routes.swift:69`). That filter sets the
`form_token` cookie whenever the request brought none (`Security/StartFormToken.swift:55-57`),
and `SignedCookiesMiddleware` appends it to whatever the action answers. So a fediverse
server fetching the `Article` receives a `Set-Cookie` on an answer that also says
`Cache-Control: max-age=60, public`. Prose's `ObjectsController` is an
`ActionController::API` and sets none. The filters also load the navigation, one query the
Article does not use.

The acceptance criteria are met without a framework change. The plan adds `Vary: Accept`
so a shared cache keeps the two answers apart. The fix, if wanted, is new routing API
(a route chosen by a request header, Rails' `constraints:`) and would need an ADR.
Recommendation: do not block; record it in the PR.

**G2: `JSONResponse` cannot name a media type.** `application/activity+json` and
`application/jrd+json` come from a hand-built `Response`. That is ordinary for a GET
action; `SubscriberSessionsController.show` already returns one. A `JSONResponse` media
type parameter would be new API (an ADR 0070/0081 amendment) with one caller.
Recommendation: do not file.

Two more facts shape the plan and are not gaps:

- `req.json` answers 415 for anything but `application/json` (`JSON/Request+JSON.swift:62,81`).
  The inbox needs the raw bytes for the digest anyway, so it decodes `req.body.data`
  itself.
- Cumulus has no JSON value type. An activity is arbitrary JSON, and the `Accept` must
  echo part of the `Follow`. The app defines `JSONValue`. #464 (MCP) will want the same
  type; it goes in `app/helpers/` so that port can reuse it.

### RSA

The issue's claim is **verified, and it works on Linux**.

- **Version.** `Package.resolved` in cumulus and in prose-swift pins swift-crypto 4.5.2
  (`da9d28d`).
- **Source** (`.build/checkouts/swift-crypto/Sources/CryptoExtras/RSA/RSA.swift`). The
  issue's line numbers are right:
  - `PublicKey(pemRepresentation:)` `:70`, 2048-bit floor `:98`;
  - `PrivateKey(keySize:)` `:271`, `pemRepresentation` `:294`;
  - `Padding.insecurePKCS1v1_5` `:385`; the PSS defaults `:411-425`;
  - `signature(for:padding:)` `:445`, `isValidSignature(_:for:padding:)` `:498`;
  - `KeySize.bits2048` `:510`.
- **Backend.** `:29-32` aliases the backing types to `BoringSSLRSAPublicKey` and
  `BoringSSLRSAPrivateKey` with no platform condition. RSA is BoringSSL on macOS too, so
  both platforms run the same code.
- **Probed 2026-12-17**, one scratch package, on macOS (Swift 6.4.4) and in
  `swift:6.2-noble` (Swift 6.2.4, aarch64). The results were identical:
  - a generated key is 2048 bits; the private PEM starts `BEGIN RSA PRIVATE KEY` and the
    public PEM `BEGIN PUBLIC KEY`;
  - a PKCS#1 v1.5 signature made in Swift verifies with `openssl dgst -sha256 -verify`
    (OpenSSL 3.6.3 on the host, 3.0.13 in the container);
  - a signature made by `openssl dgst -sha256 -sign` verifies in Swift, with the public
    key given as `BEGIN PUBLIC KEY` and as `BEGIN RSA PUBLIC KEY`;
  - **PKCS#1 v1.5 is deterministic**: Swift's signature over the same bytes with the same
    key equals OpenSSL's byte for byte. The OpenSSL fixture test relies on this;
  - an OpenSSL PSS signature is `false` under `.insecurePKCS1v1_5`, and a PKCS#1 signature
    is `false` under the default padding;
  - a 1024-bit public key throws `CryptoKitError.incorrectParameterSize`; text that is not
    PEM throws `ASN1Error.invalidPEMDocument`; a 3-byte or empty signature is `false`.
    Nothing traps.
- **The manifest line.** Vapor links only the `Crypto` product (`vapor/Package.swift:101`),
  so prose-swift's `Package.swift` must name the package and the product. It adds no
  package to the graph. On macOS it adds the `CryptoExtras` and BoringSSL targets to the
  build; Linux already builds BoringSSL for `Crypto`.
- **Product name.** 4.5.2 has `_CryptoExtras` and `CryptoExtras` (`Package.swift:93-94`).
  `_CryptoExtras` is a one-line `@_exported import CryptoExtras`. The plain name has
  existed since 4.0.0. The plan uses `_CryptoExtras`, as the issue and ADR 0073's sketch
  do.
- **Is an ADR needed?** No. See ADR Coverage.

### Not buildable on Linux today

prose-swift `master` does not type-check on Linux Swift 6.2 until #543 lands. That is out
of scope. This plan's Linux evidence is the RSA probe above. Run the container build of
the port once #543 is in.

## Milestone

**M5** (PRD §5), track E, kept by owner decision 1 (2026-12-15).

The Prose need: prose-swift has no federation. Its markers are
`app/views/components/comment_row.html:10`, `app/views/admin/comments/index.html:34` and
`app/controllers/admin/AdminCommentsController.swift:10-12`. #474 (post federation) cannot
start without this issue's `DeliverActivityJob`, signer and follower records.

## ADR Coverage

**No new Cumulus API surface.** Every piece is prose-swift app code, and accepted ADRs say
so:

- **ADR 0072 decision 9**: "ActivityPub's HTTP Signatures stay in #473", with the reasons.
- **ADR 0073**: the field is `activityPubPrivateKey: EncryptedString?`. Its sketch
  (`:160-186`) gives `generateActivityPubKeyPairIfNeeded(with:)` and
  `activityPubSigningKey(with:)`. Decision 7 gives the key-loss procedure.
- **ADR 0070 decision 6**: `RateLimit(300, per: .seconds(60), name: "activitypub_inbox")`
  inside `formToken: .skip`. Decision 10: `.acceptingBody(upTo:)`.
- **ADR 0074**: outbound HTTP through AsyncHTTPClient is app code. #469 already declared
  the product.
- **ADR 0075 decision 10**: every HTML consumer of a body passes its own expansion
  closure. Not applicable until `Post.bodyHTML` is `RichText` (step 13).
- **ADR 0050 and 0042 decision 4**: ids come from `app.cumulus.baseURL`, never from `Host`.

**The swift-crypto line needs no ADR.** CLAUDE.md's rule ("Adding a dependency requires
an ADR") is about Cumulus's dependency graph, which does not change. For the app:

- ADR 0072 decision 9 says "#473 already records that product as its own port decision";
- ADR 0073's sketch says "prose-swift's manifest names swift-crypto (#473)";
- `docs/issues/m5/README.md:88-90` says "That is a prose-swift `Package.swift` line, not a
  Cumulus change."

I agree with the issue: a port decision, recorded in the PR body. The precedents are the
`swift-cmark` and `async-http-client` lines already in that manifest.

**One naming difference to settle.** ADR 0073 names the public key field
`activityPubPublicKeyPEM`, and its recovery command (`:435-437`) unsets that name. The
task brief calls it `activityPubPublicKey`. The plan uses the ADR's name. See Open
Questions.

## Files to Touch

Paths under **prose-swift** are relative to
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-473`. **[shared]** marks a file
other sessions are editing or are likely to edit (#449, #450, #458, #471, #472); the exact
edit is given so both sides write the same thing.

### cumulus (this worktree)

- `docs/plans/issue-473.md`: this plan.
- `docs/issues/m5/README.md`: tick `- [ ] #473` (`:505`) in the PR that completes the
  port.

No file under `Sources/` or `Tests/` changes.

### prose-swift: manifest and configuration

- `Package.swift` **[shared]**: add
  `.package(url: "https://github.com/apple/swift-crypto.git", from: "4.5.2")` with a
  comment (RSA for ActivityPub, already resolved through Vapor, cumulus#473). Add
  `.product(name: "_CryptoExtras", package: "swift-crypto")` to `App` and to `AppTests`.
  The URL must be the one in `Package.resolved`.
- `Package.resolved`: must not change version. Commit it if SwiftPM rewrites it.
- `app/config/configure.swift` **[shared]**, three edits:
  - append `FediverseActor.self, FediverseLike.self,` as a new last line of
    `app.cumulus.models`;
  - append `DeliverActivityJob.self,` to `app.cumulus.queue.jobs`;
  - add `app.activityPub = .standard(app)` after the `app.outgoingWebhooks` line.
- `app/config/ActivityPubSettings.swift` (new): the transport settings and their
  `Application` storage, shaped like `OutgoingWebhooks.swift`. Fields: `resolver`,
  `blocklist`, the three timeouts (5, 10, 10 s), `deadline`, `maxResponseBytes`
  (1,048,576) and `requireHTTPS`. `.standard(app)` sets `requireHTTPS` to
  `app.environment != .development && app.environment != .testing`.
- `app/config/activitypub_routes.swift` (new): `extension Routes` with `static let`
  values `webfinger`, `activityPubActor`, `activityPubOutbox`, `activityPubFollowers`,
  `activityPubFollowing` and `activityPubInbox`, so the URL builder can use their
  `path()` (ADR 0050).
- `app/config/routes.swift` **[shared]**: two new groups, after the provider-webhook
  group and before `Get("up", …)`. See step 9 for the text.
- `.env.example`: extend the `ENCRYPTION_KEY` comment with the ActivityPub key.
- `README.md` **[shared]**: a "Fediverse" part in Settings, the key-loss procedure, and
  removal of the line "no Fediverse section" (`:412-413`).
- `bin/demo-m1` **[shared]**: append `, fediverse_actors 0, fediverse_likes 0` to
  `EXPECTED` (`:200`).

### prose-swift: models

- `app/models/SiteSetting.swift` **[shared]**: four fields (step 2) and the doc comment.
- `app/models/SiteSetting+ActivityPub.swift` (new): username normalisation, `handle`,
  `generateActivityPubKeyPairIfNeeded(with:)` and `activityPubSigningKey(with:)`, as ADR
  0073 writes them.
- `app/models/SiteSetting+Form.swift` **[shared]**: `activityPubEnabled: Bool` and
  `activityPubUsername: String` in `Form` and `apply`.
- `app/models/SiteSetting+Validations.swift` **[shared]**: one `.custom` rule in
  `siteRules`.
- `app/models/FediverseActor.swift` (new): the remote actor, key cache and follower state.
- `app/models/FediverseLike.swift` (new).
- `app/models/Comment.swift` **[shared]**: `activityPubURI: String?`, its sparse unique
  index, `isFederated`, a `readonlyFields` entry, and the memberwise call in the
  convenience `init`.
- `app/models/Comment+Notifiable.swift`, `app/models/Comment+Moderation.swift`: doc
  comments only (the `TODO(M5)` notes are now answered).
- `app/models/Post+Destroy.swift`: delete the post's `FediverseLike`s.

### prose-swift: ActivityPub services

- `app/services/activitypub/ActivityPub.swift` (new): the namespace `enum ActivityPub`
  and its constants (media types, the public collection, the contexts).
- `app/services/activitypub/ActivityPubURLs.swift` (new): Rails `urls.rb`.
- `app/services/activitypub/HTTPSignature.swift` (new): Rails `signature.rb`.
- `app/services/activitypub/ActivityPubClient.swift` (new): Rails `http_client.rb`. Named
  `Client`, because Vapor exports `HTTPClient`.
- `app/services/activitypub/ActorFetcher.swift` (new): Rails `actor_fetcher.rb`.
- `app/services/activitypub/RequestVerifier.swift` (new): Rails `request_verifier.rb`.
- `app/services/activitypub/InboxProcessor.swift` (new): Rails `inbox_processor.rb`.
- `app/services/activitypub/CommentBody.swift` (new): Rails `comment_body.rb`.
- `app/services/activitypub/ActivityPubDocuments.swift` (new): the `Encodable` documents
  for webfinger, the actor, a collection, the `Article`, `Create` and `Accept`. Rails
  `actor_serializer.rb`, `article_serializer.rb` and `activities.rb` (`create` and
  `accept` only; `update` and `delete` belong to #474).
- `app/services/activitypub/Negotiation.swift` (new): Rails `negotiation.rb`.
- `app/helpers/JSONValue.swift` (new): a `Codable`, `Sendable`, `Equatable` JSON value.

### prose-swift: controllers, filter, job, views

- `app/filters/RequireFederation.swift` (new): Rails `require_federation`.
- `app/controllers/activitypub/WebfingerController.swift`,
  `ActivityPubActorsController.swift`, `ActivityPubCollectionsController.swift`,
  `InboxesController.swift` (new).
- `app/controllers/PostsController.swift`: `show` negotiates.
- `app/helpers/PostsShowResponse.swift` (new): the page or the `Article` behind one type.
- `app/controllers/admin/SettingsController.swift` **[shared]**: generate the pair before
  the save; pass the handle and follower count to the page.
- `app/controllers/admin/AdminCommentsController.swift`: doc comment only.
- `app/jobs/DeliverActivityJob.swift` (new).
- `app/views/admin/settings/edit.html` **[shared]**: the Fediverse fieldset.
- `app/views/components/comment_row.html`: the "via the fediverse" badge.
- `app/views/admin/comments/index.html`: the "Fediverse" badge.
- `app/views/posts/show.html` **[shared with #450]**: the alternate link in `@fill(head)`.
- `app/assets/tailwind/components/_comment.css`: `.comment__federated-badge`, copied from
  prose-rails' stylesheet.

### prose-swift: tests

- `Tests/AppTests/Support/ActivityPubTestDatabase.swift` (new).
- `Tests/AppTests/Support/FediverseStub.swift` (new).
- `Tests/AppTests/Support/ActivityPubTestKeys.swift` (new).
- `Tests/AppTests/Fixtures/activitypub/` (new): the OpenSSL fixture, its `README.md`, and
  the golden JSON files.
- New suites, listed under Test Strategy: `ActivityPubSettingsTests`,
  `ActivityPubDiscoveryTests`, `ActivityPubDocumentsTests`, `HTTPSignatureTests`,
  `ActivityPubClientTests`, `ActorFetcherTests`, `InboxSecurityTests`,
  `InboxRateLimitTests`, `InboxProcessorTests`, `CommentBodyTests`,
  `DeliverActivityJobTests`, `FederatedCommentViewTests`.
- Existing pins that move:
  - `Tests/AppTests/PublishScheduledPostsJobTests.swift` (`:68-70`) **[shared]**: add
    `DeliverActivityJob.name`.
  - `Tests/AppTests/SeedsTests.swift` (`:29`, `:34`) **[shared]**: append
    `, fediverse_actors 0, fediverse_likes 0` to both lines.
  - `Tests/AppTests/AdminPostsTests.swift` (`:826`) **[shared]**: add
    `"POST /activitypub/inbox"` after `"POST /webhooks/sendgrid"`.
  - `Tests/AppTests/AdminSettingsTests.swift` (`:23-45`, `:367-374`) **[shared]**: the two
    new fields in the default values and in both field lists.

## Order of Operations

Three phases. Each ends at a green `bin/check` and can be its own PR to `master`. Open
them one after another, never stacked.

### Step 0: setup

1. Work in `/Users/nwwatson/Projects/full-stack-vapor/prose-swift-473` on
   `issue-473-activitypub`. `git fetch` and rebase on `origin/master` first; several
   sessions are merging.
2. It builds against `../cumulus`, the shared checkout. Do not move that checkout, switch
   its branch or edit it.
3. A fresh worktree has no `app/assets/builds/tailwind.css` (git-ignored). Build it, or
   `PagesControllerTests` fails for that reason alone.
4. Run the tests against the issue's Mongo:
   `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27046/prose_swift_test bin/check`.
5. Look at what has merged since 42164bb:
   - If #450 is in, `Post.featuredImagePath: String?` is now
     `featuredImage: Attachment?`. Step 6 names both forms.
   - If `Post.bodyHTML` has become `RichText`, step 13 applies in full.

### Phase A: settings, keys and documents

**Step 1. Manifest.** Add the swift-crypto lines. Check that `import _CryptoExtras`
compiles in `App` and that `Package.resolved` still says 4.5.2.

**Step 2. Settings fields.** In `SiteSetting`:

```swift
var activityPubEnabled = false
var activityPubUsername = "blog"          // Rails column default
var activityPubPrivateKey: EncryptedString?
var activityPubPublicKeyPEM: String?
```

- A stored document without these keys must load with the defaults. A test pins it.
- Three memberwise calls exist (`SiteSetting.swift:76`, `seeds/DevData.swift:88`,
  `Tests/AppTests/Support/Fixtures.swift:95`). If the macro makes the two optionals
  required parameters, pass `nil` at each.
- `SiteSetting+ActivityPub.swift`:
  - `static func normalizedUsername(_:)`: trim whitespace, lowercase, drop one leading
    `@`. Rails `strip.downcase.delete_prefix("@")`.
  - `handle(host:)`: `"@\(activityPubUsername)@\(host)"`.
  - the two functions from ADR 0073 `:171-186`, unchanged.
- `apply(_:)` normalises the username.
- Validation: a `.custom` rule adding the base message `Activitypub username is invalid`
  unless the name matches `[a-z0-9_]{1,30}` in full. Rails humanises the column that way.
  Check ASCII bytes by hand; `\w` and `isLetter` accept more than the Ruby class does.
  The rule runs on every save, enabled or not, as in Rails.
- **Never** put `activityPubPrivateKey` in a validation rule, an index, a query or a
  `.set`: each traps (ADR 0073). It is written by `save` only.

**Step 3. Generate once.** In `Admin.SettingsController.update`, after `site.apply(form)`
and before the `attach` call that saves, call
`try site.generateActivityPubKeyPairIfNeeded(with: req.application.cumulus.secrets)`.

- It does nothing unless the toggle is on and the key is `nil`.
- Turning federation off keeps the pair. Turning it on again keeps the pair.
- A save that fails validation stores nothing, so no pair is stored either.

**Step 4. Settings page.** Add the Fediverse fieldset between "Search Engines" and
"Payment Configuration", as in Prose (`edit.html.erb:252-278`):

- `<AdminToggle name="activityPubEnabled" …>` and a text input `activityPubUsername` with
  `autocomplete="off"`.
- The strings are Prose's (`config/locales/en.yml:793-802`), word for word, except that
  "Requires APP_HOST" reads "Requires APP_URL".
- The handle and follower box ("Your fediverse handle:", "1 follower" / "N followers")
  shows only when the **stored** document has federation on. That is Rails'
  `persisted? && !activitypub_enabled_changed?`. `page(_:errors:_:)` takes the handle and
  the count as a new optional argument; `edit` and the invalid branch of `update` compute
  them.

**Step 5. URLs.** `ActivityPub.URLs`, built from `app.cumulus.baseURL`:

- `host`: the origin without its scheme (`example.com`, or `example.com:8443` when the
  origin has a port). This is the `acct:` authority.
- `hostName`: the host without a port. `post(for:)` compares it.
- `base`, `actor`, `keyID` (`actor + "#main-key"`), `inbox`, `outbox`, `followers`,
  `following`, `post(_:)`, `tag(_:)`, `upload(_:)`. Every path comes from a `Routes`
  value through `baseURL.absolute(…)`.
- `absolute(_:)`: a string starting with `/` and not `//` gets `base` in front. Anything
  else is returned unchanged.
- `post(for:on:)`: parse the URI strictly, require the host to equal `hostName`, match the
  path against `/posts/<slug>` with an optional trailing `/` (the slug rule is
  `[a-z0-9]+(?:-[a-z0-9]+)*`), then look the slug up in `Post.live`. `nil` otherwise. The
  scheme and port are not compared, as in Rails.

**Step 6. Documents.** `Encodable` structs whose keys are Prose's, with `nil` values
omitted (Ruby's `.compact`).

- **Webfinger**: `subject`, `aliases` (the actor URL, the base URL), `links` (`self` with
  type `application/activity+json`; `http://webfinger.net/rel/profile-page` with type
  `text/html`).
- **Actor** (`actor_serializer.rb:10-31`):
  - `@context` is the two-element array.
  - `type` is `Person`.
  - `summary` is the site description HTML-escaped (`&`, `<`, `>`, `"`, and `'` as
    `&#39;`).
  - `endpoints.sharedInbox` is the inbox URL.
  - `manuallyApprovesFollowers` is `false`; `discoverable` is `true`.
  - `publicKey` has `id`, `owner` and `publicKeyPem`.
  - `icon` (`type`, `mediaType`, `url`) is present only with a `defaultOGImage`.
- **Collection**: `@context`, `id`, `type` (`OrderedCollection`), `totalItems`, and
  `orderedItems` only for the outbox.
- **Article** (`article_serializer.rb:12-28`):
  - `summary` is the escaped subtitle, absent when blank.
  - `published` is absent when `nil`. `updated`, `to` and `cc` are always there.
  - `tag` is one Hashtag per tag, in `post.tagIDs` order: `"#" +` the name without
    spaces, and the tag's URL.
  - `attachment` is `[]`, or one Image for the featured image: `featuredImage` if #450
    has merged; else `featuredImagePath` with the media type taken from the extension.
  - `content` for a public post is the body with every `href` and `src` made absolute
    (step 13).
  - `content` for any other visibility is
    `<p>{seoDescription}</p><p><a href="{url}">Read the full post on {site name}</a></p>`,
    each value escaped. **Never the body.**
- **Create**: `id` is the post URL plus `#create`; `actor`; `published`; `to`; `cc`; and
  `object`, the Article without `@context`.
- **Accept**: `id` is the actor URL plus `#accepts/<uuid>`; `object` is the Follow's `id`,
  `type`, `actor` and `object` keys only, as `JSONValue`s. The UUID is a parameter so a
  test can fix it.
- Dates are ISO 8601 UTC with no fraction (`Date.iso8601` in `Date+Prose.swift`).

**Step 7. Filter and GET controllers.**

- `RequireFederation`: read `SiteSetting.first`, throw `Abort(.notFound)` unless it is
  enabled, then set `Current.site`.
- Every document is a `Response` with `Content-Type: application/activity+json` and
  `Cache-Control: max-age=60, public`. Write both as literal header strings.
- Webfinger is `application/jrd+json` with `Access-Control-Allow-Origin: *` and no
  `Cache-Control`. It answers 404 for a missing or foreign `resource`. The rule is
  `webfinger_controller.rb:19-25`:
  - the actor URL matches exactly;
  - otherwise strip `acct:`, then one leading `@`, and split once on `@`;
  - the name is compared lowercased; the domain, lowercased, must be `URLs.host` or the
    request's `Host`.
- Outbox: `totalItems` is the count of live posts; `orderedItems` is the 20 newest
  (`Post.byPublicationDate.limit(20)`) as `Create`s without `@context`.
- Followers: the count of actors with `followedAt` set. Following: 0.
- `FediverseActor` (step 10) is needed for the followers count. Create the model in this
  phase.

**Step 8. The Article at `/posts/:slug`.** In `PostsController.show`, first thing:

```swift
if ActivityPub.Negotiation.wantsActivity(request), Current.site.value.activityPubEnabled {
    let post = try await Post.live.find(\.slug, slug, on: request.db)
    return PostsShowResponse.activity(article response)
}
```

- `wantsActivity` is true when `Accept` contains `application/activity+json` or
  `application/ld+json` as a substring (`negotiation.rb:5`).
- The Article answer records **no** `PostView`, and adds `Vary: Accept` (see G1).
- `show` keeps returning `some AsyncResponseEncodable`. Wrap the two answers in a concrete
  `PostsShowResponse` enum that conforms to `AsyncResponseEncodable`. Do **not** change
  the return type to `any`: Swift 6.2.4 on Linux hangs on that shape (#194, #208).
- With federation off the same request gets the HTML page.
- `posts/show.html` gains, inside `@fill(head)`,
  `<link rel="alternate" type="application/activity+json" href={ post URL }>` when
  federation is on.

**Step 9. Routes.** In `routes.swift`:

```swift
// ActivityPub (cumulus#473): 404 while federation is off. No cookie, no
// form token; an inbox delivery's HTTP signature is its credential.
Group(before: RequireFederation(), errors: .json) {
    webfinger
    activityPubActor
    activityPubOutbox
    activityPubFollowers
    activityPubFollowing
}
Group(
    before: RequireFederation(), RateLimit(300, per: .seconds(60), name: "activitypub_inbox"),
    formToken: .skip, errors: .json
) {
    activityPubInbox
}
```

- `activityPubInbox` is
  `PostRoute("activitypub/inbox", ActivityPub.InboxesController.create).acceptingBody(upTo: "256kb")`.
- `RequireFederation` comes first, so a disabled site counts nothing and answers 404, as
  Rails' filter order does.
- The paths are Prose's: `/.well-known/webfinger`, `/activitypub/actor`, `/outbox`,
  `/followers`, `/following`, `/inbox`.
- Phase A may register the inbox route only in Phase C.

*Phase A is verifiable by:* `ActivityPubSettingsTests`, `ActivityPubDiscoveryTests`,
`ActivityPubDocumentsTests`, and the moved pins.

### Phase B: signatures, client, actor cache

**Step 10. `FediverseActor` and `FediverseLike`.**

```swift
@Model("fediverse_actors")
struct FediverseActor {
    var id: ObjectID
    var uri: String
    var inboxURL: String?
    var sharedInboxURL: String?
    var keyID: String?
    var publicKeyPEM: String?
    var username: String?
    var name: String?
    var profileURL: String?
    var followedAt: Date?       // set while it follows us
    var fetchedAt: Date?        // when the document was last fetched
    var identityID: ObjectID?   // the Identity its replies are written as
    var createdAt: Date
    var updatedAt: Date
}
```

- Indexes: `Index(\.uri, unique: true)`, `Index(\.keyID)`, `Index(\.followedAt)`.
- **`readonlyFields`: `[\.followedAt, \.identityID]`** (ADR 0061). The fetcher refreshes a
  document with a full `save` of a copy read earlier. Without this, a refetch racing a
  `Follow` would write the old `nil` back over `followedAt`. Both fields are written only
  by `updateAll`.
- Helpers:
  - `isStale(now:)`: `fetchedAt` is `nil` or older than one day;
  - `domain`: the URI's host;
  - `handle`, `displayName`;
  - `follow(now:on:)` and `unfollow(on:)`: conditional `updateAll`s;
  - `static var followers`;
  - `static func unfollowInbox(_:on:)`: followers whose `inboxURL` or `sharedInboxURL`
    equals the URL (`Condition.or`);
  - `ensureIdentity(on:)`, described in step 16.
- `FediverseLike`: `postID`, `actorID`, `activityURI: String?` and the timestamps.
  Indexes: `Index(\.postID, \.actorID, unique: true)` and `Index(\.actorID)`.
  `isAlreadyLiked(_:)` is modelled on `Love.isAlreadyLoved`.

**Step 11. `HTTPSignature`.** A port of `signature.rb`, with these rules.

- `digest(_ body: Data) -> String`: `"SHA-256=" +` the base64 of the SHA-256.
- `sign(method:url:key:keyID:body:date:)` returns the headers to add:
  - `Host`: the host, with `:port` only when the port is not the scheme's default;
  - `Date`: RFC 1123, GMT;
  - `Digest`: only when there is a body;
  - `Signature`:
    `keyId="…",algorithm="rsa-sha256",headers="(request-target) host date[ digest]",signature="<base64>"`.
  - The signing string is one `name: value` line per name, joined by `\n`, with no final
    newline. `(request-target)` is the lowercased method, a space, then the path and
    query.
  - **Every `signature(for:padding:)` call passes `.insecurePKCS1v1_5`.**
- `Verifier(method:path:headers:body:)`:
  - parses the header with Prose's rule, every `name="value"` pair (`(\w+)="([^"]*)"`).
    An absent or blank header throws `notSigned`.
  - `keyID` throws when the pair is missing.
  - `checkRequest(now:)` needs no key and runs in this order:
    1. the algorithm is absent, `rsa-sha256` or `hs2019`, exact match;
    2. the covered names (`headers`, lowercased, split on whitespace, default `date`)
       include `(request-target)`, `host`, `date`, and `digest` when the body is not
       empty;
    3. the `Date` header parses as RFC 1123 and lies within `now − 12 h ... now + 1 h`,
       both ends included;
    4. when the body is not empty, one comma-separated part of `Digest` starts with
       `SHA-256=` and equals the computed digest, **compared in constant time**. Use a
       length check and then an XOR fold over the UTF-8 bytes; never `==` on `String`.
  - `verify(publicKeyPEM:now:)` runs `checkRequest`, builds the signing string from the
    covered names in the order the header gives them, and checks the signature with
    `.insecurePKCS1v1_5`.
    - A covered header that is absent throws.
    - A header with several lines is joined with `", "`.
    - A key that does not parse, or is under 2048 bits, throws `invalidKey`. Prose
      accepted any size; this is the issue's stated divergence.
    - Base64 that does not decode, or a wrong signature, throws `mismatch`.
  - `VerificationError` is a typed struct carrying Prose's message. The messages are for
    the log, never the answer.
- Parse the HTTP date with a fixed-format parser (`en_US_POSIX`, GMT), not a
  locale-dependent one. Ruby's `Time.httpdate` also reads RFC 850 and asctime dates; the
  port reads RFC 1123 only, which is what every fediverse server sends. Record it in the
  PR.

**Step 12. `ActivityPub.Client`.** A port of `http_client.rb` on AsyncHTTPClient, shaped
like `WebhookSender.post` (`app/services/webhooks/WebhookSender.swift:64-125`).

- `get(_ url:) -> JSONValue` and `post(_ url:body:)`. Both take the settings, the site's
  signing key (optional) and `now`.
- The steps, in order:
  1. Parse the URL with `URL(string:)`. The scheme must be `https`, or `http` when
     `requireHTTPS` is false. Otherwise throw `"URL must be https"` **before any lookup**.
  2. `UrlGuard.resolve(host, resolver:, blocklist:)`. Its messages pass through.
  3. One `HTTPClient` per request with `redirectConfiguration: .disallow`, the three
     timeouts, and `dnsOverride = [host: address]` unless the host is a literal.
  4. Headers: `Accept` (Prose's `ACCEPT` constant), `User-Agent: Prose (+<base URL>)`,
     and for a POST `Content-Type: application/activity+json`. When the site has a key,
     add `HTTPSignature.sign`'s headers. GETs are signed too.
  5. `execute(_:timeout:)`, then `response.body.collect(upTo: maxResponseBytes)`. A longer
     body throws `"Response from <url> is too large"`.
  6. A status outside 200...299 throws `"<url> returned <status>"` with the status. A 3xx
     is such an error; nothing follows it.
  7. `get` decodes the body as `JSONValue`, else `"Response from <url> is not JSON"`.
  - Shut the client down on every path. Map a cancelled task to `CancellationError`.
- `ActivityPub.HTTPError` is `Error, Equatable` with `message` and `status: Int?`.
- Do **not** refactor `WebhookSender` to share this code (Non-Goals).

**Step 13. Article body.** At 42164bb `Post.bodyHTML` is `SafeHTML`, the sanitizer's
canonical output.

- Make each `href` and `src` absolute by walking `CanonicalHTML.tokens` and rewriting
  those attribute values with `URLs.absolute`.
- If `Post.bodyHTML` is `RichText` when you implement, pass an expansion closure as ADR
  0075 decision 10 requires. Its rules are `article_serializer.rb:44-60`:
  - an image becomes `<img src="<absolute URL>" alt="<caption or filename>">`;
  - another file becomes a link to it;
  - an X post or a YouTube video becomes a link to its URL;
  - anything else becomes its escaped plain text.
- If it is still `SafeHTML`, leave a `TODO(cumulus#451/#452)` at the call site naming
  those rules.

**Step 14. `ActorFetcher` and `RequestVerifier`.**

- `ActorFetcher.fetch(_ uri:, refresh:)`:
  - Return the cached actor when there is one, `refresh` is false and it is not stale.
  - Otherwise `client.get(uri)`, then check the document:
    - `type` is one of Person, Service, Application, Group, Organization, else
      `"<uri> is not an ActivityPub actor"`;
    - **`id` equals the URI asked for**, else `"Actor id does not match <uri>"`.
  - Read the attributes (`actor_fetcher.rb:37-51`):
    - `publicKey` may be an array; take the first.
    - **Unless it is an object whose `owner` equals the document's `id`, treat it as
      empty**: `keyID` and `publicKeyPEM` become `nil`.
    - `name` has its tags stripped (`StripTags.text`).
    - `profileURL` is `url` when that is a string, else `id`.
    - `fetchedAt` is now.
  - Store: update the cached actor's fetched fields and `save`; or `create` a new one,
    and on the unique index's refusal (code 11000 on `uri`) read the winner back.
- `ActorFetcher.forKeyID(_:refresh:)`:
  - Without `refresh`, return the actor cached under that `keyID` when it is not stale.
  - Otherwise fetch the part of the key id before `#` with `refresh: true`, and require
    the result's `keyID` to **equal** the key id, else
    `"Key <id> does not belong to <uri>"`.
- `RequestVerifier.verify(_:body:now:)`:
  1. Build the `Verifier`.
  2. **`checkRequest(now:)` first.** A request that fails without a key never causes a
     fetch.
  3. `actor = forKeyID(verifier.keyID)`.
  4. `verify`. On failure:
     - if `actor.fetchedAt` is within the last 60 s, rethrow;
     - otherwise `forKeyID(…, refresh: true)` and verify **once** more.
  5. An `HTTPError` becomes a `VerificationError`
     (`"Could not fetch signing actor: …"`).

*Phase B is verifiable by:* `HTTPSignatureTests`, `ActivityPubClientTests`,
`ActorFetcherTests`.

### Phase C: inbox, handlers, delivery, badges

**Step 15. `InboxesController.create`.** Returns `HTTPStatus`, so each answer has an
empty body, as Rails' `head`. The order is fixed:

1. (Before the action: `RequireFederation` 404, `RateLimit` 429, then the body step's
   413.)
2. `body = req.body.data` as `Data`.
3. Decode `JSONValue`. It must be an object whose `type` is a string. Otherwise **400**.
4. `RequestVerifier.verify`. On a `VerificationError`:
   - if `type` is `Delete` and `object` equals the activity's actor, answer **202**
     (`inboxes_controller.rb:30-33`);
   - otherwise log `[ActivityPub] Rejected inbox delivery: <message>` at info and answer
     **401**.
5. The activity's actor (`actor`, or `actor.id` when it is an object) must equal the
   verified actor's `uri`. Otherwise **401**.
6. `InboxProcessor.process`, then **202**.

The method and path the verifier gets are `req.method` and the request target as sent
(the path, plus `?query` when there is one).

**Step 16. `InboxProcessor`.** One function per type; any other type does nothing. The
verified actor is the only trusted fact.

- **Follow.** The target (`object`, or `object.id`) must be our actor URL.
  `actor.follow(now:)`. Then, when the actor has an `inboxURL`, enqueue
  `DeliverActivityJob(inboxURL:, body:)` with the `Accept` as JSON text.
- **Undo.**
  - When `object` is an object, require its `actor` to be absent or equal to the actor's
    URI. A `Follow` of our actor unfollows. A `Like` deletes this actor's like of the post
    the like names, or, when no post matches, its like with that `activityURI`. It deletes
    nothing when there is neither a post nor an id (see Understanding).
  - When `object` is a string, delete this actor's likes with that `activityURI`.
- **Like.** `URLs.post(for:)` of the target. Create the like with
  `activityURI = activity.id`. The unique index's refusal means it exists.
- **Create.** Every condition must hold, else nothing happens:
  - `object` is an object with `type == "Note"`;
  - its `attributedTo` equals the actor's URI;
  - its `id`'s host is not empty and equals the actor's host;
  - the Note or the activity is public: `to` or `cc` (a string or an array) contains
    `https://www.w3.org/ns/activitystreams#Public`, `as:Public` or `Public`;
  - no comment has that `activityPubURI`;
  - the reply target (`inReplyTo`, or its `id`) is either a live post
    (`URLs.post(for:)`), or a comment that is top-level, not deleted, found by
    `activityPubURI`, and whose post's status is `.published`;
  - the converted body is not blank.

  Then `create` the comment with `identityID` from `actor.ensureIdentity`, the parent (if
  any), `approved: false` and `activityPubURI`. A duplicate-key refusal on
  `activityPubURI` means a concurrent delivery won; ignore it. Rethrow any other failure.
- **Delete.**
  - When the target is the actor's own URI: unfollow and delete its likes.
  - Otherwise, when the actor has an identity: soft-delete the comment with that
    `activityPubURI` **and that identity**, unless it is already deleted.
- **`ensureIdentity`.**
  1. Return the identity when `identityID` is set.
  2. Otherwise create an `Identity`: the name is the display name cut to 100 characters;
     `websiteURL` is the profile URL when it starts with `http://` or `https://`;
     `isAuthor` is false.
  3. Claim it with
     `FediverseActor.where(\.id == id, \.identityID == nil).updateAll(.set(\.identityID, …))`.
  4. If the claim matched nothing, delete the new identity and read the winner's.
- Likes are deleted one by one. There is no query-wide delete until cumulus#506.

**Step 17. `CommentBody.fromHTML(_:username:)`.** A port of `comment_body.rb` on the
sanitizer's tree, as `PlainText` is.

1. `HTMLSanitizer.post.sanitize(html)`, then `CanonicalHTML.parse`. The preset keeps
   `p`, `br`, `span`, `a` and the `class` attribute, and drops `script` and `style` with
   their content (`SanitizerAllowlist.swift:48,69,183`).
2. Drop a `span` whose classes include `h-card`, or an `a` whose classes include
   `mention`, when its text, trimmed and lowercased, is `"@" + username`.
3. `br` becomes `\n`. `p` becomes its text plus `\n\n`. Everything else becomes its text.
4. Replace `[ \t]+\n` with `\n` and three or more newlines with two. Trim. Truncate to
   5,000 characters, the last three being `...` (Rails' `truncate`).

The result is stored as the comment's Markdown and shown through
`HTMLSanitizer.comment`, like any comment. No remote HTML is ever stored.

**Step 18. `Comment`.**

- `var activityPubURI: String?`, with `Index(\.activityPubURI, unique: true, sparse: true)`.
- Add it to `readonlyFields`. It is set by `create` only, and `softDelete` and the owner's
  edit are full saves.
- `var isFederated: Bool { activityPubURI != nil }`.
- The existing `.custom` rule already requires a new reply's parent to exist, be on the
  same post and not be deleted. That agrees with the reply-target rule.

**Step 19. `DeliverActivityJob(inboxURL: String, body: String)`.** `maxAttempts` is 5 and
the backoff is the default; both are Rails'.

1. Read the site. Return when federation is off.
2. Decrypt the signing key and `client.post`.
3. On an `HTTPError`:
   - status 410: `FediverseActor.unfollowInbox`, then return;
   - any other 4xx except 429: log a warning
     (`[ActivityPub] <inbox> rejected delivery: <message>`) and return;
   - anything else (429, 5xx, no answer): on the last attempt
     (`job.attempt >= Self.maxAttempts`) log `[ActivityPub] Giving up delivering to
     <inbox>: <message>` and return; otherwise rethrow.

Rails' `retry_on` block swallows the last failure in the same way, so no failed job is
left behind. Any error that is not an `HTTPError` (a key that will not decrypt, a Mongo
failure) is thrown and parked after five attempts.

**Step 20. Badges.**

- `comment_row.html`: after the `<time>`, when `comment.isFederated`,
  `<span>&middot;</span>` and `<span class="comment__federated-badge">via the fediverse</span>`.
  Remove the `TODO` comment.
- `admin/comments/index.html`: after the author name, the status badge component with
  the text `Fediverse` and the classes `bg-violet-100 text-violet-800`, small size.
- Copy the `.comment__federated-badge` rule from prose-rails' comment stylesheet.

**Step 21. Docs.**

- README:
  - the routes;
  - the settings (the toggle, the username, that the pair is generated once and never
    replaced);
  - what is and is not federated;
  - that `APP_URL` must be the site's permanent origin;
  - that the proxy must pass `Host`, `Date`, `Digest` and `Signature` through unchanged,
    and that `TRUSTED_PROXIES` matters for the inbox limit;
  - the differences from Prose listed in the PR.
- The key-loss procedure, from ADR 0073 decision 7, beside `ENCRYPTION_KEY` in the README
  and in `.env.example`: run
  `db.site_settings.updateOne({}, {$unset: {activityPubPrivateKey: "", activityPubPublicKeyPEM: ""}})`,
  then save the settings page with federation on. A new pair is generated. Remote servers
  reject our signatures until they refetch the actor.

**Step 22. Close out.** Tick #473 in cumulus `docs/issues/m5/README.md`. The PR body
records:

- the `bin/check` result;
- the swift-crypto port decision;
- G1 and G2;
- the deliberate differences: the 2048-bit floor, key-free checks before any fetch,
  `Vary: Accept`, RFC 1123 dates only, the `undo_like` guard;
- the Mastodon manual check.

## Test Strategy

Swift Testing in prose-swift's `AppTests`, against a real MongoDB. Each suite has its own
database through `SiteTestDatabase` and skips cleanly when Mongo is absent, as the
existing suites do. No mocked driver. No cumulus test changes.

### Test infrastructure

**Remote servers are local stubs behind the injected resolver.** There are exactly two
injection points, both in `app.activityPub` (`ActivityPubSettings`):

- `resolver`: a `HostResolver`. Tests pass one answering `127.0.0.1` for every name.
- `blocklist`: tests pass `UrlGuard.Blocklist.standard` without `127.0.0.0/8`.

`UrlGuard` itself is unchanged; it already takes both as parameters (#469).

- **`FediverseStub`** is a second Vapor `Application` on `127.0.0.1`, port 0, like
  `WebhookReceiver`. The test can replace the actor documents it serves at any time, which
  is how a key is rotated. It has an `/inbox` that records each POST's headers and raw
  body, a `/redirect` answering 302 to `/landed`, and a path serving a body of any length.
  It records every request. Do not change `WebhookReceiver`; it is shared.
- **The stub's names.** A stub is addressed as `http://remote.example.test:<port>/…`.
  `.test` never resolves, so a request that arrives proves the pinned address was used.
  An actor's `id` is that URL, so "the id equals the URI asked for" holds.
- **https-only does not break the stubs.** `ActivityPubSettings.standard(app)` sets
  `requireHTTPS` to false in `.testing` and `.development`. The https rule is tested
  directly: a client built with `requireHTTPS: true` refuses an `http://` URL. One more
  test pins `.standard` for a `.production`, a `.development` and a `.testing` app.
- **`ActivityPubTestKeys`** holds three RSA-2048 keys as `static let`s, made once per
  process: the site's, a remote actor's and a stranger's. Key generation is slow in debug
  builds; no test generates its own except the settings test, which must.
- **`ActivityPubTestDatabase.withApp`** boots `configureServices`, runs `db prepare` in
  process, and stores a site with federation on and the site test key (encrypted for
  that document's id). It sets `app.activityPub` to a stub's settings. It has a helper
  that builds a signed inbox request: method, path, `Host: prose.test`, `Date`, `Digest`
  and `Signature` for a key and key id.
- Requests go through `app.testing()`. `DeferredBody` checks a collected body's size
  itself (its step 3), so the 413 shows in the in-memory tester.
- **The rate-limit suite has a database of its own.** The in-memory tester has no peer
  address, so every request counts in the one bucket `activitypub_inbox:unknown:<minute>`.
  A suite that fills it would give 429 to every other inbox test in the same database.

### The OpenSSL fixture (independent verification)

Generated **once**, by hand, with the `openssl` CLI, and checked in under
`Tests/AppTests/Fixtures/activitypub/openssl/`. The directory's `README.md` records the
OpenSSL version and these commands:

```sh
openssl genrsa -out private_key.pem 2048
openssl rsa -in private_key.pem -pubout -out public_key.pem                    # BEGIN PUBLIC KEY
openssl rsa -in private_key.pem -RSAPublicKey_out -out public_key_pkcs1.pem    # BEGIN RSA PUBLIC KEY
openssl genrsa -out k1024.pem 1024 && openssl rsa -in k1024.pem -pubout -out public_key_1024.pem && rm k1024.pem
printf '%s' '{"type":"Follow"}' > body.json
openssl dgst -sha256 -binary body.json | openssl base64 -A > digest.b64
# signing_string.txt: four lines joined by \n, no final newline:
#   (request-target): post /inbox
#   host: remote.example
#   date: Tue, 15 Dec 2026 10:00:00 GMT
#   digest: SHA-256=<digest.b64>
openssl dgst -sha256 -sign private_key.pem signing_string.txt | openssl base64 -A > signature.b64
openssl dgst -sha256 -sign private_key.pem -sigopt rsa_padding_mode:pss -sigopt rsa_pss_saltlen:32 \
  signing_string.txt | openssl base64 -A > signature_pss.b64
```

- `private_key.pem` is a test-only key. The README says so, so a secret scanner's report
  can be dismissed.
- The tests read the files through `#filePath`. They never run `openssl`.
- The fixture is never regenerated from Swift output.

### Suites and cases

**`ActivityPubSettingsTests`**
- `federationIsOffByDefaultWithNoKeys`; `storedDocumentWithoutTheFieldsLoads`.
- `enablingGeneratesAPairOnce`: the first save with the toggle on stores a private key
  that decrypts to a 2048-bit key whose public half is the stored PEM. A second save, a
  save with the toggle off, and a save turning it on again all leave both values
  byte-identical.
- `privateKeyIsEncryptedAtRest`: the raw document's value starts `v1:` and no raw
  document contains `PRIVATE KEY`.
- `usernameIsNormalised` (`" @Blog "` becomes `blog`).
- `usernameIsValidated`: empty, 31 characters, `a-b`, `é` and `a b` give
  `Activitypub username is invalid`. A failed save generates nothing.
- `pageShowsTheSection`, `handleAndFollowerCountShowOnlyWhenStoredEnabled`.

**`ActivityPubDiscoveryTests`**
- `everyEndpointIs404WhileDisabled`: the five GETs and the inbox POST.
- `postURLServesHTMLToActivityClientsWhileDisabled`.
- `webfinger`, parameterised:
  - 200 for `acct:blog@prose.test`, `@blog@prose.test`, `blog@prose.test`,
    `acct:BLOG@PROSE.TEST` and the actor URL;
  - 404 for another name, another host and a missing `resource`.
  - The 200 is `application/jrd+json` with `Access-Control-Allow-Origin: *`.
- `idsUseTheConfiguredBaseURLWhateverTheHost`: every GET sent with `Host: evil.example`
  answers with `http://prose.test/…` ids only.
- `postURLServesTheArticle`: `application/activity+json`,
  `Cache-Control: max-age=60, public`, `Vary: Accept`, and **no `PostView` stored**.
  Do not assert that `Set-Cookie` is absent; see G1.
- `ldJSONAcceptIsAnActivityAccept`.
- `draftAndScheduledPostsAre404ForActivityClients`.
- `browsersGetHTMLWithTheAlternateLink`.

**`ActivityPubDocumentsTests`** (golden JSON)
- Goldens in `Fixtures/activitypub/`: `webfinger.json`, `actor.json`,
  `actor_with_icon.json`, `outbox.json`, `followers.json`, `following.json`,
  `article_public.json`, `article_members_only.json`, `article_paid_only.json`,
  `accept.json`.
- **Write them by hand from the Ruby serializers, key by key.** Never paste the Swift
  output. Prose cannot be run here to produce them.
- Compare parsed values (`JSONValue ==`), not bytes. `JSONEncoder`'s key order is not
  fixed and JSON objects are unordered. On failure print both sides with sorted keys.
- Fixture posts are stored with `insert` and fixed timestamps, so the dates are literal.
- Cases:
  - one per golden;
  - `nonPublicArticleCarriesNoBodyText`: the body's marker sentence is absent, and the
    teaser and link are present, for both gated visibilities;
  - `outboxListsTheTwentyNewestLivePostsOnly`: 21 live posts, one draft and one scheduled
    give `totalItems` 21 and 20 items;
  - `followersPublishesOnlyACount`;
  - `relativeLinksAndImagesBecomeAbsolute`.

**`HTTPSignatureTests`** (no Mongo)
- `ourSignatureEqualsOpenSSLs`: `sign` with the fixture key, URL, body and date produces
  a signing string equal to `signing_string.txt` and a signature equal to `signature.b64`.
  **This is the independent-verification criterion.**
- `verifiesAnOpenSSLSignature`: once with `public_key.pem`, once with
  `public_key_pkcs1.pem`.
- `refusesAPSSSignature` (`signature_pss.b64`).
- `refusesAKeyUnder2048Bits` (`public_key_1024.pem`) and `refusesAnInvalidKey`.
- `digestMatchesOpenSSL` (`digest.b64`).
- `refusesAnUnsignedRequest`, `refusesAMissingKeyID`.
- `refusesAnUnsupportedAlgorithm` (`hmac-sha256`), `acceptsHs2019AndNoAlgorithm`.
- `mustCover`, parameterised: remove `(request-target)`, `host`, `date`, and `digest`
  with a body, one at a time.
- `coveredHeaderThatIsAbsentIsRefused`.
- `dateWindow`, parameterised with an injected `now`:
  - accepted at 12 h past exactly and 1 h ahead exactly;
  - refused one second beyond each;
  - refused for an unparsable date.
- `digestMismatchIsRefused`, `digestHeaderWithSeveralAlgorithms`.
- `refusesATamperedBody`, `refusesAnotherPath`, `refusesAnotherKey`.
- `nonDefaultPortIsInTheHostHeader`, `extraCoveredHeaderIsVerified` (`content-type`).

**`ActivityPubClientTests`** (stub server, no Mongo)
- `postIsSignedAndPinned`: the request arrives at the stub with
  `Host: remote.example.test:<port>`, `Content-Type: application/activity+json`, a
  `Digest` of the body and a `Signature` that `Verifier` accepts with the site's public
  key.
- `getIsSigned`: covers `(request-target) host date`.
- `getParsesJSON`, `notJSONIsAnError`.
- `rebindCannotMoveTheConnection`: a resolver answering `127.0.0.1` and then `10.0.0.5`,
  with `10.0.0.0/8` blocked. One lookup, and the request arrives.
- `privateAddressIsRefused`, parameterised, each with the standard blocklist and **zero
  requests at the stub**: a name resolving to `10.0.0.5`; the literals `127.0.0.1`,
  `169.254.169.254` and `[::1]`; the names `localhost` and `x.internal`.
- `redirectIsNotFollowed`: the error carries 302 and `/landed` is never requested.
- `responseOverOneMebibyteIsRefused`; `responseOfExactlyOneMebibyteIsRead`.
- `non2xxCarriesTheStatus`.
- `httpIsRefusedWhenHTTPSIsRequired`: zero lookups, zero requests.
- `standardSettingsRequireHTTPSOutsideDevelopmentAndTesting`.

**`ActorFetcherTests`**
- `fetchesAndCaches`: a second call makes no request.
- `staleActorIsRefetched`: `fetchedAt` set 25 hours back.
- `refusesADocumentWhoseIDDiffers`, `refusesANonActor`.
- `ignoresAKeyOwnedBySomeoneElse`: the stored `keyID` and PEM are `nil`.
- `keyIDMustMatch`: the document's key id differs from the one asked for.
- `nameIsStrippedOfTags`, `publicKeyArrayUsesTheFirst`.
- `refreshKeepsFollowedAtAndIdentity`.

**`InboxSecurityTests`**: each case states the status **and** that nothing was written
(no follower, like or comment, and an empty queue).
- 413: a body of 262,145 bytes. A body of exactly 262,144 bytes is not 413.
- 400: text that is not JSON, a JSON array, an object without `type`, `type` not a
  string, and 600 nested arrays (must not crash).
- 401:
  - `unsigned`;
  - `missingCoveredHeader`, parameterised over the four;
  - `dateOutsideTheWindow`: 13 h old, and 2 h ahead;
  - `digestMismatch`: the body changed after signing;
  - `wrongSignature`: signed with the stranger's key;
  - `signerIsNotTheActivitysActor`: the actor as a string, and as an object with `id`.
- `pssSignedRequestIsRefused`: sign the same string with the default padding.
- `actorDocumentWithAnotherIDIsRefused`, `actorDocumentWithAnotherKeyOwnerIsRefused`,
  `keyIDOfAnotherActorIsRefused`: 401 each.
- `keyUnder2048BitsIsRefused`.
- `rotatedKeyIsRefetchedOnce`:
  1. A request signed with key A is accepted and the actor is cached.
  2. The stub now serves key B, and the cached `fetchedAt` is moved two minutes back in
     the database.
  3. A request signed with B answers 202, the stub has seen exactly one more actor GET,
     and the stored PEM is B.
- `noRefetchWithinAMinute`: straight after that, the stub serves key C. A request signed
  with C answers 401 and the stub has seen **no** further GET.
- `failingRequestRefetchesAtMostOnce`: with a stale-enough cache and a signature that
  never verifies, exactly one GET.
- `keyFreeFailuresFetchNothing`: an unsigned request, a bad date and a bad digest, each
  naming an unknown key id, make zero requests at the stub.
- `privateAddressActorIsRefused`: the app's settings use the standard blocklist and the
  key id is `http://10.0.0.5/actor#main-key`, then one naming `localhost`. 401 each, with
  zero requests.
- `actorFetchDoesNotFollowRedirects`, `oversizedActorDocumentIsRefused`: 401 each.
- `unverifiableDeleteOfTheActorItselfIs202`: nothing is written.
- `unverifiableDeleteOfSomethingElseIs401`.
- `signedFollowIs202`.

**`InboxRateLimitTests`** (own database)
- `threeHundredAMinute`: send inbox requests until the first 429. It must be request 301,
  or, if the minute turned over during the run, come no later than request 601. It is
  never before 301. It carries `Retry-After`. `RateLimit`'s clock is `package`, so the
  test cannot move it; this assertion holds whatever the clock does.

**`InboxProcessorTests`** (signed requests through the route, with the stub)
- `followRecordsTheFollowerAndEnqueuesAnAccept`:
  - `followedAt` is set;
  - one `DeliverActivityJob` to the actor's inbox;
  - its body equals `accept.json` apart from the id's UUID;
  - after `performEnqueued` the stub's inbox holds one POST that `Verifier` accepts with
    the site's public key.
- `followOfAnotherObjectIsIgnored`, `secondFollowKeepsTheFirstDate`.
- `undoFollowRemovesTheFollower`.
- `likeIsRecordedOncePerPostAndActor`: two deliveries give one like.
- `likeOfAnUnknownObjectIsIgnored`, `likeOfADraftIsIgnored`.
- `undoLikeRemovesIt`: the object form and the string form.
- `undoNamingAnotherActorIsIgnored`.
- `undoLikeWithNoPostAndNoIDDeletesNothing`.
- `actorDeleteUnfollowsAndDropsLikes`.
- `noteDeleteSoftDeletesTheActorsComment`: the body becomes `[deleted]`.
- `noteDeleteCannotRemoveAnotherIdentitysComment`.
- `publicReplyBecomesAPendingComment`: `approved` is false, `activityPubURI` is the
  Note's id, the identity is the actor's (its name and website), the body is converted;
  no webhook job and no reply mail job is enqueued.
- `secondReplyReusesTheIdentity`.
- `replyToAFediverseCommentIsThreaded`.
- `duplicateNoteIsIgnored`.
- `nonPublicNoteIsIgnored`: `to` holds only our actor.
- `noteAttributedToSomeoneElseIsIgnored`, `noteOnAnotherHostIsIgnored`.
- `replyToAnUnknownTargetIsIgnored`.
- `replyToAReplyIsIgnored`: the target comment is itself a reply.
- `replyToADeletedCommentIsIgnored`.
- `replyToACommentOnAnUnpublishedPostIsIgnored`.
- `blankBodyIsIgnored`, `unknownTypeIsIgnored`.
- `deletingAPostDeletesItsLikes`.

**`CommentBodyTests`** (no Mongo). Prose's five (`comment_body_test.rb`): paragraphs and
line breaks; the site's own mention stripped (Mastodon's real markup, a `span.h-card`
holding an `a.mention`); other mentions kept; markup and scripts dropped; truncation to
5,000. Plus `entitiesAreDecodedOnce`.

**`DeliverActivityJobTests`**
- `postsTheSignedActivity`.
- `sendsNothingWhileDisabled`.
- `goneUnfollowsEveryFollowerOnThatInbox`: one by `inboxURL`, one by `sharedInboxURL`,
  and one on another inbox that is left alone.
- `clientErrorIsDroppedWithoutRetry` (404): one request, and the queue is empty.
- `tooManyRequestsAndServerErrorsRetry`: 429 and 500 throw on attempt 1.
- `lastAttemptGivesUpQuietly`: five requests after draining at the retry instants, and no
  failed job is left.
- `refusedHostIsRetriedThenDropped`.

**`FederatedCommentViewTests`**
- `pendingTabListsTheFediverseReply`: `GET /admin/comments?filter=pending` shows it with
  the `Fediverse` badge.
- `approvedFediverseCommentShowsTheBadge`: the post page shows "via the fediverse" after
  approval, and not before.
- `ordinaryCommentHasNoBadge`.

### Existing tests that change, and why none is a regression

- The job-name list, the two `seeded:` lines, the write-route list and the settings field
  lists are **exact-list pins**. Each gains the entry for something this issue adds; no
  existing behaviour changes.
- `AdminSettingsTests` posts every field. The form is applied whole (ADR 0027), so a test
  that omits the two new fields would now get a 400. Adding them to the shared field
  helper is the intended change.
- Pins on `comment_row` or the admin comments list that match whole markup may move by
  the removed `TODO` comment.

### Manual check (recorded in the PR)

On a deployed copy with a public https `APP_URL`: a Mastodon account finds
`@<user>@<host>`, follows it (the follow shows as accepted), and a reply to a post lands
in Pending. It cannot be done from localhost: Mastodon needs https and a resolvable host.

## Non-Goals

- **No change to Cumulus `Sources/`.** No header-matching route, no `JSONResponse` media
  type, no JSON value type, no public clock on `RateLimit`. G1 and G2 are recorded, not
  fixed here.
- **No sending of posts.** `FederatePostJob`, `Activities.update` and `.delete`, the
  model triggers and the fan-out are #474. `FediverseActor.followerInboxes` is #474's too.
- **No like count on the post dashboard** (draft 29).
- **No key rotation**, no "regenerate key" button, no authorised-fetch enforcement on our
  own GET endpoints, no following other accounts, no direct messages, no `Announce`, no
  NodeInfo, no host-meta.
- **No refactor of `WebhookSender`, `UrlGuard`, `OutgoingWebhooks` or `WebhookReceiver`**
  to share code with the new client. The duplication is about 30 lines. Suggest a
  follow-up issue once #474 has landed and both callers are stable.
- **No `comment.created` webhook and no reply mail for a pending fediverse comment.**
  prose-swift decided that in #469 and #475; the approve path already sends both.
- **No `Identity` cleanup.** Nothing deletes an identity yet, so Rails'
  `has_one :fediverse_actor, dependent: :nullify` has no counterpart.
- **No moving of the Stripe or AI keys.** They stay environment variables (owner decision
  5). Only the generated key is an encrypted field.
- **No `locale` setting**, though it sits beside the Fediverse section in Prose's form.
- **No replacement of `app/helpers/ClientIP.swift`** with `req.clientIP`. That is its own
  `TODO(#439)`.
- **No fix for the Linux type-check failure** (#543).
- **No converting `Post.bodyHTML` to `RichText`.** That belongs to the embed ports.

## Risks

- **Parallel sessions.** Nine shared files are marked. The risky ones are the three array
  literals in `configure.swift`, the `seeded:` lines, `routes.swift` and the settings form
  (four files that must agree: the model, `Form`, the template and the test's field
  list). #458 (membership tiers) may add settings fields too. Rebase before each phase's
  PR and re-run the whole suite. A missing form field is a 400 in every settings test,
  which is loud.
- **#450 changes `Post.featuredImagePath` to `featuredImage: Attachment?`** and edits
  `posts/show.html`. Whichever merges second adapts the Article's `attachment` and the
  golden.
- **The generate-once race.** An `EncryptedString` can be written only by `create` and
  `save` (ADR 0073), so the pair cannot be stored with a conditional update. Two saves of
  the settings document that overlap (two admins, or the settings page and the newsletter
  settings page, each saving a copy read before the other wrote) can drop a pair just
  generated, or generate two with the last one winning. A dropped pair is replaced on the
  next save with federation on. Remote servers that fetched the actor in between reject
  our signatures until they refetch. The window is one request, on a page only admins
  use. Prose avoids it because Rails writes only changed columns. See Open Questions.
- **G1's cookie.** The Article answer carries a `form_token` `Set-Cookie` for a client
  with no cookie. `Vary: Accept` keeps a shared cache from serving it to a browser. Not
  fixable in app code.
- **Hardening that changes Prose's order.** Key-free checks run before the actor fetch.
  The statuses are unchanged. The effect is that a bad date or digest no longer causes a
  refetch. If the reviewer wants Prose's exact order, drop the early `checkRequest` call;
  the tests `keyFreeFailuresFetchNothing` and `failingRequestRefetchesAtMostOnce` then
  change.
- **Amplification.** Each inbox request naming an unknown key id causes one outbound GET
  to a URL the sender chose. The guard, the pinned address, no redirects, the 1 MiB cap
  and the timeouts bound each one. The rate limit bounds them to 300 a minute per client
  address. Behind a proxy with no `TRUSTED_PROXIES`, every remote server shares one
  address and one bucket: a busy instance could starve the others, and one abuser could
  spend the whole budget. This is #477's setting; the README says so.
- **`getaddrinfo` has no timeout** (`HostResolver.swift:30-38`). A stuck lookup holds an
  inbox request as it holds a webhook delivery. Accepted in #469; the same here.
- **The proxy must preserve `Host`.** The signature covers the `Host` the sender used. A
  proxy that rewrites it makes every delivery fail with 401. Check kamal-proxy in #477.
- **Fidelity of `CommentBody`.** It reads the sanitizer's tree, not Nokogiri's HTML5
  tree. Mis-nested input (a block inside a `p`) can differ by a newline, as `PlainText`
  already documents. Safety does not depend on it: the result is Markdown shown through
  `HTMLSanitizer.comment`.
- **The goldens are written by hand.** A misread of a serializer would be pinned. The
  reviewer should check each golden against its Ruby file. `discovery_test.rb` and
  `article_serializer_test.rb` in prose-rails assert several values that can be
  cross-checked.
- **Build cost.** macOS now compiles BoringSSL for `CryptoExtras`: a few minutes on a
  cold build, nothing on a warm one. The Linux image already builds it.
- **Linux.** Nothing here was compiled on Linux beyond the RSA probe, because prose-swift
  `master` does not type-check there until #543. Likely trouble spots once it does: the
  HTTP-date parser, `URL(string:)` strictness, and JSON number decoding in `JSONValue`
  (decode `Bool` before the numbers).
- **Unprobed.** A `Get` route whose first segment starts with a dot (`.well-known`) has
  no precedent in the repo. `FileMiddleware` runs first and should pass it on, since no
  such file exists. `everyEndpointIs404WhileDisabled` and the `webfinger` cases show it at
  once; if it fails, that is a framework gap to report, not to work around.
- **Size.** About 25 new source files and 12 suites. If it goes up as one PR the review
  is long; the three phases are cut so each can be reviewed alone.

## Complexity Assessment

**high.** I agree with the label. It is a security-critical protocol port: a signature
scheme, an SSRF-exposed fetcher with a cache and a refetch throttle, five handlers that
write on unauthenticated input, a new crypto product, and about 120 test cases, of which
some 40 are failure paths that must each be shown to write nothing. No framework change
is needed, which is the only thing keeping it from being larger.

## Open Questions for the Owner

1. **One PR or three?** The phases (A: settings and documents; B: signatures, client and
   actor cache; C: inbox, handlers, job and badges) each pass `bin/check` alone. I
   recommend three PRs opened in order. Phase B has the most security review in it and is
   easier to read alone.
2. **Field name: `activityPubPublicKeyPEM` or `activityPubPublicKey`?** ADR 0073 and its
   recovery command use the first; the brief for this plan used the second. The plan
   follows the ADR. Say so if the shorter name is wanted. The ADR's `$unset` command
   would then name a field that does not exist, and the README must carry the corrected
   command.
3. **G1: file the header-negotiated route as a gap?** The port works without it. The
   cost of leaving it is a `Set-Cookie` and one unused query on Article answers. Fixing
   it is new routing API and an ADR. I recommend recording it in the PR and not filing
   until a second caller appears.
4. **G2: a media type on `JSONResponse`?** I recommend no: a hand-built `Response` is
   ordinary for a GET action, and #464's JSON-RPC answers are plain `application/json`.
5. **The generate-once race** (Risks). Accept it and document it, or ask for a framework
   answer? Any real fix touches ADR 0073, which settled that encrypted fields are written
   by `create` and `save` only. I recommend accepting it for M5: the window is one admin
   request and the recovery is the documented key-loss procedure.
6. **Key-free checks before the fetch**: keep this hardening, or match Prose's order
   exactly? I recommend keeping it.
7. **`DeliverActivityJob` and 4xx.** Prose logs and drops a 400, 403 or 404. Draft 47's
   criterion words it as "dropped without retry (`UnretryableError`)", which in Cumulus
   would park a failed job for every dead inbox. The plan follows Prose: a warning and no
   failed job. #474's criterion would then read "dropped without retry", and its job
   tests are already written here.
8. **Product name.** `_CryptoExtras` (the issue and ADR 0073) or `CryptoExtras` (present
   since swift-crypto 4.0.0)? Both exist in 4.5.2 and the first re-exports the second.
   The plan uses `_CryptoExtras`.
9. **The Mastodon check** needs a deployed copy with a public https origin. Is it done
   on the first production deploy (#477), with this PR recording it as pending, or is a
   staging host available now?

## Amendment, 2026-12-17: review fixes (owner: "Fix all, re-gate")

The review (`docs/reviews/issue-473-review.md`, posted on prose-swift#61) and a
`swift:6.2-noble` run found the items below. Each fix lands in the phase that
introduced the code, as a `git commit --fixup=<phase sha>` on
`issue-473-activitypub`, so the three phase commits stay self-contained. Each
phase must still pass `bin/check` on its own after the fixups are squashed.

### Phase A (`33391ce`)

- **A1. Linux crash (Swift 6.2 runtime).** `PostsController.show` with six
  `async let`s next to the new `PostsShowResponse` branch aborts on Linux with
  "freed pointer was not the last allocation" in `asyncLet_finish_after_task_completion`.
  Replace the six `async let`s with sequential `try await`s (shown to pass
  `PostsControllerTests` 15/15 and `ActivityPubDiscoveryTests` 11/11 in the
  container). Add a one-line comment saying why the loads are sequential, naming
  the Swift 6.2 Linux runtime abort.
- **A2. `JSONValue` parse (Blocking).** Replace the try-each-kind
  `init(from:)` with a single-pass parse that refuses nesting deeper than 100
  levels (Ruby's `JSON.parse` limit). `JSONSerialization` converted to
  `JSONValue` is acceptable if JSON `true`/`false` stay `.bool` on Linux and
  macOS (`NSNumber` bool detection differs: test both); a small hand-written
  recursive-descent parser over the bytes with an explicit depth counter is
  equally acceptable and avoids Foundation's bridging. Encoding is unchanged.
  Add `JSONValue` unit tests: scalars incl. `true`/`false`/`0`/`1`, depth 100
  accepted, depth 101 refused, 300 and 512 nested arrays refused without crashing
  (macOS debug), and a 256 KB deep-then-wide body refused or parsed within 1 s.
- **A3. CSRF test (Should fix 4).** A row in `ActivityPubDiscoveryTests` that
  POSTs a form (comment or love) with `Accept: application/activity+json` and no
  token, federation on, and expects the usual refusal.
- **A4. Filter scope (nit).** Apply `StartFormTokenUnlessActivityPub` to the
  post-show route only; the rest of the public HTML group goes back to
  `StartFormToken()`. If the router's grouping makes a per-route filter awkward,
  keep the group-wide filter and say why in its doc comment instead.
- **A5. `publicKeyPem` null (nit).** The actor document writes
  `"publicKeyPem": null` when no public key is stored, as Ruby does.
- **A6. Settings copy (nit).** Drop "Published posts are delivered to followers"
  from `app/views/admin/settings/edit.html` until #474.

### Phase B (`48c1201`)

- **B1. Key id bound to its actor (Should fix 2).** In `ActorFetcher.apply`,
  drop a key whose `id` does not start with the document's `id` (compare the
  key id with its fragment removed against the actor id, or require the same
  scheme+host and a prefix match). Test in `ActorFetcherTests`: an actor
  document whose key id names another host stores no key and cannot shadow the
  victim's key for a later lookup.
- **B2. Actor document parse.** An `ActorFetcherTests` row: a deep-then-wide
  remote actor document is refused promptly (time bound), riding on A2.

### Phase C (`356148b`)

- **C1. Inbox rows that do not discriminate (Should fix 3).**
  `keyUnder2048BitsIsRefused`: sign with the OpenSSL-made 1024-bit key
  fixture (`Fixtures/activitypub/openssl/`, add `private_key_1024.pem` if only
  the public half exists) published in the actor document, so the floor is the
  only reason for the 401. `keyIDOfAnotherActorIsRefused`: make the activity's
  actor Mallory so only the key-id comparison refuses it. The oversize half of
  the outbound row: serve a valid actor document padded past 1 MiB. Where a
  row cannot be made to discriminate, say so in its comment and name the unit
  test that pins the check.
- **C2. Inbox parse rows.** Add 300 and 512 nested arrays and a 256 KB
  deep-then-wide body to `notAnActivityIs400`, the last with a time bound.
- **C3. Site key per request (nit).** In `InboxesController`, build the signed
  client (decrypting the site key) only after the key-free checks pass.

### Ledger

- #553: name the B and C PR numbers once they exist.

### Verification

- `bin/check` at each phase tip, through `run-gated.sh`, on clean Mongo DBs.
- `swift build` and `swift test` in `swift:6.2-noble` on the full branch.
