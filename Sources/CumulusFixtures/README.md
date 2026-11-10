# CumulusFixtures

The miniature integration app the framework's own tests build against
(PRD §3) — the Rails analogue is `test/dummy`, the throwaway Rails app every
engine ships so its own test suite has something real to boot.

## Inventory

- **One model** — `Note` (`Sources/CumulusFixtures/Models/Note.swift`), a
  `@Model("notes")` with a defaulted field and an `@Embedded` `Author` (#102,
  ADR 0013) — the only place the macro is integration-tested against Mongo.
  It declares one index, `title_1` (#106).
- **Two controllers**, registered through `Routes`
  (`Sources/CumulusFixtures/Routes.swift`, ADR 0010):
  - `PagesController`
    (`Sources/CumulusFixtures/Controllers/PagesController.swift`), a
    `Controller` (ADR 0006) whose `home` action renders `PagesHome` with
    `render(_:)`.
  - `NotesController`
    (`Sources/CumulusFixtures/Controllers/NotesController.swift`), whose
    `show(_:title:)` action takes the title as a typed param, loads a stored
    `Note` with `Note.find(\.title, title, on: req.db)` and renders it with the same page (#104, ADR 0013) — the route
    that proves a `ModelNotFound` reaches Vapor's error middleware as a 404.
- **One route table** — `Routes` (`Sources/CumulusFixtures/Routes.swift`),
  an `enum Routes: RouteDefinition` (ADR 0010) with `Root(PagesController.home)`
  and `Resources(param: "title", show: NotesController.show)` — `GET /` and
  `GET /notes/:title` — whose values are also the path helpers. Both routes
  sit in one `Group(before: LoadSiteContext())`.
- **One request local and one filter** — `Current.site`
  (`Sources/CumulusFixtures/Current.swift`) and `LoadSiteContext`
  (`Sources/CumulusFixtures/Filters/LoadSiteContext.swift`), read by the
  layout's `<title>` (#113) — the only integration test of ADR 0010 §4's
  request scope.
- **One layout** — `views/layouts/public.html`, compiled to `Layouts.Public`;
  its `<link rel="stylesheet" href={ context.assetPath("fixture.css") }>` is
  the integration test of `RenderContext.assetPath` (#116, ADR 0011), and
  `configure` mounts `app.assets` the way the generated app does.
- **One component** — `views/components/greeting.html`, compiled to
  `Greeting`.
- **One page** — `views/pages/home.html`, compiled to `PagesHome`, which uses
  both the layout and the component.
- **Two same-basename pairs** — `views/notes/show.html` / `views/authors/show.html`
  and `views/notes/index.html` / `views/authors/index.html`, compiled to
  `NotesShow`, `AuthorsShow`, `NotesIndex`, `AuthorsIndex`. They exist only to
  integration-test the plugin's output naming (#170, ADR 0020); nothing routes
  to them.
- **Three non-HTML templates** — `views/feeds/notes.rss`,
  `views/sitemaps/notes.xml` and `views/robots/index.txt`, compiled to
  `FeedsNotes` (`XMLTemplate`, `.rss`), `SitemapsNotes` (`XMLTemplate`,
  `.xml`) and `RobotsIndex` (`TextTemplate`). They exist to integration-test
  ADR 0012 through the real plugin (#173), and `FixtureTemplateTests` pins
  their bodies byte for byte; nothing routes to them.

`CumulusFixtures.configure(_:)` wires the controllers into an `Application`
with `app.cumulus.routes(Routes.self)`, the way a dummy app's
`config/application.rb` and `routes.rb` would. It
connects `app.cumulus.database` to `CUMULUS_TEST_MONGO_URL` when that server
is reachable and boots without a database otherwise (#103), so the page
tests keep running on machines without MongoDB, and registers `Note` in
`app.cumulus.models` so `db prepare` knows its index (#106).

## Growth rule

This target stays miniature on purpose: every template, controller and model
here doubles as a live example in `docs/` and as the corpus `cumulus new`
(#12) cribs from — keep the two in step — so anything that is not
load-bearing for a real integration test is noise in both places.

It grows only when a subsystem has nowhere else to be integration-tested —
no unit-level test elsewhere in the repo can prove it end to end (booting an
app, running a template through the real plugin, round-tripping a model
against a real Mongo). The non-HTML templates (#173) are the latest case:
only the real plugin proves that `.rss`, `.xml` and `.txt` under `views/` are
discovered and compiled. When you add to it:

- Name the subsystem and the issue in the addition's doc comment or commit
  message.
- Keep it Prose-agnostic — nothing here should read like the port app;
  it demonstrates the framework, not a product.
- If what you're adding is really a workaround for a framework gap, that gap
  is a framework issue to file, not a pattern to bless by repetition in this
  fixture — `PagesController` itself hand-rolled a `Response` because
  `render(_:)` didn't exist yet, until #50 (ADR 0006) built the bridge.
