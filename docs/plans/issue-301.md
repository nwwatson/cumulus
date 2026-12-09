# Issue #301: Core: signed, expiring, purpose-scoped tokens (message verifier)

Planned against `master` at `5049dd7` (2026-12-09). The issue has no
comments. Design: ADR 0041
(`docs/adr/0041-public-sessions-and-signed-tokens.md`), decision 1 and
Consequences. Where the issue and the ADR differ, the ADR wins.

## Understanding

Prose mails unsubscribe and email-preferences links that carry a signed
subscriber id, valid 30 days and stored nowhere
(`message_verifier("unsubscribe").generate(id, expires_in: 30.days)`).
Cumulus can sign cookies, but that sign/verify is internal and has no purpose
and no expiry. This issue adds the framework half; #308 and #312 write the
app types.

The whole new public surface is the one ADR 0041 lists, in CumulusCore:

```swift
public protocol SignedMessage: Codable, Sendable {
    static var purpose: String { get }
    static var lifetime: Duration { get }
}
extension SignedMessage {
    public func sign(with secrets: Application.Cumulus.Secrets, now: Date = .now) throws -> String
}
extension Application.Cumulus.Secrets {
    public func verify<M: SignedMessage>(_ token: String, as: M.Type, now: Date = .now) -> M?
}
```

There is no `verifier("name")`. The issue's criteria are read in the ADR's
terms:

| Issue wording | Planned against |
|---|---|
| "round-trips for `ObjectID` and `String`" | a `SignedMessage` struct with one `ObjectID` field, and one with one `String` field |
| "signed by a verifier with a different purpose name" | a second `SignedMessage` type with the same stored properties and another `purpose` |
| "a payload of the wrong type for `as:`" | a token whose MAC is valid for the purpose but whose payload does not decode as the type (two types sharing one `purpose`, different fields) |
| "asking for a verifier fails with the existing `SecretsError`" | `sign` throws `SecretsError.notConfigured(feature: "SignedMessage")`; `verify` returns `nil` (ADR decision 1, "Unconfigured secrets") |
| "injected clock" | the `now:` parameter on both calls |

### Wire format (ADR decision 1, fixed here to the byte)

```
token = base64url(body) + "." + base64url(HMAC-SHA256(body, key))
body  = UTF-8 JSON object  {"m": <payload>, "exp": <unix seconds, integer>}
key   = HKDF<SHA256>(ikm: SECRET_KEY_BASE bytes,
                     info: "cumulus signed message:" + purpose, 32 bytes)
```

