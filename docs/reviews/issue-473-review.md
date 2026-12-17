# Review: issue #473, ActivityPub port (phases A, B, C)

Reviewed 2026-12-17. prose-swift `issue-473-activitypub` at `356148b` over
`origin/master` `dde9105` (commits `33391ce`, `48c1201`, `356148b`), and the
cumulus ledger PR #553 at `660f36d`. Prose (Ruby) read at `c176ff7`.

**Verdict: one Blocking finding, in the inbox (phase C, with its parser
shipped in phase A).** Phase A's PR (prose-swift#61) is not blocked by it:
nothing in phase A feeds the parser untrusted input. Everything else the
owner asked about checks out.

Paths below are relative to
`/Users/nwwatson/Projects/full-stack-vapor/prose-swift-473` unless they
start with `docs/`.

## Acceptance Criteria

| # | Criterion | Verdict | Where |
|---|---|---|---|
| 1 | Settings toggle and username, RSA-2048 pair once, private key encrypted | Met | `app/models/SiteSetting+ActivityPub.swift:50`, `app/controllers/admin/SettingsController.swift:35`; `ActivityPubSettingsTests` (`enablingGeneratesAPairOnce`, `privateKeyIsEncryptedAtRest`) |
| 2 | Disabled: every endpoint 404, `/posts/:slug` serves HTML | Met | `app/filters/RequireFederation.swift:12`, `app/controllers/PostsController.swift:84`; `ActivityPubDiscoveryTests:45,58` |
| 3 | Webfinger for the three forms, CORS `*`, 404 otherwise | Met | `app/controllers/activitypub/WebfingerController.swift:27`; `ActivityPubDiscoveryTests:71,90,103` |
| 4 | Documents match Prose's keys; ids from the base URL; no body on a gated Article | Met | `app/services/activitypub/ActivityPubDocuments.swift`; goldens checked against the Ruby (table below) |
| 5 | Inbox 413, 400, and the 401 cases | Met | `app/controllers/activitypub/InboxesController.swift:21`; `InboxSecurityTests`. See Blocking 1 for a body the 400 path does not survive cheaply |
| 6 | PSS refused; actor `id` or `publicKey.owner` mismatch refused | Met | `HTTPSignature.swift:230`, `ActorFetcher.swift:32,76`; `InboxSecurityTests:150,160,170` |
| 7 | Failing cached key refetched once, not within a minute | Met | `RequestVerifier.swift:32`; `InboxSecurityTests:217,245` |
| 8 | Follow, Accept, Undo Follow, Like, Undo Like, actor Delete, Note Delete | Met | `InboxProcessor.swift`; one or more tests per handler in `InboxProcessorTests` |
| 9 | Public same-origin reply becomes an unapproved comment; ignores listed; Pending tab and badges | Met | `InboxProcessor.swift:97`; `InboxProcessorTests:278-401`, `FederatedCommentViewTests` |
| 10 | Outbound through `UrlGuard`, pinned address, no redirects, 1 MiB, https outside development | Met | `ActivityPubClient.swift:67-135`, `ActivityPubSettings.swift:36`; `ActivityPubClientTests:105-199`, `InboxSecurityTests:282` |
| 11 | Signatures verify with an independent implementation | Met | `HTTPSignatureTests:60-80`; I re-verified the fixture with the `openssl` CLI (below) |
| 12 | Mastodon manual check | Pending, by owner decision | Recorded as pending until #477 in PR #61's body and the ledger line |

## Blocking

### 1. `JSONValue.parse` on the unauthenticated inbox body: seconds of CPU per request on Linux, a crash on macOS

`app/helpers/JSONValue.swift:21-36` and `:57`, called at
`app/controllers/activitypub/InboxesController.swift:23` before any
signature check, and at `app/services/activitypub/ActivityPubClient.swift:52`
on a remote actor document of up to 1 MiB.

`init(from:)` finds a value's kind by trying `Bool`, `Double`, `String` and
the array in turn with `try?`. Each failed try builds a `DecodingError`
carrying the coding path, so every value costs time in proportion to its
nesting depth. `JSONDecoder` accepts 512 levels.

Measured with a standalone probe that compiles the branch's own
`JSONValue.swift` (not through the route; I was asked to edit nothing in
the repo):

