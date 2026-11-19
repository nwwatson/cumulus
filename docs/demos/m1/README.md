# M1 demo: Prose, read-only, from the production-shaped deployment

The walkthrough of epic [#18](https://github.com/nwwatson/cumulus/issues/18)'s
acceptance line, from a fresh clone to `bin/demo-m1: ok`. `bin/demo-m1`
(in prose-swift) automates the Docker half; its full output from a real
run, with the date, toolchain, commits, image size and timings, is
[`transcript.txt`](transcript.txt). This page quotes no figures — read them
there.

## What this proves

Epic #18's acceptance line (PRD §5, rescoped in #193):

> prose-swift serves the seeded development content read-only in
> production-shaped deployment, every public route checked from inside the
> container.

**The content is seed data, not Prose's real content.** The Rails Prose
database has no content to export yet, so the data set is written in Swift
(`app/config/seeds.swift` and `app/seeds/` in prose-swift) and loaded with
`cumulus db seed` (ADR 0025). Three fictional authors, four categories,
nine tags, an About page and fourteen posts exercise every public page: a
featured hero, a full first page and a second one, a members-only post, a
table of contents, an inline image, a title full of `& < > " '`, a
scheduled post and a draft. The real import (#122's `App import`) and the
Rails parity check run at the M5 cutover.

"From inside the container" means the pages are **served by the app
running in the container** and requested from the host on the published
port, as cumulus's `bin/check-docker` does. The runtime image carries no
`curl`.

## Prerequisites

- Swift 6.2 or newer (Xcode 26+ on macOS) — for the local path and for
  `bin/check`; the image compiles inside `swift:6.2-noble`.
- Docker with `docker compose`, and a few GB of free disk for the build
  stage.
- `curl` and `xmllint` (both ship with macOS; `libxml2-utils` on Debian or
  Ubuntu).
- The two repositories as siblings, because prose-swift's `Package.swift`
  points at `../cumulus`:

  ```
  full-stack-vapor/
    cumulus/
    prose-swift/
  ```

- Port 8080 free (or set `PROSE_DEMO_PORT`).
- For the local path only: MongoDB on `localhost:27017`.

## Steps

### 1. Clone both repositories side by side

**Run:**

```
git clone git@github.com:nwwatson/cumulus.git
git clone git@github.com:nwwatson/prose-swift.git
cd prose-swift
```

**Expect:** two directories next to each other.

**Failure looks like:** later, `error: no cumulus checkout at ../cumulus`
from `bin/demo-m1`, or SwiftPM failing to resolve the `cumulus` package —
the checkouts are not siblings. Set `CUMULUS_CHECKOUT=<path>` for the demo;
for SwiftPM, move the checkout.

### 2. Run the demo

**Run:**

```
bin/demo-m1
```

**Expect,** in order (compare with [`transcript.txt`](transcript.txt)):

1. A header: the UTC date, the host, the Swift version, the Docker server,
   and the prose-swift and cumulus commits.
2. The `docker build` output, then `build time: …`, and the image size two
   ways (`docker image inspect` and `docker save`).
3. `robots.txt absent; uid 1000; public/ read-only; public/uploads/
   writable; db/seeds/uploads: 6 files` — the image is the production shape:
   no static file shadows the dynamic `/robots.txt`, the app runs
   unprivileged, and only the `uploads` volume is writable.
4. `cold start: …` — from `docker compose up -d` to the first `GET /up` =
   `ok`. The entrypoint has run `./App db prepare`; nothing is seeded yet.
5. `App db seed` **refused** in the container:
   `error: refusing to seed: the environment is production and seeds are
   development data (pass --allow-production to seed anyway)`, `exit 1`,
   and `GET /up still ok`.
6. `App db seed --allow-production` twice, both printing
   `seeded: posts 14, categories 4, tags 9, identities 4, pages 2, site_settings 1`
   — the second run changed no count.
7. A table of every public route — path, status, content type and the
   request's time — ending `25 routes checked`: the listing, a search, the
   second page, a public post, the members-only post (it shows the paywall
   and not its closing sentence), the special-character title (escaped), an
   inline image post, the authors list and a profile, a category, a tag and
   an empty tag, the About page, the feed, sitemap and robots at both of
   their URLs, `/up`, an uploaded image, and four 404s: the draft post, the
   scheduled post, the draft page and a non-author's handle.
8. `feed and sitemap well-formed (xmllint)…`, then `bin/demo-m1: ok`.

The containers, the volumes and the image are removed on exit, pass or
fail.

**Failure looks like:** a `FAIL: <what>` line naming the check, followed
(once compose is up) by the app container's logs. The common ones:

- `error: something is already listening on port 8080` — free the port or
  set `PROSE_DEMO_PORT=8081`.
- A `docker build` error. The build is the first Linux compile of the app;
  a compiler error there is a Linux-only fault in the port or the framework.
  A clean build may print `Internal Error: dataCorrupted … "Corrupted
  JSON"` from the `@Model` macro plugin; that line is harmless (ADR 0017).
- `FAIL: GET /up did not answer ok within 180s` — usually MongoDB's
  healthcheck or the entrypoint's `db prepare`; the logs that follow say
  which. `PROSE_DEMO_TIMEOUT` raises the limit.
- `FAIL: first seed printed '…'` — the data set changed without
  `SeedsTests` and the script being updated together.
- `FAIL: <path> answered <n>, expected <m>` — a route regressed; the row
  above it shows what came back.

### 3. Optional: the same content without Docker

**Run** (MongoDB on localhost):

```
bin/setup
```

**Expect:** `Gate passed.` from `bin/check`, then the `db prepare` lines,
then `seeded: posts 14, categories 4, tags 9, identities 4, pages 2,
site_settings 1`, then `Setup complete.` Serve it with `cumulus dev`:

```
swift build --package-path ../cumulus --product cumulus
"$(swift build --package-path ../cumulus --show-bin-path)/cumulus" dev "$PWD"
```

and open http://localhost:8080. `swift run App db seed` again prints the
same line. Seeds are find-or-insert and never update a stored document, so
after changing the data set (or a year on, when the scheduled post has gone
live) drop `prose_swift_development` and `public/uploads/` and seed again
(prose-swift's README, "Seeds").

**Failure looks like:** `bin/check`'s own errors (format, build, test —
read the named file), or `db prepare`/`db seed` failing to connect when
MongoDB is not running.

## Not in M1

The public pages render, read-only. These Prose features are deliberately
absent and arrive in later milestones (PRD §5):

- **Comments** — the post page has no comment section or form (M4).
- **Loves** — the count renders; there is no button to add one (M4).
- **Subscribe** — the paywall's "Subscribe to read" links to `/`; there are
  no subscribers or sign-in (M3) and no paid memberships (M5).
- **Admin** — no authoring, editing or settings UI; content arrives only
  through seeds or the importer (M2).
- **View tracking** — Prose writes a view row on every post GET; M1 GETs
  never write (M5, analytics).
- **Image variants** — uploads are served as originals; no resized
  variants (M5).

## Host authorisation is not enforced

Every absolute URL (the feed, the sitemap, `robots.txt`, the canonical and
social meta tags, the JSON-LD) is built from the request's `Host` header,
and neither the app nor the compose deploy restricts which hosts it
answers. Rails' `config.hosts` has no counterpart yet. That is acceptable
for a local demo with no proxy and no shared cache; it is a gap for a
public deploy, filed as [#195](https://github.com/nwwatson/cumulus/issues/195) for M5 (`needs-adr`), and listed under
"Follow-ups filed during M1" in [`docs/issues/m1/README.md`](../../issues/m1/README.md).

## On Linux

The Docker build in step 2 is a `swift:6.2-noble` compile of the app and
of Cumulus on a case-sensitive filesystem, so the demo is also the port's
Linux probe.
