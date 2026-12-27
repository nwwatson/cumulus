# 0073 — Encrypted fields: an `EncryptedString` field type, AES-256-GCM bound to its document, keyed by `ENCRYPTION_KEY`

**Status:** accepted · 2026-12-15 · extends 0029
decision 1 and 0041 decision 1 (`Secrets`), 0013 (`@Model` field types)
· amended by 0111 (decision 6: a query, sort or update on an encrypted field
throws when it runs; an index or a validation rule still traps)
· amended by 0112 (decision 6: a write with a validation rule on an encrypted field throws)

Issue #432. Implemented by #442 (draft 15). Consumed by #469 (draft 42,
each outgoing webhook's signing secret, first) and #473 (draft 46, the
generated ActivityPub private key).

## Pulling need (M5)

Prose stores two secrets that the app itself generates, one per record,
and so cannot take from the environment (owner decision 5, 2026-12-15,
moved every operator-typed key — Stripe, AI, SendGrid — to environment
variables; those are not encrypted fields and are out of scope here).

## What Prose actually does

prose-rails at `c176ff7`:

- **Webhook signing secret.** `encrypts :signing_secret, deterministic:
  false` (`app/models/webhook.rb:13`). Generated on create,
  `SecureRandom.hex(32)` (`:15`, `:55-56`), and replaced by
  `regenerate_secret!` (`:49-51`). Read in exactly one place: the delivery
  job passes it to the HMAC signer
  (`app/jobs/deliver_webhook_job.rb:18`). The admin controller shows it
  once through `flash[:raw_secret]`
  (`app/controllers/admin/webhooks_controller.rb:22,52`;
  `app/views/admin/webhooks/edit.html.erb:9-14`).
- **ActivityPub private key.** `encrypts :activitypub_private_key,
  deterministic: false`
  (`app/models/site_setting/activity_pub_configuration.rb:7`). An RSA-2048
  PEM generated the first time federation is switched on (`:14`,
  `:27-32`) and "never rotated automatically: remote servers cache the
  public key by its key id" (`:12-13`). Read in one place: the HTTP client
  signs outgoing requests with it
  (`app/services/activity_pub/http_client.rb:86`, through
  `activitypub_signing_key`, `activity_pub_configuration.rb:21-23`).
- **Keys.** Three environment variables
  (`config/environments/production.rb:86-88`), separate from
  `secret_key_base`. No `previous:` keys: Prose has no rotation. Nothing
  queries an encrypted attribute, and nothing uses the deterministic key.

Prose never ran in production (owner, 2026-12-15): no Rails ciphertext is
ever read, so there is no format compatibility to keep.

## What Cumulus has

- `Secrets` derives keys from `SECRET_KEY_BASE` with HKDF
  (`Sources/CumulusCore/Security/Secrets.swift:98-104`; per purpose,
  `MessageKeys`, `Security/SignedMessage.swift:120-144`), with a fixed
  public key in development and testing (`Secrets.swift:109-113`).
  Cookies and `SignedMessage` are signed, not encrypted (ADR 0029, 0041).
- swift-crypto 4.5.2 is resolved through Vapor, and Vapor re-exports
  `Crypto` (`vapor/Sources/Vapor/Exports.swift:4`). Verified in the
  checkout: `AES.GCM.seal(_:using:nonce:authenticating:)` and
  `AES.GCM.open(_:using:authenticating:)`
  (`swift-crypto/Sources/Crypto/AEADs/AES/GCM/AES-GCM.swift:55-58,85-88`,
  both `throws(CryptoKitMetaError)`), `SealedBox.combined` (nonce ‖
  ciphertext ‖ tag, `:151-157`), `SealedBox(combined:)` (`:177-191`,
  refuses fewer than 28 bytes), `AES.GCM.Nonce()` (random 12 bytes,
  `Sources/Crypto/AEADs/Nonces.swift:48`).
