---
name: cumulus-mail-metadata-probes
description: How PR #499 (issue #370, ADR 0078 Mail.metadata and MailTracking) was reviewed — no Blocking; odd-key queue probe results and the gaps #468 inherits
metadata:
  type: project
---

PR #499 (#370, 2026-12-16, stacked on #486's ADR branch) had no Blocking;
four non-blocking, four nits. All eight criteria met.

**Why:** #468 (SendGrid event webhook, prose-swift) sets `metadata` and
`tracking` and will be reviewed against the same ADR.

**How to apply:**

- Targeted run: `swift test --filter CumulusMailTests` (about 100 tests,
  4 s after the build; one skip, the live SendGrid test).
- **Odd metadata keys through the real queue** (scratch test,
  `deliverLater` then `performEnqueued`, compare `outbox.all.first?.mail`):
  `$set`, `$`, `""`, `a.b.c`, `_id`, `tracking` all round-trip equal. A key
  holding a NUL makes `deliverLater` throw a raw `MongoServerError`
  (`InvalidBSON`) at enqueue; `deliverNow` sends it. Loud, within ADR 0078
  decision 4, but the doc says "Nothing validates them".
- **Swift Testing cuts an issue line at a NUL byte**, and a NUL test
  argument swallows the rest of its line. Build such keys with
  `String(UnicodeScalar(0))` and `print` a `debugDescription`, not `#expect`
  comments.
- "Same JSON body as before" is graded on a sorted-key
  `JSONSerialization` string, not bytes: `JSONEncoder` key order varies
  between requests. Check the literal against the base branch's request
  struct. That test is the one Linux-sensitive spot; the PR had no Linux
  probe.
- Recurring: planner memory left uncommitted in the working tree; `Closes
  #N` on a stacked PR only fires if the base merges to `master` first.
- The caller asked for the report in the session scratchpad; written there
  and handed back in full.

Related: [[cumulus-sendgrid-delivery-probes]], [[cumulus-mail-delivery-probes]],
[[cumulus-deliver-later-probes]], [[cumulus-review-workflow]].
