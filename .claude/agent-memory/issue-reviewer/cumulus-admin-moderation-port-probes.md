---
name: cumulus-admin-moderation-port-probes
description: How the #401 admin comment moderation port (prose-swift branch issue-401-moderation, commit afaa456) was reviewed, no Blocking — the button-label vacuity trap, hand-built form posts leaving the rendered forms unpinned, Rails Boolean cast case facts, and the merge-tree check against a parallel port
metadata:
  type: project
---

#401 (2026-12-15): no Blocking, static review plus one suite run (11 tests,
5 s, private Mongo on 27025). About ten minutes.

**Why:** later admin list screens with per-row `button_to` forms (loves,
webhooks, API keys) will be tested the same way and have the same holes.

**How to apply:**

- **A button-label `contains` can be satisfied by a tab label.**
  `page.body.contains("Approve")` is true on every page because the tab
  says "Approved". Check each bare-word assertion against the static
  chrome of the page before crediting it.
- **Tests that post hand-built fields do not pin the rendered forms.** The
  suite sent `("approved", "true")` itself, so swapping the template's
  `@if approved` arms, or the hidden `approved` values, survives. Ask for
  the row's form to be read out of the page (`RenderedForm`, or a
  substring pinned inside `id="admin_comment_<hex>"`) on every such port.
- **Rails `ActiveModel::Type::Boolean` is case-sensitive**: only `f/F`,
  `false/FALSE`, `off/OFF`, `0` are false; `False` and `Off` are true. A
  port that lowercases differs (fails toward reject, a Nit). The file is
  under the mise Ruby gems; grep `FALSE_VALUES`.
- **Parallel ports**: `git merge-tree --write-tree --name-only HEAD
  <other-branch>` printed only a tree hash for #400 loves, so
  `routes.swift` and the "only the posts routes write" list in
  `AdminPostsTests.swift` merge cleanly (different lines). That list is
  ordered by route table, so both branches must be rerun together after
  the second merge.
- **Approved deviation with no pending count**: documented in the commit
  message, `AdminLayoutTests` and `AdminIcon`, but the issue's AC 5 text
  was not amended and no PR existed yet. Ask for the AC edit or an issue
  comment; this "decision only in the commit" gap recurs.
- Measured fine: `bodyHTML` is `SafeHTML` from `HTMLSanitizer.comment`;
  author and title go through `{ }`; the cascade deletes replies then the
  parent and the test keeps a sibling thread; the anonymous test takes
  its token from the sign-in page so the filter, not the token check,
  answers.

Related: [[cumulus-admin-posts-port-probes]],
[[cumulus-admin-layout-port-probes]], [[cumulus-rendered-form-probes]].
