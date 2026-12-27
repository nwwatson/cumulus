# CumulusFixtures

The miniature integration app the framework's own tests build against
(PRD §3) — the Rails analogue is `test/dummy`, the throwaway Rails app every
engine ships so its own test suite has something real to boot.

## Inventory

- **Four models**:
  - `Note` (`Sources/CumulusFixtures/Models/Note.swift`), a
    `@Model("notes")` with a defaulted field and an `@Embedded` `Author`
    (#102, ADR 0013) — the only place the macro is integration-tested
    against Mongo. It declares one index, `title_1` (#106), and one
    validation, `title` present, the JSON API's 422 (#439).
  - `ApiToken` (`Sources/CumulusFixtures/Models/ApiToken.swift`), a
    `@Model("api_tokens")` with `name`, a unique `tokenDigest` (SHA-256 hex
    of the raw token) and `revokedAt` (#439, ADR 0070 decision 5): the
    JSON API's bearer tokens.
  - `Reminder` (`Sources/CumulusFixtures/Models/Reminder.swift`), a
    `@Model("reminders")` with a `Draft`, `apply(_:)` and two validations
    (ADR 0027, ADR 0030): the form round trip (#211, ADR 0028 decision 2).
    One field of each kind a form carries: text, two textareas, an enum,
    an optional date, an optional note id and two `Bool`s. No indexes, so
    it is not in `app.cumulus.models`.
  - `Profile` (`Sources/CumulusFixtures/Models/Profile.swift`), a
    `@Model("profiles")` with `name` (present) and `avatar: Attachment?`,
    stored as a four-key sub-document (#437, ADR 0069 decision 3): the
    upload form's one document. No indexes, so it is not in
    `app.cumulus.models`.
- **One variant set** — `FixtureVariant`
  (`Sources/CumulusFixtures/Models/FixtureVariant.swift`), a two-case
  `AttachmentVariant` (`fill-96x96-webp80` and `limit-w768-webp80`, #437,
  ADR 0069 decision 6), registered by `configure`.
- **Five controllers**, registered through `Routes`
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
  - `RemindersController`
    (`Sources/CumulusFixtures/Controllers/RemindersController.swift`), whose
    `edit(_:id:)` renders the reminder form and `update(_:id:)` decodes it
    with `req.form`, saves, and answers a `FormOutcome` — a stream
    replacing `reminder_form` with `ReminderForm` for Turbo's `Accept` and
    a 303 otherwise (#394, ADR 0063), or 422 with the submitted values
    (#211, ADR 0027). `edit` and the 422 also sign a subscription to the
    `reminders` broadcast stream for the page (#440, ADR 0071). `edit`
    returns the concrete `Rendered<RemindersEdit>` because of #194.
  - `ProfilesController`
    (`Sources/CumulusFixtures/Controllers/ProfilesController.swift`), the
    file upload (#436, #437; ADR 0069 decisions 4, 5 and 9): `edit` renders
    the stored `Profile`'s avatar and a `multipart/form-data` form with
    `_method=patch` and a file input, and `update` decodes a `Draft` with an
    `UploadedFile?`, stores it with `req.attachments.attach` (creating the
    profile on the first save), and redirects to the edit page with a
    notice, or answers 422 with the field error for a file that is not a
    raster image. `ProfileUploadRequestTests` reads the avatar back from its
    `/uploads/` URL. `edit` returns the concrete `Rendered<ProfilesEdit>`
    because of #194.
  - `ApiNotesController`
    (`Sources/CumulusFixtures/Controllers/ApiNotesController.swift`), the
    token-authenticated JSON API (#439, ADR 0070): `create` decodes a
    `NewNote` with `req.json` and answers `JSONResponse.created`, and
    `update(_:id:)` decodes a `NotePatch` of `Patch` fields, so a key the
    client leaves out is left unchanged, the cross-module proof of
    `Patch`'s decoding overload.
- **One route table** — `Routes` (`Sources/CumulusFixtures/Routes.swift`),
  an `enum Routes: RouteDefinition` (ADR 0010) with `Root(PagesController.home)`
  and `Resources(param: "title", show: NotesController.show)` — `GET /` and
  `GET /notes/:title` — in one `Group(before: LoadSiteContext())`, and
  `Resources(edit: RemindersController.edit, update: RemindersController.update)`
  — `GET /reminders/:id/edit`, `PATCH` and `PUT /reminders/:id` — and
  `Resource("profile", edit: ProfilesController.edit, update: ProfilesController.update).acceptingUploads(upTo: "2mb")`
  — `GET /profile/edit`, `PATCH` and `PUT /profile`, its writes upload
  routes (#436) — in a `Group(before: StartFormToken())` (#211, ADR 0029
  decision 7), beside the ninth route, `Broadcasts("streams", in: live)` —
  `GET /live/streams`, the edit page's server-sent event stream (#440, ADR
  0071), under `Namespace("live")`; and
  `Resources(in: api, create: ApiNotesController.create, update: ApiNotesController.update)`
  — `POST /api/api_notes`, `PATCH` and `PUT /api/api_notes/:id` — under
  `Namespace("api")` in
  `Group(before: RateLimit(3, per: .seconds(60), name: "fixture_api"), RequireAPIToken(), formToken: .skip, errors: .json)`
  (#439, ADR 0070): twelve rows in `routeTable`. The values are also the
  path helpers.
- **One broadcast stream and one job** — `StreamName.reminders`
  (`Sources/CumulusFixtures/Streams/StreamName+Fixtures.swift`) and
  `RefreshReminderJob` (`Sources/CumulusFixtures/Jobs/RefreshReminderJob.swift`),
  registered in `app.cumulus.queue.jobs`, which loads a reminder and
  broadcasts `.replace("reminder_form", ReminderForm(…))` to it with no
  request (#440, ADR 0071). `FixtureBroadcastTests` subscribes to the edit
  page's `<turbo-stream-source>` in memory, runs the job, and posts the
  broadcast form with Turbo's header token. Registering the job installs
  the queue, so `db prepare` also sees `cumulus_jobs`.
- **Two request locals and two filters** — `Current.site`
  (`Sources/CumulusFixtures/Current.swift`) and `LoadSiteContext`
  (`Sources/CumulusFixtures/Filters/LoadSiteContext.swift`), read by the
  layout's `<title>` (#113) — the only integration test of ADR 0010 §4's
  request scope; and `Current.apiTokenName`, set by `RequireAPIToken`
  (`Sources/CumulusFixtures/Filters/RequireAPIToken.swift`), ADR 0070's
  sample bearer filter with Prose's two 401 messages, and read by
  `ApiNotesController` (#439). `ApiNotesRequestTests` drives the API
  through a real Mongo: the refused credentials, a session cookie alone,
  the rate limit counting before the token check, and `Patch`.
- **One page layout** — `views/layouts/public.html`, compiled to `Layouts.Public`;
  its `<link rel="stylesheet" href={ context.assetPath("fixture.css") }>` is
  the integration test of `RenderContext.assetPath` (#116, ADR 0011), and
  `configure` mounts `app.cumulus.assets` the way the generated app does.
- **Four components** — `views/components/greeting.html`, compiled to
  `Greeting`; the reminder form's `views/components/reminder_fields.html`
  and `views/components/form_errors.html` (ADR 0028's error box), compiled
  to `ReminderFields` and `FormErrors` (#211); and
  `views/components/reminder_form.html`, compiled to `ReminderForm`, the
  `<form id="reminder_form">` itself, which the edit page renders and
  `update` streams (#394).
- **Three pages** — `views/pages/home.html`, compiled to `PagesHome`, which
  uses both the layout and the `Greeting` component;
  `views/profiles/edit.html`, compiled to `ProfilesEdit`, a whole document
  with the flash notice, the stored avatar's `<img>`, the form errors and
  the upload form (#436, #437); and
  `views/reminders/edit.html`, compiled to `RemindersEdit`, a whole document
  with no `@layout` whose `<head>` writes `{ context.csrfMetaTags }` and
  whose `<ReminderForm>` writes `{ context.csrfTokenField }` and `_method`
  (#211); its `updates: StreamSubscription` prop renders
  `<TurboStreamSource subscription={ updates } />` (#440). Only the real plugin proves what the compiler emits for
  a textarea's leading newline, escaped values and `selected`/`checked`, so
  the round-trip tests need it here. `layouts/public.html` is unchanged:
  `FixtureTemplateTests` pins its bytes.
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
- **One mailer** — `NoteMailer`
  (`Sources/CumulusFixtures/Mailers/NoteMailer.swift`), a plain struct
  holding a `BaseURL` whose `shared(_:to:)` returns a `Mail` and whose
  `digest(_:to:)` returns `Mail?`, `nil` for no notes (#297, ADR 0042). Its
  views are `views/note_mailer/shared.html` (`NoteMailerShared`, inside
  `views/layouts/mailer.html`, compiled to `Layouts.Mailer`, with the
  `views/components/mailer/cta_button.html` component, `MailerCtaButton`)
  and `views/note_mailer/shared.text.txt` (`NoteMailerSharedText`).
  `FixtureMailerTests` renders them from a bare application with no request:
  only the real plugin proves that a mail's two parts compile under ADR
  0042's names and render with absolute links. None of these views reads
  `Current.site`, because a `RequestLocal` read outside a request traps.
  `MailRoundTripTests` (#298) sends it through `app.cumulus.mail.recording()`
  and follows the mailed link with `TestBrowser`; its routes are the test's
  own, not the fixture's.

`CumulusFixtures.configure(_:)` wires the controllers into an `Application`
with `app.cumulus.routes(Routes.self)`, the way a dummy app's
`config/application.rb` and `routes.rb` would. It
connects `app.cumulus.database` to `CUMULUS_TEST_MONGO_URL` when that server
is reachable and boots without a database otherwise (#103), so the page
tests keep running on machines without MongoDB, and registers `Note` and
`ApiToken` in `app.cumulus.models` so `db prepare` knows their indexes
(#106, #439). It calls
`app.cumulus.secrets.configure()` before the routes (#211): `routes(_:)`
refuses the reminder form's non-GET route without it, and in testing it
uses a fixed key and reads no environment variable. It configures
attachment storage at a fresh root under the system temp dir with
`app.cumulus.attachments.configureTemporaryRoot(variants: FixtureVariant.self)`
(#437), which also moves the upload spool there (#436), so no test writes
`storage/` into the repository.

The fixture is ahead of the `cumulus new` template here: the template has
no form yet. #213 (scaffold) generates the first one.

## Growth rule

This target stays miniature on purpose: every template, controller and model
here doubles as a live example in `docs/` and as the corpus `cumulus new`
(#12) cribs from — keep the two in step — so anything that is not
load-bearing for a real integration test is noise in both places.

It grows only when a subsystem has nowhere else to be integration-tested —
no unit-level test elsewhere in the repo can prove it end to end (booting an
app, running a template through the real plugin, round-tripping a model
against a real Mongo). The reminder form (#211) is the latest case: only the
real plugin proves that a form rendered from `.html` reads back through
`RenderedForm` unchanged. Before it, the non-HTML templates (#173): only the
real plugin proves that `.rss`, `.xml` and `.txt` under `views/` are
discovered and compiled. When you add to it:

- Name the subsystem and the issue in the addition's doc comment or commit
  message.
- Keep it Prose-agnostic — nothing here should read like the port app;
  it demonstrates the framework, not a product.
- If what you're adding is really a workaround for a framework gap, that gap
  is a framework issue to file, not a pattern to bless by repetition in this
  fixture — `PagesController` itself hand-rolled a `Response` because
  `render(_:)` didn't exist yet, until #50 (ADR 0006) built the bridge.
