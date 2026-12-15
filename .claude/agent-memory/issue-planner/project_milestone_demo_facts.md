---
name: cumulus-milestone-demo-facts
description: Facts for planning a milestone demo or any curl/browser run against prose-swift's production image — production cookies are Secure `__Host-` and macOS curl still round-trips them on http://localhost, the admin's real URLs/fields/flash strings, prose-swift's tests had never run in a Linux container before #219 and one needs a git-ignored stylesheet, demo scripts for two-commit upgrades live in cumulus beside the transcript
metadata:
  type: project
---

Planned #219 (M2 demo) on 2026-12-08 (cumulus 124e34b, prose-swift 3bed45b). Re-check before citing.

**Probed:**
- macOS `curl 8.7.1` stores and returns a `__Host-x=…; Path=/; Secure; HttpOnly; SameSite=Lax`
  cookie over plain HTTP to both `localhost` and `127.0.0.1` (stub Python server). So a
  cookie-jar `curl` flow works against the production image without TLS. Browsers were not
  probed (Chrome/Firefox expected to, Safari not); prose-swift's README says production
  sign-in "needs HTTPS".
- Host ports 8090, 5432, 27017 were taken and a `prose-preview` compose project was running.

**Read (prose-swift 3bed45b):**
- Production: cookies are `__Host-form_token`, `__Host-session_token`, `__Host-flash`
  (`Secrets.swift` sets `secure` outside development/testing). The token field is
  `<input type="hidden" name="authenticity_token" …>`; setup, sign-in and sign-out each reset it.
- Admin URLs: `/admin`, `/admin/setup/new` + `POST /admin/setup` (`displayName`, `email`,
  `password`, `passwordConfirmation`), `/admin/session/new` + `POST /admin/session` (`email`,
  `password`; `_method=delete` signs out), `/admin/posts[/new|/<slug>/edit]`, updates are
  `POST /admin/posts/<slug>` with `_method=patch`. Post fields: `title`, `subtitle`,
  `bodyHTML`, `status`, `publishedAt`, `slug`, `categoryID`, `featured`, `showTOC`,
  `metaDescription`. Redirects are 303; invalid forms 422.
- Flash strings: "Post created.", "Post updated.", "Post deleted.", "Signed in successfully.",
  "Signed out successfully.", "Please sign in to continue.", "Invalid email or password.",
  "Welcome to <site>! Your admin account has been created."; error heading
  "N error(s) prevented this post from being saved:".
- A production seed writes no users, so a production-shaped demo starts with setup.
- **prose-swift's test target had never been built or run on Linux** (the image is a release
  build of `App` only). `PagesControllerTests.swift:121` expects `/assets/tailwind.css` 200,
  served from git-ignored `app/assets/builds/tailwind.css`: a fresh archive fails it. All test
  databases derive from `CUMULUS_TEST_MONGO_URL` (name replaced), so one variable points the
  suite at a mongo container on a shared Docker network.
- Epic #19's own checklist is entirely unticked; the user ticks/closes epics after review. A
  demo plan ticks only its own ledger line, whatever the issue's criteria say.

**Process (chosen for #219):** a demo that needs two commits of each repo (M1 pair → M2 pair)
puts its script in cumulus at `docs/demos/m<n>/demo`, copying the #214 probe's helpers (not
sourcing or refactoring it); transcript = stdout only, secrets (password, tokens, cookie
values) never printed; a `DEMO_HOLD` file-sentinel keeps the stack up for browser screenshots
so the EXIT trap still cleans up; every expected status/string is labelled "read, not run".

**Why:** the Secure-cookie question decides whether a curl transcript is possible at all, and
the Linux test run was an unexamined acceptance criterion with two known hazards.

**How to apply:** cite for the M3–M5 demos, any gap filed from #219, and any plan that drives
the admin over HTTP. Related: [[cumulus-index-deploy-facts]], [[cumulus-port-auth-facts]],
[[cumulus-port-admin-posts-facts]], [[cumulus-swift62-existential-hang]].

## M3 demo planning (#314, 2026-12-14; cumulus 48db242, prose-swift 1ec2550 — all read, not run)

- **Production hides the queue's evidence.** Vapor's production default level is `notice`;
  the scheduler's "enqueued for its tick" line and the "job succeeded in … ms" line are
  `info`. A production-shaped run that wants them sets `LOG_LEVEL=info` (Vapor reads it in
  `LoggingSystem.bootstrap(from:)`). ConsoleKit's default fragment prints metadata
  (`job.name`, `job.id`) at every level. The mail job's stored name is `Cumulus.DeliverMail`.
- **A unique index makes a row count useless as a no-duplicate proof**
  (`newsletter_deliveries` is unique per newsletter+subscriber). Prove "sent once" with the
  delivery job's success-line count, an empty `cumulus_jobs` (succeeded jobs are deleted,
  ADR 0040 §3) and the inbox.
- **prose-swift's compose sets `APP_URL` as a literal**, not `${APP_URL}`: exporting it does
  nothing; override the key in an override file. Mail links are built from it.
- **An empty production database cannot serve public pages**: `LoadSiteContext` uses
  `SiteSetting.single`, which throws until admin setup has run and an admin page created the
  settings document. A demo without a seed does setup before any public request. The dev
  seed writes `example.com` subscribers only in development/testing, but never seed a run
  that sends real mail.
- **Link shapes:** the magic link is GET page + POST button, the POST needs the `Secure`
  form-token cookie (Chromium/Firefox on http://localhost, or curl), and it expires in 15
  minutes; the unsubscribe link is GET + POST with no cookie and answers 200. `SendGridDelivery`
  always sends click/open tracking off. The `SendGrid live` suite is sandbox-only (delivers
  nothing).
- **Observation without touching the app:** mongosh through `compose exec mongo` and
  `compose logs`; health from `docker inspect` (compose's own healthcheck still hits `/up`).
- **Secrets in a demo with an agent driving:** never `docker compose config`, container
  `Config.Env`, `env` or `set -x`; match values with `grep -F -f <file>`, not argv; scan the
  buffered transcript before emitting it; mask the recipient address in page bodies too.
- **Process:** #306 was closed with its README record unwritten, so the demo README carries
  it. The issue's "app, worker and Mongo" lost to ADR 0040 §7 (two services). For M3 the
  owner approved `Closes #<epic>` in the demo PR, with the epic's checklist ticked only after
  an owner checkpoint (earlier demos ticked only their ledger line).
- **Checkout drift:** prose-swift's main checkout sat on a merged feature branch and the main
  cumulus checkout was 22 behind; read prose-swift with `git archive origin/master` into
  scratch, and make "pull the main cumulus checkout" step 0 of any plan that runs
  `swift test` in the port.
