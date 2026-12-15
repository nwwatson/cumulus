# Issue #394: Core/View: Turbo Stream responses, Accept negotiation and the stream outcome (per the ADR from draft 01)

Planned 2026-12-15 against `origin/master` d779901 on branch
`automated/issue-394-turbo-streams-082deb`. The worktree has no `.build`, so
the first build is cold.

## Understanding

Build what ADR 0063 (`docs/adr/0063-turbo-stream-responses.md`, accepted)
assigns to #394, and nothing else:

- `TurboStream.append(_:_:)` and `.replace(_:_:)` in CumulusView;
- `FormOutcome.stream(_:orRedirect:notice:alert:)` in CumulusCore, answered
  200 with a stream body when `Accept` names `text/vnd.turbo-stream.html`,
  and as `.redirect(to:notice:alert:)` otherwise;
- `RoutePath.anchor(_:)`;
- `HTTPMediaType.turboStream`;
- `TestBrowser.turboStreamHeaders` and `RenderedTurboStreams` in
  CumulusTesting;
- one stream-answering action in the fixture app, tested end to end.

The issue body predates the ADR. The caller's brief says the ADR wins. Every
place they disagree:

| # | Issue criterion | ADR 0063 | This plan |
|---|---|---|---|
| 1 | "`remove` has no template" | Decision 1: only `append` and `replace`. `remove` is added when a port pulls it. | No `remove`. `streamActionsRender` covers `append` and `replace`. |
| 2 | "The invalid stream answer is 422 and the valid one is 200" | Decision 2: a stream answer is 200, success or failure. Decision 3 rejects `.invalid(stream:html:)`. | `streamStatusCodes` pins 200 for a success stream and for a failure stream (a form replaced with its errors), and pins that `.invalid` still answers a stream request with the 422 page. |
| 3 | "gets the HTML fallback (303 or page)" | Decision 2: the fallback is always the 303. | No page fallback. |
| 4 | "If draft 01's ADR keeps a JSON outcome, it is implemented and tested here" | Decision 6 keeps it (`json:` on `.redirect` and `.invalid`) and assigns the build to #403. | Not built here. The PR body says so and points at #403. |
| 5 | Sketch: `.stream({ $0.replace(…) }, orRedirect:)` (a builder closure) | Decision 1: a variadic list of values. | Values. |
| 6 | "`TestBrowser` can send a stream request and expose the parsed actions" | Decision 7: `TestBrowser` sends no requests (ADR 0032). It gains `turboStreamHeaders`; `RenderedTurboStreams` does the parsing. | As the ADR. |
| 7 | "Flash behaviour on a stream answer matches the ADR" | Decisions 4 and 5: the stream answer shows no flash, does not consume the incoming one, and ignores `notice:`/`alert:`. | Tested as written there. |
| 8 | "A write action still cannot return a plain 200 page … extending ADR 0027's probe" | Decision 3: `.stream` takes `TurboStream` values, never a `Rendered` page. | A new compile-fail fixture passes a `Rendered` page to `.stream`. The two existing fixtures stay and still pass. |
| 9 | "`vendor/README.md`" | — | The file is `Sources/cumulus/AppTemplate/vendor/README.md`. It already records `turbo.min.js` as 8.0.23, and the file's banner says `Turbo 8.0.23`. No edit is needed. The PR records the check. |
| 10 | (none) | Decision 2: no public `req.acceptsTurboStream`. | The test is `internal` to CumulusCore. |

Details the ADR leaves open, and the choice this plan makes for each. None
adds or changes a public signature the ADR shows. If the reviewer thinks one
needs a decision record, it gets a new extends-ADR. Take its number from
`ls docs/adr` and from open PRs, and **do not use 0066**, which another
session has claimed.

- **`TurboStream`'s rendering method is `package`**, not `public`:
  `package func render(into buffer: inout HTMLBuffer, context: RenderContext)`.
  CumulusCore and the test targets reach it; apps don't. The ADR's surface
  block shows only the two factories. `HTMLBuffer.withUnsafeBytes` is the
  precedent for `package`.
