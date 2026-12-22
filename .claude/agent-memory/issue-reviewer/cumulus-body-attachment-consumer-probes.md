---
name: cumulus-body-attachment-consumer-probes
description: Reviews of prose-swift PR #79 (cumulus #546) and PR #84 (cumulus #608) — body attachments in pages, feed, mail, admin newsletter show, API/MCP content_html, ActivityPub; no Blocking in either; mutant sets, grep trap, committed sed backups, unobservable producer filters
metadata:
  type: project
---

prose-swift #79 (#546, head 2b81079): no Blocking. 41 focused tests green
with the per-issue Mongo.

**Mutant set for any new `RichText` consumer** (two scratch-clone builds,
about 3 minutes each; combine mutants that hit different tests):
drop `store.exists` in `ProseAttachments.load`; pass a nil base URL to the
absolute expansion; drop the "has a loaded image" arm of an empty-body
guard; pass an empty `ProseAttachments` from the job; the same from the
preview controller. All five were killed. Dropping the controller's
`isViewable` filter before the load survives by design: `FeedItem.content`
is the gate that matters.

**Why:** #608 (admin newsletter show, API/MCP `content_html`, ActivityPub)
is the next PR of this shape.
**How to apply:** run the same set there; for the API and ActivityPub ask
again whether the base URL can come from the request Host.

**Trap that nearly produced a false finding:** I filtered probe output with
`grep -E "^ +<|figcaption|img"` and the mail figcaption looked empty,
because the fallback line (`a.png 12 Bytes`) is plain text. Print rendered
HTML unfiltered (`grep -n "PROBE" -A9`) before calling anything missing.

**Holes left as non-blocking:** `width="0"` in a hand-typed element gives
`<img width="0">` in mail (`min(width ?? 536, 536)`, no lower bound); an
element with no width is stretched to 536; the captionless filename/size
fallback in mail has no test (escaping is correct); a job process without
the `storage/` volume would mail with no images silently (`exists` is false
before `configure`, `load` never throws).

**Facts worth not re-deriving:** `Newsletter` has no visibility or paid
field, so "members-only newsletter to free subscribers" cannot happen;
`app.cumulus.baseURL` is set only from `APP_URL` in `configure.swift`;
`RichText.Attachment.width` is `Int(String)`, so an over-long digit string
is `nil`, not a trap.

**#608 (prose-swift #84, head 5fce6a0, 2026-12-21): no Blocking.** 137
focused tests green. The set above was run in place (edit, run, `git
checkout -- app`) in two rounds:

- Round A, drop `store.exists`: 7 tests failed, every private/forged test
  of #84 plus #546's mail and preview tests.
- Round B, combined: job passes `ProseAttachments()`; `PostJSON` uses `web`
  instead of `feed`; outbox loads `for: []`; the gated `guard` in
  `Article.content` removed with the controller's visibility check. 6
  tests failed, one per mutant.

What that review added:

- **Producer-side visibility filters are unobservable.** `Article.content`
  returns the teaser before scanning, so the checks in
  `PostsController.article`, the outbox and `FederatePostJob` cannot be
  pinned by output. A PR body claiming a mutant of them "failed the
  expected tests" is misworded: report it, not Blocking.
- **Read `git diff --stat` for `*.swift-E`.** BSD `sed -i -E` leaves
  backups; three were committed (596 lines, identical to base). SwiftPM
  prints "found 3 file(s) which are unhandled" and `bin/check` still
  passes.
- **Mongo-free scratch probe:** fill `ProseAttachments.images` from
  `Attachment(rebuiltFrom:)` over `RichText.attachments(in:)`, then print
  `Article.content`, the `feed` render and `MailAttachments.figure` for
  hostile captions and filenames. `Attachment.url` is key + sniffed type
  only; the filename never enters a URL.
- `HTTP.inOrder` does not pin a trailing newline in a one-line component
  template; check byte-exactness in the probe.
- Left as non-blocking: whitespace-only caption gives an empty figcaption
  in the figures but a filename `alt` in ActivityPub; API `content_html`
  leaves body links relative; no image test on the update path.
- **Do not `cat >` a memory file without `ls` first:** this file already
  existed and was overwritten once, then restored from git.

Related: [[cumulus-sanitizer-attachment-probes]],
[[cumulus-newsletter-port-probes]], [[cumulus-review-workflow]].
