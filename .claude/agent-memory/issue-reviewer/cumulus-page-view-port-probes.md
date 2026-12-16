---
name: cumulus-page-view-port-probes
description: Review of cumulus #454 (prose-swift PR #43, page-view tracking, no Blocking, 2026-12-16) — the checks for a write-on-GET port with IP hashing and X-Forwarded-For, and the gaps it left unfiled
metadata:
  type: project
---

#454 ported Prose's `Trackable` / `TrackPostViewJob` / `ReferrerParser` as
app code only (`PostView`, `ClientIP`, `ViewerHash`, `ReferrerParser`,
`UTMTags`). No Blocking; reviewed by reading, without running tests (shared
machine under load, gate already green).

**Checks that produced findings:**
- **Where the write sits relative to `async let` awaits.** `record` ran
  before the `async let` reads were awaited inside `render(...)`, so a read
  that throws (a missing author is `ModelNotFound` → 404) still stores a
  view. The named 404 cases all come from the first `find`, so the criterion
  held; grade the ordering Should Fix.
- **Cascade loops copied to a high-volume child.** `Post.destroy` deletes
  views one document per round trip. ADR 0067 rejected `deleteAll` as "not
  pulled by Prose"; a per-view collection pulls it. `gh issue list --search
  deleteAll` was empty → ask for a `kind:gap` issue.
- **App re-reading `SECRET_KEY_BASE`.** Compare the app's environment rule
  line by line with `Sources/CumulusCore/Security/Secrets.swift` (dev and
  testing use the public key). A plan that says "file the gap when a second
  consumer appears" still leaves a workaround the convention forbids.
- **Forwarded hop returned as text.** Validating with
  `SocketAddress(ipAddress:)` but returning the header string leaves IPv6
  case and zero forms, and `::ffff:` mapped forms, as different hashes.

**Checks that came back clean (cite, do not redo):**
- `requestWithoutPeer` (in-memory request with a header, expects nil) is the
  test that pins `remoteAddress` over Vapor's header-trusting `peerAddress`.
- Vapor `URI.query` is `percentEncodedQuery` (raw), so an app-side form
  decode is right.
- prose-swift's image forces production (`ENV VAPOR_ENV` plus `--env
  production`), so a public development key is not reachable there.
- `compose.yaml` publishes 8080 with no proxy: on Docker Desktop or rootless
  Docker every peer is private and the header is trusted. Rails' default,
  documented in the plan, ends with #439/#477.

**Why:** #455/#456 (dashboards) and the #439 `req.clientIP` switch build on
these files; the same ordering and cascade questions will recur.

**How to apply:** for any port that writes on a GET, read the action for
awaits placed after the write, and size every cascade loop by how fast the
child collection grows. A branch merged with master mid-review needs the
conflict resolutions and the PR body's test count rechecked. Related:
[[cumulus-port-page-probes]], [[cumulus-fresh-db-default-probes]],
[[cumulus-auth-port-probes]].
