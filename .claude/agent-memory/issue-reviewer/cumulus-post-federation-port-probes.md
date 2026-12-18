---
name: cumulus-post-federation-port-probes
description: Review of #474 (prose-swift PR #73, ActivityPub post Create/Update/Delete fan-out) — no Blocking; the gated-post seoDescription fallback, sibling-branch merge-tree check, and what was verified by reading alone
metadata:
  type: project
---

#474 (prose-swift PR #73, head 1141097), reviewed 2026-12-18: no Blocking.
The checkout was read-only (no scratch tests), so everything was read plus
`gh`/`git` queries.

- **Gated-post "no body text" criteria hide a fallback.** `ActivityPub.Article`
  uses `post.seoDescription`, which falls back to the first 155 characters of
  `bodyPlain` when there is no meta description and no subtitle (Rails
  parity). A test whose fixture sets `metaDescription` never exercises it.
  **How to apply:** for any "gated content never leaves" criterion, trace the
  teaser's source to its last fallback and check the fixture leaves the
  earlier ones empty. Grade non-blocking when the site's public page already
  shows as much (the 300-character teaser) and the PR body says so.
- **"Master has moved" in a request may be wrong.** `git ls-remote origin
  master` showed the base unchanged; the real overlap was with open sibling
  branches. `git merge-tree --write-tree HEAD origin/<sibling>` per open PR
  finds it (here #464 moved the API post writes into `ApiV1+Operations.swift`).
- Rails compares `body_plain`, not the HTML, for "body changed", so a
  formatting-only edit sending no Update is parity, not a finding.
- Plan-asked comments on a framework gap issue (#515 here) tend not to be
  written; check with `gh issue view --json body,comments`.
- A status flip saved before its side-effect calls (mail, webhook, federate)
  loses the later ones if an earlier one throws, since the retry no longer
  finds the row. Inherited pattern in `PublishScheduledPostsJob`.

Related: [[cumulus-activitypub-port-probes]], [[cumulus-review-workflow]].