- `@Model` generates `init(from:)` and `encode(to:)` that decode and
  encode each stored property through its own `Codable` conformance
  (`Sources/CumulusDataMacros/StoredProperties.swift:230-273`). **Any
  `Codable` struct is already a legal field type; the macro needs no
  change.**
- Every query, sort, update and `unique` rule resolves its KeyPath through
  one function, `Condition.path(_:)` (`Sources/CumulusData/Condition.swift:37-44`;
  callers `Query.swift:131`, `FieldUpdate.swift:53-113`,
  `ValidationRule.swift:234-249`).
- Templates interpolate only `String`, `SafeHTML` and
  `some CustomStringConvertible` (`Sources/CumulusView/HTMLBuffer.swift:100-200`).
- `SendGridDelivery` already redacts its key from `description`,
  `debugDescription` and `dump` (`Sources/CumulusMail/SendGridDelivery.swift:100-110`).

## The app developer's code

Configuration, once (prose-swift `app/config/configure.swift`):

```swift
try app.cumulus.secrets.configure()             // SECRET_KEY_BASE: cookies, SignedMessage
try app.cumulus.secrets.configureEncryption()   // ENCRYPTION_KEY: EncryptedString fields
```

The webhook (#469), prose-swift `app/models/Webhook.swift`:

```swift
import CumulusCore
import CumulusData

/// Rails analogue: `app/models/webhook.rb`.
@Model("webhooks")
struct Webhook {
    var id: ObjectID
    var url: String
    var events: [String]
    /// Rails: `encrypts :signing_secret, deterministic: false`.
    var signingSecret: EncryptedString
    var active: Bool = true
    var consecutiveFailures: Int = 0
    var createdAt: Date
    var updatedAt: Date

    /// Rails: `SecureRandom.hex(32)` (webhook.rb:56).
    static func generateSecret() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }
            .joined()
    }
}
```

Generating it, in `Admin.WebhooksController.create` (the id is minted
first, because the ciphertext is bound to it — decision 3):

```swift
let form = try req.content.decode(WebhookForm.self)
let id = ObjectID()
let secret = Webhook.generateSecret()
var webhook = Webhook(
    id: id, url: form.url, events: form.events,
    signingSecret: try EncryptedString(
        secret, for: \Webhook.signingSecret, of: id, with: req.application.cumulus.secrets),
    createdAt: .now, updatedAt: .now)
try await webhook.create(on: req.db)
// `secret` is in hand here: #469 shows it once from this action. It is not
// put in the flash (a signed cookie, readable by the browser, ADR 0029).
```

Regenerating it (`regenerate_secret!`, webhook.rb:49-51):

```swift
let secret = Webhook.generateSecret()
webhook.signingSecret = try EncryptedString(
    secret, for: \Webhook.signingSecret, of: webhook.id, with: req.application.cumulus.secrets)
try await webhook.save(on: req.db)
```

Reading it, only where it is used — the delivery job
(`deliver_webhook_job.rb:18`):

```swift
struct DeliverWebhookJob: Job {
    var webhookID: ObjectID
    var event: String
    var data: [String: String]

    func perform(_ job: JobContext) async throws {
        guard let webhook = try await Webhook.where(\.id == webhookID).first(on: job.db),
            webhook.active
        else { return }
        let secret = try webhook.decrypt(\.signingSecret, with: job.application.cumulus.secrets)
        let envelope = try WebhookEnvelope(event: event, timestamp: .now, data: data).json()
        try await WebhookSender.post(to: webhook.url, body: envelope, secret: secret, event: event)
    }
}
```

The ActivityPub key (#473), prose-swift `app/models/SiteSetting+ActivityPub.swift`:

```swift
import _CryptoExtras        // prose-swift's manifest names swift-crypto (#473)
import CumulusCore
import CumulusData

// in SiteSetting: `var activityPubPrivateKey: EncryptedString?`
//                 `var activityPubPublicKeyPEM: String?`

extension SiteSetting {
    /// Rails: `before_save :generate_activitypub_keypair, if: -> { activitypub_enabled? &&
    /// activitypub_private_key.blank? }` (activity_pub_configuration.rb:14,27-32).
    mutating func generateActivityPubKeyPairIfNeeded(with secrets: Application.Cumulus.Secrets) throws {
        guard activityPubEnabled, activityPubPrivateKey == nil else { return }
        let key = try _RSA.Signing.PrivateKey(keySize: .bits2048)
        activityPubPrivateKey = try EncryptedString(
            key.pemRepresentation, for: \SiteSetting.activityPubPrivateKey, of: id, with: secrets)
        activityPubPublicKeyPEM = key.publicKey.pemRepresentation
    }

    /// Rails: `activitypub_signing_key` (:21-23). `nil` before federation was enabled.
    func activityPubSigningKey(with secrets: Application.Cumulus.Secrets) throws -> _RSA.Signing.PrivateKey? {
        guard let pem = try decrypt(\.activityPubPrivateKey, with: secrets) else { return nil }
        return try _RSA.Signing.PrivateKey(pemRepresentation: pem)
    }
}
```

Signing an outgoing request (`http_client.rb:86`), in the #473 client:

```swift
if let key = try settings.activityPubSigningKey(with: application.cumulus.secrets) {
    for (name, value) in try HTTPSignature.sign(method: method, url: url, key: key,
                                                keyID: urls.keyID, body: body) {
        request.headers.replaceOrAdd(name: name, value: value)
    }
}
```

(`_RSA.Signing.PrivateKey(keySize:)`, `pemRepresentation`, `publicKey` and
`init(pemRepresentation:)` are verified in
`swift-crypto/Sources/CryptoExtras/RSA/RSA.swift:271,294,311,171`.)

The whole new public surface (#442):

```swift
// CumulusData
/// A string stored encrypted. Opaque: the only way to the plaintext is
/// `Model.decrypt(_:with:)`, with the app's secrets, on the model that holds it.
/// Rails analogue: `encrypts :attr, deterministic: false`.
public struct EncryptedString: Codable, Sendable, Equatable,
    CustomDebugStringConvertible, CustomReflectable
{
    public init<M: Model>(_ plaintext: String, for field: KeyPath<M, EncryptedString>,
                          of id: ObjectID, with secrets: Application.Cumulus.Secrets) throws
    public init<M: Model>(_ plaintext: String, for field: KeyPath<M, EncryptedString?>,
                          of id: ObjectID, with secrets: Application.Cumulus.Secrets) throws
    public var debugDescription: String { get }   // "EncryptedString([redacted])"
    public var customMirror: Mirror { get }       // no children
}

extension Model {
    public func decrypt(_ field: KeyPath<Self, EncryptedString>,
                        with secrets: Application.Cumulus.Secrets) throws -> String
    public func decrypt(_ field: KeyPath<Self, EncryptedString?>,
                        with secrets: Application.Cumulus.Secrets) throws -> String?
}

/// The stored value of `field` on document `id` did not decrypt. Names the
/// model, field and id; never a value. An `AbortError` (500).
public struct DecryptionFailed: AbortError, Sendable, CustomStringConvertible {
    public enum Reason: Sendable { case malformed, notAuthentic }
    public let model: String
    public let field: String
    public let id: ObjectID
    public let reason: Reason
}

// CumulusCore
extension Application.Cumulus.Secrets {
    /// Reads ENCRYPTION_KEY. Rails analogue: `config.active_record.encryption.primary_key`.
    public func configureEncryption() throws
}
// SecretsError gains `case sameAsSecretKeyBase(variable: String)`.
```

## Decisions

### 1. Spelling (question 1): a field type, `EncryptedString`, opaque until decrypted

- **A value type, not a key-path list.** A `static let encryptedFields`
  that the ODM encrypts on write and decrypts on read needs the BSON
  encoder and decoder to carry a key; `Codable` has no such channel, so
  every encode and decode path (`Model+Write.swift:190`,
  `Query+Terminals.swift:10,18`, `replacementKeeping`, batches, `firstOrInsert`)
  would grow one. Worse, the field's Swift type would stay `String`, so
  the plaintext would be in every loaded model, renderable into any page
  and printable by any log line. The value type keeps the plaintext out of
  the model entirely: a loaded `Webhook` holds only ciphertext.
- **`@Model` needs no change.** It decodes and encodes each property
  through its own `Codable` conformance (`StoredProperties.swift:230-273`).
  `EncryptedString` is `Codable` as a single string (decision 3). Not an
  `@Embedded` value, so no paths compose through it.
- **Non-generic, `String` only.** Both consumers are text (64 hex
  characters; a PEM). A generic `Encrypted<T: Codable>` would JSON-encode
  the plaintext first — one more place a secret passes through — for no
  Prose field. A later `EncryptedData` is additive.
- **Explicit at both ends.** Encrypting names the field and the document
  (`for: \Webhook.signingSecret, of: id`) because both are bound into the
  ciphertext (decision 3). Decrypting is a method on the model,
  `webhook.decrypt(\.signingSecret, with:)`, so the model supplies its own
  collection, field path and id: the caller cannot get them wrong. Every
  plaintext read is a visible `decrypt` call at the point of use.
- **`Equatable`** compares ciphertext (so prose-swift's `SiteSetting:
  Equatable` still synthesizes). Two encryptions of one secret are unequal
  (decision 3); that is correct, not a bug.

*Rails analogue:* `encrypts :signing_secret, deterministic: false`.
*Divergence:* Rails decrypts transparently on attribute read; here the
plaintext is not a property at all, and reading it without the secrets
does not compile.

### 2. Key source (question 2): a separate `ENCRYPTION_KEY`, HKDF-derived (owner confirmed, 2026-12-15)

- `try app.cumulus.secrets.configureEncryption()` reads `ENCRYPTION_KEY`
  and derives the AES-256 key with `HKDF<SHA256>(ENCRYPTION_KEY, info:
  "cumulus encrypted field", 32 bytes)`, the call `Secrets.swift:101`
  already makes. One key for every encrypted field: separation between
  fields comes from the associated data (decision 3), not from per-field
  keys.
- Same rules as `SECRET_KEY_BASE` (`Secrets.swift:58-91`): development and
  testing use a fixed, public key
  (`"cumulus-development-and-testing-only-encryption-key-is-public-never-use-it-in-production"`)
  and never read the variable; every other environment throws
  `SecretsError.missing` / `.tooShort` (under 32 bytes) at boot; `App
  assets build` reads nothing. New: it throws
  `SecretsError.sameAsSecretKeyBase` when the value equals
  `SECRET_KEY_BASE`, which would defeat the point of a second variable.
  Calling it twice is harmless.
- Without the call, `EncryptedString.init` and `decrypt` throw
  `SecretsError.notConfigured(feature: "EncryptedString")`. Generated apps
  (`cumulus new`) do not call it; prose-swift does.

**Why separate, and the consequence either way.** ADR 0029 and 0041 make
changing `SECRET_KEY_BASE` the only way to sign everyone out, and ADR 0041
§6 names it as the revocation lever for a stolen subscriber cookie —
which M5's memberships make worth money. With an HKDF key from
`SECRET_KEY_BASE`, pulling that lever would also make every webhook
secret and the ActivityPub private key unreadable: every webhook receiver
must be reconfigured, and the site's fediverse key, which remote servers
cache by key id (`activity_pub_configuration.rb:12-13`), must be replaced.
With `ENCRYPTION_KEY`, signing everyone out costs nothing else, and
losing or changing `ENCRYPTION_KEY` costs exactly those two things (decision
7). Rails separates the two for the same reason (`production.rb:86-88`).
The price is one more required production variable; #477's secrets table
already has a row reserved for it.

*Rejected (the owner may choose it instead):* **HKDF from `SECRET_KEY_BASE`
with its own info label.** No new variable and no new call; the only
change to this ADR would be decision 2. Its cost is the coupling above.

### 3. Format (question 3): AES-256-GCM, random nonce, bound to collection, field and id, stored as a string

- **Cipher.** `AES.GCM.seal(utf8, using: key, nonce: AES.GCM.Nonce(),
  authenticating: aad)`: a fresh random 96-bit nonce per encryption, so
  the same plaintext encrypts differently every time (Rails'
  `deterministic: false`). Random-nonce GCM is safe to about 2³² messages
  per key; this app encrypts tens.
- **Associated data.** `"cumulus encrypted field\0" + collection + "\0" +
  fieldPath + "\0" + id.hexString`, where `collection` is `M.collection`
  and `fieldPath` is `M.fieldPath(field)` (the BSON key, so a Swift
  rename with an unchanged key still decrypts). Mongo forbids NUL in
  collection names and field names, so the encoding is unambiguous. A
  ciphertext copied into another field, another document or another
  collection fails authentication. The init takes `of id:` because the
  document's id is part of the binding; prose-swift mints ids with
  `ObjectID()` before `create`, as `SiteSetting.unsavedDefault` already
  does.
- **Stored as a BSON string:** `"v1:" + base64(nonce ‖ ciphertext ‖ tag)`
  (`SealedBox.combined`). A string, not BSON binary, so the conformance is
  plain `Codable` that every encoder handles the same way (BSON binary
  needs `Binary`, a driver type that `DriverBoundaryTests` keeps out of the
  public surface, and the BSON library's own `Binary` coding notes a TODO
  on subtypes), and a `mongosh` dump shows at a glance that it is
  ciphertext. `v1:` names the format so a later one can be told apart; it
  is not a rotation mechanism. A 64-character secret stores as ~120
  characters; a 2048-bit PEM as ~2.3 KB.
- **Decoding is lazy.** `init(from:)` accepts any string and checks
  nothing more; the prefix, base64 and length are checked by `decrypt`.
  A field holding a non-string fails to decode, as any type mismatch does.

### 4. Failure (question 4): a typed error at `decrypt`; the document still loads

- `decrypt` throws `DecryptionFailed(model:field:id:reason:)`:
  - `.malformed` — not `v1:`, not base64, shorter than 28 bytes, or the
    plaintext is not UTF-8. This covers a plain string written into the
    field by hand: it is **never accepted as plaintext**.
  - `.notAuthentic` — GCM refused it: wrong key, tampered nonce,
    ciphertext or tag, or a value moved from another field or document.
    GCM cannot tell these apart, and neither does the error.
- Its description names the model, the field and the id
  (`"Webhook.signingSecret of 6761… did not decrypt (not authentic): the
  encryption key changed, or the stored value was altered or copied from
  another document"`). Never a value, plaintext or ciphertext.
- **The document loads.** Decoding never decrypts, so after a key change
  the webhook list, the edit page and the settings page still render, and
  the admin can regenerate the secret (decision 7). Only the code that
  needs the plaintext fails: the delivery job throws, and the queue
  records the failure (ADR 0040); the ActivityPub client throws, and the
  delivery fails.
- It is an `AbortError` with status 500: a decryption failure in a
  request is a server fault, and its reason is not shown to the client.

### 5. Leaks (question 5)

- **The plaintext is never stored in the value.** `EncryptedString` holds
  only the `v1:` string; `decrypt` returns a fresh `String`. So no
  `description`, `Mirror` or encoder can reach the plaintext through it.
- **The ciphertext is redacted too.** `EncryptedString` is
  `CustomDebugStringConvertible` and `CustomReflectable` with no children:
  `print`, `"\(value)"`, `String(describing:)`, `String(reflecting:)`,
  `dump` and `debugPrint` all show `EncryptedString([redacted])` (probed
  with swiftc 6.2). So a logged model shows no secret material at all.
- **Not renderable.** It is deliberately **not** `CustomStringConvertible`,
  so `{ webhook.signingSecret }` in a template has no `text`/`escaped`
  overload and fails to compile (`HTMLBuffer.swift:100-200`). The same
  holds for a form `value=`.
- **JSON.** `JSONEncoder` writes the `v1:` ciphertext string, never
  plaintext, so a JSON answer (ADR 0070) that encodes a whole model leaks
  nothing readable. The app should still not send it.
- **Validation.** No rule reads the value: `presence` on the optional
  checks only `nil`; `unique` is refused (decision 6). Validation messages
  never contain values (ADR 0030).
- **The decrypted `String` is the app's.** The rule, in the `///` docs and
  the cumulus-conventions skill: decrypt at the point of use (a signer, a
  job), never in a controller that renders. #469's "show the secret once"
  uses the plaintext it just generated; it never decrypts for display and
  never puts the secret in the flash (ADR 0029: signed, not encrypted).
- `EncryptedString` should never be a property of a form struct: decoding
  one from a request would let a client submit an old ciphertext of the
  same field back (a rollback, not a forgery). The docs say so.

### 6. Queries (question 6): refused at run time, with a message

- Prose queries no encrypted field, and a random-nonce ciphertext matches
  nothing anyway. `Condition.path(_:)` traps when the KeyPath's value type
  is `EncryptedString` or `EncryptedString?` (`type(of: keyPath).valueType`,
  probed). Because every query, sort, `FieldUpdate` and `unique` rule
  resolves its path there, one check refuses them all: `\.signingSecret ==
  x`, `== nil`, `.in`, `.sort`, `.set`, `.unique`. The message names the
  model and field and says encrypted fields are written only by
  `create`/`save`. Like an unresolvable path, it is a programmer error
  (ADR 0013 §2, ADR 0021).
- **Why not a compile error, as #442 asks.** Every condition operator is
  generic over `V: Encodable`, and `EncryptedString` must be `Encodable`
  to be a field. An `@available(*, unavailable)` overload on
  `KeyPath<M, EncryptedString>` does not stop it: the type checker ranks an
  unavailable overload below an available generic one and picks the
  generic (probed with swiftc 6.2: the fixture compiles cleanly). A
  `deprecated` overload is chosen and warns, but prose-swift keeps warnings
  as warnings on purpose (its `Package.swift:21-25`), and it would take
  about ten overloads (`==`, `!=`, optional variants, `in`, `notIn`, `set`,
  `unique`, `sort`) to warn about a query nobody writes. More magic than
  it's worth; the one-line trap covers every path.

### 7. Rotation (question 7): none

- Prose configures no previous keys. M5 builds no rotation, no
  `previous:` keys and no re-encryption command.
- **When `ENCRYPTION_KEY` is lost or changed,** the operator regenerates
  what it protected — nothing is re-entered, because both secrets were
  generated:
  - **webhooks:** "Regenerate secret" on each webhook (#469 ports
    `regenerate_secret`), then paste the new secret into each receiver;
  - **ActivityPub:** clear the stored key
    (`db.site_settings.updateOne({}, {$unset: {activityPubPrivateKey: "",
    activityPubPublicKeyPEM: ""}})`) and save the settings, which
    generates a new pair (`generateActivityPubKeyPairIfNeeded`). Remote
    servers that cached the old public key reject signatures until they
    refetch the actor; whether and when each server refetches is outside
    the app's control.
- The README's deploy notes (#477) say this next to `ENCRYPTION_KEY`, and
  that the variable must be backed up with the database.

### 8. Testing (question 8)

Development and testing use the fixed key, so the tests need no variable.
Each threat has a test (draft 15, #442):

| Threat | Test |
|---|---|
| A database dump shows plaintext | `storedValueIsCiphertext` (Mongo): create a `Webhook`, read the raw document with MongoKitten, find a `v1:` string, and find the plaintext's bytes nowhere in the raw BSON |
| A ciphertext moved to another field fails | `ciphertextBoundToField`: copy a value into another `EncryptedString` field of the same model → `.notAuthentic` |
| … to another document | `ciphertextBoundToDocument`: same field, another id → `.notAuthentic` |
| … to another collection | `ciphertextBoundToCollection`: `webhooks.signingSecret` into `site_settings.activityPubPrivateKey` → `.notAuthentic` |
| A tampered ciphertext is accepted | `tamperedCiphertextFails`: flip one byte in each of nonce, ciphertext and tag → `.notAuthentic`, never garbage, never a trap |
| The key changed | `otherKeyFails` (Mongo): encrypt, reconfigure with another key, load → the document loads; `decrypt` throws `.notAuthentic` |
| A plain string is taken for plaintext | `plaintextInDocumentRejected` (Mongo): write `"abc"` into the field by hand → the document loads; `decrypt` throws `.malformed` |
| A log line or error contains the secret | `encryptedValueIsRedacted`: `print`, interpolation, `String(describing:)`, `String(reflecting:)`, `dump` of the value and of a model holding it contain neither plaintext nor ciphertext; `decryptionFailedNamesNoValue`: the error's description contains neither |
| A JSON answer contains the secret | `encryptedValueNotInJSON`: `JSONEncoder` of a model contains no plaintext |
| A page renders the secret | compile-fail fixture `view-encrypted-string.swift`: `{ webhook.signingSecret }` in a template does not compile |
| A query on an encrypted field | `queryOnEncryptedFieldTraps` in `ConditionTrapTests`: `==`, `== nil`, `.set`, `.sort` |
| Deterministic encryption | `sameValueEncryptsDifferently` |

Also: `roundTrip` and `optionalRoundTrip` (Mongo; a missing optional
reads `nil`); `encryptedFieldInJob` (encrypt and decrypt with
`JobContext.application`, no `Request`); `configureEncryption` boot
tests — missing and short variable throw outside development/testing,
`sameAsSecretKeyBase` throws, development/testing use the fixed key, the
assets command reads nothing; `notConfiguredThrows`.
`DriverBoundaryTests` stays green.

## Rails analogue and the divergence

`encrypts :attr, deterministic: false` with
`config.active_record.encryption.{primary_key, key_derivation_salt}`.
Deliberately different:

- **The encryption is in the type.** No transparent attribute: the
  plaintext is reached only by `decrypt`, which needs the secrets, so a
  view, a log line or a form cannot reach it by accident. Swift has no
  attribute interception to hide it behind, and would not want one.
- **Bound to its document.** Rails' associated data does not include the
  record id by default; here a ciphertext is valid only in the document
  and field it was made for.
- **No deterministic mode, no `previous:` keys, no queries, no Rails
  format.** Prose uses none of them, and there is no Rails data.
- **One key variable,** not three: there is no deterministic key and no
  separate salt (HKDF's info label separates this key from every other).

## Alternatives rejected

- **`static let encryptedFields: [PartialKeyPath<Self>]`, encrypted on
  write and decrypted on read** (the `readonlyFields` shape). The encoder
  and decoder would need to carry a key through `Codable`, and the
  plaintext would sit in every loaded model as a `String` anyone can
  render or log. More magic than it's worth.
- **App code calling `secrets.encrypt(_:)` / `secrets.decrypt(_:)` on a
  plain `String` field.** Smallest framework surface, but the stored field
  is a `String`: renderable, queryable, and one forgotten `decrypt`
  away from storing plaintext. The binding to document and field would be
  re-done by hand at each call site. The typed field costs one struct.
- **Generic `Encrypted<T: Codable>`.** Speculative: no Prose field is not
  a string, and it adds a JSON round trip of the plaintext.
- **Decrypting during decode, failing the whole document.** After a key
  change the admin could not even load the page that regenerates the
  secret.
- **Compile-time query refusal with unavailable or deprecated overloads.**
  Probed: unavailable does not fire, deprecated only warns; decision 6.
- **BSON binary storage.** Needs the driver's `Binary` in the coding path
  for no gain over a 33% larger string.

## Consequences

- **CumulusCore:**
  - `Security/Secrets.swift`: `configureEncryption()`, its state in
    `app.storage` beside `SecretsState`, the fixed development key, and
    the `package` cipher (seal and open with associated data).
  - `Security/SecretsError.swift`: `sameAsSecretKeyBase(variable:)`;
    `notConfigured` text names `configureEncryption()` for this feature.
- **CumulusData:**
  - new `EncryptedString.swift` (the type, its `Codable`, redaction,
    `Model.decrypt`) and `DecryptionFailed.swift`;
  - `Condition.swift`: the trap in `path(_:)`.
  - No change to `@Model`, `CumulusDataMacros`, `Model+Write` or the
    query terminals.
- **Tests:** decision 8's table and list, in `CumulusDataTests` (Mongo
  ones skip cleanly without mongod) and `CumulusCoreTests` (boot); one
  compile-fail fixture.
- **Docs:** `///` on every public declaration, naming the Rails analogue;
  a cumulus-conventions "Encrypted fields" section, including when **not**
  to use one (a secret that can live in the environment should).
- **No new dependency.** `Crypto` comes from Vapor's re-export; the
  dependency graph is unchanged. No migration.

### What the build and port issues need

- **#442:** replace "A query condition on an encrypted field does not
  compile" with "traps with a message naming the model and field" (decision
  6); the type is `EncryptedString`, not `Encrypted<String>`; the key is
  `ENCRYPTION_KEY` through `configureEncryption()` (or `SECRET_KEY_BASE`
  if the owner picks decision 2's alternative); "a stored plain string is
  a typed error" holds at `decrypt`, not at load (decision 4).
- **#469:** `signingSecret: EncryptedString`; the id is minted before the
  secret is encrypted; regenerate assigns a new `EncryptedString` and
  saves; the job decrypts with `job.application.cumulus.secrets`.
- **#473:** `activityPubPrivateKey: EncryptedString?`; the key-loss
  procedure (decision 7) goes in its docs.
- **#477:** `ENCRYPTION_KEY` is a required secret in the README table and
  `deploy.yml`, with decision 7's loss note; a boot test refuses to start
  without it.

## Out of scope

- Rails ciphertext interop and any decrypting export: there is no data.
- Deterministic encryption and querying encrypted values.
- Key rotation, `previous:` keys and bulk re-encryption.
- Operator-entered keys (Stripe, AI, SendGrid): environment variables
  (owner decision 5). Prose's masked admin form (`masked_secrets.rb`) is
  not ported.
- Encrypted embedded documents, binary payloads, a key management service.
- Encrypting cookies or the flash (#469 must not copy Prose's
  `flash[:raw_secret]`).

## Amendment (2026-12-16)

Decision 3 says "A field holding a non-string fails to decode, as any type
mismatch does." The build found that this holds only in part. MongoKitten's
default decoder uses `.adaptive` decoding, which reads an Int, a Double or a
Bool into a `String` as its text. An `EncryptedString` field holding one of
these therefore loads, as it would into a `String` field, and `decrypt` then
fails with `DecryptionFailed` reason `.malformed`. A field holding a
subdocument still fails to load.

The security property is unchanged: a value that is not a string is never
accepted as plaintext. Either the document fails to load, or `decrypt`
refuses the value. The test `nonStringFieldFailsToDecode`
(`EncryptedStringIntegrationTests`) pins both cases.
