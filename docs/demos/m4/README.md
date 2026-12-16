# M4 demo: comments and loves without full page loads, and a version restore, production-shaped

The walkthrough of epic [#21](https://github.com/nwwatson/cumulus/issues/21)'s
acceptance line, run by [#404](https://github.com/nwwatson/cumulus/issues/404).
[`transcript.txt`](transcript.txt) is the record of one real run on
2026-12-16. Where this file and the transcript disagree, the transcript is
right.

The run has two halves:

- [`demo`](demo), a shell script, builds the production image, deploys it
  with `docker compose` from a clean volume, seeds it, creates the admin, and
  prints MongoDB and log evidence on request (`demo up`, `demo mongo <js>`,
  `demo logs <since>`, `demo down`).
- The browser half cannot be scripted from a shell. "Without full page loads"
  has to be shown in a real browser. It ran in the Claude desktop app's
  built-in browser (Chromium) against the compose app on
  `http://localhost:8404`. [`browser.js`](browser.js) holds the two snippets
  run around each action.

## What this proves

Epic #21's acceptance line (PRD §5):

> Comment and love flows work without full page loads; version restore works.

| Criterion (#404) | Result | Transcript |
| --- | --- | --- |
| `docker compose up -d --wait` brings app and Mongo up healthy from a clean volume with seeds | **pass**. 0 volumes before; both `Healthy`, exit 0; `db seed --allow-production` wrote 14 posts, 4 comments, 2 loves and 3 versions | steps 1–3 |
| Comment post, without a page load | **pass** | B1 |
| Comment edit, without a page load | **pass** | B2 |
| Comment delete, without a page load | **pass** | B3 |
| Love, without a page load | **pass**; count 2 → 3 | B4 |
| Unlove, without a page load | **pass**; count 3 → 2 | B6 |
| Subscribe from the post page, without a page load | **pass**; the frame reads "Check your email for a sign-in link." | B10 |
| Autosave after 3 s; the URL becomes the edit URL; a burst makes at most one version | **pass**. The create went out 3006 ms after the last keystroke, and the address bar became `/admin/posts/autosave-demo-post/edit` with no navigation. Three PATCHes, each sent 3001–3003 ms after its last keystroke, left **1** version | B7 |
| Admin rejects one comment (gone from the post page) and deletes another | **pass** | B9 |
| Three edits with "Save version"; the list shows them; the diff renders; restore brings back the first title and body on the public page | **pass**. v1–v3 are listed; v1's diff shows the title change and line changes; after restore the public page reads "Versions demo: first" and the first body | B8 |
| Love count kept when an admin edit opened before the love is saved | **pass**. `lovesCount: 3; loves documents: 3` after both the autosave PATCH and the Save from the stale form | B4, B5 |
| Fragment cache document and its replacement | **not run**: fragment caching was not built (ADR 0068; #395, #396 and #402 closed as not planned) | step 5 |

### How "without full page loads" is shown

Each of the six actions is bracketed by the two snippets in `browser.js`:

- **ARM** sets `window.__marker = Math.random()` and keeps a copy in
  `sessionStorage`, which a page load would not erase. It then wraps
  `window.fetch` to record each request's method, path, status,
  `Content-Type` and `Accept`.
- **CHECK** compares the marker with the copy and counts the document's
  navigation entries. It also lists the fetches made since ARM and the
  resource timing entries started by `fetch`.

A full page load would leave `window.__marker` undefined, record no fetch, and
reset the navigation entry. Each of the six actions reports these four
things:

- `markerKept: true`;
- `navigationEntries: 1`, of type `navigate` (the page's own load);
- exactly one fetch: a `POST` sent with
  `Accept: text/vnd.turbo-stream.html, text/html, application/xhtml+xml` and
  answered `200 text/vnd.turbo-stream.html; charset=utf-8`;
- the same URL before and after.

The browser's own network log, read separately, shows that POST as its last
entry, with no document request after it.

The edit, the delete and the unlove send `POST` with `_method=patch` or
`_method=delete`, as Rails' `button_to` does. The app log shows them as
`POST`.

## Versions

| What | Value |
| --- | --- |
| prose-swift | `47ead56` (2026-12-15, Merge pull request #35, issue-401-moderation); it includes #397–#403 |
| cumulus | `3881fff` (2026-12-15, Merge pull request #421) |
| Docker server / compose | 29.8.2 (linux/arm64) / 5.6.0 |
| Host | Darwin arm64 |
| Image | `cumulus-404-m4`, 422000367 bytes |
| Tailwind | v4.1.18, downloaded and checked inside the image build (`tailwind-b5bea14df29d1f07.css`, 131578 bytes). Pages are styled. |
| Browser | the Claude desktop app's built-in browser, Chrome/156 |
| App | `127.0.0.1:8404`, `APP_URL` `http://localhost:8404`, log level `info` (override) |

**Tailwind.** The host has only a Tailwind v3 binary, so `cumulus dev`
pages are unstyled here, as the #399–#401 browser checks recorded. The
production image does not use the host's binary. Its Dockerfile downloads
Tailwind v4.1.18 and checks its checksum, and `App assets build` ran it
(`tailwind: built app/assets/builds/tailwind.css` in the build log). The demo
pages are styled; [`version-diff.jpg`](version-diff.jpg) shows one.

## How to run

```sh
DEMO_STATE=/some/dir/outside/both/repos docs/demos/m4/demo up > up.txt
```

`up` builds the image (about 4 minutes cold) and deploys it. It seeds the
database, creates the admin `demo-admin@example.com` with a generated
password, and leaves the stack running. The password is in
`$DEMO_STATE/admin-password` (mode 600), for the browser sign-in; it is never
printed. Then:

1. Sign in at `/admin/session/new`. Open
   `/posts/welcome-to-the-swift-port` in tab A.
2. For each action, paste ARM into the console, act, paste CHECK, and read the
   network panel. Act in the **front** tab (see the second finding below).
3. Use `demo mongo '<js>'` and `demo logs <since>` for the database and log
   evidence. The transcript has each query.
4. `demo down` removes the stack, its volumes, the image and `$DEMO_STATE`.

Knobs: `PROSE_REPO`, `PROSE_M4` (default `47ead56`), `CUMULUS_M4` (default
`3881fff`), `DEMO_PORT` (default 8404), `DEMO_REUSE_IMAGES=1`. `demo --help`
prints them.

### Secrets

Production refuses to boot without `SENDGRID_API_KEY` and `MAIL_FROM`
(prose-swift `configureMail`), and `compose.yaml` requires both, as well as
`SECRET_KEY_BASE`. The script generates `SECRET_KEY_BASE`, the admin password
and a placeholder SendGrid key (`SG.placeholder-<random>`), keeps them in
mode-600 files in `$DEMO_STATE`, and refuses to print output that contains
one. No real key was used, so no mail left the machine. The subscribe step's
confirmation mail failed at SendGrid with a 401, as expected; the transcript
shows the job's `lastError`. A grep of the transcript for the run's password,
for `SG.placeholder` and for any 64-hex string found nothing.

## Gaps found

**No fault in Cumulus or in prose-swift.** No `kind:gap` issue was filed, so
the ledger gains no line.

Things that went wrong in the run, none of them in the app:

1. **Two faults in the demo script, fixed before the recorded run.**
   - The script's `umask 077` made the archived sources mode 700, and the
     image's `COPY` kept those modes. `db seed` then failed with "Permission
     denied" on `/app/db/seeds/uploads/` (the app runs as uid 1000). The
     sources are now extracted under `umask 022`.
   - `compose.yaml` interpolates `SECRET_KEY_BASE`, `SENDGRID_API_KEY` and
     `MAIL_FROM` on every command, so the first `demo down` failed silently.
     The `compose` wrapper now passes all three on every call, and `down`
     fails loudly.

   Both runs before the fixes were torn down. The recorded run started from
   0 volumes. Its `built in 5s` is a build-cache hit: the same sources had
   been built cold in 236 s minutes earlier.
2. **A background tab does not render Turbo visits.** In B9 the admin list
   stayed stale after the delete, with `aria-busy="true"` and Turbo's
   progress bar showing. The server had already answered the redirect's GET.
   Turbo renders on an animation frame, and a background tab does not run
   one. Brought to the front, the tab rendered "Comment deleted." at once.
   The same explains the stale versions frame in B8. This comes from the
   browser, not the app; the README's steps say to act in the front tab.
3. **One read raced Turbo.** B3's CHECK, read 1 s after the delete, still saw
   the row's old author line. A read seconds later found `[deleted]`, and
   the database had `deletedAt` set. The probe was early; the app was not
   wrong.
4. **A misplaced click.** The first click at the love button landed on the
   LinkedIn share link, because the screenshot's coordinate frame is scaled.
   It sent no request; the second click is the recorded love.

Behaviour worth knowing, as designed:

- The first Save of a post with no recent version snapshots it; this is
  the 5-minute cooldown. That is why edit 1 made v1 without "Save version".
- Restore snapshots the content it replaces (v4).
- An admin delete removes the comment document (`exists: false`). A reader's
  own delete is a soft delete (`[deleted]`, `deletedAt`).

## What is not in M4

- No fragment caching or cache store (ADR 0068).
- No comment replies or reply-notification mail (moved to M5); no WebSocket
  streams (M5).
- No real mail: the subscribe step proves the stream answer, not delivery.
  The M3 demo covers delivery.
- No load or concurrency beyond the love-count check.

## Tests

Both gates ran on 2026-12-16 against a private MongoDB (`mongo:7` on
`127.0.0.1:27027`, `CUMULUS_TEST_MONGO_URL`); the compose stack has its own.

- cumulus `bin/check` on this branch: **passed** (`Gate passed.`, 157 s,
  queue soak included).
- prose-swift `bin/check` at `47ead56` against `../cumulus` at `3881fff`:
  lint and build passed. The test step failed 1 of 537:
  `TaxonomyControllerTests` "a category lists every live post newest first",
  the known flake already filed as prose-swift #11 and #33 (`HTTP.base` is
  recomputed from `Date()` on each read, so a run crossing a second boundary
  fails). Re-run with `swift test --skip-build`: **537 tests in 49 suites
  passed**.
