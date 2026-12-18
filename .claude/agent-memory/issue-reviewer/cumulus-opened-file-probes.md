---
name: cumulus-opened-file-probes
description: Reviewing OpenedFile (the /uploads/ open-once streamer, #558 / PR #581, ADR 0084 amended 2026-12-17) — the Vapor parity checklist, what the tests leave unpinned, read-only review recipe
metadata:
  type: project
---

PR #581 (#558, 2026-12-17) reviewed read-only: no Blocking in code; the
gate (`bin/check`, `swift:6.2-noble`) was still pending and the PR a draft.

**Why:** #580 (private downloads, needs `Range` on an open descriptor) builds
on `OpenedFile`, and any Vapor bump can move the format it mirrors.

**How to apply (next change to `OpenedFile` or #580):**

- **Parity is checked by reading Vapor, not by a test.** Compare against
  `.build/checkouts/vapor/Sources/Vapor/Utilities/FileIO.swift`
  `asyncStreamFile`: ETag `"<mtime seconds>-<size>"`, `Last-Modified` from
  `Double(sec) + Double(nsec) / 1e9` (NIO's
  `_NIOFileSystemFoundationCompat/Date+FileInfo.swift`), 304 through
  `headersNoUpdate` with `Content-Length`, `If-None-Match` by string
  equality, no `If-Modified-Since`. All matched in 4.122.1. No test pins the
  ETag's value (both 304 tests read it back from the response), so a format
  mutant survives: ask for a header-parity test against `asyncStreamFile`.
- **HEAD/204 never call the body closure** (Vapor's
  `HTTPServerResponseEncoder`, not NIO's), so anything a stream closure owns
  must be released by `deinit`. The in-memory tester does not strip a HEAD
  body, so HEAD-leaks-nothing is only provable through a drop test.
- **Old `stat`-first check answered 404 for every `stat` failure** (`EACCES`
  on a parent, `ELOOP`); the open-first shape makes those a logged 500.
  A doc line saying "as it was" is wrong there.
- **The 404 after a build** (variant gone between `builder.build` and the
  open) shares the `serve` helper but has no test of its own.
- Symlinks: `stat` followed them before and `open` follows them now; the
  only new exposure is that a non-regular target is opened before it is
  refused (`O_NONBLOCK` covers a FIFO).
- Read-only recipe: `gh pr diff`, `git show origin/<branch>:<path>`,
  `git merge-tree --write-tree origin/master origin/<branch>` for conflicts,
  `git archive … | tar -x` into the scratchpad plus the repo's
  `.swift-format` for `swift format lint --strict -r`.

Related: [[cumulus-variant-builder-probes]], [[cumulus-multipart-upload-probes]].
