---
title: "M1 demo: import the real Prose content and serve it read-only from the production-shaped deployment"
labels: [complexity:medium, area:port, area:docs, kind:chore]
depends_on: [19-production-deploy-template, 22-port-sqlite-importer, 24-port-posts-index-and-show, 25-port-authors-categories-tags-pages, 26-port-feed-sitemap-robots]
---
## Milestone & why now
M1's acceptance line, executed: "prose-swift serves the real blog content
read-only in production-shaped deployment." PLAN.md: every milestone ends
with a running artifact and a demo script; M0 shipped `bin/demo-m0` (#27)
and the pattern (a script that greps the CLI's own output contract, a
walkthrough in `docs/`). Same shape, one level up: this one runs against
the real export, in Docker, and diffs the Swift site against the Rails
site.

## App-developer API
```bash
# in prose-swift
bin/demo-m1 /path/to/prose-export        # from `bin/rails prose:export` on the live Rails DB (22)
#   1. docker compose build && up -d (19)
#   2. prose import (22) into the compose mongo
#   3. curls: /, /?q=…, /posts/<real slug>, /authors, /authors/<handle>, /categories/<slug>, /tags/<slug>,
#      /<page slug>, /feed, /sitemap, /robots, /up — asserts status + content type + a title string per page
#   4. parity: for N sampled post slugs, fetch the same path from the Rails site (PROSE_RAILS_URL)
#      and compare <title>, meta description, canonical, and JSON-LD `headline`
#   5. prints the image size, cold start time, and the per-page response times
```

## Rails analogue / deliberate divergence
None — a milestone ritual, not a feature.

## Acceptance Criteria
- [ ] `bin/demo-m1` exits 0 against the real export on this machine with
      Docker, and its transcript is committed under `docs/demos/m1/`
      (secrets redacted) with the date, toolchain, image size, and the
      parity sample.
- [ ] Every public route from draft 11's table returns the expected status
      and content type from inside the container.
- [ ] Parity: for the ten most recent posts, `<title>`, meta description,
      canonical URL and JSON-LD headline match the Rails site exactly;
      any deliberate divergence (dates, snippets) is listed in the
      transcript with its draft number.
- [ ] `docs/demos/m1/README.md` is a walkthrough a reader can follow cold,
      and names what is *not* in M1 (comments, loves, subscribe, admin,
      view tracking, image variants) so nobody demos an absence as a bug.
- [ ] `docs/issues/m1/README.md`'s Progress checklist is fully ticked
      through this box, epic #18 is closed in the same PR, and M2
      (`/expand-milestone M2`) is the next box.

## Tests
The script is the test. Not part of `bin/check` (it needs Docker and the
export).

## Out of scope
Deploying to a public host (the user's call; the script works against
any `PROSE_RAILS_URL` and any Docker host). DNS cutover — that is M5's
"Rails Prose can be turned off".