| Body | Size | macOS, Swift 6.4.4, `-O` | Linux `swift:6.2-noble`, `-O` |
|---|---|---|---|
| 86,000 `{}` at depth 1 | 258 KB | 0.28 s | 0.20 s |
| 86,000 `{}` at depth 32 | 258 KB | 2.3 s | not run |
| 86,000 `{}` at depth 500 | 259 KB | over 137 s of CPU, stopped unfinished | 8.6 s |
| 500 nested arrays, empty | 1 KB | 0.96 s on a large stack; **SIGBUS on a Swift concurrency thread** | 0.01 s, no crash |
| 300 nested arrays, empty | 600 B | parses in `-O`; **SIGBUS in a debug build** | no crash |

Failure scenario, production (Linux): anyone posts a 256 KB body of
deep-then-wide JSON to `/activitypub/inbox`, unsigned. Each request holds a
cooperative-pool thread for about 8.6 s of synchronous CPU before the 401.
The rate limit allows 300 a minute per address, which is far more CPU than
the host has; a request every few seconds per core stalls every other
request the app serves. A remote actor document shaped the same way does it
through `Client.get`, with four times the bytes.

Failure scenario, macOS (`cumulus dev`, the test suite): a 1 KB body of 500
nested arrays overflows the 512 KB stack of the thread the handler runs on
and kills the process. The existing row
(`Tests/AppTests/InboxSecurityTests.swift:57`, 600 nested arrays) passes
only because `JSONDecoder` refuses over 512 levels before `init(from:)`
recurses; it does not show that deep input is safe.

Prose's `JSON.parse` is linear and stops at 100 levels.

Fix: parse without the failing tries, and cap the depth.

- Decode with `JSONSerialization` and convert the tree to `JSONValue` (take
  care that a JSON `true` stays `.bool` on Linux), or any other single-pass
  parse.
- Refuse nesting over a small limit (Ruby's 100 is ample; real activities
  nest under 10) before or during the conversion.
- Add rows to `notAnActivityIs400` for 300 and 512 nested arrays and for a
  256 KB deep-and-wide body, the last with a time bound, and the same shape
  for an actor document in `ActorFetcherTests`.

## Should fix

### 2. A cached key id is not unique, so one actor can shadow another's key

`app/services/activitypub/ActorFetcher.swift:57` and `:73-81`;
`app/models/FediverseActor.swift:40` (`Index(\.keyID)`, not unique). Read
from the code, not run. Prose has the same shape
(`actor_fetcher.rb:28,38-45`), so this is inherited, not introduced.

`apply` stores `publicKey.id` whenever `publicKey.owner` is the document's
`id`; it does not check that the key id belongs to that actor. `fetch`
stores the row before `forKeyID` compares key ids (`:63-66`).

Scenario: `https://evil.example/actor` publishes a key whose `id` is
`https://victim.example/users/v#main-key` and whose `owner` is itself. One
inbox request naming `https://evil.example/actor#main-key` is refused, but
leaves a row with the victim's key id and the attacker's key. A later
delivery from the victim finds that row first, fails against the wrong
key, and is refused with 401 whenever the row was fetched within the last
minute, which the attacker keeps true with one request a minute.

There is no impersonation: the verified actor is the row's `uri`, and
`InboxesController.swift:53` requires the activity's actor to equal it. The
effect is that a chosen remote account's follows, likes and replies stop
arriving.

Fix: in `apply`, drop a key whose `id` is not on the document id's host (or
does not start with the document's `id`), and add the case to
`ActorFetcherTests`.

### 3. Three inbox-level failure tests would still pass with their check removed

Each answers 401 for another reason. The unit suites do pin the checks, so
nothing is unguarded; the inbox rows just prove less than their names say.

- `Tests/AppTests/InboxSecurityTests.swift:194` (`keyUnder2048BitsIsRefused`):
  the request is signed by a 2048-bit key the document does not publish, so
  it fails as a mismatch whatever the floor. `HTTPSignatureTests`
  `refusesAKeyUnder2048Bits` pins the floor by the error's identity.
- `:180` (`keyIDOfAnotherActorIsRefused`): without the key-id comparison the
  signer would be Mallory and the activity's actor Alice, which is 401
  anyway. `ActorFetcherTests:108` pins the comparison.