- **Streams are written back to back**, with no separator.
- **`.stream(orRedirect:)` with no streams compiles** (it is variadic). It
  answers a stream request with 200 and an empty body, which Turbo ignores.
  No precondition and no second overload.
- **The `Accept` test** is: some entry's type is `text` and subtype is
  `vnd.turbo-stream.html`, compared ignoring case, with `q` absent or
  greater than 0. Wildcards (`*/*`, `text/*`) do not count; the ADR lists
  `*/*` as a redirect. Do not use `HTTPMediaType ==` for this: Vapor's `==`
  treats `*` as matching anything (see `hasURLEncodedForm` in
  `Sources/CumulusCore/Forms/Request+Form.swift`, which avoids it for the
  same reason).
- **`RenderedTurboStreams`** is a `RandomAccessCollection` whose `Element`
  is the tuple the ADR writes, `(action: String, target: String, html:
  String)`. Its error is a `package enum`, as `RenderedFormError` is.
  Probed on 6.4.2 and 6.2.4: the conformance, `streams.map(\.action)`,
  `streams[0].target` and `Sendable` all compile warning-free.
- **`RoutePath.anchor`** edge cases, in step 2.

## Milestone

M4 (PRD §5: "comment/love flows work without full page loads"). The Prose
need: `comments_controller.rb:12-45`, `loves_controller.rb:8-21` and
`subscriptions_controller.rb:5-16` each answer `format.turbo_stream` with an
HTML redirect as the twin. Ports #398, #399 and #400 are blocked on this.

## ADR Coverage

ADR 0063 (accepted 2026-12-15) covers every app-facing name this issue adds.
It amends ADR 0027 decision 4, and the pointer note in ADR 0027 is already
on master. ADR 0032 decision 1 (`TestBrowser` sends no requests) and
ADR 0023 (public type names) constrain the work. No new ADR is planned.

## Files to Touch

Source:

- `Sources/CumulusView/TurboStream.swift` (new) — the `TurboStream` value,
  its two factories and the `package` render method.
- `Sources/CumulusCore/FormOutcome.swift` — a `.stream` case in the private
  `Kind`, the public `stream(_:orRedirect:notice:alert:)` factory, and the
  negotiation in `encodeResponse(for:)`. Update the type's doc comment: the
  outcome table is now three rows.
- `Sources/CumulusCore/TurboStreamNegotiation.swift` (new; or the bottom of
  `FormOutcome.swift` if it stays under about 30 lines) — the public
  `HTTPMediaType.turboStream` and the internal
  `Request.acceptsTurboStream`.
- `Sources/CumulusCore/Routing/RoutePath.swift` — `anchor(_:)`, a fragment
  encoder, and `query(_:)` placing the query before an existing fragment.
- `Sources/CumulusTesting/TestBrowser.swift` — `turboStreamHeaders`, and the
  type's doc comment gains the stream request example.
- `Sources/CumulusTesting/RenderedTurboStreams.swift` (new) — the reader and
  its `package` error enum.
- `Sources/CumulusFixtures/views/components/reminder_form.html` (new) — the
  `<form id="reminder_form">` moved out of the edit page, so it can be
  streamed. Compiles to `ReminderForm`.
- `Sources/CumulusFixtures/views/reminders/edit.html` — uses
  `<ReminderForm … />` in place of the inline form.
