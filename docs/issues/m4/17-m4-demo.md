---
title: "M4 demo: comments and loves without full page loads, and a version restore, production-shaped"
labels: [complexity:medium, area:port, kind:chore]
depends_on: [09-port-post-versions-and-restore, 10-port-subscribe-form-turbo-stream, 11-port-comments, 12-port-loves, 13-port-admin-comment-moderation, 15-port-fragment-caching, 16-port-autosave]
---
## Milestone & why now
M4. PRD §5: "*Accept: comment/love flows work without full page loads;
version restore works.*" As #127, #219 and #314 did, the demo runs from
the built image with `docker compose`, not from `cumulus dev`.

## App-developer API
None. The deliverable is a demo script and its transcript under
`docs/demos/m4/`.

## Rails analogue / deliberate divergence
None.

## Acceptance Criteria
- [ ] `docker compose up -d --wait` brings app and Mongo up healthy from
      a clean volume with seeds.
- [ ] **"Without full page loads" is shown, not asserted.** In a real
      browser, a `window.__marker = Math.random()` value set before each
      action is still the same after it, and the network log shows one
      `fetch` answered `text/vnd.turbo-stream.html` and no document
      navigation. Do this for:
      - post a comment;
      - edit it;
      - delete it;
      - love a post;
      - unlove it;
      - subscribe from the post page.
      Record each in the transcript.
- [ ] Autosave: a new post autosaves after 3 s, its URL changes to the
      edit URL, and a burst of autosaves creates at most one version.
- [ ] In the admin, a comment is rejected and disappears from the post
      page, and another is deleted.
- [ ] A post is edited three times, more than 5 minutes apart or with
      "Save version". The versions list shows them. The diff renders.
      Restore brings back the first title and body, and the public page
      shows them.
- [ ] Love count consistency: love the post, then save an admin edit
      opened before the love. The count is kept.
- [ ] If fragment caching was built: the transcript shows a cache
      document for a post card, and an edit replacing it.
- [ ] `bin/check` passes in cumulus and `swift test` passes in
      prose-swift. Both are stated in the PR body.
- [ ] Every fault found is filed as a `kind:gap` and added to the M4
      ledger, and the demo is re-run after each fix.
- [ ] The ledger's demo box is ticked, and epic #21 is ticked and
      closed, in the same PR.

## Tests
A scripted, recorded manual run. Faults become issues with their own
tests.

## Out of scope
- Comment replies and the reply-notification mail (moved to M5).
- Load or concurrency beyond the love-count check.
