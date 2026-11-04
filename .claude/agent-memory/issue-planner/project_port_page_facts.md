---
name: cumulus-port-page-facts
description: Verified facts for planning any port issue that writes a controller action + page (#124–#126, M2 admin pages) — the DSL action type is existential so two-template actions return `any AsyncResponseEncodable`, Prose's index shows the hero during search, no HTML 404 page in M1, no command counter, Predicate `!=` has no optional-value overload, `Identity.byID(on:)` is not an API, port test-database strategy (dedicated DB + `configure` split), text index needs in-process `db prepare`, ledger tick convention for port issues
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

**Why:** #124's issue body carried seven stale API spellings and one
behaviour claim contrary to the Rails source; each cost a checkout read.

**How to apply:** cite for #125/#126 and any M2 page issue. Related:
[[cumulus-port-view-facts]], [[cumulus-port-repo-facts]],
[[cumulus-routes-dsl-facts]], [[cumulus-fixture-and-test-facts]].