- `:296`, the oversize half: `/bytes/1048577` is a JSON string, not an
  actor, so it is 401 without the cap. `ActivityPubClientTests:150` pins the
  cap by message.

Fix: say so in each test's comment, or make the rows discriminate (for the
first, an OpenSSL-made 1024-bit signature fixture; for the second, an
activity whose actor is Mallory).

### 4. No test that a form POST carrying an ActivityPub `Accept` is still refused

`app/filters/StartFormTokenUnlessActivityPub.swift:19`. I confirmed the
filter cannot skip CSRF: `StartFormToken` only issues the cookie
(cumulus `Sources/CumulusCore/Security/StartFormToken.swift:53-60`), and
every non-GET route checks the token itself (`FormToken.guarding`,
`FormToken.swift:80`). A POST with that `Accept` and no cookie has nothing
to match and is refused. `ActivityPubDiscoveryTests:143` pins the cookie
half only. One row posting a comment or a love with
`Accept: application/activity+json` and no token would pin the other.

## Nits

- `app/controllers/activitypub/InboxesController.swift:35`: the site key is
  decrypted and parsed for every inbox request, before the key-free checks.
  Build the client after `checkRequest`, or lazily.
- `app/services/activitypub/ActivityPubDocuments.swift:41`: with federation
  on and no stored public key, Ruby writes `"publicKeyPem": null` and this
  omits the member. The settings page cannot produce that state.
- `app/filters/StartFormTokenUnlessActivityPub.swift:19` applies to every
  route in the HTML group, so `/` asked for with an ActivityPub `Accept`
  renders a page with no form token. Only the post route needs it.
- `app/views/admin/settings/edit.html:230`: "Published posts are delivered
  to followers" is not true until #474.
- `docs/issues/m5/README.md:505` names only prose-swift#61 "(phase A of
  three; B and C follow)". Add the B and C PR numbers before #553 merges.

## Fixture comparison against Prose

No bug found in any golden. Two divergences, both deliberate and stated in
`Tests/AppTests/Fixtures/activitypub/README.md`.

| Golden | Ruby source | Keys, nesting, `@context` | Types | Ids and URLs | Result |
|---|---|---|---|---|---|
| `webfinger.json` | `webfinger_controller.rb:7-14` | `subject`, `aliases`, `links[rel,type,href]`; no context | n/a | `acct:blog@prose.test`; actor URL, base URL | Match |
| `actor.json` | `actor_serializer.rb:10-31` | 15 members, two-element context, `endpoints.sharedInbox`, `publicKey{id,owner,publicKeyPem}`, no `icon` (`.compact`) | `Person` | actor, `#main-key`, inbox as shared inbox | Match. `summary` escapes `& " < > '` as `ERB::Util.html_escape`. `publicKeyPem` is a placeholder: deliberate |
| `actor_with_icon.json` | `actor_serializer.rb:34-38` | adds `icon{type,mediaType,url}` | `Image`, `image/png` | `/uploads/<key>/original.png` | Match in shape. URL shape differs from `rails_blob_url`: deliberate |
| `followers.json` | `collections_controller.rb:11-13,21-29` | context, `id`, `type`, `totalItems`; no `orderedItems` | `OrderedCollection` | followers URL | Match; `totalItems` is the follower count |
| `following.json` | `collections_controller.rb:15-17` | same | same | following URL | Match; `totalItems` 0 |
| `outbox.json` | `collections_controller.rb:5-8`, `activities.rb:8-10,31-42` | `orderedItems` of `Create` without `@context`; inner Article without `@context`; `published`, `to`, `cc` on both | `OrderedCollection`, `Create`, `Article` | `<post>#create` | Match; `totalItems` counts live posts |
| `article_public.json` | `article_serializer.rb:10-29,62-74` | 15 members; `summary` present; `tag[type,name,href]`; `attachment[type,mediaType,url,name]` | `Article`, `Hashtag`, `Image`, `text/html` | post URL as `id` and `url` | Match. `content` is the body with `/posts/other` and `/uploads/abc/x.png` made absolute, `https://` and `#notes` untouched. `#OpenSource` drops the space. `published`/`updated` are `…Z` with no fraction. Attachment `mediaType` comes from the extension until #450: deliberate, marked TODO |
| `article_members_only.json` | `article_serializer.rb:31-39`, `post.rb:40-42`, `en.yml:959` | no `summary` (no subtitle); `tag` and `attachment` are `[]` | same | same | Match. `content` is `<p>` the escaped meta description `</p><p><a href=…>Read the full post on Prose</a></p>`; no body |
| `article_paid_only.json` | same | `summary` present | same | same | Match. Teaser falls back to the subtitle, as `seo_description` does; no body |
| `accept.json` | `activities.rb:21-29` | context, `id`, `type`, `actor`, `object` sliced to `id,type,actor,object` | `Accept` | `<actor>#accepts/<lowercase uuid>` | Match |

