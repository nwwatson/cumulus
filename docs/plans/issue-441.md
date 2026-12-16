# Issue #441: Core: inbound webhook signature verification — Stripe HMAC and SendGrid ECDSA (per the ADR from draft 04)

## Understanding

Implement ADR 0072 (`docs/adr/0072-inbound-webhook-signatures.md`, accepted
2026-12-15) exactly. Read it first; where the issue body and the ADR
disagree, the ADR wins (the issue's own "Changes from the accepted M5 ADRs"
section says so). In short:

- A public value `WebhookSignature` in CumulusCore with two closed schemes,
  `.stripe(secret:tolerance:)` and `.sendGrid(publicKey:)`, a pure
  `verify(body:headers:now:) throws(WebhookRefusal) -> Data`, and
  `Request.verifiedWebhookBody(_:)` which calls it with `Date()` and logs one
  warning on refusal. The issue's sketched `req.verifiedWebhook(.stripe(…))`
  does not exist.
- Stripe: 300 s tolerance on **both** sides. SendGrid: **no** freshness
  window, no dedupe. Unconfigured (nil/blank) refuses every request. A
  SendGrid key that is set but does not parse throws `WebhookKeyError.malformed`
  (refuses boot).
- `WebhookTestSignature` signers in CumulusTesting.
- Two named checks (decision 3). Both were pre-probed while planning; see
  "Named checks" below. The results change one implementation detail: the
  Stripe compare uses the ADR's stated fallback.

The Prose sources (`prose-rails/app/controllers/webhooks/stripe_controller.rb`,
`sendgrid_controller.rb`) and the two gems were surveyed by the ADR; its
"What Prose actually does" section is the behaviour to plan against. The
SendGrid gem file and its spec fixture were re-read at tag 6.7.0 while
planning and match the ADR.

The issue can be implemented as written. Its blocker #431 is closed (ADR
0072 accepted).

### Named checks: planner's results (2026-12-16)

**Check 1 — the high-S SendGrid fixture verifies on both backends: PASSED.**

- The gem's `SIGNATURE` decodes to r = `61D056D1…B4BBA654`,
  s = `C818970D6CCCFAE39EE56D09B86FA5B9001B3C8A8787CF4CD794E5B8BB4466D3`.
  s is above n/2 (`7FFFFFFF800000007FFFFFFFFFFFFFFFDE737D56D38BCF4279DCE5617E3192A8`),
  so it is a high-S signature.
- macOS, Swift 6.4.4, CryptoKit: `isValidSignature` is `true`; one changed
  payload byte is `false`; `FAILING_PUBLIC_KEY` is `false`.
- `swift:6.2-noble` container (Swift 6.2.4, aarch64), swift-crypto 4.5.2
  built on the container's own filesystem (BoringSSL): the same three
  results.
- OpenSSL 3.6.3 also answers `Verified OK`.
- So **no S normalisation is needed**. The implementer does not add any.
- On both backends bad DER (empty, truncated, 70 × `0xFF`) and a bad key
  throw `CryptoKitASN1Error`; nothing traps.

**Check 2 — is the MAC `==` constant-time on Darwin: NOT CONFIRMED from
Apple's documentation. Take the ADR's fallback.**

- Apple's documentation pages for `MessageAuthenticationCode`, both
  `==(_:_:)` overloads, `HMAC`, `HashedAuthenticationCode` and the three
  `HMAC.isValidAuthenticationCode(_:authenticating:using:)` overloads were
  fetched on 2026-12-16. None contains the words "constant", "timing" or
  "side channel". The macOS SDK's `CryptoKit.swiftdoc` has none either.
- The only evidence is source: on Apple platforms swift-crypto 4.5.2
  re-exports CryptoKit (`CRYPTO_IN_SWIFTPM_FORCE_BUILD_API` is defined only
  for Linux, Android, Windows, WASI and OpenBSD, `swift-crypto/Package.swift`).
  The shared source says of the internal `isValidAuthenticationCode`
  "The comparison is done in constant-time" (`MACFunctions.swift:68`) and
  implements it as `mac == authenticationCode(…)`; `==` calls `safeCompare`,
  whose Apple branch is `coreCryptoSafeCompare` (`Util/SafeCompare.swift`).
  That is strong evidence, but it is not Apple's documentation of CryptoKit's
  shipped binary.
- ADR 0072 decision 3 already says what to do then: **use
  `HMAC<SHA256>.isValidAuthenticationCode` per `v1` entry, and consider at
  most 8 `v1` entries.** This is also what the issue's own criterion names
  ("swift-crypto's `isValidAuthenticationCode` over the decoded bytes"). It
  is the API whose purpose is verification, and on Linux it is the
  BoringSSL constant-time compare. The cost is at most 8 hashes of a body
  of at most 1 MiB, only for a header that carries that many `v1` entries.
