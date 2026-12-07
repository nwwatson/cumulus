# Issue #211: View: datetime-local helper and form round-trip tests (ADR 0028)

Planned against `master` at b1af43b (#210 / PR #240 merged; `origin/master`
is the same commit). Every fact marked "probed" below was checked in the
planning run on a patched scratch copy of that commit (Swift 6.4.2 macOS;
the "Probe log" at the end says what was also confirmed in
`swift:6.2-noble`).
The implementer does not need to repeat a probe unless a step says so.

## Understanding

ADR 0028 decided that forms are plain HTML with hand-typed field names, and
that a test, not a builder, catches a misspelt name. This issue ships the
four things that decision needs:

1. **`Date.datetimeLocal`** in CumulusCore: a `Date` written as UTC
   `yyyy-MM-dd'T'HH:mm:ss`, the value of an
   `<input type="datetime-local" step="1">`. `req.form` (#208) already reads
   that format back.
2. **`RenderedForm`** in CumulusTesting: given a rendered page and a form
   `id`, it builds what a browser would submit and decodes it with the same
   decoder `req.form` uses.
3. **CumulusTesting becomes a library product** an app's test target can
   link, depending on CumulusCore directly. `TestDatabase` is narrowed to
   `package` access so an app cannot reach Cumulus's own `cumulus_test`
   database. The `cumulus new` template's `AppTests` links the product.
4. **Round-trip tests** for a real form compiled by the real template
   plugin: render, read back, decode, apply, compare; plus the 422
   re-render, escaping and the textarea leading-newline rule.

Interpretations this plan is written against. Items 1, 2 and 5 are places
where the issue text and the ADRs or code pull in different directions; they
are flagged here rather than resolved silently.

1. **`form["authenticity_token"] == "test"` versus "no second token
   reader".** The issue's example reads the token field through
   `RenderedForm`; the #210 follow-up (ADR 0032 "Consequences", and the
   sub-box under #211 in `docs/issues/m2/README.md`) says #211 must not add
   a second reader of the `form_token` cookie or the `authenticity_token`
   field. ADR 0032 decision 1 ("Split with #211") already settles how both
   hold, and this plan follows it:
   - `RenderedForm` has **no token-specific code**. Its subscript returns
     the submitted value of *any* field by name. `authenticity_token` is
     one field among the others; the string `authenticity_token` does not
     appear in `RenderedForm.swift` outside a doc comment. It never reads a
     cookie, a header or a `<meta>` tag.
   - **Token acquisition goes through `TestBrowser` only.** Any test that
     needs a real token (a request test against a route under
     `StartFormToken`) loads the page with a `TestBrowser`, calls
     `absorb`, and sends `browser.headers`. The request test asserts
     `form["authenticity_token"] == browser.formToken`: the field the page
     rendered equals the token the browser read from the page.
   - The pure render test passes `RenderContext(csrfToken: "test")` and
     asserts `form["authenticity_token"] == "test"`, as ADR 0028 decision 2
     writes it. Nothing is acquired there: the test chose the value.
2. **"A generated app that uses `RenderedForm` builds."** The caller's
   constraint is that app-template changes stay minimal because #212 is
   editing the same template in parallel. So the template gains only the
   manifest dependency. The proof that a generated app can *use*
   `RenderedForm` is a test file the `CUMULUS_GENERATOR_BUILD=1` test
   plants in the generated app before building it. The template's own
   `AppTests.swift` is not edited: the generated home page has no form, so
   a `RenderedForm` test there would be contrived. If the reviewer reads
   the criterion as "the shipped `AppTests.swift` uses `RenderedForm`",
   that is a follow-up for #213 (scaffold), which generates the first form.
3. **"`RenderedForm` submits a rendered page."** It sends no request
   (CumulusTesting must stay free of `VaporTesting` and `Testing`, see
   `TestBrowser`'s doc comment and ADR 0032 decision 1). "Submits" means
   "builds the URL-encoded body a browser would send".
4. **"CumulusTesting depends on CumulusCore."** It already does through
   CumulusData. The manifest gains the direct dependency ADR 0028 decision
   2 asks for, because `RenderedForm` imports CumulusCore itself.
5. **The fixture app grows a form.** `FormTokenIntegrationTests` (#210)
   says "the fixture app itself does not grow a form" and declares a
   hand-written `Template` in the test file. That is not enough here: the
   textarea newline, the escaping and the `selected`/`checked` criteria are
   claims about what the *template compiler* emits, so the form must be a
   `.html` file compiled by the plugin, and the only plugin-compiled views
   in this repo are `Sources/CumulusFixtures/views/`. The README's growth
   rule allows it ("running a template through the real plugin"). The
   fixture therefore moves ahead of the `cumulus new` template, which the
   README asks to keep in step; #213 closes that gap.
6. **Not a port issue.** Labels are `area:core`, `area:cli`,
   `kind:feature`; no Prose file is named and none is needed. The Rails
   analogues (`form_with`, `f.datetime_local_field`) are recorded in ADR
   0028.

Nothing in the issue is impossible as written.

## Milestone

**M2 — Admin CRUD** (epic #19, `docs/issues/m2/README.md` row "#211 (13)").

The Prose need: the post, setup and sign-in forms are ported as plain HTML
(ADR 0028 "The surface"). `admin/posts/_settings_fields.html.erb` has a
`datetime_local_field` for `published_at`, which needs the helper. Every
optional `Post.Draft` field (`subtitle`, `slug`, `publishedAt`,
`categoryID`, `metaDescription`) is erased on save if its `name` is
misspelt, which needs the round-trip helper. #212 (generated auth tests),
#213 (scaffolded forms) and #218 (admin posts port) all wait on the
CumulusTesting product.

## ADR Coverage

Covered by accepted ADRs; **no `/design-api` run is needed** provided the
public surface stays exactly as listed.

| API | Record |
|---|---|
| `Date.datetimeLocal` (`public`, CumulusCore) | ADR 0028 decision 5 |
| `RenderedForm.init(_:id:) throws` | ADR 0028 decision 2 |
| `RenderedForm.decode(_:)` | ADR 0028 decision 2 ("same decoder as `req.form`") |
| `RenderedForm.unsetFields(of:)` | ADR 0028 decision 2 |
| `RenderedForm.subscript(_:)` | ADR 0028 decision 2 (usage), ADR 0032 decision 1 |
| CumulusTesting as a product; `TestDatabase` at `package` | ADR 0028 decision 2 |
| Name check for CumulusTesting's public names | ADR 0028 decision 2, ADR 0024 |
| `TestBrowser` (unchanged) | ADR 0032 decision 1 |

**What the ADR does not spell, said explicitly.** ADR 0028 gives usage, not
signatures. This plan fills in only what the usage forces and adds no member
the ADR does not show:

- `init(_ html: String, id: String) throws` — untyped `throws`. The error
  it throws is a **`package` type** (`RenderedFormError`), not a public
  one. An app sees its `description` in a failed test and never names it.
  A *public* error type would be new app-facing API with no ADR; if review
  wants one, that is an extends-record to ADR 0028, not something to add
  here.
- `decode<T: Decodable>(_ type: T.Type) throws(FormError) -> T` — the same
  typed throw as `Request.form(_:)`.
- `unsetFields<Draft>(of draft: Draft) -> [String]` — property names in
  declaration order ("lists" in the ADR).
- `subscript(name: String) -> String?` — forced by
  `form["_method"] == "patch"` and "the new page expects nil".
- **Not added, because no ADR covers them:** a public way to get the
  encoded body or the entry list, a public way to change a value before
  submitting, or any request-sending helper. The framework's own tests
  reach the body through `package` members. Apps write request bodies by
  hand, as ADR 0032's surface does. If #212 or #218 turn out to need the
  body publicly, they file it and it goes through `/design-api`.

ADR 0024 says its rule and pin "cover the three modules ADR 0023 names
only". ADR 0028 decision 2 is the accepted record that extends the check to
CumulusTesting; no further record is needed to widen the test.

## Files to Touch

Framework:

- `Package.swift` — add `.library(name: "CumulusTesting", targets: ["CumulusTesting"])` to `products`; add `"CumulusCore"` to the CumulusTesting target's dependencies; rewrite the target's comment ("Not in any product" is no longer true; say apps link it in tests only, and why it stays free of `Testing`).
- `Sources/CumulusCore/Forms/Date+DatetimeLocal.swift` — new. `extension Date { public var datetimeLocal: String }` with `///` docs and the Rails analogue (`f.datetime_local_field`).
- `Sources/CumulusCore/Forms/FormDecoder.swift` — `enum FormDecoder` and `decode(_:fromURLEncoded:)` become `package` so CumulusTesting calls the same function `req.form` calls; the private `utc` calendar becomes `static let` (internal) so the helper formats with the calendar the parser reads with. No behaviour change.
- `Sources/CumulusTesting/RenderedForm.swift` — new. The public struct, the `package` error enum, the scanner and the URL encoder.
- `Sources/CumulusTesting/TestDatabase.swift` — `public` → `package` on the enum and its three members; doc comment says why (ADR 0028 decision 2).
- `Sources/CumulusTesting/TestBrowser.swift` — only if step 4 moves `decodeReferences` to a shared internal helper; otherwise untouched. `RenderedForm` calls the existing internal `TestBrowser.decodeReferences` or its moved form; it does not copy it.

Fixture app (the plugin-compiled form):

- `Sources/CumulusFixtures/Models/Reminder.swift` — new. `@Model("reminders") struct Reminder`, its `Priority` enum, `Reminder.Draft`, `apply(_:)`, `validations`.
- `Sources/CumulusFixtures/Controllers/RemindersController.swift` — new. `edit` and `update`.
- `Sources/CumulusFixtures/Routes.swift` — add `static let reminders` in a `Group(before: StartFormToken())`.
- `Sources/CumulusFixtures/CumulusFixtures.swift` — call `try app.cumulus.secrets.configure()` before `routes(_:)` (a non-GET route requires it).
- `Sources/CumulusFixtures/views/components/reminder_fields.html` — new. Compiles to `ReminderFields`.
- `Sources/CumulusFixtures/views/components/form_errors.html` — new. Compiles to `FormErrors` (ADR 0028 "Error box").
- `Sources/CumulusFixtures/views/reminders/edit.html` — new. Compiles to `RemindersEdit`.
- `Sources/CumulusFixtures/README.md` — inventory: second model, third controller, the new route rows, the three templates, the `secrets.configure()` line; name #211 as the reason under the growth rule.

App template (minimal; overlaps #212):

- `Sources/cumulus/AppTemplate/Package.swift` — add `.product(name: "CumulusTesting", package: "cumulus")` to `AppTests`' dependencies. Nothing else in the template changes.

Tests:

- `Tests/CumulusCoreTests/DatetimeLocalTests.swift` — new.
- `Tests/CumulusCoreTests/RenderedFormTests.swift` — new.
- `Tests/CumulusFixturesTests/ReminderFormRoundTripTests.swift` — new (no Mongo).
- `Tests/CumulusFixturesTests/ReminderFormRequestTests.swift` — new (Mongo-gated, `TestBrowser`).
- `Tests/CumulusFixturesTests/FixtureAppTests.swift` — the route-table pin grows from two rows to five; add the new path helpers to the helper test.
- `Tests/CumulusFixturesTests/FormTokenIntegrationTests.swift` — one comment only: "the fixture app itself does not grow a form" becomes "this suite keeps its own routes"; no code change.
- `Tests/CumulusDataTests/PublicTypeNameTests.swift` — add the CumulusTesting checks (step 9).
- `Tests/CumulusCLITests/NewCommandTests.swift` — a text pin on the generated manifest, and the planted `RenderedForm` test file in the gated build test.

Docs and tracking:

- `.claude/skills/cumulus-conventions/SKILL.md` — the "Forms are plain HTML" bullet gains `value={ post.publishedAt?.datetimeLocal }` with `step="1"`, and the `RenderedForm` round-trip test shape; "Testing rules" gains "apps link `CumulusTesting` in `AppTests` only".
- `docs/issues/m2/README.md` — tick `#211` and its ADR 0032 sub-box in the PR that completes them.
- `docs/plans/issue-211.md` and `.claude/agent-memory/issue-planner/` — this plan and the planner's memory, committed (agent memory is versioned on purpose).

No file under `Sources/CumulusTemplates`, `Sources/CumulusView` or
`Tests/CumulusTemplatesTests/Goldens` changes.

## Order of Operations

0. **Sync.** `git fetch origin && git rebase origin/master`. Then check
   whether #212 has merged: `git log origin/master --oneline -- Sources/cumulus/AppTemplate`.
   If it has, re-read `AppTemplate/Package.swift`; if it already lists the
   CumulusTesting product, skip that edit in step 10 and keep the tests.

1. **Manifest and access (one commit, builds on its own).**
   - `Package.swift`: product, direct CumulusCore dependency, comment.
   - `TestDatabase`: `package` on the enum, `url`, `isReachable()`,
     `connect(to:)`.
   - `FormDecoder`: `package enum`, `package static func decode`.
   - Verify: `swift build --build-tests` is clean. Probed: this exact
     change builds with every existing user of `TestDatabase` untouched
     (`CumulusFixtures.configure`, eleven test files), under
     warnings-as-errors.

2. **`Date.datetimeLocal`.** In `Date+DatetimeLocal.swift`:
   - Take year, month, day, hour, minute, second from `FormDecoder.utc`
     (make it internal) and write them zero-padded by hand: four digits for
     the year, two for the rest. No `DateFormatter`, no `ISO8601FormatStyle`
     (memory: its parsing is lenient, and a formatter is one more thing that
     can differ per platform).
   - Fractions of a second are dropped toward the earlier second (probed:
     `Calendar.dateComponents` gives `10:30:15` for `…215.9` and `23:59:59`
     for `-0.5`). ADR 0028 decision 5 accepts the loss.
   - A year outside 1…9999 is written with as many digits as it has and
     does not read back (`parseDatetimeLocal` wants exactly four). Say so
     in the doc comment; do not clamp.
   - Doc comment: Rails analogue; `step="1"` is needed or the browser hides
     the seconds; the value is UTC, not the visitor's zone; the helper is
     visible in a template when any file in the app imports CumulusCore
     (ADR 0028 decision 5).
   - Verify with step 6's `DatetimeLocalTests`.

3. **`RenderedFormError`** (`package enum`, `Error, Equatable, Sendable,
   CustomStringConvertible`) in `RenderedForm.swift`. Cases, each with a
   one-sentence `description` that names only its own construct:
   - `formNotFound(id:)` — no `<form>` start tag has this `id`.
   - `duplicateForm(id:)` — more than one does.
   - `nestedForm` — a `<form>` start tag appears before the previous
     form's `</form>`.
   - `unterminated(element:)` — the page ends inside the target form, a
     `<textarea>`, a `<select>` or a tag.
   - `unsupported(_ construct: String)` — something a browser handles and
     this scanner does not (list in step 4).

4. **The scanner** (`RenderedForm.init`). It is a small scanner for HTML
   Cumulus rendered, not an HTML parser (ADR 0028 decision 2). Rules:

   *Scan UTF-8 bytes, not `Character`s.* A `"` or `<` followed by a
   combining mark is one `Character` with the mark, so a `Character` search
   walks past it (planner memory, found on the sanitizer). Tag and
   attribute names are ASCII-lowercased; values are sliced as bytes and
   turned into `String` at the end.

   *Tokens.*
   - `<!--` runs to the next `-->`; if there is none, the rest of the page
     is comment. `<!…>` and `<?…>` run to the next `>`.
   - `<` plus an ASCII letter opens a start tag; `</` plus a letter an end
     tag. The name ends at whitespace, `/` or `>`.
   - Attributes: name up to `=`, whitespace, `/` or `>`; value is
     `"…"`, `'…'`, unquoted (up to whitespace or `>`), or absent (empty
     string). A `>` inside a quoted value does not end the tag. The first
     of two attributes with one name wins, as in a browser. Probed: every
     interpolated attribute the compiler emits is double-quoted
     (`value=\"` + `buffer.text(…)` + `\"`), a nil optional renders
     `value=""`, and `@if … { selected }` renders the bare word; the other
     spellings only come from hand-written literal HTML.
   - After `<script>` and `<style>` the content runs to the matching end
     tag and is skipped. After `<textarea>` and `<title>` likewise; a
     textarea's content is kept. The end tag matches case-insensitively and
     must be followed by whitespace, `/` or `>`.

   *Which controls belong to the form.* Track the open form (its `id`, or
   none). A control belongs to the target when its `form` attribute equals
   the target `id`, or when it has no `form` attribute and sits between the
   target's `<form>` and `</form>`. So a control inside the target with
   `form="other"` is left out, and a control inside another form with
   `form="target"` is taken.

   *The entry list, in page order.*
   - `<input>`: skipped when it has no `name` or an empty one, when it has
     `disabled`, or when `type` (lowercased) is `submit`, `button`,
     `reset` or `image`. `checkbox` and `radio` are entries only with
     `checked`; their value defaults to `on`. Every other type's value is
     the `value` attribute, default empty. `readonly` changes nothing.
   - `<button>`: never an entry (no submitter is modelled).
   - `<select>`: skipped without a `name` or with `disabled`. Options are
     the `<option>` start tags up to `</select>`. An option's value is its
     `value` attribute, or else its text (up to the next tag) with ASCII
     whitespace trimmed and collapsed. An `<option disabled>` is never
     chosen. Without `multiple`: the last option with `selected`; if none,
     the first option that is not disabled; if there is no such option, no
     entry. With `multiple`: one entry per selected option, none if none.
   - `<textarea>`: skipped without a `name` or with `disabled`. Its content
     has `\r\n` and lone `\r` turned into `\n` (what an HTML parser does),
     then **one** leading `\n` dropped, then references decoded.
   - Attribute values, option text and textarea content have exactly the
     five references decoded (`&amp;`, `&lt;`, `&gt;`, `&quot;`, `&#39;`)
     in one left-to-right pass, so `&amp;lt;` becomes `&lt;`. Use
     `TestBrowser.decodeReferences` (internal to the same module); if its
     `Substring` parameter does not fit the byte scanner, move it to a
     small internal helper both types call. Do not write a second copy.
     Any other reference (`&nbsp;`, `&#x27;`) is left as written.

   *Refused with `unsupported`, not guessed:* `<fieldset disabled>`,
   `<optgroup disabled>`, a target form whose `enctype` is present and not
   `application/x-www-form-urlencoded` (`req.form` would answer 415), and a
   named, enabled `<input type="file">` in the target form (out of scope in
   the issue; M5).

   *Not modelled, stated in the type's doc comment:* content of
   `<template>` and `<noscript>` is scanned as ordinary markup; per-type
   value sanitization (a browser strips newlines from a text input's
   value, drops `:00` seconds from a `datetime-local` value, and blanks a
   value it cannot parse); `dirname` and `_charset_`; the submit button's
   own name and value.

5. **Encoding, subscript, decode, unsetFields.**
   - `package var entries: [(name: String, value: String)]` — the list
     from step 4, values as scanned (newlines are `\n`). `var`, so a
     framework test can change a value before submitting.
   - `package var urlEncodedBody: String` — for each entry, turn `\r\n`,
     lone `\r` and lone `\n` in name and value into `\r\n`; then
     percent-encode the UTF-8 bytes, leaving ASCII letters, digits and
     `*-._`, writing a space as `+`; join with `=` and `&`.
   - `public subscript(name: String) -> String?` — the value of the
     **last** entry with that name (the decoder's "last value wins"), with
     newlines as submitted (`\r\n`); `nil` when the form submits no such
     name.
   - `public func decode<T: Decodable>(_ type: T.Type) throws(FormError) -> T`
     — `try FormDecoder.decode(type, fromURLEncoded: urlEncodedBody)`.
     Probed: this compiles from CumulusTesting with `package` access and
     the typed throw, and runs from an app's test target.
   - `public func unsetFields<Draft>(of draft: Draft) -> [String]` — walk
     `Mirror(reflecting: draft).children` in order; list the label when the
     value is a `Bool` equal to `false` (cast with `as? Bool`), or when
     `Mirror(reflecting: value)` has `displayStyle == .optional` and no
     children. Probed on a Draft with `String?`, `Date?`, `ObjectID?`,
     `Bool` and `Bool?`: returns exactly the nil and false ones. A blank
     non-optional `String` is not listed (the ADR says nil optionals and
     false `Bool`s).
   - `///` on the type and every public member: the Rails analogue
     (`assert_select` on the form plus a controller test's `params`; Rails
     has no equivalent because `form_with` builds the names), the ADR 0028
     sketch as the example, the modelled/refused/not-modelled lists, and
     the sentence "it reads fields only; a token for a request comes from
     `TestBrowser`".

6. **Unit tests for steps 2–5** (`DatetimeLocalTests`, `RenderedFormTests`;
   see Test Strategy). Run
   `swift test --filter 'DatetimeLocalTests|RenderedFormTests'`.

7. **Grow the fixture.**
   - `Reminder` (`@Model("reminders")`, `Equatable`): `id: ObjectID`,
     `title: String`, `details: String`, `summary: String?`,
     `priority: Priority`, `dueAt: Date?`, `noteID: ObjectID?`,
     `done: Bool`, `starred: Bool`. `enum Priority: String, Codable,
     CaseIterable, Sendable { case low, normal, high }`. No indexes, so it
     is **not** added to `app.cumulus.models`. Write no property default
     that names a static member unqualified (planner memory: the macro's
     generated init cannot copy one); the simplest is no defaults at all.
   - `Reminder.Draft: Decodable, Sendable` with every field but `id`, and
     `mutating func apply(_ draft: Draft)` (ADR 0027's shape).
   - `validations`: `.presence(\.title)` and `.length(\.summary, max: 20)`.
     Two rules on two fields, so the 422 test can show two messages and an
     invalid value that is kept.
   - `reminder_fields.html` — `@template(reminder: Reminder, notes: [Note])`:
     `<input name="title" value={ reminder.title }>`; `details` and
     `summary` as `<textarea>` with the value on the next line;
     `<select name="priority">` over `Priority.allCases` with
     `@if priority == reminder.priority { selected }`;
     `<input type="datetime-local" step="1" name="dueAt" value={ reminder.dueAt?.datetimeLocal }>`;
     `<select name="noteID">` with `<option value="">No note</option>`
     first, then one option per note with `value={ note.id.hexString }`;
     two checkboxes `done` and `starred` with `value="1"` and
     `@if … { checked }`. Follow ADR 0028's `post_fields.html` line for
     line; it was compiled in this planning run with the repo's compiler
     and emits what step 4 expects.
   - `form_errors.html` — ADR 0028's error box, verbatim.
   - `reminders/edit.html` — `@template(reminder: Reminder, notes: [Note], errors: [String])`.
     A whole document with **no `@layout`**: its own `<head>` holds
     `{ context.csrfMetaTags }` (so `TestBrowser` finds the token), and
     the body holds
     `<form id="reminder_form" action={ Routes.reminders.path(reminder.id.hexString) } method="post">`
     with `{ context.csrfTokenField }` first, then
     `<input type="hidden" name="_method" value="patch">`, `<FormErrors>`,
     `<ReminderFields>` and a `<button>`. Do not edit
     `layouts/public.html`: `FixtureTemplateTests` pins its bytes.
   - `RemindersController`: `edit(_:id:)` returns the **concrete**
     `Rendered<RemindersEdit>`, and `update(_:id:)` returns `FormOutcome`
     in ADR 0027's shape (find, `apply(try req.form(Reminder.Draft.self))`,
     `save`, catch `ValidationFailed<Reminder>` →
     `.invalid(render(RemindersEdit(…, errors: failed.errors.fullMessages)))`,
     else `.redirect(to: Routes.reminders.editPath(id))`). The `id` param
     is a `String`; `ObjectID(id)` is failable, and a bad or unknown id is
     a 404. Options are `try await Note.all(on: req.db)`. Do not write
     `-> some AsyncResponseEncodable` here: see Risks (#194).
   - `Routes`: `static let reminders = Resources(edit: RemindersController.edit, update: RemindersController.update)`
     inside `Group(before: StartFormToken()) { reminders }`, after the
     existing group.
   - `CumulusFixtures.configure`: `try app.cumulus.secrets.configure()`
     before `routes(_:)`. In `.testing` it uses the fixed public key and
     reads no environment variable.
   - Update `FixtureAppTests.theRouteTableIsTheFixturesTwoRoutes` (rename
     it): rows become `GET /`, `GET /notes/:title`,
     `GET /reminders/:id/edit`, `PATCH /reminders/:id`,
     `PUT /reminders/:id`; the `allSatisfy` on `filters` splits into the
     two groups. Pin what `app.cumulus.routeTable` actually returns for
     order and for `action`/`parameter`. This is the fixture growing, not a
     regression.
   - Update the README inventory.
   - Verify: `swift build --build-tests`, then
     `swift test --filter CumulusFixturesTests`.

8. **Fixture tests** (`ReminderFormRoundTripTests`,
   `ReminderFormRequestTests`; see Test Strategy).

9. **Name check for CumulusTesting** in `PublicTypeNameTests`:
   - Give `publicTopLevelTypeNames` a `directories` parameter defaulting to
     the existing three. The four existing tests keep their inputs and
     their accepted-clash sets.
   - New test, no `swiftc`: the scanner over `Sources/CumulusTesting`
     finds exactly `["RenderedForm", "TestBrowser"]`. This is the pin for
     "`TestDatabase` is `package`": making it public again fails here.
   - New test, "cannot find" direction: a probe importing only Foundation
     and Vapor, spelling the two names plus the three controls, must report
     `cannot find type` for exactly the two.
   - New test, positive direction: a probe importing CumulusCore,
     CumulusData, CumulusView, CumulusTesting, Foundation and Vapor spells
     all the three-module names and the two new ones under
     `-warnings-as-errors`.
   - New test, outside the package: a probe importing CumulusTesting that
     spells `TestDatabase` must fail. Probed with the harness's own
     arguments (which pass no `-package-name`, so the probe file is in the
     position of an app): Swift 6.4.2 macOS says
     `cannot find type 'TestDatabase' in scope`, and `RenderedForm` and
     `TestBrowser` resolve. Pin the status and that the error names
     `TestDatabase`; pin the wording only after the container run in step
     11 shows 6.2.4 says the same.
   - Update the suite's doc comment: three modules plus CumulusTesting,
     citing ADR 0028 decision 2.
   - `Testing` and `VaporTesting` are not in the pinned probes: the
     harness cannot import `Testing` without platform framework paths
     (probed: `no such module 'Testing'`). Checked once by hand in the
     planning run with those paths added on macOS: both names are
     `cannot find type` beside Foundation, Vapor, Testing and VaporTesting.
     Record that sentence in the PR body, as ADR 0024 records its own
     one-off checks.

10. **App template and generator tests.**
    - `AppTemplate/Package.swift`: the one dependency line.
    - `NewCommandTests`, always-on: the generated `Package.swift` contains
      `.product(name: "CumulusTesting", package: "cumulus")` (add to
      `substitutesEveryPlaceholder` or a small test beside it).
    - `NewCommandTests.generatedAppBuildsAndServesThePage`: after
      `generator.generate()` and before the build, write
      `Tests/AppTests/RenderedFormProbeTests.swift` into the generated app:
      a literal HTML string with a small form, `RenderedForm(html, id:)`,
      `decode` into a private `Decodable`, `unsetFields`, and a
      `TestBrowser()` so both public types are spelled. No Mongo, no
      `withApp`. The existing `swift build --build-tests` then proves it
      compiles; the existing `swift test` (when Mongo is reachable) runs
      it. Probed: a generated app with exactly this manifest line and such
      a file builds in 154 s and the test passes.
    - Run `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
      (CLAUDE.md: required when the generator changes).

11. **Docs, tracking, gate.**
    - SKILL.md edits; tick the two boxes in `docs/issues/m2/README.md`.
    - `bin/check`; state the result in the PR body.
    - Linux: build and test in `swift:6.2-noble` on its own filesystem,
      from `git archive "$(git write-tree)"` (not `tar` of the working
      directory: AppleDouble files break `PublicTypeNameTests`), in a
      **named** container, with a `timeout` on the build. Run at least
      `--filter 'DatetimeLocalTests|RenderedFormTests|ReminderForm|PublicTypeNameTests|FixtureAppTests'`.
      CI is disabled, so this is the only Linux proof.
    - Commit with explicit paths, including `docs/plans/issue-211.md` and
      `.claude/agent-memory/issue-planner/`. Body: "Serves M2."
    - PR body: the `bin/check` result, the generator-build result, the
      container result, the one-off Testing/VaporTesting name check, the
      list of what `RenderedForm` refuses and does not model, and the
      #212 overlap note.

## Test Strategy

All Swift Testing. No template-compiler behaviour changes, so **no golden
file changes**; if a golden moves, something outside this plan was edited.
No mocked driver anywhere.

**`DatetimeLocalTests`** (`Tests/CumulusCoreTests`, `@testable import CumulusCore`, no app):

- Format table: `0` → `1970-01-01T00:00:00`; `1_796_380_215` →
  `2026-12-04T10:30:15`; a time with zero seconds keeps `:00`;
  `1_796_380_215.9` → `…:15` (fraction dropped); a three-digit year is
  padded to four.
- UTC, not the process zone: the table above is the proof (the expected
  strings are UTC), so do not set `TZ`.
- Round trip through the parser:
  `FormDecoder.parseDatetimeLocal(date.datetimeLocal) == date` for whole
  seconds, including a date before 1582 (the calendar is Julian there; the
  helper and the parser must agree because they share one calendar).
- Round trip through the public path: `FormDecoder.decode` of
  `at=<percent-encoded value>` into a `struct { var at: Date? }` gives the
  date back. This is "`req.form` reads the same value back".

**`RenderedFormTests`** (`Tests/CumulusCoreTests`, literal HTML strings, no app, no Mongo). Table-driven where rows share a shape:

- *Entries* (`html`, `id` → expected `[(name, value)]`):
  one form among three with the same field names and different values;
  `form="…"` controls before and after the form, one inside another form,
  and one inside the target naming another form; disabled input, select,
  textarea and option; `readonly` kept; unchecked and checked checkbox and
  radio, a valueless box → `on`, a hidden `0` before a box; select with
  nothing selected → first enabled option, with one selected, with two
  selected → the last, an option without `value` → its trimmed text, an
  empty select → no entry, `multiple` with none → no entry; nameless input,
  `<button name>` and `type="submit"` → no entry; double-quoted,
  single-quoted, unquoted and bare attributes, upper-case tag and attribute
  names, `>` inside a quoted value, a duplicated attribute, `/>`; an
  `<input>` inside a comment, `<script>` and `<style>` → no entry.
- *Textareas*: `<textarea>\nabc` → `abc`; `<textarea>\n\nabc` → `\nabc`;
  `<textarea>abc` → `abc`; a CRLF source; markup inside kept as text; a
  `</TEXTAREA>` closer. Assert on `utf8`, never with `contains("\r")`
  (`"\r\n"` is one `Character`).
- *Newlines as sent*: a value with `\n` gives `%0D%0A` in
  `urlEncodedBody` and `\r\n` from the subscript, and decodes back to `\n`.
- *References*: each of the five in an attribute, in a textarea and in
  option text; `&amp;lt;` → `&lt;`; `&nbsp;` left alone.
- *Bytes, not characters*: a value that starts with U+0301 right after the
  opening quote, and textarea content that starts with one right after
  `>`. Both must be found and returned whole.
- *Encoding*: one exact `urlEncodedBody` pin with a space, `&`, `=`, `+`,
  `%` and a non-ASCII character; and the same values decoded back equal.
- *Subscript*: `nil` for a name the form does not submit; last value for a
  repeated name; `_method`.
- *Errors*: one row per `RenderedFormError` case, including each
  `unsupported` construct, compared with `==`; and a `description` pin per
  case.
- *Same decoder as `req.form`*: through `form.decode`, a blank optional is
  `nil`, a `Decimal` field holding `12abc` throws
  `FormError.invalid(field:)` (Vapor's own decoder would read 12, so this
  row fails if `decode` ever stops going through `FormDecoder`), a missing
  required field throws `.missing(field:)`, and a `datetime-local` value
  reads with and without seconds.
- *`unsetFields`*: nil `String?`/`Date?`/`ObjectID`-like optional, `false`
  `Bool`, nil `Bool?` listed in declaration order; set values and a blank
  required `String` not listed; a type with no stored properties → `[]`.

**`ReminderFormRoundTripTests`** (`Tests/CumulusFixturesTests`, `@testable import CumulusFixtures`, renders `RemindersEdit` with `RenderContext(csrfToken: "test")`; no app, no Mongo). The fixture value `Reminder.filled` lives in the test file: every optional set, `priority == .high` (not the first case), `noteID` equal to the second of two notes (the first option is the blank one), `dueAt` on a whole second, both boxes true.

- `editFormRoundTrips`: `decode`, `unsetFields(of:).isEmpty`,
  `form["authenticity_token"] == "test"`, `form["_method"] == "patch"`,
  `apply` onto a copy, `== .filled`. This one test covers the enum, the
  optional date and the optional id.
- `oneBoxCheckedOneNot`, parameterized over `(true, false)` and
  `(false, true)`: each value is the same after decoding, and
  `unsetFields` lists exactly the false one.
- `nilOptionalsRoundTrip`: `summary`, `dueAt` and `noteID` nil → all three
  decode as nil (the blank option is the first, so nothing `selected` is
  correct here).
- `valuesAreEscaped`: a title of `"><script>alert(1)</script>` and a
  `details` of `</textarea><script>`: the HTML contains neither raw
  string, does contain `&quot;&gt;&lt;script&gt;`, and both decode back
  equal.
- `leadingNewlineIsKept`: `details == "\nfirst line\nsecond"` comes back
  byte for byte (`utf8`), so the leading newline survives and interior
  newlines come back as `\n`.
- `errorsAreRendered`: `errors: ["Title can't be blank", "<b>"]` → each in
  an `<li>`, the second escaped.
- **The detector detects** (the issue's "a misspelled optional field makes
  it fail, and so does a missing `selected`"). A compiled template cannot
  be broken at test time, so these edit the *rendered HTML string* and
  assert the round-trip check now fails. Each first asserts the edit
  changed the string, so it cannot pass vacuously:
  - `name="summary"` → `name="sumary"`: `unsetFields` lists `summary`.
  - `name="title"` → `name="titel"`: `decode` throws
    `FormError.missing(field: "title")`.
  - every ` selected ` removed: `priority` decodes as `.low` and `noteID`
    as nil, so the applied copy `!= .filled`.
  - `name="done"` and `name="starred"` swapped, on the one-true-one-false
    fixture: the decoded pair is the reverse of the model's. On the
    all-true fixture the same swap still round-trips, which is asserted
    too: it is why the second fixture exists.

**`ReminderFormRequestTests`** (`Tests/CumulusFixturesTests`, VaporTesting, `withApp(configure: CumulusFixtures.configure)`, gated with `.enabled("MongoDB unreachable at CUMULUS_TEST_MONGO_URL") { await TestDatabase.isReachable() }`). Each test seeds its own `Note` and `Reminder` with a UUID in the title and deletes them **by `_id`** at the end; never `deleteAll` on `notes` (other suites share it). The token and cookie come from a `TestBrowser` and from nowhere else.

- `editPageSubmitsUnchanged`: GET the edit page with `browser.headers`,
  `absorb`; `RenderedForm(body, id: "reminder_form")`;
  `form["authenticity_token"] == browser.formToken`;
  `form["_method"] == "patch"`. POST `form.urlEncodedBody` to the form's
  path with the browser's `Cookie` header, the form content type and
  **without** `X-CSRF-Token` (remove it from a copy of `browser.headers`):
  a browser with JavaScript off, where only the field can pass the check
  (ADR 0028 decision 4). Expect 303, and the stored reminder equal to the
  seeded one. This is the whole loop: nothing is erased by opening a form
  and pressing Save.
- `invalidSubmitRerenders`: change entries on the scanned form (title
  blank, a 30-character `summary`, another `priority`, one box flipped),
  POST. Expect 422 and `text/html`; a `RenderedForm` built from the 422
  body has the **submitted** values in every field, including the blank
  title and the over-long summary; both messages are in the page (pin the
  strings `fullMessages` actually returns); the token field and `_method`
  are still there; the stored reminder is unchanged.
- `unknownIdIs404`: a well-formed id that is not stored, and a malformed
  one.

**Changed existing tests, and why none is a regression.**
`FixtureAppTests`' route-table pin grows by three rows because the fixture
gained routes. `PublicTypeNameTests` gains tests; its four existing ones
keep their inputs. `NewCommandTests` gains a manifest pin and a planted
file. No existing assertion is weakened or deleted.

**Generator.** `CUMULUS_GENERATOR_BUILD=1 swift test --filter CumulusCLITests`
generates into a temp directory and builds the result with the planted
`RenderedForm` test (CLAUDE.md's generate-then-build rule).

## Non-Goals

- **A form builder, per-field errors, a `<TextField>` component** — ADR
  0028 decision 1 and 3.
- **Any token-specific member on `RenderedForm`** (`formToken`,
  `csrfField`, a cookie or meta reader) — ADR 0032. Also no change to
  `TestBrowser`'s public surface.
- **A public body, entry list, mutation or request-sending API on
  `RenderedForm`** — not in any ADR. The `package` members are for this
  repo's tests. Suggested follow-up only if #212/#218 show the need:
  "`RenderedForm`: public URL-encoded body" through `/design-api`.
- **A public error type** for `RenderedForm.init`.
- **Editing the app template beyond the manifest line.** No form, no
  `csrfMetaTags` in the layout, no `secrets.configure()`, no new test in
  the shipped `AppTests.swift`, no README section. The layout and the
  generated tests are #212's (ADR 0032 "Not decided here"); the first
  generated form is #213's.
- **Editing prose-swift.** ADR 0028 says its `AppTests` adds
  CumulusTesting "when its forms are ported" (#216/#218). Its own
  `enum TestDatabase` keeps working; narrowing Cumulus's removes a silent
  shadow, it does not break the port.
- **A full HTML parser or a new dependency.** No named references beyond
  the five, no implied end tags, no `<template>`/`<noscript>` rules, no
  per-type input sanitization, no submitter. Suggested follow-up if a
  port form trips on it: "`RenderedForm`: refuse a `datetime-local` value
  a browser would blank".
- **Changing `req.form`, `FormDecoder`'s rules or `FormError`.** Only
  access levels move.
- **Moving `TestDatabase` out of CumulusTesting** or giving apps their own
  test-database helper. Apps keep the pattern prose-swift already has.
- **Rich text, custom selects, tag pickers, file inputs** (issue "Out of
  scope"; #218, M5). **A `new`/`create` page in the fixture**: `edit` and
  `update` meet every criterion, and the fixture stays miniature.
- **A second fixture layout**, or `csrfMetaTags` in `layouts/public.html`.
- **Fixing #194** (the 6.2.4 `some`→`any` hang) or switching any route
  initializer's signature.
- **Templates naming `Date` or `ObjectID` in a header** (#166; ADR 0028
  decision 5 keeps it out of M2).
- **Re-enabling CI**, or adding the CumulusTesting names to ADR 0024's
  MongoKitten tests.

## Risks

- **#212 is editing the same template in another session.** Both issues
  need `.product(name: "CumulusTesting", package: "cumulus")` in
  `AppTemplate/Package.swift`, and #212's generated tests cannot compile
  until the product exists, so #211 should merge first. If #212 merges
  first having added the line itself, step 0 detects it and the conflict is
  one identical line. `NewCommandTests.swift` is touched by both: keep
  #211's additions in their own test and their own helper so a rebase is
  mechanical. #211 touches no template file #212 owns (layout,
  `AppTests.swift`, `configure.swift`).
- **Swift 6.2.4 compile hang (#194).** On the Linux toolchain, a
  controller action returning `some AsyncResponseEncodable` over a type of
  the module being compiled, passed to `Resources`' `any` parameter, can
  make `swift-frontend` spin forever with no diagnostic (debug builds are
  spared for internal types, release builds are not; a private template
  beside its controller hangs in debug). Step 7 therefore gives `edit` a
  concrete `Rendered<RemindersEdit>` return type, and no new test file
  declares a private `Template` beside a controller. A hang has no error
  message: the container build in step 11 must have a `timeout`.
- **Linux is only partly probed.** Confirmed on both macOS 6.4.2 and
  `swift:6.2-noble` (6.2.4, native filesystem): the manifest and access
  changes build with the whole test tree, `decode` works through `package`
  access with the typed throw, the Mirror rule returns the same list, and
  the calendar facts are identical. Confirmed on macOS only: the
  outside-the-package diagnostic wording, and a generated app linking the
  product. Probed nowhere: the scanner itself, which does not exist yet.
  Step 11's container run is required whatever the above says; the byte
  scanner is the place most likely to differ.
- **`secrets.configure()` in the fixture's `configure`** installs the
  signed-cookie middleware at `.beginning` for every fixture test. It
  writes headers only when a cookie is set, and only the reminder routes
  sit behind `StartFormToken`, so the existing byte-pinned responses
  should not move; run all of `CumulusFixturesTests` after step 7 rather
  than assuming it. If anything boots the fixture outside `.testing` and
  `.development`, it now needs `SECRET_KEY_BASE` (nothing in the repo does
  today).
- **Shared `notes` collection.** `RemindersController.edit` lists every
  stored note as an option, and other suites create and delete notes
  concurrently. The tests only rely on their own seeded note being among
  the options. If the option list makes the 422 comparison flaky, compare
  entries by name, not the whole list. Run the two request tests in a
  loop of at least ten before calling them stable.
- **BSON dates are millisecond-precise**, and `datetimeLocal` is
  second-precise. Seed whole-second dates, or "stored equals seeded" fails
  for a reason that has nothing to do with the form.
- **The scanner is the largest piece and has no oracle.** There is no
  browser in the loop. The mitigations are the refuse list (an unmodelled
  construct fails loudly), the entries table, and the fact that every
  compiler-emitted shape was read from real compiler output in the
  planning run. A page the scanner misreads fails a test that should pass,
  or, worse, passes one that should fail: the "detector detects" tests
  exist for the second kind.
- **Value sanitization is not modelled.** A helper that wrote a
  `datetime-local` value a browser rejects (a `Z`, a fraction) would still
  round-trip through `RenderedForm` only if `req.form` also read it, and
  it does not, so the gap is narrower than it looks; but a browser also
  rewrites `…:00` to no seconds, and that path is covered only by #208's
  decoder tests, not by a rendered form.
- **`package` access and the scratch-probe trap.** Anyone probing a
  patched module outside SwiftPM needs `-package-name` equal to the root
  directory name with non-identifier characters as `_`; the worktree's
  name is not `cumulus`.
- **Fallback if growing the fixture's route table is rejected in review.**
  Keep the model and the three templates in the fixture, give
  `RemindersEdit` an `action: String` prop, and move the controller and
  routes into `ReminderFormRequestTests` behind a private
  `RouteDefinition`, as `FormTokenIntegrationTests` does. That costs the
  ADR 0028 shape (`action={ Routes.….path(…) }`) and needs concrete return
  types for the same #194 reason.

## Complexity Assessment

**high** — the pieces are individually small (one helper, two access-level
changes, one manifest line), but `RenderedForm` is a new hand-written HTML
scanner whose correctness is a browser-compatibility claim with no oracle,
the fixture app gains its first model-backed write path with a real-Mongo
422 loop, and the work lands in five targets plus the generator while a
sibling issue edits the same template.

## Probe log

Planning run, 2026-12-06, scratch copy of b1af43b
(`git archive HEAD | tar -x`), Swift 6.4.2 macOS unless stated.

- ADR 0028's `post_fields.html` (textarea on the next line, both selects,
  the `datetime-local` input with an optional value, a checkbox) compiles
  with the repo's `cumulus-template-compiler`. Emitted: `<textarea …>\n`
  as raw text before `buffer.text(post.title)`; `value=\"` +
  `buffer.text(post.publishedAt?.datetimeLocal)` + `\"`;
  `buffer.raw(" selected ")` and `buffer.raw(" checked ")` inside an `if`.
- Product + direct CumulusCore dependency + `package` `TestDatabase` +
  `package` `FormDecoder.decode` + a stand-in `RenderedForm` with
  `throws(FormError)`: `swift build --build-tests` clean (83 s), no other
  file edited.
- In-package test: `decode` gives `a\nb` for `a%0D%0Ab`; `unsetFields`
  gives `["summary", "starred", "maybe"]` for a nil `String?`, a false
  `Bool` and a nil `Bool?`; `2026-12-04T10:30:15` reads as 1796380215.
- UTC Gregorian `dateComponents`: `0` → 1970-01-01 00:00:00;
  `1796380215.9` → 10:30:15; `-0.5` → 1969-12-31 23:59:59;
  `-62135596800` → year 1, January **3** (Julian before 1582);
  `253402300800` → year 10000.
- Outside the package (the `CompileFailTests` argument list, no
  `-package-name`): `cannot find type 'TestDatabase' in scope`;
  `RenderedForm` and `TestBrowser` resolve.
- Beside Foundation, Vapor, Testing and VaporTesting only (macOS, with the
  platform framework paths): `RenderedForm` and `TestBrowser` are both
  `cannot find type`; `Data` resolves.
- `cumulus new hello --path` + the manifest line + a planted test using
  `RenderedForm` and `TestBrowser`: `swift build --build-tests` complete in
  154 s, the planted test passes.
- Linux (`swift:6.2-noble`, Swift 6.2.4, tree piped in with `tar` and the
  `._*` files deleted): the same patched tree builds with tests in 188 s
  and the in-package test prints the same four results as macOS (the
  decoded bytes, the `unsetFields` list, the date, and every calendar
  row). Not run there: the outside-the-package probe and the generated
  app.

## Amendment 1 — review of PR #241

The review of PR #241 found nothing blocking. Two non-blocking findings are fixed on the same branch, so the change stays traceable to this plan:

1. **List-box selects are refused, not guessed.** `RenderedForm` currently falls back to the first option for any non-`multiple` select with nothing selected, without reading `size`. A browser submits nothing for `<select size="N">` (N > 1) with nothing selected, so the guess can hide a missing `selected`. Change: a `<select>` with a `size` attribute whose value is an integer greater than 1 throws `RenderedFormError.unsupported`, the same way `<fieldset disabled>` and `enctype` do. This applies only to a select the target form submits. A `size` of 1, 0, or a value that isn't an integer keeps today's drop-down behaviour. Add the case to the scanner's model / refuse / not-modelled ledger in the `RenderedForm` doc comment. Tests in `Tests/CumulusCoreTests/RenderedFormTests.swift`: `size="3"` with nothing selected throws; `size="3"` with an option selected also throws; `size="1"` keeps the first-option fallback.
2. **A request test stores a changed value.** Add a Mongo-gated test to `Tests/CumulusFixturesTests/ReminderFormRequestTests.swift` that changes values on the rendered page before submitting, using `RenderedForm`'s `package` `entries` and `urlEncodedBody`, with the token still only from `TestBrowser`. Change the title, the enum, a checkbox (to unchecked) and the optional date. Expect a 303. Then reload the record from Mongo and check that each changed value was stored. Also check that re-rendering the edit page and decoding it with `RenderedForm` gives back the changed values. This catches an `update` that redirects without saving.

The combining-mark decoding bug in `TestBrowser.decodeReferences` is not fixed here. It is filed as #242, with a box under #211 in `docs/issues/m2/README.md`.

## Amendment 2 — re-review of PR #241

The re-review found nothing blocking. These non-blocking findings are fixed on the same branch:

1. **Read `size` the way a browser does.** Replace the strict `Int(size)` with the HTML rules for parsing non-negative integers:
   - skip leading ASCII whitespace;
   - allow an optional `+`;
   - read ASCII digits;
   - ignore whatever follows the digits.

   So `" 3"`, `"3 "`, `"+3"`, `"3px"` and `"3.5"` all give 3. With no digits, a `-` sign or an empty value, the select behaves as if `size` were absent, which means a drop-down. The helper is `private`, or `package` if the tests need it; it is not public.
2. **List-box refusal skips `multiple`.** A `multiple` select with any `size` is not refused, because the `multiple` path already models it: it submits only the selected options and never guesses. The refusal applies only to a select that is submitted, is not `multiple`, and has a parsed size above 1. Update the doc-comment ledger and the `RenderedFormError.unsupported` doc to match.
3. **Pin the scope and the boundary.** Add rows to the `RenderedFormTests` tables:
   - `size="2"` refused;
   - `size="3"` on a disabled select: not refused, submits nothing;
   - `size="3"` on a select of another form: not refused;
   - `" 3"`, `"3px"` and `"3.5"` refused;
   - `"-3"`, `""` and `"abc"` keep the drop-down first-option fallback;
   - `<select multiple size="5">` with two selected options submits both, and with none selected submits nothing.
4. **Where `RenderedFormTests` lives.** Decision: it stays in `CumulusCoreTests`. That follows #240, which put `TestBrowserTests` there, and the repo has no `CumulusTestingTests` target. Adding one belongs to a later chore issue, not this PR. Record this as one line in the PR body; no code changes.
