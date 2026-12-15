---
name: cumulus-post-versions-port-probes
description: How the #397 post versions port (prose-swift PR #29 + cumulus PR #411) was reviewed, no Blocking — APFS-clone scratch copy with a cumulus symlink, the CRLF grapheme trap in line splitting, issue ACs that misdescribe Prose's schema, write-then-side-effect ordering in admin update
metadata:
  type: project
---

#397 (2026-12-15): no Blocking, four Should Fix. About 20 minutes; one cold
build of the scratch clone (~5 min), one probe suite, one mutant.

**Why:** later M4 ports (comments, loves) add more app-side helpers,
more "after a successful update, also do X" lines, and more issue drafts
that describe Prose from memory.

**How to apply:**

- **Read-only probe recipe for a prose-swift PR under a "do not edit"
  rule:** `cp -cR` the checkout to `<scratchpad>/w/prose` (APFS clone, 8 s
  with a 2.3 GB `.build`) and `ln -s <cumulus> <scratchpad>/w/cumulus` so
  `../cumulus` resolves. The copied `.build` does not save the build; the
  path change rebuilds everything. Add `Tests/AppTests/ZZProbeTests.swift`
  there, `swift test --filter ZZProbe`, mutate sources there, then
  `rm -rf` the clone. The real checkout stays clean.
- **`String.split(separator: "\n")` does not split CRLF text.** `"\r\n"`
  is one `Character`, so `"a\r\nb"` is one line. Any app helper that
  splits lines this way (here `LineDiff`) shows a CRLF text as a single
  changed line. Probe it whenever a port splits text into lines; the fix
  is `split(whereSeparator: \.isNewline)`. Also probe `""` (splits to
  `[""]`, one phantom blank line).
- **Check the issue's description of Prose against `db/structure.sql`.**
  #397's AC asked for a `(postID, versionNumber desc)` index "as Prose
  has"; Prose has no such index (only the unique ascending one plus
  `post_id` and `user_id`). The port rightly skipped it but its doc
  comment repeated the false claim.
- **Order of side effects after a save in `Admin.PostsController.update`
  matters.** `notifySubscribersIfNewlyPublished(from: previous…)` only
  fires on the request that changes the status, so anything that can
  throw placed before it (here `createVersionIfNeeded`) can lose the
  mailing for good. Rails runs the notification in `after_commit`,
  before controller-level calls. Check each new line added there.
- **Bounded retry on a unique index:** with N attempts, exactly N
  concurrent writers always succeed (each loss means another writer's
  success); 12 writers gave 5 or 6 successes and the rest threw
  `InsertFailed`. A test that spawns `attempts` tasks is deterministic,
  not lucky. The no-retry mutant (`attempt < 1`) failed 3/3.
- **Measured fine, no need to repeat:** `Model.delete` on a missing
  document does not throw, so concurrent prunes are safe (50 + 5
  concurrent creates left exactly 50); the flash cookie is consumed by
  the next request even when a layout-less frame does not print it;
  `CollectionDifference` on 5000 x 5000 all-different lines took 0.46 s;
  template interpolation escapes diff lines and titles; a malformed
  ObjectID path segment is 404.
- A cumulus docs PR that says "Closes #N" while the port PR is unmerged
  closes the issue early; say which to merge first.

Related: [[cumulus-admin-posts-port-probes]], [[cumulus-routes-dsl-probes]],
[[cumulus-doc-contract-review]], [[cumulus-update-all-batches-probes]].
