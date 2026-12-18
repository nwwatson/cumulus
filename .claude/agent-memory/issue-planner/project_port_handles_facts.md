---
name: port-handles-facts
description: Facts found planning #471 (reader handles) that outlast it — the redirect_back gap, cookie-free optional identity reads, ADR 0056 vs normalising, Identity write-path facts
metadata:
  type: project
---

Found 2026-12-17 planning #471. Re-check against the code before relying on any of it.

- **`redirect_back` cannot be expressed in Cumulus.** `RoutePath.init` is internal, `FormOutcome.stream`/`.redirect` take only a `RoutePath`, `redirect(toExternal:)` has no flash or stream twin, and `Request.acceptsTurboStream` is internal on purpose. Prose uses `redirect_back` only in `handles_controller.rb`. No ADR covers it (ADR 0032 rejects it only for the form-token failure page). A plan that meets "redirects back" needs the gap filed (`needs-adr`).
  **Why:** an issue criterion said "redirects back" and nothing in the framework could do it.
  **How to apply:** when a port criterion says "redirect back", check whether the gap issue has landed before planning; never plan app code that reads `Referer`.
- **Reading a signed cookie writes nothing.** `SignedCookiesMiddleware` emits `Set-Cookie` only for a pending set/delete or a flash set or shown; `JSONResponse` shows no flash. So a route in `Group(before: ResumeSubscriberSession(), ResumeIdentity())` without `StartFormToken` reads an optional identity and sets no cookie. The resume filters do clear a stale credential (unconfirmed subscriber cookie, expired session row and cookie).
- **ADR 0056 itself says normalising is the tool when stored case does not matter** (its "#307's email" paragraph). For a value Prose lowercases, plan `.unique(\.field)` on the plain index; `caseSensitive: false` needs the index changed (a `db prepare` conflict needing `--force`) and exact-match queries then cannot use it.
- **ADR 0030 decision 3 bites blank optionals:** `.length` and `.format` pass a blank, so `""` would be stored and collide under a sparse unique index. Normalise blank to nil in `beforeValidation`.
- **Identity writes in prose-swift:** every `identity.create` in app and tests has a nil handle; tests with short or hyphenated handles use `insert` (no hooks, no rules). `Page.reservedSlugs` already lists routes not yet ported.
- **Template fact:** a literal `@` directly before `{ … }` compiles (probed with `../cumulus/.build/debug/cumulus-template-compiler <in> <out> <view-path>`, no build needed when the binary exists).
- **Parallel sessions:** `/Users/nwwatson/Projects/full-stack-vapor/.m5-gate/run-gated.sh <label> <cmd>` throttles heavy runs; each session has a private Mongo on its own port; put new model rules in a `Model+Topic.swift` file so sibling ports conflict on one line.

Related: [[port-repo-facts]], [[response-header-gap]], [[cookie-and-secrets-facts]].
