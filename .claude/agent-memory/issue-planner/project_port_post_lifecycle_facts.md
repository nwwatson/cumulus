---
name: cumulus-port-post-lifecycle-facts
description: Facts read while planning #474 (ActivityPub post federation port) that any port hooking a post's lifecycle reuses - every-save updatedAt stamp breaks Rails updated_at comparisons, the full list of post write sites, wall-clock Post.live inside drains, after_update_commit-only quirks
metadata:
  type: project
---

Read 2026-12-17 (prose-swift 85ae266, cumulus bfdce6d, prose-rails c176ff7). Nothing compiled; re-check before citing.

- **`save(on:)` stamps `updatedAt` on every save**, changed or not, and tags live in the post
  document. Rails moves `updated_at` only when a column changed, and tags are a join table. Any
  Rails rule of the form "skip if `updated_at` moved since X" loses work in prose-swift after a
  no-op Save, a tag change or an autosave. Compare a digest of the fields that matter instead.
- **Post write sites** (each calls notifications/webhooks/federation by hand, ADR 0040 decision 8):
  `Admin.PostsController` update/destroy (create only mails), `Admin.PostVersionsController.restore`,
  `ApiV1.PostsController` update/destroy/`statusChanged` (publish, schedule, unpublish),
  `PublishScheduledPostsJob`. Callers keep only `previous = post.status`; a rule that needs old
  field values takes a whole-struct copy before `apply`. MCP is `TODO(#464)`.
- **Rails `after_update_commit` quirks already ported for webhooks:** a post created as published
  emits nothing; a save that changes status never also counts as an update.
- **`.now` in a query is the wall clock** (`Post.live`), not the `performEnqueued(at:)` instant;
  saves through `job.db` in a drain are wall-clock too. Only enqueues made during the drain take
  the instant. Tests publish posts in the past and drain in the future.
- `queue.enqueued(_:)` returns payloads without `availableAt`: prove a delay by draining just
  before and at the instant.
- Manual fediverse checks need a public https host: deferred to #477 for #473 and #474.

**Why:** the issue's coalescing criterion copied Rails' `updated_at` rule, which would have lost
Updates routinely here.

**How to apply:** any port that reacts to post edits (MCP #464, exports, search) or compares
timestamps to detect change. Related: [[cumulus-port-activitypub-facts]],
[[cumulus-port-comment-reply-facts]], [[cumulus-queue-facts]].
