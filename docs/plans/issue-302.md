# Issue #302: Core: form tokens on public forms and whatever the public-session ADR asks of the framework

## Understanding

ADR 0041 (`docs/adr/0041-public-sessions-and-signed-tokens.md`, accepted
2026-12-09) settles this issue, and where the two differ the ADR wins. It
picks option (a): the app's public group runs `StartFormToken()`, feeds,
sitemap and robots sit in a second group without it, and only the
one-click unsubscribe resource is wrapped in `Group(formToken: .skip)`.
Its Consequences entry for #302 reads: **no new API**; amend ADR 0029
decision 7 and ADR 0032; pin public-page and feed cookies with
`TestBrowser` fixture tests, the cross-site POST outcome, and a `.skip`
`Resource` in `cumulus routes`; update `cumulus new`'s README; strike the
"second identity kind or cookie lifetime" criterion, citing decisions 5
and 6.

**The framework already behaves as the ADR says. No behaviour in
`Sources/CumulusCore` changes.** This was probed, not assumed: a scratch
copy of master `b907cc8` with a throwaway test in
`Tests/CumulusFixturesTests` that registered the ADR's route shape (see
"Probe results" below) gave every outcome the ADR promises. So this issue
is tests that pin those outcomes, doc comments that still state the old
rule, the two ADR pointer notes, the generated README, the conventions
skill and the ledger tick.

Where the issue text and the ADR differ (the ADR wins in each case):

- The issue says the subscribe form "sits in the layout of every public
  page". ADR 0041 "Pulling need" corrects this: it is on the post listing,
  every post page and the reading list
  (`prose-rails/app/views/posts/index.html.erb:47`,
  `comments/_form.html.erb:44`, `reading_list/show.html.erb:25`), not in
  the layout. The decision is the same either way.
- The issue offers options (a), (b), (c). ADR 0041 decision 3 picks (a)
  and rejects (b) for the subscribe POST.
- Criterion 4 ("framework API for resuming a second identity kind or for
  cookie lifetime") is **struck**: ADR 0041 decision 5 ("Resuming a
  subscriber session is app code … The framework needs nothing beyond what
  #209 shipped") and decision 6 (the cookie's 20-year lifetime is
  `req.signedCookies.set(_:_:expires:)`, which exists). The PR body states
  this with the two citations.
- Criterion 5 says "`cumulus new`'s layout and README match the decision".
  The layout already does: `AppTemplate/app/views/layouts/application.html`
  line 7 is `{ context.csrfMetaTags }`, pinned by `NewCommandTests`
  "the layout emits the csrf meta tags; no auth file is generated". Only
  the README changes.
- Criterion 6 says ADR 0029's and ADR 0032's "affected sentences are
  amended". ADR 0041's own PR (`3d3de54`) already appended the pointer to
  ADR 0029 decision 7's *Rejected* paragraph and rewrote its two "fenced
  to M3" table rows. What is left is listed under Files to Touch. ADR 0032
  contains **no sentence that ADR 0041 contradicts** (it never repeats the
  "token on every page" rejection); it gets forward pointers only. The PR
  body says so, so a reviewer does not look for a rewritten sentence.

### Expected outcomes (ADR 0041 decisions 3 and 4, threat table)

All in the testing environment, where `Secure` and `__Host-` are off
(ADR 0029 decision 6).

| Request | Outcome | ADR 0041 source |
|---|---|---|
| First `GET` of an HTML page in the public group, no cookies | 200; exactly one `Set-Cookie`: `form_token=<signed>; Path=/; HttpOnly; SameSite=Lax` (no `Expires`, no `Max-Age`); the page's `csrf-token` meta tag and hidden field carry the token | decision 3: "sets exactly one cookie, `form_token`, which lasts for the browser session" |
| Second `GET` with that cookie | 200; no `Set-Cookie`; same token | ADR 0029 decision 7 ("if there isn't one") |
| `GET /feed.xml`, `/sitemap.xml`, `/robots.txt` (group without the filter), with or without the browser's cookies | 200; no `Set-Cookie` at all | decision 3: "Their responses set no cookie" |
| Subscribe `POST` with the headers of a `TestBrowser` that loaded a public page | 303; the action ran | decision 3 |
| The same `POST` with no prior `GET` (no cookie, no token) | 422, the fixed page, action did not run, no `Set-Cookie` | threat table "Cross-site subscribe POST: 422: there is no `form_token` cookie that matches"; ADR 0032 decision 2 |
| Cross-site `POST`: `Origin: https://evil.example`, no token, no cookie | 422, as above | threat table, same row |
| Cross-site `POST`: foreign `Origin`, the victim's `form_token` cookie, no token | 422, as above | same row: the cookie alone never matches |
| `POST /unsubscribe?token=…` inside `Group(formToken: .skip)`, no cookie at all, body `List-Unsubscribe=One-Click` | the action runs (303 in the test) | decision 4: "It needs no cookie" |
| `PATCH /email_preferences` in the public group, no token | 422 | threat table "Cross-site preferences PATCH" |

