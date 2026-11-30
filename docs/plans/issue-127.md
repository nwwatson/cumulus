# Issue #127: M1 demo: seed a development data set (`cumulus db seed`) and serve it from the production-shaped deployment

## Understanding

Three pieces of work, in two repositories, closing milestone M1:

1. **cumulus (framework).** Implement ADR 0025 exactly: `app.cumulus.seeds`,
   `Query.firstOrInsert(on:_:)` + `SeedMismatch<M>`, `App db seed
   [--allow-production]` + `SeedRefused`, `cumulus db seed`, and the
   `cumulus new` template pieces (`app/config/seeds.swift`, its registration,
   the `bin/setup` step).
2. **prose-swift (port).** Pull the deploy half of the app template that the
   port never took (Dockerfile, `.dockerignore`, `compose.yaml`,
   `bin/docker-entrypoint`, `HealthController` + `/up`, the `Entrypoint`
   exit path, `bin/setup`'s `db prepare`), write the development data set as
   seeds, add an in-process "seed, then fetch every public route" test, and
   write `bin/demo-m1`.
3. **cumulus (docs and close-out).** `docs/demos/m1/` (README walkthrough +
   committed transcript), the M1 ledger ticks, and closing epic #18.

Facts found while exploring that the issue body does not state (all verified
2026-11-18 against `origin/master` c1c7d5b and prose-swift `master` a46cd11):

- **prose-swift has no production deploy yet.** Its `Dockerfile` is the
  #120-era 15-line one; it has no `compose.yaml`, `.dockerignore`,
  `bin/docker-entrypoint`, `HealthController`, `/up` route, and its
  `Entrypoint` still rethrows from `configure`. `bin/demo-m1` cannot exist
  until those are pulled from `Sources/cumulus/AppTemplate` by hand (the
  port is never regenerated). This is most of the port-side cost and the
  issue does not list it.
- **The runtime image makes `public/` read-only to uid 1000** (template
  Dockerfile: root-owned `COPY`, `USER 1000:1000`). `App db seed
  --allow-production` inside the container copies images into
  `public/uploads/` and would fail with EACCES. prose-swift's README (#122
  section) explicitly leaves "how `public/uploads/` reaches the deployed
  container (a volume or a `COPY`)" to this issue. **Decision planned
  here:** a named volume. The prose-swift Dockerfile creates
  `/app/public/uploads` owned by 1000:1000 and `compose.yaml` mounts a
  named volume `uploads` there. Probed with busybox on Docker 29.8.2: an
  empty named volume mounted over a uid-1000-owned image directory comes up
  owned by 1000, is writable by the app user, persists across containers,
  and the rest of `public/` stays read-only.
- **The placeholder images must be inside the runtime image**, which today
  carries only `App`, `bin/docker-entrypoint` and `public/`. Planned: they
  live at `db/seeds/uploads/` in prose-swift (Rails' `db/` directory, outside
  the `app` target), the Dockerfile copies `db/seeds` into the runtime
  image, and the seeds read them from `app.directory.workingDirectory +
  "db/seeds/uploads/"`. This is why ADR 0025 §1 passes `Application`.
- **`app.directory.publicDirectory` is wrong for this app.** Vapor defaults
  it to `workingDirectory + "Public/"` (capital P,
  `DirectoryConfiguration.swift:33`); the app serves lowercase `public/`
  (see the comment in `configure.swift`). ADR 0025's canonical example
  writes `app.directory.publicDirectory + "uploads/"`, which on Linux would
  write to a directory nothing serves. The port must use
  `app.directory.workingDirectory + "public/uploads/"`, as `ImportCommand`
  already does. See ADR Coverage.
- **"From inside the container" is read as "served by the app running in
  the container".** The runtime image (`ubuntu:noble`) has no `curl`, and
  `bin/check-docker` (the sequence the issue says to reuse) curls the
  published port from the host. `bin/demo-m1` does the same. Flagged
  interpretation: if a client on the compose network is wanted instead, that
  is a `curlimages/curl` sidecar and a different script.
- **`docs/demos/m1/` belongs in cumulus**, beside `docs/demos/m0.md` and
  the ledger the same acceptance bullet list names. `bin/demo-m1` lives in
  prose-swift (the issue says so); its transcript is committed in cumulus.

The issue's API sketch (`Model.seed(on:where:)`, `app.cumulus.seeds { }`)
is superseded by ADR 0025; the ADR wins everywhere they differ.

## Milestone