- Because the ADR states this fallback itself, no ADR change is needed.

**How each result is recorded** (implementer's duty, see Order of
Operations steps 9 and 10):

1. Check 1: the committed test `sendGridVectors` is the durable record. It
   asserts that the fixture's s is above n/2 (so the test cannot silently
   stop being a high-S test) and that it verifies. It runs on macOS in
   `bin/check` and in the container in step 9. The PR body states both
   results with the Swift versions.
2. Check 2: a `//` comment on the Stripe compare in `WebhookSignature.swift`
   states the date, what was read, that Apple's documentation does not state
   it, and that the ADR's fallback is therefore in use. The PR body repeats
   it. Post the same paragraph as a comment on issue #431 (the ADR's issue),
   so the ADR's readers find it. Do not edit `docs/adr/0072-…md`: accepted
   ADRs are not edited, and the fallback is the ADR's own text.

## Milestone

M5 (PRD §5). The Prose needs are the two signed inbound webhooks:
`Webhooks::StripeController#create` and `Webhooks::SendgridController#create`
(`config/routes.rb:23-24`). Consumers: #468 (SendGrid event webhook, first)
and #460 (Stripe webhook). Neither can be ported safely without a verifier.

## ADR Coverage

Complete. ADR 0072 covers every app-developer-facing name this issue adds:
`WebhookSignature` (`.stripe`, `.sendGrid`, `isConfigured`, `verify`),
`WebhookRefusal` and `WebhookRefusal.Cause`, `WebhookKeyError`,
`Request.verifiedWebhookBody(_:)`, and CumulusTesting's
`WebhookTestSignature`. It extends ADR 0044 and 0048 (`PostRoute` in
`Group(formToken: .skip)`), which are already implemented. No `/design-api`
run is needed. No dependency is added: `Crypto` comes through
`import Vapor` (`vapor/Sources/Vapor/Exports.swift:4`), as
`Security/SignedMessage.swift` and `FormToken.swift` already use it.

## Files to Touch

New files:

- `Sources/CumulusCore/Security/WebhookSignature.swift` — `WebhookSignature`
  (public struct over a private scheme enum), `WebhookRefusal` with `Cause`,
  `WebhookKeyError`, `Request.verifiedWebhookBody(_:)`, a private hex
  decoder and the private Stripe header parser. About 150–200 lines. All
  public declarations carry `///` naming the Rails analogue (the vendor
  gems) and saying that verification runs before the body is parsed.
- `Sources/CumulusTesting/WebhookTestSignature.swift` — the two signers of
  ADR decision 8. `import Vapor` and `Foundation` only; no `Testing`, no
  `VaporTesting` (CumulusFixtures, a plain library, links this target).
- `Tests/CumulusCoreTests/WebhookSignatureTests.swift` — the unit suite
  (threat table).
- `Tests/CumulusCoreTests/WebhookRequestTests.swift` — the request tests
  through `PostRoute` in `Group(formToken: .skip)`, and the log capture.
- `Tests/CumulusCoreTests/WebhookTestSupport.swift` — fixture loader
  (`#filePath`-relative), a seeded random generator for the property test,
  and a log handler that records level, message **and merged metadata**
  (the existing `CapturingLogHandler` in `AssetsTests.swift` records the
  message only; do not change it).
- `Tests/CumulusCoreTests/Fixtures/webhooks/README.md` — the exact command
  that made each fixture, its byte count and SHA-256.
- `Tests/CumulusCoreTests/Fixtures/webhooks/stripe-payload.json`,
  `stripe-header.txt`, `stripe-header-two-secrets.txt` — from stripe-ruby
  19.6.2.
- `Tests/CumulusCoreTests/Fixtures/webhooks/sendgrid-gem-payload.bin` — the
  gem fixture's `PAYLOAD`: 327 bytes, ending `7d 5d 0d 0a`, SHA-256
  `ef3e4606385ea6adbc55fceb6117cf2784040cf145a010e5ef4afc2bc7c70452`
  (measured while planning).
- `Tests/CumulusCoreTests/Fixtures/webhooks/openssl-payload.bin`,
  `openssl-public-key.b64`, `openssl-signature.b64` — the OpenSSL-made pair.

Existing files (the only two):

- `docs/issues/m5/README.md` — tick `- [ ] #441 (14-core-webhook-signature-verification)`
  (line 453). Allowed shared edit.