- `Sources/CumulusFixtures/Controllers/RemindersController.swift` —
  `update`'s success answer becomes `.stream(.replace("reminder_form", …),
  orRedirect:)`. Its `.invalid` branch is unchanged.
- `Sources/CumulusFixtures/README.md` — inventory: four components, and what
  `update` now answers.

Tests:

- `Tests/CumulusViewTests/TurboStreamTests.swift` (new).
- `Tests/CumulusCoreTests/TurboStreamOutcomeTests.swift` (new).
- `Tests/CumulusCoreTests/RenderedTurboStreamsTests.swift` (new).
- `Tests/CumulusCoreTests/RoutePathTests.swift` — anchor cases.
- `Tests/CumulusCoreTests/TestBrowserTests.swift` — `turboStreamHeaders`.
- `Tests/CumulusDataTests/CompileFail/routes-stream-outcome-takes-no-page.swift`
  (new) — the compile-fail fixture.
- `Tests/CumulusDataTests/CompileFailTests.swift` — one new `@Test`, and the
  suite doc comment names the new fixture.
- `Tests/CumulusDataTests/PublicTypeNameTests.swift` — CumulusTesting's
  pinned public names gain `RenderedTurboStreams` (lines 240-245 and 292;
  "five public types" becomes six).
- `Tests/CumulusFixturesTests/ReminderFormRequestTests.swift` — the
  end-to-end stream test.

Docs:

- `.claude/skills/cumulus-conventions/SKILL.md` — the `FormOutcome` bullet
  (near line 583) gains `.stream` and `RoutePath.anchor`. The testing
  bullets (near lines 659 and 968) gain `turboStreamHeaders` and
  `RenderedTurboStreams`. This is where app-test helpers are documented,
  beside their `///` comments.
- `docs/issues/m4/README.md` — tick `- [ ] #394 (06-core-turbo-stream-responses)`.

Not touched: `Package.swift` (the `CompileFail` directory is excluded as a
whole, and no target gains a dependency), anything under
`Sources/cumulus/AppTemplate/` (so the generator tests need no run), and
`docs/adr/`.

## Order of Operations

1. **`TurboStream` (CumulusView).**
   - A `public struct TurboStream: Sendable` holding a private action (a
     two-case enum, or a `StaticString`), a `String` target and
     `any Template`.
   - `public static func append(_ target: String, _ content: some Template) -> TurboStream`
     and the same for `replace`. Nothing renders when the value is made.
   - `package func render(into:context:)` writes exactly
     `<turbo-stream action="append" target="` + `buffer.escaped(target)` +
     `"><template>` + the template's own `render(into:context:)` +
     `</template></turbo-stream>`. Literal parts go through
     `buffer.raw(_: StaticString)`. No newline anywhere.
   - `///` on the type: the Rails analogue (turbo-rails' `turbo_stream` tag
     builder), that the target is an element id the template wrote, and the
     layout warning from ADR decision 4 (a page template that declares
     `@layout` renders its layout inside `<template>`; stream components).
   - Verify: `swift build --target CumulusView`, then step 6's
     `TurboStreamTests`.

2. **`RoutePath.anchor(_:)`.**
   - `public func anchor(_ id: String) -> RoutePath`, documented with
     `post_path(post, anchor: "comment_1")`.
   - The id is percent-encoded outside RFC 3986's fragment set: unreserved,
     the sub-delims `!$&'()*+,;=`, and `: @ / ?` are kept; everything else
     is encoded, including `#`, `%`, a space, `"` and non-ASCII bytes.
     Encoding `%` matches what `query(_:)` does with values.
   - A path that already has a fragment has it replaced. The first `#` in
     `description` is the delimiter: path segments and query values are
     encoded, so a `#` never appears raw before it.
   - An empty id returns `self`, as `query(_:)` does with no pairs.
   - `query(_:)` called after `anchor(_:)` puts the query before the
     fragment (`/posts/a?page=2#c1`). Without this, the call order silently
     builds a URL whose query is part of the fragment. This is a small
     change inside `query(_:)`. Its existing tests must pass unchanged.
   - Verify: the new `RoutePathTests` cases.

