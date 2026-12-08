# M2 demo: write and publish a post through the Swift admin, production-shaped

The walkthrough of epic [#19](https://github.com/nwwatson/cumulus/issues/19)'s
acceptance line, from a fresh clone to `demo: ok`. [`demo`](demo) (beside
this file) performs the run with `curl` and a cookie jar;
[`transcript.txt`](transcript.txt) is its standard output, unedited, from a
real run. This page quotes no timings. Where this file and the transcript
disagree, the transcript is right.

## What this proves

Epic #19's acceptance line:

> An author signs in to the admin, writes a post, and publishes it.

Run against prose-swift's **production image** (the `swift:6.2-noble` build
stage, compose with `mongo:8`), on a database the **M1** image created and
seeded and the **M2** image then **upgraded in place** (the path
[`index-migrations/`](index-migrations/README.md) established: the M2 start
creates `users.email_1` and `sessions.token_1`, and `db prepare --check`
then says `nothing to do`). Eight steps: set up the first admin, create a
draft, hit a validation failure (422), fix and save, publish, see the post on
`/`, `/posts/<slug>`, `/feed` and `/sitemap.xml`, unpublish it and see it
gone, sign out and see `/admin` redirect to sign-in.

"From inside the container" means what the M1 demo means: the pages are
**served by the app running in the container** and requested from the host
on the published port (here `127.0.0.1:8219`). The runtime image carries no
`curl`.

**The content is still seed data plus one post written through the admin.**
The M1 seed (fourteen posts, four categories, nine tags, four identities,
two pages, one site-settings document) is untouched; the one new post is the
demo's.

## Versions

The pins belong to these commits; a later prose-swift changes the admin and
the script's expected strings.

| | prose-swift | cumulus | image |
|---|---|---|---|
| M1 | `6945fce` | `d3bd1d0` | `cumulus-219-m1` |
| M2 | `3bed45b` | `d09d063` | `cumulus-219-m2` |

## Prerequisites

- Docker with `docker compose` (v2.24 or newer, for `ports: !override`).
- `curl` 7.79 or newer: the production cookies are `Secure` and named
  `__Host-…`, and curl keeps and returns them over plain `http://localhost`
  only from 7.79. An older curl makes setup's POST answer 422.
- `xmllint`, `openssl`, `git`, `tar`.
- Read access to prose-swift, or a local clone named in `PROSE_REPO` (the
  default is the SSH URL; the repository is private). The clone must hold
  both prose-swift commits above.
- Port 8219 free (or set `DEMO_PORT`).
- About ten minutes with a cold build cache; the two images compile inside
  `docker build`.

## Steps

### 1. Run the demo

**Run:**

```
PROSE_REPO=~/Projects/full-stack-vapor/prose-swift docs/demos/m2/demo > /tmp/m2-transcript.txt
```

Nothing builds or writes inside a checkout: the script clones prose-swift
and `git archive`s both repositories into scratch copies, and compiles only
inside `docker build`. Knobs are listed at the top of the script; each is
printed in the header.

**Expect,** in order (compare with [`transcript.txt`](transcript.txt)):

1. A header: UTC date, host, Docker and curl versions, the four commits.
2. `docker build`: both images, and the M2 image's size. (In the recorded
   run the layers came from the build cache left by a first run, so its
   build times are small; a cold build of the M2 image took several minutes.)
3. **M1: deploy and seed.** The M1 start prints `created 10 indexes`;
   `App db seed --allow-production` prints `seeded: posts 14, categories 4,
   tags 9, identities 4, pages 2, site_settings 1`; ten live indexes.
4. **M2: upgrade in place.** The same compose project, the same `mongo-data`
   volume, the new image: `create users.email_1`, `create sessions.token_1`,
   `created 2 indexes`, `Server started`; `/up` 200; `db prepare --check`
   prints `nothing to do`, exit 0; twelve live indexes; and the M1-written
   documents render under the M2 code (`/`, a post, `/feed`, `/sitemap.xml`,
   all 200). This is the positive control: the script stops here if the
   upgrade did not happen.
5. The eight steps below, then one extra sign-in, then `demo: ok`.

Cookie values never reach the transcript: each `Set-Cookie` shows its name
and attributes with the value replaced by `<signed>`, and the form token and
passwords print as `<token>` and `<password>`.

**Failure looks like:** `FAIL [<step>]: <what>` on stderr, followed by the
app container's logs. The usual ones:

- `error: something is already listening on port 8219` — set `DEMO_PORT`.
- `FAIL [docker build]` — the build failed; the last 40 lines of the log
  precede it.
- `FAIL [M2 upgrade]: the M2 start did not print 'created 2 indexes'` — the
  database was not the M1 one; nothing after this is meaningful.
- `answered 422, expected 303` on setup or sign-in — the form token was not
  accepted; check the curl version.

### 2. The eight steps

Statuses and strings below are the script's assertions.

1. **Setup.** `GET /admin` is 303 to `/admin/setup/new` (a production seed
   writes no users). The setup page is 200 (`<title>Setup — Prose</title>`);
   `POST /admin/setup` is 303 to `/admin` with `__Host-session_token`,
   `__Host-form_token` and `__Host-flash` cookies; `/admin` then shows
   `Welcome to Prose! Your admin account has been created.` and `Welcome
   back, Demo Admin.`; `GET /admin/setup/new` is 303 to `/admin` (setup is
   closed).
2. **Create a draft.** `POST /admin/posts` with the title `Shipping the M2
   demo` and `status=draft` is 303 to `/admin/posts/shipping-the-m2-demo/edit`
   (the slug is derived); the edit page shows `Post created.`; the draft
   filter lists the post, and the demo post's own table row (printed in the
   transcript) carries the `Draft` badge, so the seed's own draft cannot
   satisfy the check; the anonymous `GET
   /posts/shipping-the-m2-demo` is **404**.