- Both halves are unpadded base64url from the existing `Base64URL` enum
  (`Sources/CumulusCore/Security/SecureToken.swift`). `Base64URL.decode`
  already refuses any non-canonical spelling (#209); reuse it, do not write a
  second decoder.
- The MAC covers the exact `body` bytes that are sent. `JSONEncoder` key
  order is unspecified (a probe on macOS printed `{"exp":…,"m":{…}}`); nothing
  may depend on the order, in code or in tests.
- The alphabet is `A–Z a–z 0–9 - _` plus one `.`.

### Decisions this plan makes where the ADR is silent

1. **Expiry arithmetic.** `exp = floor(now.timeIntervalSince1970) +
   lifetime.components.seconds`, an `Int64`. Sub-second parts of `lifetime`
   are dropped (probed: `Duration.milliseconds(500).components.seconds == 0`),
   so a lifetime under one second gives a token that is expired when signed.
   The `lifetime` requirement's `///` says "whole seconds". A sum that does
   not fit `Int64` is a programmer error: `precondition`, message naming the
   type (use `Int64(exactly:)` on the `Double` sum — probed: it returns `nil`
   rather than trapping for `Double(Int64.max)`). Valid means
   `now.timeIntervalSince1970 < Double(exp)`; `now >= exp` is expired (ADR).
2. **Where the keys live.** `SecretsState.ready` gains a third associated
   value, `messages: MessageKeys`. `MessageKeys` is an internal `final class
   … : Sendable` holding `let material: SymmetricKey` (the HKDF input key
   material, the same `SymmetricKey(data: Data(base.utf8))` the cookie key is
   derived from) and `let derived = Mutex<[String: SymmetricKey]>([:])`
   (`import Synchronization`). This is the shape of `RequestScope.Box`
   (`Sources/CumulusCore/Routing/RequestScope.swift`), which already compiles
   as plain `Sendable`: **no `@unchecked Sendable`**. A class is needed
   because `Mutex` is not copyable and cannot sit in an enum payload. The key
   is derived inside `withLock` on a miss; HKDF is microseconds, so holding
   the lock is fine. The input key material must stay in memory because
   purposes are not known at boot.
3. **The cache is keyed by `M.purpose` only**, never by anything read from a
   token, so its size is bounded by the number of `SignedMessage` types in
   the app. A test pins this.
4. **The empty-purpose precondition** (ADR: "checked by a precondition") runs
   first in both `sign` and `verify`, before the configured check, so it does
   not depend on boot state.
5. **`SecretsError.notConfigured` text.** Today it reads "`<feature>` needs
   signed cookies: call try app.cumulus.secrets.configure() …" and does not
   contain `SECRET_KEY_BASE`. For `feature: "SignedMessage"` that is false
   (no cookie is involved), and the issue requires the error to name the
   variable. Reword the one description to:
   `"\(feature) needs the app's secret key: call try app.cumulus.secrets.configure() in configure, before app.cumulus.routes(_:). It reads SECRET_KEY_BASE outside development and testing."`
   This is true for both features that throw it (`StartFormToken`,
   `SignedMessage`). No case is added or renamed, so it stays "the existing
   `SecretsError`". The existing pin (`SecretsTests.notConfiguredText`) checks
   only the feature name and the `configure()` call and keeps passing.
6. **The `ObjectID` round-trip lives in `CumulusFixturesTests`.**
   `CumulusCoreTests` does not depend on CumulusData, and
   `Tests/CumulusFixturesTests/FormObjectIDTests.swift` is the precedent for
   "a CumulusCore feature exercised with an `ObjectID`". Everything else is in
   `CumulusCoreTests` as the issue asks. `Package.swift` does not change.

## Milestone

M3 (PRD §5: "subscriber signup / magic-link sessions / unsubscribe"). Prose
need: `ApplicationMailer`'s unsubscribe link and
`Subscriber::EmailPreferences`' preferences link, both
`message_verifier(...)` tokens over the subscriber id with `expires_in:
30.days`, read back by `UnsubscribesController` and
`EmailPreferencesController`. Consumers: #308 (`UnsubscribeLink`), #312
(`EmailPreferencesLink`). The mailer signs inside a job, with no request.

## ADR Coverage

Complete. ADR 0041 (accepted 2026-12-09), decision 1, covers every public
declaration this issue adds: the `SignedMessage` protocol, `sign(with:now:)`,
`Secrets.verify(_:as:now:)`, the key derivation, the wire format, the `nil`
contract and the unconfigured behaviour. This plan adds no public name beyond
those three. The reworded `SecretsError.notConfigured` description
(Understanding, decision 5) changes text, not API. No `/design-api` run is
needed. ADR 0041 is not edited.

## Files to Touch

- `Sources/CumulusCore/Security/SignedMessage.swift` — **new.** The public
  protocol, `sign(with:now:)`, `Secrets.verify(_:as:now:)`, the internal
  `MessageKeys` class (key cache), the private `Envelope<M>` Codable struct
  (`m`, `exp`), and the `///` docs (Rails analogue; signed, not encrypted;
  never rename `purpose`; whole-second lifetime).
- `Sources/CumulusCore/Security/Secrets.swift` — `SecretsState.ready` gains
  `messages: MessageKeys`; `configure(reading:)` builds it from the same
  `base`; a `static func messageKey(from:purpose:)` beside `cookieKey(from:)`
  (or the derivation inside `MessageKeys`, one place only); doc comments on
  `secrets`, `configure()` and `SecretsState` mention signed messages.
- `Sources/CumulusCore/Security/SecretsError.swift` — the `notConfigured`
  description and its case doc comment (Understanding, decision 5).
- `Sources/CumulusCore/Security/SignedCookies.swift` — line 69's pattern
  `case .ready(let key, let secure)` gains a third `_`. Nothing else.
- `Sources/CumulusCore/Security/SignedCookiesMiddleware.swift` — line 15, the
  same one-token pattern fix.
- `Tests/CumulusCoreTests/SignedMessageTests.swift` — **new.** The suite
  (Test Strategy).
- `Tests/CumulusCoreTests/FormTokenTests.swift` — line 258's
  `case .ready(let key, let secure)` gains a third `_`.
- `Tests/CumulusCoreTests/SecretsTests.swift` — `notConfiguredText` also
  expects `SECRET_KEY_BASE`, and runs for `"SignedMessage"` too.
- `Tests/CumulusFixturesTests/SignedMessageObjectIDTests.swift` — **new.**
  `tokenRoundTrips` with an `ObjectID` field, and a bad-hex id reading `nil`.
- `.claude/skills/cumulus-conventions/SKILL.md` — one bullet under "Sessions,
  cookies and flash": declare a `SignedMessage` type, `sign(with:)`,
  `secrets.verify(_:as:)`, signed not encrypted, never rename `purpose`
  (Rails: `message_verifier`). This file and `///` are the app-developer docs;
  there is no `docs/guides`.
- `docs/issues/m3/README.md` — tick `- [ ] #301 — Core: signed, expiring,
  purpose-scoped tokens` (line 141), in the same PR.

The patterns `case .ready = …` in `StartFormToken.swift`, `Request+Flash.swift`
and `SignedCookies.swift:76` bind nothing and need no edit.
`Tests/CumulusDataTests/PublicTypeNameTests.swift` scans the sources, so
`SignedMessage` is checked against Foundation and Vapor with no test edit.

## Order of Operations

0. Branch from current `origin/master` (`git fetch`; rebase if it moved past
   `5049dd7`). Confirm `grep -rn "SignedMessage" Sources` is empty.
1. **State.** Add `MessageKeys` and the third associated value on
   `SecretsState.ready`; build it in `configure(reading:)`; fix the three
   two-binding patterns (two sources, one test). `swift build --build-tests`
   is clean and the existing `SecretsTests`, `SignedCookiesTests`,
   `FormTokenTests` and `FlashTests` pass unchanged. The cookie key's bytes
   must not change: `cookieKey(from:)` is untouched.
2. **Key derivation.** `MessageKeys.key(for purpose: String) -> SymmetricKey`:
   look up under the lock, derive with `HKDF<SHA256>.deriveKey(inputKeyMaterial:
   material, info: Data(("cumulus signed message:" + purpose).utf8),
   outputByteCount: 32)` on a miss, store, return. `HKDF`, `HMAC`, `SHA256`
   and `SymmetricKey` come through `import Vapor` (it re-exports `Crypto`);
   add no import of a crypto module and no dependency.
3. **`SignedMessage` and `sign`.** Precondition `!Self.purpose.isEmpty`;
   `guard case .ready(_, _, let messages) = secrets.state else { throw
   SecretsError.notConfigured(feature: "SignedMessage") }` (this covers both
   `nil` and `.skipped`); compute `exp` (Understanding, decision 1); `body =
   try JSONEncoder().encode(Envelope(m: self, exp: exp))`; MAC with
   `HMAC<SHA256>.authenticationCode(for: body, using: key)`; join with `.`.
4. **`verify`.** In this order, each failure returning `nil`:
   precondition on the purpose; state is `.ready`; split at the last `.`;
   `Base64URL.decode` both halves; `HMAC<SHA256>.isValidAuthenticationCode(mac,
   authenticating: body, using: key)` with a comment saying this is the
   constant-time comparison and that MAC bytes are never compared with `==`
   (a wrong-length MAC returns false, it does not trap); only then
   `try? JSONDecoder().decode(Envelope<M>.self, from: Data(body))`; then the
   expiry check. No JSON is parsed before the MAC passes. Nothing is logged
   on failure.
5. **`SecretsError` text** (decision 5) and the `SecretsTests` additions.
6. **Tests**: `SignedMessageTests.swift`, then
   `SignedMessageObjectIDTests.swift`.
7. **Docs**: the `///` comments, the SKILL.md bullet, the Secrets doc lines.
8. **Mutant check** (Test Strategy, last table): apply each mutant by hand,
   run `swift test --filter SignedMessageTests`, confirm the named test
   fails, revert. Record the table in the PR body.
9. **Linux.** ADR 0041 probed none of this on Linux. Docker is reachable on
   this machine. Run the two new suites in `swift:6.2-noble` on the
   container's own filesystem (`git archive "$(git write-tree)" | docker run
   -i … tar -x`, then `swift test --filter SignedMessage`), and state the
   result in the PR body. The `Internal Error: dataCorrupted` line from the
   macro plugin is harmless (ADR 0017).
10. Tick `#301` in `docs/issues/m3/README.md`. Run `bin/check`; state the
    result in the PR body. Commit body: "Serves M3."

## Test Strategy

Swift Testing. No MongoDB anywhere. Apps are made with
`Application.make(Environment(name:arguments: ["App"]))` and
`app.cumulus.secrets.configure(reading:)` (internal, `@testable import
CumulusCore`) and always shut down with `asyncShutdown()`; write a small
file-private `withSecretsApp(_ environment:secret:configure:_:)` helper
modelled on `withCookieApp` in `SignedCookiesTests.swift`, without routes.
Reuse from that file (all internal to the test target): `productionSecret`,
`Environment.testingApp`, `Environment.production(_:)` (in
`AssetsTests.swift`), `finalCharacterVariants(of:)`. Every test passes `now:`
explicitly; none reads the wall clock. `t0 = Date(timeIntervalSince1970:
1_800_000_000)`.

File-level test types (exit tests cannot capture, and conformances must be
at file scope): `Greeting { let text: String }` (purpose `"greeting"`, 60 s),
`OtherGreeting { let text: String }` (purpose `"other_greeting"`, 60 s),
`ShapeA { let text: String }` and `ShapeB { let count: Int }` (both purpose
`"shape"`), `Unnamed` (purpose `""`), `Eternal` (lifetime
`.seconds(.max)`).

### `@Suite("SignedMessage") struct SignedMessageTests` (CumulusCoreTests)

| Test | Proves |
|---|---|
| `tokenRoundTrips` (arguments: `""`, `"x"`, `"xy"`, `"café / crème?&=+"`, a 200-character string) | `verify(sign(m)) == m` for a `String` payload; called on `app.cumulus.secrets` with no request in sight |
| `tokenIsURLSafe` (same arguments) | every character is in `A–Z a–z 0–9 - _ .`, exactly one `.`; `addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) == token`; and a raw Vapor `app.get("verify")` route reading `req.query["token"]` from `/verify?token=<token>` unescaped gets the message back |
| `expiredTokenIsRejected` | signed at `t0`, 60 s: valid at `t0 + 59` and `t0 + 59.999`; `nil` at `t0 + 60`, `t0 + 61`, `t0 + 1e9` |
| `signingMidSecondFloorsTheExpiry` | signed at `t0 + 0.75`: valid at `t0 + 59.9`, `nil` at `t0 + 60` |
| `alteredPayloadIsRejected` | decode the body half, flip one bit of a byte inside the payload text, re-encode, keep the MAC: `nil` |
| `alteredSignatureIsRejected` | flip one bit of the first, a middle and the last MAC byte, re-encode: `nil` each |
| `alteredExpiryIsRejected` | decode the body, replace the digits after `"exp":` with `exp + 1` and with `exp + 315_360_000`, re-encode, keep the MAC: `nil` both at a time the genuine token is valid and at one where only the altered expiry would be. This is also "the expiry is inside the signed bytes". Find `"exp":` by search; do not assume key order |
| `finalCharacterTamperIsRejected` (arguments: payloads of 0, 1 and 2 characters, so the body length covers every residue mod 3) | all 63 other final characters of each half read `nil` (`finalCharacterVariants`); a base64 decoder that ignored trailing bits would accept some |
| `truncatedTokenIsRejected` | every proper prefix of a genuine token reads `nil` (loop over all lengths), and so does the token with one character dropped from the front |
| `emptyAndMalformedTokensAreRejected` (arguments: `""`, `"."`, `"a"`, `"a."`, `".a"`, `"a.b.c"`, `"é.é"`, a token with `=` padding added, one with `+`/`/` spellings) | `nil`, no trap |
| `otherPurposeIsRejected` | a `Greeting` token is `nil` as `OtherGreeting` and the reverse, though the payload shape is the same; each verifies as itself (control) |
| `otherSecretIsRejected` | two production apps with different 64-byte secrets: a token from one is `nil` on the other; a third app with the first secret verifies it (stateless, and the cache is not what made it verify) |
| `payloadThatDoesNotDecodeIsRejected` | a `ShapeA` token is `nil` as `ShapeB` (same purpose, so the MAC passes); it verifies as `ShapeA` (control) |
| `validMacOverABadBodyIsRejected` (arguments: `not json`, `{"m":{"text":"x"}}`, `{"m":{"text":"x"},"exp":"soon"}`, `{"exp":9999999999}`, `[]`) | bodies MACed by the test with `messages.key(for: "greeting")` read `nil`: the decode after the MAC is total |
| `cookieSignatureIsNotAToken` | with the app's cookie key from `.ready`: (a) `SignedCookies.sign(<a genuine token's body text>, wireName:, key: cookieKey)` is `nil` as a token; (b) the same body in exact token framing but MACed with the cookie key is `nil` (this isolates the key derivation from the framing); (c) a genuine token is `nil` through `SignedCookies.verify(_, wireName:, key: cookieKey)` for `session_token` and `__Host-session_token`; (d) cookie framing (`name=value`) MACed with the message key is `nil` as a cookie; (e) `messages.key(for: p) != cookieKey` for a few purposes including `""`-adjacent ones such as `"cumulus signed cookie"` |
| `unconfiguredSecrets` | an app with no `configure`: `sign` throws `SecretsError.notConfigured(feature: "SignedMessage")`, whose description contains `SECRET_KEY_BASE` and `try app.cumulus.secrets.configure()`; `verify` of a genuine testing-key token is `nil`. The same two facts for `.production(["App", "assets", "build"])` after `configure(reading: nil)` (the `.skipped` state) |
| `developmentAndTestingShareThePublicKey` | a token signed in testing verifies in development (the public key, ADR 0029 decision 1), and not in production |
| `keysAreCachedPerPurposeOnly` | after signing two purposes and verifying 100 distinct garbage strings and tokens of a third type never signed here, `messages.derived.withLock { $0.count }` equals the number of purposes used; `key(for:)` twice returns equal keys |
| `concurrentSignAndVerify` | a task group of 200 tasks signing and verifying three purposes on one app: every result is the message signed |
| `emptyPurposeTraps` and `overflowingLifetimeTraps` | `#expect(processExitsWith: .failure, observing: [\.standardErrorContent])`, the shape in `RequestLocalTests.swift`. Assert the exit always; assert the stderr message inside `#if DEBUG` only (precondition messages are not printed in release) |

