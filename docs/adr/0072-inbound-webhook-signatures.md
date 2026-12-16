# 0072 — Inbound webhook signatures: `WebhookSignature.stripe` and `.sendGrid`, verified over the raw body, closed when unconfigured

**Status:** accepted · 2026-12-15 · extends 0044
and 0048 (`PostRoute` in `Group(formToken: .skip)`)

Issue #431. #441 (draft 14) implements it. Its consumers are #468 (draft 41,
the SendGrid event webhook) and #460 (draft 33, the Stripe webhook).

## Pulling need (M5)

Prose takes signed events from two providers (`config/routes.rb:23-24`). One
of them can unsubscribe a reader. Each signature is checked by that
provider's Ruby gem. Cumulus has neither gem, and no Swift package for
either is assumed (prime directive 3). Without a verifier, the M5 ports of
the Stripe and SendGrid webhooks cannot be written safely.

## What Prose actually does

Surveyed on 2026-12-15. The two gems are not installed locally, so they were
read at their tags through the GitHub API: stripe-ruby `v19.6.2`
`lib/stripe/webhook.rb`, and sendgrid-ruby `6.7.0`
`lib/sendgrid/helpers/eventwebhook/eventwebhook.rb` with
`spec/fixtures/event_webhook.rb`. These are the versions in `Gemfile.lock`
(`:414`, `:379`).

**Stripe** (`app/controllers/webhooks/stripe_controller.rb:3-19`,
`ActionController::API`, so there is no CSRF check):

- The controller reads `request.body.read` and `Stripe-Signature`, then calls
  `PaymentService.provider.construct_webhook_event`, which is
  `Stripe::Webhook.construct_event(payload, signature, @webhook_secret)`
  (`payment_service/stripe.rb:55-57`).
- The secret is the encrypted site setting `stripe_webhook_secret`
  (`site_setting/payment_configuration.rb:9`).
- On success it enqueues `StripeWebhookJob` and answers 200. A
  `SignatureVerificationError` is logged with its message and answered 400
  (`:14-16`). A `JSON::ParserError` is answered 400 (`:17-18`).
- What the gem does:
  - The header is split on `/,\s*/`, and each item at its first `=`. The
    first `t` must parse with `Integer()`. Every `v1` item is a candidate
    signature. Other keys are ignored (`webhook.rb:104-109`).
  - The candidate list must not be empty (`:131`).
  - **The secret must not be empty** (`:138-144`). Prose's Stripe endpoint
    therefore already fails closed when no secret is configured.
  - The expected signature is the lowercase hex of
    `HMAC-SHA256(secret, "#{t}.#{payload}")`. The key is the whole secret
    string, `whsec_` prefix included (`:84-86`).
  - Any `v1` that matches under `secure_compare` passes (`:147`).
  - The timestamp is checked after the signature and **only against the
    past**: it is refused when `timestamp < Time.now - tolerance`. The
    tolerance is `DEFAULT_TOLERANCE = 300` (`:5, :11-12, :154`). A future
    timestamp is accepted.
  - The gem ships `generate_header(timestamp, signature)`, "useful for
    signing payloads in unit tests" (`:89-100`).

**SendGrid** (`app/controllers/webhooks/sendgrid_controller.rb:3-33`):

- A `before_action` reads `ENV["SENDGRID_WEBHOOK_VERIFICATION_KEY"]`.
  **When it is blank, the action returns without checking anything, and
  every request is accepted** (`:16-17`).
- Otherwise the key is base64-decoded and parsed as DER
  (`OpenSSL::PKey::EC.new`, `eventwebhook.rb:12-15`). The headers are
  `X-Twilio-Email-Event-Webhook-Signature` and `…-Timestamp`.
- The gem hashes `"#{timestamp}#{payload}"` with SHA-256 and checks the
  base64-decoded DER signature with `dsa_verify_asn1`. Any exception becomes
  `false` (`eventwebhook.rb:22-30`). A failure, or any exception, is
  answered 401 (`sendgrid_controller.rb:27-32`).
- **The timestamp's age is never checked**, either by the gem or by the
  controller.
- The accepted events then:
  - set `opened_at` and add 1 to `open_count` on `open`;
  - set `clicked_at` on `click`;
  - set `bounced_at` on `bounce` and `dropped`;
  - unsubscribe the subscriber on `spamreport` and `unsubscribe`

  (`email_service/sendgrid/webhook_processor.rb:24-38`).

**ActivityPub** (`app/services/activity_pub/signature.rb:69-110`) verifies
inbound draft-cavage HTTP Signatures:

