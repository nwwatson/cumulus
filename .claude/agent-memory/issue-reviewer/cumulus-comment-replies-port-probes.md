---
name: cumulus-comment-replies-port-probes
description: Review of #475 (prose-swift PR #40, comment replies / notify_on_reply / reply mail / signed unsubscribe) on 2026-12-16 — no Blocking, read-only; the claim-then-job-refuses loss, and the quick checks that settled token, text-part and list-mail questions
metadata:
  type: project
---

#475 (prose-swift `issue-475-comment-replies`, head 7981043, reviewed
2026-12-16): no Blocking, three Should fix, all read from code (no test
run was needed).

**A claim taken before the enqueue is spent even when the job then
refuses.** `replyNotifiedAt` is claimed by conditional `updateAll`, the
job re-checks "reply still approved" and returns. Approve, reject inside
the queue's latency, approve again: zero mails, for good. The doc comment
named only the failed-enqueue loss.

**Why:** "sends once" criteria are usually tested with the queue drained
between steps, which hides the order where the job runs after a state
change.

**How to apply:** on any claim-then-enqueue port (see
[[cumulus-mailing-list-port-probes]]), list every guard in the job that
can return without sending and ask whether the claim should be released.

Checks that were quick and decisive:
- "Altered token" tests that swap the last character to `A`/`B` are
  sound only because `Base64URL.decode` (SecureToken.swift) refuses
  non-canonical text; confirm that before trusting such a test
  ([[cumulus-signed-message-probes]]).
- "List mails unchanged" after a template edit: read the generated
  Swift under `.build/plugins/outputs/<pkg>/App/destination/CumulusTemplatePlugin/Generated/`
  rather than building; one exact full-text pin (DigestsTests) plus the
  same emitted shape covers the others.
- A text-part trailing newline in an excerpt is Rails parity:
  `Commonmarker.to_html` ends in `\n` and `strip_tags`/`truncate` keep it.
- `Resource` registers the `_method` POST unlisted (`listed: role != nil`),
  so a route-table test shows GET + DELETE; the form-token criterion is
  carried by a 422 test with `AdminBrowser.cookiesOnly`.
- `@Model` applies declared defaults to missing keys (ADR 0013), and
  `== nil` matches a missing field, so a new field needs no backfill.
- `ProseImporter` imports no comments (id map only), so there is no
  Rails `notify_on_reply` to carry.
- master moved mid-review: `git merge-tree --write-tree origin/master HEAD`
  printing only a tree hash means no conflict; still ask for a gate re-run
  when both sides edited exact-pin lists (AdminPostsTests write routes).
- Pre-existing, unfiled: `Comment.approved` is written by `updateAll` in
  `moderate` but is not in `readonlyFields`, so an owner's stale `save`
  can undo a reject (#401 territory).