- **`Package.swift` — one line, outside the allowed set, called out on
  purpose.** Add `exclude: ["Fixtures"]` to the `CumulusCoreTests` test
  target, with a one-line comment ("webhook fixtures are read from the
  source tree via #filePath"). ADR 0072 puts the fixtures under
  `Tests/CumulusCoreTests/Fixtures/webhooks/`; without the `exclude`
  SwiftPM reports unhandled files in the target on every build. Every other
  test target with fixture files does the same (`CumulusViewTests`,
  `CumulusTemplatesTests`, `CumulusCLITests`). Parallel sessions may also
  touch this target's declaration; the conflict is one line. **If the
  coordinator refuses this edit**, the fallback is: no `Fixtures/`
  directory; every fixture becomes a base64 string literal in
  `WebhookTestSupport.swift` beside the command that made it (base64, never
  a plain literal, so the CRLF survives formatting). That deviates from the
  ADR's stated path and must be said in the PR body.

Not touched: `Sources/CumulusCore/Routing/*` (owned by #436 — body
collection already gives `req.body.data`), `docs/adr/0072-…md`,
`.claude/skills/cumulus-conventions/SKILL.md`, `Sources/CumulusFixtures/`,
`Sources/cumulus/` (templates and generators).

## Order of Operations

0. `git fetch` and rebase on `origin/master`. Confirm
   `Sources/CumulusCore/Security/WebhookSignature.swift` does not exist and
   `grep -rn "WebhookSignature\|WebhookRefusal\|WebhookKeyError" Sources`
   finds nothing.

1. **Name probe.** Before writing code, add a throwaway test file with one
   `typealias` per new public name (`WebhookSignature`, `WebhookRefusal`,
   `WebhookKeyError`, `WebhookTestSignature`) under
   `import Foundation; import Vapor`, and run `swift build --build-tests`
   piped through `grep "cannot find type"`. All four must report "cannot
   find type" (ADR 0023: no public name may shadow a Foundation or Vapor
   top-level name; only that diagnostic proves a name free). Delete the
   file. `PublicTypeNameTests` scans `Sources/CumulusCore` and
   `Sources/CumulusTesting` on its own, so no test edit is needed.
   **Amended 2026-12-16 (build stage):** that was wrong. `bin/check` fails
   `scannerFindsCumulusTestingsSurface`
   (`Tests/CumulusDataTests/PublicTypeNameTests.swift`), which pins
   CumulusTesting's public types to an exact list (ADR 0028 decision 2).
   ADR 0072 decision 8 adds `WebhookTestSignature` to that surface, so add
   it to the expected list (sorted) and rename the test from "six" to
   "seven" public types. No other edit to that file.

2. **Fixtures.** Create the directory and README. Commands (record each in
   the README exactly as run, with byte count and `shasum -a 256`):
   - Stripe. Install the gem into a scratch gem home outside the repo:
     `gem install stripe -v 19.6.2 --install-dir "$SCRATCH/gems"`. Fixed
     values: secret `whsec_test_cumulus_441`, `t = 1765843200`. Write the
     payload with `printf` (no trailing newline); include a non-ASCII
     character and a `\n` inside it. Then
     `GEM_HOME="$SCRATCH/gems" ruby -rstripe -e '…'` calling
     `Stripe::Webhook::Signature.compute_signature(Time.at(t), payload, secret)`
     and `generate_header(Time.at(t), signature)`, reading the payload file
     in binary mode, writing `stripe-header.txt`. For
     `stripe-header-two-secrets.txt`, compute a second signature with secret
     `whsec_test_cumulus_441_old` and write
     `t=…,v1=<old>,v1=<current>` by hand in the same `ruby -e`.
     Cross-check without the gem and record the command and that it agreed:
     `{ printf '%s.' "$t"; cat stripe-payload.json; } | openssl dgst -sha256 -hmac "$secret"`.
   - SendGrid, gem fixture. Download
     `spec/fixtures/event_webhook.rb` at tag `6.7.0` from
     `raw.githubusercontent.com/sendgrid/sendgrid-ruby` into a scratch
     directory, read it, then
     `ruby -rjson -e 'load ARGV[0]; STDOUT.binmode; STDOUT.write Fixtures::EventWebhook::PAYLOAD' <path> > sendgrid-gem-payload.bin`.
     It must be 327 bytes with the SHA-256 above. `PUBLIC_KEY`,
     `FAILING_PUBLIC_KEY`, `SIGNATURE`, `FAILING_SIGNATURE` and
     `TIMESTAMP = "1600112502"` go into the test file as string constants
     with the gem path and tag in a comment.
   - SendGrid, OpenSSL pair. `openssl ecparam -name prime256v1 -genkey -noout -out key.pem`;
     `openssl pkey -in key.pem -pubout -outform DER | base64 > openssl-public-key.b64`;
     write `openssl-payload.bin` with `printf` (include `\r\n` and non-ASCII);
     `{ printf '%s' "$ts"; cat openssl-payload.bin; } | openssl dgst -sha256 -sign key.pem | base64 > openssl-signature.b64`.
     **Do not commit `key.pem`.** The README says that ECDSA signing is
     randomised, so re-running gives a different, equally valid signature.
   - Add `exclude: ["Fixtures"]` to `CumulusCoreTests` in `Package.swift`.
   - Verify: `swift build --build-tests 2>&1 | grep -i unhandled` prints
     nothing.