The framework never reads `Origin`. The header is in the test requests
because the issue names it; the 422 comes from the missing token.

### Probe results (planner, 2026-12-09, macOS, Swift 6.4, master b907cc8)

A throwaway `Tests/CumulusFixturesTests/ZZProbe302Tests.swift` in a
scratch copy (`git archive HEAD`), built with the repo's
warnings-as-errors and run with `swift test --filter ZZProbe302`,
registered the route table of step 1 and printed:

- Route table: `POST /subscriptions`, `PATCH` and `PUT /email_preferences`
  have `checksFormToken == true`; `POST /unsubscribe` has `false`; public
  rows' filters are `["LoadSiteContext", "StartFormToken"]`, feed rows'
  are `["LoadSiteContext"]`. A `Resource` with `create` and `show` lists
  the POST row before the GET row.
- `GET /` with no cookies: 200, `text/html; charset=utf-8`, one header,
  `form_token=<value>.<mac>; Path=/; HttpOnly; SameSite=Lax`. Again with
  the cookie: no `Set-Cookie`.
- `GET /feed.xml` (`application/rss+xml; charset=utf-8`), `/sitemap.xml`
  (`application/xml; charset=utf-8`), `/robots.txt`
  (`text/plain; charset=utf-8`): 200 and no `Set-Cookie`, with and
  without the browser's cookies.
- `POST /subscriptions` with `TestBrowser.headers`: 303. With the
  `Cookie` header and the token in the `authenticity_token` field: 303.
  The 303 carries a `flash=…` `Set-Cookie` when the action passes
  `notice:`; that is the flash, not the token.
- `POST /subscriptions` with no cookie and no token: 422,
  `text/html; charset=utf-8`, no `Set-Cookie`. The same with
  `Origin: https://evil.example`, and with that `Origin` plus the
  victim's cookie and no token: 422, no `Set-Cookie`.
- `POST /unsubscribe?token=abc`, no cookie, body
  `List-Unsubscribe=One-Click`: the action ran (303). So did a bare POST
  with no body. Both responses carry a `form_token` `Set-Cookie`, because
  filters still run under `.skip` and the request had no cookie.
- `PATCH /email_preferences`: 422 with no token, 303 with the browser's
  headers.

Not probed: Linux, and the production cookie name (`__Host-form_token`
with `Secure`), which `FormTokenTests` "in production the cookie is
__Host-form_token with Secure, and its token passes" already pins.

### One gap found, outside this issue's criteria (for #308)

ADR 0041 decision 4 says "`POST /unsubscribe?token=` sets
`unsubscribedAt` and renders the "done" page", and its routes sample
declares the route as a `Resource` with `create:`. Those two do not fit
together today: `Resource`'s and `Resources`' `create:` must return
`FormOutcome`, which is a 303 redirect or a 422 page and nothing else
(ADR 0027 decision 4: "returning a plain page does not compile"), and
there is no `Post(…)` route value. A write action in the Cumulus table
cannot answer 200 with a page.

This does not block #302: every #302 criterion is about whether the POST
is accepted, and it is. It does bear on #308, which must either redirect
to a done page (app code, works today; whether a mail provider's
one-click client accepts a 303 was not checked) or wait for a decision
that extends ADR 0027 or ADR 0041. **This plan does not design that
API.** The orchestrator reports it upward so #308 does not find it mid-port.
The stand-in unsubscribe action in step 1 redirects; the test pins "the
action runs with no cookie", not the status #308 will choose.

## Milestone

**M3** (PRD §5: "subscriber signup / magic-link sessions / unsubscribe").
The Prose need: the subscribe form
(`prose-rails/app/views/subscriptions/_form.html.erb`) is rendered on
nearly every public page and posts to `SubscriptionsController#create`;
the one-click unsubscribe POST (RFC 8058) arrives with no cookie. #307
and #308 port these and need the framework's answer pinned first.