3. **Negotiation and the outcome (CumulusCore).**
   - `extension HTTPMediaType { public static let turboStream }`: type
     `text`, subtype `vnd.turbo-stream.html`, parameters
     `["charset": "utf-8"]`. With one parameter, `serialize()` gives
     `text/vnd.turbo-stream.html; charset=utf-8` deterministically.
   - `extension Request { var acceptsTurboStream: Bool }`, internal, using
     the rule in Understanding over `headers.accept`.
   - `FormOutcome.Kind` gains `case stream([TurboStream], RoutePath)`.
   - `encodeResponse(for:)`, `.stream` case:
     - When `request.acceptsTurboStream`: build the context with
       `request.application.assets.renderContext(for: request, csrfToken: request.signedCookies[FormToken.cookieName])`
       and the default (empty) flash. Render each stream into one
       `HTMLBuffer`. Copy the bytes into the body the way `Rendered` does
       (`buffer.withUnsafeBytes` into `request.byteBufferAllocator`). Status
       200, `contentType = .turboStream`. Do not call
       `request.consumeFlash()`. Do not write `request.flash`.
     - Otherwise: exactly the `.redirect` path, flash included. Move the
       existing `.redirect` body into one private function both cases call,
       so they cannot drift.
   - `///` on `stream`: the Rails `respond_to` analogue, the three-row
     table, that `notice:` and `alert:` are for the redirect only (decision
     5), that a stream shows a message by putting it in the streamed markup,
     and one of the ADR's examples.
   - Verify: `swift build`, then step 6's `TurboStreamOutcomeTests`.

4. **CumulusTesting.**
   - `TestBrowser.turboStreamHeaders`: `headers` plus
     `Accept: text/vnd.turbo-stream.html, text/html, application/xhtml+xml`,
     the exact value Turbo 8.0.23 sends.
   - `RenderedTurboStreams`: `public init(_ body: String) throws`, and the
     collection described in Understanding. It reads this grammar and
     nothing else, scanning UTF-8 bytes (not `Character`s, for the reason on
     `TestBrowser.decodeReferences`):

     ```
     body   := stream*
     stream := <turbo-stream action="A" target="T"><template>H</template></turbo-stream>
     ```

     - `A` and `T` run to the next `"`. `T` is decoded with
       `TestBrowser.decodeReferences`. `H` is returned as written.
     - `H` ends at the `</template>` that balances the opening one: count
       `<template` followed by `>`, whitespace or `/` as an open, and
       `</template>` as a close. A streamed component may contain its own
       `<template>`.
     - An empty body is an empty collection. Anything else that does not
       match throws: text before, between or after streams (whitespace
       included), an HTML page, a stream cut short.
     - Document on the type what it does not model: `<template` written
       inside a comment, a `<script>` or an attribute value within `H` is
       miscounted. Say, as `RenderedForm` does, that it reads markup
       CumulusView wrote and is not an HTML parser.
   - Verify: `RenderedTurboStreamsTests`, `TestBrowserTests`.

5. **Fixture app.**
   - Move the `<form id="reminder_form">…</form>` from
     `views/reminders/edit.html` into `views/components/reminder_form.html`
     with `@template(reminder: Reminder, notes: [Note], errors: [String])`.
     Keep `{ context.csrfTokenField }`, the `_method` field, `FormErrors`
     and `ReminderFields` inside it. `edit.html` invokes it.
   - `RemindersController.update` success:
     `.stream(.replace("reminder_form", ReminderForm(reminder: reminder, notes: notes, errors: [])), orRedirect: Routes.reminders.editPath(id))`.
     It loads `notes` on that path as the invalid branch already does. The
     `.invalid` branch stays.
   - The route table does not change, so `FixtureAppTests`' five-row pin
     stays as it is.
   - Verify: the existing `ReminderFormRequestTests`,
     `ReminderFormRoundTripTests` and `FixtureTemplateTests` pass unchanged
     (they send no stream `Accept`, so `update` still answers 303), then the
     new test in step 6.

6. **Tests** (Test Strategy below). Write each suite with the step it
   covers; this step is where the whole set is run together.

7. **Compile-fail fixture.** Needs a debug build first; the harness reads
   `.build/debug`.