3. **`WebhookSignature.swift`: types.** Write the public surface exactly as
   ADR decision 1 and decision 7 spell it. Details the ADR leaves to the
   implementer, fixed here:
   - "Blank" means nil, empty, or every character is whitespace. The Stripe
     secret is otherwise used untrimmed, as its UTF-8 bytes.
   - `.sendGrid(publicKey:)`: decode base64 with `.ignoreUnknownCharacters`,
     then `P256.Signing.PublicKey(derRepresentation:)`. A decode failure,
     zero decoded bytes or a parse failure throws `WebhookKeyError.malformed`.
   - `WebhookKeyError`: `enum WebhookKeyError: Error, Sendable, Equatable`
     with the one case `malformed` and a `CustomStringConvertible`
     description that says what is expected (base64 DER P-256 public key)
     and never contains the key.
   - `WebhookRefusal`: `scheme` is `"stripe"` or `"sendGrid"`; `status` is
     `.badRequest` or `.unauthorized`; `reason` is `status.reasonPhrase`
     and nothing else. Its initialiser is internal.
   - **`Cause.missingHeader`'s string is the header's name; `Cause.malformedHeader`'s
     string is one of a closed set of literals, never any part of the
     request.** The set: `"t is missing or not a number"`,
     `"no v1 signature"`, `"signature is not base64"`,
     `"signature is not DER"`. The tests pin these.
   - Verify: `swift build` with warnings as errors.

4. **`verify`.** Typed throws; every step is failable and maps to a `Cause`;
   no `!`, no `try!`, no unchecked arithmetic. Order of checks, both schemes:
   `notConfigured` → headers (`missingHeader`, then `malformedHeader`) →
   `emptyBody` (nil buffer or zero readable bytes) → signature
   (`signatureMismatch`) → Stripe only, `timestampOutsideTolerance`.
   Return `Data(buffer: body)`, the readable bytes unchanged. Never call
   `req.content`.
   - Stripe header (`Stripe-Signature`, first header line of that name),
     following stripe-ruby `webhook.rb:104-109`: split on `,`, drop leading
     whitespace of each item, split each item at its first `=`; items
     without `=` and unknown keys are ignored. The first `t` item must be
     1 or more ASCII digits `0-9` only and fit `Int64`
     (`Int64(String)` after the digit check; no `0x`, `_`, sign or
     whitespace), else `malformedHeader("t is missing or not a number")`.
     No `v1` item at all is `malformedHeader("no v1 signature")`.
   - Stripe compare (the fallback from check 2): build
     `Data("\(t).".utf8) + body` once. Take the first 8 `v1` items only.
     Hex-decode each (upper or lower case); one that is not exactly 64 hex
     digits is skipped. Pass each decoded 32-byte value to
     `HMAC<SHA256>.isValidAuthenticationCode(_:authenticating:using:)` with
     `SymmetricKey(data: Data(secret.utf8))`. Any `true` passes. Never
     compare hex strings. Put the recording comment from "Named checks" on
     this code.
   - Stripe tolerance, after the signature: refuse when `|now − t| > tolerance`.
     Compute the difference so that no `t` can trap: compare in `Double`
     (`abs(now.timeIntervalSince1970 - Double(t))` against the tolerance in
     seconds), not by subtracting `Int64` values. `t = Int64.max` must be a
     refusal, not a crash.
   - SendGrid: headers `X-Twilio-Email-Event-Webhook-Signature` and
     `X-Twilio-Email-Event-Webhook-Timestamp`, each `missingHeader(name)`
     when absent (signature checked first). The timestamp value is used
     as its raw UTF-8 bytes and is never parsed or aged. The signature is
     decoded with strict `Data(base64Encoded:)` → `"signature is not base64"`;
     `P256.Signing.ECDSASignature(derRepresentation:)` →
     `"signature is not DER"`; then
     `publicKey.isValidSignature(signature, for: Data(timestamp.utf8) + body)`.
     No S normalisation (check 1).

