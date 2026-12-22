---
name: cumulus-federated-digest-image-probes
description: Review of #623 (prose-swift PR #90, federatedDigest covers body images) — no Blocking; content type is an unhashed input of the img src, and how to check "digest inputs match what renders"
metadata:
  type: project
---

#623 (prose-swift PR #90, head 19e8575), reviewed 2026-12-22 by reading only
(tree read-only, Linux slot not ours, gates already recorded): no Blocking.

- **"The N inputs of the rendered element" claims: trace the URL, not only
  the visible attributes.** The digest hashed key, filename and caption as
  "the three inputs of the `<img>`", but `Attachment.url` builds
  `/uploads/<key>/original.<ext>` from the element's `content-type`, and
  `AttachmentStore.exists` checks that same path. So a content-type-only edit
  among the four image types changes `src` (or whether the image renders)
  without moving the digest. Non-blocking: only hand-written HTML reaches it.
  **How to apply:** for any "hash what is rendered" change, open the cumulus
  type behind each rendered value and list every stored attribute it reads.
- **Local `master` in the prose-swift-NNN worktrees is stale** (again): diff
  against `origin/master`, or the diff is megabytes.
- Write paths that can change a published post's body, all passing the
  pre-write post to `federate`: admin update (autosave included), version
  restore, `ApiV1.updatePost` (MCP shares it). MCP `set_featured_image` does
  a full save but no `federate`; fine because the body is already canonical.
- Rails/Action Text citations can be checked locally: the gem is under
  `~/.local/share/mise/installs/ruby/*/lib/ruby/gems/*/gems/actiontext-<v>`.
- Unpinned in the tests: the `kind == .blob` filter; the caption-blank rule
  is duplicated between `ProseAttachments.article` and the digest.

Related: [[cumulus-post-federation-port-probes]],
[[cumulus-activitypub-port-probes]], [[cumulus-review-workflow]].
