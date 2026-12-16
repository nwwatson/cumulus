---
name: cumulus-post-ownership-port-probes
description: How the #483 writers-own-posts port (prose-swift PR #42) was reviewed, no Blocking — one all-sites mutant gives per-site kills, a dead private Mongo makes a mutant run pass by skipping, "sibling issues cite this one" claims need a gh check
metadata:
  type: project
---

#483 (2026-12-16): no Blocking, three Should Fix. `Post.editable(by:)` in
prose-swift, eight lookups in two admin controllers, 13 request tests.

**Why:** #463 (REST API), #464 (MCP), #456, #450, #466 and #467 all have to
call the same scope; their reviews should check the lookup and reuse this
recipe.

**How to apply:**

- **One mutant build can prove every site.** When each refusal test sends
  its refused request to exactly one lookup, put all the lookups back at
  once and read the list of failing tests: one name per site. Here nine
  tests failed for eight sites plus autosave, in one build, instead of
  eight builds. Check the one-test-one-site property first by reading the
  tests.
- **A mutant run that passes may have skipped.** The private Mongo
  container for the task (`mongo-<issue>`, port 27022) was OOM-killed
  during the review; the suites skipped with "MongoDB unreachable" and
  `swift test` exited 0 with "76 tests passed after 0.001 seconds". Always
  grep the log for `skipped` and look at the run time. Do not restart a
  container you did not make: start a throwaway
  `docker run -d --rm --name review-<n>-mongo -p <free port>:27017 mongo:8`
  and remove it afterwards.
- **"The other issues cite this one" is a claim to check with `gh`.** The
  AC said each M5 page issue adds the ownership criterion. `gh issue view
  <n> --json body,comments` piped to grep for the issue number and the
  scope's name showed two of six did. The PR body claimed all. Grade it
  Should Fix against the tracker, not Blocking against the code.
- **An AC with nothing to act on** ("tab counts" when the page has no
  counts in either Prose or the port) is graded "nothing to act on" once
  the view and the Rails template are both checked, as long as the PR body
  says so.
- **Measured fine, no need to repeat:** `post.version(_:on:)` filters by
  `postID`, so a writer cannot reach another post's version through their
  own slug; the lookup runs before form decoding, so a refusal is 404 and
  not 422; the author filter survives `.text(_:)` search.
- Still open after this PR: the admin dashboard's recent-posts list
  (`DashboardController`) is unscoped and links to edit pages a writer
  cannot open. No issue was filed on 2026-12-16; check #456.

Related: [[cumulus-admin-posts-port-probes]],
[[cumulus-post-versions-port-probes]], [[cumulus-auth-port-probes]],
[[cumulus-review-workflow]].
