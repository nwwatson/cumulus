---
name: cumulus-response-header-gap
description: A write action cannot set a response header - FormOutcome (redirect/invalid/stream) has no header parameter, BeforeFilter cannot see the response, PostRoute needs formToken .skip; found planning #462 (Cache-Control no-store on a stream answer). Also port-plan facts - prose-swift log capture, parallel-session conflict lines, sidebar has no System section
metadata:
  type: project
---

Found 2026-12-16 planning #462 (cumulus e898a5e, prose-swift deb6eb8). Re-check before citing.

- **No way to add a response header to a write action's answer.** `Resources(create:/update:/destroy:)`
  require `-> FormOutcome`; `FormOutcome.streamResponse` sets only Content-Type; no header parameter
  anywhere on `FormOutcome`; `BeforeFilter` has no response; ADR 0010 rejected filters-as-middleware
  ("after/around territory, nothing in M1 pulls it"). GET actions can return a `Response` and set
  headers (`SubscriberSessionsController.show` does `no-store`). A path-matching Vapor middleware in
  `configure.swift` is a workaround, not a plan.
- ADR 0070 decision 11 says "No framework change" for the token reveal, yet #462's criterion asks for
  `Cache-Control: no-store` on that stream answer. An ADR's "no framework change" is a claim about
  the ADR's own mechanism: check each issue criterion against the code anyway.
- **prose-swift had no log-capturing test.** `app.logger` is settable and the in-memory tester builds
  requests with it, so a test-support `LogHandler` at `.trace` works; cumulus's
  `LogRecorder`/`CapturingLogHandler` are in `Tests/CumulusCoreTests` (not importable).
- **Lines every model-adding port edits** (rebase conflicts between parallel sessions):
  `app.cumulus.models` in `configure.swift`, the `seeded:` line in `SeedsTests` (two strings),
  `bin/demo-m1` `EXPECTED`, `README.md`; the admin group in `routes.swift`; `admin_sidebar.html` and
  `AdminLayoutTests` (whole-sidebar pin + `sidebarLinksOnlyWhatIsPorted` href list).
- prose-swift's sidebar has Home/Content/Audience only; Rails' "System" section (Profile, Settings,
  Navigation, Passkeys, API Tokens, Webhooks, Exports) is not there, so the first System link brings
  the heading block.
- `AdminBrowser.makeUser`/`signIn` are fixed to one admin (`ada@example.com`); a writer-role test
  needs its own helpers. `AdminBrowser.Answer` keeps only status, Location, Set-Cookie and body.
- SHA-256 hex in app code: `SHA256.hash(data:)` via `import Vapor` plus Vapor's `Sequence<UInt8>.hex`.

**Why:** the caller wanted gaps listed as blockers, not worked around; the gap only showed by
reading `FormOutcome.swift`, since the ADR said none existed.

**How to apply:** any port issue that needs a header on a POST/PATCH/DELETE answer (#469 signing
secret reuses the reveal), and any M5 port plan run alongside other sessions. Related:
[[cumulus-csrf-and-turbo-facts]], [[cumulus-port-admin-layout-facts]], [[cumulus-port-auth-facts]].

**#487 planned 2026-12-17 (master 1e478ea): the gap is closed by a default, not an API.**
- Plan: every `FormOutcome.stream` 200 sets `Cache-Control: no-store` in `streamResponse`; no new
  API, so no `/design-api`; dated `*Amended …*` notes on ADR 0063 decision 2 and ADR 0070
  decision 11. Any other response header on a write answer is still impossible and still needs an ADR.
- Arguments that carried it: the stream renders with one browser's form token (per-session by
  construction); ADR 0063 d2 already says "no shared cache stores" it and declines `Vary`;
  `Get` accepts any `AsyncResponseEncodable`, so `.stream` can answer a GET, where the missing
  `Vary` is a real fault; vendored Turbo never reads a response's `Cache-Control` (only the
  `turbo-cache-control` meta tag).
- There is no general Cache-Control ADR: every use is a per-answer string literal (assets,
  attachments, SSE). No test read `Cache-Control` on a `FormOutcome` answer before #487.
- Unverified: whether Chrome's `JsNetworkRequestReceivedCacheControlNoStoreResource` bfcache
  reason applies to pages whose own document is not `no-store`. State it as unverified.
- A cumulus issue with a prose-swift criterion: the cumulus PR says "Part of", the prose-swift
  half gets its own issue there plus a ledger note, and the cumulus box is ticked when it lands.
  prose-swift's waiver comment is `AdminApiTokensTests.swift` `createStreamsTheTokenOnce`;
  webhooks use `AdminWebhooksTests.checkSecretLeaksNowhere`.
- A `kind:gap` issue may name a port issue (#462) instead of a Prose file; follow it to the file
  and check whether Rails has the behaviour at all (here it did not: flash + redirect).
