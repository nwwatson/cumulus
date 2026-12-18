---
name: cumulus-rest-api-port-probes
description: Review notes for #463 (prose-swift PR #71, REST API v1 on ADR 0070/0075/0090) — no Blocking, read-only review; the schedule same-stored-time hole, the unpinned tags-count scope, and which errors stay outside Group(errors: .json)
metadata:
  type: project
---

#463 (2026-12-17), prose-swift PR #71: no Blocking, six non-blocking. Read
only: a `swift-build` was running in the worktree, so nothing was built.

**Why:** #464 (MCP) reuses `Post.Changes`, `PostJSON`, `PostMarkdown`,
`RequireApiToken` and `ApiV1.findPost`, and will be reviewed against the
same points.

**How to apply:**

- **Scope check by grep, then by test rows.** Grep the API controllers for
  `Post.where(`, `Post.find(` and `Post.count(`; the only allowed hit is a
  targeted write on a post already found through `Post.editable(by:)`.
  Then check every *count* has a writer-token row. Here `categories` and
  `site` did and the tags index did not, so an unscoped tags count passes.
- **`schedule` and "past times are 422".** `publishTimeMustBeFuture`
  (`Post+Write.swift`) skips the check when `publishedAt` equals the stored
  value at whole-second precision and ignores a status change. A published
  post sent back its own `published_at` becomes `scheduled` in the past.
  Inherited from Prose (`published_at_changed?`) and shared with the admin
  form. Grade non-blocking and ask for a follow-up.
- **Errors outside `Group(errors: .json)`** (ADR 0070 decision 4): a path
  no route matches, and Vapor's 413 on a plain POST/PATCH/PUT over 1 MiB.
  ADR 0039 gives `*/*` (curl's default) the HTML page. Upload routes are
  different: their body is read inside the wrapper, so their 413 is JSON.
  Check README claims of "always JSON" against this.
- **Upload routes read the body before the filters** (ADR 0069 decision
  4): unauthenticated clients spool up to the limit before the 401, and an
  over-limit body is a 413 the rate limit never counts. Accepted; check the
  README says so.
- **`Link` "keeping other parameters"**: Rails merges into all
  `query_parameters`; a port that rebuilds the query from the filters it
  reads drops unknown ones. No result changes; grade as a wording gap.
- **Tags after save**: Prose assigns tags after `save!`, so a refused tag
  leaves the post stored behind a 422. Parity, not a port fault.
- Vapor's `bearerAuthorization` splits on spaces, needs exactly two parts
  and lowercases the scheme. The asset filename passes
  `UploadedFile.displayName` in the framework.
- PR bodies in this flow can say "Linux: pending, demo: pending" and carry
  a `TEMP` commit from a sibling PR. Report both as before-merge process
  items, not code findings.

Related: [[cumulus-api-token-port-probes]],
[[cumulus-post-ownership-port-probes]], [[cumulus-multipart-upload-probes]],
[[cumulus-review-workflow]].
