# 0101 — `app.cumulus.secrets.key(for:)`: a key derived from `SECRET_KEY_BASE` for one named purpose

**Status:** accepted · 2026-12-27 · extends 0029 decision 1 (`SECRET_KEY_BASE`)
and 0041 decision 1 (a key per purpose)

Issue #507, milestone M5.

## The need

A page view stores a keyed hash of the reader's address, never the address.
Prose: `Digest::SHA256.hexdigest("#{ip}-#{secret_key_base.first(16)}")`
(`post_view.rb:13`). `Secrets` keeps its keys internal, so prose-swift's
`app/helpers/ViewerHash.swift` reads `SECRET_KEY_BASE` itself, derives a key
with HKDF, and repeats the framework's rule that development and testing use
a fixed public key. If that rule changes, the copy goes stale unnoticed.

## The code an app developer writes

```swift
// Rails: Rails.application.key_generator.generate_key("post view ip hash")
let key = try req.application.cumulus.secrets.key(for: "post view ip hash")
let hash = HMAC<SHA256>.authenticationCode(for: Data(ip.utf8), using: key)
```

## Decision

```swift
extension Application.Cumulus.Secrets {
    public func key(for purpose: String) throws -> SymmetricKey
}
```

- **Derivation.** HKDF-SHA256 of `SECRET_KEY_BASE`, 32 bytes, with the info
  `"cumulus app key:" + purpose`. The prefix keeps an app's purpose from
  ever deriving the cookie key (`cumulus signed cookie`) or a
  `SignedMessage` key (`cumulus signed message:…`).
- **Stable.** One purpose and one secret always give one key. Different
  purposes give unrelated keys. Renaming a purpose changes its key.
- **Environment rules are `configure()`'s.** Development and testing derive
  from the public development key; every other environment from the variable
  that boot already checked.
- **Errors.** `SecretsError.notConfigured(feature: "secrets.key(for:)")` when
  `configure()` was not called, or was skipped for `App assets build`. An
  empty purpose traps, as an empty `SignedMessage.purpose` does.
- **The purpose comes from the app's code, never from a request.** Derived
  keys are cached by purpose, so a request-supplied one would grow the cache.
- **Not for data that must be read back.** Changing `SECRET_KEY_BASE`
  changes every key. Stored secrets belong in `EncryptedString` (ADR 0073).

`SymmetricKey` is a Crypto type, which Vapor already re-exports, so an app
needs no new import or dependency.

## Rails analogue and the divergence

`Rails.application.key_generator.generate_key(salt)`. It returns raw bytes;
this returns a `SymmetricKey`, which Crypto's functions take directly. The
argument is called a purpose, as in `message_verifier(purpose)` and
`SignedMessage`.

## Alternatives rejected

- **Return only a finished hash, `secrets.hash(_:for:)`.** The key would never
  leave the framework, but any use other than a hash needs another method.
- **A type per purpose, as `SignedMessage` has.** That type also carries a
  payload and a lifetime. Here it would hold one string.
- **Expose `SECRET_KEY_BASE` itself.** Every use would share one key.

## Consequences

- **CumulusCore:** one method on `Secrets`, sharing `MessageKeys`' cached
  derivation.
- **Tests:** a purpose is stable; two purposes differ; two secrets differ; no
  purpose gives the cookie key or a message key; testing ignores the
  variable; not configured and skipped both throw; an empty purpose traps.
- **prose-swift:** `ViewerHash` stops reading `SECRET_KEY_BASE`. Every view
  hash changes once. Nothing is lost in production, which has not been
  deployed (#479). `DevViews` hashes fictional visitors under a public key in
  every environment, and keeps doing so.
- **M6:** the Security guide documents it beside `SignedMessage`.
- No new dependency and no migration.