5. **`Request.verifiedWebhookBody(_:)`.** Calls
   `verify(body: body.data, headers: headers, now: Date())`. On a refusal it
   logs exactly one `.warning` with message `webhook refused` and metadata
   `scheme` and `cause` (the cause's description, for example
   `missingHeader("Stripe-Signature")`), then rethrows. It logs nothing
   else: not the secret, key, header values, signature or body. Note for
   the tests: Vapor's `ErrorMiddleware` (and Cumulus's `ErrorPagesMiddleware`
   around it) logs a second warning whose message is the reason phrase, with
   `method`, `url` and `userAgent` metadata. That line is expected.

6. **`WebhookTestSignature.swift`** as ADR decision 8 spells it. Stripe:
   `t` is `Int(at.timeIntervalSince1970)`; output
   `t=<t>,v1=<lowercase hex>`. SendGrid: returns both headers; signs
   `Data(timestamp.utf8) + body` with `privateKey.signature(for:)` and
   base64-encodes `derRepresentation`. `///` docs name
   `Stripe::Webhook::Signature.generate_header` as the Rails analogue.

7. **Unit tests** (`WebhookSignatureTests.swift`), see Test Strategy. Run
   `swift test --filter WebhookSignatureTests`.

8. **Request tests** (`WebhookRequestTests.swift`), see Test Strategy. Run
   `swift test --filter WebhookRequestTests`.

9. **Linux proof.** Commit locally, then in a `swift:6.2-noble` container on
   its own filesystem (not a bind-mounted build directory):
   `git archive HEAD | docker run -i --rm swift:6.2-noble bash -c 'mkdir /w && cd /w && tar -x && timeout 3000 swift test --filter "WebhookSignatureTests|WebhookRequestTests"'`.
   The image has no `curl`; nothing here needs it. The line
   `Internal Error: dataCorrupted … "Corrupted JSON"` is harmless (ADR 0017).
   All cases must pass, `sendGridVectors` in particular (check 1 on
   BoringSSL). Also confirms the `Fixtures/webhooks` path spelling on a
   case-sensitive filesystem.
   - If, against the planner's probe, the high-S fixture fails on either
     backend: stop. Do not add normalisation on your own. ADR 0072 says the
     verifier then normalises S and the decision is written down; that is a
     new `extends 0072` record through `/design-api`, not an edit to 0072.

10. **Gate and records.** `swift format --in-place --recursive Sources Tests Plugins`,
    then `bin/check`. Tick #441 in `docs/issues/m5/README.md`. PR body:
    `bin/check` result; both named-check results with platforms and Swift
    versions; the `Package.swift` line and why; "no ADR change". Post the
    check 2 paragraph on issue #431. Commit message body says "Serves M5".
    The CLI generator is not changed, so the generator build run is not
    needed.

## Test Strategy

Swift Testing throughout. No MongoDB is needed by any test here, so nothing
is gated or skipped. No golden files change. No existing test changes.

**`@Suite("WebhookSignature (ADR 0072)")` in `WebhookSignatureTests.swift`.**
All cases call the pure `verify(body:headers:now:)` with a fixed `now` and
check `cause` and `status` of the thrown `WebhookRefusal`.

