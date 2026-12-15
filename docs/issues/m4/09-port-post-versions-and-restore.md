---
title: "Port: post versions — snapshot on save, history, diff, restore, prune to 50"
labels: [complexity:medium, area:port, kind:feature]
depends_on: [03-routes-nested-singular-and-member-under-nested]
---
## Milestone & why now
M4. The acceptance line includes "version restore works". The M2 ledger
fenced versions to M4.

Prose (`app/models/post_version.rb`, `post/versionable.rb`,
`admin/post_versions_controller.rb`) works like this:
- **`PostVersion`:** post, user, `version_number` (unique per post),
  title (required), subtitle, `content_html`, `body_plain`.
- **A version is created:**
  - after a successful admin update, by `create_version_if_needed!`.
    A 5-minute `VERSION_COOLDOWN` per post keeps autosave from flooding
    the history;
  - by a manual "Save version" (`PostVersionsController#create`).
- **Pruning is inline.** `create_version!` calls `prune_old_versions!`,
  keeping the newest 50. **`PrunePostVersionsJob` exists but is never
  enqueued**: there is no `perform_later` and it is not in `recurring.yml`.
  ADR 0040 and PRD §4.5 say the job "is enqueued per post", which is
  wrong. This issue corrects both and ports pruning inline, so no job is
  needed.
- **Restore** writes title, subtitle and content back, then redirects to
  edit. Prose does not snapshot before restoring, so the pre-restore
  state is lost unless the cooldown had passed. Keep parity or snapshot
  first; decide in the PR and record it.
- **Diff:** `diff_against_current` uses Diffy with 3 lines of context.
  There is no diff library in either graph. Swift's standard library
  `CollectionDifference` (`difference(from:)`) over lines is enough to
  render an inline +/- diff. It is app code, with no dependency.
- **UI:** index and show render with `layout: false` into
  `turbo_frame_tag "version-detail"`, lazy-loaded in the editor drawer
  (`_editor_panel.html.erb:136-145`). prose-swift's admin edit page (M2)
  has no drawer. The port puts a "Versions" section on the edit page
  with the same lazy `<turbo-frame>`. The full-screen editor layout
  stays fenced (see draft 16).

## App-developer API
App code. The routes come from draft 03:
```swift
static let versions = NestedResources(Admin.PostVersionsController.self, under: adminPosts,
    param: "versionID", index: …, show: …, create: …)
static let restoreVersion = Member(of: versions, post: "restore", Admin.PostVersionsController.restore)
```

## Rails analogue / deliberate divergence
This is a straight port. The divergences are the line diff from the
standard library instead of Diffy, and the versions UI on the edit page
instead of the editor drawer.

## Acceptance Criteria
- [ ] `PostVersion` model with indexes `(postID, versionNumber)` unique
      and `(postID, versionNumber desc)`.
- [ ] A successful admin update creates a version unless the last one
      is under 5 minutes old. Tests cover both branches with an
      injected clock.
- [ ] "Save version" always creates one.
- [ ] Creating the 51st version deletes the oldest, leaving 50. Test.
- [ ] Two concurrent version creations for one post do not reuse a
      `versionNumber`: the unique index refuses one and the code retries
      or reports it. Test.
- [ ] The index lists versions newest first. The show page shows a line
      diff against the current post. Both render without a layout inside
      `<turbo-frame id="version-detail">`.
- [ ] Restore (POST, form token, `data-turbo-confirm`) writes title,
      subtitle, body and `bodyPlain` back through the post's normal save
      path. The sanitizer and the derived fields (TOC, reading time) are
      recomputed. It redirects to edit with a notice. Test.
- [ ] The restore decision (snapshot first or parity) is written in the
      PR and the code comment.
- [ ] ADR 0040's and PRD §4.5's sentence about `prune_post_versions`
      being enqueued per post is corrected in this repo's PR.
- [ ] prose-swift seeds include a post with several versions.

## Tests
prose-swift `AppTests` against a real Mongo through `TestBrowser`. The
cumulus side gets a docs-only change.

## Out of scope
- Autosave (draft 16).
- Versions for pages or newsletters. Prose versions posts only.
- A `PrunePostVersionsJob`.