3. **A validation failure.** The same edit form posted with the title
   cleared (`_method=patch`) is **422**, with `1 error prevented this post
   from being saved:` and `Title can&#39;t be blank`. Both strings are
   asserted, so this 422 cannot be the form-token rejection page. The edit
   page afterwards still holds `Shipping the M2 demo`: nothing was written.
4. **Fix and save.** Posted again with the title back and a new subtitle and
   second paragraph: 303 to the edit page, `Post updated.`, the new subtitle.
5. **Publish.** `status=published`, `publishedAt` empty: 303, `Post
   updated.`, and the form's `publishedAt` input now holds a value (the
   transcript prints it; `beforeSave` stamped it).
6. **Visible.** Anonymously: `/` (200, `text/html`) lists the title;
   `/posts/shipping-the-m2-demo` is 200 with `<title>Shipping the M2 demo —
   Prose</title>` and `Second paragraph.`; `/feed` (`application/rss+xml`)
   and `/sitemap.xml` (`application/xml`) contain the post's URL and both pass
   `xmllint --noout`.
7. **Unpublish.** `status=draft` with the `publishedAt` kept: 303, `Post
   updated.`. Then `/` has no title, `/posts/shipping-the-m2-demo` is **404**,
   and `/feed` and `/sitemap.xml` are 200 without the slug. Each of those three
   responses still contains the seeded post `a-tour-of-the-document-mapper`
   (a positive control: the pages rendered, they are not just empty). The
   admin index still lists the post.
8. **Sign out.** `POST /admin/session` with `_method=delete` is 303 to
   `/admin/session/new`, and the `__Host-session_token` `Set-Cookie` carries
   `Max-Age=0`; the sign-in page
   shows `Signed out successfully.`; `GET /admin` is 303 to
   `/admin/session/new`; the sign-in page then shows `Please sign in to
   continue.`
9. **Extra: sign in** (beyond the criteria). A wrong password is 422 with
   `Invalid email or password.`; the right one is 303 to `/admin`, which
   shows `Signed in successfully.`

Things the transcript shows that are worth knowing:

- Each POST uses the form token from the most recent page fetched: setup,
  sign-in and sign-out each reset it.
- A draft or unknown public URL answers 404 with `application/json`, not an
  HTML page (the same as M1's 404 rows).

## Screenshots

The three images come from a second, held run of the same script
(`DEMO_HOLD=1`, which passed through to `demo: ok` the same way), with the
browser opened once the transcript ended. The browser session signed in, cleared the
title and saved, then restored it and published. The browser is the Claude
desktop app's built-in browser (Chromium) over plain `http://localhost:8219`.
It accepted the production `Secure` `__Host-` cookies over plain http, so
Chromium can sign in to the production image on localhost. Safari may refuse
`Secure` cookies over plain http and was not tried. Its viewport was 1280×900, and the
images are scaled to 800×562. The sidebar and "Sign out" exist only from
Tailwind's `lg` breakpoint; #251 is the mobile sidebar. The public page
follows the browser's dark colour scheme.

![The admin posts index, which lists 15 posts (fourteen seeded and the demo post as a draft); the image shows the first eleven](admin-index.png)

![The post form after a failed save: the error box above the form, answered 422 and rendered by Turbo](form-errors.png)

![The published post at /posts/shipping-the-m2-demo](published-post.png)

## Linux tests

prose-swift's tests in a `swift:6.2-noble` container with a real `mongo:8`
(commands, digests and summary lines in [`linux-tests.txt`](linux-tests.txt),
a curated record, not raw output):
`swift build --build-tests` then `swift test --skip-build`, both sources
`git archive`d into the container. **284 tests in 30 suites, 0 skipped.** On
the fresh archive one test fails (2 issues), `PagesControllerTests`' catch-all
matrix, because it requests `/assets/tailwind.css` and that file
(`app/assets/builds/tailwind.css`) is git-ignored; with the production image's
stylesheet (taken from the `cumulus-219-m2` image an earlier demo run built; to
repeat it, keep the image with `DEMO_REUSE_IMAGES=1`, since a plain run
removes its images on exit)
copied into place, **284 passed, 0 failed, 0 skipped**. "Tests
pass" therefore rests on that stylesheet, and the failure is a filed gap.

cumulus's own `bin/check` (format lint, build, test) on this branch: **Gate passed**. That is 1,421 tests in 9 runs, 0 failed and 4 skipped, all four opt-in: the three nested generator builds (`CUMULUS_GENERATOR_BUILD=1`; this change touches no generator) and the sanitizer's Prose-export check (`CUMULUS_PROSE_EXPORT_DIR`). The Mongo-backed suites ran against a local MongoDB.

## Gaps found

- #261: a fresh clone of prose-swift fails `swift test` until Tailwind has
  built `app/assets/builds/tailwind.css`. It also covers the build's one
  compiler warning in the same test file (`'#require' is redundant`,
  `PagesControllerTests.swift:198`).
- #262: an unpublished or unknown public URL answers 404 with
  `application/json`, not an HTML page (`needs-adr`).

## Not in M2

Autosave, the Lexxy editor (#255), tags, visibility, the featured image,
scheduling, the mobile sidebar (#251), real Prose content (M5), deploy polish
(M5), host authorisation (#195), and the delete step (pinned by
`AdminPostsTests`).

## Throwaway credentials

The admin's password is generated per run and never printed to the
transcript. The database and `SECRET_KEY_BASE` are destroyed on exit, and the
app is bound to `127.0.0.1`. With `DEMO_HOLD=1` the password goes to stderr
only, and the stack stays up until the printed `touch` command is run.