## Security checks, as asked

- **Covered headers:** `(request-target)`, `host`, `date`, plus `digest`
  when the body is not empty (`HTTPSignature.swift:190-196`). A covered
  header that is absent throws (`:83`).
- **Date window:** 12 hours back, 1 hour ahead, both ends included
  (`:198`); fixed-format RFC 1123 parser.
- **Digest:** compared with a length check and an XOR fold over the bytes
  (`:139-146`, `:207`).
- **Algorithms:** absent, `rsa-sha256` or `hs2019` only (`:187`).
- **PSS:** every sign and verify call passes `.insecurePKCS1v1_5`
  (`:69`, `:230`); an OpenSSL PSS signature is refused.
- **2048-bit floor:** swift-crypto's `PublicKey(pemRepresentation:)`
  throws below it, mapped to `invalidKey` (`:221`).
- **keyId, actor, owner:** document `id` must equal the URI fetched
  (`ActorFetcher.swift:32`); the key is dropped unless `owner` is that id
  (`:76`); the stored key id must equal the signature's (`:64`). See
  Should fix 2 for the cached lookup.
- **Signer equals actor:** `InboxesController.swift:53`.
- **Refetch throttle:** `RequestVerifier.swift:32`.
- **Outbound:** scheme check before any lookup, `UrlGuard.resolve`,
  `dnsOverride` to the vetted address, `redirectConfiguration: .disallow`,
  `collect(upTo:)` (`ActivityPubClient.swift:70-121`). `DeliverActivityJob`
  and the actor fetch both go through it; there is no other outbound path.
- **Inbox cap and rate limit:** `activitypub_routes.swift:26`,
  `routes.swift:197`.
- **Comment injection:** remote HTML is sanitized, reduced to text, cut to
  5,000 characters and stored as Markdown, shown through the same
  sanitizer as any comment; the actor name is tag-stripped
  (`CommentBody.swift:27`, `ActorFetcher.swift:83`). Comments start
  unapproved.
- **Private key:** no log line or template reads it; log messages carry
  only verification and HTTP error text. It is encrypted at rest (test
  pinned).
- **CSRF:** see Should fix 4. Not bypassable.

## OpenSSL fixture, re-verified

With OpenSSL 3.6.3 on this machine, against
`Tests/AppTests/Fixtures/activitypub/openssl/`:

- `openssl dgst -sha256 -verify public_key.pem -signature <signature.b64 decoded> signing_string.txt`: Verified OK.
- The PSS signature fails that command and passes with
  `-sigopt rsa_padding_mode:pss`.
- `openssl dgst -sha256 -binary body.json | base64` equals `digest.b64`.
- `public_key.pem` is the public half of `private_key.pem`;
  `public_key_1024.pem` is 1024 bits.
- `signing_string.txt` is four lines with no final newline.

`ourSignatureEqualsOpenSSLs` compares the Swift signature with
`signature.b64` byte for byte, and `verifiesAnOpenSSLSignature` verifies
OpenSSL's signature in Swift, so the criterion is met in both directions.

## Conventions

- Swift Testing throughout; no XCTest.
- No `@unchecked Sendable` and no `nonisolated(unsafe)` in the diff.
- `swift format lint` over every changed Swift file: clean.
- Public and internal API carries `///` with the Rails analogue.
- `try!` appears twice, both in test support.

## Not done

- No test was run; the stated `bin/check` results were taken as given.
- The Blocking finding was measured on the parser alone, not through the
  route.
- No Linux build of the port.
