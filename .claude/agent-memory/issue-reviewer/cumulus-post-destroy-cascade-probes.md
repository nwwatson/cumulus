---
name: cumulus-post-destroy-cascade-probes
description: Review of cumulus#422 (prose-swift branch post-delete-cleanup, Post.destroy cascading comments and loves) on 2026-12-15 — no Blocking; the "not ported" claim to grep, the wrong ADR citation that spreads by copy, and the unenforced reply-postID invariant
metadata:
  type: project
---

#422 (prose-swift `post-delete-cleanup`, one commit, 2026-12-15): no
Blocking. Read-only review, no build (a gate was running in the worktree).

**Why:** hand-written cascades will recur (Identity, Category, Tag, M5
children of Post), and the same three checks apply to each.

**How to apply:**

- **Grep every "X is not ported" claim in an issue's out-of-scope list.**
  #422 and the new doc comment said `attributed_subscribers` (Rails
  `dependent: :nullify` on `source_post_id`) is not ported, but
  `Subscriber.sourcePostID` is stored by `SubscriptionsController`. Nothing
  reads it yet (cumulus#307), so a Should Fix, not Blocking. Run
  `grep -rni "<foreign key camelCase>" app` for each Rails `has_many` on
  the destroyed model before accepting the list.
- **"cumulus ADR 0040 §8" for "deletes cascade nothing" is wrong.** ADR
  0040 is the queue; its §8 is "enqueue with an explicit call". The
  no-cascade rule is ADR 0026 decision 1 (`delete(on:)` bullet); "no bulk
  delete" is ADR 0046 §5. The wrong citation started in
  `Comment+Moderation.swift` and was copied into `Post+Destroy.swift` and
  into the review brief. Resolve every ADR citation by opening the heading.
- **A reply's `postID` equal to its parent's is not enforced.** `Comment`
  validates only one-level nesting. Today only seeds and a test helper make
  replies (the controller does not read `parent_comment_id`, TODO(M5)), so
  a by-`postID` sweep is complete. When M5 ports replies or ActivityPub,
  check that the create path takes `postID` from the parent or validates it.
- **Post-first ordering** matches `Comment.destroyWithReplies` and
  `MailingList.destroy`; its cost is that a failure after the first delete
  leaves children no admin action can reach again. Report as a note, since
  the repo chose this order three times.
- Sibling `destroy(on:)` shapes differ on purpose: Segment and MailingList
  return `Bool` (refusal), Newsletter and SubscriberLabel return nothing.

Related: [[cumulus-admin-posts-port-probes]], [[cumulus-mailing-list-port-probes]],
[[cumulus-doc-contract-review]].
