---
title: "ODM: encrypted fields for stored secrets (per the ADR from draft 05)"
labels: [complexity:high, area:odm, kind:feature]
depends_on: [05-design-encrypted-fields]
---
## Milestone & why now
M5. This implements the ADR from draft 05. **If owner decision 5 moves
the secrets to environment variables, this draft is deleted with 05.**

Prose encrypts nine attributes with Active Record encryption, all
`deterministic: false`:
- the Stripe secret key, publishable key and webhook secret
  (`site_setting/payment_configuration.rb:7-9`);
- the SendGrid API key (`site_setting/email_configuration.rb:10`);
- the Claude, Gemini and OpenAI API keys
  (`site_setting/ai_configuration.rb:20-22`);
- the ActivityPub private key
  (`site_setting/activity_pub_configuration.rb:7`);
- each outgoing webhook's signing secret (`webhook.rb:13`).

The keys come from three environment variables (`production.rb:86-88`,
`deploy.yml:43-45`). Nothing uses the deterministic key. The admin form
never echoes a stored secret: it shows `••••••••`, keeps the stored value
when the mask comes back unchanged, and clears it when the field is blank
(`site_setting/masked_secrets.rb:4-21`).

Prose never ran in production (owner fact, 2026-12-15), so no Rails
ciphertext is ever read. This is a fresh design with no compatibility
burden.

What Cumulus has:
- `Secrets` derives purpose keys from `SECRET_KEY_BASE` with HKDF
  (`Security/Secrets.swift:98-103`, `MessageKeys` in
  `Security/SignedMessage.swift:120`).
- swift-crypto has AES-GCM (`Crypto/AEADs/AES/GCM`).
- `@Model` generates `init(from:)` and `encode(to:)` (`Macros.swift:30-35`).
  Documents are encoded in `Model+Write.swift:190` and decoded in
  `Query+Terminals.swift:10,18`.
- CumulusData already depends on CumulusCore (`Package.swift:54`).

No dependency is added.

First port consumer: draft 20 (the site settings admin, with the Stripe,
AI and SendGrid keys). Drafts 42 (webhook signing secret) and 46 (the
ActivityPub private key) follow.

## App-developer API
As the ADR from draft 05 settles it. The shape below is illustrative:
```swift
@Model("site_settings")
struct SiteSetting {
    var id: ObjectID
    var stripeSecretKey: Encrypted<String>?
}

// write: from a controller, a job or a command
settings.stripeSecretKey = try Encrypted(draft.stripeSecretKey, with: req.application.cumulus.secrets)

// read, only where the secret is used
let key = try settings.stripeSecretKey?.decrypt(with: context.application.cumulus.secrets)
```

## Rails analogue / deliberate divergence
`encrypts :stripe_secret_key` (Active Record encryption). The
divergences:
- the encryption is in the field's type, so reading the plaintext is an
  explicit call that the compiler shows at every use, not a transparent
  attribute;
- the key comes from `Secrets`, as the ADR decides, not from three
  separate variables.

## Acceptance Criteria
- [ ] The stored value is ciphertext. A raw MongoKitten read of the
      document finds no plaintext bytes. Mongo integration test
      `storedValueIsCiphertext`.
- [ ] Encryption is non-deterministic: the same plaintext twice gives
      two different stored values (a random nonce per write, as in
      Prose). Test `sameValueEncryptsDifferently`.
- [ ] Changing any byte of the stored value (nonce, ciphertext or tag)
      gives a typed decryption error. It never gives garbage and never
      traps. Test `tamperedCiphertextFails`.
- [ ] Ciphertext is bound to its collection and field, as associated
      data if the ADR keeps it. A value copied from `webhooks.signing_secret`
      into `site_settings.stripe_secret_key` does not decrypt. Test
      `ciphertextBoundToField`.
- [ ] The key:
      - it comes from `SECRET_KEY_BASE` through HKDF under its own label,
        or from the variable the ADR names;
      - development and testing use a fixed key;
      - production refuses to boot without it.
      What happens when the key changes follows the ADR: either previous
      keys are tried in order (Rails' `previous:`), and test
      `rotatedKeyStillDecrypts` covers it, or the loss is documented in
      the doc comment and the README's deploy notes.
- [ ] A query condition on an encrypted field does not compile. Add a
      compile-fail test to the existing harness.
- [ ] The secret cannot leak by accident:
      - `description`, `debugDescription` and `dump` of an encrypted
        value print a redacted marker;
      - encoding one with `JSONEncoder` throws or writes no plaintext,
        so a draft 12 JSON answer cannot leak it;
      - validation errors, logs and error pages never contain it.
      Tests `encryptedValueIsRedacted` and `encryptedValueNotInJSON`.
- [ ] A missing field reads as `nil`. A stored plain string where
      ciphertext is expected is a typed error, not accepted as
      plaintext. Test `plaintextInDocumentRejected`.
- [ ] Encrypting and decrypting work from a job and from a command (no
      `Request`). Test `encryptedFieldInJob`.
- [ ] `///` docs name the Rails analogue. The cumulus-conventions skill
      gains an "Encrypted fields" section, including when **not** to
      use one: a secret that can live in the environment should.

## Tests
Mongo integration (a real mongod; skips cleanly when absent), unit tests
for the cipher, and compile-fail.

## Out of scope
- Deterministic or queryable encryption. Prose has none.
- The masked admin form (`••••••••`, keep when unchanged, clear when
  blank). That is draft 20's port code over this type.
- Reading Rails ciphertext or importing Rails secrets. Nothing is
  imported (owner fact, 2026-12-15).
- Encrypting whole embedded documents, a key management service, and
  re-encrypting in bulk.