8. **Docs:** `SKILL.md`, the fixture README, and the M4 ledger tick.

9. **Check the vendored Turbo.**
   - Confirm `head -3 Sources/cumulus/AppTemplate/vendor/javascript/turbo.min.js`
     says `Turbo 8.0.23` and the README table says 8.0.23.
   - Read-level evidence for the PR body, already confirmed while planning
     by slicing the minified file:
     - `FormSubmission.prepareRequest` calls
       `acceptResponseType(StreamMessage.contentType)` when
       `requestAcceptsTurboStreamResponse` is true, which is `!isSafe` (any
       non-GET) or a `data-turbo-stream` attribute.
     - `acceptResponseType` prepends to the default
       `Accept: text/html, application/xhtml+xml`.
     - `StreamObserver.inspectFetchResponse` listens for
       `turbo:before-fetch-response`, and when the response's content type
       starts with `text/vnd.turbo-stream.html` it calls `preventDefault()`
       and applies the streams, at any status.
   - **By hand, in a browser.** The fixture app is a library and cannot be
     served, so use a scratch `cumulus new --path` app in a temporary
     directory (not committed) or prose-swift. Give it one form whose action
     returns `.stream(.append(…), orRedirect:)`. Run it and submit the form.
     - In the network panel: the request's `Accept` starts with
       `text/vnd.turbo-stream.html`; the response is 200 with
       `Content-Type: text/vnd.turbo-stream.html; charset=utf-8`; the
       element appears with no navigation.
     - Submit a second time from the same page, to show the token still
       passes.
     - With JavaScript off: a 303, then the page.
   - Record what was seen, the browser and the date in the PR body. **If the
     implementer has no browser to drive, the PR body says the check was not
     done and leaves that acceptance box for the owner.** It does not claim
     it from the code reading above.

10. **Gate.** `bin/check`. Then build the test tree in a `swift:6.2-noble`
    container on its native filesystem with a timeout (CI is disabled; a new
    test file with controllers is where the 6.2.4 hang noted in #194 has
    shown up before). State both results in the PR body.

## Test Strategy

Swift Testing throughout. No golden files change: the template compiler is
not touched. No test mocks the driver; the one Mongo-backed test is in the
fixture suite, which already skips when Mongo is absent.

**`Tests/CumulusViewTests/TurboStreamTests.swift`, suite "TurboStream"**
(hand-written `Template` structs, no request):

- `streamActionsRender` — `append` and `replace`, each compared to the whole
  expected string.
- `targetIsAttributeEscaped` — target `a"b<c&d` renders
  `target="a&quot;b&lt;c&amp;d"`.
- `templateHTMLIsWrittenRaw` — the template's markup is not escaped inside
  `<template>`, and a value the template escaped stays escaped once.
- `streamsRenderInOrder` — two streams into one buffer, back to back.
- `rendersWithTheGivenContext` — a template writing
  `context.csrfTokenField` and `context.assetPath("a.css")`, rendered with
  `RenderContext(assetPaths:csrfToken:)`.

**`Tests/CumulusCoreTests/TurboStreamOutcomeTests.swift`, suite
"FormOutcome.stream"** (file-private controllers and templates with names no
other file in the target uses — `NestedRoutesTests.swift` already declares
module-level `CommentsController` and `LovesController`; boot with
`withCookieApp`, `addFormTokenPage(to:)` and `formTokenBrowser(_:)`):

- `negotiatesStreamByAccept` — parameterised over `Accept`:
  - stream: Turbo's exact value; the bare type; the type in upper case;
    `text/vnd.turbo-stream.html;q=0.5`.
  - redirect: no header; a browser's
    `text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8`;
    `*/*`; `text/*`; `text/html, text/vnd.turbo-stream.html;q=0`.
  - The stream rows assert the raw header,
    `response.headers.first(name: .contentType) == "text/vnd.turbo-stream.html; charset=utf-8"`,
    and the body. **Do not rely on `contentType == .turboStream` alone:**
    Vapor's `==` ignores parameters, so it would pass without the charset.
    One assertion does use `.turboStream`, to show the constant is usable
    from a test.
  - The redirect rows assert 303, `Location`, and an empty body.
