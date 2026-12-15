# Review: issue #397 — PRs #411 (cumulus) and nwwatson/prose-swift#29

Post versions: snapshot on save with a 5-minute cooldown, "Save version", inline pruning to 50, a line diff, and restore. The port is in prose-swift#29. The doc corrections (ADR 0040, PRD §4.5) and the ledger tick are in #411.

**Verdict: approve.** There were no blocking findings. The four should-fix items and four of the nits were fixed before merge (see "Resolution").

What the reviewer ran:
- **Diff base:** `origin/master...HEAD` in both repos; every changed file was read in full, against the Rails source.
- **Targeted suites, passed:** `swift test --filter "PostVersionsTests|LineDiffTests"` (17 tests), run in a scratch clone of the port checkout.
- **Probes in the clone:**
  - 12 simultaneous creates;
  - 50 existing versions plus 5 simultaneous creates;
  - LineDiff with CRLF, empty, repeated, swapped and all-different lines, and 5000 × 5000 lines;
  - a restore that fails validation.
- **One mutant:** the retry disabled. The concurrency test failed 3 runs out of 3.
- **Not run:** the full `bin/check` in either repo. The author's runs are in the PR bodies.

## Acceptance Criteria
- [x] **`PostVersion` model with the unique `(postID, versionNumber)` index**: `app/models/PostVersion.swift`, registered in `configure.swift`.
- [ ] **`(postID, versionNumber desc)` index**: not declared. This is an accepted deviation (PR decision 5). Cumulus indexes are ascending, and the unique index serves the newest-first sort. Prose itself has no such index; it came from the issue text.
- [x] **Update creates a version outside the cooldown; both branches tested with an injected clock**: `cooldown()` at cooldown − 1 s and at exactly the cooldown, through `now:`. Over HTTP, a second save inside the cooldown and a refused save make none.
- [x] **"Save version" always creates one**: `saveVersionAlwaysCreates`.
- [x] **The 51st version leaves 50**: `prunesToFifty` asserts 51…2 and that another post's version is untouched.
- [x] **Concurrent creations do not reuse a number**: retry on `InsertFailed` code 11000, up to 5 attempts, then the error is thrown. `concurrentCreationsGetDistinctNumbers` is deterministic: 5 writers with 5 attempts each can lose at most 4 times.
- [x] **The index is newest first, show has a line diff, and both are layout-less inside `<turbo-frame id="version-detail">`**: `indexFragment` and `showFragment`.
- [x] **Restore goes through the normal save path**: POST with the form token and `data-turbo-confirm`. Sanitizer, `bodyPlain`, TOC, anchors and reading time are recomputed, and it redirects to edit with the notice. A POST without a token answers 422.
- [x] **The restore decision is recorded**: snapshot first, in PR decision 1 and in the doc comment on `Post.restore(_:by:on:)`.
- [x] **ADR 0040 and PRD §4.5 corrected**: in #411, with a dated note in the ADR.
- [x] **Seeds**: three versions on the featured post. The seeded line is updated in `SeedsTests` and `bin/demo-m1`.

## Should fix
1. **A failed version write could lose the new-post mail for good** (`AdminPostsController.update`). `createVersionIfNeeded` ran before `notifySubscribersIfNewlyPublished`. If the version insert threw after a publishing save, the post was stored as published and never mailed. Rails enqueues the mail in `after_commit`, before `create_version_if_needed!`.
2. **`LineDiff` read a CRLF text as one line,** because `"\r\n"` is one `Character`. An empty text was read as one blank line, which showed a phantom `-` line.
3. **The `PostVersion` index comment claimed Prose had a descending index.** It doesn't: `db/structure.sql` has only the unique `(post_id, version_number)`.
4. **The restore validation-failure branch had no test.** It worked when probed: 303 to edit, the alert shown, the post unchanged, and the snapshot kept, which is harmless.

## Nits
- **Retry exhaustion:** 12 simultaneous creates gave 5 or 6 versions, and the rest threw. This matches the doc comment and the "retries or reports" criterion. No test pins the exhausted path.
- **Restoring the oldest of 50 prunes the version being restored.** The restore still succeeds, but that version's page is a 404 afterwards.
- **"Version saved." is never shown,** because the layout-less frame consumes the flash. Prose behaves the same.
- **A version whose saver's identity is gone printed a dangling `· `.**
- **`deleteVersions` runs before `post.delete`,** so a failed post delete leaves the post without its history. Either order is defensible.
- **#411 says "Closes #397".** Merge prose-swift#29 first.
- **`docs/issues/m4/README.md` still called ADR 0040 and PRD §4.5 wrong** after #411 had corrected them.

## Probed and fine
- **Pruning under concurrency:** 50 existing versions plus 5 simultaneous creates left exactly 6…55. Deleting a document that is already gone does not throw.
- **Numbers after pruning:** never reused, because the newest version is never pruned.
- **LineDiff:** repeated lines, all-changed, swaps, trailing newlines and blank-line paragraphs were all correct. Hunks merge at 6 unchanged lines and split at 7, as `diff -U3` does. 5000 × 5000 different lines took 0.46 s.
- **Escaping and routing:** titles and diff lines are escaped. A malformed id, a missing post, and another post's version each answer 404.

## Resolution
Fixed before merge:
- **In prose-swift#29:**
  - The mail now runs before the version write, with a comment saying why.
  - `LineDiff` splits on any line break, and an empty text has no lines. The CRLF and empty-text tests were added and corrected.
  - The index comment is corrected.
  - `refusedRestore` was added.
  - The restore test asserts the reading time.
  - The `restore` doc comment notes the oldest-of-50 case.
  - The `· name` is printed only when there is a name.
- **In #411:** the M4 ledger sentence is updated.

Left as they are: the exhausted-retry test, the flash in the frame (Prose parity) and the delete order. Merge order: prose-swift#29, then #411.