## ADR Coverage

**Complete for this issue. No new app-developer-facing API.** ADR 0041
decisions 3–6 cover every criterion, and they say the framework adds
none. Every type the
tests and docs use already exists and is covered: `StartFormToken`,
`Group(before:formToken:)`, `req.resetFormToken()` (ADR 0029 decision 7),
`FormTokenCheck.skip` and `TestBrowser` (ADR 0032), the `formToken: .skip`
marker in `cumulus routes` (ADR 0033 decision 7).

One thing is **not** covered by any ADR and is not built here: a write
action that answers 200 with a page, which ADR 0041 decision 4's
unsubscribe POST describes ("One gap found" above). It needs
`/design-api` before anyone builds it; it is #308's need, not a #302
criterion.

If the implementer finds a test in this plan failing against unchanged
framework code, that contradicts the probe: stop and report it. Do not
change `Sources/CumulusCore` behaviour, and do not add API, under this
issue.

## Files to Touch

Tests (new):

- `Tests/CumulusFixturesTests/PublicFormTokenTests.swift` — new suite
  "Public form tokens" with a test-file route table in ADR 0041's shape;
  pins the cookie lists and every POST outcome in the table above.

Tests (edited):

- `Tests/CumulusCoreTests/RouteTableCommandTests.swift` — one new case:
  a real `Resource` inside `Group(formToken: .skip)` inside
  `Group(before: StartFormToken())`, registered with
  `app.cumulus.routes`, formatted by `RouteTableFormat.lines` and printed
  by the command. The existing `marksFormTokenOptOuts` builds
  `RouteEntry` values by hand and so does not prove a `Resource` gets the
  marker.
- `Tests/CumulusCLITests/NewCommandTests.swift` — one new case pinning
  the README's new "Forms" section and the new sentence in "Routes".

Framework doc comments (no behaviour change):

- `Sources/CumulusCore/Security/StartFormToken.swift` — the type's `///`
  says "Cumulus creates it only where forms are, so public pages give
  visitors no cookie (ADR 0029 decision 7)". After ADR 0041 that is false
  as guidance. Reword: the cookie starts on the routes the filter guards;
  a site with public forms puts its public HTML group behind it and keeps
  feeds, sitemaps and other non-HTML routes in a group without it (ADR
  0041 decision 3). Add the public-group example beside the admin one.
- `Sources/CumulusCore/Routing/Group.swift` — the `formToken: .skip`
  paragraph says "such as a webhook". Add the second case: a mail
  provider's one-click unsubscribe POST, where a signed link is the
  credential (ADR 0041 decision 4), and that `.skip` belongs on that
  resource only.

Generated app:

- `Sources/cumulus/AppTemplate/README.md` — new `## Forms` section
  between "Routes" and "Run"; one sentence added to "Routes" about the
  `formToken: .skip` marker. Content in Order of Operations step 4.

ADRs (pointer notes only, in the style ADR 0041's PR used in ADR 0029
line 256 and ADR 0040's used in ADR 0026 line 269: an appended italic
parenthetical; no existing sentence is deleted or reworded):

- `docs/adr/0029-sessions-flash-auth.md` — three notes in decision 7 and
  one in "Rails analogue and the divergence". Exact text in step 5.
- `docs/adr/0032-form-token-test-browser-and-failure-page.md` — status
  line and two notes. Exact text in step 5.

Docs and ledger:

- `.claude/skills/cumulus-conventions/SKILL.md` — the "Forms are
  protected against forgery" list (about line 561): the first bullet says
  public pages outside the filter get no cookie, and the opt-out bullet
  names only webhooks. Bring both in line with ADR 0041 decisions 3
  and 4, and cite ADR 0041 in the list's heading line.
- `docs/issues/m3/README.md` — tick `- [ ] #302 — Core: form tokens on
  public forms` in "Progress — suggested order of work".
- `Sources/CumulusFixtures/README.md` — **only if** step 1's test file
  needs a note there; it does not under this plan (see below), so this
  file is not touched.

Not touched, on purpose:

- Everything else under `Sources/CumulusCore`, `Sources/CumulusTesting`,
  `Sources/CumulusView`.
- `Sources/CumulusFixtures/**` — the fixture app's own route table, its
  byte-pinned `layouts/public.html` (`FixtureTemplateTests`) and
  `FixtureAppTests`' five-row table pin stay as they are. The new suite
  keeps its own routes in the test file, the precedent
  `FormTokenIntegrationTests.swift` set (`NoteFormRoutes`).
