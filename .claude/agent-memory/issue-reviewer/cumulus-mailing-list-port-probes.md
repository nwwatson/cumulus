---
name: cumulus-mailing-list-port-probes
description: Review of #312 (prose-swift branch issue-312-mailing-lists, mailing lists / email preferences / new-post mail) on 2026-12-10 — no Blocking; the replace-save-erases-a-conditional-claim hazard, the missing counterpart of a Rails data migration, and what to check on #313 and #310
metadata:
  type: project
---

#312 (prose-swift `issue-312-mailing-lists`, one commit, reviewed
2026-12-10): no Blocking. 388 tests in 38 suites green with Mongo up
(`swift build --build-tests`, then `swift test --skip-build`, ~16 s). The
caller forbade any file edit in the prose-swift worktree, so nothing was
probed by scratch test; the findings below are read from code.

**A claim by conditional update is not safe while `save` replaces the
document.** `Model.save` is `replaceOne` of the whole value (ADR 0026
decision 7, which names the stale-write cost and assigns it to M4). A
field that `updateAll` claims (`subscribersNotifiedAt`) is erased by any
`save` of a copy read before the claim: admin PATCH racing
`PublishScheduledPostsJob`, or two overlapping PATCHes. The second
caller's claim then matches again and a second job is enqueued. Rails
does not have this, because its UPDATE writes changed columns only.

**Why:** the port's doc comment said "two racing writes enqueue nothing
more", which the claim alone cannot promise. Reported as Should Fix with
a `kind:gap` to file, since the app cannot fix it without a workaround.

**How to apply:** on every port that claims with `updateAll` (#313's
`lastDigestAt`, #310's newsletter send), list each `save` of the same
model and ask whether its copy can predate the claim.

**Resolved (2026-12-12):** filed as #366 and fixed by #374
(`static var readonlyFields`, ADR 0061, amending ADR 0026 decision 7);
prose-swift#26 marks `Post.subscribersNotifiedAt` readonly and
prose-swift#24 marks Newsletter's send-claimed fields readonly. The
check is now: is every field an `updateAll` claim writes listed in the
model's `readonlyFields`?

**A Rails data migration is behaviour to port.** `create_mailing_lists`
puts every subscriber and post on a default list and stamps published
posts as already mailed. The port stamped the seeds (`DevData`) but not
`ProseImporter`, and stored documents written before the change have no
`emailFrequency`, so `\.emailFrequency == .immediate` does not match
them. Read `prose-rails/db/migrate/*<feature>*` for `execute` blocks on
every port.

Other checks that were quick here:
- The newsletter criterion was declared out of scope by the caller
  (`TODO(#310)`); grade it not met, known, never Blocking.
- Preferences form: Rails' hidden `""` array element became a separate
  hidden `mailingLists=1` marker; ids sent without it are ignored.
- The M3 ledger box for the port (`docs/issues/m3/README.md`) is ticked
  in a cumulus commit, which did not exist yet at review time.

Related: [[cumulus-port-page-probes]], [[cumulus-update-all-batches-probes]],
[[cumulus-deliver-later-probes]].