The suite's doc comment points at the constant-time call:
"`Secrets.verify` checks the MAC with
`HMAC<SHA256>.isValidAuthenticationCode` (SignedMessage.swift); see the
comment there." That, with the code comment, is the acceptance criterion; do
not write a timing test.

### `@Suite("SignedMessage ObjectID") struct SignedMessageObjectIDTests` (CumulusFixturesTests)

Imports `CumulusCore`, `CumulusData`, `Testing`, `Vapor`; public API only
(`configure()` in the testing environment reads no variable).

- `tokenRoundTrips`: `struct Link: SignedMessage { let subscriberID: ObjectID }`
  round-trips a fixed id (`507f1f77bcf86cd799439011`) and `ObjectID()`.
- `badObjectIDIsRejected`: a token signed as a same-purpose type with
  `let subscriberID: String = "not-an-id"` reads `nil` as `Link`.

### Existing tests

- `SecretsTests.notConfiguredText`: gains `SECRET_KEY_BASE` and a
  `"SignedMessage"` case. Not a regression: its two existing expectations
  hold for the new text.
- `FormTokenTests.swift:258`: pattern arity only.
- No golden changes. No generator changes, so the
  `CUMULUS_GENERATOR_BUILD=1` run is not required.

### Mutants the suite must kill (step 8)