- RSA-SHA256 over named headers;
- a `Date` window, `verify_date!`;
- a `Digest: SHA-256=` of the body, `verify_digest!`;
- the key is fetched from the remote actor.

**Provider behaviour that bears on replay.** Each line says where it was
read.

- **Stripe** retries for up to three days. Its header can carry extra
  unsigned entries (`secret=`, `destination=`, `payload=`, `v0=`), and the
  documentation says that an integration "must accept unknown entries and
  must not depend on a fixed entry count or order". While a secret is being
  rolled, Stripe "generates one signature per secret". All of this is from
  docs.stripe.com "Manage webhook endpoints", read 2026-12-15.
- A 300 s tolerance in the official gem, against three days of retries,
  only works if each retry is signed again with a new `t`. Stripe's docs
  state this elsewhere. It was not re-read today.
- **SendGrid** retries until it gets a 2xx, for up to 24 hours ("Getting
  started with the Event Webhook", read 2026-12-15).
- Its security page says the payload "must be used in its raw bytes form".
  It does not say whether a retry is signed again, and says nothing about
  checking the timestamp's age ("Event Webhook security features", read
  2026-12-15).
- Its event reference tells receivers to deduplicate on `sg_event_id`.
- SendGrid's blog gives the batch limit: a batch is posted every 30
  seconds, or once it reaches 768 KB.

**What Cumulus has:**

- `PostRoute` inside `Group(formToken: .skip)` (ADR 0044, 0048,
  `Routing/PostRoute.swift:3-30`; `Group(formToken:)` takes zero filters,
  `Routing/Group.swift:60-62`).
- POST bodies are collected up to 1 MiB (`Routing/Cumulus+Routes.swift:48-49,
  57-59, 109`), so `req.body.data` is the exact `ByteBuffer` received
  (Vapor `Request+Body.swift:13`).
- swift-crypto 4.5.2, re-exported by Vapor
  (`vapor/Sources/Vapor/Exports.swift:4`; Vapor links only the `Crypto`
  product, `vapor/Package.swift:101`).
- One constant-time compare, `FormToken.matches`
  (`Security/FormToken.swift:56-59`).
- HMAC use in `Security/SignedMessage.swift:77,103`.
- No verifier.

## The app developer's code (prose-swift)

**Boot.** Each value is read once and stored. An unset value is a warning,
not a refusal to boot (owner decision 5). This follows `configureMail`'s
pattern of an injectable `environment` (`app/config/configure.swift`).

```swift
// app/config/configure.swift — called from configureServices, before routes
/// The two inbound webhooks' verifiers (cumulus ADR 0072). Each variable is
/// optional: unset, its route refuses every event (fails closed) and boot
/// warns once. A SendGrid key that is set but does not parse refuses boot.
func configureWebhooks(
    _ app: Application, environment: (String) -> String? = { Environment.get($0) }
) throws {
    let stripeSecret = environment("STRIPE_WEBHOOK_SECRET")
    let sendGridKey = environment("SENDGRID_WEBHOOK_VERIFICATION_KEY")
    let webhooks = WebhookSignatures(
        stripe: .stripe(secret: stripeSecret),
        sendGrid: try .sendGrid(publicKey: sendGridKey))
    for (name, signature) in [("STRIPE_WEBHOOK_SECRET", webhooks.stripe), ("SENDGRID_WEBHOOK_VERIFICATION_KEY", webhooks.sendGrid)]
    where !signature.isConfigured {
        app.logger.warning("\(name) is not set; its webhook refuses every event")
    }
    app.webhookSignatures = webhooks
}

// app/config/WebhookSignatures.swift
struct WebhookSignatures: Sendable {
    var stripe: WebhookSignature
    var sendGrid: WebhookSignature
}

extension Application {
    private struct WebhookSignaturesKey: StorageKey { typealias Value = WebhookSignatures }
    var webhookSignatures: WebhookSignatures {
        get {
            guard let value = storage[WebhookSignaturesKey.self] else {
                preconditionFailure("configureWebhooks(_:) was not called in configure(_:)")
            }
            return value
        }
        set { storage[WebhookSignaturesKey.self] = newValue }
    }
}
```

**Routes.** The webhook group is top level and has no filters, like Prose's
`ActionController::API`. No cookies are read, and there is no site context.