- `streamStatusCodes` — a success stream is 200; a failure stream (a form
  replaced with its errors, given `alert:`) is 200; `.invalid` to a stream
  request is the 422 HTML page; `.redirect` to a stream request is the 303.
- `streamedFormCarriesToken` — the streamed template writes
  `context.csrfTokenField`; the `html` read back contains the token the
  browser holds, and an asset path resolves.
- `streamLeavesTheIncomingFlash` — a request carrying a `flash` cookie and
  the stream `Accept`: the streamed template's `context.flash` is empty, the
  response has no `flash=` `Set-Cookie`, and the next GET of a page shows
  the message and deletes it.
- `streamIgnoresNoticeAndAlert` — `.stream(…, notice:, alert:)` to a stream
  request sets no flash cookie.
- `fallbackRedirectWritesTheFlash` — the same outcome without the stream
  `Accept`: 303, and the next page shows the notice and the alert.
- `nestedCreateAnswersAStream` — through `NestedResources(create:)` with
  `browser.turboStreamHeaders`: 200 and the stream. Without the token: 422,
  and the action did not run. This is the ADR's "token check and stream
  answer covered together" test.
- `emptyStreamListAnswersAnEmptyBody`.

**`Tests/CumulusCoreTests/RenderedTurboStreamsTests.swift`:**

- reads what `TurboStream` writes: one stream, two, a target with escaped
  characters decoded, content containing a nested `<template>`;
- an empty body is empty;
- throws on an HTML page, on trailing text, on whitespace between streams,
  and on a stream cut short.

**`RoutePathTests` additions:** `/posts/a#comment_1`; after a query
(`/posts?page=2#c1`); `query` after `anchor`; a second `anchor` replaces the
first; the empty id; encoding of `#`, `%`, a space, `"` and a non-ASCII
character, with `:@/?` and the sub-delims kept; the anchor in a 303's
`Location`.

**`TestBrowserTests` addition:** `turboStreamHeaders` is `headers` plus the
exact `Accept`, with and without cookies and a token.

