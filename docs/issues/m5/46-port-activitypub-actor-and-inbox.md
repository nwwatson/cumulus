---
title: "Port: ActivityPub actor, webfinger, collections and the HTTP-signed inbox (follows, likes, replies)"
labels: [complexity:high, area:port, kind:feature]
depends_on: [12-core-json-and-bearer-auth, 15-odm-encrypted-fields, 20-port-site-settings-admin, 42-port-outgoing-webhooks]
---
## Milestone & why now
M5, track E, kept (owner decision 1, 2026-12-15). prose-swift
has none; its markers: `app/views/components/comment_row.html:10` and
`app/views/admin/comments/index.html:34` (the fediverse badges),
`app/controllers/admin/AdminCommentsController.swift:10-12` (the Pending
tab stays empty until fediverse replies arrive).

Prose's behaviour (all under `activity_pub/`, 404 while
`activitypub_enabled` is off, `base_controller.rb:10-12`):
- **Settings** (`site_setting/activity_pub_configuration.rb`): toggle,
  username (`[a-z0-9_]{1,30}`, stripped, downcased, `@` dropped), an
  RSA-2048 key pair generated when federation is first enabled and never
  rotated (`:12-14,27-32`); the private key is encrypted. The toggle and
  username are the fediverse section of the settings page, which is why
  this draft depends on 20; the private key is generated, never typed, so
  it is an encrypted field (15), not an environment variable as the
  Stripe and AI keys are (owner decision 5, 2026-12-15).
- **Documents:** webfinger (`webfinger_controller.rb`: `acct:user@host`
  or the actor URL, `application/jrd+json`, CORS `*`); the actor
  (`actor_serializer.rb`: Person, inbox, outbox, followers, following,
  shared inbox, `publicKey`, the default OG image as icon); outbox (20
  newest live posts as Create activities), followers (count only),
  following (0) (`collections_controller.rb`); a post as an Article when
  `/posts/:slug` is asked for with an ActivityPub `Accept`
  (`negotiation.rb`, `objects_controller.rb`). Members-only and paid
  posts carry a teaser and a link, not the body
  (`article_serializer.rb:31-40`). Documents are
  `application/activity+json` with `Cache-Control: max-age=60, public`.
  Every id is built from the configured host, not the request's
  (`urls.rb:1-5`).
- **Inbox** (`inboxes_controller.rb`): 300 requests a minute; bodies over
  256 KB are 413; bad JSON or no `type` is 400; the signer must equal the
  activity's `actor` (401); an unverifiable `Delete` of the actor itself
  is 202 (`:30-33`); success is 202.
- **Signatures** (`signature.rb`, `request_verifier.rb`): draft-cavage
  RSA-SHA256; must cover `(request-target)`, `host`, `date`, and
  `digest` when there is a body; date within 12 h past / 1 h future;
  `SHA-256=` digest compared in constant time; algorithm absent,
  `rsa-sha256` or `hs2019`. The key comes from the actor named by
  `keyId`, cached a day, refetched once on failure unless fetched in the
  last minute.
- **Actor fetch** (`actor_fetcher.rb`): the document's `id` must equal
  the URI asked for, `publicKey.owner` must equal it, and the key id must
  match. Names are stripped of tags.
- **Handlers** (`inbox_processor.rb`): Follow (records the follower and
  queues an Accept), Undo Follow/Like, Like (unique per post and actor),
  Create Note (a public, same-origin Note replying to a live post or a
  top-level fediverse comment becomes a **pending** comment through the
  actor's identity, body converted by `comment_body.rb`), Delete (of the
  actor: unfollow and drop likes; of a Note: soft-delete that comment).
- **Outbound HTTP** (`http_client.rb`): https only in production, through
  `UrlGuard` with the vetted IP, no redirects, 1 MB cap, timeouts 5/10/10
  s, GETs signed with the site key. `DeliverActivityJob`
  (`deliver_activity_job.rb`) POSTs signed activities; it is needed here
  for the Accept, and draft 47 reuses it.

Prose never ran in production: there are no followers or key pair to
carry over. A fresh pair is generated when federation is first enabled
here.

