---
name: cumulus-digest-port-probes
description: Review of #313 (prose-swift branch issue-313-digests, weekly/monthly digest mail) on 2026-12-13 — no Blocking, read-only (gate was running); the partial-update path that defeats readonlyFields, decision citations that point at nothing, and what the tests leave unpinned
metadata:
  type: project
---

#313 (prose-swift `issue-313-digests`, one commit 8c6baef, reviewed
2026-12-13): no Blocking. The caller forbade builds (the gate was running
in the same worktree), so everything was graded by reading.

**readonlyFields only guards `save`; a hand-written partial update can
still put a claimed field back.** `Subscriber.savePreferences` sets
`lastDigestAt` from the in-memory copy on every call, so a preferences
submit that loaded the subscriber before the digest batch's `updateAll`
restores the old cursor. Rails writes changed columns only.

**Why:** the model's doc comment promised "a subscriber loaded before a
digest run cannot put the cursor back", which the readonly list alone
does not deliver. Raised as Should Fix.

**How to apply:** after checking a claimed field is in `readonlyFields`
(see [[cumulus-mailing-list-port-probes]]), also grep every `updateAll`
that `.set`s that field and ask whether its value can come from a stale
read.

Other checks that paid off:
- Code comments cited "cumulus#313 decision 2 / decision 4" for decisions
  the owner approved in conversation; the issue had three decisions with
  other numbers and no comments. Check `gh issue view <n> --comments`
  against every "decision N" citation in a port.
- Rails `date.formats.long` is overridden in prose-rails `en.yml` to
  `%B %-d, %Y`, so `longDate` matches `l(date, format: :long)`. ActionView
  compiles ERB with Erubi trim on, so a line holding only `<% %>` emits
  nothing: compare text parts on that basis.
- A schedule seen for the first time in production records its tick and
  does not run (ADR 0040, `RecurringScheduler` log line); only
  `runRecurring(at:)` on an empty test database runs the latest tick. A
  new schedule does not fire on deploy.
- `performEnqueued` rethrows what `perform` threw, so
  `#expect(throws: X.self)` does not show X is an `UnretryableError`;
  ask for an assertion on the stored job.
- A static `batchSize = 1000` means no test crosses a batch boundary.
- The importer does not import subscribers, so there is no Rails cursor
  to carry over.

Related: [[cumulus-queue-recurring-probes]], [[cumulus-deliver-later-probes]],
[[cumulus-update-all-batches-probes]].

## Round 2 (fix commit cd9c73b, 2026-12-13): clean

`savePreferences(movingCursor:)` writes the cursor only when
`changeEmailFrequency` (now returns Bool) moved it; decisions posted on
#313 as "port decision N". Checks used: grep every caller of a function
whose signature changed; read the `enqueued` doc to confirm a job waiting
for retry is listed (it is, so `.isEmpty` after the throw pins
"unretryable"). Left open: the controller's `movingCursor:` wiring is
pinned over HTTP only in the true direction (`sameFrequencyKeepsCursor`
would pass with a constant `true`).