| Case | What it pins |
| --- | --- |
| `stripeVectorsFromStripeRuby` | `stripe-header.txt` over `stripe-payload.json` verifies at `now = t`; returns the same bytes. `stripe-header-two-secrets.txt` verifies with either secret. A header with `v1` entries in any order plus `secret=`, `destination=`, `payload=` and `v0=` entries passes when any `v1` matches. Uppercase hex passes. A space after each comma passes. The valid signature as the 8th `v1` passes; as the 9th it is `signatureMismatch` (the cap). |
| `stripeToleranceWindow` | With a correctly signed request: `now − t` of 299 s and 300 s pass; 301 s is `timestampOutsideTolerance`; the same three values with `t` ahead of `now`. A custom `tolerance:` moves the edge. A wrong signature with an expired `t` is `signatureMismatch` (signature is checked first). |
| `sendGridVectors` | The gem's `PUBLIC_KEY`, `SIGNATURE`, `TIMESTAMP` over `sendgrid-gem-payload.bin` (asserted to be 327 bytes) verify. Asserts the fixture's s (bytes 32–63 of `ECDSASignature.rawRepresentation`) is greater than n/2, compared bytewise against the constant given under "Named checks". The OpenSSL pair verifies. `now` far from the timestamp (years) still verifies: no window. |
| `forgedSignatureRefused` | Stripe: 32 random bytes as `v1`. SendGrid: a fresh key's valid DER signature over other bytes, and the gem's `FAILING_SIGNATURE`. All `signatureMismatch`. |
| `otherSecretRefused`, `otherKeyRefused` | A header signed with another secret; the gem's `FAILING_PUBLIC_KEY` against the valid signature. `signatureMismatch`. |
| `verifiesExactRawBytes` | A 600 KB body built in the test (CRLF line ends, non-ASCII text, a NUL byte), signed with `WebhookTestSignature` for both schemes: verifies, and the returned `Data` equals the input. Flipping one bit at the first, a middle and the last byte each gives `signatureMismatch` (this is `oneChangedByteRefused` for both schemes). For SendGrid, changing the timestamp header also fails. |
| `malformedSignatureHeaders` | A parameterised table, one expected `Cause` per row. Stripe: no header → `missingHeader("Stripe-Signature")`; `""`, `t=abc`, `t=`, `t=0x10`, `t=1_000`, `t=-5`, a 20-digit `t`, no `t`, → `malformedHeader("t is missing or not a number")`; `t=1` alone and `t=1,v0=…` → `malformedHeader("no v1 signature")`; `v1` with odd-length hex, non-hex, 62 or 66 digits, empty → `signatureMismatch`; `t = Int64.max` with a correct signature → `timestampOutsideTolerance`; nil body and zero-length body with valid headers → `emptyBody`. SendGrid: no signature header; no timestamp header (each `missingHeader` with its name); signature `"%%%"` → `"signature is not base64"`; base64 of `[0x30]`, of 70 × `0xFF`, of empty → `"signature is not DER"`; nil and empty body → `emptyBody`. Statuses: every Stripe row 400, every SendGrid row 401. |
| `randomHeadersNeverTrap` | The property test. A seeded SplitMix64 generator (fixed seed, so a failure reproduces) makes 2,000 Stripe header strings from a token alphabet (`t=`, `v1=`, `v0=`, `,`, `=`, spaces, digits, hex, long digit runs, random Unicode scalars) and 2,000 SendGrid signature/timestamp pairs (random bytes base64-encoded, DER-looking prefixes starting `0x30`, random ASCII). Each `verify` call must throw a `WebhookRefusal`; none returns and none traps. |
| `unconfiguredSecretRefuses` | `.stripe(secret: nil)`, `""`, `"  "`, `"\n\t"` and `.sendGrid(publicKey: nil)`, `""`, `"  "`: `isConfigured` is false and a **correctly signed** request (signed with a real secret or key) is `notConfigured`, with status 400 and 401. A request with no headers at all is also `notConfigured` (checked before headers). Configured values report `isConfigured == true`. |
| `malformedKeyThrows` | `#expect(throws: WebhookKeyError.malformed)` for `"not base64 !!"`, base64 of random bytes, the gem's key cut short, and a valid key with one DER byte changed. The gem's key with line breaks inserted parses (lenient base64). The error's description does not contain the input. |
| `malformedKeyRefusesBoot` | A test-local copy of the ADR's `configureWebhooks(_:environment:)` (15 lines, app code in the ADR) is called with a bad `SENDGRID_WEBHOOK_VERIFICATION_KEY`: it throws `WebhookKeyError.malformed` and nothing was stored on the app. With both variables unset it does not throw and logs one warning per variable. |
| `testSignersMatchVendorVectors` | `WebhookTestSignature.stripe(body:secret:at:)` for the fixture's payload, secret and `t` equals `stripe-header.txt` byte for byte. This anchors the signer to stripe-ruby, so the suite's signed requests are not self-referential. The SendGrid signer's output verifies with `privateKey.publicKey.derRepresentation.base64EncodedString()`. |

