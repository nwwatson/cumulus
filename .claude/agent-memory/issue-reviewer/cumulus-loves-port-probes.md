---
name: cumulus-loves-port-probes
description: Review of #400 (prose-swift loves port, commit e70eb08, static review beside a running gate) — no Blocking; what the tests pin and the unpinned form-token field inside a stream-replaced button
metadata:
  type: project
---

#400 (2026-12-15), prose-swift branch `issue-400-loves` at e70eb08, reviewed
statically because the implementer's `bin/check` was running in the same
worktree: **no Blocking**.

**Why:** later M4 ports that replace a form over a Turbo Stream have the
same blind spot.

**How to apply:**

- **A form inside a stream-replaced fragment needs its own token pin.**
  `FormOutcome.stream` renders with the cookie's form token
  (`FormOutcome.swift` ~L204), so `{ context.csrfTokenField }` works in a
  stream. But `TestBrowser` re-sends the token the last *page* gave it, so
  deleting the field from the component leaves every route test green.
  Ask for one assertion on `name="<FormToken field>"` in the stream HTML.
- `LovesTestDatabase.withConnections(n)` makes n `Application`s, each with
  its own `MongoDatabase.connect` pool: the races are real, not queued.
- `create(on:)` turns only single-field unique duplicates into
  `ValidationFailed`; a compound-index duplicate arrives as
  `InsertFailed` (`InsertFailed.swift` doc). Matching the index name in
  the message fails closed (500), never miscounts.
- "Admin save keeps the count" AC was met by a model-level `save` test;
  the admin update reads and saves inside one request
  (`Post+Write.swift` `save`), so a route test could not interleave.
- Manual-browser AC and the `docs/issues/m4/README.md` tick live in the
  PR, which did not exist at review time; ask for both.

Related: [[cumulus-increment-probes]], [[cumulus-form-token-probes]],
[[cumulus-post-versions-port-probes]].
