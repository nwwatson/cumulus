# Issue #219: M2 demo: write and publish a post through the Swift admin, production-shaped

Planned 2026-12-08 against cumulus `124e34b` (`origin/master`, same as this
worktree) and prose-swift `3bed45b` (`master` = `origin/master`). Facts below
are marked **read** (from the source), **probed** (run while planning) or
**not probed**. Nothing in this plan was run against the admin itself: every
expected status and string in "The demo's steps" is read from the code and
must be confirmed by the run.

## Understanding

Record one real run of epic #19's acceptance line, "write and publish a post
through the Swift admin", against prose-swift's production image
(`swift:6.2-noble` build stage, compose with `mongo:8`), on a database that
the **M1** image created and seeded and the **M2** image then upgraded in
place (the path #214's probe established). The deliverables are documents and
one script, all in cumulus:

- a demo script that performs the run with `curl` and a cookie jar;
- its unedited output as a transcript;
- a README in the M1 demo's format;
- three browser screenshots;
- gap issues for whatever the run hits, linked from the M2 ledger;
- #219's ledger line ticked.

No framework code and no prose-swift code changes.

Interpretations I am planning against (flagged):

1. **The script lives in cumulus, at `docs/demos/m2/demo`**, not in
   prose-swift as `bin/demo-m1` does. It needs two commits of each repository
   (the M1 pair and the M2 pair), built from scratch copies, exactly as
   `docs/demos/m2/index-migrations/probe` does; it never builds inside a
   checkout. This also keeps prose-swift untouched, as the orchestrator
   asked. `bin/demo-m1` stays as it is.
2. **"Checked from inside the container as M1 did"** means what
   `docs/demos/m1/README.md` defines: pages served by the app running in the
   container and requested from the host on the published port. The runtime
   image has no `curl`.
3. **"Setup or sign-in" is setup.** A production seed writes no users
   (`DevUsers.isSeeded`, the comment on #219), so the first admin comes from
   `/admin/setup/new`. The transcript adds one sign-in after step 8, and the
   browser pass signs in too.
4. **"Epic #19 is ticked" is not done here.** The orchestrator overrides the
   last acceptance bullet: the user ticks and closes epic #19 after review.
   See Non-Goals.
5. **"prose-swift's tests pass in a `swift:6.2-noble` container"** has never
   been run before (read: no recipe in prose-swift's README, CLAUDE.md or PR
   #13; the image build is a release build of `App` only). The plan treats
   it as a first run with known hazards, not a formality. See Risks.

## Milestone

**M2 — Admin CRUD** (PRD §5, epic #19). The Prose need is the acceptance
line itself: an author signs in to the admin, writes a post, and publishes
it. #219 is the milestone's demo; #214, #216, #217 and #218 (all closed) are
what it exercises.

## ADR Coverage

No new API surface. The demo drives what ADR 0026 (writes, validations),
0027 (write routes, `_method`, 303/422), 0028 (plain forms), 0029 (signed
cookies, sessions, flash), 0031 (sanitizer) and 0032 (form token) already
shipped. A gap found by the run that needs API is filed with `needs-adr`,
never designed here.

## Files to Touch

All in cumulus. Nothing in `Sources/`, `Tests/` or `Plugins/`.

- `docs/demos/m2/demo` — new, executable bash script: builds the M1 and M2
  images from scratch copies, deploys M1 and seeds it, upgrades in place to
  M2, then runs the eight steps with `curl`. Modelled on
  `docs/demos/m2/index-migrations/probe` (copy its helpers; do not source or
  edit the probe).
- `docs/demos/m2/transcript.txt` — new: the script's standard output from
  the recorded run, unedited.
- `docs/demos/m2/README.md` — new: the walkthrough, in
  `docs/demos/m1/README.md`'s format (What this proves / Prerequisites /
  Steps with Run, Expect, Failure looks like / Screenshots / Linux tests /
  Gaps / Not in M2). Quotes no timings; points at the transcript.
- `docs/demos/m2/admin-index.png`, `docs/demos/m2/form-errors.png`,
  `docs/demos/m2/published-post.png` — new: the three screenshots.
- `docs/demos/m2/linux-tests.txt` — new: the output of prose-swift's test
  run in the `swift:6.2-noble` container (the summary lines and any failure,
  not the whole build log), with the commands that produced it at the top.
- `docs/issues/m2/README.md` — tick `#219`'s line only; add one nested
  `- [ ] #N — Gap: … (found in #219)` line under it per gap filed.
- `.claude/agent-memory/…` — whatever the implementer's and reviewer's own
  memory writes produce; staged by explicit path (the directory is
  versioned on purpose).

Not touched: `docs/demos/m2/index-migrations/*`, `docs/demos/m1/*`, epic
#19, anything in prose-swift.

## Order of Operations

### 0. Ground rules for the run (shared machine)

Other sessions are working in parallel (#242, #245, #246, #253, #257, #258,
#260). Therefore:

- Never `checkout`, `fetch`, build or write in
  `~/Projects/full-stack-vapor/prose-swift` or in the main cumulus checkout.
  Read prose-swift with `git clone --no-hardlinks` into the script's scratch
  directory (`PROSE_REPO=~/Projects/full-stack-vapor/prose-swift` works and
  needs no SSH; the default stays the GitHub URL, as in the probe).
- Compile only inside `docker build` or inside a container.
- Own names: compose project `cumulus-219-demo-<pid>`, images
  `cumulus-219-m1` and `cumulus-219-m2`, app port **8219** bound to
  `127.0.0.1`. Mongo publishes no port. Probed today: host ports 8090, 5432
  and 27017 are in use, and a `prose-preview` compose project is running;
  leave all of it alone. Cleanup is by exact name, never by pattern.
- `git fetch origin` and confirm the branch still sits on `origin/master`
  before starting; rebase if not.

### 1. Write `docs/demos/m2/demo`

Bash, portable to macOS's bash 3.2 (no `timeout`, no `sed -i`, no
`date +%N`). `set -euo pipefail`. Header comment in the probe's style: what
it is, that it is not part of `bin/check`, the knobs, the names it creates,
how it cleans up.

**Knobs** (all printed in the header of the output):

| Variable | Default | Meaning |
|---|---|---|
| `PROSE_REPO` | `git@github.com:nwwatson/prose-swift.git` | where to clone prose-swift from; a local clone path works |
| `PROSE_M1` / `CUMULUS_M1` | `6945fce` / `d3bd1d0` | the M1 pair #214 proved builds unchanged |
| `PROSE_M2` | `3bed45b` | prose-swift master after #218 |
| `CUMULUS_M2` | `git rev-parse --short HEAD` of this repository | the cumulus the M2 image is built against |
| `DEMO_PORT` | `8219` | host port, bound to `127.0.0.1` |
| `DEMO_TIMEOUT` | `180` | seconds to wait for `/up` |
| `DEMO_REUSE_IMAGES` | `0` | reuse existing `cumulus-219-*` images and keep them (re-runs after a script fault; the recorded run is made without it) |
| `DEMO_HOLD` | `0` | `1`: after `demo: ok`, keep the stack up until the file `$SCRATCH/done` exists, for the browser pass |

**Copied from the probe, renamed 214 → 219:** the tool pre-flight (add
`xmllint`), the port pre-flight, `SECRET_KEY_BASE="$(openssl rand -hex 64)"`
exported before the first compose call, `compose()`, the `EXIT` trap
(`compose down -v`, `docker rmi` unless reusing, `rm -rf "$SCRATCH"`),
`fail`, `step`, `indexes`, `app_container`, `up_status`, `settle`, `since`,
`deploy`, `describe`, the scratch clone plus `git archive | tar -x` of the
four trees, and `build` (logs to `$SCRATCH`, only `built in Ns` printed).

**Differences from the probe:**

- The override file sets only the image and
  `ports: !override ["127.0.0.1:$PORT:8080"]`. It does **not** override
  `MONGO_URL`: the database keeps compose's own name,
  `prose_swift_production`, as in the M1 demo. `indexes` and any `mongosh`
  call name that database.
- On failure the trap prints `docker compose logs app` to stderr first, as
  `bin/demo-m1` does.
- Everything the transcript should hold goes to **stdout**. The hold notice
  (URL, email, password, the `touch` command) goes to **stderr** only, so
  the password never reaches the transcript.

**HTTP helpers** (new). All requests go to `http://localhost:$PORT`; the
host name matters (see "Cookies" below).

- `JAR="$SCRATCH/jar"`, `BODY="$SCRATCH/body"`, `HEAD="$SCRATCH/headers"`.
- `admin_get <path>`: `curl -s -b "$JAR" -c "$JAR" -D "$HEAD" -o "$BODY"
  -w '%{http_code}' --max-time 60`. Never `-L`: each redirect is shown and
  then requested as its own line.
- `admin_post <path> <name=value>…`: the same plus one `--data-urlencode`
  per pair, with `authenticity_token=$TOKEN` added first. The printed
  command line shows the field names and values **except** the token and
  the two password fields, which print as `<token>` and `<password>`.
- `public_get <path>`: no cookie jar at all (an anonymous reader), with
  `%{content_type}`.
- After each request print one block: the request line, `-> <status>`, the
  `Location` header if any, and each `Set-Cookie` as **name and attributes
  with the value replaced by `<signed>`** (so the transcript shows
  `__Host-session_token=<signed>; Path=/; Secure; HttpOnly; SameSite=Lax`
  and no usable value).
- `token`: `TOKEN="$(sed -n 's/.*name="authenticity_token" value="\([^"]*\)".*/\1/p' "$BODY" | head -1)"`;
  `fail` when empty or when it contains `&` (the field is HTML-escaped;
  a token with an entity would need decoding, and none is expected).
  Read a fresh token from a GET before **every** POST: setup, sign-in and
  sign-out each reset it (`req.resetFormToken()`).
- `expect_status <n>`, `expect_location <path>`, `expect_body <fixed
  string>`, `expect_no_body <fixed string>`: `grep -qF` checks that `fail`
  with the step's name. `show <fixed string>`: prints the matching line(s)
  of the body, trimmed, so the transcript shows the flash text or the error
  list itself.

**Sections of the output, in order:**

1. Header: `== cumulus #219 M2 demo ==`, UTC date, `uname -sm`, Docker
   server and compose versions, the four commits through `describe`, where
   prose-swift was cloned from, project, port, knobs.
2. `== docker build ==`: `cumulus-219-m1` from the M1 pair, `cumulus-219-m2`
   from the M2 pair, each with `--build-context cumulus=<scratch tree>` and
   its build time. Then the M2 image's size (`docker image inspect`).
3. `== M1: deploy and seed ==`: `deploy cumulus-219-m1 "$M1_TREE/compose.yaml"`,
   `/up` 200, `App db seed --allow-production` through `compose exec -T`,
   the seed line, `indexes`, and `public_get /` (200). Expected seed line
   (read from the probe's README): `seeded: posts 14, categories 4, tags 9,
   identities 4, pages 2, site_settings 1`. Expected indexes: the ten of
   the probe's S0.
4. `== M2: upgrade in place ==`: `deploy cumulus-219-m2 "$M2_TREE/compose.yaml"`
   on the same project, so the `mongo-data` volume carries over. Expected
   entrypoint log (the probe's S1): `create users.email_1 …`, `create
   sessions.token_1 …`, `created 2 indexes`, `Server started`. Then `/up`
   200, `compose exec -T app ./App db prepare --check` printing `nothing to
   do` with exit status 0, `indexes` (twelve), and four `public_get`s that
   prove the M1-written documents still render under the M2 code: `/`,
   `/posts/a-tour-of-the-document-mapper`, `/feed`, `/sitemap.xml`, all 200.
   `fail` if `/up` is not 200 or the log has no `created 2 indexes`: this
   is the positive control for everything after it.
5. `== step N — … ==` for the eight steps below, then the extra sign-in.
6. `demo: ok`. With `DEMO_HOLD=1`, then wait for `$SCRATCH/done`.

### The demo's steps (URLs, fields and expected answers, all read)

Sources: prose-swift `app/config/{routes,auth_routes,admin_posts_routes}.swift`,
`app/controllers/admin/*.swift`, `app/controllers/Authentication.swift`,
`app/models/{Post+Draft,Post+Write,User}.swift`, `app/views/admin/**`,
`app/views/components/{admin/post_fields,form_errors,flash,admin_sidebar}.html`;
cumulus `Sources/CumulusCore/Security/{FormToken,Secrets,SignedCookiesMiddleware}.swift`,
`Sources/CumulusView/RenderContext.swift`.

Fixed inputs: display name `Demo Admin`, email `demo@example.com`, password
generated per run as `"Aa1-$(openssl rand -hex 12)"` (meets `User`'s rules:
12 or more characters, upper, lower, digit, symbol), title `Shipping the M2
demo`. The slug is read from the create redirect's `Location`, then asserted
to be `shipping-the-m2-demo`.

The post form's fields are `title`, `subtitle`, `bodyHTML`, `status`
(`draft` | `published`), `publishedAt` (`datetime-local`, UTC, seconds),
`slug`, `categoryID`, `featured`, `showTOC`, `metaDescription`, plus
`authenticity_token` and, on edit, `_method=patch`. Send every text field
on every post-form POST, as a browser does (a field left out is reset, ADR
0027 decision 3); leave the two checkboxes out (absent `Bool` = false).

| Step | Requests | Expected |
|---|---|---|
| **1. setup** | `admin_get /admin` | 303, `Location: /admin/setup/new` (no users yet) |
| | `admin_get /admin/setup/new`; `token` | 200, `<title>Setup — Prose</title>`, `Set-Cookie: __Host-form_token` |
| | `admin_post /admin/setup displayName=… email=… password=… passwordConfirmation=…` | 303, `Location: /admin`; `Set-Cookie` for `__Host-session_token`, `__Host-form_token`, `__Host-flash` |
| | `admin_get /admin` | 200; shows `Welcome to Prose! Your admin account has been created.` and `Welcome back, Demo Admin.` |
| | `admin_get /admin/setup/new` | 303, `Location: /admin` (setup is closed) |
| **2. create a draft** | `admin_get /admin/posts/new`; `token` | 200, `<title>New Post — Prose</title>` |
| | `admin_post /admin/posts title=Shipping the M2 demo subtitle=A first draft bodyHTML=<p>Written through the Swift admin.</p> status=draft slug= publishedAt= categoryID= metaDescription=` | 303, `Location: /admin/posts/shipping-the-m2-demo/edit` |
| | `admin_get <Location>`; `token` | 200, shows `Post created.` |
| | `admin_get /admin/posts?status=draft` | 200, lists the title with a `Draft` badge |
| | `public_get /posts/shipping-the-m2-demo` | 404 (a draft is not public) |
| **3. a validation failure** | `admin_post /admin/posts/shipping-the-m2-demo _method=patch title= …rest as stored…` | **422**; `show` prints `1 error prevented this post from being saved:` and `Title can't be blank`. Assert both strings, so this 422 cannot be the form-token page ("The change you wanted was rejected.") |
| | `admin_get /admin/posts/shipping-the-m2-demo/edit`; `token` | 200; the title textarea still holds `Shipping the M2 demo` (nothing was written) |
| **4. fix and save** | `admin_post … _method=patch title=Shipping the M2 demo subtitle=Fixed and saved bodyHTML=<p>Written through the Swift admin.</p><p>Second paragraph.</p> status=draft slug=shipping-the-m2-demo …` | 303, `Location: …/shipping-the-m2-demo/edit` |
| | `admin_get <Location>`; `token` | 200, shows `Post updated.` and the new subtitle |
| **5. publish** | `admin_post … _method=patch …same fields… status=published publishedAt=` | 303 to the edit page |
| | `admin_get <Location>`; `token` | 200, `Post updated.`; the `publishedAt` input now has a value (`beforeSave` set it to now, whole seconds). Scrape it into `PUBLISHED_AT` and print it |
| **6. visible** | `public_get /` | 200 `text/html`, contains the title |
| | `public_get /posts/shipping-the-m2-demo` | 200, `<title>Shipping the M2 demo — Prose</title>`, contains `Second paragraph.` |
| | `public_get /feed` | 200 `application/rss+xml; charset=utf-8`, contains `/posts/shipping-the-m2-demo`; saved and checked with `xmllint --noout` |
| | `public_get /sitemap.xml` | 200 `application/xml; charset=utf-8`, contains `/posts/shipping-the-m2-demo`; `xmllint --noout` |
| **7. unpublish** | `admin_post … _method=patch …same fields… status=draft publishedAt=$PUBLISHED_AT` | 303; follow: `Post updated.` |
| | the four `public_get`s of step 6 | `/` 200 without the title; `/posts/shipping-the-m2-demo` **404**; `/feed` and `/sitemap.xml` 200 without the slug |
| | `admin_get /admin/posts` | 200, the post is still listed, as `Draft` |
| **8. sign out** | `admin_get /admin`; `token`; `admin_post /admin/session _method=delete` | 303, `Location: /admin/session/new`; `Set-Cookie` deleting `__Host-session_token` |
| | `admin_get /admin/session/new` | 200, shows `Signed out successfully.` |
| | `admin_get /admin` | 303, `Location: /admin/session/new` |
| | `admin_get /admin/session/new`; `token` | 200, shows `Please sign in to continue.` |
| **extra: sign in** (beyond the criteria) | `admin_post /admin/session email=demo@example.com password=wrong-password-1A!` | 422, shows `Invalid email or password.` |
| | `token`; `admin_post /admin/session email=… password=<password>` | 303, `Location: /admin`; follow: `Signed in successfully.` |

If an expected value above turns out wrong because the plan misread the
code (a different flash string, a different title), correct the script's
expectation and say so in the PR body. If it is wrong because the **app
misbehaves**, that is a finding: see step 5.

**Cookies (probed).** In production the signed cookies are `Secure` and
named `__Host-…` (`Secrets.swift`, `SignedCookies.wireName`). macOS's
`curl 8.7.1` stores them and sends them back over plain HTTP to both
`localhost` and `127.0.0.1` (probed with a stub server that sets
`__Host-form_token=…; Path=/; Secure; HttpOnly; SameSite=Lax`). curl has
done this for `localhost` since 7.79; the README's prerequisites must say
so, because an older curl would make setup's POST answer 422.

### 2. Dry runs

- `bash -n docs/demos/m2/demo`.
- Run it with `DEMO_REUSE_IMAGES=1` until it reaches `demo: ok`. Budget
  about ten minutes for the two cold builds (the probe measured 194–344 s
  each), seconds afterwards.
- Check `docker ps -a`, `docker images` and `docker volume ls` afterwards:
  nothing named `cumulus-219-*` may remain after a run without `DEMO_HOLD`
  and `DEMO_REUSE_IMAGES`.

### 3. The recorded run and the screenshots

1. Commit the script first, so `CUMULUS_M2` in the header names a commit
   that exists on the branch.
2. `docker rmi cumulus-219-m1 cumulus-219-m2` if a dry run left them, then:
   `DEMO_HOLD=1 PROSE_REPO=<clone source> docs/demos/m2/demo > docs/demos/m2/transcript.txt`
   in the background. stderr stays on the terminal: it carries the hold
   notice with the password.
3. When the hold notice appears, do the browser pass against
   `http://localhost:8219`, window at least 1280 px wide (the sidebar and
   "Sign out" exist only from Tailwind's `lg`, 1024 px; #251 is the mobile
   sidebar). The transcript ended signed in (the extra step), but the
   browser is a different client and signs in itself:
   - `/admin/session/new`, sign in as `demo@example.com` with the printed
     password.
   - `/admin/posts` → **`admin-index.png`** (fifteen posts: the fourteen
     seeded ones and the demo post as Draft).
   - Open the demo post, clear the title, Save → the form with its error
     box, answered 422 and rendered by Turbo → **`form-errors.png`**.
   - Type the title back, set Status to Published, Save; open
     `/posts/shipping-the-m2-demo` → **`published-post.png`**.
   - Leave the browser signed in or out; the stack is about to be removed.
4. `touch <scratch>/done` (the exact path is in the hold notice). The trap
   removes the containers, the volumes, both images and the scratch
   directory. Confirm nothing `cumulus-219-*` remains.
5. Do not edit `transcript.txt`. If the run failed, fix the cause and
   record again; never splice two runs.

Not probed: whether the screenshot browser keeps `Secure` `__Host-`
cookies on `http://localhost`. Chrome and Firefox treat `localhost` as a
secure context and are expected to; Safari is not. If sign-in in the
browser returns to the sign-in page with no session, that is a finding (the
prose-swift README already says "signing in to the production image needs
HTTPS"): try the other of Chrome/Firefox, record which browser took the
screenshots, and file the gap candidate below. Never set `secure` off,
never run the image in another environment, and never add a proxy to get a
screenshot; if no available browser can sign in, stop and report.

### 4. prose-swift's tests in a `swift:6.2-noble` container

First run of this kind. Exact names, removed by name afterwards.

```
docker network create cumulus-219-tests
docker run -d --name cumulus-219-tests-mongo --network cumulus-219-tests mongo:8
docker run -d --name cumulus-219-tests-swift --network cumulus-219-tests \
  -e CUMULUS_TEST_MONGO_URL=mongodb://cumulus-219-tests-mongo:27017/prose_swift_test \
  swift:6.2-noble sleep infinity
docker exec cumulus-219-tests-swift mkdir -p /work/cumulus /work/prose-swift
git archive HEAD | docker exec -i cumulus-219-tests-swift tar -x -C /work/cumulus
git -C <scratch clone of prose-swift> archive 3bed45b | docker exec -i cumulus-219-tests-swift tar -x -C /work/prose-swift
docker exec cumulus-219-tests-mongo mongosh --quiet --eval 'db.runCommand({ ping: 1 }).ok'   # wait for 1
docker exec -w /work/prose-swift cumulus-219-tests-swift timeout 2700 swift build --build-tests
docker exec -w /work/prose-swift cumulus-219-tests-swift timeout 900 swift test --skip-build
docker rm -f cumulus-219-tests-swift cumulus-219-tests-mongo && docker network rm cumulus-219-tests
```

- The sources are piped in with `git archive`, so the build runs on the
  container's own case-sensitive filesystem and `../cumulus` resolves as a
  sibling. No bind mount of a checkout. (`git archive` writes no AppleDouble
  files; do not use macOS `tar` on a working tree.)
- Every test database derives from `CUMULUS_TEST_MONGO_URL` with the
  database name replaced (read: `Tests/AppTests/Support/SiteTestDatabase.swift`),
  so the one variable is enough.
- `timeout` is there because Swift 6.2 on Linux has hung on route shapes
  before (#194 in release builds, #208 in debug). A build killed by
  `timeout` (exit 124) is a finding, not a retry.
- **Expected first result (read, not run): one failure.**
  `PagesControllerTests` requests `/assets/tailwind.css` and expects 200
  (`Tests/AppTests/PagesControllerTests.swift:121`); development serves it
  from `app/assets/builds/tailwind.css`, which is git-ignored and so absent
  from a fresh archive. If that is what happens, it is gap candidate (b).
  Then supply the file and run the tests again:
  build `cumulus-219-m2` if it is gone, read the digested name from
  `public/assets/.manifest.json` in the image as `bin/demo-m1` does, and
  `docker run --rm --entrypoint cat cumulus-219-m2 public/assets/<name> |
  docker exec -i cumulus-219-tests-swift sh -c 'cat > /work/prose-swift/app/assets/builds/tailwind.css'`.
  Record both runs.
- Known intermittent, pre-existing: `TaxonomyControllerTests.swift:94`
  (a date computed twice across a second boundary). If it fails, run once
  more and name it in the record; do not fix it here.
- **State the counts** from Swift Testing's summary line: tests, suites,
  failures, and skips. With Mongo reachable the expected skip count is
  **0**; prose-swift has 13 `.enabled(…)` Mongo gates (read), and any
  "MongoDB unreachable" skip means the run did not prove the criterion
  (check the URL and the network before recording).
- Save the two commands' summary output, with the command lines and the
  image digest (`docker image inspect swift:6.2-noble --format '{{index
  .RepoDigests 0}}'`), as `docs/demos/m2/linux-tests.txt`.

### 5. File the gaps the run confirmed

File each in `nwwatson/cumulus` in #257's format: title `Gap: …`; labels
`kind:gap` plus one `area:*` (`area:port` when the fault is prose-swift's);
body with a "Found by the M2 demo (#219), transcript at
`docs/demos/m2/transcript.txt`" line, `## What happened` (quoting the
transcript), `## Why it is a gap`, `## Possible directions (not decided
here)`, and a closing line on whether it needs an ADR (`needs-adr` label if
it does).

**Candidates — file only what the run shows, and nothing it does not:**

- (a) A browser cannot sign in to the production image over
  `http://localhost` (if step 3 shows it), and neither the generated
  README nor compose says how to try a production-shaped deploy locally.
- (b) A fresh clone of prose-swift fails `swift test` until Tailwind has
  built `app/assets/builds/tailwind.css` (if step 4 shows it). `area:port`.
- (c) Any Linux-only test failure or compile hang from step 4.
- (d) Any document the M1 image wrote that the M2 code fails to decode or
  render (section 4 of the output), or any upgrade output that differs from
  the probe's S1.
- (e) Any step whose answer differs from the table because the app is
  wrong.

Do **not** re-file: #242, #245, #246, #253, #257 (silent failed prepare, no
app healthcheck), #258, #260, or #254, #251, #195, #166.

A gap is recorded, not fixed, in this PR. The one exception: if a fault in
prose-swift makes one of the eight steps impossible, stop and report it to
the orchestrator; the fix is its own prose-swift PR, after which
`PROSE_M2` moves to the new commit and the run is recorded again.

### 6. Write `docs/demos/m2/README.md`

Sections, mirroring M1's:

- **Title and lead**: what it is, that `demo` beside it performs the run,
  that `transcript.txt` is its unedited standard output, and "where this
  file and the transcript disagree, the transcript is right".
- **What this proves**: the acceptance line quoted; the M1 → M2 in-place
  upgrade and its link to `index-migrations/README.md`; what "from inside
  the container" means; that the content is still seed data plus one post
  written through the admin.
- **Versions**: the table of the four commits and two image tags, as the
  probe's README has.
- **Prerequisites**: Docker with compose, `curl` 7.79 or newer (Secure
  cookies on `localhost`), `xmllint`, `openssl`, `git`, read access to
  prose-swift or a local clone in `PROSE_REPO`, port 8219 free or
  `DEMO_PORT`, about ten minutes cold.
- **Steps**: "Run / Expect / Failure looks like" for running the script,
  then the eight steps (and the extra sign-in) as a numbered list that
  names, for each, the requests and the transcript lines to look for.
  Statuses and strings may be quoted; timings may not.
- **Screenshots**: the three images embedded, with the browser and window
  size used, and the sentence that they were taken on the recorded run's
  stack after the transcript ended (`DEMO_HOLD=1`), by repeating the
  sign-in, the failed save and the publish in a browser.
- **Linux tests**: the commands of step 4, the counts (tests, failures,
  skips), and a link to `linux-tests.txt`. State `bin/check`'s result in
  cumulus here as well.
- **Gaps found**: one line per issue filed, or "none".
- **Not in M2**: autosave, the Lexxy editor (#255), tags, visibility,
  featured image, scheduling, the mobile sidebar (#251), real Prose content
  (M5), deploy polish (M5), host authorisation (#195).
- **Throwaway credentials**: the admin's password is generated per run and
  never printed to the transcript; the database and `SECRET_KEY_BASE` are
  destroyed on exit; cookie values are printed as `<signed>`.

### 7. Ledger, gate, commit

1. `docs/issues/m2/README.md`: change `- [ ] #219 — …` to `- [x]`, and add
   under it one `  - [ ] #N — Gap: <title> (found in #219)` per issue filed
   in step 5. Leave `- [ ] Tick epic #19 and close it` and `- [ ] Expand M3`
   unticked. Do not edit epic #19.
2. `bin/check` in this worktree; expect `Gate passed.` State the result
   (and the Mongo skip situation on the host) in the PR body.
3. Commit with explicit paths (the files listed above, plus any agent
   memory files). Imperative subject; body says it serves M2 (epic #19).
4. PR body: `bin/check` result; the Linux test counts; the list of gaps
   filed; the browser used; that epic #19 is deliberately left for the
   user; any expectation in the table that the run corrected.

## Test Strategy

The issue's "Tests" section is "The demo transcript", and that is the proof:

- **`docs/demos/m2/transcript.txt`** is produced by a script that `fail`s
  on any status, `Location`, content type or body string that differs from
  the table above, so a transcript ending `demo: ok` is a passed run, not a
  narration. Negative assertions are part of it: the draft is 404 before
  publishing, the post is absent from four URLs after unpublishing, setup is
  closed after the first user, `/admin` redirects after sign-out, a wrong
  password is 422.
- **Positive control**: the upgrade section must show `created 2 indexes`
  and `/up` 200 before any admin step runs; the 422 in step 3 must contain
  the validation heading, so it cannot be mistaken for a form-token
  rejection.
- **Screenshots** prove what `curl` cannot: Turbo rendering a 422, the
  built Tailwind classes, and a browser holding the production cookies.
- **`bin/check` in cumulus**: no Swift file changes, so no new Swift
  Testing suite, no golden, no generator test, and no existing test or
  golden changes. The gate is run to prove exactly that.
- **prose-swift on Linux**: `swift build --build-tests` and `swift test`
  in `swift:6.2-noble` against a real `mongo:8` container (never a mocked
  driver), with the skip count stated; recorded in `linux-tests.txt`.
- The script itself has no unit tests; `bash -n` plus the dry runs of
  step 2 are its check. It is not added to `bin/check` (it needs Docker and
  two image builds), which its header says.

## Non-Goals

- **Do not tick or close epic #19**, and do not tick "Tick epic #19 and
  close it" in the ledger. The orchestrator overrides the issue's last
  acceptance bullet: the user does this after review. Only #219's own line
  is ticked.
- No change to prose-swift: no `bin/demo-m2` there, no edit to
  `bin/demo-m1`, `compose.yaml`, the Dockerfile, the README or any test.
  No fix for the Tailwind test dependency or the intermittent taxonomy test.
- No change to `Sources/`, `Tests/`, `Plugins/`, the app template, or any
  ADR. No healthcheck for the `app` service (#257 owns that).
- No refactor of `index-migrations/probe` into a shared library, and no
  edit to its README or transcript. The helpers are copied; a shared
  `docs/demos/lib.sh` is a possible follow-up once a third script wants it.
- Do not fix gaps in this PR, and do not re-file the ones listed in step 5.
- Do not weaken production cookies, add TLS, a proxy, Kamal, or any deploy
  polish to make the demo or the screenshots easier.
- No real Prose content import (M5). No delete step, no search, no
  category or featured checks, no sanitizer demonstration: they are not in
  the criteria and `AdminPostsTests` already pins them.
- Do not add the script to `bin/check` or to CI.
- Do not print the password, a form token or a signed cookie value into
  the transcript, and do not hand-edit the transcript.
- Do not expand M3.

## Risks

- **First Linux run of prose-swift's test target.** A debug build of the
  tests under Swift 6.2 may hang (#194, #208 precedent) or fail on
  something Linux-only. The `timeout` turns a hang into a finding; a hang
  means the "tests pass" criterion cannot be met in this PR and must be
  reported, with the gap filed, rather than worked around.
- **The Tailwind-dependent test** (read, not run) probably fails in a fresh
  copy; the plan handles it, but the "tests pass" claim then rests on a
  stylesheet taken from the image, which the README must say.
- **Browser cookies on plain HTTP** (not probed). If neither Chrome nor
  Firefox is available to the implementer, the screenshot criterion may be
  blocked; stop and report rather than weaken the deploy.
- **Every expected string in the step table is read, not run.** Expect a
  few corrections on the first dry run (flash wording, the exact `Location`
  form, whether `Set-Cookie` for the flash is named `__Host-flash`).
- **The M1 pair must still build.** It did on 2026-12-07 (#214). It pulls
  Tailwind 4.1.18 and base images from the network; a registry or GitHub
  outage fails the build stage.
- **prose-swift is a private repository.** The default clone URL needs SSH
  access; use `PROSE_REPO=<local clone>` otherwise. The local clone must
  hold `6945fce` and `3bed45b` (it does today).
- **Shared machine.** Port 8219 or the image tags may collide with another
  session; the port pre-flight catches the first, and exact-name cleanup
  keeps the demo from removing anyone else's containers. Disk: two image
  builds plus a 5 GB toolchain container.
- **`DEMO_HOLD` leaves an admin account reachable** while the screenshots
  are taken. It is bound to `127.0.0.1`, on a throwaway database, with a
  generated password; do not leave it up.
- **A later prose-swift commit changes the admin** and the script's pinned
  strings drift. `PROSE_M2` is pinned to `3bed45b`, so the recorded demo
  stays reproducible; the README says the pins belong to that commit.

## Complexity Assessment

medium — no framework or app code, but a ~400-line Docker-driving script
with four image/tree inputs, a cookie-and-token `curl` flow whose
expectations are all unrun, a browser pass, and the first-ever Linux run of
prose-swift's tests, any of which can surface a gap that has to be filed
rather than fixed.

## Amendment — review fixes (PR #263 review)

The review found nothing blocking. The maintainer asked for every non-blocking finding and nit to be fixed. Build re-run:

1. **Draft badge** (`demo` step 2): assert the badge inside the demo post's
   own row of `/admin/posts?status=draft`, not anywhere on the page (the seed
   has its own draft). Show the matched row in the transcript.
2. **Positive controls in step 7:** `/`, `/feed` and `/sitemap.xml` must each
   still contain a seeded published post (`a-tour-of-the-document-mapper` or
   its title) in the same response that lacks the demo post.
3. **Image cleanup:** a `BUILT_IMAGES` list grows in `build()`, and the EXIT
   trap removes only those images.
4. **Sign-out:** assert that the `__Host-session_token` `Set-Cookie` carries
   `Max-Age=0`.
5. **Re-record** `transcript.txt` from a clean run of the amended script and
   update the README to match it.
6. **`linux-tests.txt`:** say that run 2's stylesheet came from the
   `cumulus-219-m2` image kept by a `DEMO_REUSE_IMAGES=1` or held run, and
   that the file is a curated record (commands, digests, the summary lines),
   not raw output. Word the README the same way.
7. **README:**
   - Scope the browser sign-in claim to the Chromium browser used, noting
     that Safari may refuse `Secure` cookies over plain http.
   - Fix the admin-index caption. The page lists 15 posts; the image shows
     the first eleven.
   - Tighten the form-token sentence: each POST uses the token from the most
     recent page fetched.
8. **Unfiled warning** (`'#require' is redundant` in prose-swift
   `Tests/AppTests/PagesControllerTests.swift:198`): the orchestrator adds it
   to #261, which is prose-swift test hygiene too, and the README's gap line
   names it.
9. **PR body:** say that `Closes #219` leaves the epic #19 tick to the
   maintainer.
10. **Commit** the planner and reviewer agent-memory files with this change.

The home path in transcript line 11 stays as it is, following M1's
precedent.
