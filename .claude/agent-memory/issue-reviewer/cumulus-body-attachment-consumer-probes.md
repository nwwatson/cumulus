---
name: cumulus-body-attachment-consumer-probes
description: Review of prose-swift PR #79 (cumulus #546, body attachments in pages, feed, newsletter mail), 2026-12-18 — no Blocking; the six-mutant set, the grep trap that made a correct figcaption look empty, and the small holes left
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

Related: [[cumulus-sanitizer-attachment-probes]],
[[cumulus-newsletter-port-probes]], [[cumulus-review-workflow]].
