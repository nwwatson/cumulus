---
name: cumulus-port-activitypub-facts
description: Probed and read facts from planning #473 (ActivityPub inbox port) that later ports reuse (#474 post federation, #464 MCP, any signature or negotiated-answer work) - swift-crypto RSA on macOS and Linux, OpenSSL interop, JSONResponse media type, header negotiation side effects, RateLimit in app tests, EncryptedString write limits
metadata:
  type: project
---

Planned 2026-12-17 (cumulus 6b657ae, prose-swift 42164bb, prose-rails c176ff7, swift-crypto 4.5.2).
Re-check before citing.

- **RSA in swift-crypto 4.5.2 is BoringSSL on every platform**
  (`Sources/CryptoExtras/RSA/RSA.swift:29-32`, no platform condition), so macOS and Linux run
  the same code. Probed on macOS 6.4.4 and `swift:6.2-noble` 6.2.4 with identical results:
  - `_RSA.Signing.PublicKey(pemRepresentation:)` reads both `BEGIN PUBLIC KEY` and
    `BEGIN RSA PUBLIC KEY`; a 1024-bit key throws `CryptoKitError.incorrectParameterSize`;
    non-PEM text throws `ASN1Error.invalidPEMDocument`; a short or empty signature is `false`.
  - **PKCS#1 v1.5 signatures are deterministic and byte-equal to `openssl dgst -sha256 -sign`**,
    so a checked-in OpenSSL fixture can pin our signer exactly. PSS never verifies under
    `.insecurePKCS1v1_5` and the default padding is PSS.
  - Generated private PEM is `BEGIN RSA PRIVATE KEY`; OpenSSL 3's `genrsa` writes PKCS#8 and
    both import.
- Products: `_CryptoExtras` is a one-line re-export of `CryptoExtras`, which exists since 4.0.0.
  Vapor links only `Crypto`, so the consuming manifest names the package. Adding it compiles
  BoringSSL on macOS (Linux already does).
- **Probe recipe that worked in about a minute per platform:** the scratch-package recipe in
  [[cumulus-webhook-and-crypto-facts]], with fixtures made by `openssl genrsa`/`dgst` on the host
  and copied in; the container has OpenSSL 3.0.13 for the reverse check.
- **`JSONResponse` always encodes `as: .json`**, overwriting a `Content-Type` in `headers`; a
  custom media type needs a hand-built Vapor `Response` (fine for GET actions).
- **`req.json` is 415 for anything but `application/json`**; a body with another JSON media
  type is decoded from `req.body.data`.
- **No header-matched routes.** A second route on the same method and path is
  `RouteError.duplicate`. Negotiating inside an action in the public HTML group means
  `StartFormToken` still appends a `form_token` `Set-Cookie` to the non-HTML answer.
- **`RateLimit` in app tests:** the in-memory tester has no peer, so every request shares the
  bucket `<name>:unknown:<window>`; a suite that fills it needs its own database. The clock is
  `package`, so an app test asserts "first 429 at request limit+1, or by 2×limit+1".
- **`PostRoute.acceptingBody(upTo:)` checks a collected body too**, so a 413 shows in the
  in-memory tester (unlike the default 1 MiB limit).
- **`EncryptedString` is written only by `create` and `save`** (no `.set`, no condition), so a
  generate-once secret cannot be stored with a conditional update; overlapping full-document
  saves can drop or replace it.
- **Rails facts issue bodies flatten:** there is no followers table (`fediverse_actors.followed_at`);
  the key refetch runs after any verification failure; webfinger accepts the request's `Host` as
  the domain; a reply's parent post must be `published?`, not live; `undo_like` with no post and
  no id deletes NULL-`activity_uri` likes.
- prose-rails is at `/Users/nwwatson/Projects/full-stack-vapor/prose-rails`; the app there cannot
  be run to produce JSON goldens, so they are written by hand from the serializers.

**Why:** the issue asserted the RSA API from source lines only; Linux behaviour, OpenSSL
interop and determinism decide the fixture test's shape, and the framework facts decide whether
a port issue is blocked on a gap.

**How to apply:** #474 (reuses the signer, client and job), #464 (JSON value type, JSON bodies),
and any later port that negotiates on `Accept` or generates a stored secret. Related:
[[cumulus-port-outbound-http-facts]], [[cumulus-encryption-and-abort-error-facts]],
[[cumulus-response-header-gap]].