**`@Suite("Webhook requests (ADR 0072)")` in `WebhookRequestTests.swift`.**
A file-local `RouteDefinition` (write `CumulusCore.Group`: a bare `Routes`
or `Group` is ambiguous with Vapor's in test files) holding
`Group(formToken: .skip) { PostRoute("webhooks/stripe", …); PostRoute("webhooks/sendgrid", …) }`
at top level. Controllers are **not** `private` or `fileprivate` and their
actions return the concrete `HTTPStatus` (Swift 6.2.4 on Linux hangs
compiling `some` over a file-private type passed to a route). The
`WebhookSignature` values reach the action through a test-local
`StorageKey`, as the ADR's app code does. The app is made as
`withCookieApp` in `SignedCookiesTests.swift` does it: `Application.make`
with a logger over the new metadata-recording handler, then
`app.cumulus.secrets.configure(reading: productionSecret)` (any non-GET
route needs it) and `app.cumulus.routes(…)`.

| Case | What it pins |
| --- | --- |
| `signedWebhookThroughPostRoute` | For each scheme: an unsigned POST with a body and no cookie is refused with 400 (Stripe) or 401 (SendGrid) — **not 422**, which is what the form-token check answers (`FormToken.rejection`; the ADR's table says 403, which is not what the code does). The captured log has a `webhook refused` line and no `form token check failed` line. A request signed with `WebhookTestSignature` at `Date()` answers 200 and the action saw the exact body bytes (the action records them). One changed body byte is refused. Send `Content-Type: application/json`; also send one signed request with **no** `Content-Type` and one with `application/x-www-form-urlencoded`, to show the verifier never depends on content decoding. |
| `refusalBodyAndLogs` | For a table of refusals (missing header, bad signature, unconfigured, stale Stripe `t`): the response body contains only the reason phrase (`Bad Request` / `Unauthorized`), compared for JSON (`Accept: application/json`) and default; it does not contain `signature`, the cause name, or the header name. Exactly one `webhook refused` warning per request, with `scheme` and `cause` metadata equal to pinned strings. No captured line (message or metadata, any level) contains the secret, the public key, the `v1` hex or base64 signature value, or a marker string placed in the body. |
| `unconfiguredRouteRefusesSignedRequest` | With the stored signature unconfigured, a correctly signed request is 400 / 401 and the action never runs (no fail-open through the route). |

`TestBrowser` is not used: under `.skip` with no cookie there is nothing
for it to carry. The issue's "request tests through `TestBrowser`" predates
the ADR, whose own sample test does not use it.

**Mutants to try by hand before opening the PR** (each must fail a named
test; revert each): compare only the first `v1`
(`stripeVectorsFromStripeRuby`); drop the future-side tolerance check
(`stripeToleranceWindow`); return early with the body when unconfigured
(`unconfiguredSecretRefuses`); check tolerance before signature
(`stripeToleranceWindow`); remove the 8-entry cap
(`stripeVectorsFromStripeRuby`); use lenient base64 for the signature
(`malformedSignatureHeaders`); put the header value into `malformedHeader`
(`refusalBodyAndLogs`).

## Non-Goals

- No change to routing or body collection (`Sources/CumulusCore/Routing/`,
  owned by #436). No per-route body limit (ADR decision 10).
- No public protocol, registry, generic HMAC builder, route option
  (`verifiedBy:`) or `BeforeFilter` for verification. No third scheme.
- No `app.cumulus.webhooks` storage and no app-wide clock.
  `configureWebhooks` and `WebhookSignatures` are **app** code for #468 and
  #460; the copy in the test file stays in the test file. Do not add them to
  `Sources/cumulus/AppTemplate` or `Sources/CumulusFixtures`.
- No SendGrid freshness window, no dedupe on `sg_event_id`, no JSON
  parsing, no `StripeEvent` / `SendGridEvent` types.
- No S normalisation (check 1 passed) and no hand-written constant-time
  compare loop.
- No deduplication of refusal log lines.
- No ActivityPub HTTP Signatures (#473), no outgoing webhook signing (#469),
  no `_CryptoExtras`, no new dependency.
- No edit to `docs/adr/0072-…md` (including its "403" in the threat table:
  note it in the PR body), to `SKILL.md`, or to `FormToken.swift` /
  `AssetsTests.swift`'s shared log handler. If app-developer documentation in
  `SKILL.md` is wanted, file a follow-up for the first consumer (#468).
- Do not commit the OpenSSL private key or the scratch gem home.

## Risks

- **Fixture bytes.** The SendGrid payload ends in CRLF and the Stripe
  payload has no trailing newline. An editor or a formatter that "fixes"
  line endings breaks the vectors. The repo has no `.gitattributes`, so git
  does not normalise them; the README's byte counts and SHA-256 and the
  327-byte assertion catch a change. Write fixtures only with `printf` or
  `ruby`, never an editor.
- **`gem install stripe -v 19.6.2`** needs rubygems.org. Ruby 3.3.6 is
  present. If the install is impossible, the OpenSSL cross-check command
  alone can produce the same MAC, but the criterion asks for gem-made
  fixtures: say so in the PR body rather than relabelling.
- **Integer handling of `t`.** `Int64.max`, 20-digit values and the
  tolerance subtraction are the places a trap could hide; the table and the
  property test cover them, and step 4 says how to compute.
- **Second log line.** Vapor's error middleware also logs each refusal
  (reason phrase, method, URL, user agent). A test that expects exactly one
  warning in total fails; count `webhook refused` lines instead.
- **Swift 6.2.4 compile hang** on `some`-typed actions over file-private
  types. Follow the controller shape in `PostRouteTests.swift`, and run the
  container build with a `timeout`.
- **Typed throws through `Data(buffer:)` / Crypto calls.** Crypto's parsers
  throw untyped errors; wrap each in `do/catch` and map to a `Cause`, or
  the function will not type-check as `throws(WebhookRefusal)`.
- **`Package.swift` conflict** with a parallel session on the
  `CumulusCoreTests` target (one line; see Files to Touch for the fallback).
- **Parallel sessions adding a metadata log handler** to CumulusCoreTests
  under the same type name would collide at merge. Name this one
  `WebhookLogHandler` / `WebhookLogRecorder`.

## Amendment 2 (2026-12-16, after review): duplicate `t` and duplicate `Stripe-Signature` headers

The owner accepted review Should-fix 2 ("Apply all", relayed from the M5
session). The boot-path malformed-key test (Should-fix 3) stays with
#460/#468 and is noted on those issues instead. This amendment overrides
anything above that it contradicts.

**What Prose does.** Prose's `Gemfile.lock` has puma 8.0.2 (with thruster
in front), rack 3.2.7 and stripe 19.6.2. In stripe-ruby,
`get_timestamp_and_signatures` (`webhook.rb:104-109`) takes the **first**
`t` (`select { … }[0]`) and **every** `v1`. The Cumulus parser already
keeps the first `t`. When a request carries two `Stripe-Signature` lines,
the Rack server decides what stripe-ruby sees. The working assumption is
that Puma joins repeated header fields into one value with `", "`, so
stripe-ruby sees `line1, line2`: the first line's `t`, and the `v1`
entries from both lines.

**Steps.**
A1. Check the assumption against puma 8.0.2's source: the C parser's
    header handling (`ext/puma_http11/puma_http11.c`, `http_field`) and
    anything in `lib/puma/request.rb` that touches duplicate fields. If
    Puma does **not** join them (for example, the last line wins), stop
    and report what it does. Do not guess.
A2. If Puma joins with `", "`: in `verifyStripe`, read
    `headers[Self.stripeHeader]` (every line, in order). Refuse with
    `.missingHeader` when there are none, and join them with `", "`
    before `StripeHeader.parse`. The `maxStripeCandidates` cap still
    applies across the joined value. Update the `///` on the parser and
    on `verifyStripe` to say this. SendGrid is unchanged. Record any
    duplicate-header decision there only if the ADR already covers it;
    otherwise note it in the report.
A3. Tests, in `WebhookSignatureTests.swift`, as one new
    `@Test` (`stripeDuplicateTimestampAndHeaders`), each case pinning
    stripe-ruby's behaviour:
    - The header is `t=<good>,t=<other>,v1=<mac for good>`: it verifies.
      `t=<other>,t=<good>,v1=<mac for good>` is refused with
      `signatureMismatch`, because the first `t` wins. Use `<other>`
      inside the tolerance window, so the refusal comes from the
      signature and not the clock.
    - Two header lines, where the first is `t=<good>,v1=<wrong>` and the
      second is `v1=<good mac>`: this verifies, because the `v1` from the
      second line counts.
    - Two header lines, where the first has only `v1=<good mac>` and the
      second is `t=<good>`: this verifies, because the joined value
      `v1=…, t=…` holds the only `t`.
    - Two header lines, each with its own `t`, where only the second
      line's `t` and `v1` are right: this is refused, because the first
      line's `t` wins.
    - Where possible, derive the expected verdicts from the stripe-ruby
      gem already installed in the scratchpad gem home, run on the
      `", "`-joined string, and record that command in the test's
      comment.
A4. Run `swift format lint --strict` on the changed files, then
    `swift build --build-tests`, then
    `swift test --skip-build --filter "WebhookSignatureTests|WebhookRequestTests"`.
    Every heavy run goes through
    `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh 441 …`
    with `CUMULUS_TEST_MONGO_URL=mongodb://localhost:27017/cumulus_test_441`.
    Do not commit; the orchestrator runs `bin/check` and commits.

## Complexity Assessment

medium — two new source files of modest size on primitives already in the
graph, with the API fully settled by ADR 0072 and both named checks
pre-probed; the weight is in the fixtures and the test table, plus one
container run, not in design or cross-cutting change. (The `complexity:high`
label predates the ADR.)