## App-developer API
App code. RSA is swift-crypto's `_CryptoExtras`, checked in the 4.5.2
checkout (`Sources/CryptoExtras/RSA/RSA.swift`):
`_RSA.Signing.PrivateKey(keySize: .bits2048)` (`:271,510`),
`pemRepresentation` (`:294`), `PublicKey(pemRepresentation:)` (2048-bit
minimum, `:70,98`), `signature(for:padding:)` with SHA-256 (`:445`),
`isValidSignature(_:for:padding:)` (`:498`), and
`Padding.insecurePKCS1v1_5` (`:385`). **The default padding is PSS**
(`:411-425`), which the fediverse does not use: every call passes
`.insecurePKCS1v1_5`. swift-crypto is already resolved through Vapor,
but SwiftPM only lets a target use a package's product if its own
manifest names the package, so prose-swift's `Package.swift` adds
`swift-crypto` and the `_CryptoExtras` product. A port decision recorded
in the PR; Cumulus's graph is unchanged.
```swift
let verifier = try HTTPSignature.Verifier(method: req.method, path: req.url.string,
                                          headers: req.headers, body: req.rawBody)
let actor = try await ActorFetcher.forKeyID(verifier.keyID, on: req.db, client: guardedClient)
try verifier.verify(publicKeyPEM: actor.publicKeyPEM, now: .now)   // PKCS#1 v1.5, SHA-256
```

## Rails analogue / deliberate divergence
A straight port of Prose's hand-written ActivityPub (no gem). `Accept`
negotiation on `/posts/:slug` happens inside `PostsController.show`
unless Cumulus routing can match on a header. Remote keys under 2048 bits
are refused (Prose accepted any size). The inbox rate limit is draft
12's; if 12 ships none, that is a gap filed before this port.

## Acceptance Criteria
- [ ] Settings gain the toggle and username with Prose's rules. Enabling
      federation the first time generates and stores an RSA-2048 pair
      (private key encrypted, 15); later saves never replace it. Test.
- [ ] While disabled, every endpoint here is 404, and `/posts/:slug` with
      an ActivityPub `Accept` serves HTML. Test.
- [ ] Webfinger answers for `acct:<user>@<host>`, `@<user>@<host>` and the
      actor URL, with CORS `*`, and 404s for any other name or host.
      Tests.
- [ ] The actor, outbox, followers, following and Article documents
      match Prose's keys; ids use the configured base URL whatever the
      request's `Host`; a non-public post's Article has no body. Golden
      JSON tests.
- [ ] Inbox: 413 over 256 KB, 400 for bad JSON, 401 for an unsigned
      request, a missing covered header, a date outside the window, a
      digest mismatch, a wrong signature, or a signer that is not the
      activity's actor. Each is a test with keys generated in the test.
- [ ] A request signed with PSS, or by a key whose actor document's `id`
      or `publicKey.owner` differs from the key's actor, is refused. Tests.
- [ ] A cached key that fails is refetched once, unless fetched within a
      minute. Test with a stub actor server rotating its key.
- [ ] Follow records the follower and enqueues a signed Accept to its
      inbox; Undo Follow, Like, Undo Like, actor Delete and Note Delete
      behave as listed above. A test per handler.
- [ ] A public, same-origin reply Note becomes an **unapproved** comment
      with `activityPubURI`, through the actor's identity; a duplicate
      Note, a non-public Note, a reply to an unknown or reply-level
      target is ignored. Tests. The admin Pending tab and the "via the
      fediverse" badges show it.
- [ ] Outbound fetches and deliveries go through draft 42's `UrlGuard`
      with IP pinning, no redirects, a 1 MB cap, and https only outside
      development; a private-address actor URL is refused. Tests.
- [ ] Our signatures verify with an independent implementation: a test
      checks a signed request against a fixture produced by OpenSSL.
- [ ] Manual check, recorded in the PR: a Mastodon account finds
      `@<user>@<host>`, follows it, and a reply lands in Pending.

## Tests
prose-swift `AppTests` against a real Mongo; remote servers are local
stubs behind an injected resolver.

## Out of scope
- Sending posts (47); post-dashboard like counts (29).
- Key rotation, authorized-fetch enforcement on our own endpoints,
  following other accounts, direct messages.
