---
name: cumulus-port-outbound-http-facts
description: Probed facts for any prose-swift port that makes outbound HTTP calls or uses EncryptedString (#469 outgoing webhooks; #466 AI, #473 ActivityPub next) - what AsyncHTTPClient exposes through `import Vapor`, dnsOverride plumbing, the first-EncryptedString-consumer fallout, autosave detection, Rails after_update_commit facts
metadata:
  type: project
---

Found 2026-12-16 planning #469 (cumulus 47b4ea8, prose-swift f46546b, AHC 1.36.2). Re-check before citing.

- **AHC through `import Vapor` only** (typechecked, swiftc 6.4.4 macOS, Swift 6 mode): `HTTPClient`,
  `HTTPClient.Configuration` (`dnsOverride`, `redirectConfiguration = .disallow`, `timeout`),
  `HTTPClient.Request`, `execute(request:).get()` all resolve. `HTTPClientRequest` does not ("cannot
  find … in scope"): the async API needs `import AsyncHTTPClient` and the product declared
  (ADR 0074 decision 2 gives the manifest lines; written for #466, reusable).
- **Only the async API** honours task cancellation, takes a total `timeout:` and bounds the body
  (`collect(upTo:)`). `dnsOverride` works on both APIs; the lookup is an exact match on the URL host,
  and an IP-literal host (AHC decides with `SocketAddress(ipAddress:)`, i.e. `inet_pton`) is never
  overridden.
- **Probe recipe when the cumulus `.build` is stale** ("built with SDK … when using SDK …"): use a
  sibling `prose-swift-<n>/.build` built today; pass `-I <b>/debug` plus `-Xcc -fmodule-map-file=` for
  every `<b>/out/Intermediates.noindex/GeneratedModuleMaps/*.modulemap` and every checkout
  `include/module.modulemap`. Without the generated maps: "missing required module 'CNIOAtomics'".
- **The first `EncryptedString` consumer makes `ENCRYPTION_KEY` a production boot requirement**:
  `configure.swift` (`configureEncryption()`), `compose.yaml`, `.env.example`,
  `ProductionSettingsTests.required`, `bin/demo-m1` (must differ from `SECRET_KEY_BASE`) move together.
  cumulus `docs/demos/m2..m4` scripts export only `SECRET_KEY_BASE` for prose-swift's compose.
- **Autosave cannot be told from a manual save by app code**: `FormOutcome`'s `json:` branch uses
  `ErrorPagesMiddleware.prefersHTML`, which is internal. prose-swift's editor has both a Save button
  (HTML) and autosave (`lib/request.js`, takes `headers:`). Plan an explicit header.
- **Rails facts issue bodies flatten**: `after_update_commit` never fires on create (a post created
  published emits nothing) and fires on an `update` with no changes; `restore_version!` is an
  `update!`; `unsubscribe!` is also called by the SendGrid processor; `retry_on … do end` swallows
  the last failure (no failed job), whereas a Cumulus job that throws on its last attempt is parked.
- **Queue seams for ports**: `JobContext.attempt` is Rails' `executions`; there is no job id; no
  JSON value type in Cumulus (store JSON text in job payloads); no query-wide delete (#506).
- `AdminScope`'s fixture user is an admin, so an admin-only sidebar link moves the four whole-sidebar
  pins; `RequireAdmin` lives at `app/filters/RequireAdmin.swift` (#444/#446 add identical copies).
- routing-kit param names: a nested GET under `Resources` keyed `:id` must also say `:id`, not
  Rails' `:webhook_id`.

**Why:** the #469 issue body named the AHC mechanism but not the manifest line, the required
variable or the create/autosave edge cases; each showed only by reading code or probing.

**How to apply:** #466, #473 and any later outbound-HTTP or encrypted-field port. Related:
[[cumulus-response-header-gap]], [[cumulus-encryption-and-abort-error-facts]],
[[cumulus-port-admin-twin-facts]].