```swift
// app/config/routes.swift, in Routes.body
// Provider webhooks: no cookie, no form token; the signature is the
// credential (cumulus ADR 0044, 0072). Rails: ActionController::API.
Group(formToken: .skip) {
    PostRoute("webhooks/stripe", StripeWebhooksController.create)
    PostRoute("webhooks/sendgrid", SendGridWebhooksController.create)
}
```

**Stripe** (#460):

```swift
// app/controllers/StripeWebhooksController.swift
struct StripeWebhooksController: Controller {
    /// Rails analogue: `Webhooks::StripeController#create` with
    /// `Stripe::Webhook.construct_event`. A refused signature is a 400.
    func create(_ req: Request) async throws -> HTTPStatus {
        let body = try req.verifiedWebhookBody(req.application.webhookSignatures.stripe)
        guard let event = try? JSONDecoder().decode(StripeEvent.self, from: body) else {
            return .badRequest  // Prose: JSON::ParserError → 400
        }
        try await req.queue.enqueue(StripeWebhookJob(event: event))
        return .ok
    }
}
```

**SendGrid** (#468):

```swift
// app/controllers/SendGridWebhooksController.swift
struct SendGridWebhooksController: Controller {
    /// Rails analogue: `Webhooks::SendgridController#create` with
    /// `SendGrid::EventWebhook#verify_signature`. A refused signature is a 401.
    func create(_ req: Request) async throws -> HTTPStatus {
        let body = try req.verifiedWebhookBody(req.application.webhookSignatures.sendGrid)
        guard let events = try? SendGridEvent.decodeBatch(body) else { return .badRequest }
        for event in events { try await event.apply(on: req.db) }
        return .ok
    }
}
```

The decoding of `StripeEvent` and `SendGridEvent`, the queue call and what
each event does belong to #460 and #468. They are shown only to place the
verifier.

**A test** (#441, #460 and #468 all write this shape). It uses the
CumulusTesting signer from decision 8:

```swift
@Test("a signed Stripe event reaches the action; one changed byte is a 400")
func stripeSignedEvent() async throws {
    // withApp: the suite's helper; it calls configureWebhooks(app, environment:) with this dictionary
    try await withApp(environment: ["STRIPE_WEBHOOK_SECRET": "whsec_test"]) { app in
        let body = Data(#"{"id":"evt_1","type":"customer.subscription.updated"}"#.utf8)
        let header = WebhookTestSignature.stripe(body: body, secret: "whsec_test")
        try await app.testing().test(.POST, "webhooks/stripe",
            headers: ["Stripe-Signature": header, "Content-Type": "application/json"],
            body: ByteBuffer(data: body)) { #expect($0.status == .ok) }
        var tampered = body; tampered[tampered.startIndex] ^= 0x01
        try await app.testing().test(.POST, "webhooks/stripe",
            headers: ["Stripe-Signature": header], body: ByteBuffer(data: tampered)) {
            #expect($0.status == .badRequest)
            #expect(!$0.body.string.contains("signature"))   // the reason is never stated
        }
    }
}
```

## Decisions

### 1. A small framework value, `WebhookSignature`, with exactly two schemes (Q1)

```swift
// Sources/CumulusCore/Security/WebhookSignature.swift
/// How an inbound webhook proves it came from its provider. Verification
/// runs over the raw request body, before anything parses it.
/// Rails analogue: `Stripe::Webhook.construct_event` and
/// `SendGrid::EventWebhook#verify_signature`, from the vendors' gems.
public struct WebhookSignature: Sendable {
    /// `Stripe-Signature: t=<unix>,v1=<hex>[,v1=…]`, HMAC-SHA256 over
    /// `"<t>.<body>"` keyed by the secret's UTF-8 bytes. A nil, empty or
    /// all-whitespace secret makes an unconfigured value that refuses
    /// every request.
    public static func stripe(secret: String?, tolerance: Duration = .seconds(300)) -> WebhookSignature

    /// SendGrid's signed Event Webhook: an ECDSA P-256 signature (base64
    /// DER, `X-Twilio-Email-Event-Webhook-Signature`) over SHA-256 of the
    /// `X-Twilio-Email-Event-Webhook-Timestamp` value followed by the body.
    /// `publicKey` is the dashboard's base64 DER (SubjectPublicKeyInfo) key.
    /// Nil, empty or all-whitespace means unconfigured. A key that is set
    /// but does not parse throws, so a bad paste refuses boot.
    public static func sendGrid(publicKey: String?) throws(WebhookKeyError) -> WebhookSignature

    /// False when the secret or key was missing: every request is refused.
    public var isConfigured: Bool { get }

    /// The verified body, the same bytes that arrived.
    public func verify(body: ByteBuffer?, headers: HTTPHeaders, now: Date) throws(WebhookRefusal) -> Data
}

extension Request {
    /// `signature.verify(body: body.data, headers: headers, now: Date())`,
    /// logging one line for a refusal. Throw the refusal straight out of the
    /// action: it answers the scheme's status with no reason in the body.
    public func verifiedWebhookBody(_ signature: WebhookSignature) throws(WebhookRefusal) -> Data
}
```

- **Framework, not app code.** This is close, and "more magic than it's
  worth" was weighed seriously, since there are two providers with one call
  site each. The verdict goes the other way for three reasons:
  - The parts that go wrong are the security parts, not the arithmetic:
    a constant-time compare, malformed input refused and never a 500 or a
    trap, a refusal whose reason the caller cannot read, failing closed,
    and logs without secrets. Prose got one of these wrong in app code
    (the SendGrid fail-open).
  - These are exactly the rules that should be written and tested once
    against vectors from the gems, not again in each port.
  - The cost is one file of roughly 150 lines in CumulusCore, built on
    swift-crypto, which is already in the graph. #441 was filed as a Core
    issue on the same reasoning.
- **Two concrete schemes, closed.** `WebhookSignature` wraps a private enum
  with the cases `stripe` and `sendGrid`. There is no public protocol, no
  registry of providers, and no generic "HMAC over a timestamped payload"
  builder that apps configure. A third provider is a new case, added when a
  port pulls one.
- **CumulusCore**, beside `SignedMessage` and `FormToken` in `Security/`. It
  needs `Request`, `HTTPHeaders` and Crypto, all of which Core has.

### 2. Raw bytes only, and the caller decodes the same bytes (Q2)

- `verify` reads `body` (`req.body.data`) and nothing else. It never calls
  `req.content`. It returns `Data` of exactly those readable bytes. The
  action decodes that `Data`, so the bytes that were verified are the bytes
  that were parsed. The `///` docs say so. #441 pins the behaviour with a
  600 KB body containing CRLF and non-ASCII text (`verifiesExactRawBytes`).
- **An empty or uncollected body is refused** with `.emptyBody`. A nil
  `req.body.data` means either no body at all, or a route registered outside
  `app.cumulus.routes` that streams. Neither provider sends an empty body, so
  there is nothing to verify.
- A body over the 1 MiB limit never reaches the action. Vapor answers 413
  while collecting it (Q10).
- The verifier does not parse JSON, unlike `construct_event`. Cumulus has no
  Stripe types, and a parse failure is the action's 400 (Prose
  `stripe_controller.rb:17-18`), not a signature refusal.

### 3. Constant time; any `v1` may match (Q3)

- **Stripe.**
  - The MAC is computed once:
    `HMAC<SHA256>.authenticationCode(for: Data("\(t).".utf8) + body, using: SymmetricKey(data: Data(secret.utf8)))`
    (swift-crypto `HMAC.swift:130`).
  - Each `v1` value is hex-decoded to bytes. One that is not exactly 64 hex
    digits is skipped as a non-match.
  - Each candidate is compared with `mac == bytes`, which is
    `MessageAuthenticationCode.==<D: DataProtocol>` and runs `safeCompare`
    (`MessageAuthenticationCode.swift:69`, `Util/SafeCompare.swift:28`).
    Hex strings are never compared with `==`.
  - Any match passes, so two signatures during a secret roll both work.
  - Computing the MAC once means a header with many `v1` entries costs one
    hash over the body, not one per entry. The per-entry
    `isValidAuthenticationCode` (`HMAC.swift:146,161`) would rehash a 1 MiB
    body per entry.
  - **Named check (#441):** on Darwin `Crypto` is CryptoKit, and its
    `MessageAuthenticationCode ==` must be confirmed constant-time from
    Apple's documentation. `FormToken.matches` already relies on the same
    for digests. If it cannot be confirmed, use `isValidAuthenticationCode`
    per entry, with at most 8 `v1` entries considered.
  - Uppercase hex is accepted, because it is the same MAC. stripe-ruby's
    string compare would refuse it. The divergence is harmless.
- **SendGrid.**
  - `P256.Signing.PublicKey(derRepresentation:)` parses the key
    (`Key Agreement/ECDH.swift:115`, SubjectPublicKeyInfo).
  - `P256.Signing.ECDSASignature(derRepresentation:)` parses the signature
    (`Signatures/ECDSA.swift:90`).
  - `publicKey.isValidSignature(signature, for: Data(timestamp.utf8) + body)`
    hashes with SHA-256 itself (`ECDSA.swift:216` → `:197`).
  - Public-key verification has no secret to leak by timing.
  - **Named check (#441):** SendGrid's own fixture signature has a high S
    value (`…AiEAyBiX…`, so s > n/2). The fixture must verify on macOS
    (CryptoKit) and in the `swift:6.2-noble` container (BoringSSL). If
    either backend enforces low-S, the verifier normalises S before
    verifying, and the ADR is amended to say so.

### 4. Replay (Q4)

- **Stripe: the timestamp must be within the tolerance on both sides.** A
  request is refused when `|now − t| > tolerance`, with a default of 300 s.
  stripe-ruby refuses only the past (`webhook.rb:154`). Rejecting the
  future too costs nothing, because Stripe signs each delivery afresh at
  send time, and it bounds a request whose `t` was set ahead. The check runs
  after the signature, as in the gem.
- `t` is ASCII decimal digits only, within `Int64`. Ruby's `Integer()` also
  accepts `0x…` and `1_000`, which Stripe never sends.
- `tolerance:` is a parameter for tests and for parity, not a setting the
  app needs.
- **SendGrid: no freshness window** (Prose parity). SendGrid retries for 24
  hours, and its documentation does not say a retry is signed again. A
  window shorter than 24 h could refuse genuine retries and lose events. A
  window of 24 h or more protects almost nothing. #441's criterion says to
  apply a window only if re-signing is documented, and it is not.
- **The exposure, recorded:** anyone who captures one signed SendGrid POST
  (which needs TLS interception or a leaked log) can replay it at any time.
  A replayed `open` adds to `openCount` again. `click`, `bounce` and the
  unsubscribe set values again (Prose sets `bounced_at` to the current
  time, so it moves). SendGrid's own remedy is to deduplicate on
  `sg_event_id`. **Owner decided, 2026-12-15:** #468 does not deduplicate; the exposure is accepted.
- **Handlers stay idempotent** (ADR 0040 decision 4): Stripe retries a
  delivery that was not answered 2xx, and SendGrid does the same. A replay
  of a Stripe event inside the 300 s window is the same case as a retry.
  #460's job keys on the event id.

### 5. Missing configuration fails closed (Q5)

- An unconfigured value (a nil or blank secret or key) refuses **every**
  request with `.notConfigured`, before the headers are read. This is the
  owner's decision 2 (fix Prose's SendGrid fail-open), recorded, not chosen
  here. For Stripe it is what the gem already does (`webhook.rb:138`).
- **Logged once at boot** by the app's `configureWebhooks`, as a warning
  naming the variable. Each refused request also logs its own line
  (decision 7), so a misconfigured production log shows one line per
  provider retry. That noise is intended: the provider is retrying events
  that are being lost.
- A **set but unparseable SendGrid key** throws `WebhookKeyError.malformed`
  from `.sendGrid(publicKey:)`, so boot is refused. A value that is present
  is meant to work, and a bad paste is found at deploy time, not after a
  day of 401s. Absence stays optional, as owner decision 5 requires. Base64
  in the key is decoded leniently (`.ignoreUnknownCharacters`, which
  tolerates line breaks in a pasted key), as Ruby's `decode64` is. The
  signature header is decoded strictly.
- The Stripe secret's form is not checked (for example a `whsec_` prefix):
  any non-blank string is a valid HMAC key. The value is never trimmed
  beyond the blank test. `configureWebhooks` may trim, as `configureMail`'s
  `setting` does.

### 6. Secrets come from the environment, read once at boot (Q6)

- The variables are `STRIPE_WEBHOOK_SECRET` and
  `SENDGRID_WEBHOOK_VERIFICATION_KEY` (owner decision 5). Prose's encrypted
  site setting for the Stripe secret is not ported.
- They are read once, in `configureWebhooks(_:environment:)`, and stored as
  `WebhookSignature` values in `app.storage`. That is app code, about 15
  lines, shown above.
- Reading once means the SendGrid key is parsed once, the unset warning
  fires once, and a test injects values through `environment:` without
  touching the process environment that every suite shares.
- The app boots without either variable (decision 5).
- Cumulus adds no `app.cumulus.webhooks` storage. Two values in app storage
  do not justify a framework slot.

### 7. Answers: 400 for Stripe, 401 for SendGrid, never a reason (Q7)

- `WebhookRefusal` is a struct that conforms to `AbortError`. It holds the
  `scheme` and a typed `cause`:

  ```swift
  public struct WebhookRefusal: AbortError, Sendable {
      public enum Cause: Sendable, Equatable {
          case notConfigured
          case missingHeader(String)      // the header's name
          case malformedHeader(String)    // non-numeric t, no v1, bad base64/DER
          case emptyBody
          case signatureMismatch
          case timestampOutsideTolerance
      }
      public let scheme: String           // "stripe" | "sendGrid"
      public let cause: Cause
      public var status: HTTPResponseStatus  // .badRequest (stripe) | .unauthorized (sendGrid)
      public var reason: String           // the status's reason phrase only
  }
  ```

- **The status follows Prose**: 400 for Stripe, which is also what Stripe's
  own examples answer, and 401 for SendGrid. Both providers treat any
  non-2xx as a failure and retry, so the difference is only parity.
- **The body never states the cause.** `reason` is the reason phrase alone.
  Vapor's `ErrorMiddleware` puts `reason` into the JSON error body
  (`ErrorMiddleware.swift:32,57`), and ADR 0039's HTML page shows only the
  status (`ErrorPages.swift:21-22`).
- **The cause goes to the log**: `verifiedWebhookBody` logs one `.warning`,
  `webhook refused`, with `scheme` and `cause` as metadata. It never logs
  the secret, the key, the signature, the header value or the body. A test
  captures the logs.
- **Malformed input is always a refusal, never a 500 or a trap.** Every
  parse is a failable step mapped to a `Cause`. That covers a missing
  header, a non-numeric `t`, no `v1`, bad hex or base64, bad DER, and an
  empty body. Ruby's blanket `rescue` is not imitated: each refusal knows
  its cause.
- The pure `verify(body:headers:now:)` uses typed throws, so a unit test
  switches over `cause` exhaustively.

### 8. The clock is a parameter; tests sign with a CumulusTesting helper (Q8)

- `verify(body:headers:now:)` takes `now`. Unit tests pass a fixed instant
  to pin the tolerance edges: 299 s, 300 s and 301 s, past and future.
- `Request.verifiedWebhookBody` passes `Date()`. Request tests sign at
  `Date()` too, which is well inside 300 s.
- ADR 0047's clock is `JobQueue.clock`, which is package-scoped and belongs
  to the queue (`JobQueue.swift:201`). No app-wide clock exists. Adding
  `app.cumulus.clock` for one parameter would be a speculative API, so none
  is added.
- **The signer**, in CumulusTesting. It is the Swift analogue of
  stripe-ruby's `generate_header`:

  ```swift
  /// Headers a provider would send, for request tests. Rails analogue:
  /// `Stripe::Webhook::Signature.generate_header`.
  public enum WebhookTestSignature {
      /// `t=<at>,v1=<hex HMAC-SHA256(secret, "<t>.<body>")>`.
      public static func stripe(body: some DataProtocol, secret: String, at: Date = Date()) -> String
      /// Both SendGrid headers, signed with `privateKey`; the matching
      /// public key for `.sendGrid(publicKey:)` is
      /// `privateKey.publicKey.derRepresentation.base64EncodedString()`.
      public static func sendGrid(
          body: some DataProtocol, privateKey: P256.Signing.PrivateKey, at: Date = Date()
      ) throws -> HTTPHeaders
  }
  ```

  It uses `P256.Signing.PrivateKey.signature(for:)` (`ECDSA.swift:182`),
  `ECDSASignature.derRepresentation` (`:130`) and
  `PublicKey.derRepresentation` (`ECDH.swift:138`). A test makes a fresh key
  with `P256.Signing.PrivateKey()`.
- The helper shares the HMAC primitive with the verifier but not its
  parsing. Its correctness is anchored by the provider vectors in the tests
  below, which come from outside Cumulus.

### 9. ActivityPub's HTTP Signatures stay in #473 (Q9)

- They are a different shape from these two schemes:
  - signed headers, not timestamp plus body;
  - a `Digest` header;
  - a per-actor RSA key fetched over the network;
  - an HTTP-date window.
- RSA is in swift-crypto's `_CryptoExtras` product, which Vapor does not
  link (`vapor/Package.swift:101`). #473 already records that product as
  its own port decision.
- Folding it in would turn `WebhookSignature` into a general
  signature-scheme framework for a third shape that shares no code with the
  other two.

### 10. 1 MiB is enough (Q10)

- SendGrid posts a batch every 30 seconds or at 768 KB (SendGrid blog, "The
  Power of Event Webhooks", read via search 2026-12-15; the reference pages
  do not state a size). With headers outside the count, 768 KB fits the
  1 MiB POST limit (`Cumulus+Routes.swift:109`). Stripe events are far
  smaller.
- **Named check (#468):** confirm the 768 KB figure in SendGrid's reference
  documentation, or log the size of real batches for a week after deploy. A
  413 is retried for 24 h and then lost. If batches run larger, the fix is a
  per-route body limit, which is a separate ADR, not a quiet raise.

## Threats and the test for each

These are #441's tests in `Tests/CumulusCoreTests/WebhookSignatureTests.swift`,
plus one request test.

| Threat | Test |
| --- | --- |
| Forged signature (random `v1` / random DER) | `forgedSignatureRefused` (both schemes) |
| Body changed by one byte | `oneChangedByteRefused` (both), inside `verifiesExactRawBytes` (600 KB, CRLF, non-ASCII) |
| Signature for another secret or key | `otherSecretRefused`, `otherKeyRefused` (sendgrid-ruby's `FAILING_PUBLIC_KEY`) |
| Stripe event replayed outside tolerance | `stripeToleranceWindow`: 300 s passes, 301 s past refused |
| Future timestamp | `stripeToleranceWindow`: 301 s ahead refused |
| Missing header | `malformedSignatureHeaders` table: no `Stripe-Signature`; no SendGrid signature; no SendGrid timestamp |
| Malformed header | the same table: `t=abc`, no `t`, no `v1`, odd hex, bad base64, bad DER, empty body, `v0` only; plus a property test over random header strings: always a `WebhookRefusal`, never a trap |
| Missing secret (fails closed) | `unconfiguredSecretRefuses`: `.stripe(secret: nil / "" / "  ")` and `.sendGrid(publicKey: nil)` refuse a correctly signed request |
| Malformed SendGrid key | `malformedKeyThrows` |
| Valid event | `stripeVectorsFromStripeRuby`, `sendGridVectors`; several `v1` in any order with unknown entries (`secret=`, `destination=`, `v0=`) passes when any `v1` matches |
| Reason leaked or secret logged | `refusalBodyAndLogs`: the body holds only the reason phrase; captured log lines carry scheme and cause, never the secret, signature or body |
| Form-token check runs first | request test `signedWebhookThroughPostRoute`: unsigned POST through `PostRoute` in `Group(formToken: .skip)` is refused by the verifier (400 or 401, verifier log line), not 403 from the form token; a signed one reaches the action |

**Where the vectors come from.**

- **Stripe:** fixtures produced by stripe-ruby 19.6.2's
  `Stripe::Webhook::Signature.compute_signature` and `generate_header`.
  - The gem is not installed on this machine. #441 installs it into a
    scratch gem home (`gem install stripe -v 19.6.2 --install-dir …`) and
    commits each fixture with the `ruby -e …` command that made it.
  - As a cross-check that needs no gem, the same MAC is produced with
    `printf '%s.%s' "$t" "$body" | openssl dgst -sha256 -hmac "$secret"`.
- **SendGrid:**
  - **The gem's own spec fixture** (`spec/fixtures/event_webhook.rb` at tag
    6.7.0): `PUBLIC_KEY`, `SIGNATURE`, `TIMESTAMP = '1600112502'`, and
    `PAYLOAD`. These were produced by SendGrid and pass in the gem's CI.
    `PAYLOAD` is Ruby `to_json` of one event plus `"\r\n"`. #441 commits
    its exact bytes, made with `ruby -rjson -e` against the gem's fixture
    file, and states the byte count.
  - **One OpenSSL-made pair:** `openssl ecparam -name prime256v1 -genkey`,
    `openssl pkey -pubout -outform DER | base64`,
    `openssl dgst -sha256 -sign key.pem` over the timestamp and payload,
    then `base64`. It is committed with those commands, as #441's criterion
    asks.

## Rails analogue and the divergence

Rails apps use the vendors' gems: `Stripe::Webhook.construct_event` and
`SendGrid::EventWebhook#verify_signature`, in a controller that skips
forgery protection or is an `ActionController::API`. Cumulus diverges in
these ways:

- **No provider SDK.** Each scheme is about 40 lines over swift-crypto and
  is tested against the gems' own outputs. No Swift Stripe or SendGrid
  package is assumed or added.
- **It returns bytes, not a parsed event.** `construct_event` returns a
  `Stripe::Event`. Cumulus has no Stripe types, so the action decodes the
  verified `Data` into its own `Codable`. Swift has no runtime
  `construct_from` to build one dynamically.
- **The failure modes are fixed in one typed place.** Each refusal is a
  `Cause` and a status, not a string message from a blanket `rescue`.
- **It fails closed** when unconfigured (the SendGrid fix).
- **The Stripe window is symmetric.** A future timestamp is refused too.
- **A bad SendGrid key refuses boot**, where Prose failed per request.

## Rejected

- **App code only, in prose-swift.** Defensible, and the issue offered it.
  It was rejected because the dangerous parts (fail-closed, constant time,
  never a 500, quiet refusals, log hygiene) would be written twice, without
  the framework's tests, by the same process that produced Prose's
  fail-open.
- **A public `WebhookScheme` protocol or a generic
  HMAC-over-timestamped-payload builder.** More magic than it's worth: two
  providers do not make a plug-in system, and a generic builder invites
  apps to assemble their own schemes badly.
- **A route option, such as
  `PostRoute("webhooks/stripe", …, verifiedBy: \.stripe)`, or a
  `BeforeFilter`.** More magic than it's worth: it would wire secrets
  through the static route table and hide the step that hands the action
  its bytes. One `try` line in the action is clearer.
- **Reading `Environment.get` in the action on every request.** Tests could
  not inject a value without changing the shared process environment, the
  SendGrid key would be parsed on every request, and "warn once" would have
  nowhere to live.
- **Deduplicating the refusal log** (one line per cause per process). It
  needs shared mutable state to save log lines that signal a real outage.
- **A SendGrid freshness window.** Unverifiable against SendGrid's retry
  behaviour, so it risks losing genuine retries (decision 4).
- **Covering ActivityPub signatures.** A third, unrelated shape (decision
  9).

## What the implementation touches (#441)

- **CumulusCore**, new file `Sources/CumulusCore/Security/WebhookSignature.swift`.
  It holds:
  - `WebhookSignature`, with a private scheme enum;
  - `WebhookRefusal` and its `Cause`;
  - `WebhookKeyError`;
  - `Request.verifiedWebhookBody(_:)`;
  - a private hex decoder that returns nil on odd length or a non-hex
    character.
- **CumulusTesting**, new file `Sources/CumulusTesting/WebhookTestSignature.swift`.
- **Tests:**
  - `Tests/CumulusCoreTests/WebhookSignatureTests.swift`, with the table
    above;
  - fixtures under `Tests/CumulusCoreTests/Fixtures/webhooks/`, each with
    the command that made it;
  - one request test through `PostRoute` in `Group(formToken: .skip)`;
  - the high-S and constant-time named checks (decision 3), run on macOS
    and in the `swift:6.2-noble` container.
- **No new dependency.** `Crypto` comes through Vapor's
  `@_exported import Crypto`, as `SignedMessage` already uses it. No
  `_CryptoExtras`. No migration.

## Out of scope

- Signing outgoing webhooks (`X-Prose-Signature`, #469).
- What the events do (#460, #468), and `StripeEvent` and `SendGridEvent`
  decoding.
- Rate limiting the webhook routes (Prose has none).
- ActivityPub HTTP Signatures (#473).
- IP allow-listing (Stripe recommends it). That is a deploy concern for
  #477, not app code.
- A per-route body limit (decision 10, only if the named check fails).
- An app-wide clock.

## Consequences

- **#468** (draft 41) must change:
  - Its criterion "a timestamp outside draft 14's tolerance is 401" is
    dropped: SendGrid has no window (decision 4).
  - Its call site becomes
    `req.verifiedWebhookBody(req.application.webhookSignatures.sendGrid)`.
    There is no `SendGridSignature` type and no `req.cumulus.config`.
  - Its boot warning comes from `configureWebhooks`, whatever the mail
    provider.
  - #468 does not deduplicate on `sg_event_id` (owner, 2026-12-15): the
    replay exposure recorded in decision 4 is accepted.
- **#460** (draft 33) must change:
  - Its call site becomes
    `req.verifiedWebhookBody(req.application.webhookSignatures.stripe)`.
    `req.verifyStripeSignature(secret:)` does not exist.
  - A missing secret answers 400, as the issue already says.
- **#441** (draft 14) must change:
  - Its illustrative `req.verifiedWebhook(.stripe(secret:))` becomes
    `req.verifiedWebhookBody(_:)` with a stored `WebhookSignature`.
  - Its criteria otherwise stand, with the symmetric Stripe window settled
    (future refused) and the SendGrid "no window" branch taken.
  - It adds the two named checks and the malformed-key boot refusal.
