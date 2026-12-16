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
