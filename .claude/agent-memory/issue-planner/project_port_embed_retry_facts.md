---
name: port-embed-retry-facts
description: Facts for planning any prose-swift work on X/YouTube embeds or anything that assumes a post render reads an embed record (#605) - embeds are baked HTML until #255, what an empty record means per provider, Rails never retries, clock and claim idioms, which pins do not move
metadata:
  type: project
---

Read 2026-12-18 planning #605 (cumulus f3f1e5af, prose-swift 37de3cc, prose-rails c176ff7). Nothing was built; re-check before citing.

- **No render path reads `XPost` or `YouTubeVideo`.** Until #255 the paste endpoints answer `{html}` and the
  script writes it into the body textarea. The only reader is `findOrCreate`. An issue that says "replace the
  record and the post shows it" is wrong for the port; it is right for Rails (Action Text renders the partial
  from the record on each view).
- **Empty differs by provider.** X empty = `embedHTML == nil`, and the body holds
  `<div class="x-post-embed"><blockquote><a href=U>U</a></blockquote></div>`. YouTube empty = title, author
  and thumbnail all nil, but the iframe still plays; only `title="YouTube video"` shows it.
- **Rails never retries**: `find_or_create_by` block runs only for a new record; no column for an attempt
  time; no job or recurring entry touches either model.
- **Clock idiom in prose-swift** is a `now: Date` parameter plus `job.now` / `queue.performEnqueued(at:)`.
  There is no request-level clock; HTTP-path tests age a record by storing an old date.
- **Claim idiom**: compare-and-set through `where(...).updateAll(.set(...)) == 1`
  (`FediverseActor.follow` is the precedent). BSON dates are milliseconds, so a claim comparing a stored
  date must run on a copy read back from Mongo.
- **Pins that do not move for a new optional field on an embed model**: `ModelDeclarationTests` (indexes
  only), the `seeded:` lines in `SeedsTests` and `bin/demo-m1` (collections only), the route-table pin.
  An absent key decodes as nil (ADR 0046), so no migration.
- `EmbedsTestDatabase` can serve `GET /posts/<slug>` (its `publicPage` test does) but does not reset the
  queue; publishing through the admin queues publish jobs. Insert with `Fixtures.post` to keep it empty.
- Not pinned anywhere found: that `HTMLSanitizer.post` is byte-idempotent on a stored body (TOC heading
  ids are added after cleaning; the allowlist keeps `id` on h2-h4).

**Why:** #605's criteria assumed a record-to-render link that does not exist, which changed the plan's
shape (a body scanner and a job the issue never named).

**How to apply:** any embed follow-up, and #255's plan (it replaces the body scanner with attachment
expansion from the record). Related: [[port-body-attachment-consumers-facts]],
[[cumulus-port-outbound-http-facts]].