**M1 — Public Prose, read-only** (PRD §5, epic #18). The Prose need: the
acceptance line is "prose-swift serves the seeded development content
read-only in production-shaped deployment, every public route checked from
inside the container", and the Rails Prose database has no content to
export, so without seeds neither the demo nor `cumulus dev` has anything on
the page. This issue is the last unticked M1 box before the epic closes.

## ADR Coverage

**ADR 0025 (`docs/adr/0025-seeds.md`, accepted 2026-11-18)** covers every
new app-developer-facing API here. It is currently **untracked in this
worktree**; committing it is step 1. The `needs-adr` label is already
removed. Implement it exactly:

| ADR § | Surface |
|---|---|
| §1 | `app.cumulus.seeds: (@Sendable (Application, Database) async throws -> Void)?` |
| §2 | `Query.firstOrInsert(on:_:)`, `SeedMismatch<M>` |
| §3 | `App db seed [--allow-production]`, `SeedRefused` (`.production`, `.failed(underlying)`), print + `exit(1)`, unregistered = exit 0 |
| §4 | per-registered-model count line, no index creation |
| §5 | `cumulus db seed [directory] [--allow-production]`, template `seeds.swift`, `bin/setup` step |

Where the issue sketch conflicts, the ADR wins: no `Model.seed(on:where:)`
(rejected in §2), `seeds` is a property assigned a function, not a
`seeds { }` call, and the function takes `(Application, Database)`.

Things the ADR leaves open or gets wrong. None needs new API; each is
resolved below as an implementation detail and must be **recorded in the PR
body**, not by editing the accepted ADR (docs/adr/README.md: accepted ADRs
are not edited for nits):

1. **Erratum in the canonical example (app code, not API).**
   `app.directory.publicDirectory + "uploads/"` resolves to `Public/uploads/`
   (Vapor's default). prose-swift writes
   `app.directory.workingDirectory + "public/uploads/"`. The signature in §1
   is unaffected.
2. **The post-insert check must not spell `\.id` generically.** Nothing in
   CumulusData resolves a KeyPath through the `Model.id` protocol
   requirement today (grep: no `\.id`/`\M.id` in `Sources/CumulusData`), and
   `Condition.path` traps on a KeyPath `fieldPath` does not recognise.
   Build the check by appending the raw fragment `["_id": inserted.id]` to a
   copy of the query's `conditions` (both `package`), and run it with
   `count(on:)`, which ignores `sort`/`skip`/`limit` — so a query carrying a
   `skip` does not produce a false `SeedMismatch`.
3. **The count line's wording when `app.cumulus.models` is empty** is not
   given. Planned: `seeded: no models registered in app.cumulus.models`.
   Otherwise `seeded: <collection> <n>, …` in registration order, one entry
   per distinct collection name (first registration wins), exactly as the
   ADR's sample.
4. **`SeedRefused`/`SeedMismatch` description wording** is not given beyond
   "names the model and the conditions" and "says the document is already
   written". Wording is chosen in step 3 and pinned by tests.
5. **A seed edited after the first run is never re-applied** (§2), so a
   scheduled post seeded "now + N" eventually becomes live on a long-lived
   development database. Accepted by the ADR; the data set uses a one-year
   offset and both READMEs say "drop the development database to reseed".

**Host authorisation (carried from comment 3) needs `/design-api` and is
not covered by any ADR.** It is not implemented here; see Non-Goals and
step 20.

## Files to Touch

### cumulus (this worktree, branch `automated/issue-127-b4104a`)

- `docs/adr/0025-seeds.md` — commit as is (already written, untracked).
- `docs/plans/issue-127.md` — this plan.
- `Sources/CumulusData/Seeds.swift` (new) — `Application.Cumulus.seeds`
  storage property (pattern: `Models.swift`); `public enum SeedRefused`;
  `package`/internal `Seeder` that runs the guard, the function and the
  count report without `exit` (pattern: `IndexPreparer` + `IndexReport`), so
  it is testable in-process.
- `Sources/CumulusData/Query+FirstOrInsert.swift` (new) —
  `Query.firstOrInsert(on:_:)` and `public struct SeedMismatch<M: Model>`
  (pattern: `ModelNotFound.swift` for the filter string, but a plain
  `Error`, not an `AbortError`).
- `Sources/CumulusData/DatabaseCommands.swift` — add `"seed":
  DatabaseSeedCommand()` to `DatabaseCommandGroup.commands`; add
  `DatabaseSeedCommand` (`@Flag(name: "allow-production")`), which calls
  `Seeder`, prints, closes the pool and `exit(1)`s on any non-zero outcome
  exactly as `DatabasePrepareCommand` does; update the file's doc comments.
- `Sources/CumulusData/DatabaseConfiguration.swift` — comment only: the
  line saying the connection registers `App db prepare` now names `db seed`
  too.
- `Sources/cumulus/Db.swift` — `Db.Seed` subcommand (`directory` argument,
  `--allow-production` flag, `static func appArguments(allowProduction:)`);
  register in `subcommands`; extract the build-then-run body `Prepare.run`
  has into one private helper both use.
- `Sources/cumulus/AppTemplate/app/config/seeds.swift` (new) — empty
  `@Sendable func seeds(_ app: Application, _ db: Database) async throws`
  with a `///` naming the Rails analogue and showing one `firstOrInsert`
  line in a comment. Imports `CumulusData`, `Vapor` only
  (`DriverBoundaryTests` scans the template: no `MongoKitten`).
- `Sources/cumulus/AppTemplate/app/config/configure.swift` — `app.cumulus.seeds = seeds`
  directly under `app.cumulus.models`.
- `Sources/cumulus/AppTemplate/bin/setup` — `swift run App db seed` after
  the `db prepare` step, with a comment (Rails' `bin/setup` → `db:prepare`
  seeds a new database).
- `Sources/cumulus/AppTemplate/README.md` — a short "Seeds" section:
  where the function lives, `cumulus db seed` / `swift run App db seed`,
  refused in production, find-or-insert never updates so drop the
  development database to reseed (ADR 0025 Consequences); mention the step
  in "Setup".
- `Tests/CumulusDataTests/SeedIntegrationTests.swift` (new) — Mongo
  integration suite (see Test Strategy).
- `Tests/CumulusDataTests/SeedTests.swift` (new) — no-Mongo tests:
  `SeedRefused`/`SeedMismatch` descriptions, the registration property.
- `Tests/CumulusCLITests/DbCommandTests.swift` — parse/forward/help/guard
  cases for `db seed`.
- `Tests/CumulusCLITests/NewCommandTests.swift` — `generatedTree` gains
  `app/config/seeds.swift`; positive-control assertions for the `bin/setup`
  line and the `configure.swift` registration; a "Dockerfile and entrypoint
  never run seeds" scan; the `CUMULUS_GENERATOR_BUILD=1` test runs
  `App db seed` in the generated app (see Test Strategy).
- `docs/cli/db-seed-output.md` (new) — the output contract `bin/demo-m1`
  greps (`seeded: …`, `no seeds registered in app.cumulus.seeds`, the two
  `SeedRefused` lines, exit statuses), in the shape of
  `docs/cli/db-prepare-output.md`, naming the tests that pin it.
- `.claude/skills/cumulus-conventions/SKILL.md` — three or four lines in
  the ODM section: `firstOrInsert`, `app.cumulus.seeds`, `db seed`.
- `docs/demos/m1/README.md` (new) — the walkthrough (step 18).
- `docs/demos/m1/transcript.txt` (new) — `bin/demo-m1`'s output (step 17).
- `docs/issues/m1/README.md` — tick `#127`, "Run the demo end to end",
  "Tick epic #18"; add a follow-up box for the host-authorisation issue;
  leave "Expand M2" unticked (it opens M2, it is not part of M1).
- `.claude/agent-memory/issue-planner/*` — the planner's memory edits made
  with this plan ride in the plan commit, staged by explicit path.

### prose-swift (`~/Projects/full-stack-vapor/prose-swift`, new branch `issue-127-seeds-and-m1-demo` from `master`)

- `app/config/seeds.swift` (new) — `@Sendable func seeds(_:_:)`: calls the
  data set and the upload copy. Thin; the data lives in `app/seeds/`.
- `app/seeds/DevData.swift` (new) — the data set: identities, categories,
  tags, site setting, pages, posts, each through `firstOrInsert` keyed on
  its natural key; references use the **returned** documents' ids.
- `app/seeds/DevPosts.swift` (new) — the post bodies (HTML, plain text,
  TOC entries); kept apart because it is long.
- `app/seeds/DevUploads.swift` (new) — copies `db/seeds/uploads/*` into
  `public/uploads/`, creating the directory, skipping files already there.
- `db/seeds/uploads/*.png` (new) — small real PNG placeholders: one avatar
  per author, a featured image, an inline image, the default OG image.
- `app/config/configure.swift` — `app.cumulus.seeds = seeds` in
  `configureServices`.
- `app/controllers/HealthController.swift` (new) — copy of the template's.
- `app/config/routes.swift` — `Get("up", HealthController.show)` **outside**
  the `Group(before: LoadSiteContext())`, so the probe needs no
  `SiteSetting` (ADR 0019).
- `app/Entrypoint.swift` — the template's `exit(1)` on a failed
  `configure` (and `import Foundation`).
- `app/models/SiteSetting.swift` — `SiteSettingMissing.description` names
  `App db seed` as well as `App import`.
- `Dockerfile` — replaced by the template's, plus two prose-specific
  lines in the runtime stage: `COPY --from=build /build/db/seeds ./db/seeds`
  and `RUN install -d -o 1000 -g 1000 /app/public/uploads` (before `USER`).
- `.dockerignore` (new) — the template's, plus `public/uploads/`.
- `compose.yaml` (new) — the template's with
  `mongodb://mongo:27017/prose_swift_production` and an `uploads` named
  volume mounted at `/app/public/uploads`.
- `bin/docker-entrypoint` (new, mode 755) — the template's. It never seeds.
- `bin/setup` — `swift run App db prepare`, then `swift run App db seed`.
- `bin/demo-m1` (new, mode 755) — the demo (step 15).
- `Tests/AppTests/SeedsTests.swift` (new) — seed an empty database, then
  fetch every public route in-process (see Test Strategy).
- `Tests/AppTests/PagesControllerTests.swift` — flip the pinned `/up`
  expectation (comment 2).
- `Tests/AppTests/AppTests.swift` — the template's "GET /up answers ok".
- `Tests/AppTests/FeedsControllerTests.swift` — no change expected; its
  `robotstxt.org` pin already guards the deleted stub. Add one test that
  `public/robots.txt` does not exist on disk (the image copies `public/`).
- `README.md` — Seeds section; Deploy section (from the template, with the
  `uploads` volume and `bin/demo-m1`); correct the importer paragraph that
  says the importer is deleted "once the M1 demo (#127) has run it against
  the real data" (it now stays until M5's cutover) and the one that defers
  the uploads decision to #127.
- `CLAUDE.md` — Commands list gains `bin/demo-m1` and the `bin/setup`
  change.

## Order of Operations

Run every cumulus command from the worktree. The cumulus gate is
`bin/check`; the generator gate is
`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.
Warnings are errors in cumulus targets. Stage files by explicit path in
both repositories; never `git add -A` (`.claude/agent-memory` is versioned
on purpose, and the main checkout has unrelated untracked files).

### Phase A — cumulus framework

0. `git fetch origin && git rev-list --left-right --count HEAD...origin/master`.
   Rebase onto `origin/master` if behind (the branch was level at c1c7d5b
   when this plan was written).
1. Commit `docs/adr/0025-seeds.md`, this plan and the planner memory files.
2. **`firstOrInsert`.** Add `Query+FirstOrInsert.swift`:
   `first(on:)`; if found, return it untouched; else `make()`,
   `insert(on:)`, then the `_id`-restricted check from ADR Coverage item 2;
   throw `SeedMismatch<M>` when the count is 0. `SeedMismatch` carries the
   model name, the query's filter rendered as `ModelNotFound` renders it,
   and the inserted `id`; its description says the document was written and
   that re-running will insert another. `///` docs with the Rails analogue
   (`where(...).first_or_create!`) and the "never updates" rule. Verify:
   `swift build`, then the new suite's `firstOrInsert` cases (step 6).
3. **Registration, guard, report.** Add `Seeds.swift`: the `seeds`
   property; `SeedRefused` (`case production`, `case failed(any Error)`,
   `CustomStringConvertible`; `.production`'s text names
   `--allow-production`, `.failed`'s includes the underlying error's
   description); `Seeder.run(application:database:allowProduction:)` which
   (a) returns "not registered" when `seeds` is nil, before the production
   guard — an unregistered app exits 0 everywhere; (b) throws
   `SeedRefused.production` when `application.environment == .production`
   (Vapor compares environments by name) and the flag is absent, having
   called nothing; (c) runs the function, wrapping any thrown error in
   `.failed`; (d) counts each registered model's collection with
   `Query<M>().count(on:)` through a generic helper opened from
   `any Model.Type`. Return a small report value whose `lines` are computed
   without I/O.
4. **`App db seed`.** Add `DatabaseSeedCommand` and register it. Same
   skeleton as `DatabasePrepareCommand.run`: missing database → message +
   `exit(1)`; `SeedRefused` → `console.error("error: \(error)")`,
   `await db.close()`, `exit(1)`; success → print the report lines and
   return normally. Print `no seeds registered in app.cumulus.seeds`
   verbatim for the unregistered case.
5. **`cumulus db seed`.** Add `Db.Seed`; share the build-and-run helper
   with `Prepare`. `appArguments(allowProduction:)` returns `["db", "seed"]`
   plus `--allow-production` only when given. Help text says production is
   refused by default.
6. **cumulus tests** for steps 2–5 (Test Strategy). Run
   `swift test --filter CumulusDataTests` and `--filter CumulusCLITests`
   with MongoDB up.
7. **Template.** Add `seeds.swift`, the `configure.swift` line, the
   `bin/setup` step, the README section; update `NewCommandTests`. Run
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.
8. `docs/cli/db-seed-output.md` and the SKILL.md lines, transcribed from
   the strings the code prints (grep the source, do not retype).
9. `bin/check`. Then the Linux proof CLAUDE.md asks for: `git archive
   "$(git write-tree)"` into a `swift:6.2-noble` container on its native
   filesystem, `swift build --build-tests` and
   `swift test --filter 'SeedTests|DbCommandTests|NewCommandTests'`
   (Mongo suites skip there unless a server is reachable; say which in the
   PR body). Push the branch; do not merge yet.

### Phase B — prose-swift

10. **Consume the unmerged cumulus branch.** prose-swift's `Package.swift`
    is `.package(name: "cumulus", path: "../cumulus")` — the **main
    checkout**, not this worktree — and must not be edited to point
    elsewhere. Git will not check out a branch that a worktree holds, so in
    the main checkout run
    `git -C ~/Projects/full-stack-vapor/cumulus checkout --detach automated/issue-127-b4104a`
    (a detached HEAD at the branch tip is allowed). Repeat after every new
    cumulus commit. Verify with
    `git -C ../cumulus merge-base --is-ancestor <phase-A sha> HEAD`. Restore
    with `git -C ../cumulus checkout master` in step 21. In prose-swift:
    `git checkout master && git pull --ff-only && git checkout -b issue-127-seeds-and-m1-demo`.
11. **Pull the deploy half of the template** (files listed above). Baseline
    for the hand-applied diff:
    `git -C ../cumulus diff 81374178 HEAD -- Sources/cumulus/AppTemplate`.
    Add `/up` outside the filter group, `HealthController`, the
    `Entrypoint` exit path. Flip `PagesControllerTests`' pin: the test
    already inserts a live page with slug `up`; replace
    `#expect(status("/up") == .ok)` and its comment with status 200, body
    exactly `ok`, a `text/plain` content type and
    `!body.contains("static-page__title")` — the literal wins over the
    catch-all at the real route table (ADR 0010 §3). Add the `/up` test to
    `AppTests`. `bin/check`.
12. **Placeholder images** in `db/seeds/uploads/`: real PNGs a few KB at
    most (the OG image 1200×630, flat colour). Deterministic file names.
13. **The data set** (`app/seeds/`), wired through `app/config/seeds.swift`
    and `configureServices`. Use exactly these counts so the ADR's sample
    line is the real output — `seeded: posts 14, categories 4, tags 9,
    identities 4, pages 2, site_settings 1`:
    - identities 4: three authors with handle, avatar and bio; one with
      `isAuthor: false` **and a handle** (so `/authors/<handle>` is a real
      404 row, not a slug nobody has). Key: `\.handle == …`.
    - categories 4, key `\.slug`. tags 9, key `\.slug`; one tag is attached
      only to the draft post, so `/tags/<slug>` is 200 with no cards.
    - site_settings 1: `Query<SiteSetting>().firstOrInsert` (the singleton
      has no natural key; any existing document wins), with
      `defaultOGImagePath`.
    - pages 2: one live with `showInNavigation: true`, one draft. Key
      `\.slug`.
    - posts 14, key `\.slug`: 12 live (so `/` shows the hero plus a full
      page of 10 and `?page=2` has one more — `PostsController.perPage` is
      10 and the featured post is excluded from the listing), 1 scheduled
      at `now + 365 days`, 1 draft. Among the live ones: exactly one
      `featured`; one `membersOnly`; at least one with `showTOC: true` and
      three or more `tableOfContents` entries whose anchors appear in
      `bodyHTML` (the show page renders the TOC only at ≥ 3); one with an
      inline `<img src="/uploads/…">`; one titled with `& < > " '`; one
      with a `featuredImagePath`; every author, category and at least eight
      tags used. `bodyHTML` carries the `<div class="trix-content">`
      wrapper the views expect (do not double-wrap). `bodyPlain` contains a
      distinctive word the demo searches for.
    - Timestamps are fixed constants (whole seconds, UTC), except the
      scheduled post's `publishedAt`. `ObjectID`s are generated on first
      insert; every reference is taken from the value `firstOrInsert`
      **returns**, never from the locally built one, so a re-run or a
      partially seeded database never dangles.
    - Uploads: source `app.directory.workingDirectory + "db/seeds/uploads/"`,
      target `app.directory.workingDirectory + "public/uploads/"`.
    Verify by hand: `swift run App db prepare && swift run App db seed`
    twice against `prose_swift_development`; the second `seeded:` line
    equals the first; `cumulus dev` shows content.
14. **`SeedsTests`** (Test Strategy), then `bin/setup`, README, CLAUDE.md.
    `bin/check` with MongoDB up.
15. **`bin/demo-m1`.** bash 3.2-portable, modelled on cumulus
    `bin/check-docker` (same tool pre-flight, port pre-flight, `fail`,
    `wait_for_up`, EXIT trap doing `compose down -v` + `rmi`; nothing killed
    by pattern). Knobs: `PROSE_DEMO_PORT` (8080), `PROSE_DEMO_TIMEOUT`,
    `PROSE_DEMO_PLATFORM`, `PROSE_DEMO_NO_CACHE`, and `CUMULUS_CHECKOUT`
    (default `../cumulus`; a worktree path is valid here — it is only the
    Docker build context). Sequence:
    1. Header: date (UTC), `swift --version`, `docker version` server
       line, prose-swift and cumulus commit SHAs.
    2. `docker build --build-context cumulus=$CUMULUS_CHECKOUT -t <tag> .`
       (compose cannot pass a named context, so the script builds and then
       runs `docker compose -p <project> -f compose.yaml -f <override> up -d
       --no-build`, the override naming `image:` and the port). Print the
       image size both ways `bin/check-docker` does.
    3. Image assertions: `public/robots.txt` absent (it would shadow the
       dynamic route); uid 1000; `public/` not writable but
       `public/uploads/` writable; `db/seeds/uploads` present.
    4. Wait for `/up`; print the cold-start time (from `up -d` to the first
       `ok`), timed with bash `SECONDS`/`time`, never `date +%N`.
    5. `compose exec -T app ./App db seed` → must exit 1 and print the
       `SeedRefused.production` line, with `/up` still 200 afterwards.
    6. `compose exec -T app ./App db prepare`, then
       `./App db seed --allow-production`; capture the `seeded:` line; run
       it again and require the identical line (idempotence in the image).
    7. For each route: status, exact content type, a title string, and
       `%{time_total}`. Rows: `/`, `/?q=<seeded word>`, `/posts?page=2`,
       `/posts/<public slug>`, `/posts/<members-only slug>` (200, contains
       `paywall__heading`, does not contain a sentinel sentence from its
       body), `/posts/<special-title slug>`, `/authors`,
       `/authors/<handle>`, `/categories/<slug>`, `/tags/<slug>`,
       `/tags/<empty tag>`, `/<page slug>`, the six document routes with
       the types from comment 3 (`/feed`, `/feed.xml` →
       `application/rss+xml; charset=utf-8`; `/sitemap`, `/sitemap.xml` →
       `application/xml; charset=utf-8`; `/robots`, `/robots.txt` →
       `text/plain; charset=utf-8`), `/up`, one `/uploads/<file>` (200,
       `image/png`), and the 404 rows: draft post, scheduled post, draft
       page, non-author handle.
    8. `xmllint --noout` on the saved `/feed.xml` and `/sitemap.xml`; grep
       the feed for the escaped special title (`&amp;` and `&lt;` present).
    9. `bin/demo-m1: ok`.
    The slugs it uses are the data set's; a comment in the script and in
    `SeedsTests` names the other, so a renamed slug fails `bin/check` first.
16. Linux probe for the port (its CLAUDE.md): the Docker build in step 15
    is itself a `swift:6.2-noble` compile of the app; record that in the PR
    body. Open the prose-swift PR (body: `bin/check` result, demo result,
    the cumulus SHA it was built against). Do not merge yet.

### Phase C — cumulus docs and close-out

17. Run `bin/demo-m1` from prose-swift on this machine with Docker; save
    its full output to cumulus `docs/demos/m1/transcript.txt`. The
    transcript is the dated record: date, toolchain, both SHAs, image size,
    cold start and per-route timings all come from the script's own output,
    not typed in afterwards.
18. `docs/demos/m1/README.md`: prerequisites (Swift 6.2+, Docker with
    compose, `curl`, `xmllint`, the two repositories as siblings, port
    8080); the steps from clone to `bin/demo-m1: ok` with Run / Expect /
    Failure-looks-like blocks as `docs/demos/m0.md` has; the local
    non-Docker path (`bin/setup` → `cumulus dev`); a plain statement that
    the content is seed data, not Prose's real content, and that the real
    import and Rails parity check are M5; "Not in M1": comments, loves,
    subscribe, admin, view tracking, image variants; the host-authorisation
    note (step 20). No figures quoted in the README (standing rule from
    #82) — it links to the transcript.
19. Tick the ledger (`docs/issues/m1/README.md`) as listed in Files to
    Touch. `bin/check` again; state its result, the generator-gate result,
    the container probe and the four ADR Coverage notes in the PR body. PR
    body ends with `Closes #127` and `Closes #18`.
20. **Host authorisation.** File a cumulus issue (`kind:gap`, `needs-adr`,
    milestone M5) — "Host authorisation: the port has no `config.hosts`
    equivalent" — carrying comment 3's facts: absolute URLs in
    feed/sitemap/robots/meta tags come from the request's `Host` via
    `LoadSiteContext.baseURL`; a spoofed `Host` yields escaped but cacheable
    foreign URLs; a missing `Host` yields `http://localhost`; the two
    options are a proxy allow-list in the deploy or an allow-list enforced
    in the app/framework (Rails' `config.hosts`). Add its box under
    "Follow-ups filed during M1". This is the planned answer to the carried
    decision; it needs the maintainer's confirmation (see Risks).
21. **Merge order:** cumulus PR first (prose-swift `master` must never
    point at a cumulus `master` that lacks the API), then
    `git -C ../cumulus checkout master && git pull`, re-run prose-swift
    `bin/check` against it, merge the prose-swift PR. After the cumulus
    merge, tick the task boxes in epic #18's body (`gh issue edit 18
    --body-file`) and confirm #18 and #127 are closed.

## Test Strategy

**cumulus — `SeedIntegrationTests`** (`@Suite(.serialized, .enabled("MongoDB
unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() })`,
real MongoDB, never a mocked driver; the pattern is
`InsertIntegrationTests`: private `@Model` probes in collections only this
suite writes, dropped before and after each case, `withApp` +
`connect(to: TestDatabase.url)`):

- `firstOrInsert` inserts when nothing matches and returns the inserted
  document; count goes 0 → 1.
- `firstOrInsert` returns the stored document untouched when one matches,
  even when `make` would build different field values; `make` is not
  called (a flag proves it); count unchanged.
- A `make` whose document does not match the query throws `SeedMismatch`,
  the description names the model and the filter, and the document **is**
  in the collection (the ADR's stated behaviour).
- A query with `skip(1)` on an empty collection inserts and does not throw
  (ADR Coverage item 2).
- A duplicate on a unique index surfaces as `InsertFailed` (create the
  index with `IndexPreparer.prepare` first).
- `Seeder`: running a registered function twice leaves every registered
  collection's count unchanged and the two reports' lines equal; the line
  is `seeded: <a> <n>, <b> <m>` in registration order.
- `Seeder` in production (an `Application` made with
  `Environment(name: "production", arguments: ["App"])`, connected with
  `connect(to:)`): throws `SeedRefused.production`, the function was not
  called, counts unchanged; with `allowProduction: true` it runs.
- A throwing function: `SeedRefused.failed`, description contains the
  underlying error's text; documents written before the throw are still
  there; a second run with a non-throwing function completes.
- No function registered: the "not registered" outcome, in development and
  in production, with no error.
- The command is registered: `app.asyncCommands.commands["db"]` run
  in-process with `CommandInput(arguments: ["App", "seed"])` and a
  capturing console (recipe: `CommandContext(console:input:)`, then
  `context.application = app`) prints the `seeded:` line — success path
  only, since the failure paths call `exit`.

**cumulus — `SeedTests`** (no Mongo): `SeedRefused` and `SeedMismatch`
descriptions; `app.cumulus.seeds` defaults to nil and round-trips.

**cumulus — `DbCommandTests`**: `db seed` parses `--allow-production` and
the directory; `appArguments` forwards the flag only when given; `--help`
mentions production; a non-application directory is refused with
`DevError.notAnApplication`.

**cumulus — `NewCommandTests`** (generate-then-build): the tree lists
`app/config/seeds.swift`; `bin/setup` contains `swift run App db seed`
after `swift run App db prepare`; `configure.swift` contains
`app.cumulus.seeds = seeds`; `Dockerfile` and `bin/docker-entrypoint` do
not contain `db seed`. Under `CUMULUS_GENERATOR_BUILD=1`, inside the
existing `databaseReachable` gate and before `routesInGeneratedApp` (which
leaves the app broken): `App db seed` exits 0 twice printing the same
`seeded: notes 0`; `App db seed --env production` exits 1, prints the
`SeedRefused.production` text and no `Fatal error`; with
`--allow-production` it exits 0; then overwrite the generated
`seeds.swift` with a function that throws a named error, rebuild, and
require exit 1 with that name in the output and no `Fatal error`. This is
the only place the real `exit(1)` paths are executed. **Existing
assertions change:** `generatedTree` gains one entry (the count check
`scanned == generatedTree.count` follows) — a new generated file, not a
regression. `PublicTypeNameTests` picks up `SeedRefused`/`SeedMismatch` by
scanning; no edit, but it must pass.

**prose-swift — `SeedsTests`** (`.serialized`, Mongo-gated with the port's
`TestDatabase.isReachable()`, its own database `prose_swift_seeds_test`
via `SiteTestDatabase.withApp(database:dropping:)`, real
`configureServices`, in-process `db prepare` as `PostsTestDatabase` does —
but **without** inserting a fixture `SiteSetting`, since the seeds supply
it; uploads go to a temp directory, not the repo's `public/`):

- Counts after seeding equal the documented six numbers; seeding again
  leaves all six unchanged.
- Coverage of every "data set" bullet, asserted on the stored documents:
  ≥ 2 authors with avatar and bio plus one non-author; ≥ 4 categories;
  ≥ 8 tags, one with no live post; live posts > `PostsController.perPage`
  + 1; each of published-public, published-members-only, scheduled-future,
  draft present; exactly one featured; a post with ≥ 3 TOC entries and
  `showTOC`; a post with an inline `/uploads/` image; the special-character
  title; one live and one draft page; one `SiteSetting` with an OG image.
- Every reference resolves: each post's `authorID` is an author identity,
  `categoryID` (when set) and every `tagIDs` element exist, each page's
  `authorID` exists; every `/uploads/…` path in `avatarPath`,
  `featuredImagePath`, `defaultOGImagePath` and inline `<img src>` exists
  in the target directory.
- Every public route in-process, the same rows as `bin/demo-m1` step 7
  minus `/uploads/…`: status, content type, a title string; the
  members-only post shows the paywall and not its body sentinel; the feed
  and sitemap parse (`XMLParser.parse()` only, `FoundationXML` on Linux)
  and the feed contains the escaped special title.
- `/up` is 200 `ok` on a database with no `SiteSetting` (the probe is
  outside `LoadSiteContext`).

Existing prose-swift pins that change: `PagesControllerTests`' `/up`
expectation flips from "captured by the catch-all" to "literal route
answers `ok`" — the pin was written to be flipped here (its own comment
says so), not a regression.

**End to end:** `bin/demo-m1`. Not part of either `bin/check` (needs
Docker and a multi-minute build).

## Non-Goals

- No `Model.seed(on:where:)`, no `seeds { }` builder, no appendable list
  of seed functions, no `db seed --reset`/`db drop`, no update-on-reseed.
  ADR 0025 rejected or deferred each.
- No delete/update ODM API to make reseeding convenient (M2).
- `db seed` creates no indexes and the entrypoint/Dockerfile never seed —
  in the template or in prose-swift.
- No host allow-list in `LoadSiteContext`, no proxy in `compose.yaml`, no
  `X-Forwarded-Host` handling. Step 20 files the issue; nothing more.
- No faker-style generators, no fixture DSL shared with tests; `Fixtures`
  in `Tests/AppTests/Support` stays separate from `app/seeds/`.
- Do not delete or refactor the importer (`app/importer/`,
  `script/rails-export/`); it runs at M5.
- Do not edit ADR 0025 for the `publicDirectory` example; record it in the
  PR body.
- Do not change the generic template's Dockerfile or compose for uploads —
  the `uploads` volume and `db/seeds` copy are prose-swift's.
- Do not add `curl` to the runtime image, a sidecar client, TLS, or a
  public deploy.
- Do not add `bin/demo-m1` to `bin/check`, and do not port
  `bin/check-docker`'s mongo-stop/503 section into it (already proven for
  the template in #119).
- Do not grow `Sources/CumulusFixtures` with Prose-shaped seed content;
  the cumulus tests use private probe models.
- Do not fix Rails-faithful warts found on the way (members-only posts in
  the feed, `strip_tags` entity handling): pin, don't fix.
- "Expand M2" stays unticked.

## Risks

- **First Docker build of prose-swift.** The port has only ever been
  built natively and probed piecemeal on Linux. `App assets build` on its
  four stylesheets and Tailwind `components/` imports has never run in the
  image; a failure there is a port or framework fault to fix (framework
  faults are filed in cumulus, not worked around).
- **Cross-repo coupling.** prose-swift builds against the main cumulus
  checkout. While it sits on a detached HEAD (step 10) nothing else should
  use that checkout; forgetting to re-detach after a cumulus fix builds
  stale code, and forgetting step 21's restore leaves it off `master`.
- **Swift 6 isolation on `make`.** `firstOrInsert` takes a non-`Sendable`
  synchronous closure and calls it after an `await`. From nonisolated
  callers (the seeds function, tests) this is fine; if the compiler objects
  in some context, the ADR's signature is fixed — stop and report rather
  than adding `@Sendable` or `sending` unilaterally.
- **Exit paths are only executed under `CUMULUS_GENERATOR_BUILD=1`** and
  in the demo. A plain `bin/check` proves the `Seeder` seam, not the
  `exit(1)` wrapper; the generator gate must be run and reported.
- **`.serialized` is per suite.** Both new Mongo suites need collections or
  a database no other suite writes, or parallel suites corrupt the counts.
- **Seed drift.** A scheduled post becomes live a year after first seeding
  on a database that is never dropped; a changed seed is not re-applied.
  Documented, not fixed.
- **Demo/data coupling.** `bin/demo-m1` hard-codes slugs; `SeedsTests`
  pins the same ones so the mismatch surfaces in `bin/check`.
- **Transcript timing figures are machine- and cache-dependent** (a warm
  Docker layer cache changes the build, not the cold start). The
  transcript says which; the README quotes none.
- **Open decisions for the maintainer:** (1) host authorisation — planned
  as "not in M1, file an M5 `needs-adr` issue"; the alternative is doing a
  proxy allow-list now, which this plan does not cost. (2) "From inside the
  container" read as host `curl` against the published port. (3) One
  cumulus PR carrying framework + docs, with prose-swift built against the
  unmerged branch; the alternative is merging Phase A as its own PR first
  and making Phase C a second PR (simpler coupling, two reviews).

## Complexity Assessment

**high** — agrees with the label: the framework half is medium on its own
(one terminal, one command, one CLI subcommand, a template file, all with
close precedents in `db prepare`), but the issue also carries the port's
first production deploy, a 30-document data set with a route matrix, a
Docker demo script, two coordinated PRs across repositories, and the
milestone close-out.