| Mutant | Killed by |
|---|---|
| message key info drops the purpose | `otherPurposeIsRejected` |
| message key = cookie key | `cookieSignatureIsNotAToken` (b), (e) |
| MAC over the payload only, not the envelope | `alteredExpiryIsRejected` |
| expiry check removed, or `>` for `>=` | `expiredTokenIsRejected` (`t0 + 60`) |
| lenient base64 (`Data(base64Encoded:)` directly) | `finalCharacterTamperIsRejected` |
| `try!` for `try?` on the decode | `payloadThatDoesNotDecodeIsRejected`, `validMacOverABadBodyIsRejected` (crash) |
| cache keyed by token text or never populated | `keysAreCachedPerPurposeOnly` |
| `verify` throws or traps when unconfigured | `unconfiguredSecrets` |

## Non-Goals

- **No `verifier("name")` API, no `req.secrets` shortcut, no public access to
  keys or to `MessageKeys`.** ADR 0041 rejects the first two.
- **No failure reason from `verify`**: no thrown error, no enum, no log line
  saying which check failed (ADR: rejected).
- **No encryption, key rotation, revocation list, nonce or single-use
  tokens.** The magic link is #307 and is a stored digest, not a
  `SignedMessage`.
- **No app types.** `UnsubscribeLink` and `EmailPreferencesLink` belong to
  prose-swift (#308, #312). Do not add them to CumulusCore or CumulusFixtures.
- **Do not refactor `SignedCookies`** onto a shared signer, and do not change
  the cookie wire format or `cookieKey(from:)`: every cookie in flight must
  keep verifying.
- **Do not add `CumulusData` to `CumulusCoreTests`**, and do not import BSON
  into CumulusCore.
- **Do not validate `lifetime`** beyond the overflow precondition (no minimum,
  no maximum, no default).
- **Do not edit ADR 0041**, and do not write a new ADR.
- **Do not fix `.skipped` wording.** Under `App assets build` the
  `notConfigured` text says "call configure()" although it was called;
  `StartFormToken` has the same wart, and nothing signs during an assets
  build.
- **No generator, template or `cumulus new` README change** (#302 owns the
  README).
- #302's public form token work.

## Risks

- **`SecretsState.ready` arity.** Three two-binding patterns break at compile
  time (listed under Files to Touch). `grep -rn "\.ready(let" Sources Tests`
  after step 1 to catch any added since `5049dd7`.
- **JSON key order** differs between runs and platforms. A test that slices
  the body by position, or compares a whole token to a literal, will flake or
  fail on Linux.
- **`JSONEncoder` and the payload.** A payload type with no stored
  properties decodes from any `m` object (probed), so such a type verifies
  any same-purpose token. That is the purpose doing its job; no guard is
  planned.
- **Exit tests** print the precondition message in debug builds only; an
  unconditional stderr assertion fails under `-c release`.
- **Swift 6.2 on Linux** is unprobed for this code (ADR 0041 Evidence). The
  pieces are already used there (`Mutex` in `RequestScope`, HKDF/HMAC in
  cookies), so step 9 is expected to pass; it must still be run.
- **The key material stays in process memory** for the life of the app. It
  already does in effect (the cookie key is derived from it); say so in the
  `MessageKeys` doc comment and never log or describe it.
- **`PublicTypeNameTests`** runs `swiftc` against `.build`; if `SignedMessage`
  clashed with a Foundation or Vapor name it would fail there. ADR 0041 found
  no declaration in the checked-out dependencies.
- **The reworded `notConfigured` text** is read by app developers hitting a
  500 from `StartFormToken`. Check both sentences are true for that feature
  too before committing the wording.

## Complexity Assessment

medium — about 80 lines of framework code on primitives the cookie signer
already uses, with a settled ADR and no database; the weight is the
security test matrix (about twenty cases plus a mutant pass and a Linux run),
which is why the issue's `complexity:high` label is one step too high rather
than wrong in kind.

## Amendment — review follow-ups (PR #321)

The review raised three non-blocking findings. They are fixed on the same branch:

1. **A sub-second lifetime signed tokens that could never verify.** `sign` now has a precondition `lifetime >= .seconds(1)` (`SignedMessageMessages.shortLifetime`). It runs after the empty-purpose precondition and before the secrets check. Exit tests: `zeroLifetimeTraps`, `subSecondLifetimeTraps`. Negative lifetimes fail the same check.
2. **Incomplete `sign`/`verify` docs.** `sign`'s `- Throws:` now names the `EncodingError` too. Both doc comments list their traps (programming errors only; no token input can make `verify` trap).
3. **Flaky `QueueWorkerTests` idle-claim test.** Out of scope here. Filed as #322, with a box in `docs/issues/m3/README.md`.
