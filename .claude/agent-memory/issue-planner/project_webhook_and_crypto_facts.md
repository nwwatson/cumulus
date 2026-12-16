---
name: cumulus-webhook-and-crypto-facts
description: Probed swift-crypto 4.5.2 / CryptoKit facts from planning #441 (ADR 0072 webhook signatures) — high-S ECDSA verifies on both backends, Apple's docs do not state constant-time for MAC == or isValidAuthenticationCode, a scratch-package recipe for BoringSSL probes in the container, CumulusCoreTests fixture-directory rule
metadata:
  type: project
---

Planned #441 on 2026-12-16 (master e898a5e).

- **High-S P-256 signatures verify on both backends.** sendgrid-ruby 6.7.0's spec fixture
  signature has s > n/2; `P256.Signing.PublicKey.isValidSignature` is true on macOS 6.4.4
  (CryptoKit) and in `swift:6.2-noble` (6.2.4, aarch64, BoringSSL). No low-S enforcement, no
  normalisation needed. Bad DER / bad key throw `CryptoKitASN1Error` on both; nothing traps.
- **Constant-time on Darwin is not documented by Apple.** The developer.apple.com pages for
  `MessageAuthenticationCode`, both `==`, `HMAC`, and the three `isValidAuthenticationCode`
  overloads contain no "constant"/"timing" wording (fetched 2026-12-16 via
  `https://developer.apple.com/tutorials/data/documentation/cryptokit/<page>.json`; symbol page
  ids come from the parent page's `references`). Source evidence only: swift-crypto
  `MACFunctions.swift:68` says constant-time and implements isValid as `mac == …`;
  `safeCompare`'s Apple branch is `coreCryptoSafeCompare`. On Apple platforms `Crypto`
  re-exports CryptoKit (`CRYPTO_IN_SWIFTPM_FORCE_BUILD_API` is Linux/Android/Windows/WASI/OpenBSD
  only). An ADR that says "confirm from Apple's documentation" therefore lands on its fallback.
- **BoringSSL probe recipe (about 3 min):** tar `.build/checkouts/swift-crypto` + `swift-asn1`
  (`COPYFILE_DISABLE=1`, `--exclude .git`) and a scratch package with
  `.package(path: "../swift-crypto")`; in the container untar to `/work` and build with
  `SWIFTCI_USE_LOCAL_DEPS=1` so swift-asn1 resolves from the sibling path, no network. The same
  `main.swift` compiles on macOS with plain `swiftc` via `#if canImport(CryptoKit)`.
- **`CumulusCoreTests` has no `exclude:`** — the first non-Swift fixture directory under it needs
  a `Package.swift` line (other test targets already have one). Flag it when sessions run in
  parallel. Its `CapturingLogHandler` (AssetsTests.swift) records messages only; metadata
  assertions need a new handler (precedent: `SendGridLogHandler` in CumulusMailTests).
- **Form-token rejection is 422**, not 403 (ADR 0072's threat table says 403). Vapor's
  ErrorMiddleware logs a second warning (reason phrase + method/url/userAgent) for every thrown
  AbortError, so "exactly one log line" pins must count by message.
- lldb `image lookup` on CryptoKit symbols from a batch script printed nothing; do not budget
  time for disassembly as constant-time evidence.
- Local tools: ruby 3.3.6 (rbenv), OpenSSL 3.6.3 (homebrew); stripe and sendgrid gems are not
  installed (read at tags from raw.githubusercontent.com).

**Why:** both checks were named by the ADR as open; the answers decide implementation shape.

**How to apply:** cite for #460, #468, #469 (outgoing signing), #473 (ActivityPub signatures) and
any later signature or MAC work. Related: [[cumulus-cookie-and-secrets-facts]],
[[cumulus-adr-nits-declined]].