**Compile-fail.** `routes-stream-outcome-takes-no-page.swift`, in the shape
of its two `routes-…returns-page` siblings: a controller whose `create`
returns a valid `.stream(.replace("form", Page()), orRedirect: …)`, a route
table using it, and one marked line,
`.stream(render(Page()), orRedirect: Routes.posts.path())  // COMPILE-FAIL`,
placed so the file typechecks warning-free with that line removed (the
harness's positive control). The new `@Test` in `CompileFailTests` names
`["to expected argument type 'TurboStream'"]`. Probed with stand-in types on
6.4.2 and 6.2.4: both say `cannot convert value of type 'Rendered<Page>' to
expected argument type 'TurboStream'`. The two existing fixtures are not
edited and must still pass, which is the proof that a write action's return
type did not loosen.

**`PublicTypeNameTests`.** The CumulusTesting name pins change from five to
six. That is the list doing its job, not a regression. `TurboStream` in
CumulusView is picked up by the scanner with no list to edit; the suite must
pass, which proves neither new name clashes with Foundation or Vapor.

**Fixture, `ReminderFormRequestTests` (Mongo-gated, skips cleanly):**
`streamedSaveReplacesTheForm` — load the edit page into a `TestBrowser`,
change the title, POST with `turboStreamHeaders` (and the form content
type): 200, the stream content type, exactly one `replace` targeting
`reminder_form`. Then `RenderedForm(streams[0].html, id: "reminder_form")`
reads the streamed form: its title is the new one and its
`authenticity_token` equals `browser.formToken`. Submit that form again and
get 200, and the stored reminder matches. This is the only test where the
real template plugin, the token cookie and the stream meet.

Existing tests that must pass unchanged: `FormOutcomeTests`, `FlashTests`,
every `ReminderForm…` test, `FixtureAppTests` (route table),
`FixtureTemplateTests`. If moving the form into a component changes
whitespace in `RemindersEdit`'s output and a test pinned those bytes, fix
the component's whitespace, not the pin. None was found pinning them.

## Non-Goals

- `remove`, `prepend`, `update`, `before`, `after`, `refresh`, custom
  actions, or a `targets:` (CSS selector) form.
- A JSON outcome or `json:` parameters (#403).
- A public `req.acceptsTurboStream`, or any way for a controller to branch
  on the request kind.
- `.invalid(stream:html:)`, a 422 stream, or a status parameter on
  `.stream`.
- A `Vary: Accept` header.
- A `dom_id` helper or typed targets.
- A check that a streamed template has no layout.
- Making `TurboStream` conform to `Template`, or giving it public
  properties.
- WebSocket broadcasts, `turbo_stream_from`, Turbo Frames helpers.
- Generator output: `cumulus g scaffold` and `cumulus new` emit no stream
  actions, and nothing under `Sources/cumulus/` changes.
- Porting anything into prose-swift (#398, #399, #400), beyond a scratch
  edit for step 9 that is not committed.
- Making `RenderedTurboStreams` or `RenderedForm` a general HTML parser, or
  sharing a scanner between them.
- Editing ADR 0063 or ADR 0027.
- Upgrading Turbo.
- Changing the fixture's `.invalid` branch to a stream, or adding a route to
  the fixture.

## Risks

- **`Accept` parsing is Vapor's.** The `q=0` and upper-case rows of
  `negotiatesStreamByAccept` depend on how `HTTPHeaders.accept` parses
  directives. If a row fails because of Vapor's parser, report it in the PR
  and drop the row with a note; don't hand-parse the header.
- **`HTTPMediaType.turboStream` is an extension on a Vapor type.** If Vapor
  ever adds the same name, it becomes ambiguous. Accepted by the ADR.
- **The hand check needs a browser.** See step 9. It is the one criterion an
  agent may not be able to close.
- **A scratch app for the hand check** needs a layout that writes
  `{ context.csrfMetaTags }` and a route group behind `StartFormToken`, with
  `SECRET_KEY_BASE` set. `cumulus new --path` takes a path relative to the
  current directory.
- **Swift 6.2.4 can hang** compiling an action that returns `some
  AsyncResponseEncodable` from a file-private controller passed to a route
  parameter (#194). Test controllers' read actions should return concrete
  types. The container build in step 10 runs with a timeout for this
  reason.
- **The compile-fail wording** was probed with stand-in types, not the real
  module. If the real diagnostic differs, pin the substring both toolchains
  share.
- **`package` access from test targets** works within this package. The
  compile-fail harness passes no `-package-name`, so the fixture must use
  only public API (it does: `.stream`, `.replace`, `render`).
- **The form token after a stream.** Turbo reads `X-CSRF-Token` from the
  page's meta tag, which a stream does not replace. The token is the
  cookie's and does not rotate on a stream answer, so the meta tag and the
  streamed form's field agree. The fixture test's second submit covers the
  field; the hand check covers the header.

## Complexity Assessment

medium — the ADR settles every signature, the framework change is about four
small source files with no migration, dependency or template-compiler work,
and most of the effort is the test matrix. This is below the issue's
`complexity:high` label, which was set before the ADR removed `remove`, the
422 stream, the page fallback and the JSON outcome; the hand check in a
browser is the one part that could stall.

## Amendment 1 (after review, approved 2026-12-15)

- `RenderedTurboStreams` documents that a `</template>` inside an attribute value is not modelled, and its public collection members get `///` docs.
- The M4 ledger gains an unchecked box for the browser check of Turbo 8.0.23's stream handling, run with #398.
- Not applied: the `Q=0` / malformed `q` nit; Turbo sends neither.