- `Sources/cumulus/AppTemplate/app/config/routes.swift`,
  `configure.swift`, `app/views/layouts/application.html`, `compose.yaml`,
  `.env.example` — the generated app has no form and does not call
  `secrets.configure()`; the README tells the developer what to add.
- `docs/adr/0041-public-sessions-and-signed-tokens.md` — accepted; its
  uncompiled `Resource(show:, create:)` sample has the labels in an order
  Swift refuses (see Risks). Per `docs/adr/README.md` it is not edited;
  the PR body records the fact.

## Order of Operations

0. Branch from `origin/master` (`git fetch origin master`; this plan was
   written against `b907cc8`). Confirm `bin/check` is green before any
   edit, so a later failure is yours.

1. **`Tests/CumulusFixturesTests/PublicFormTokenTests.swift`.** No Mongo:
   nothing in it touches `req.db`, so the suite carries no
   `TestDatabase.isReachable()` gate. Boot with
   `withApp(configure: { app in try app.cumulus.secrets.configure(); try app.cumulus.routes(PublicSiteRoutes.self) })`,
   **not** `CumulusFixtures.configure` (that registers the fixture's own
   table and connects the database). Contents:

   - A file-`private` (or internal) `Template` struct for the public page,
     hand-written like `NoteFormPage` in `FormTokenIntegrationTests.swift`:
     a `<head>` writing `context.csrfMetaTags` and a
     `<form method="post" action="/subscriptions">` writing
     `context.csrfTokenField`.
   - Controllers, each action returning a **concrete** type
     (`Rendered<PublicPage>`, `RenderedXML<FeedsNotes>`,
     `RenderedXML<SitemapsNotes>`, `RenderedText<RobotsIndex>`,
     `FormOutcome`), never `some AsyncResponseEncodable`: Swift 6.2.4
     hangs compiling a `some`-over-file-private-type action passed to a
     route initializer (#194). The feed, sitemap and robots actions render
     the fixture's already-compiled templates
     (`FeedsNotes(siteName:baseURL:notes:)`,
     `SitemapsNotes(baseURL:notes:)`,
     `RobotsIndex(blockCrawlers:sitemapURL:)`) with `notes: []`.
     Name the subscribe controller so `Resources` derives `/subscriptions`
     from it (`SubscriptionsController`; the segment is the type name
     minus `Controller`, snake-cased), or adjust the paths below.
   - Write actions record that they ran (the `RouteLog`-style recorder
     pattern is in `CumulusCoreTests`, which this target cannot import;
     a small `final class … : Sendable` holding a `Mutex<[String]>`, the
     house lock idiom, or distinct redirect targets/flash notices per
     action, is enough). Every "the action did not run" assertion below
     needs it, and so does every "the action ran" one: a 303 alone does
     not say which action answered.
   - The route table, ADR 0041's shape:

     ```swift
     private enum PublicSiteRoutes: RouteDefinition {
         static let root = Root(PublicPagesController.home)

         static var body: some RouteContent {
             CumulusCore.Group(before: LoadSiteContext(), StartFormToken()) {
                 root
                 Resources(create: SubscriptionsController.create)
                 Resource(
                     "email_preferences", show: EmailPreferencesController.show,
                     update: EmailPreferencesController.update)
                 CumulusCore.Group(formToken: .skip) {
                     Resource(
                         "unsubscribe", create: UnsubscribesController.create,
                         show: UnsubscribesController.show)
                 }
             }
             CumulusCore.Group(before: LoadSiteContext()) {
                 Get("feed.xml", FeedsController.feed)
                 Get("sitemap.xml", FeedsController.sitemap)
                 Get("robots.txt", FeedsController.robots)
             }
         }
     }
     ```

     Write `CumulusCore.Group` if the file imports CumulusData or
     MongoKitten, which also declare a `Group` (ADR 0024); the probe did.
     `create:` comes before `show:` in `Resource`'s initializer. This
     exact table compiled and ran in the probe.

   Cases (names are the issue's where it gives one):

   - `publicPageCookies` — `GET /` with no cookies: status 200;
     `response.headers[.setCookie].count == 1`; that header has the prefix
     `form_token=` and the suffix `; Path=/; HttpOnly; SameSite=Lax`, and
     contains neither `Expires=` nor `Max-Age=` (a session cookie);
     `browser.absorb` then gives a non-nil `formToken`, and the body
     contains the hidden field with the same token. Then `GET /` again
     with `browser.headers`: `headers[.setCookie]` is empty and the page
     carries the same token.
   - `feedCookies`, parameterised over `/feed.xml`, `/sitemap.xml`,
     `/robots.txt` — once with no headers and once with the headers of a
     browser that loaded `/`: status 200, `headers[.setCookie].isEmpty`
     both times, and the `Content-Type` is the non-HTML one
     (`application/rss+xml; charset=utf-8`, the XML type, `text/plain…`:
     read the exact strings from `RenderedXML.contentType` /
     `RenderedText` rather than this plan).
   - `subscribeFromALoadedPage` — `GET /` into a `TestBrowser`, then
     `POST /subscriptions` with `browser.headers` plus
     `Content-Type: application/x-www-form-urlencoded` and body
     `email=a%40b.c`: 303 and the action ran. The token travels in
     `X-CSRF-Token`, which `TestBrowser` read from the page's meta tag.
     A second request sends the token as the `authenticity_token` body
     field with only the `Cookie` header (no `X-CSRF-Token`): 303. That
     is the no-JavaScript form submit.
   - `subscribeWithNoPriorGet` — `POST /subscriptions`, form content type,
     no cookie, no token: 422, `Content-Type: text/html; charset=utf-8`,
     body contains `The change you wanted was rejected.`,
     `headers[.setCookie].isEmpty`, the action did not run.
   - `crossSitePost`, parameterised over "no cookie" and "the victim's
     cookie" — `Origin: https://evil.example`, no `X-CSRF-Token`, no
     `authenticity_token`; in the second case the `Cookie` header of a
     browser that loaded `/`: 422, no `Set-Cookie`, the action did not
     run.
   - `oneClickUnsubscribe` — `POST /unsubscribe?token=abc` with **no
     `Cookie` header**, form content type and body
     `List-Unsubscribe=One-Click` (the RFC 8058 body): 303 and the
     unsubscribe action ran. Also the bare POST with no body and no
     content type: the action ran. This passes through the hidden
     `_method` reader (`MethodOverride.choice`), which must read "no
     `_method`" from that body and pick `create`.
   - `unsubscribePageStillStartsTheToken` — `GET /unsubscribe?token=abc`
     with no cookies sets the one `form_token` cookie (decision 4: "the
     filters still run under `.skip`").
   - `preferencesKeepTheCheck` — `PATCH /email_preferences` with no token:
     422 and the action did not run; with the headers of a browser that
     loaded `GET /email_preferences`: 303.
   - `routeTableMarksOnlyUnsubscribe` — from `app.cumulus.routeTable`:
     `checksFormToken` is `true` for `POST /subscriptions`, `PATCH` and
     `PUT /email_preferences`, `false` for `POST /unsubscribe`; the three
     feed rows' `filters` are `["LoadSiteContext"]` and the public rows'
     are `["LoadSiteContext", "StartFormToken"]`.

   Verify: `swift test --filter PublicFormTokenTests`.

2. **`RouteTableCommandTests`: a `.skip` `Resource` end to end.** Add a
   small route table in that file (controllers return `FormOutcome` and a
   concrete `Rendered<FormTokenPage>`; `FormTokenPage` is the internal
   template in `Tests/CumulusCoreTests/FormTokenTestSupport.swift`):

   ```swift
   CumulusCore.Group(before: StartFormToken()) {
       CumulusCore.Group(formToken: .skip) {
           Resource("unsubscribe", create: X.create, show: X.show)
       }
   }
   ```

   New case "marks a Resource inside Group(formToken: .skip)": boot with
   `secrets.configure()` and `routes(_:)`, then assert
   `RouteTableFormat.lines(app.cumulus.routeTable)` equals exactly

   ```
   POST  /unsubscribe  <Controller>#create  StartFormToken, formToken: .skip
   GET   /unsubscribe  <Controller>#show    StartFormToken
   ```

   (POST first: `Resource.collect` registers `create` before `show`; the
   GET row has no marker because a GET is never checked; column widths
   follow the controller's name), and that running
   `app.asyncCommands.commands["routes"]` through `CapturingConsole`
   prints the same lines (the shape `printsThroughTheConsole` uses).
   `Vapor.Routes` makes a bare `Routes` ambiguous in this file; name the
   table something else.

   Verify: `swift test --filter RouteTableCommandTests`.

3. **Doc comments** in `StartFormToken.swift` and `Group.swift` as listed
   under Files to Touch. Keep both Rails analogues. Verify: `swift build`
   (warnings are errors) and `swift format lint --strict` on the two
   files.

4. **`Sources/cumulus/AppTemplate/README.md`.**

   In "Routes", after "then the filters and the param check.", add that a
   non-GET row whose form-token check is off ends its filters with
   `formToken: .skip`.

   New `## Forms` section between "Routes" and "Run". It must say, in
   plain prose with one Swift block:

   - every non-GET route in `Routes` checks a form token; a missing or
     wrong one answers a 422 page and the action does not run;
   - the token starts where `StartFormToken()` runs: wrap every HTML page
     that renders a form, **or that links to one through the layout**, in
     `Group(before: StartFormToken())`. For a site with public forms that
     is the whole public group; a visitor's first page then sets one
     session cookie, `form_token`;
   - keep feeds, sitemaps, `robots.txt` and the health route outside that
     group: they render no form and should set no cookie;
   - the layout already writes `{ context.csrfMetaTags }`; put
     `{ context.csrfTokenField }` first inside every non-GET `<form>`;
   - `Group(formToken: .skip) { … }` is for a request that cannot carry a
     token (a webhook, a mail provider's one-click unsubscribe POST).
     Whatever is inside needs its own credential, such as a signed link.
     Do not use it to make a browser form work;
   - the token is a signed cookie, so `configure` must call
     `try app.cumulus.secrets.configure()` before
     `try app.cumulus.routes(Routes.self)`, and outside development and
     testing the app then needs `SECRET_KEY_BASE` (point at
     `.env.example` and the commented line in `compose.yaml`; do not
     repeat their text);
   - tests keep the check on: load the page into a `TestBrowser`
     (`CumulusTesting`) and send `browser.headers` with the write.

   The Swift block is the route shape of step 1's table, with placeholder
   controller names, and uses only spellings step 1 compiles:
   `Group(before: StartFormToken()) {`, `Group(formToken: .skip) {`,
   `Resource("unsubscribe", create: …, show: …)`,
   `Get("feed.xml", …)`. README code is not compiled, which is why it
   must mirror a table that is.

   Mind the existing README scans in `NewCommandTests`: the prune/force
   scan cuts only the "When `db prepare` fails at start" section, so the
   new section must not contain `--force` or `--prune`; `__APP_NAME__` /
   `__DATABASE_NAME__` are the only placeholders.

   Add to `NewCommandTests` a case "the README says where the form token
   starts": generate into a temp dir (the shape
   `readmeSaysWhatAFailedPrepareLooksLike` uses), require the
   `\n## Forms\n` heading between `\n## Routes\n` and `\n## Run\n`, and
   pin by content inside the section: `Group(before: StartFormToken()) {`,
   `Group(formToken: .skip) {`, `{ context.csrfTokenField }`,
   `{ context.csrfMetaTags }`, `try app.cumulus.secrets.configure()`,
   `SECRET_KEY_BASE`, `form_token`, `TestBrowser`, `422`; and that the
   "Routes" section contains `formToken: .skip`.

   Verify: `swift test --filter NewCommandTests`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`.

5. **ADR pointer notes.** Append only; delete and reword nothing.

   `docs/adr/0029-sessions-flash-auth.md`, decision 7:
   - after "Public routes outside it give visitors no cookie." add
     `*(ADR 0041 decision 3: an app with public forms puts its public HTML group behind the filter; feeds, sitemaps and robots stay outside and set no cookie.)*`
   - after "`Group(formToken: .skip)` opts out, for webhooks." add
     `*(ADR 0041 decision 4: also for a one-click unsubscribe POST, where a signed link is the credential.)*`
   - the *Rejected* paragraph already carries ADR 0041's note. Extend that
     note, not the paragraph, with: `#302 pins it: Tests/CumulusFixturesTests/PublicFormTokenTests.swift.`
   - "Rails analogue and the divergence", after "CSRF tokens start on
     chosen routes, not on every page." add
     `*(ADR 0041: the chosen routes may be the whole public group.)*`
   - "Known gaps", after the "the form token is the same in every form…"
     item, add `*(ADR 0041: these gaps now apply to public pages too.)*`

   `docs/adr/0032-form-token-test-browser-and-failure-page.md`:
   - status line: append `; extended by 0041 decisions 3 and 4 (public pages start the token; `.skip` for one-click unsubscribe)`
   - under "The surface", after the `webhooks/stripe` sample, add
     `*(ADR 0041 decision 4 adds a second use: the one-click unsubscribe resource.)*`
   - "Consequences", after the "Not decided here…" item, add
     `*(Both shipped: the layout in #212, the routes marker in ADR 0033 decision 7. ADR 0041 decision 3 then put public pages behind `StartFormToken`; #302 pins that with `TestBrowser` and pins the marker for a `Resource`.)*`

   Check each claim before writing it (`grep -n "csrfMetaTags"
   Sources/cumulus/AppTemplate/app/views/layouts/application.html`; ADR
   0033 decision 7's heading). `docs/adr/README.md`'s index is unchanged.

6. **`.claude/skills/cumulus-conventions/SKILL.md`**, the forgery list:
   - heading line: cite ADR 0041 decision 3 beside ADR 0029 and ADR 0032;
   - first bullet: keep the mechanism (the filter sets the cookie; routes
     outside it set none and render empty CSRF members) and add the rule:
     with public forms, the public HTML group goes behind the filter, and
     feeds, sitemap, robots and `/up` stay in groups without it;
   - opt-out bullet: "a webhook, or a one-click unsubscribe POST whose
     signed link is the credential (ADR 0041 decision 4); never a browser
     form".

7. **Ledger.** Do not file the gap issue or comment on #308: the
   orchestrating session hands the gap under "One gap found" to the
   session that owns #307/#308. In `docs/issues/m3/README.md`
   "Progress — suggested order of work", tick `#302` only.

8. **Gate.** `bin/check`, then
   `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
   (the generator's template changed). State both results in the PR body,
   with: the follow-up issue's number; criterion 4 struck (ADR 0041 decisions 5 and 6); the layout
   needed no change; ADR 0032 had no contradicted sentence; ADR 0041's
   `Resource(show:, create:)` sample order is not valid Swift and was not
   edited. The commit body names M3.

## Test Strategy

Swift Testing throughout; no mocked driver (nothing here touches Mongo).

- **`PublicFormTokenTests`** (new, `Tests/CumulusFixturesTests`), suite
  "Public form tokens", cases as listed in step 1: `publicPageCookies`,
  `feedCookies` (3 paths × with/without the browser's cookies),
  `subscribeFromALoadedPage`, `subscribeWithNoPriorGet`, `crossSitePost`
  (2 arguments), `oneClickUnsubscribe`,
  `unsubscribePageStillStartsTheToken`, `preferencesKeepTheCheck`,
  `routeTableMarksOnlyUnsubscribe`. Requests go through `app.testing()`
  and `TestBrowser`, the token read from the page (ADR 0032 decision 1).
  The cookie assertions count **all** `Set-Cookie` headers
  (`response.headers[.setCookie]`), not only those named `form_token`:
  "exactly one" and "none" are the claims.
- **`RouteTableCommandTests`** (edited): one case, exact lines, for a
  real `.skip` `Resource`.
- **`NewCommandTests`** (edited): one case pinning the README section by
  content. The gated nested build
  (`CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`) must
  still pass; the generated app's Swift does not change.
- **Mutation check the implementer runs once and reports** (not
  committed): in the test table, (1) drop `StartFormToken()` from the
  public group — `publicPageCookies` and `subscribeFromALoadedPage` must
  fail; (2) add `StartFormToken()` to the feeds group — `feedCookies`
  must fail; (3) remove the `Group(formToken: .skip)` wrapper —
  `oneClickUnsubscribe` and `routeTableMarksOnlyUnsubscribe` must fail;
  (4) wrap `Resources(create: SubscriptionsController.create)` in
  `.skip` — `subscribeWithNoPriorGet` and `crossSitePost` must fail.
  A case that survives its mutant is not pinning what it claims.
- **No existing test or golden changes.** `FixtureAppTests`' five-row
  table, `FixtureTemplateTests`' layout bytes and every
  `Tests/CumulusCLITests/Goldens/**` file stay as they are; if one needs
  editing, something outside this plan was touched.
- **Linux.** No new platform-sensitive code, but the new test file has
  file-private templates beside controllers, the #194 shape. Concrete
  return types avoid it; if a `swift:6.2-noble` container is available,
  build the test tree there once with a timeout
  (`timeout 1800 swift build --build-tests`) and report it. If Docker is
  not reachable, say so in the PR body.

## Non-Goals

- **No framework behaviour change and no new API**: no `Origin` or
  `Sec-Fetch-Site` check, no `RequestLocal.valueIfSet`, no
  `req.secrets`, no subscriber-session or identity type, no cookie
  lifetime option, no per-form token masking, no lazily fetched token
  (ADR 0041 decisions 3, 5, 6 and their *Rejected* lists).
- **Do not add `StartFormToken()` or `secrets.configure()` to the
  `cumulus new` template's `routes.swift` / `configure.swift`.** The
  generated app has no form; adding them makes every new app need
  `SECRET_KEY_BASE` in production. ADR 0041 asks for the README only.
- **Do not change the fixture app** (`Sources/CumulusFixtures`): no new
  routes, controllers, views or layout edits. Its README's growth rule
  applies and a test-file table is enough.
- **No subscriber, subscription, unsubscribe or preferences code** beyond
  the stand-in controllers in the test file. `ResumeSubscriberSession`,
  `Current.subscriber`, `UnsubscribeLink` and the real controllers are
  #307 and #308, in prose-swift.
- **No rate limiting, CAPTCHA or page caching** (issue's Out of scope).
  The M4 rule "a cached fragment must never contain the CSRF members" is
  ADR 0041's instruction to the cache's design issue; do not write it
  into the README or build a guard for it.
- **No rewriting of accepted ADR sentences**, and no edit to ADR 0041.
  Pointer notes only.
- **No change to the 422 page**, its wording, or `public/422.html`
  handling (ADR 0032 decision 2, ADR 0039 decision 6).
- **Do not fix `TestBrowser`'s `Character`-based cookie parsing** or any
  other nearby wart noticed on the way; file an issue instead.

## Risks

- **ADR 0041's sample does not compile as written.**
  `Resource(show:, create:)` has the labels out of order (`create:`
  precedes `show:` in `Resource.init`), and `Resource` needs its name as
  the first argument. The ADR says its samples were not compiled. Tests
  and the README use the real order. #307/#308 will meet the same thing.
- **`some` return types hang the Linux compiler (#194).** With CI off,
  nothing catches it. Use concrete return types in both test files.
- **README code is not compiled.** A wrong label order or spelling there
  ships to every new app. Mitigation: the block mirrors step 1's
  compiled table, and the `NewCommandTests` pins hold the load-bearing
  lines.
- **The `.skip` POST sets a cookie.** Under `.skip` the filters still
  run, so a cookie-less one-click POST is answered with a `form_token`
  `Set-Cookie` (probe result above). That follows from ADR 0041
  decision 4 ("the filters still run") and is harmless to a mail
  provider, but do not write a "sets no cookie" assertion for that
  request. Likewise a 303 from `.redirect(to:notice:)` carries a `flash`
  cookie: assert `Set-Cookie` lists only on the GETs and on the 422s.
- **ADR 0041's "POST renders the done page" has no spelling** (see "One
  gap found"). If a reviewer asks this PR to make the unsubscribe
  stand-in answer 200, the answer is the follow-up issue, not a new
  `FormOutcome` case here.
- **Parallel work.** #303/#304 and others edit
  `Sources/cumulus/AppTemplate/README.md` and `NewCommandTests.swift`;
  keep the README edit to one new section and one sentence so a rebase
  is mechanical.
- **Scope pressure.** The issue is labelled `complexity:high` and titled
  "whatever the public-session ADR asks of the framework". The ADR asks
  for no code. A reviewer may expect more; the PR body should lead with
  the ADR's Consequences entry.

## Complexity Assessment

**medium** — lower than the issue's `complexity:high` label, which was
set before ADR 0041 decided on no new API: the work is one new test
suite, two small test additions, doc comments, a README section and
pointer notes, with no behaviour change, and the only real hazards are
the Linux `some` hang and keeping uncompiled README code true.

## Amendment (2026-12-09): the #308 gap is fixed in this PR

At the user's request, the gap under "One gap found" is closed here instead of
being filed. ADR 0044 adds `Post`, a route that boots only inside
`Group(formToken: .skip)` and whose action may answer 200, as RFC 8058 §3.1
requires. The unsubscribe stand-in, the generated README, the `Group` docs, the
conventions skill, and pointer notes in ADR 0041 and ADR 0032 now use
`Get` plus `Post`. The new tests are in `Tests/CumulusCoreTests/PostRouteTests.swift`.
