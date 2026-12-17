---
name: cumulus-newsletter-port-probes
description: Review of the #310 newsletter port (prose-swift issue-310-newsletters) and cumulus #364 Condition.contains (ADR 0059), 2026-12-10 — one Blocking (delivery row burned when deliverLater refuses the mail), the scratch-clone probe recipe for prose-swift, and the Rails facts worth not re-deriving
metadata:
  type: project
---

#310 port review (2026-12-10): one Blocking, tests 20/20 green with Mongo.

**The defect class: "record first, then do the thing that can refuse."**
`SendNewsletterJob` inserts the delivery row and then calls
`deliverLater`, which throws *deterministically* for a subject holding a
control character (`Mail.checkHeaderValues`) or no sender. The title is a
`<textarea>`; the form decoder keeps a lone `\n` (ADR 0028 d7 only turns
`\r\n` into `\n`). Probe result: each of the queue's 5 attempts burns one
subscriber's row, zero mails, newsletter stuck `sending`. For any
"insert-a-dedupe-row then enqueue" job, ask what refuses *after* the row
and whether the refusal is permanent.

**Why:** at-most-once is acceptable for a crash; it is not for a
refusal the input causes every time.
**How to apply:** feed a multi-line title/subject and an unset sender to
every mail-sending job port (#312, #313 digests next).

**Scratch probe recipe for prose-swift** (never edit the worktree):
`cp -cR prose-swift-310 $SCRATCH/p310`, `ln -s <cumulus checkout>
$SCRATCH/cumulus` (Package.swift's path dependency is relative, so the
clone looks for `../cumulus/...`), add `Tests/AppTests/ZZScratchProbe.swift`
using the suite's own `…TestDatabase.withApp`, `swift test --filter
ZZScratchProbe`. Rebuild in the clone was 131 s. Drive retries with
`performEnqueued(at: now + n days)`; it rethrows the job's error.

**Rails facts (prose-rails):**
- "Cancel schedule" PATCHes `newsletter[status]=draft`, which
  `newsletter_params` does not permit: a no-op that flashes "updated".
- Send/Schedule controls show only for drafts in `_editor_panel`; the
  controller's `sendable?` allows scheduled too.
- `schedule!` with a past time raises (`update!` + `future: true`): a 500.
- SQLite, so `LIKE` is ASCII case-insensitive; no `config.time_zone` (UTC).
- Site email settings (`email_default_template`, `email_preheader_text`,
  socials) are not on the port's `SiteSetting` at all; `EmailBranding`
  is defaults + site name.

**Other holes found (Should Fix):** `Segment.destroy` checks
scheduled/sending then nullifies *every* newsletter unconditionally (a
send-now between the two widens to the whole list); a newsletter stuck
`sending` blocks its segment's deletion for good; `Newsletter.save` in
`update` is a whole-document replace that can write a stale status over
the claim or over `sent`; Mail custom args (issue decision 1 metadata)
dropped with no `kind:gap` filed; `?search=%00` is a Mongo error
("Regular expression cannot contain an embedded null byte") through
`Condition.contains`. The scheduler-twice AC is pinned only through the
framework's tick dedupe plus a direct `Newsletter.send` twice.
See [[cumulus-deliver-later-probes]], [[cumulus-port-page-probes]].

## PR #368 (#364, ADR 0059 `Condition.contains`, c794c4c, 2026-12-12) — one Blocking

`literalPattern` walked `Character`s, so a metacharacter followed by a
combining mark, variation selector or ZWJ is one grapheme, is not equal to
the bare metacharacter, and goes out unescaped. `*️⃣` (keycap asterisk,
U+002A FE0F 20E3) is a Mongo "quantifier does not follow a repeatable
item" error; `.` + U+0301 is a wildcard. Fix direction: walk
`unicodeScalars`. NUL + combining mark is safe only because a control
never clusters. Same family as [[cumulus-position-arithmetic]] and the
Character code in [[cumulus-reference-decoder-probes]].

**Why:** any per-character escaper or scanner written over `String`
iterates graphemes by default; ASCII-only tests never see it.
**How to apply:** for every escaping/quoting function, feed
`<special>\u{301}` and `<special>\u{FE0F}\u{20E3}` first.

**Probe recipe (no build, ~10 s):** copy the function verbatim into a
scratch `gen.swift` (prove it with `diff` against `sed` of the source),
emit `{input, pattern}` JSON for all 128 ASCII scalars alone and as
`a<c>b` plus the odd inputs, then a `mongosh` script inserts the inputs as
the corpus and compares `find({t: {$regex: pattern}})` with JS
`String.includes` as the oracle, with and without `i`. 307 cases: every
ASCII case clean, `\x00` does match a stored NUL.

Server facts (mongo:8, 8.3.17): a pattern over 32764 bytes is refused
("pattern string is longer than the limit set by the application"), so
16383 metacharacters is enough; a raw NUL is refused. Test gaps: `?`,
`{`, `}` in no test input; the NUL case only proves "no error".

**Fix commit d875eaa review (2026-12-12): Blocking fixed, no new Blocking, 42/42.**
- `Newsletter.singleLine` tests whole `Character`s against
  `CharacterSet.controlCharacters`, which is Cc **and Cf**. A grapheme
  holding ZWJ, ZWNJ or a tag scalar is replaced whole: a family emoji, the
  England flag and the Persian letter before a ZWNJ each become a space.
  For any "strip control characters" fix, feed ZWJ emoji and Persian ZWNJ
  text; the right unit is the scalar, the right category is Cc only.
- "Nullify first, then refuse" (`Segment.destroy`) closes the race but a
  refused delete now clears drafts and sent newsletters while the alert
  says nothing was deleted. Ask for check, nullify, check again.
- `overlappingSchedulerRunsSendOnce` runs two jobs in series; the second
  finds nothing due, so it survives an unconditional-claim mutant (the
  send-now tests kill that mutant instead).
- Probe clone when Package.swift points at a cumulus worktree: recreate
  the relative path with `mkdir -p $SCRATCH/cumulus/.claude/worktrees` and
  a symlink to the worktree. Incremental rebuild per mutant was under a minute.
- A `SendNewsletterJob` that fails 5 times leaves the newsletter
  `sending` with no way to send it again (`send` needs draft/scheduled).

## List targeting + readonlyFields (prose-swift 5876744 merge, 0531711; 2026-12-12) — no Blocking, 64/64

- **A "narrows further" test needs a member of the narrower set outside
  the wider one.** `mailingListNarrowsTheAudience` had no VIP off the
  list, so `segment.resolve()` (list ignored once a segment is set, a
  widening mutant) passed all 56 tests. For every A-and-B audience test,
  ask for a row matching B only and a row matching A only.
- `readonlyFields` mutants: dropping `\.scheduledFor` and
  `\.recipientsCount` survives (a stale save after `markSent` writes the
  count back to 0); only `status` and `sentAt` are pinned. Mutate each
  declared field, not the list as a whole.
- The post-nullify recheck in `Newsletter.releaseTarget` is unpinned
  (`return true` survives), as it was for segments.
- Dangling list id (stale edit form saved after the list was deleted):
  reaches nobody, but the edit page shows "All subscribers (any list)"
  and "0 / confirmed subscribers".
- Accepted by the owner's rule, verified: a draft's list is nullified on
  delete, so "Send Now" from a stale edit page mails every confirmed
  subscriber. Rails does the same.
- Clone trap: `cp -cR` copies `.build`; swift prints thousands of "Stale
  file … outside of the allowed root paths" warnings (harmless, the
  original `.build` is untouched). Filter with `grep -v "Stale file"`.
- A probe POST with no prior GET in the `TestBrowser` has no form token
  and is silently refused: GET a page first.
