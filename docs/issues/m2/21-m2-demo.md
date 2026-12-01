---
title: "M2 demo: write and publish a post through the Swift admin, production-shaped"
labels: [complexity:medium, area:port, kind:chore]
depends_on: [16-risk-index-migrations-in-anger, 18-port-admin-auth, 19-port-admin-layout, 20-port-admin-posts-crud]
---
## Milestone & why now
M2's acceptance (PRD §5): *write and publish a post through the Swift
admin.* M1's demo (`docs/demos/m1/`) set the format: a transcript run
against the production image under compose.

## App-developer API
None. This is the demo script.

## Rails analogue / deliberate divergence
None.

## Acceptance Criteria
- [ ] `docs/demos/m2/README.md` records a run against the production
      Docker image (`swift:6.2-noble` build, compose with `mongo:8`),
      upgraded in place from the M1 demo's database. The upgrade is
      draft 16's probe. The run has these steps:
  1. setup or sign-in;
  2. create a draft;
  3. a validation failure (422 shown);
  4. fix and save;
  5. publish;
  6. the post is visible on `/`, on `/posts/<slug>`, in `/feed` and in
     `/sitemap.xml`, checked from inside the container as M1 did;
  7. unpublish, and the post is gone;
  8. sign out, and `/admin` redirects to login.
- [ ] Screenshots of the admin index, the form with errors, and the
      published post, saved under `docs/demos/m2/`.
- [ ] `bin/check` passes in cumulus. prose-swift's tests pass in a
      `swift:6.2-noble` container with Mongo running (state the
      skip counts).
- [ ] Every gap the demo hits is filed and linked from the M2 ledger.
- [ ] The M2 ledger and epic #19 are ticked.

## Tests
The demo transcript.

## Out of scope
- Real Prose content import (M5).
- Deploy polish.
