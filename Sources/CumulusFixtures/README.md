# CumulusFixtures

The miniature integration app the framework's own tests build against
(PRD §3) — the Rails analogue is `test/dummy`, the throwaway Rails app every
engine ships so its own test suite has something real to boot.

## Inventory

- **One model** — `Note` (`Sources/CumulusFixtures/Models/Note.swift`), a
  `@Model("notes")` with a defaulted field and an `@Embedded` `Author` (#102,
  ADR 0013) — the only place the macro is integration-tested against Mongo.
  It declares one index, `title_1` (#106).
- **Two controllers**, registered in `configure(_:)` with plain Vapor
  routing until the M1 routes DSL:
  - `PagesController`
    (`Sources/CumulusFixtures/Controllers/PagesController.swift`), a
    `Controller` (ADR 0006) whose `home` action renders `PagesHome` with
    `render(_:)`.
  - `NotesController`
    (`Sources/CumulusFixtures/Controllers/NotesController.swift`), whose
    `show` action loads a stored `Note` with `Note.find(\.title, title, on:
    req.db)` and renders it with the same page (#104, ADR 0013) — the route
    that proves a `ModelNotFound` reaches Vapor's error middleware as a 404.
- **One layout** — `views/layouts/public.html`, compiled to `Layouts.Public`.
- **One component** — `views/components/greeting.html`, compiled to
  `Greeting`.
- **One page** — `views/pages/home.html`, compiled to `PagesHome`, which uses
  both the layout and the component.

`CumulusFixtures.configure(_:)` wires the controller into an `Application`,
the way a dummy app's `config/application.rb` and `routes.rb` would. It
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
against a real Mongo). When you add to it:

- Name the subsystem and the issue in the addition's doc comment or commit
  message.
- Keep it Prose-agnostic — nothing here should read like the port app;
  it demonstrates the framework, not a product.
- If what you're adding is really a workaround for a framework gap, that gap
  is a framework issue to file, not a pattern to bless by repetition in this
  fixture — `PagesController` itself hand-rolled a `Response` because
  `render(_:)` didn't exist yet, until #50 (ADR 0006) built the bridge.
