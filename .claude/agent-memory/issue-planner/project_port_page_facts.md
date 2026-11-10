---
name: cumulus-port-page-facts
description: Verified facts for planning any port issue that writes a controller action + page (#124–#127, M2 admin pages) — the DSL action type is existential so two-template actions return `any AsyncResponseEncodable`, Prose's index shows the hero during search, no HTML 404 page in M1, no command counter, Predicate `!=` has no optional-value overload, `Identity.byID(on:)` is not an API, port test-database strategy (dedicated DB per Mongo suite + `configure` split), text index needs in-process `db prepare`, ledger tick convention; export has no `bio_plain`, Rails `strip_tags` is entity-encoded html_safe, ActionText `present?` = plain text, `/feed`/`/up` are catch-all-captured until #126/#127, Rails card markup differs per page (never reuse `PostCard`)
metadata:
  type: project
---

Verified 2026-10-28 while planning #124 (posts index/show). Re-check
`Sources/CumulusCore/Routing/Resources.swift` and ADR 0016 on a bump.

**Action shape facts**
- `Resources(index:show:)` take `@Sendable (C) -> @Sendable (Request[, P])
  async throws -> any AsyncResponseEncodable` (`Resources.swift:37–38`);
  ADR 0006 writes `some`. A Rails `render partial:, layout: false` branch
  (Turbo-Frame request) = two `Rendered<X>` types in one action, which a
  `some` return refuses — declare the action `-> any
  AsyncResponseEncodable`. **This IS a framework gap (cumulus#168):**
  `Root`/`Get` take `some` (`Root.swift:20`, `Get.swift:55,88`), so the
  root route refuses the existential. #124 shipped the app-side fallback,
  `enum PostsIndexResponse: Template { case page, frame }`, commented with
  #168. Only `Resources` actions may use `any`.
- Vapor `Request` is `Sendable` (`Request.swift:11`), so `async let` over
  `req.db` compiles; hoist `let db = req.db` anyway.
- There is **no HTML 404 page in M1** (#112 plan): `ModelNotFound` and the
  DSL's 404 both get Vapor's stock JSON `{"error":true,"reason":…}`. An
  issue criterion saying "the app's not-found page" means status 404 +
  that body.
- There is **no command counter** (ADR 0016 "Consequences for #108"; #105
  was folded away). "No write" criteria become per-collection `count(on:)`
  before/after + `Equatable` re-read of the rendered document, on a
  database the suite alone writes.

**ODM spellings issue bodies get wrong**
- `!=` has no `(KeyPath<M,V>, V?)` overload (`Predicate.swift:159–171`);
  "exclude the featured post if any" is `.notIn(\.id, ids)` with `[]`.
- `Identity.byID(ids, on:)` does not exist: `Identity.where(.in(\.id,
  ids)).all(on:).byID()`.
- `sortByTextScore()` was dropped by ADR 0016 §4; `text(q)` keeps the
  scope's sort (newest-first, which is also Rails' effective order).
- Snippets and related-post ranking are app code (ADR 0016 §4, 0013 §9);
  `HTMLBuffer.escape` is `public static` and `HTMLBuffer.content` public,
  so an app can build a `<mark>`-only `SafeHTML` without raw string
  escaping.

**Prose behaviour that issue summaries misstate**
- `posts_controller.rb#index` computes `@featured_posts` unconditionally
  and `index.html.erb:12` guards only on `any?` — the hero renders
  during a search too (the #124 issue said "hides"); plan Rails, flag it.
- `truncate(n)` is `prefix(n-3) + "..."` only when longer; `page_title`
  with no argument is the bare site name; `form_with url: posts_path`
  submits to `/posts`, not `/`.
- `loves/_button.html.erb`'s anonymous branch is a disabled span with
  the count — that *is* the read-only loves render.
- The export puts TOC anchors into `content_html` only when `show_toc &&
  headings >= 3` (`TocExtractor::MIN_HEADINGS`), so `showTOC &&
  tableOfContents.count >= 3` is exact; `bodyHTML` already carries the
  `<div class="trix-content">` wrapper — do not double-wrap.

**Port test-database strategy (decided for #124)**
- A page that lists *everything* (`/`) cannot be asserted on
  `prose_swift_test` (accumulates, no delete API). Use a dedicated
  database via `SiteTestDatabase.withApp(database:dropping:)` + boot the
  real middleware/routes by splitting `configure` into `connect` +
  `configureServices(app)` (app code). The suite is `.serialized` and
  sole writer.
- `$text` on a fresh database is Mongo error 27 until `App db prepare`
  ran — the importer runs it in-process (`ProseImporter.swift:52–55`:
  `app.asyncCommands.commands["db"]` + `CommandInput(["App","prepare"])`);
  reuse that.
- The sample export (3 posts) cannot express a page matrix (its
  members-only post is scheduled 2030, not live); seed with `insert(on:)`.
- prose-swift's local `origin/master` ref can be stale while the GitHub
  PR is merged — `git fetch` before reading `git log origin/master`.

**Ledger convention for port issues**: the one cumulus commit carries the
plan and the ledger tick (#123: "Plan … and tick it in the M1 ledger"),
since nothing under `Sources/` changes; the cumulus PR waits for the
prose-swift PR.

**Added 2026-11-04 while planning #125 (authors/categories/tags/pages):**
- **Swift Testing runs suites in parallel; `.serialized` is per suite.**
  Every Mongo suite that drops collections needs its own database name
  (`prose_swift_<suite>_test`), never a shared one — #125 adds a
  `database:` parameter to `PostsTestDatabase.withApp`.
- **The export has no `bio_plain`** (`prose_export.rb:75` emits only
  `bio_html`, nil when blank; so Rails `bio.present?` ≡ `bioHTML != nil`).
  Tag-stripping for `strip_tags(bio_html).truncate(n)` is app code. Rails
  `strip_tags` (actionview 8.1 `sanitize_helper.rb:139`) returns the
  entity-*encoded* text `html_safe`, so Rails truncates the encoded string
  and leaks `&amp;` into JSON-LD; a port that decodes the five Commonmarker
  entities (`&amp;` last) diverges only at that boundary — note it, don't
  copy the wart. Commonmarker (`unsafe: false`) is the only bio renderer.
- **ActionText `present?` is `to_plain_text`-based** (`rich_text.rb:92`),
  so `if page.content.present?` ports as `!bodyPlain.isBlank`.
- **Rails card markup differs per page**: `posts/_post` (header, author,
  date, read time, category), `authors/show` (no header, no author),
  `categories|tags/show` (author + date only). Write each inline over
  `[PostPageCard]`; never reuse `PostCard` for fidelity.
- **Catch-all reality in the port**: the table has `feed.xml` (not
  `/feed`) and no `/up` until #127 (ADR 0019), so `/feed` and `/up` are
  valid slugs and ARE captured by `Get(":slug")` until those literals
  land; `Page::RESERVED_SLUGS` is an M2 validation. Issue bodies quoting
  Rails' `/feed`, `/up`, `/tailwind.css` matrix are stale — assets live at
  `/assets/…`. ADR 0010 §3: literal beats parameter at every segment, no
  backtracking (`/categories`, `/tags` 404, never reach pages),
  constraint failure is 404 with the stock JSON body.
- `Resources.path()` asserts `index != nil` in debug (`Resources.swift:65`)
  — add `index:` to a declaration before any template links the
  collection path.
- Mongo's default sort and SQLite's BINARY collation are both byte order,
  so `order(:name)` ports as `sort(\.name)` with no collation work.

**Why:** #124's issue body carried seven stale API spellings and one
behaviour claim contrary to the Rails source; each cost a checkout read.

**Added 2026-11-05 while amending #125 post-review:**
- **Reviewer file:line numbers are diff-relative** (e.g. "L569-608" in a
  146-line test file). Re-locate every cited line by grep/content before
  planning around it; cite current-file lines in the amendment.
- **Trust-boundary notes go in Swift `///`, never in an `.html`.** The
  template language has no non-rendering comment: `<!-- -->` is literal
  text and ships in the output (ADR 0005 refuses only interpolation
  inside one), so a comment next to a raw `SafeHTML` print would land
  inside the pinned markup. #123 put the `snippet` contract on
  `PostPageCard.snippet`; put model-level trust notes on the model field.
- **Literal-vs-slug ordering is only proven by a seeded valid slug that is
  also a literal route**, with body pins (a distinguishable page title
  like `PAGE-<slug>`) — status alone passes either way. In prose-swift
  those slugs are `authors`, `posts`, `categories`, `tags`.
- **A 404 row for a slug nobody has is tautological**; the meaningful row
  is a document that exists but sits outside the scope the action queries
  (`isAuthor: false` with a real handle).
- **Docker reachability varies per session**: `docker info` failed at PR
  time and succeeded a day later without starting Docker Desktop. Re-check
  once before declaring the Linux probe unavailable; the fallback is an
  explicit unchecked box in both PR bodies.
- Agent-memory edits made on a port worktree have gone uncommitted three
  PRs running (#123–#125): plan the memory commit (six-ish files, staged
  by explicit path, same cumulus PR) as a numbered step, not a reminder.

**How to apply:** cite for #125/#126 and any M2 page issue. Related:
[[cumulus-port-view-facts]], [[cumulus-port-repo-facts]],
[[cumulus-routes-dsl-facts]], [[cumulus-fixture-and-test-facts]].

**Added 2026-11-06 while planning #126 (feed/sitemap/robots):**
- **Rails `*_url` helpers in controller-rendered views are request-derived**
  (`ActionController::UrlFor#url_options` → `request.host`/port/protocol),
  not `APP_HOST`; in Prose `APP_HOST` is only mailer `default_url_options`,
  SMTP domain and `config.hosts` (`production.rb:59/69/91`). So #123's
  `Current.baseURL` (X-Forwarded-Proto + Host) IS the faithful port; an
  issue criterion asking for a `SITE_URL` env / boot failure is not Prose
  behaviour — decline it in the plan, don't add a second origin source.
- ActiveSupport `TimeWithZone#rfc822` in UTC prints `+0000`
  (`Fri, 05 Jan 2024 10:00:07 +0000`, verified with `bundle exec ruby` in
  prose-rails); bare Ruby `Time#rfc2822` prints `-0000`. `iso8601` drops
  fractional seconds. prose-rails has `bundle` working for such probes
  (no DB needed for ActiveSupport one-liners).
- Rails serves each format route at both `/feed` and `/feed.xml`
  (`get "feed" … defaults: { format: :xml }`); the layout links
  `feed_path(format: :xml)` = `/feed.xml`, robots prints
  `sitemap_url(format: :xml)`. The port needs six literal `Get`s; the DSL
  only rejects duplicate method+path (`RouteError.duplicate`), not a
  reused action.
- prose-swift still ships the generator's `public/robots.txt` stub and
  `FileMiddleware` precedes routing — a dynamic `/robots.txt` requires
  deleting it; pin the absence of the stub's `robotstxt.org` comment.
- `XMLParser` on Linux is `FoundationXML` (`#if canImport(FoundationXML)`);
  `Post.live` ignores `visibility`, so members-only live posts are in the
  Rails feed too (pin, don't fix).
- Templates cannot name `ObjectID` (#166) — the ADR 0012 sketch's
  `[ObjectID: Identity]` prop needs an app-side item type (`FeedItem`).

**Added 2026-11-09 while amending #126 after #173 landed:**
- **The main cumulus checkout lags merged master** (it was two days and
  four PRs behind). Every port plan's step 0 needs
  `git -C ../cumulus pull` + `merge-base --is-ancestor <sha> HEAD`, not
  just "be on master".
- `XMLParser` differs by platform on malformed input: `parse()` is `false`
  on both, but `parserDidEndDocument` still fires on Linux (6.2.4). Assert
  on `parse()` only, with a negative control.
- Verified on macOS 6.4 and Linux 6.2.4: the `Date.VerbatimFormatStyle`
  rfc822 spelling (`weekday: .abbreviated`, `day: .twoDigits`, `hour:
  .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)`, literal
  ` +0000`, `en_US_POSIX`/`.gmt`) and `formatted(.iso8601)` both truncate
  fractional seconds, as Rails does.
- Non-HTML directive-line trimming reproduces Rails' Builder `indent: 2`
  layout exactly when each directive sits on its own line; Rails serves
  the feed as `application/xml` (ADR 0012 divergence 4 makes it rss+xml).
- `cumulus dev` watches all of `app/` with no extension filter, so new
  template formats rebuild without a watcher change.
